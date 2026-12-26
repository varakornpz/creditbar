import Foundation

/// Fetches live quota usage for ChatGPT, Claude, Cursor, and GitHub Copilot subscriptions.
/// Supports OAuth tokens stored in Keychain, local app/CLI auto-detected credentials, and manual tokens,
/// with automatic OAuth token refresh when a refresh token is available.
public final class SubscriptionFetcher: Sendable {
    private let session: URLSession
    private let oauthClient: SubscriptionOAuthClient
    private let onTokenRefreshed: (@Sendable (UUID, SubscriptionTokenBundle) -> Void)?

    public init(
        session: URLSession = BalanceFetcher.makeDefaultSession(),
        onTokenRefreshed: (@Sendable (UUID, SubscriptionTokenBundle) -> Void)? = nil
    ) {
        self.session = session
        self.oauthClient = SubscriptionOAuthClient(session: session)
        self.onTokenRefreshed = onTokenRefreshed
    }

    public func fetchUsage(for account: TrackedAccount, storedSecret: String) async -> ConnectionTestResult {
        let now = Date()
        guard let provider = account.subscriptionProvider else {
            let snap = BalanceSnapshot(
                accountID: account.id,
                status: .parseError,
                errorMessage: "Subscription provider type is missing.",
                fetchedAt: now
            )
            return ConnectionTestResult(snapshot: snap, prettyJSON: "", discoveredNumericFields: [])
        }

        guard var bundle = resolveCredentials(for: account, provider: provider, storedSecret: storedSecret) else {
            let hint: String
            switch account.subscriptionAuthMode ?? .oauth {
            case .localApp:
                hint = "Could not find local \(provider.localSourceDescription). Sign in with \(provider.displayName) or switch to Browser Sign-In."
            case .oauth:
                hint = "Not signed in to \(provider.displayName). Open Edit to sign in."
            case .manualToken:
                hint = "No access token saved for \(provider.displayName)."
            }
            let snap = BalanceSnapshot(
                accountID: account.id,
                status: .authError,
                errorMessage: hint,
                fetchedAt: now
            )
            return ConnectionTestResult(snapshot: snap, prettyJSON: "", discoveredNumericFields: [])
        }

        // Proactively refresh expiring OAuth token if we have a refresh token
        if bundle.isExpiringSoon, bundle.refreshToken != nil {
            if let renewed = try? await oauthClient.refreshToken(provider: provider, bundle: bundle) {
                bundle = renewed
                onTokenRefreshed?(account.id, renewed)
            }
        }

        let firstAttempt = await performFetch(provider: provider, account: account, bundle: bundle, now: now)

        // Retry once after token refresh on HTTP 401/403 when a refresh token is available
        if firstAttempt.snapshot.status == .authError,
           bundle.refreshToken != nil,
           let renewed = try? await oauthClient.refreshToken(provider: provider, bundle: bundle) {
            onTokenRefreshed?(account.id, renewed)
            return await performFetch(provider: provider, account: account, bundle: renewed, now: Date())
        }

        return firstAttempt
    }

    private func resolveCredentials(
        for account: TrackedAccount,
        provider: SubscriptionProvider,
        storedSecret: String
    ) -> SubscriptionTokenBundle? {
        let mode = account.subscriptionAuthMode ?? .oauth
        if mode == .localApp {
            if let detected = LocalCredentialDetector.detect(provider: provider) {
                return detected.tokenBundle
            }
            return SubscriptionTokenBundle.decode(from: storedSecret)
        }
        if let decoded = SubscriptionTokenBundle.decode(from: storedSecret) {
            return decoded
        }
        return LocalCredentialDetector.detect(provider: provider)?.tokenBundle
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
        case .cursor:
            return await fetchCursor(account: account, bundle: bundle, now: now)
        case .copilot:
            return await fetchCopilot(account: account, bundle: bundle, now: now)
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
                return errorResult(
                    accountID: account.id,
                    status: .authError,
                    message: "ChatGPT session expired (HTTP \(status)). Sign in again in Edit.",
                    httpStatus: status,
                    prettyJSON: pretty,
                    now: now
                )
            }
            guard (200...299).contains(status) else {
                return errorResult(
                    accountID: account.id,
                    status: .networkError,
                    message: "ChatGPT returned HTTP \(status).",
                    httpStatus: status,
                    prettyJSON: pretty,
                    now: now
                )
            }

            var headers: [String: String] = [:]
            if let allHeaders = http?.allHeaderFields {
                for (k, v) in allHeaders {
                    if let ks = k as? String, let vs = v as? String {
                        headers[ks] = vs
                    }
                }
            }

            let snap = SubscriptionUsageParser.parseChatGPTUsage(
                data: data,
                httpStatusCode: status,
                headers: headers,
                account: account,
                now: now
            )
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
                return errorResult(
                    accountID: account.id,
                    status: .authError,
                    message: "Claude session expired or missing OAuth scope (HTTP \(status)). Sign in again in Edit.",
                    httpStatus: status,
                    prettyJSON: pretty,
                    now: now
                )
            }
            guard (200...299).contains(status) else {
                return errorResult(
                    accountID: account.id,
                    status: .networkError,
                    message: "Claude returned HTTP \(status).",
                    httpStatus: status,
                    prettyJSON: pretty,
                    now: now
                )
            }

            let planName = await fetchClaudePlanName(accessToken: bundle.accessToken)
            let snap = SubscriptionUsageParser.parseClaudeUsage(
                data: data,
                planName: planName,
                httpStatusCode: status,
                account: account,
                now: now
            )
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
        // Primary: REST usage-summary using session cookie derived from JWT sub + accessToken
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
                    let snap = SubscriptionUsageParser.parseCursorUsage(
                        data: data,
                        httpStatusCode: status,
                        account: account,
                        now: now
                    )
                    if snap.hasQuotaWindows {
                        return ConnectionTestResult(snapshot: snap, prettyJSON: pretty, discoveredNumericFields: [])
                    }
                } else if status == 401 || status == 403 {
                    return errorResult(
                        accountID: account.id,
                        status: .authError,
                        message: "Cursor session expired (HTTP \(status)). Sign in again in Edit.",
                        httpStatus: status,
                        prettyJSON: pretty,
                        now: now
                    )
                }
            }
        }

        // Fallback: Connect RPC GetCurrentPeriodUsage with Bearer token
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
                return errorResult(
                    accountID: account.id,
                    status: .authError,
                    message: "Cursor authentication failed (HTTP \(status)). Sign in again.",
                    httpStatus: status,
                    prettyJSON: pretty,
                    now: now
                )
            }
            guard (200...299).contains(status) else {
                return errorResult(
                    accountID: account.id,
                    status: .networkError,
                    message: "Cursor returned HTTP \(status).",
                    httpStatus: status,
                    prettyJSON: pretty,
                    now: now
                )
            }
            let snap = SubscriptionUsageParser.parseCursorUsage(
                data: data,
                httpStatusCode: status,
                account: account,
                now: now
            )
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
                return errorResult(
                    accountID: account.id,
                    status: .authError,
                    message: "GitHub Copilot token rejected (HTTP \(status)). Sign in again.",
                    httpStatus: status,
                    prettyJSON: pretty,
                    now: now
                )
            }
            guard (200...299).contains(status) else {
                return errorResult(
                    accountID: account.id,
                    status: .networkError,
                    message: "GitHub returned HTTP \(status).",
                    httpStatus: status,
                    prettyJSON: pretty,
                    now: now
                )
            }

            let snap = SubscriptionUsageParser.parseCopilotUsage(
                data: data,
                httpStatusCode: status,
                account: account,
                now: now
            )
            return ConnectionTestResult(snapshot: snap, prettyJSON: pretty, discoveredNumericFields: [])
        } catch {
            return errorResult(accountID: account.id, status: .networkError, message: error.localizedDescription, now: now)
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
