import Foundation

public struct ConnectionTestResult: Sendable {
    public var snapshot: BalanceSnapshot
    public var prettyJSON: String
    public var discoveredNumericFields: [JSONPathExtractor.DiscoveredNumericField]

    public init(
        snapshot: BalanceSnapshot,
        prettyJSON: String,
        discoveredNumericFields: [JSONPathExtractor.DiscoveredNumericField]
    ) {
        self.snapshot = snapshot
        self.prettyJSON = prettyJSON
        self.discoveredNumericFields = discoveredNumericFields
    }
}

public protocol BalanceFetching: Sendable {
    func fetchBalance(for account: TrackedAccount, apiKey: String) async -> BalanceSnapshot
    func testConnection(for account: TrackedAccount, apiKey: String) async -> ConnectionTestResult
}

/// Stateless async HTTP client that executes a `TrackedAccount`'s request and maps its JSON payload
/// into a normalized `BalanceSnapshot`.
public final class BalanceFetcher: BalanceFetching, Sendable {
    private let session: URLSession
    private let subscriptionFetcher: SubscriptionFetcher

    public init(
        session: URLSession = BalanceFetcher.makeDefaultSession(),
        onSubscriptionTokenRefreshed: (@Sendable (UUID, SubscriptionTokenBundle) -> Void)? = nil
    ) {
        self.session = session
        self.subscriptionFetcher = SubscriptionFetcher(
            session: session,
            onTokenRefreshed: onSubscriptionTokenRefreshed
        )
    }

    public static func makeDefaultSession() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 20
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: config)
    }

    public func fetchBalance(for account: TrackedAccount, apiKey: String) async -> BalanceSnapshot {
        await testConnection(for: account, apiKey: apiKey).snapshot
    }

    public func testConnection(for account: TrackedAccount, apiKey: String) async -> ConnectionTestResult {
        if account.isSubscription {
            return await subscriptionFetcher.fetchUsage(for: account, storedSecret: apiKey)
        }
        let now = Date()
        guard let url = URL(string: account.endpointURL.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http" else {
            let snap = BalanceSnapshot(
                accountID: account.id,
                currency: account.defaultCurrency,
                status: .networkError,
                errorMessage: "Invalid endpoint URL.",
                fetchedAt: now
            )
            return ConnectionTestResult(snapshot: snap, prettyJSON: "", discoveredNumericFields: [])
        }

        var request = URLRequest(url: url)
        request.httpMethod = account.method.rawValue
        request.timeoutInterval = 15

        for (header, value) in account.extraHeaders {
            let key = header.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty else { continue }
            request.setValue(value, forHTTPHeaderField: key)
        }

        let trimmedHeaderName = account.authHeaderName.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedHeaderName.isEmpty && !trimmedKey.isEmpty {
            request.setValue("\(account.authHeaderPrefix)\(trimmedKey)", forHTTPHeaderField: trimmedHeaderName)
        }

        if account.method == .post, let body = account.requestBody, !body.isEmpty {
            request.httpBody = body.data(using: .utf8)
            if request.value(forHTTPHeaderField: "Content-Type") == nil {
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            }
        }

        do {
            let (data, response) = try await session.data(for: request)
            let httpResponse = response as? HTTPURLResponse
            let statusCode = httpResponse?.statusCode ?? 0
            let pretty = JSONPathExtractor.prettyPrint(data: data)

            if statusCode == 401 || statusCode == 403 {
                let snap = BalanceSnapshot(
                    accountID: account.id,
                    currency: account.defaultCurrency,
                    status: .authError,
                    errorMessage: "Authentication failed (HTTP \(statusCode)). Check your API key or header format.",
                    httpStatusCode: statusCode,
                    rawResponsePreview: pretty,
                    fetchedAt: now
                )
                return ConnectionTestResult(snapshot: snap, prettyJSON: pretty, discoveredNumericFields: [])
            }

            if statusCode == 402 {
                let snap = BalanceSnapshot(
                    accountID: account.id,
                    remaining: 0,
                    currency: account.defaultCurrency,
                    status: .depleted,
                    errorMessage: "Credits depleted (HTTP 402).",
                    httpStatusCode: statusCode,
                    rawResponsePreview: pretty,
                    fetchedAt: now
                )
                return ConnectionTestResult(snapshot: snap, prettyJSON: pretty, discoveredNumericFields: [])
            }

            guard (200...299).contains(statusCode) else {
                let message = statusCode == 410
                    ? "Endpoint deprecated or removed (HTTP 410) at \(account.hostDisplay)."
                    : "HTTP \(statusCode) from \(account.hostDisplay)."
                let snap = BalanceSnapshot(
                    accountID: account.id,
                    currency: account.defaultCurrency,
                    status: .networkError,
                    errorMessage: message,
                    httpStatusCode: statusCode,
                    rawResponsePreview: pretty,
                    fetchedAt: now
                )
                return ConnectionTestResult(snapshot: snap, prettyJSON: pretty, discoveredNumericFields: [])
            }

            guard let jsonObject = try? JSONSerialization.jsonObject(with: data) else {
                let snap = BalanceSnapshot(
                    accountID: account.id,
                    currency: account.defaultCurrency,
                    status: .parseError,
                    errorMessage: "Response was not valid JSON.",
                    httpStatusCode: statusCode,
                    rawResponsePreview: pretty,
                    fetchedAt: now
                )
                return ConnectionTestResult(snapshot: snap, prettyJSON: pretty, discoveredNumericFields: [])
            }

            let discovered = JSONPathExtractor.discoverNumericFields(in: jsonObject)
            let totalMatch = JSONPathExtractor.extractFirstDouble(from: jsonObject, paths: account.totalPaths)
            let usedMatch = JSONPathExtractor.extractFirstDouble(from: jsonObject, paths: account.usedPaths)
            let directRemainingMatch = JSONPathExtractor.extractFirstDouble(from: jsonObject, paths: account.remainingPaths)
            let currencyMatch = JSONPathExtractor.extractFirstString(from: jsonObject, paths: account.currencyPaths)

            let resolvedCurrency = (currencyMatch?.value ?? account.defaultCurrency).uppercased()

            var resolvedRemaining: Double? = directRemainingMatch?.value
            var matchedPath: String? = directRemainingMatch?.path

            // Compute remaining = total - used when no direct remaining field matched
            if resolvedRemaining == nil, let total = totalMatch?.value, let used = usedMatch?.value {
                resolvedRemaining = max(total - used, 0)
                matchedPath = "\(totalMatch!.path) - \(usedMatch!.path)"
            }

            guard let remaining = resolvedRemaining else {
                let parseMessage: String
                if let used = usedMatch, totalMatch == nil {
                    parseMessage = "Connected (HTTP \(statusCode)), matched usage (\(used.path)) but no remaining balance or credit limit was returned. If this key has no cap, set a limit or pick a field from the inspector below."
                } else {
                    parseMessage = "Connected (HTTP \(statusCode)), but none of the configured JSONPaths matched a balance field. Pick one from the inspector below."
                }
                let snap = BalanceSnapshot(
                    accountID: account.id,
                    total: totalMatch?.value,
                    used: usedMatch?.value,
                    currency: resolvedCurrency,
                    status: .parseError,
                    errorMessage: parseMessage,
                    httpStatusCode: statusCode,
                    rawResponsePreview: pretty,
                    fetchedAt: now
                )
                return ConnectionTestResult(
                    snapshot: snap,
                    prettyJSON: pretty,
                    discoveredNumericFields: discovered
                )
            }

            let computedStatus: SnapshotStatus
            if remaining <= 0.0001 {
                computedStatus = .depleted
            } else if let threshold = account.lowBalanceThreshold, remaining <= threshold {
                computedStatus = .lowBalance
            } else {
                computedStatus = .ok
            }

            let snap = BalanceSnapshot(
                accountID: account.id,
                remaining: remaining,
                total: totalMatch?.value,
                used: usedMatch?.value,
                currency: resolvedCurrency,
                status: computedStatus,
                errorMessage: nil,
                httpStatusCode: statusCode,
                matchedRemainingPath: matchedPath,
                rawResponsePreview: pretty,
                fetchedAt: now
            )

            return ConnectionTestResult(
                snapshot: snap,
                prettyJSON: pretty,
                discoveredNumericFields: discovered
            )
        } catch {
            let snap = BalanceSnapshot(
                accountID: account.id,
                currency: account.defaultCurrency,
                status: .networkError,
                errorMessage: error.localizedDescription,
                fetchedAt: now
            )
            return ConnectionTestResult(snapshot: snap, prettyJSON: "", discoveredNumericFields: [])
        }
    }
}
