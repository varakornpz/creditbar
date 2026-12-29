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
        onSubscriptionTokenRefreshed: (@Sendable (UUID, String, SubscriptionTokenBundle) -> Void)? = nil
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
        if let adminProvider = Self.adminCostProvider(for: account) {
            return await fetchAdminCostReport(for: account, apiKey: apiKey, provider: adminProvider)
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

        if account.hasOriginMismatchForSensitiveConfig {
            let snap = BalanceSnapshot(
                accountID: account.id,
                currency: account.defaultCurrency,
                status: .networkError,
                errorMessage: "Private headers, request body, or query credentials were bound to a different host. Re-enter them for this endpoint.",
                fetchedAt: now
            )
            return ConnectionTestResult(snapshot: snap, prettyJSON: "", discoveredNumericFields: [])
        }

        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasSensitiveRequestPayload = !trimmedKey.isEmpty || !account.sensitiveRequestConfig.isEmpty
        if hasSensitiveRequestPayload && !Self.isSecureEndpointForSecret(url) {
            let snap = BalanceSnapshot(
                accountID: account.id,
                currency: account.defaultCurrency,
                status: .networkError,
                errorMessage: "Refused to send credentials or private request configuration over insecure HTTP. Use HTTPS (or localhost for local proxies).",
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

            var resolvedCurrency = (currencyMatch?.value ?? account.defaultCurrency).uppercased()
            var resolvedRemaining: Double? = directRemainingMatch?.value
            var matchedPath: String? = directRemainingMatch?.path

            // DeepSeek returns a `balance_infos` array that may contain both CNY and USD wallets
            // in arbitrary order. Match the user's selected currency (falling back to any positive entry)
            // unless the user explicitly customized the JSONPath away from `balance_infos[0]`.
            if account.presetID == "deepseek",
               account.remainingPaths.first?.hasPrefix("balance_infos[0]") ?? true,
               let smartMatch = Self.resolveDeepSeekBalanceInfo(
                   from: jsonObject,
                   preferredCurrency: account.defaultCurrency
               ) {
                resolvedRemaining = smartMatch.remaining
                resolvedCurrency = smartMatch.currency
                matchedPath = smartMatch.path
            }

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

    // MARK: - DeepSeek Multi-Currency Selection

    /// Selects the most appropriate wallet entry from DeepSeek's `balance_infos` array:
    /// 1. Matches `preferredCurrency` (case-insensitive) when present.
    /// 2. Otherwise prefers the first positive-balance wallet (e.g. a CNY-only account when default is USD).
    /// 3. Falls back to `balance_infos[0]`.
    public static func resolveDeepSeekBalanceInfo(
        from jsonObject: Any,
        preferredCurrency: String
    ) -> (remaining: Double, currency: String, path: String)? {
        guard let root = jsonObject as? [String: Any],
              let infos = root["balance_infos"] as? [[String: Any]],
              !infos.isEmpty else {
            return nil
        }

        let target = preferredCurrency.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        var parsed: [(index: Int, remaining: Double, currency: String)] = []
        for (idx, item) in infos.enumerated() {
            guard let balance = parseNumericAmount(item["total_balance"]), balance.isFinite else { continue }
            let currency = (item["currency"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .uppercased()
            parsed.append((idx, balance, (currency?.isEmpty == false ? currency! : target)))
        }
        guard !parsed.isEmpty else { return nil }

        let chosen = parsed.first(where: { $0.currency == target })
            ?? parsed.first(where: { $0.remaining > 0.0001 })
            ?? parsed[0]
        return (chosen.remaining, chosen.currency, "balance_infos[\(chosen.index)].total_balance")
    }

    /// Requires HTTPS whenever sending credentials to any non-loopback host.
    public static func isSecureEndpointForSecret(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(),
              let host = url.host?.lowercased(),
              !host.isEmpty else {
            return false
        }
        if scheme == "https" {
            return true
        }
        if scheme == "http" && (host == "localhost" || host == "127.0.0.1" || host == "::1") {
            return true
        }
        return false
    }

    // MARK: - Official Organization Admin Cost APIs (OpenAI & Anthropic)

    public struct AdminCostsPageParseResult: Equatable, Sendable {
        public let spendUSD: Double
        public let currency: String
        public let nextPage: String?
        public let bucketCount: Int
        public let hasMore: Bool
        public let hasMalformedAmount: Bool

        public init(
            spendUSD: Double,
            currency: String,
            nextPage: String?,
            bucketCount: Int,
            hasMore: Bool = false,
            hasMalformedAmount: Bool = false
        ) {
            self.spendUSD = spendUSD
            self.currency = currency
            self.nextPage = nextPage
            self.bucketCount = bucketCount
            self.hasMore = hasMore
            self.hasMalformedAmount = hasMalformedAmount
        }
    }

    private enum AdminCostProvider {
        case openAI
        case anthropic

        var displayName: String {
            switch self {
            case .openAI: return "OpenAI"
            case .anthropic: return "Anthropic"
            }
        }

        var officialHost: String {
            switch self {
            case .openAI: return "api.openai.com"
            case .anthropic: return "api.anthropic.com"
            }
        }

        var authErrorHint: String {
            switch self {
            case .openAI:
                return "OpenAI Costs API requires an Organization Admin key (sk-admin-...) from platform.openai.com/settings/organization/admin-keys."
            case .anthropic:
                return "Claude Cost Report API requires an Organization Admin key (sk-ant-admin-...) from platform.claude.com/settings/admin-keys."
            }
        }
    }

    private static func adminCostProvider(for account: TrackedAccount) -> AdminCostProvider? {
        guard !account.isSubscription else { return nil }
        if account.presetID == "openai-admin-costs"
            || account.endpointURL.localizedCaseInsensitiveContains("/v1/organization/costs") {
            return .openAI
        }
        if account.presetID == "anthropic-admin-costs"
            || account.endpointURL.localizedCaseInsensitiveContains("/v1/organizations/cost_report") {
            return .anthropic
        }
        return nil
    }

    /// Returns midnight UTC on the 1st day of the current UTC month (used as `start_time` / `starting_at`).
    public static func startOfCurrentUTCMonth(now: Date = Date()) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        let components = calendar.dateComponents([.year, .month], from: now)
        return calendar.date(from: DateComponents(year: components.year, month: components.month, day: 1)) ?? now
    }

    /// Parses one page from OpenAI's `GET /v1/organization/costs` response.
    /// OpenAI returns `data[*].results[*].amount.value` directly in USD dollars.
    public static func parseOpenAIAdminCostsPage(from jsonObject: Any) -> AdminCostsPageParseResult? {
        guard let root = jsonObject as? [String: Any],
              let buckets = root["data"] as? [Any] else {
            return nil
        }
        var totalUSD = 0.0
        var currency = "USD"
        var hasMalformedAmount = false
        for rawBucket in buckets {
            guard let bucket = rawBucket as? [String: Any] else {
                hasMalformedAmount = true
                continue
            }
            guard let rawResults = bucket["results"] else { continue }
            guard let results = rawResults as? [Any] else {
                hasMalformedAmount = true
                continue
            }
            for rawResult in results {
                guard let result = rawResult as? [String: Any],
                      let amount = result["amount"] as? [String: Any],
                      let rawValue = amount["value"],
                      !(rawValue is NSNull),
                      let value = parseNumericAmount(rawValue),
                      value.isFinite else {
                    hasMalformedAmount = true
                    continue
                }
                totalUSD += value
                if let curr = amount["currency"] as? String, !curr.isEmpty {
                    currency = curr.uppercased()
                }
            }
        }
        let hasMore = (root["has_more"] as? Bool) ?? false
        let rawNext = (root["next_page"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let nextPage = (hasMore && !(rawNext?.isEmpty ?? true)) ? rawNext : nil
        return AdminCostsPageParseResult(
            spendUSD: totalUSD,
            currency: currency,
            nextPage: nextPage,
            bucketCount: buckets.count,
            hasMore: hasMore,
            hasMalformedAmount: hasMalformedAmount
        )
    }

    /// Parses one page from Anthropic's `GET /v1/organizations/cost_report` response.
    /// Anthropic returns `data[*].results[*].amount` as a decimal string in lowest currency units
    /// (cents for USD — e.g. `"125.50"` = `$1.255`), so each result is divided by `100.0`.
    public static func parseAnthropicAdminCostsPage(from jsonObject: Any) -> AdminCostsPageParseResult? {
        guard let root = jsonObject as? [String: Any],
              let buckets = root["data"] as? [Any] else {
            return nil
        }
        var totalUSD = 0.0
        var currency = "USD"
        var hasMalformedAmount = false
        for rawBucket in buckets {
            guard let bucket = rawBucket as? [String: Any] else {
                hasMalformedAmount = true
                continue
            }
            guard let rawResults = bucket["results"] else { continue }
            guard let results = rawResults as? [Any] else {
                hasMalformedAmount = true
                continue
            }
            for rawResult in results {
                guard let result = rawResult as? [String: Any],
                      let rawAmount = result["amount"],
                      !(rawAmount is NSNull),
                      let cents = parseNumericAmount(rawAmount),
                      cents.isFinite else {
                    hasMalformedAmount = true
                    continue
                }
                totalUSD += cents / 100.0
                if let curr = result["currency"] as? String, !curr.isEmpty {
                    currency = curr.uppercased()
                }
            }
        }
        let hasMore = (root["has_more"] as? Bool) ?? false
        let rawNext = (root["next_page"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let nextPage = (hasMore && !(rawNext?.isEmpty ?? true)) ? rawNext : nil
        return AdminCostsPageParseResult(
            spendUSD: totalUSD,
            currency: currency,
            nextPage: nextPage,
            bucketCount: buckets.count,
            hasMore: hasMore,
            hasMalformedAmount: hasMalformedAmount
        )
    }

    /// Builds a normalized `BalanceSnapshot` from a Month-to-Date spend total.
    /// - When `account.referenceBudget` is set: computes `remaining = max(budget - spend, 0)`,
    ///   populates `total = budget` and `used = spend`, and applies low-balance / depleted alerts.
    /// - When `account.referenceBudget` is nil: stores `used = spend` and `remaining = spend`
    ///   with `status = .ok` (never flagging `$0.00` on day 1 of the month as depleted).
    public static func makeAdminCostSnapshot(
        account: TrackedAccount,
        monthlySpend: Double,
        currency: String = "USD",
        httpStatusCode: Int? = 200,
        rawResponsePreview: String? = nil,
        fetchedAt: Date = Date()
    ) -> BalanceSnapshot {
        let clampedSpend = max(monthlySpend, 0)
        if let budget = account.referenceBudget, budget > 0 {
            let remaining = max(budget - clampedSpend, 0)
            let status: SnapshotStatus
            if remaining <= 0.0001 {
                status = .depleted
            } else if let threshold = account.lowBalanceThreshold, remaining <= threshold {
                status = .lowBalance
            } else {
                status = .ok
            }
            return BalanceSnapshot(
                accountID: account.id,
                remaining: remaining,
                total: budget,
                used: clampedSpend,
                currency: currency.uppercased(),
                status: status,
                errorMessage: nil,
                httpStatusCode: httpStatusCode,
                matchedRemainingPath: "MTD budget - spend",
                rawResponsePreview: rawResponsePreview,
                fetchedAt: fetchedAt,
                extraSpendText: nil
            )
        }

        return BalanceSnapshot(
            accountID: account.id,
            remaining: clampedSpend,
            total: nil,
            used: clampedSpend,
            currency: currency.uppercased(),
            status: .ok,
            errorMessage: nil,
            httpStatusCode: httpStatusCode,
            matchedRemainingPath: "MTD spend",
            rawResponsePreview: rawResponsePreview,
            fetchedAt: fetchedAt,
            extraSpendText: "MTD spend"
        )
    }

    private static func parseNumericAmount(_ raw: Any?) -> Double? {
        guard let raw else { return nil }
        if let num = raw as? NSNumber {
            if CFGetTypeID(num) == CFBooleanGetTypeID() {
                return nil
            }
            return num.doubleValue
        }
        if let str = raw as? String {
            return Double(str.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return nil
    }

    private func fetchAdminCostReport(
        for account: TrackedAccount,
        apiKey: String,
        provider: AdminCostProvider
    ) async -> ConnectionTestResult {
        let now = Date()
        guard let baseURL = URL(string: account.endpointURL.trimmingCharacters(in: .whitespacesAndNewlines)),
              let host = baseURL.host?.lowercased(),
              Self.isSecureEndpointForSecret(baseURL) else {
            let snap = BalanceSnapshot(
                accountID: account.id,
                currency: account.defaultCurrency,
                status: .networkError,
                errorMessage: "Admin Cost API requires a valid HTTPS endpoint URL.",
                fetchedAt: now
            )
            return ConnectionTestResult(snapshot: snap, prettyJSON: "", discoveredNumericFields: [])
        }

        let isAllowedAdminHost = host == provider.officialHost || host == "localhost" || host == "127.0.0.1"
        guard isAllowedAdminHost else {
            let snap = BalanceSnapshot(
                accountID: account.id,
                currency: account.defaultCurrency,
                status: .authError,
                errorMessage: "Refused to send \(provider.displayName) Admin key to untrusted host \(host). Expected \(provider.officialHost).",
                fetchedAt: now
            )
            return ConnectionTestResult(snapshot: snap, prettyJSON: "", discoveredNumericFields: [])
        }

        let monthStart = Self.startOfCurrentUTCMonth(now: now)
        let isoFormatter = ISO8601DateFormatter()
        isoFormatter.formatOptions = [.withInternetDateTime]
        isoFormatter.timeZone = TimeZone(secondsFromGMT: 0)

        var totalSpendUSD = 0.0
        var resolvedCurrency = account.defaultCurrency.uppercased()
        var lastPrettyJSON = ""
        var lastStatusCode = 200
        var nextPageToken: String? = nil
        var seenPages: Set<String> = []
        var didCompleteAllPages = false
        var incompleteReason: String? = nil
        let maxPages = 5

        for pageIndex in 0..<maxPages {
            guard var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else {
                let snap = BalanceSnapshot(
                    accountID: account.id,
                    currency: account.defaultCurrency,
                    status: .networkError,
                    errorMessage: "Could not build billing query URL.",
                    fetchedAt: now
                )
                return ConnectionTestResult(snapshot: snap, prettyJSON: "", discoveredNumericFields: [])
            }

            var items = components.queryItems ?? []
            func setQueryIfMissing(_ name: String, value: String) {
                if !items.contains(where: { $0.name == name }) {
                    items.append(URLQueryItem(name: name, value: value))
                }
            }

            switch provider {
            case .openAI:
                setQueryIfMissing("start_time", value: String(Int(monthStart.timeIntervalSince1970)))
                setQueryIfMissing("bucket_width", value: "1d")
                setQueryIfMissing("limit", value: "31")
            case .anthropic:
                setQueryIfMissing("starting_at", value: isoFormatter.string(from: monthStart))
                setQueryIfMissing("bucket_width", value: "1d")
                setQueryIfMissing("limit", value: "31")
            }

            items.removeAll { $0.name == "page" }
            if let token = nextPageToken {
                items.append(URLQueryItem(name: "page", value: token))
            }
            components.queryItems = items

            guard let requestURL = components.url else {
                let snap = BalanceSnapshot(
                    accountID: account.id,
                    currency: account.defaultCurrency,
                    status: .networkError,
                    errorMessage: "Invalid billing query URL.",
                    fetchedAt: now
                )
                return ConnectionTestResult(snapshot: snap, prettyJSON: "", discoveredNumericFields: [])
            }

            var request = URLRequest(url: requestURL)
            request.httpMethod = "GET"
            request.timeoutInterval = 15

            for (header, value) in account.extraHeaders {
                let key = header.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !key.isEmpty else { continue }
                request.setValue(value, forHTTPHeaderField: key)
            }
            if provider == .anthropic && request.value(forHTTPHeaderField: "anthropic-version") == nil {
                request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            }

            let trimmedHeaderName = account.authHeaderName.trimmingCharacters(in: .whitespacesAndNewlines)
            let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedHeaderName.isEmpty && !trimmedKey.isEmpty {
                request.setValue("\(account.authHeaderPrefix)\(trimmedKey)", forHTTPHeaderField: trimmedHeaderName)
            }

            do {
                let (data, response) = try await session.data(for: request)
                let httpResponse = response as? HTTPURLResponse
                let statusCode = httpResponse?.statusCode ?? 0
                let pretty = JSONPathExtractor.prettyPrint(data: data)
                lastPrettyJSON = pretty
                lastStatusCode = statusCode

                if statusCode == 401 || statusCode == 403 {
                    let snap = BalanceSnapshot(
                        accountID: account.id,
                        currency: account.defaultCurrency,
                        status: .authError,
                        errorMessage: "Authentication failed (HTTP \(statusCode)). \(provider.authErrorHint)",
                        httpStatusCode: statusCode,
                        rawResponsePreview: pretty,
                        fetchedAt: now
                    )
                    return ConnectionTestResult(snapshot: snap, prettyJSON: pretty, discoveredNumericFields: [])
                }

                guard (200...299).contains(statusCode) else {
                    let snap = BalanceSnapshot(
                        accountID: account.id,
                        currency: account.defaultCurrency,
                        status: .networkError,
                        errorMessage: "HTTP \(statusCode) from \(account.hostDisplay).",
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

                let parsed: AdminCostsPageParseResult?
                switch provider {
                case .openAI:
                    parsed = Self.parseOpenAIAdminCostsPage(from: jsonObject)
                case .anthropic:
                    parsed = Self.parseAnthropicAdminCostsPage(from: jsonObject)
                }

                guard let page = parsed else {
                    let snap = BalanceSnapshot(
                        accountID: account.id,
                        currency: account.defaultCurrency,
                        status: .parseError,
                        errorMessage: "Unexpected cost report response format (missing `data` array).",
                        httpStatusCode: statusCode,
                        rawResponsePreview: pretty,
                        fetchedAt: now
                    )
                    return ConnectionTestResult(snapshot: snap, prettyJSON: pretty, discoveredNumericFields: [])
                }

                if page.hasMalformedAmount {
                    let snap = BalanceSnapshot(
                        accountID: account.id,
                        currency: page.currency,
                        status: .parseError,
                        errorMessage: "Cost report contained an unparseable amount value; total was withheld.",
                        httpStatusCode: statusCode,
                        rawResponsePreview: pretty,
                        fetchedAt: now
                    )
                    return ConnectionTestResult(snapshot: snap, prettyJSON: pretty, discoveredNumericFields: [])
                }

                totalSpendUSD += page.spendUSD
                resolvedCurrency = page.currency

                if !page.hasMore {
                    didCompleteAllPages = true
                    break
                }

                guard let next = page.nextPage else {
                    incompleteReason = "Cost report reported more pages (`has_more: true`) without a `next_page` cursor."
                    break
                }

                if seenPages.contains(next) {
                    incompleteReason = "Cost report pagination returned a duplicate cursor (`\(next)`)."
                    break
                }

                if pageIndex == maxPages - 1 {
                    incompleteReason = "Cost report exceeded \(maxPages) pages and is incomplete; partial spend total was withheld."
                    break
                }

                seenPages.insert(next)
                nextPageToken = next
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

        if !didCompleteAllPages {
            let snap = BalanceSnapshot(
                accountID: account.id,
                currency: resolvedCurrency,
                status: .parseError,
                errorMessage: incompleteReason ?? "Monthly cost report could not be read completely.",
                httpStatusCode: lastStatusCode,
                rawResponsePreview: lastPrettyJSON,
                fetchedAt: now
            )
            return ConnectionTestResult(snapshot: snap, prettyJSON: lastPrettyJSON, discoveredNumericFields: [])
        }

        let snap = Self.makeAdminCostSnapshot(
            account: account,
            monthlySpend: totalSpendUSD,
            currency: resolvedCurrency,
            httpStatusCode: lastStatusCode,
            rawResponsePreview: lastPrettyJSON,
            fetchedAt: now
        )
        return ConnectionTestResult(
            snapshot: snap,
            prettyJSON: lastPrettyJSON,
            discoveredNumericFields: []
        )
    }
}
