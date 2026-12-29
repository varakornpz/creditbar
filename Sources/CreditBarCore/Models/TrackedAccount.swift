import CryptoKit
import Foundation

/// Sensitive custom request configuration (non-allowlisted HTTP headers, custom POST bodies,
/// and sensitive URL query parameters) persisted in macOS Keychain rather than plaintext JSON.
public struct SensitiveRequestConfig: Codable, Equatable, Sendable {
    public var extraHeaders: [String: String]
    public var requestBody: String?
    public var sensitiveQueryItems: [String: String]

    public init(
        extraHeaders: [String: String] = [:],
        requestBody: String? = nil,
        sensitiveQueryItems: [String: String] = [:]
    ) {
        self.extraHeaders = extraHeaders
        self.requestBody = requestBody
        self.sensitiveQueryItems = sensitiveQueryItems
    }

    private enum CodingKeys: String, CodingKey {
        case extraHeaders, requestBody, sensitiveQueryItems
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        extraHeaders = try c.decodeIfPresent([String: String].self, forKey: .extraHeaders) ?? [:]
        requestBody = try c.decodeIfPresent(String.self, forKey: .requestBody)
        sensitiveQueryItems = try c.decodeIfPresent([String: String].self, forKey: .sensitiveQueryItems) ?? [:]
    }

    public var isEmpty: Bool {
        extraHeaders.isEmpty
            && PresetCatalog.isSafePlaintextRequestBody(requestBody)
            && sensitiveQueryItems.isEmpty
    }
}

/// A user-configured provider account tracked by CreditBar.
/// Supports both prepaid/pay-as-you-go API credit accounts and consumer/developer AI subscriptions.
/// Secrets (API keys or OAuth tokens) are never stored in this struct; they live in the Keychain keyed by `id`.
public struct TrackedAccount: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var displayName: String
    public var presetID: String
    public var category: String
    public var iconName: String?
    public var iconSymbol: String
    public var accentHex: String

    // Account billing model
    public var kind: AccountKind
    public var subscriptionProvider: SubscriptionProvider?
    public var subscriptionAuthMode: SubscriptionAuthMode?
    public var accountEmail: String?

    // Endpoint & Request configuration (used by API credit accounts; informational for subscriptions)
    public var method: HTTPMethod
    public var endpointURL: String
    public var authHeaderName: String
    public var authHeaderPrefix: String
    public var extraHeaders: [String: String]
    public var requestBody: String?
    /// Normalized endpoint origin (`scheme://host[:port]`) to which sensitive headers/body/query items are bound.
    public var sensitiveConfigOrigin: String?

    // JSONPath extraction rules (API credits)
    public var remainingPaths: [String]
    public var totalPaths: [String]
    public var usedPaths: [String]
    public var currencyPaths: [String]
    public var defaultCurrency: String

    // User preferences
    public var isEnabled: Bool
    public var isPinnedToMenuBar: Bool
    /// For API credits: currency threshold (e.g. 2.00 USD). For subscriptions: remaining percentage threshold (e.g. 15%).
    public var lowBalanceThreshold: Double?
    /// Optional user-defined reference budget for open-ended prepaid wallets (used only to draw a gauge bar).
    public var referenceBudget: Double?
    /// Quota window IDs the user chose to hide on the bar, popover, and widgets (empty = show all).
    public var hiddenQuotaWindowIDs: [String]
    /// Per-service toggle for showing extra/overage spend line (subscriptions).
    public var showExtraSpend: Bool
    /// Per-service toggle for showing daily burn rate & runway (API credits).
    public var showBurnRate: Bool
    public var sortOrder: Int
    public var createdAt: Date

    public init(
        id: UUID = UUID(),
        displayName: String,
        presetID: String,
        category: String = "Custom",
        iconName: String? = nil,
        iconSymbol: String = "creditcard",
        accentHex: String = "#10B981",
        kind: AccountKind = .apiCredit,
        subscriptionProvider: SubscriptionProvider? = nil,
        subscriptionAuthMode: SubscriptionAuthMode? = nil,
        accountEmail: String? = nil,
        method: HTTPMethod = .get,
        endpointURL: String,
        authHeaderName: String = "Authorization",
        authHeaderPrefix: String = "Bearer ",
        extraHeaders: [String: String] = ["Accept": "application/json"],
        requestBody: String? = nil,
        sensitiveConfigOrigin: String? = nil,
        remainingPaths: [String] = ["balance"],
        totalPaths: [String] = [],
        usedPaths: [String] = [],
        currencyPaths: [String] = [],
        defaultCurrency: String = "USD",
        isEnabled: Bool = true,
        isPinnedToMenuBar: Bool = false,
        lowBalanceThreshold: Double? = 2.0,
        referenceBudget: Double? = nil,
        hiddenQuotaWindowIDs: [String] = [],
        showExtraSpend: Bool = true,
        showBurnRate: Bool = true,
        sortOrder: Int = 0,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.displayName = displayName
        self.presetID = presetID
        self.category = category
        self.iconName = iconName
        self.iconSymbol = iconSymbol
        self.accentHex = accentHex
        self.kind = kind
        self.subscriptionProvider = subscriptionProvider
        self.subscriptionAuthMode = subscriptionAuthMode
        self.accountEmail = accountEmail
        self.method = method
        self.endpointURL = endpointURL
        self.authHeaderName = authHeaderName
        self.authHeaderPrefix = authHeaderPrefix
        self.extraHeaders = extraHeaders
        self.requestBody = requestBody
        let hasSensitive = !PresetCatalog.sensitiveHeadersOnly(extraHeaders).isEmpty
            || !PresetCatalog.isSafePlaintextRequestBody(requestBody)
            || !PresetCatalog.sensitiveQueryItems(in: endpointURL).isEmpty
        self.sensitiveConfigOrigin = sensitiveConfigOrigin ?? (hasSensitive ? Self.endpointOrigin(for: endpointURL) : nil)
        self.remainingPaths = remainingPaths
        self.totalPaths = totalPaths
        self.usedPaths = usedPaths
        self.currencyPaths = currencyPaths
        self.defaultCurrency = defaultCurrency
        self.isEnabled = isEnabled
        self.isPinnedToMenuBar = isPinnedToMenuBar
        self.lowBalanceThreshold = lowBalanceThreshold
        self.referenceBudget = referenceBudget
        self.hiddenQuotaWindowIDs = hiddenQuotaWindowIDs
        self.showExtraSpend = showExtraSpend
        self.showBurnRate = showBurnRate
        self.sortOrder = sortOrder
        self.createdAt = createdAt
    }

    private enum CodingKeys: String, CodingKey {
        case id, displayName, presetID, category, iconName, iconSymbol, accentHex
        case kind, subscriptionProvider, subscriptionAuthMode, accountEmail
        case method, endpointURL, authHeaderName, authHeaderPrefix, extraHeaders, requestBody, sensitiveConfigOrigin
        case remainingPaths, totalPaths, usedPaths, currencyPaths, defaultCurrency
        case isEnabled, isPinnedToMenuBar, lowBalanceThreshold, referenceBudget, hiddenQuotaWindowIDs, showExtraSpend, showBurnRate, sortOrder, createdAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        displayName = try c.decode(String.self, forKey: .displayName)
        presetID = try c.decode(String.self, forKey: .presetID)
        category = try c.decodeIfPresent(String.self, forKey: .category) ?? "Custom"
        iconName = try c.decodeIfPresent(String.self, forKey: .iconName)
        iconSymbol = try c.decodeIfPresent(String.self, forKey: .iconSymbol) ?? "creditcard"
        accentHex = try c.decodeIfPresent(String.self, forKey: .accentHex) ?? "#10B981"
        kind = try c.decodeIfPresent(AccountKind.self, forKey: .kind) ?? .apiCredit
        subscriptionProvider = try c.decodeIfPresent(SubscriptionProvider.self, forKey: .subscriptionProvider)
        subscriptionAuthMode = try c.decodeIfPresent(SubscriptionAuthMode.self, forKey: .subscriptionAuthMode)
        accountEmail = try c.decodeIfPresent(String.self, forKey: .accountEmail)
        method = try c.decodeIfPresent(HTTPMethod.self, forKey: .method) ?? .get
        endpointURL = try c.decodeIfPresent(String.self, forKey: .endpointURL) ?? ""
        authHeaderName = try c.decodeIfPresent(String.self, forKey: .authHeaderName) ?? "Authorization"
        authHeaderPrefix = try c.decodeIfPresent(String.self, forKey: .authHeaderPrefix) ?? "Bearer "
        extraHeaders = try c.decodeIfPresent([String: String].self, forKey: .extraHeaders) ?? ["Accept": "application/json"]
        requestBody = try c.decodeIfPresent(String.self, forKey: .requestBody)
        let decodedOrigin = try c.decodeIfPresent(String.self, forKey: .sensitiveConfigOrigin)
        let hasSensitive = !PresetCatalog.sensitiveHeadersOnly(extraHeaders).isEmpty
            || !PresetCatalog.isSafePlaintextRequestBody(requestBody)
            || !PresetCatalog.sensitiveQueryItems(in: endpointURL).isEmpty
        sensitiveConfigOrigin = decodedOrigin ?? (hasSensitive ? Self.endpointOrigin(for: endpointURL) : nil)
        remainingPaths = try c.decodeIfPresent([String].self, forKey: .remainingPaths) ?? []
        totalPaths = try c.decodeIfPresent([String].self, forKey: .totalPaths) ?? []
        usedPaths = try c.decodeIfPresent([String].self, forKey: .usedPaths) ?? []
        currencyPaths = try c.decodeIfPresent([String].self, forKey: .currencyPaths) ?? []
        defaultCurrency = try c.decodeIfPresent(String.self, forKey: .defaultCurrency) ?? "USD"
        isEnabled = try c.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        isPinnedToMenuBar = try c.decodeIfPresent(Bool.self, forKey: .isPinnedToMenuBar) ?? false
        lowBalanceThreshold = try c.decodeIfPresent(Double.self, forKey: .lowBalanceThreshold)
        referenceBudget = try c.decodeIfPresent(Double.self, forKey: .referenceBudget)
        hiddenQuotaWindowIDs = try c.decodeIfPresent([String].self, forKey: .hiddenQuotaWindowIDs) ?? []
        showExtraSpend = try c.decodeIfPresent(Bool.self, forKey: .showExtraSpend) ?? true
        showBurnRate = try c.decodeIfPresent(Bool.self, forKey: .showBurnRate) ?? true
        sortOrder = try c.decodeIfPresent(Int.self, forKey: .sortOrder) ?? 0
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
    }

    public static func from(preset: ProviderPreset, displayName: String? = nil, sortOrder: Int = 0) -> TrackedAccount {
        TrackedAccount(
            displayName: displayName?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
                ? displayName!
                : preset.name,
            presetID: preset.id,
            category: preset.category,
            iconName: preset.iconName,
            iconSymbol: preset.iconSymbol,
            accentHex: preset.accentHex,
            kind: .apiCredit,
            method: preset.method,
            endpointURL: preset.endpointURL,
            authHeaderName: preset.authHeaderName,
            authHeaderPrefix: preset.authHeaderPrefix,
            extraHeaders: preset.extraHeaders,
            requestBody: preset.requestBody,
            remainingPaths: preset.remainingPaths,
            totalPaths: preset.totalPaths,
            usedPaths: preset.usedPaths,
            currencyPaths: preset.currencyPaths,
            defaultCurrency: preset.defaultCurrency,
            sortOrder: sortOrder
        )
    }

    public static func subscription(
        id: UUID = UUID(),
        provider: SubscriptionProvider,
        displayName: String? = nil,
        authMode: SubscriptionAuthMode = .oauth,
        accountEmail: String? = nil,
        isEnabled: Bool = true,
        isPinnedToMenuBar: Bool = false,
        lowQuotaThresholdPercent: Double? = 15.0,
        hiddenQuotaWindowIDs: [String] = [],
        showExtraSpend: Bool = true,
        sortOrder: Int = 0,
        createdAt: Date = Date()
    ) -> TrackedAccount {
        let resolvedName = displayName?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            ? displayName!
            : provider.displayName
        return TrackedAccount(
            id: id,
            displayName: resolvedName,
            presetID: provider.presetID,
            category: "Subscription",
            iconName: provider.iconName,
            iconSymbol: provider.iconSymbol,
            accentHex: "#64748B",
            kind: .subscription,
            subscriptionProvider: provider,
            subscriptionAuthMode: authMode,
            accountEmail: accountEmail,
            method: .get,
            endpointURL: provider.usageEndpointDisplay,
            authHeaderName: "Authorization",
            authHeaderPrefix: "Bearer ",
            extraHeaders: ["Accept": "application/json"],
            requestBody: nil,
            remainingPaths: [],
            totalPaths: [],
            usedPaths: [],
            currencyPaths: [],
            defaultCurrency: "USD",
            isEnabled: isEnabled,
            isPinnedToMenuBar: isPinnedToMenuBar,
            lowBalanceThreshold: lowQuotaThresholdPercent,
            referenceBudget: nil,
            hiddenQuotaWindowIDs: hiddenQuotaWindowIDs,
            showExtraSpend: showExtraSpend,
            sortOrder: sortOrder,
            createdAt: createdAt
        )
    }

    /// Returns the quota windows from `windows` that are enabled in Info settings for this account.
    /// Falls back to the first window if every ID has been hidden so a provider never renders blank.
    public func visibleQuotaWindows(from windows: [QuotaWindow]?) -> [QuotaWindow] {
        guard let windows, !windows.isEmpty else { return [] }
        guard !hiddenQuotaWindowIDs.isEmpty else { return windows }
        let hidden = Set(hiddenQuotaWindowIDs)
        let filtered = windows.filter { !hidden.contains($0.id) }
        return filtered.isEmpty ? [windows[0]] : filtered
    }

    public func isQuotaWindowVisible(_ windowID: String) -> Bool {
        !hiddenQuotaWindowIDs.contains(windowID)
    }

    public var isSubscription: Bool {
        kind == .subscription
    }

    /// Whether this API account queries an official organization cost/billing endpoint
    /// (OpenAI `/v1/organization/costs` or Anthropic `/v1/organizations/cost_report`)
    /// that reports cumulative Month-to-Date spend rather than a prepaid wallet balance.
    public var isAdminCostTracker: Bool {
        guard kind == .apiCredit else { return false }
        return presetID == "openai-admin-costs"
            || presetID == "anthropic-admin-costs"
            || endpointURL.localizedCaseInsensitiveContains("/v1/organization/costs")
            || endpointURL.localizedCaseInsensitiveContains("/v1/organizations/cost_report")
    }

    /// True when this is an Admin Cost Tracker without a user-defined monthly Reference Budget,
    /// so its primary value represents Month-to-Date spend rather than remaining prepaid balance.
    public var isSpendOnlyTracker: Bool {
        isAdminCostTracker && (referenceBudget ?? 0) <= 0
    }

    /// Whether this account stores and loads credentials in macOS Keychain.
    /// Local CLI/app subscriptions (e.g. Antigravity `agy`, Codex CLI `~/.codex/auth.json`)
    /// read live credentials directly from their local tool without duplicating them in Keychain.
    public var usesKeychainSecret: Bool {
        if isSubscription {
            if subscriptionProvider == .antigravity { return false }
            if subscriptionAuthMode == .localApp { return false }
        }
        return true
    }

    /// Deterministic companion Keychain key for sensitive custom `extraHeaders` / `requestBody`
    /// so they stay in the same consolidated vault without ever touching plaintext JSON on disk.
    public static func sensitiveConfigSecretID(for accountID: UUID) -> UUID {
        let digest = SHA256.hash(data: Data("creditbar-sensitive-config-v1:\(accountID.uuidString)".utf8))
        let bytes = Array(digest)
        let tuple: uuid_t = (
            bytes[0], bytes[1], bytes[2], bytes[3],
            bytes[4], bytes[5], (bytes[6] & 0x0F) | 0x50, bytes[7],
            (bytes[8] & 0x3F) | 0x80, bytes[9], bytes[10], bytes[11],
            bytes[12], bytes[13], bytes[14], bytes[15]
        )
        return UUID(uuid: tuple)
    }

    public var sensitiveRequestConfig: SensitiveRequestConfig {
        SensitiveRequestConfig(
            extraHeaders: PresetCatalog.sensitiveHeadersOnly(extraHeaders),
            requestBody: PresetCatalog.isSafePlaintextRequestBody(requestBody) ? nil : requestBody,
            sensitiveQueryItems: PresetCatalog.sensitiveQueryItems(in: endpointURL)
        )
    }

    /// True when this account carries sensitive custom headers/body/query items that were bound to a different origin.
    public var hasOriginMismatchForSensitiveConfig: Bool {
        guard !sensitiveRequestConfig.isEmpty,
              let boundOrigin = sensitiveConfigOrigin else {
            return false
        }
        return Self.endpointOrigin(for: endpointURL) != boundOrigin
    }

    /// Normalized request origin (`scheme://host[:port]`) used to bind credentials to a specific endpoint.
    public static func endpointOrigin(for rawURL: String) -> String? {
        guard let url = URL(string: rawURL.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = url.scheme?.lowercased(),
              let host = url.host?.lowercased(),
              !host.isEmpty else {
            return nil
        }
        if let port = url.port {
            return "\(scheme)://\(host):\(port)"
        }
        return "\(scheme)://\(host)"
    }

    public var hostDisplay: String {
        if isSubscription {
            if let email = accountEmail?.trimmingCharacters(in: .whitespacesAndNewlines), !email.isEmpty {
                return email
            }
            return subscriptionProvider?.defaultSubtitle ?? "Subscription"
        }
        return URL(string: endpointURL)?.host ?? endpointURL
    }

    /// Checks whether adding `candidate` duplicates an existing tracked account.
    /// Exact matches (same email, same local CLI session, or same endpoint + key) take precedence over
    /// broader same-provider matches (e.g. a second workspace or second API key).
    public static func findDuplicate(
        candidate: TrackedAccount,
        candidateSecret: String = "",
        in existingAccounts: [TrackedAccount],
        secretProvider: (UUID) -> String? = { _ in nil }
    ) -> DuplicateAccountMatch? {
        let others = existingAccounts.filter { $0.id != candidate.id }
        guard !others.isEmpty else { return nil }

        if candidate.isSubscription {
            guard let provider = candidate.subscriptionProvider else { return nil }
            let sameProviderAccounts = others.filter { $0.isSubscription && $0.subscriptionProvider == provider }
            guard !sameProviderAccounts.isEmpty else { return nil }

            let candidateEmail = normalizeOptional(candidate.accountEmail)
            let candidateToken = SubscriptionTokenBundle.decode(from: candidateSecret)?.accessToken
                .trimmingCharacters(in: .whitespacesAndNewlines)

            for existing in sameProviderAccounts {
                let existingEmail = normalizeOptional(existing.accountEmail)
                if let candidateEmail, let existingEmail, candidateEmail == existingEmail {
                    return DuplicateAccountMatch(
                        existing: existing,
                        severity: .exactAccount,
                        reason: "same account (\(candidate.accountEmail ?? candidateEmail))"
                    )
                }

                if (candidate.subscriptionAuthMode ?? provider.defaultAuthMode) == .localApp,
                   (existing.subscriptionAuthMode ?? provider.defaultAuthMode) == .localApp {
                    return DuplicateAccountMatch(
                        existing: existing,
                        severity: .exactAccount,
                        reason: "same local \(provider.localSourceDescription)"
                    )
                }

                if let candidateToken, !candidateToken.isEmpty,
                   let stored = secretProvider(existing.id),
                   let existingToken = SubscriptionTokenBundle.decode(from: stored)?.accessToken
                       .trimmingCharacters(in: .whitespacesAndNewlines),
                   !existingToken.isEmpty,
                   candidateToken == existingToken {
                    return DuplicateAccountMatch(
                        existing: existing,
                        severity: .exactAccount,
                        reason: "same \(provider.displayName) credential"
                    )
                }
            }

            let first = sameProviderAccounts[0]
            return DuplicateAccountMatch(
                existing: first,
                severity: .sameProvider,
                reason: "\(provider.displayName) is already tracked as “\(first.displayName)”"
            )
        } else {
            let apiAccounts = others.filter { !$0.isSubscription }
            guard !apiAccounts.isEmpty else { return nil }

            let candidateURL = normalizeURL(candidate.endpointURL)
            let candidateName = candidate.displayName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let candidateKey = candidateSecret.trimmingCharacters(in: .whitespacesAndNewlines)

            for existing in apiAccounts {
                let existingURL = normalizeURL(existing.endpointURL)
                let sameEndpoint = !candidateURL.isEmpty && candidateURL == existingURL

                if sameEndpoint, !candidateKey.isEmpty,
                   let existingKey = secretProvider(existing.id)?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !existingKey.isEmpty,
                   candidateKey == existingKey {
                    return DuplicateAccountMatch(
                        existing: existing,
                        severity: .exactAccount,
                        reason: "same endpoint and API key"
                    )
                }

                let existingName = existing.displayName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if sameEndpoint && !candidateName.isEmpty && candidateName == existingName {
                    return DuplicateAccountMatch(
                        existing: existing,
                        severity: .exactAccount,
                        reason: "same endpoint and name"
                    )
                }
            }

            for existing in apiAccounts {
                let existingURL = normalizeURL(existing.endpointURL)
                let samePreset = candidate.presetID != "custom-json" && existing.presetID == candidate.presetID
                let sameEndpoint = !candidateURL.isEmpty && candidateURL == existingURL
                if samePreset || sameEndpoint {
                    return DuplicateAccountMatch(
                        existing: existing,
                        severity: .sameProvider,
                        reason: "already tracked as “\(existing.displayName)”"
                    )
                }
            }
            return nil
        }
    }

    private static func normalizeOptional(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    private static func normalizeURL(_ raw: String) -> String {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        while cleaned.hasSuffix("/") {
            cleaned.removeLast()
        }
        return cleaned
    }
}

/// Result of checking a new account draft against already-tracked accounts.
public struct DuplicateAccountMatch: Equatable, Sendable {
    public enum Severity: Equatable, Sendable {
        /// Same email/workspace, same local CLI session, or exact same endpoint + API key.
        case exactAccount
        /// Same subscription service or API preset, possibly a second account/key.
        case sameProvider
    }

    public let existing: TrackedAccount
    public let severity: Severity
    public let reason: String

    public init(existing: TrackedAccount, severity: Severity, reason: String) {
        self.existing = existing
        self.severity = severity
        self.reason = reason
    }
}
