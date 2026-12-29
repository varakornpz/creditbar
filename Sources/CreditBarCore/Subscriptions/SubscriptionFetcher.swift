import Foundation
import Darwin

/// Fetches live quota usage for all supported AI subscription providers:
/// ChatGPT, Claude, Antigravity, Cursor, GitHub Copilot, Gemini CLI, Grok,
/// OpenCode Go, Amp, Devin, Kiro, Z.AI, MiniMax, Kimi Code, and Ollama Cloud.
public final class SubscriptionFetcher: Sendable {
    private let session: URLSession
    private let oauthClient: SubscriptionOAuthClient
    private let onTokenRefreshed: (@Sendable (UUID, String, SubscriptionTokenBundle) -> Void)?

    public init(
        session: URLSession = BalanceFetcher.makeDefaultSession(),
        onTokenRefreshed: (@Sendable (UUID, String, SubscriptionTokenBundle) -> Void)? = nil
    ) {
        self.session = session
        self.oauthClient = SubscriptionOAuthClient(session: session)
        self.onTokenRefreshed = onTokenRefreshed
    }

    public func fetchUsage(for account: TrackedAccount, storedSecret: String) async -> ConnectionTestResult {
        let now = Date()
        guard let provider = account.subscriptionProvider else {
            return errorResult(
                accountID: account.id,
                status: .parseError,
                message: "Subscription provider type is missing.",
                now: now
            )
        }

        // Antigravity queries the official local `agy` CLI directly without storing a token.
        if provider == .antigravity {
            return await fetchAntigravity(account: account, now: now)
        }

        guard var bundle = resolveCredentials(for: account, provider: provider, storedSecret: storedSecret) else {
            let hint: String
            switch account.subscriptionAuthMode ?? provider.defaultAuthMode {
            case .localApp:
                hint = "Could not find local \(provider.localSourceDescription). \(provider.localSetupHint)"
            case .oauth:
                hint = "Not signed in to \(provider.displayName). Open Edit to sign in."
            case .manualToken:
                hint = provider.usesAPIKeyForManualAuth
                    ? "No API key saved for \(provider.displayName)."
                    : "No access token saved for \(provider.displayName)."
            }
            return errorResult(accountID: account.id, status: .authError, message: hint, now: now)
        }

        let canRefreshOwnedToken = account.usesKeychainSecret
        var expectedStoredSecret = storedSecret

        // Proactively refresh expiring OAuth token only for CreditBar-owned Keychain sessions
        // (never rotate tokens owned by external CLIs like Codex CLI / Claude Code / Cursor).
        if canRefreshOwnedToken, bundle.isExpiringSoon, bundle.refreshToken != nil {
            if let renewed = try? await oauthClient.refreshToken(provider: provider, bundle: bundle) {
                bundle = renewed
                onTokenRefreshed?(account.id, expectedStoredSecret, renewed)
                expectedStoredSecret = renewed.encodedString()
            }
        }

        let firstAttempt = await performFetch(provider: provider, account: account, bundle: bundle, now: now)

        // Retry once after token refresh on HTTP 401/403 when CreditBar owns the refresh token
        if canRefreshOwnedToken,
           firstAttempt.snapshot.status == .authError,
           bundle.refreshToken != nil,
           let renewed = try? await oauthClient.refreshToken(provider: provider, bundle: bundle) {
            onTokenRefreshed?(account.id, expectedStoredSecret, renewed)
            return await performFetch(provider: provider, account: account, bundle: renewed, now: Date())
        }

        return firstAttempt
    }

    private func resolveCredentials(
        for account: TrackedAccount,
        provider: SubscriptionProvider,
        storedSecret: String
    ) -> SubscriptionTokenBundle? {
        let mode = account.subscriptionAuthMode ?? provider.defaultAuthMode
        if mode == .localApp {
            if let detected = LocalCredentialDetector.detect(provider: provider) {
                return detected.tokenBundle
            }
            return SubscriptionTokenBundle.decode(from: storedSecret)
        }
        // Explicitly configured Browser Sign-In (.oauth) or Manual Token (.manualToken) accounts
        // must never silently fall back to an unrelated local CLI session on disk.
        return SubscriptionTokenBundle.decode(from: storedSecret)
    }

    private func performFetch(
        provider: SubscriptionProvider,
        account: TrackedAccount,
        bundle: SubscriptionTokenBundle,
        now: Date
    ) async -> ConnectionTestResult {
        switch provider {
        case .chatgpt:
            return await fetchChatGPT(account: account, bundle: bundle, now: now)
        case .claude:
            return await fetchClaude(account: account, bundle: bundle, now: now)
        case .antigravity:
            return await fetchAntigravity(account: account, now: now)
        case .cursor:
            return await fetchCursor(account: account, bundle: bundle, now: now)
        case .copilot:
            return await fetchCopilot(account: account, bundle: bundle, now: now)
        case .gemini:
            return await fetchGemini(account: account, bundle: bundle, now: now)
        case .grok:
            return await fetchGrok(account: account, bundle: bundle, now: now)
        case .opencode:
            return await fetchOpenCode(account: account, bundle: bundle, now: now)
        case .amp:
            return await fetchAmp(account: account, bundle: bundle, now: now)
        case .devin:
            return await fetchDevin(account: account, bundle: bundle, now: now)
        case .kiro:
            return await fetchKiro(account: account, bundle: bundle, now: now)
        case .zai:
            return await fetchZAI(account: account, bundle: bundle, now: now)
        case .minimax:
            return await fetchMiniMax(account: account, bundle: bundle, now: now)
        case .kimi:
            return await fetchKimiCode(account: account, bundle: bundle, now: now)
        case .ollama:
            return await fetchOllama(account: account, bundle: bundle, now: now)
        }
    }

    // MARK: - Antigravity (`agy usage --json`)

    private func fetchAntigravity(account: TrackedAccount, now: Date) async -> ConnectionTestResult {
        guard let executable = LocalCredentialDetector.findAntigravityExecutable() else {
            return errorResult(
                accountID: account.id,
                status: .authError,
                message: "Antigravity CLI (agy) not found. Install Antigravity CLI and sign in via Terminal.",
                now: now
            )
        }

        do {
            let result = try await runProcess(
                executable: executable,
                arguments: ["usage", "--json"],
                timeout: .seconds(20)
            )
            let pretty = JSONPathExtractor.prettyPrint(data: result.stdout)
            if result.exitCode != 0 {
                let errText = String(decoding: result.stderr, as: UTF8.self)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if errText.localizedCaseInsensitiveContains("sign in") || errText.localizedCaseInsensitiveContains("login") {
                    return errorResult(
                        accountID: account.id,
                        status: .authError,
                        message: "Antigravity CLI is not signed in. Run 'agy' in Terminal to sign in.",
                        prettyJSON: pretty,
                        now: now
                    )
                }
                if errText.contains("unexpected argument") {
                    return errorResult(
                        accountID: account.id,
                        status: .parseError,
                        message: "Update Antigravity CLI (agy) to 1.5.22+ to support `agy usage --json`.",
                        prettyJSON: pretty,
                        now: now
                    )
                }
                return errorResult(
                    accountID: account.id,
                    status: .networkError,
                    message: errText.isEmpty ? "Antigravity CLI exited with status \(result.exitCode)." : errText,
                    prettyJSON: pretty,
                    now: now
                )
            }

            let snap = SubscriptionUsageParser.parseAntigravityUsage(data: result.stdout, account: account, now: now)
            return ConnectionTestResult(snapshot: snap, prettyJSON: pretty, discoveredNumericFields: [])
        } catch {
            return errorResult(
                accountID: account.id,
                status: .networkError,
                message: error.localizedDescription,
                now: now
            )
        }
    }

    // MARK: - ChatGPT

    private func fetchChatGPT(
        account: TrackedAccount,
        bundle: SubscriptionTokenBundle,
        now: Date
    ) async -> ConnectionTestResult {
        guard let url = URL(string: "https://chatgpt.com/backend-api/wham/usage") else {
            return errorResult(accountID: account.id, status: .networkError, message: "Invalid ChatGPT endpoint.", now: now)
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.setValue("Bearer \(bundle.accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("CreditBar", forHTTPHeaderField: "User-Agent")
        if let accountID = bundle.accountID, !accountID.isEmpty {
            request.setValue(accountID, forHTTPHeaderField: "ChatGPT-Account-Id")
        }

        do {
            let (data, response) = try await session.data(for: request)
            let http = response as? HTTPURLResponse
            let status = http?.statusCode ?? 0
            let pretty = JSONPathExtractor.prettyPrint(data: data)

            if status == 401 || status == 403 {
                return errorResult(accountID: account.id, status: .authError, message: "ChatGPT session expired (HTTP \(status)). Sign in again in Edit.", httpStatus: status, prettyJSON: pretty, now: now)
            }
            guard (200...299).contains(status) else {
                return errorResult(accountID: account.id, status: .networkError, message: "ChatGPT returned HTTP \(status).", httpStatus: status, prettyJSON: pretty, now: now)
            }

            var headers: [String: String] = [:]
            if let allHeaders = http?.allHeaderFields {
                for (k, v) in allHeaders {
                    if let ks = k as? String, let vs = v as? String { headers[ks] = vs }
                }
            }

            let snap = SubscriptionUsageParser.parseChatGPTUsage(data: data, httpStatusCode: status, headers: headers, account: account, now: now)
            return ConnectionTestResult(snapshot: snap, prettyJSON: pretty, discoveredNumericFields: [])
        } catch {
            return errorResult(accountID: account.id, status: .networkError, message: error.localizedDescription, now: now)
        }
    }

    // MARK: - Claude

    private func fetchClaude(
        account: TrackedAccount,
        bundle: SubscriptionTokenBundle,
        now: Date
    ) async -> ConnectionTestResult {
        guard let url = URL(string: "https://api.anthropic.com/api/oauth/usage") else {
            return errorResult(accountID: account.id, status: .networkError, message: "Invalid Claude endpoint.", now: now)
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.setValue("Bearer \(bundle.accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
        request.setValue("claude-cli/2.1.294 (external, cli)", forHTTPHeaderField: "User-Agent")

        do {
            let (data, response) = try await session.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            let pretty = JSONPathExtractor.prettyPrint(data: data)

            if status == 401 || status == 403 {
                return errorResult(accountID: account.id, status: .authError, message: "Claude session expired or missing OAuth scope (HTTP \(status)). Sign in again in Edit.", httpStatus: status, prettyJSON: pretty, now: now)
            }
            guard (200...299).contains(status) else {
                return errorResult(accountID: account.id, status: .networkError, message: "Claude returned HTTP \(status).", httpStatus: status, prettyJSON: pretty, now: now)
            }

            let planName = await fetchClaudePlanName(accessToken: bundle.accessToken)
            let snap = SubscriptionUsageParser.parseClaudeUsage(data: data, planName: planName, httpStatusCode: status, account: account, now: now)
            return ConnectionTestResult(snapshot: snap, prettyJSON: pretty, discoveredNumericFields: [])
        } catch {
            return errorResult(accountID: account.id, status: .networkError, message: error.localizedDescription, now: now)
        }
    }

    private func fetchClaudePlanName(accessToken: String) async -> String? {
        guard let url = URL(string: "https://api.anthropic.com/api/oauth/profile") else { return nil }
        var req = URLRequest(url: url)
        req.timeoutInterval = 10
        req.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
        guard let (data, resp) = try? await session.data(for: req),
              let http = resp as? HTTPURLResponse,
              (200...299).contains(http.statusCode),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let org = json["organization"] as? [String: Any] else {
            return nil
        }
        return SubscriptionUsageParser.formatClaudePlan(
            organizationType: org["organization_type"] as? String,
            rateLimitTier: org["rate_limit_tier"] as? String
        )
    }

    // MARK: - Cursor

    private func fetchCursor(
        account: TrackedAccount,
        bundle: SubscriptionTokenBundle,
        now: Date
    ) async -> ConnectionTestResult {
        let userID = bundle.accountID ?? LocalCredentialDetector.cursorUserID(from: bundle.accessToken)
        if let userID, let summaryURL = URL(string: "https://cursor.com/api/usage-summary") {
            var req = URLRequest(url: summaryURL)
            req.timeoutInterval = 15
            req.setValue("WorkosCursorSessionToken=\(userID)%3A%3A\(bundle.accessToken)", forHTTPHeaderField: "Cookie")
            req.setValue("application/json", forHTTPHeaderField: "Accept")

            if let (data, resp) = try? await session.data(for: req),
               let http = resp as? HTTPURLResponse {
                let status = http.statusCode
                let pretty = JSONPathExtractor.prettyPrint(data: data)
                if (200...299).contains(status) {
                    let snap = SubscriptionUsageParser.parseCursorUsage(data: data, httpStatusCode: status, account: account, now: now)
                    if snap.hasQuotaWindows {
                        return ConnectionTestResult(snapshot: snap, prettyJSON: pretty, discoveredNumericFields: [])
                    }
                } else if status == 401 || status == 403 {
                    return errorResult(accountID: account.id, status: .authError, message: "Cursor session expired (HTTP \(status)). Sign in again in Edit.", httpStatus: status, prettyJSON: pretty, now: now)
                }
            }
        }

        guard let rpcURL = URL(string: "https://api2.cursor.sh/aiserver.v1.DashboardService/GetCurrentPeriodUsage") else {
            return errorResult(accountID: account.id, status: .networkError, message: "Invalid Cursor endpoint.", now: now)
        }
        var rpcReq = URLRequest(url: rpcURL)
        rpcReq.httpMethod = "POST"
        rpcReq.httpBody = Data("{}".utf8)
        rpcReq.timeoutInterval = 15
        rpcReq.setValue("Bearer \(bundle.accessToken)", forHTTPHeaderField: "Authorization")
        rpcReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
        rpcReq.setValue("1", forHTTPHeaderField: "Connect-Protocol-Version")

        do {
            let (data, resp) = try await session.data(for: rpcReq)
            let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
            let pretty = JSONPathExtractor.prettyPrint(data: data)
            if status == 401 || status == 403 {
                return errorResult(accountID: account.id, status: .authError, message: "Cursor authentication failed (HTTP \(status)). Sign in again.", httpStatus: status, prettyJSON: pretty, now: now)
            }
            guard (200...299).contains(status) else {
                return errorResult(accountID: account.id, status: .networkError, message: "Cursor returned HTTP \(status).", httpStatus: status, prettyJSON: pretty, now: now)
            }
            let snap = SubscriptionUsageParser.parseCursorUsage(data: data, httpStatusCode: status, account: account, now: now)
            return ConnectionTestResult(snapshot: snap, prettyJSON: pretty, discoveredNumericFields: [])
        } catch {
            return errorResult(accountID: account.id, status: .networkError, message: error.localizedDescription, now: now)
        }
    }

    // MARK: - GitHub Copilot

    private func fetchCopilot(
        account: TrackedAccount,
        bundle: SubscriptionTokenBundle,
        now: Date
    ) async -> ConnectionTestResult {
        guard let url = URL(string: "https://api.github.com/copilot_internal/user") else {
            return errorResult(accountID: account.id, status: .networkError, message: "Invalid GitHub Copilot endpoint.", now: now)
        }
        var req = URLRequest(url: url)
        req.timeoutInterval = 15
        req.setValue("token \(bundle.accessToken)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("vscode/1.96.2", forHTTPHeaderField: "Editor-Version")
        req.setValue("copilot-chat/0.26.7", forHTTPHeaderField: "Editor-Plugin-Version")
        req.setValue("GitHubCopilotChat/0.26.7", forHTTPHeaderField: "User-Agent")
        req.setValue("2025-04-01", forHTTPHeaderField: "X-Github-Api-Version")

        do {
            let (data, resp) = try await session.data(for: req)
            let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
            let pretty = JSONPathExtractor.prettyPrint(data: data)

            if status == 401 || status == 403 {
                return errorResult(accountID: account.id, status: .authError, message: "GitHub Copilot token rejected (HTTP \(status)). Sign in again.", httpStatus: status, prettyJSON: pretty, now: now)
            }
            guard (200...299).contains(status) else {
                return errorResult(accountID: account.id, status: .networkError, message: "GitHub returned HTTP \(status).", httpStatus: status, prettyJSON: pretty, now: now)
            }

            let snap = SubscriptionUsageParser.parseCopilotUsage(data: data, httpStatusCode: status, account: account, now: now)
            return ConnectionTestResult(snapshot: snap, prettyJSON: pretty, discoveredNumericFields: [])
        } catch {
            return errorResult(accountID: account.id, status: .networkError, message: error.localizedDescription, now: now)
        }
    }

    // MARK: - Gemini CLI

    private func fetchGemini(
        account: TrackedAccount,
        bundle: SubscriptionTokenBundle,
        now: Date
    ) async -> ConnectionTestResult {
        // Best-effort loadCodeAssist to resolve project ID and tier name
        var projectID: String?
        var planName: String?
        if let caURL = URL(string: "https://cloudcode-pa.googleapis.com/v1internal:loadCodeAssist") {
            var req = URLRequest(url: caURL)
            req.httpMethod = "POST"
            req.httpBody = Data(#"{"metadata":{"ideType":"GEMINI_CLI","pluginType":"GEMINI"}}"#.utf8)
            req.timeoutInterval = 12
            req.setValue("Bearer \(bundle.accessToken)", forHTTPHeaderField: "Authorization")
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            if let (data, resp) = try? await session.data(for: req),
               let http = resp as? HTTPURLResponse,
               (200...299).contains(http.statusCode),
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                if let p = json["cloudaicompanionProject"] as? String, !p.isEmpty {
                    projectID = p
                } else if let pObj = json["cloudaicompanionProject"] as? [String: Any],
                          let pid = pObj["id"] as? String, !pid.isEmpty {
                    projectID = pid
                }
                if let currentTier = json["currentTier"] as? [String: Any],
                   let tierName = currentTier["name"] as? String, !tierName.isEmpty {
                    planName = tierName
                } else if let paidTier = json["paidTier"] as? [String: Any],
                          let tierName = paidTier["name"] as? String, !tierName.isEmpty {
                    planName = tierName
                }
            }
        }

        if projectID == nil, let projURL = URL(string: "https://cloudresourcemanager.googleapis.com/v1/projects") {
            var req = URLRequest(url: projURL)
            req.timeoutInterval = 10
            req.setValue("Bearer \(bundle.accessToken)", forHTTPHeaderField: "Authorization")
            if let (data, resp) = try? await session.data(for: req),
               let http = resp as? HTTPURLResponse,
               (200...299).contains(http.statusCode),
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let projects = json["projects"] as? [[String: Any]] {
                for p in projects {
                    guard let pid = p["projectId"] as? String else { continue }
                    if pid.hasPrefix("gen-lang-client") {
                        projectID = pid
                        break
                    }
                    if let labels = p["labels"] as? [String: String], labels["generative-language"] != nil {
                        projectID = pid
                        break
                    }
                }
            }
        }

        guard let quotaURL = URL(string: "https://cloudcode-pa.googleapis.com/v1internal:retrieveUserQuota") else {
            return errorResult(accountID: account.id, status: .networkError, message: "Invalid Gemini endpoint.", now: now)
        }
        var req = URLRequest(url: quotaURL)
        req.httpMethod = "POST"
        let bodyStr = projectID.map { #"{"project": "\#($0)"}"# } ?? "{}"
        req.httpBody = Data(bodyStr.utf8)
        req.timeoutInterval = 15
        req.setValue("Bearer \(bundle.accessToken)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")

        do {
            let (data, resp) = try await session.data(for: req)
            let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
            let pretty = JSONPathExtractor.prettyPrint(data: data)

            if status == 401 || status == 403 {
                return errorResult(accountID: account.id, status: .authError, message: "Gemini OAuth session expired (HTTP \(status)). Run 'gemini' in Terminal to refresh.", httpStatus: status, prettyJSON: pretty, now: now)
            }
            guard (200...299).contains(status) else {
                return errorResult(accountID: account.id, status: .networkError, message: "Gemini returned HTTP \(status).", httpStatus: status, prettyJSON: pretty, now: now)
            }

            let snap = SubscriptionUsageParser.parseGeminiUsage(data: data, planName: planName, httpStatusCode: status, account: account, now: now)
            return ConnectionTestResult(snapshot: snap, prettyJSON: pretty, discoveredNumericFields: [])
        } catch {
            return errorResult(accountID: account.id, status: .networkError, message: error.localizedDescription, now: now)
        }
    }

    // MARK: - Grok / xAI

    private func fetchGrok(
        account: TrackedAccount,
        bundle: SubscriptionTokenBundle,
        now: Date
    ) async -> ConnectionTestResult {
        guard let url = URL(string: "https://cli-chat-proxy.grok.com/v1/billing?format=credits") else {
            return errorResult(accountID: account.id, status: .networkError, message: "Invalid Grok endpoint.", now: now)
        }
        var req = URLRequest(url: url)
        req.timeoutInterval = 15
        req.setValue("Bearer \(bundle.accessToken)", forHTTPHeaderField: "Authorization")
        req.setValue("xai-grok-cli", forHTTPHeaderField: "X-XAI-Token-Auth")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("CreditBar", forHTTPHeaderField: "User-Agent")

        do {
            let (data, resp) = try await session.data(for: req)
            let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
            let pretty = JSONPathExtractor.prettyPrint(data: data)

            if status == 401 || status == 403 {
                return errorResult(accountID: account.id, status: .authError, message: "Grok session expired (HTTP \(status)). Sign in again in Edit.", httpStatus: status, prettyJSON: pretty, now: now)
            }
            guard (200...299).contains(status) || status == 412 else {
                return errorResult(accountID: account.id, status: .networkError, message: "Grok returned HTTP \(status).", httpStatus: status, prettyJSON: pretty, now: now)
            }

            let planName = await fetchGrokPlanName(accessToken: bundle.accessToken)
            let snap = SubscriptionUsageParser.parseGrokUsage(data: data, planName: planName, httpStatusCode: status, account: account, now: now)
            return ConnectionTestResult(snapshot: snap, prettyJSON: pretty, discoveredNumericFields: [])
        } catch {
            return errorResult(accountID: account.id, status: .networkError, message: error.localizedDescription, now: now)
        }
    }

    private func fetchGrokPlanName(accessToken: String) async -> String? {
        guard let url = URL(string: "https://cli-chat-proxy.grok.com/v1/settings") else { return nil }
        var req = URLRequest(url: url)
        req.timeoutInterval = 10
        req.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        req.setValue("xai-grok-cli", forHTTPHeaderField: "X-XAI-Token-Auth")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        guard let (data, resp) = try? await session.data(for: req),
              let http = resp as? HTTPURLResponse,
              (200...299).contains(http.statusCode),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        return json["subscription_tier_display"] as? String
    }

    // MARK: - OpenCode Go

    private func fetchOpenCode(
        account: TrackedAccount,
        bundle: SubscriptionTokenBundle,
        now: Date
    ) async -> ConnectionTestResult {
        guard let url = URL(string: "https://opencode.ai/zen/go/v1/usage") else {
            return errorResult(accountID: account.id, status: .networkError, message: "Invalid OpenCode endpoint.", now: now)
        }
        var req = URLRequest(url: url)
        req.timeoutInterval = 15
        req.setValue("Bearer \(bundle.accessToken)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if let orgID = bundle.accountID, !orgID.isEmpty {
            req.setValue(orgID, forHTTPHeaderField: "x-opencode-org-id")
        }

        do {
            let (data, resp) = try await session.data(for: req)
            let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
            let pretty = JSONPathExtractor.prettyPrint(data: data)

            if status == 401 || status == 403 {
                return errorResult(accountID: account.id, status: .authError, message: "OpenCode credentials rejected (HTTP \(status)). Sign in again or update API key.", httpStatus: status, prettyJSON: pretty, now: now)
            }
            guard (200...299).contains(status) else {
                return errorResult(accountID: account.id, status: .networkError, message: "OpenCode returned HTTP \(status).", httpStatus: status, prettyJSON: pretty, now: now)
            }

            let planName = await fetchOpenCodePlanName(accessToken: bundle.accessToken, orgID: bundle.accountID)
            let snap = SubscriptionUsageParser.parseOpenCodeUsage(data: data, planName: planName, httpStatusCode: status, account: account, now: now)
            return ConnectionTestResult(snapshot: snap, prettyJSON: pretty, discoveredNumericFields: [])
        } catch {
            return errorResult(accountID: account.id, status: .networkError, message: error.localizedDescription, now: now)
        }
    }

    private func fetchOpenCodePlanName(accessToken: String, orgID: String?) async -> String? {
        guard let url = URL(string: "https://opencode.ai/console/api/go/status") else { return nil }
        var req = URLRequest(url: url)
        req.timeoutInterval = 10
        req.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if let orgID, !orgID.isEmpty {
            req.setValue(orgID, forHTTPHeaderField: "x-org-id")
        }
        guard let (data, resp) = try? await session.data(for: req),
              let http = resp as? HTTPURLResponse,
              (200...299).contains(http.statusCode) else {
            return nil
        }
        return SubscriptionUsageParser.parseOpenCodePlan(from: data)
    }

    // MARK: - Amp

    private func fetchAmp(
        account: TrackedAccount,
        bundle: SubscriptionTokenBundle,
        now: Date
    ) async -> ConnectionTestResult {
        guard let url = URL(string: "https://ampcode.com/api/internal?userDisplayBalanceInfo") else {
            return errorResult(accountID: account.id, status: .networkError, message: "Invalid Amp endpoint.", now: now)
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.httpBody = Data(#"{"method":"userDisplayBalanceInfo","params":{}}"#.utf8)
        req.timeoutInterval = 15
        req.setValue("Bearer \(bundle.accessToken)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")

        do {
            let (data, resp) = try await session.data(for: req)
            let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
            let pretty = JSONPathExtractor.prettyPrint(data: data)

            if status == 401 || status == 403 {
                return errorResult(accountID: account.id, status: .authError, message: "Amp session expired (HTTP \(status)). Sign in again in Edit.", httpStatus: status, prettyJSON: pretty, now: now)
            }
            guard (200...299).contains(status) else {
                return errorResult(accountID: account.id, status: .networkError, message: "Amp returned HTTP \(status).", httpStatus: status, prettyJSON: pretty, now: now)
            }

            let snap = SubscriptionUsageParser.parseAmpUsage(data: data, httpStatusCode: status, account: account, now: now)
            return ConnectionTestResult(snapshot: snap, prettyJSON: pretty, discoveredNumericFields: [])
        } catch {
            return errorResult(accountID: account.id, status: .networkError, message: error.localizedDescription, now: now)
        }
    }

    // MARK: - Devin

    private func fetchDevin(
        account: TrackedAccount,
        bundle: SubscriptionTokenBundle,
        now: Date
    ) async -> ConnectionTestResult {
        guard let url = URL(string: "https://server.codeium.com/exa.seat_management_pb.SeatManagementService/GetUserStatus") else {
            return errorResult(accountID: account.id, status: .networkError, message: "Invalid Devin endpoint.", now: now)
        }
        let bodyObj: [String: Any] = [
            "metadata": [
                "apiKey": bundle.accessToken,
                "ideName": "devin",
                "ideVersion": "1.108.2",
                "extensionName": "devin",
                "extensionVersion": "1.108.2",
                "locale": "en"
            ]
        ]
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.httpBody = try? JSONSerialization.data(withJSONObject: bodyObj)
        req.timeoutInterval = 15
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("1", forHTTPHeaderField: "Connect-Protocol-Version")

        do {
            let (data, resp) = try await session.data(for: req)
            let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
            let pretty = JSONPathExtractor.prettyPrint(data: data)

            if status == 401 || status == 403 {
                return errorResult(accountID: account.id, status: .authError, message: "Devin session expired (HTTP \(status)). Sign in again in Edit.", httpStatus: status, prettyJSON: pretty, now: now)
            }
            guard (200...299).contains(status) else {
                return errorResult(accountID: account.id, status: .networkError, message: "Devin returned HTTP \(status).", httpStatus: status, prettyJSON: pretty, now: now)
            }

            let snap = SubscriptionUsageParser.parseDevinUsage(data: data, httpStatusCode: status, account: account, now: now)
            return ConnectionTestResult(snapshot: snap, prettyJSON: pretty, discoveredNumericFields: [])
        } catch {
            return errorResult(accountID: account.id, status: .networkError, message: error.localizedDescription, now: now)
        }
    }

    // MARK: - Kiro (AWS CodeWhisperer)

    private func fetchKiro(
        account: TrackedAccount,
        bundle: SubscriptionTokenBundle,
        now: Date
    ) async -> ConnectionTestResult {
        let profileARN = bundle.accountID
        let endpointString: String
        if let arn = profileARN, arn.contains(":eu-central-1:") {
            endpointString = "https://q.eu-central-1.amazonaws.com/"
        } else {
            endpointString = "https://codewhisperer.us-east-1.amazonaws.com/"
        }
        guard let url = URL(string: endpointString) else {
            return errorResult(accountID: account.id, status: .networkError, message: "Invalid Kiro endpoint.", now: now)
        }

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 15
        req.setValue("application/x-amz-json-1.0", forHTTPHeaderField: "Content-Type")
        req.setValue("AmazonCodeWhispererService.GetUsageLimits", forHTTPHeaderField: "X-Amz-Target")
        req.setValue("Bearer \(bundle.accessToken)", forHTTPHeaderField: "Authorization")
        let payload: [String: Any] = profileARN.map { ["profileArn": $0] } ?? [:]
        req.httpBody = try? JSONSerialization.data(withJSONObject: payload)

        do {
            let (data, resp) = try await session.data(for: req)
            let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
            let pretty = JSONPathExtractor.prettyPrint(data: data)

            if status == 401 || status == 403 {
                return errorResult(accountID: account.id, status: .authError, message: "Kiro session expired (HTTP \(status)). Refresh via Kiro CLI.", httpStatus: status, prettyJSON: pretty, now: now)
            }
            guard (200...299).contains(status) else {
                return errorResult(accountID: account.id, status: .networkError, message: "Kiro returned HTTP \(status).", httpStatus: status, prettyJSON: pretty, now: now)
            }

            let snap = SubscriptionUsageParser.parseKiroUsage(data: data, httpStatusCode: status, account: account, now: now)
            return ConnectionTestResult(snapshot: snap, prettyJSON: pretty, discoveredNumericFields: [])
        } catch {
            return errorResult(accountID: account.id, status: .networkError, message: error.localizedDescription, now: now)
        }
    }

    // MARK: - Z.AI (GLM Coding Plan)

    private func fetchZAI(
        account: TrackedAccount,
        bundle: SubscriptionTokenBundle,
        now: Date
    ) async -> ConnectionTestResult {
        guard let url = URL(string: "https://api.z.ai/api/monitor/usage/quota/limit") else {
            return errorResult(accountID: account.id, status: .networkError, message: "Invalid Z.AI endpoint.", now: now)
        }
        var req = URLRequest(url: url)
        req.timeoutInterval = 15
        req.setValue("Bearer \(bundle.accessToken)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Accept")

        do {
            let (data, resp) = try await session.data(for: req)
            let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
            let pretty = JSONPathExtractor.prettyPrint(data: data)

            if status == 401 || status == 403 {
                return errorResult(accountID: account.id, status: .authError, message: "Z.AI API key rejected (HTTP \(status)).", httpStatus: status, prettyJSON: pretty, now: now)
            }
            guard (200...299).contains(status) else {
                return errorResult(accountID: account.id, status: .networkError, message: "Z.AI returned HTTP \(status).", httpStatus: status, prettyJSON: pretty, now: now)
            }

            let planName = await fetchZAIPlanName(apiKey: bundle.accessToken)
            let snap = SubscriptionUsageParser.parseZAIUsage(data: data, planName: planName, httpStatusCode: status, account: account, now: now)
            return ConnectionTestResult(snapshot: snap, prettyJSON: pretty, discoveredNumericFields: [])
        } catch {
            return errorResult(accountID: account.id, status: .networkError, message: error.localizedDescription, now: now)
        }
    }

    private func fetchZAIPlanName(apiKey: String) async -> String? {
        guard let url = URL(string: "https://api.z.ai/api/biz/subscription/list") else { return nil }
        var req = URLRequest(url: url)
        req.timeoutInterval = 10
        req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        guard let (data, resp) = try? await session.data(for: req),
              let http = resp as? HTTPURLResponse,
              (200...299).contains(http.statusCode) else {
            return nil
        }
        return SubscriptionUsageParser.parseZAIPlan(from: data)
    }

    // MARK: - MiniMax Coding Plan

    private func fetchMiniMax(
        account: TrackedAccount,
        bundle: SubscriptionTokenBundle,
        now: Date
    ) async -> ConnectionTestResult {
        let candidates = [
            "https://api.minimax.io/v1/token_plan/remains",
            "https://api.minimax.io/v1/api/openplatform/coding_plan/remains",
            "https://api.minimaxi.com/v1/token_plan/remains",
            "https://api.minimaxi.com/v1/api/openplatform/coding_plan/remains"
        ]

        var lastErrorResult: ConnectionTestResult?
        for urlString in candidates {
            guard let url = URL(string: urlString) else { continue }
            var req = URLRequest(url: url)
            req.timeoutInterval = 15
            req.setValue("Bearer \(bundle.accessToken)", forHTTPHeaderField: "Authorization")
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.setValue("CreditBar", forHTTPHeaderField: "MM-API-Source")

            do {
                let (data, resp) = try await session.data(for: req)
                let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
                let pretty = JSONPathExtractor.prettyPrint(data: data)

                if (200...299).contains(status) {
                    let snap = SubscriptionUsageParser.parseMiniMaxUsage(data: data, httpStatusCode: status, account: account, now: now)
                    if snap.hasQuotaWindows {
                        return ConnectionTestResult(snapshot: snap, prettyJSON: pretty, discoveredNumericFields: [])
                    }
                    lastErrorResult = ConnectionTestResult(snapshot: snap, prettyJSON: pretty, discoveredNumericFields: [])
                } else if status == 401 || status == 403 {
                    lastErrorResult = errorResult(accountID: account.id, status: .authError, message: "MiniMax API key rejected (HTTP \(status)).", httpStatus: status, prettyJSON: pretty, now: now)
                } else {
                    lastErrorResult = errorResult(accountID: account.id, status: .networkError, message: "MiniMax returned HTTP \(status).", httpStatus: status, prettyJSON: pretty, now: now)
                }
            } catch {
                lastErrorResult = errorResult(accountID: account.id, status: .networkError, message: error.localizedDescription, now: now)
            }
        }

        return lastErrorResult ?? errorResult(accountID: account.id, status: .networkError, message: "Could not reach MiniMax usage API.", now: now)
    }

    // MARK: - Kimi Code

    private func fetchKimiCode(
        account: TrackedAccount,
        bundle: SubscriptionTokenBundle,
        now: Date
    ) async -> ConnectionTestResult {
        let candidates = [
            "https://api.kimi.ai/coding/v1/usages",
            "https://api.kimi.com/coding/v1/usages"
        ]

        var lastErrorResult: ConnectionTestResult?
        for urlString in candidates {
            guard let url = URL(string: urlString) else { continue }
            var req = URLRequest(url: url)
            req.timeoutInterval = 15
            req.setValue("Bearer \(bundle.accessToken)", forHTTPHeaderField: "Authorization")
            req.setValue("application/json", forHTTPHeaderField: "Accept")

            do {
                let (data, resp) = try await session.data(for: req)
                let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
                let pretty = JSONPathExtractor.prettyPrint(data: data)

                if (200...299).contains(status) {
                    let snap = SubscriptionUsageParser.parseKimiCodeUsage(data: data, httpStatusCode: status, account: account, now: now)
                    if snap.hasQuotaWindows {
                        return ConnectionTestResult(snapshot: snap, prettyJSON: pretty, discoveredNumericFields: [])
                    }
                    lastErrorResult = ConnectionTestResult(snapshot: snap, prettyJSON: pretty, discoveredNumericFields: [])
                } else if status == 401 || status == 403 {
                    lastErrorResult = errorResult(accountID: account.id, status: .authError, message: "Kimi Code API key rejected (HTTP \(status)).", httpStatus: status, prettyJSON: pretty, now: now)
                } else {
                    lastErrorResult = errorResult(accountID: account.id, status: .networkError, message: "Kimi Code returned HTTP \(status).", httpStatus: status, prettyJSON: pretty, now: now)
                }
            } catch {
                lastErrorResult = errorResult(accountID: account.id, status: .networkError, message: error.localizedDescription, now: now)
            }
        }

        return lastErrorResult ?? errorResult(accountID: account.id, status: .networkError, message: "Could not reach Kimi Code usage API.", now: now)
    }

    // MARK: - Ollama Cloud

    private func fetchOllama(
        account: TrackedAccount,
        bundle: SubscriptionTokenBundle,
        now: Date
    ) async -> ConnectionTestResult {
        guard let url = URL(string: "https://ollama.com/api/balance") else {
            return errorResult(accountID: account.id, status: .networkError, message: "Invalid Ollama endpoint.", now: now)
        }
        var req = URLRequest(url: url)
        req.timeoutInterval = 15
        req.setValue("Bearer \(bundle.accessToken)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Accept")

        do {
            let (data, resp) = try await session.data(for: req)
            let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
            let pretty = JSONPathExtractor.prettyPrint(data: data)

            if status == 401 || status == 403 {
                return errorResult(accountID: account.id, status: .authError, message: "Ollama Cloud API key rejected (HTTP \(status)).", httpStatus: status, prettyJSON: pretty, now: now)
            }
            guard (200...299).contains(status) else {
                return errorResult(accountID: account.id, status: .networkError, message: "Ollama Cloud returned HTTP \(status).", httpStatus: status, prettyJSON: pretty, now: now)
            }

            let planName = await fetchOllamaPlanName(apiKey: bundle.accessToken)
            let snap = SubscriptionUsageParser.parseOllamaUsage(data: data, planName: planName, httpStatusCode: status, account: account, now: now)
            return ConnectionTestResult(snapshot: snap, prettyJSON: pretty, discoveredNumericFields: [])
        } catch {
            return errorResult(accountID: account.id, status: .networkError, message: error.localizedDescription, now: now)
        }
    }

    private func fetchOllamaPlanName(apiKey: String) async -> String? {
        guard let url = URL(string: "https://ollama.com/api/me") else { return nil }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 10
        req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        guard let (data, resp) = try? await session.data(for: req),
              let http = resp as? HTTPURLResponse,
              (200...299).contains(http.statusCode) else {
            return nil
        }
        return SubscriptionUsageParser.parseOllamaPlan(from: data)
    }

    // MARK: - Non-blocking Subprocess Runner (for `agy usage --json`)

    private struct ProcessOutput: Sendable {
        let stdout: Data
        let stderr: Data
        let exitCode: Int32
    }

    private func runProcess(
        executable: URL,
        arguments: [String],
        timeout: Duration
    ) async throws -> ProcessOutput {
        try Task.checkCancellation()
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments

        var env = ProcessInfo.processInfo.environment
        env["HOME"] = LocalCredentialDetector.realHomeDirectoryURL().path
        env["AGY_CLI_DISABLE_AUTO_UPDATE"] = "true"
        process.environment = env

        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = outPipe
        process.standardError = errPipe

        _ = fcntl(outPipe.fileHandleForReading.fileDescriptor, F_SETFL, O_NONBLOCK)
        _ = fcntl(errPipe.fileHandleForReading.fileDescriptor, F_SETFL, O_NONBLOCK)

        try process.run()
        defer {
            if process.isRunning {
                kill(process.processIdentifier, SIGKILL)
            }
        }

        let deadline = ContinuousClock.now + timeout
        var stdout = Data()
        var stderr = Data()

        while true {
            try Task.checkCancellation()
            if ContinuousClock.now >= deadline {
                throw NSError(
                    domain: "CreditBarCLI",
                    code: -1,
                    userInfo: [NSLocalizedDescriptionKey: "Antigravity CLI timed out. Try again."]
                )
            }
            let exited = !process.isRunning
            drainNonBlocking(outPipe.fileHandleForReading, into: &stdout)
            drainNonBlocking(errPipe.fileHandleForReading, into: &stderr)
            if exited { break }
            try await Task.sleep(for: .milliseconds(40))
        }

        return ProcessOutput(stdout: stdout, stderr: stderr, exitCode: process.terminationStatus)
    }

    private func drainNonBlocking(_ handle: FileHandle, into buffer: inout Data) {
        var chunk = [UInt8](repeating: 0, count: 16_384)
        while true {
            let n = read(handle.fileDescriptor, &chunk, chunk.count)
            if n <= 0 {
                if n < 0 && errno == EINTR { continue }
                return
            }
            if buffer.count + n <= 4_194_304 {
                buffer.append(contentsOf: chunk.prefix(n))
            }
        }
    }

    // MARK: - Helpers

    private func errorResult(
        accountID: UUID,
        status: SnapshotStatus,
        message: String,
        httpStatus: Int? = nil,
        prettyJSON: String = "",
        now: Date
    ) -> ConnectionTestResult {
        let snap = BalanceSnapshot(
            accountID: accountID,
            status: status,
            errorMessage: message,
            httpStatusCode: httpStatus,
            rawResponsePreview: prettyJSON.isEmpty ? nil : prettyJSON,
            fetchedAt: now
        )
        return ConnectionTestResult(snapshot: snap, prettyJSON: prettyJSON, discoveredNumericFields: [])
    }
}
