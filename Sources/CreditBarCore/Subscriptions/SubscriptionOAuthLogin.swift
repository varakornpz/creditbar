import CryptoKit
import Foundation
import Network

/// Prompt emitted by `SubscriptionOAuthClient` while waiting for the user to finish
/// authenticating in their browser or entering a device code.
public enum SubscriptionLoginPrompt: Sendable {
    case browser(url: URL, acceptsPastedCode: Bool, hint: String)
    case deviceCode(userCode: String, verificationURL: URL)
}

public struct SubscriptionLoginResult: Sendable {
    public var provider: SubscriptionProvider
    public var accountLabel: String
    public var tokenBundle: SubscriptionTokenBundle

    public init(provider: SubscriptionProvider, accountLabel: String, tokenBundle: SubscriptionTokenBundle) {
        self.provider = provider
        self.accountLabel = accountLabel
        self.tokenBundle = tokenBundle
    }
}

public enum SubscriptionLoginError: LocalizedError, Sendable {
    case cancelled
    case invalidState
    case invalidCode
    case requestFailed(String)
    case listenerFailed(String)
    case expired

    public var errorDescription: String? {
        switch self {
        case .cancelled:
            return "Sign-in was cancelled."
        case .invalidState:
            return "Sign-in state did not match this request. Please try again."
        case .invalidCode:
            return "Could not read an authorization code from the pasted text."
        case .requestFailed(let message):
            return message
        case .listenerFailed(let message):
            return "Could not listen for the browser callback: \(message)"
        case .expired:
            return "Sign-in timed out. Please try again."
        }
    }
}

/// Handles OAuth PKCE browser sign-in, device-code sign-in, and refresh-token renewal
/// for ChatGPT, Claude, Cursor, GitHub Copilot, Grok, OpenCode Go, Amp, and Devin.
public final class SubscriptionOAuthClient: Sendable {
    private let session: URLSession

    // Public OAuth client identifiers used by the official CLIs
    public static let chatGPTClientID = "app_EMoamEEZ73f0CkXaXp7hrann"
    public static let claudeClientID = "9d1c250a-e61b-44d9-88ed-5944d1962f5e"
    public static let cursorClientID = "KbZUR41cY7W6zRSdpSUJ7I7mLYBKOCmB"
    public static let copilotClientID = "Iv1.b507a08c87ecfe98"
    public static let grokClientID = "b1a00492-073a-47ea-816f-4c329264a828"
    public static let ampClientID = "client_01JNSEYM3V0J5AXK4YXNXRXTGP"
    public static let openCodeClientID = "opencode-cli"

    public init(session: URLSession = BalanceFetcher.makeDefaultSession()) {
        self.session = session
    }

    // MARK: - Interactive Sign-in Entry Point

    public func signIn(
        provider: SubscriptionProvider,
        onPrompt: @escaping @Sendable (SubscriptionLoginPrompt) async -> Void,
        pastedCodes: AsyncStream<String>
    ) async throws -> SubscriptionLoginResult {
        switch provider {
        case .chatgpt:
            return try await signInChatGPT(onPrompt: onPrompt, pastedCodes: pastedCodes)
        case .claude:
            return try await signInClaude(onPrompt: onPrompt, pastedCodes: pastedCodes)
        case .cursor:
            return try await signInCursor(onPrompt: onPrompt)
        case .copilot:
            return try await signInCopilot(onPrompt: onPrompt)
        case .grok:
            return try await signInGrok(onPrompt: onPrompt)
        case .opencode:
            return try await signInOpenCode(onPrompt: onPrompt)
        case .amp:
            return try await signInAmp(onPrompt: onPrompt)
        case .devin:
            return try await signInDevin(onPrompt: onPrompt)
        case .antigravity, .gemini, .kiro, .zai, .minimax, .kimi, .ollama:
            throw SubscriptionLoginError.requestFailed("\(provider.displayName) uses local CLI detection or an API key rather than browser OAuth.")
        }
    }

    // MARK: - Token Refresh

    public func refreshToken(
        provider: SubscriptionProvider,
        bundle: SubscriptionTokenBundle
    ) async throws -> SubscriptionTokenBundle {
        guard let refreshToken = bundle.refreshToken?.trimmingCharacters(in: .whitespacesAndNewlines),
              !refreshToken.isEmpty else {
            throw SubscriptionLoginError.requestFailed("No refresh token available. Please sign in again.")
        }

        switch provider {
        case .chatgpt:
            let body = "grant_type=refresh_token&client_id=\(urlFormEncode(Self.chatGPTClientID))&refresh_token=\(urlFormEncode(refreshToken))"
            let (data, status) = try await postRaw(
                url: URL(string: "https://auth.openai.com/oauth/token")!,
                contentType: "application/x-www-form-urlencoded",
                body: Data(body.utf8)
            )
            guard (200...299).contains(status) else {
                throw SubscriptionLoginError.requestFailed("ChatGPT session expired (HTTP \(status)). Sign in again.")
            }
            let decoded = try JSONDecoder().decode(OAuthTokenPayload.self, from: data)
            let updatedAccountID = bundle.accountID ?? chatGPTAccountID(from: decoded.accessToken)
            let expiry = LocalCredentialDetector.jwtExpiry(decoded.accessToken)
                ?? decoded.expiresIn.map { Date().addingTimeInterval($0) }
            return SubscriptionTokenBundle(
                accessToken: decoded.accessToken,
                refreshToken: decoded.refreshToken ?? refreshToken,
                expiresAt: expiry,
                accountID: updatedAccountID,
                accountLabel: bundle.accountLabel
            )

        case .claude:
            let payload: [String: String] = [
                "grant_type": "refresh_token",
                "refresh_token": refreshToken,
                "client_id": Self.claudeClientID,
                "scope": "user:profile user:inference"
            ]
            var (data, status) = try await postJSON(
                url: URL(string: "https://platform.claude.com/v1/oauth/token")!,
                object: payload
            )
            if status == 400,
               let err = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? String,
               err == "invalid_scope" {
                var fallbackPayload = payload
                fallbackPayload["scope"] = "user:profile"
                (data, status) = try await postJSON(
                    url: URL(string: "https://platform.claude.com/v1/oauth/token")!,
                    object: fallbackPayload
                )
            }
            guard (200...299).contains(status) else {
                throw SubscriptionLoginError.requestFailed("Claude session expired (HTTP \(status)). Sign in again.")
            }
            let decoded = try JSONDecoder().decode(OAuthTokenPayload.self, from: data)
            let expiry = decoded.expiresIn.map { Date().addingTimeInterval($0) }
            return SubscriptionTokenBundle(
                accessToken: decoded.accessToken,
                refreshToken: decoded.refreshToken ?? refreshToken,
                expiresAt: expiry,
                accountID: bundle.accountID,
                accountLabel: bundle.accountLabel
            )

        case .cursor:
            let (data, status) = try await postJSON(
                url: URL(string: "https://api2.cursor.sh/oauth/token")!,
                object: [
                    "grant_type": "refresh_token",
                    "client_id": Self.cursorClientID,
                    "refresh_token": refreshToken
                ]
            )
            if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               json["shouldLogout"] as? Bool == true {
                throw SubscriptionLoginError.requestFailed("Cursor signed out this session. Please sign in again.")
            }
            guard (200...299).contains(status) else {
                throw SubscriptionLoginError.requestFailed("Cursor session expired (HTTP \(status)). Sign in again.")
            }
            let decoded = try JSONDecoder().decode(OAuthTokenPayload.self, from: data)
            return SubscriptionTokenBundle(
                accessToken: decoded.accessToken,
                refreshToken: decoded.refreshToken ?? decoded.accessToken,
                expiresAt: LocalCredentialDetector.jwtExpiry(decoded.accessToken),
                accountID: LocalCredentialDetector.cursorUserID(from: decoded.accessToken) ?? bundle.accountID,
                accountLabel: bundle.accountLabel
            )

        case .grok:
            let form = formEncode([
                "client_id": Self.grokClientID,
                "grant_type": "refresh_token",
                "refresh_token": refreshToken
            ])
            let (data, status) = try await postRaw(
                url: URL(string: "https://auth.x.ai/oauth2/token")!,
                contentType: "application/x-www-form-urlencoded",
                body: Data(form.utf8)
            )
            guard (200...299).contains(status) else {
                throw SubscriptionLoginError.requestFailed("Grok session expired (HTTP \(status)). Sign in again.")
            }
            let decoded = try JSONDecoder().decode(OAuthTokenPayload.self, from: data)
            let expiry = decoded.expiresIn.map { Date().addingTimeInterval($0) }
                ?? LocalCredentialDetector.jwtExpiry(decoded.accessToken)
            return SubscriptionTokenBundle(
                accessToken: decoded.accessToken,
                refreshToken: decoded.refreshToken ?? refreshToken,
                expiresAt: expiry,
                accountID: bundle.accountID,
                accountLabel: bundle.accountLabel
            )

        case .opencode:
            let form = formEncode([
                "client_id": Self.openCodeClientID,
                "grant_type": "refresh_token",
                "refresh_token": refreshToken
            ])
            let (data, status) = try await postRaw(
                url: URL(string: "https://opencode.ai/console/auth/device/token")!,
                contentType: "application/x-www-form-urlencoded",
                body: Data(form.utf8)
            )
            guard (200...299).contains(status) else {
                throw SubscriptionLoginError.requestFailed("OpenCode session expired (HTTP \(status)). Sign in again.")
            }
            let decoded = try JSONDecoder().decode(OAuthTokenPayload.self, from: data)
            let expiry = decoded.expiresIn.map { Date().addingTimeInterval($0) }
            return SubscriptionTokenBundle(
                accessToken: decoded.accessToken,
                refreshToken: decoded.refreshToken ?? refreshToken,
                expiresAt: expiry,
                accountID: decoded.orgID ?? bundle.accountID,
                accountLabel: bundle.accountLabel
            )

        case .amp:
            let (data, status) = try await postJSON(
                url: URL(string: "https://authapi.ampcode.com/user_management/authenticate")!,
                object: [
                    "client_id": Self.ampClientID,
                    "grant_type": "refresh_token",
                    "refresh_token": refreshToken
                ]
            )
            guard (200...299).contains(status) else {
                throw SubscriptionLoginError.requestFailed("Amp session expired (HTTP \(status)). Sign in again.")
            }
            let decoded = try JSONDecoder().decode(OAuthTokenPayload.self, from: data)
            return SubscriptionTokenBundle(
                accessToken: decoded.accessToken,
                refreshToken: decoded.refreshToken ?? refreshToken,
                expiresAt: LocalCredentialDetector.jwtExpiry(decoded.accessToken),
                accountID: bundle.accountID,
                accountLabel: bundle.accountLabel
            )

        case .copilot, .devin, .antigravity, .gemini, .kiro, .zai, .minimax, .kimi, .ollama:
            throw SubscriptionLoginError.requestFailed("\(provider.displayName) session expired. Please reconnect in Edit.")
        }
    }

    // MARK: - ChatGPT Browser PKCE (+ Device Code fallback)

    private func signInChatGPT(
        onPrompt: @escaping @Sendable (SubscriptionLoginPrompt) async -> Void,
        pastedCodes: AsyncStream<String>
    ) async throws -> SubscriptionLoginResult {
        let pkce = PKCEChallenge.generate()
        let state = UUID().uuidString

        if let server = try? await LoopbackOAuthServer.start(expectedState: state, port: 1455, path: "/auth/callback") {
            defer { server.stop() }
            var comps = URLComponents(string: "https://auth.openai.com/oauth/authorize")!
            comps.queryItems = [
                URLQueryItem(name: "client_id", value: Self.chatGPTClientID),
                URLQueryItem(name: "response_type", value: "code"),
                URLQueryItem(name: "redirect_uri", value: server.redirectURI),
                URLQueryItem(name: "scope", value: "openid profile email offline_access"),
                URLQueryItem(name: "code_challenge", value: pkce.challenge),
                URLQueryItem(name: "code_challenge_method", value: "S256"),
                URLQueryItem(name: "state", value: state),
                URLQueryItem(name: "id_token_add_organizations", value: "true"),
                URLQueryItem(name: "codex_cli_simplified_flow", value: "true"),
                URLQueryItem(name: "originator", value: "pi")
            ]
            guard let authURL = comps.url else {
                throw SubscriptionLoginError.requestFailed("Could not build ChatGPT authorization URL.")
            }
            await onPrompt(.browser(
                url: authURL,
                acceptsPastedCode: true,
                hint: "Complete ChatGPT sign-in in your browser. CreditBar will capture the callback automatically."
            ))

            let code = try await raceCallbackAndPaste(server: server, expectedState: state, pastedCodes: pastedCodes)
            return try await exchangeChatGPTCode(code: code, verifier: pkce.verifier, redirectURI: server.redirectURI)
        } else {
            return try await signInChatGPTDeviceFlow(onPrompt: onPrompt)
        }
    }

    private func signInChatGPTDeviceFlow(
        onPrompt: @escaping @Sendable (SubscriptionLoginPrompt) async -> Void
    ) async throws -> SubscriptionLoginResult {
        let (startData, startStatus) = try await postJSON(
            url: URL(string: "https://auth.openai.com/api/accounts/deviceauth/usercode")!,
            object: ["client_id": Self.chatGPTClientID]
        )
        guard (200...299).contains(startStatus),
              let startJSON = try? JSONSerialization.jsonObject(with: startData) as? [String: Any],
              let deviceAuthID = startJSON["device_auth_id"] as? String,
              let userCode = startJSON["user_code"] as? String else {
            throw SubscriptionLoginError.requestFailed("Could not start ChatGPT device sign-in (HTTP \(startStatus)).")
        }

        let interval = SubscriptionUsageParser.parseNumber(startJSON["interval"]) ?? 5
        await onPrompt(.deviceCode(
            userCode: userCode,
            verificationURL: URL(string: "https://auth.openai.com/codex/device")!
        ))

        let deadline = Date().addingTimeInterval(600)
        var pollSeconds = max(interval, 2)
        while Date() < deadline {
            try Task.checkCancellation()
            try await Task.sleep(for: .seconds(pollSeconds))
            let (pollData, pollStatus) = try await postJSON(
                url: URL(string: "https://auth.openai.com/api/accounts/deviceauth/token")!,
                object: ["device_auth_id": deviceAuthID, "user_code": userCode]
            )
            if (200...299).contains(pollStatus),
               let obj = try? JSONSerialization.jsonObject(with: pollData) as? [String: Any],
               let authCode = obj["authorization_code"] as? String,
               let verifier = obj["code_verifier"] as? String {
                return try await exchangeChatGPTCode(
                    code: authCode,
                    verifier: verifier,
                    redirectURI: "https://auth.openai.com/deviceauth/callback"
                )
            }
            if pollStatus == 403 || pollStatus == 404 {
                continue
            }
            let err = (try? JSONSerialization.jsonObject(with: pollData) as? [String: Any])?["error"] as? String ?? ""
            if err == "deviceauth_authorization_pending" { continue }
            if err == "slow_down" { pollSeconds += 2; continue }
            if err == "expired_token" { throw SubscriptionLoginError.expired }
            throw SubscriptionLoginError.requestFailed("ChatGPT device sign-in failed (\(err.isEmpty ? "HTTP \(pollStatus)" : err)).")
        }
        throw SubscriptionLoginError.expired
    }

    private func exchangeChatGPTCode(
        code: String,
        verifier: String,
        redirectURI: String
    ) async throws -> SubscriptionLoginResult {
        let form = formEncode([
            "grant_type": "authorization_code",
            "client_id": Self.chatGPTClientID,
            "code": code,
            "code_verifier": verifier,
            "redirect_uri": redirectURI
        ])

        let (data, status) = try await postRaw(
            url: URL(string: "https://auth.openai.com/oauth/token")!,
            contentType: "application/x-www-form-urlencoded",
            body: Data(form.utf8)
        )
        guard (200...299).contains(status),
              let token = try? JSONDecoder().decode(OAuthTokenPayload.self, from: data) else {
            throw SubscriptionLoginError.requestFailed("ChatGPT token exchange failed (HTTP \(status)).")
        }

        let accountID = chatGPTAccountID(from: token.accessToken)
        let email = token.idToken.flatMap(LocalCredentialDetector.decodeJWTPayload)?["email"] as? String
            ?? LocalCredentialDetector.decodeJWTPayload(token.accessToken)?["email"] as? String
        let expiry = LocalCredentialDetector.jwtExpiry(token.accessToken)
            ?? token.expiresIn.map { Date().addingTimeInterval($0) }

        let bundle = SubscriptionTokenBundle(
            accessToken: token.accessToken,
            refreshToken: token.refreshToken,
            expiresAt: expiry,
            accountID: accountID,
            accountLabel: email
        )
        return SubscriptionLoginResult(
            provider: .chatgpt,
            accountLabel: email ?? "ChatGPT",
            tokenBundle: bundle
        )
    }

    // MARK: - Claude Browser PKCE

    private func signInClaude(
        onPrompt: @escaping @Sendable (SubscriptionLoginPrompt) async -> Void,
        pastedCodes: AsyncStream<String>
    ) async throws -> SubscriptionLoginResult {
        let pkce = PKCEChallenge.generate()
        let state = UUID().uuidString
        let server = try await LoopbackOAuthServer.start(expectedState: state, port: 0, path: "/callback")
        defer { server.stop() }

        var comps = URLComponents(string: "https://claude.ai/oauth/authorize")!
        comps.queryItems = [
            URLQueryItem(name: "client_id", value: Self.claudeClientID),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "redirect_uri", value: server.redirectURI),
            URLQueryItem(name: "scope", value: "user:profile user:inference"),
            URLQueryItem(name: "code_challenge", value: pkce.challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "code", value: "true")
        ]
        guard let authURL = comps.url else {
            throw SubscriptionLoginError.requestFailed("Could not build Claude authorization URL.")
        }

        await onPrompt(.browser(
            url: authURL,
            acceptsPastedCode: true,
            hint: "Approve Claude access in your browser. If Claude displays a code instead of redirecting, paste it below."
        ))

        let code = try await raceCallbackAndPaste(server: server, expectedState: state, pastedCodes: pastedCodes)
        let (data, status) = try await postJSON(
            url: URL(string: "https://platform.claude.com/v1/oauth/token")!,
            object: [
                "grant_type": "authorization_code",
                "client_id": Self.claudeClientID,
                "code": code,
                "state": state,
                "redirect_uri": server.redirectURI,
                "code_verifier": pkce.verifier
            ]
        )
        guard (200...299).contains(status),
              let token = try? JSONDecoder().decode(OAuthTokenPayload.self, from: data) else {
            throw SubscriptionLoginError.requestFailed("Claude token exchange failed (HTTP \(status)).")
        }

        var email: String?
        if let profileURL = URL(string: "https://api.anthropic.com/api/oauth/profile") {
            var req = URLRequest(url: profileURL)
            req.setValue("Bearer \(token.accessToken)", forHTTPHeaderField: "Authorization")
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            req.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
            if let (pData, pResp) = try? await session.data(for: req),
               let http = pResp as? HTTPURLResponse,
               (200...299).contains(http.statusCode),
               let pJSON = try? JSONSerialization.jsonObject(with: pData) as? [String: Any] {
                let acct = pJSON["account"] as? [String: Any]
                email = (acct?["email"] as? String) ?? (pJSON["email"] as? String)
            }
        }

        let bundle = SubscriptionTokenBundle(
            accessToken: token.accessToken,
            refreshToken: token.refreshToken,
            expiresAt: token.expiresIn.map { Date().addingTimeInterval($0) },
            accountID: nil,
            accountLabel: email
        )
        return SubscriptionLoginResult(
            provider: .claude,
            accountLabel: email ?? "Claude",
            tokenBundle: bundle
        )
    }

    // MARK: - Cursor Deep-Control Browser Login

    private func signInCursor(
        onPrompt: @escaping @Sendable (SubscriptionLoginPrompt) async -> Void
    ) async throws -> SubscriptionLoginResult {
        let pkce = PKCEChallenge.generate()
        let uuid = UUID().uuidString

        var comps = URLComponents(string: "https://cursor.com/loginDeepControl")!
        comps.queryItems = [
            URLQueryItem(name: "challenge", value: pkce.challenge),
            URLQueryItem(name: "uuid", value: uuid),
            URLQueryItem(name: "mode", value: "login"),
            URLQueryItem(name: "redirectTarget", value: "cli")
        ]
        guard let authURL = comps.url else {
            throw SubscriptionLoginError.requestFailed("Could not build Cursor sign-in URL.")
        }

        await onPrompt(.browser(
            url: authURL,
            acceptsPastedCode: false,
            hint: "Approve Cursor sign-in in your browser. CreditBar will detect completion automatically."
        ))

        var pollComps = URLComponents(string: "https://api2.cursor.sh/auth/poll")!
        pollComps.queryItems = [
            URLQueryItem(name: "uuid", value: uuid),
            URLQueryItem(name: "verifier", value: pkce.verifier)
        ]
        guard let pollURL = pollComps.url else {
            throw SubscriptionLoginError.requestFailed("Could not build Cursor poll URL.")
        }

        let deadline = Date().addingTimeInterval(300)
        while Date() < deadline {
            try Task.checkCancellation()
            try await Task.sleep(for: .seconds(2))
            let (data, resp) = try await session.data(from: pollURL)
            let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if (200...299).contains(status),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let accessToken = obj["accessToken"] as? String, !accessToken.isEmpty {
                let refreshToken = (obj["refreshToken"] as? String) ?? accessToken
                let userID = LocalCredentialDetector.cursorUserID(from: accessToken)
                let email = await fetchCursorEmail(accessToken: accessToken, userID: userID)
                let bundle = SubscriptionTokenBundle(
                    accessToken: accessToken,
                    refreshToken: refreshToken,
                    expiresAt: LocalCredentialDetector.jwtExpiry(accessToken),
                    accountID: userID,
                    accountLabel: email
                )
                return SubscriptionLoginResult(
                    provider: .cursor,
                    accountLabel: email ?? "Cursor",
                    tokenBundle: bundle
                )
            }
            if status == 404 || status == 202 {
                continue
            }
            throw SubscriptionLoginError.requestFailed("Cursor sign-in failed (HTTP \(status)).")
        }
        throw SubscriptionLoginError.expired
    }

    private func fetchCursorEmail(accessToken: String, userID: String?) async -> String? {
        guard let userID, let url = URL(string: "https://cursor.com/api/auth/me") else { return nil }
        var req = URLRequest(url: url)
        req.setValue("WorkosCursorSessionToken=\(userID)%3A%3A\(accessToken)", forHTTPHeaderField: "Cookie")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        guard let (data, resp) = try? await session.data(for: req),
              let http = resp as? HTTPURLResponse,
              (200...299).contains(http.statusCode),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        return (json["email"] as? String) ?? (json["name"] as? String)
    }

    // MARK: - GitHub Copilot Device Flow

    private func signInCopilot(
        onPrompt: @escaping @Sendable (SubscriptionLoginPrompt) async -> Void
    ) async throws -> SubscriptionLoginResult {
        let token = try await runDeviceAuthorization(
            providerName: "GitHub",
            startURL: URL(string: "https://github.com/login/device/code")!,
            tokenURL: URL(string: "https://github.com/login/oauth/access_token")!,
            clientID: Self.copilotClientID,
            scope: "read:user",
            extraHeaders: ["User-Agent": "CreditBar"],
            onPrompt: onPrompt
        )
        let login = await fetchGitHubLogin(token: token.accessToken)
        let bundle = SubscriptionTokenBundle(
            accessToken: token.accessToken,
            refreshToken: nil,
            expiresAt: nil,
            accountID: nil,
            accountLabel: login
        )
        return SubscriptionLoginResult(
            provider: .copilot,
            accountLabel: login ?? "GitHub Copilot",
            tokenBundle: bundle
        )
    }

    private func fetchGitHubLogin(token: String) async -> String? {
        guard let url = URL(string: "https://api.github.com/user") else { return nil }
        var req = URLRequest(url: url)
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("CreditBar", forHTTPHeaderField: "User-Agent")
        guard let (data, resp) = try? await session.data(for: req),
              let http = resp as? HTTPURLResponse,
              (200...299).contains(http.statusCode),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        return json["login"] as? String
    }

    // MARK: - Grok / xAI Device Flow

    private func signInGrok(
        onPrompt: @escaping @Sendable (SubscriptionLoginPrompt) async -> Void
    ) async throws -> SubscriptionLoginResult {
        let token = try await runDeviceAuthorization(
            providerName: "xAI",
            startURL: URL(string: "https://auth.x.ai/oauth2/device/code")!,
            tokenURL: URL(string: "https://auth.x.ai/oauth2/token")!,
            clientID: Self.grokClientID,
            scope: "openid email offline_access grok-cli:access",
            onPrompt: onPrompt
        )
        let claims = LocalCredentialDetector.decodeJWTPayload(token.accessToken)
        let email = claims?["email"] as? String
        let sub = claims?["sub"] as? String
        let expiry = token.expiresIn.map { Date().addingTimeInterval($0) }
            ?? LocalCredentialDetector.jwtExpiry(token.accessToken)
        let bundle = SubscriptionTokenBundle(
            accessToken: token.accessToken,
            refreshToken: token.refreshToken,
            expiresAt: expiry,
            accountID: sub,
            accountLabel: email
        )
        return SubscriptionLoginResult(
            provider: .grok,
            accountLabel: email ?? "Grok",
            tokenBundle: bundle
        )
    }

    // MARK: - OpenCode Go Device Flow

    private func signInOpenCode(
        onPrompt: @escaping @Sendable (SubscriptionLoginPrompt) async -> Void
    ) async throws -> SubscriptionLoginResult {
        let token = try await runDeviceAuthorization(
            providerName: "OpenCode",
            startURL: URL(string: "https://opencode.ai/console/auth/device/code")!,
            tokenURL: URL(string: "https://opencode.ai/console/auth/device/token")!,
            clientID: Self.openCodeClientID,
            scope: nil,
            startExtraFields: ["supports_org_scope": "true"],
            onPrompt: onPrompt
        )
        let orgID = token.orgID
        var email: String?
        if let userURL = URL(string: "https://opencode.ai/console/api/user") {
            var req = URLRequest(url: userURL)
            req.setValue("Bearer \(token.accessToken)", forHTTPHeaderField: "Authorization")
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            if let orgID, !orgID.isEmpty {
                req.setValue(orgID, forHTTPHeaderField: "x-org-id")
            }
            if let (data, resp) = try? await session.data(for: req),
               let http = resp as? HTTPURLResponse,
               (200...299).contains(http.statusCode),
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                email = json["email"] as? String
            }
        }
        let bundle = SubscriptionTokenBundle(
            accessToken: token.accessToken,
            refreshToken: token.refreshToken,
            expiresAt: token.expiresIn.map { Date().addingTimeInterval($0) },
            accountID: orgID,
            accountLabel: email
        )
        return SubscriptionLoginResult(
            provider: .opencode,
            accountLabel: email ?? "OpenCode Go",
            tokenBundle: bundle
        )
    }

    // MARK: - Amp Device Flow

    private func signInAmp(
        onPrompt: @escaping @Sendable (SubscriptionLoginPrompt) async -> Void
    ) async throws -> SubscriptionLoginResult {
        let token = try await runDeviceAuthorization(
            providerName: "Amp",
            startURL: URL(string: "https://ampcode.com/api/auth/cli-device-authorization")!,
            tokenURL: URL(string: "https://ampcode.com/api/auth/cli-device-token")!,
            clientID: nil,
            scope: nil,
            onPrompt: onPrompt
        )
        var email: String?
        if let balURL = URL(string: "https://ampcode.com/api/internal?userDisplayBalanceInfo") {
            var req = URLRequest(url: balURL)
            req.httpMethod = "POST"
            req.httpBody = Data(#"{"method":"userDisplayBalanceInfo","params":{}}"#.utf8)
            req.setValue("Bearer \(token.accessToken)", forHTTPHeaderField: "Authorization")
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            if let (data, resp) = try? await session.data(for: req),
               let http = resp as? HTTPURLResponse,
               (200...299).contains(http.statusCode) {
                email = SubscriptionUsageParser.extractAmpEmail(from: data)
            }
        }
        let userID = LocalCredentialDetector.decodeJWTPayload(token.accessToken)?["sub"] as? String
        let bundle = SubscriptionTokenBundle(
            accessToken: token.accessToken,
            refreshToken: token.refreshToken,
            expiresAt: LocalCredentialDetector.jwtExpiry(token.accessToken),
            accountID: userID,
            accountLabel: email
        )
        return SubscriptionLoginResult(
            provider: .amp,
            accountLabel: email ?? "Amp",
            tokenBundle: bundle
        )
    }

    // MARK: - Devin Browser PKCE (127.0.0.1 loopback)

    private func signInDevin(
        onPrompt: @escaping @Sendable (SubscriptionLoginPrompt) async -> Void
    ) async throws -> SubscriptionLoginResult {
        let pkce = PKCEChallenge.generate()
        let state = UUID().uuidString
        let server = try await LoopbackOAuthServer.start(
            expectedState: state,
            port: 0,
            path: "/callback",
            redirectHost: "127.0.0.1"
        )
        defer { server.stop() }

        var comps = URLComponents(string: "https://app.devin.ai/auth/cli/continue")!
        comps.queryItems = [
            URLQueryItem(name: "redirect_uri", value: server.redirectURI),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "prompt", value: "select_account"),
            URLQueryItem(name: "code_challenge", value: pkce.challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "cli_pkce_marker", value: "1")
        ]
        guard let authURL = comps.url else {
            throw SubscriptionLoginError.requestFailed("Could not build Devin sign-in URL.")
        }

        await onPrompt(.browser(
            url: authURL,
            acceptsPastedCode: false,
            hint: "Complete Devin sign-in in your browser. CreditBar will capture the local callback automatically."
        ))

        let code = try await server.waitForCode()
        let (data, status) = try await postJSON(
            url: URL(string: "https://api.devin.ai/auth/cli/token")!,
            object: ["code": code, "code_verifier": pkce.verifier]
        )
        guard (200...299).contains(status),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rawToken = json["token"] as? String, !rawToken.isEmpty else {
            throw SubscriptionLoginError.requestFailed("Devin token exchange failed (HTTP \(status)).")
        }

        let prefix = "devin-session-token$"
        let sessionToken = rawToken.hasPrefix(prefix) ? rawToken : prefix + rawToken

        // Best-effort account email lookup via GetUserStatus
        var email: String?
        if let statusURL = URL(string: "https://server.codeium.com/exa.seat_management_pb.SeatManagementService/GetUserStatus") {
            let bodyObj: [String: Any] = [
                "metadata": [
                    "apiKey": sessionToken,
                    "ideName": "devin",
                    "ideVersion": "1.108.2",
                    "extensionName": "devin",
                    "extensionVersion": "1.108.2",
                    "locale": "en"
                ]
            ]
            if let (sData, sCode) = try? await postJSON(
                url: statusURL,
                object: bodyObj,
                extraHeaders: ["Connect-Protocol-Version": "1"]
            ),
               (200...299).contains(sCode),
               let sJSON = try? JSONSerialization.jsonObject(with: sData) as? [String: Any],
               let userStatus = sJSON["userStatus"] as? [String: Any] {
                email = userStatus["email"] as? String
            }
        }

        let bundle = SubscriptionTokenBundle(
            accessToken: sessionToken,
            refreshToken: nil,
            expiresAt: nil,
            accountID: nil,
            accountLabel: email
        )
        return SubscriptionLoginResult(
            provider: .devin,
            accountLabel: email ?? "Devin",
            tokenBundle: bundle
        )
    }

    // MARK: - Shared RFC 8628 Device Authorization Flow

    private func runDeviceAuthorization(
        providerName: String,
        startURL: URL,
        tokenURL: URL,
        clientID: String?,
        scope: String?,
        startExtraFields: [String: String] = [:],
        extraHeaders: [String: String] = [:],
        onPrompt: @escaping @Sendable (SubscriptionLoginPrompt) async -> Void
    ) async throws -> OAuthTokenPayload {
        var startFields = startExtraFields
        if let clientID { startFields["client_id"] = clientID }
        if let scope { startFields["scope"] = scope }

        let (startData, startStatus) = try await postRaw(
            url: startURL,
            contentType: "application/x-www-form-urlencoded",
            body: Data(formEncode(startFields).utf8),
            extraHeaders: extraHeaders
        )
        guard (200...299).contains(startStatus),
              let startJSON = try? JSONSerialization.jsonObject(with: startData) as? [String: Any],
              let deviceCode = startJSON["device_code"] as? String,
              let userCode = startJSON["user_code"] as? String else {
            throw SubscriptionLoginError.requestFailed("Could not start \(providerName) device sign-in (HTTP \(startStatus)).")
        }

        let verifyStr = (startJSON["verification_uri_complete"] as? String)
            ?? (startJSON["verification_uri"] as? String)
        guard let verifyStr,
              let verifyURL = URL(string: verifyStr, relativeTo: startURL)?.absoluteURL else {
            throw SubscriptionLoginError.requestFailed("\(providerName) did not return a verification URL.")
        }

        let interval = SubscriptionUsageParser.parseNumber(startJSON["interval"]) ?? 5
        let expiresIn = SubscriptionUsageParser.parseNumber(startJSON["expires_in"]) ?? 600
        await onPrompt(.deviceCode(userCode: userCode, verificationURL: verifyURL))

        let deadline = Date().addingTimeInterval(min(expiresIn, 600))
        var pollSeconds = max(interval, 3)

        while Date() < deadline {
            try Task.checkCancellation()
            try await Task.sleep(for: .seconds(pollSeconds))

            var pollFields: [String: String] = [
                "device_code": deviceCode,
                "grant_type": "urn:ietf:params:oauth:grant-type:device_code"
            ]
            if let clientID { pollFields["client_id"] = clientID }

            let (pollData, _) = try await postRaw(
                url: tokenURL,
                contentType: "application/x-www-form-urlencoded",
                body: Data(formEncode(pollFields).utf8),
                extraHeaders: extraHeaders
            )
            if let token = try? JSONDecoder().decode(OAuthTokenPayload.self, from: pollData),
               !token.accessToken.isEmpty {
                return token
            }

            let err = (try? JSONSerialization.jsonObject(with: pollData) as? [String: Any])?["error"] as? String ?? ""
            if err == "authorization_pending" { continue }
            if err == "slow_down" { pollSeconds += 5; continue }
            if err == "expired_token" { throw SubscriptionLoginError.expired }
            if err == "access_denied" { throw SubscriptionLoginError.cancelled }
            if !err.isEmpty {
                throw SubscriptionLoginError.requestFailed("\(providerName) device sign-in failed (\(err)).")
            }
        }
        throw SubscriptionLoginError.expired
    }

    // MARK: - Helpers

    private func raceCallbackAndPaste(
        server: LoopbackOAuthServer,
        expectedState: String,
        pastedCodes: AsyncStream<String>
    ) async throws -> String {
        try await withThrowingTaskGroup(of: String.self) { group in
            defer { group.cancelAll() }
            group.addTask {
                try await server.waitForCode()
            }
            group.addTask {
                var iter = pastedCodes.makeAsyncIterator()
                while let raw = await iter.next() {
                    if let code = Self.extractPastedAuthCode(raw, expectedState: expectedState) {
                        return code
                    }
                    throw SubscriptionLoginError.invalidCode
                }
                try await Task.sleep(for: .seconds(3600))
                throw SubscriptionLoginError.cancelled
            }
            guard let first = try await group.next() else {
                throw SubscriptionLoginError.cancelled
            }
            return first
        }
    }

    /// Extracts an OAuth `code` from a full callback URL, `code#state` string, or bare code.
    public static func extractPastedAuthCode(_ raw: String, expectedState: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if let url = URL(string: trimmed),
           url.scheme != nil,
           let comps = URLComponents(url: url, resolvingAgainstBaseURL: false),
           let items = comps.queryItems,
           let code = items.first(where: { $0.name == "code" })?.value,
           !code.isEmpty {
            if let state = items.first(where: { $0.name == "state" })?.value,
               !state.isEmpty,
               state != expectedState {
                return nil
            }
            return code
        }

        if let hashIndex = trimmed.firstIndex(of: "#") {
            let code = String(trimmed[..<hashIndex]).trimmingCharacters(in: .whitespacesAndNewlines)
            let state = String(trimmed[trimmed.index(after: hashIndex)...]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !state.isEmpty && state != expectedState { return nil }
            return code.isEmpty ? nil : code
        }

        return trimmed
    }

    private func chatGPTAccountID(from accessToken: String) -> String? {
        guard let payload = LocalCredentialDetector.decodeJWTPayload(accessToken),
              let auth = payload["https://api.openai.com/auth"] as? [String: Any] else {
            return nil
        }
        return auth["chatgpt_account_id"] as? String
    }

    private func postJSON(
        url: URL,
        object: [String: Any],
        extraHeaders: [String: String] = [:]
    ) async throws -> (Data, Int) {
        let body = try JSONSerialization.data(withJSONObject: object)
        return try await postRaw(
            url: url,
            contentType: "application/json",
            body: body,
            extraHeaders: extraHeaders
        )
    }

    private func postRaw(
        url: URL,
        contentType: String,
        body: Data,
        extraHeaders: [String: String] = [:]
    ) async throws -> (Data, Int) {
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.httpBody = body
        req.timeoutInterval = 15
        req.setValue(contentType, forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        for (k, v) in extraHeaders {
            req.setValue(v, forHTTPHeaderField: k)
        }
        let (data, resp) = try await session.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        return (data, code)
    }

    private func formEncode(_ fields: [String: String]) -> String {
        fields
            .sorted { $0.key < $1.key }
            .map { "\(urlFormEncode($0.key))=\(urlFormEncode($0.value))" }
            .joined(separator: "&")
    }

    private func urlFormEncode(_ string: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return string.addingPercentEncoding(withAllowedCharacters: allowed) ?? string
    }
}

private struct OAuthTokenPayload: Decodable {
    let accessToken: String
    let refreshToken: String?
    let expiresIn: Double?
    let idToken: String?
    let orgID: String?

    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case refreshToken = "refresh_token"
        case expiresIn = "expires_in"
        case idToken = "id_token"
        case orgID = "org_id"
    }
}

private struct PKCEChallenge: Sendable {
    let verifier: String
    let challenge: String

    static func generate() -> PKCEChallenge {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        let verifier = base64URL(Data(bytes))
        let digest = SHA256.hash(data: Data(verifier.utf8))
        let challenge = base64URL(Data(digest))
        return PKCEChallenge(verifier: verifier, challenge: challenge)
    }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}

/// Tiny localhost / 127.0.0.1 HTTP callback server built on `Network.framework` (`NWListener`) for OAuth PKCE redirects.
final class LoopbackOAuthServer: @unchecked Sendable {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "com.creditbar.oauth.loopback")
    private let expectedState: String
    private let callbackPath: String
    private let redirectHost: String
    private let lock = NSLock()
    private var continuation: CheckedContinuation<String, Error>?
    private var resolvedResult: Result<String, Error>?
    private var _port: UInt16

    public var port: UInt16 {
        lock.lock()
        defer { lock.unlock() }
        return _port
    }

    var redirectURI: String {
        "http://\(redirectHost):\(port)\(callbackPath)"
    }

    private init(listener: NWListener, port: UInt16, expectedState: String, path: String, redirectHost: String) {
        self.listener = listener
        self._port = port
        self.expectedState = expectedState
        self.callbackPath = path
        self.redirectHost = redirectHost
    }

    private func setBoundPort(_ newPort: UInt16) {
        lock.lock()
        _port = newPort
        lock.unlock()
    }

    static func start(
        expectedState: String,
        port: UInt16,
        path: String,
        redirectHost: String = "localhost"
    ) async throws -> LoopbackOAuthServer {
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        let nwPort: NWEndpoint.Port = port == 0 ? .any : (NWEndpoint.Port(rawValue: port) ?? .any)
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: nwPort)
        let listener = try NWListener(using: params)

        // Create server and install `newConnectionHandler` BEFORE calling `listener.start(queue:)`
        // as required by Apple's Network.framework (`nw_listener_start` fails with EINVAL otherwise).
        let server = LoopbackOAuthServer(
            listener: listener,
            port: port,
            expectedState: expectedState,
            path: path,
            redirectHost: redirectHost
        )
        server.beginAccepting()

        let boundPort: UInt16 = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { cont in
                let startupQueue = DispatchQueue(label: "com.creditbar.oauth.startup")
                let resumed = LockedFlag()
                listener.stateUpdateHandler = { state in
                    switch state {
                    case .ready:
                        guard resumed.markOnce() else { return }
                        if let assigned = listener.port?.rawValue, assigned > 0 {
                            cont.resume(returning: assigned)
                        } else {
                            listener.cancel()
                            cont.resume(throwing: SubscriptionLoginError.listenerFailed("No port assigned"))
                        }
                    case .waiting(let error):
                        // EADDRINUSE transitions NWListener to .waiting (not .failed); fail immediately so
                        // callers (e.g. ChatGPT) fall back to Device Flow instead of hanging indefinitely.
                        guard resumed.markOnce() else { return }
                        listener.cancel()
                        cont.resume(throwing: SubscriptionLoginError.listenerFailed(error.localizedDescription))
                    case .failed(let error):
                        guard resumed.markOnce() else { return }
                        listener.cancel()
                        cont.resume(throwing: SubscriptionLoginError.listenerFailed(error.localizedDescription))
                    case .cancelled:
                        guard resumed.markOnce() else { return }
                        cont.resume(throwing: SubscriptionLoginError.cancelled)
                    default:
                        break
                    }
                }
                listener.start(queue: startupQueue)
            }
        } onCancel: {
            listener.cancel()
        }

        server.setBoundPort(boundPort)
        return server
    }

    private func beginAccepting() {
        listener.newConnectionHandler = { [weak self] connection in
            self?.handle(connection)
        }
    }

    func waitForCode() async throws -> String {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { cont in
                lock.lock()
                if let existing = resolvedResult {
                    lock.unlock()
                    cont.resume(with: existing)
                } else {
                    continuation = cont
                    lock.unlock()
                }
            }
        } onCancel: {
            self.finish(with: .failure(SubscriptionLoginError.cancelled))
            self.stop()
        }
    }

    func stop() {
        listener.cancel()
        finish(with: .failure(SubscriptionLoginError.cancelled))
    }

    private func handle(_ connection: NWConnection) {
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] data, _, _, _ in
            guard let self else {
                connection.cancel()
                return
            }
            guard let data, let requestText = String(data: data, encoding: .utf8),
                  let firstLine = requestText.split(separator: "\r\n").first else {
                connection.cancel()
                return
            }
            let parts = firstLine.split(separator: " ")
            guard parts.count >= 2 else {
                connection.cancel()
                return
            }
            let target = String(parts[1])
            guard let comps = URLComponents(string: "http://\(self.redirectHost)\(target)"),
                  comps.path == self.callbackPath else {
                self.sendResponse(connection: connection, status: "404 Not Found", body: "Not found")
                return
            }

            let items = comps.queryItems ?? []
            if let errorMsg = items.first(where: { $0.name == "error_description" || $0.name == "error" })?.value {
                self.sendResponse(connection: connection, status: "400 Bad Request", body: "Sign-in failed: \(errorMsg). You can close this tab.")
                self.finish(with: .failure(SubscriptionLoginError.requestFailed(errorMsg)))
                return
            }

            let state = items.first(where: { $0.name == "state" })?.value
            let code = items.first(where: { $0.name == "code" })?.value
            guard state == self.expectedState else {
                self.sendResponse(connection: connection, status: "400 Bad Request", body: "State mismatch. Please retry from CreditBar.")
                self.finish(with: .failure(SubscriptionLoginError.invalidState))
                return
            }
            guard let code, !code.isEmpty else {
                self.sendResponse(connection: connection, status: "400 Bad Request", body: "Missing authorization code.")
                self.finish(with: .failure(SubscriptionLoginError.invalidCode))
                return
            }

            self.sendResponse(
                connection: connection,
                status: "200 OK",
                body: """
                <!doctype html>
                <html>
                <head>
                <meta charset="utf-8">
                <meta name="viewport" content="width=device-width,initial-scale=1">
                <title>Signed in to CreditBar</title>
                <style>
                :root { color-scheme: light dark; }
                body { font-family: -apple-system, BlinkMacSystemFont, system-ui, sans-serif; text-align: center; padding: 64px 24px; margin: 0; color: #1d1d1f; background: #fff; }
                h2 { font-size: 20px; font-weight: 600; margin: 0 0 8px; }
                p { color: #6e6e73; font-size: 14px; margin: 0 0 22px; }
                a.btn { display: inline-block; padding: 9px 18px; border-radius: 8px; background: #007aff; color: #fff; text-decoration: none; font-size: 13.5px; font-weight: 500; }
                a.btn:hover { background: #0066d6; }
                @media (prefers-color-scheme: dark) {
                  body { color: #f5f5f7; background: #1c1c1e; }
                  p { color: #98989d; }
                }
                </style>
                </head>
                <body>
                <h2>Signed in to CreditBar</h2>
                <p>Authorization complete. You can close this tab or return directly to CreditBar.</p>
                <a class="btn" href="creditbar://resume-add">Return to CreditBar</a>
                <script>setTimeout(()=>window.close(), 1800);</script>
                </body>
                </html>
                """,
                contentType: "text/html; charset=utf-8"
            )
            self.finish(with: .success(code))
        }
    }

    private func sendResponse(
        connection: NWConnection,
        status: String,
        body: String,
        contentType: String = "text/plain; charset=utf-8"
    ) {
        let bodyData = Data(body.utf8)
        let header = "HTTP/1.1 \(status)\r\nContent-Type: \(contentType)\r\nContent-Length: \(bodyData.count)\r\nConnection: close\r\n\r\n"
        var full = Data(header.utf8)
        full.append(bodyData)
        connection.send(content: full, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    private func finish(with result: Result<String, Error>) {
        lock.lock()
        guard resolvedResult == nil else {
            lock.unlock()
            return
        }
        resolvedResult = result
        let cont = continuation
        continuation = nil
        lock.unlock()
        cont?.resume(with: result)
    }
}

private final class LockedFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false

    func markOnce() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if done { return false }
        done = true
        return true
    }
}
