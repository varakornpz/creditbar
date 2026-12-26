import Foundation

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
        remainingPaths: [String] = ["balance"],
        totalPaths: [String] = [],
        usedPaths: [String] = [],
        currencyPaths: [String] = [],
        defaultCurrency: String = "USD",
        isEnabled: Bool = true,
        isPinnedToMenuBar: Bool = false,
        lowBalanceThreshold: Double? = 2.0,
        referenceBudget: Double? = nil,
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
        self.remainingPaths = remainingPaths
        self.totalPaths = totalPaths
        self.usedPaths = usedPaths
        self.currencyPaths = currencyPaths
        self.defaultCurrency = defaultCurrency
        self.isEnabled = isEnabled
        self.isPinnedToMenuBar = isPinnedToMenuBar
        self.lowBalanceThreshold = lowBalanceThreshold
        self.referenceBudget = referenceBudget
        self.sortOrder = sortOrder
        self.createdAt = createdAt
    }

    private enum CodingKeys: String, CodingKey {
        case id, displayName, presetID, category, iconName, iconSymbol, accentHex
        case kind, subscriptionProvider, subscriptionAuthMode, accountEmail
        case method, endpointURL, authHeaderName, authHeaderPrefix, extraHeaders, requestBody
        case remainingPaths, totalPaths, usedPaths, currencyPaths, defaultCurrency
        case isEnabled, isPinnedToMenuBar, lowBalanceThreshold, referenceBudget, sortOrder, createdAt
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
        remainingPaths = try c.decodeIfPresent([String].self, forKey: .remainingPaths) ?? []
        totalPaths = try c.decodeIfPresent([String].self, forKey: .totalPaths) ?? []
        usedPaths = try c.decodeIfPresent([String].self, forKey: .usedPaths) ?? []
        currencyPaths = try c.decodeIfPresent([String].self, forKey: .currencyPaths) ?? []
        defaultCurrency = try c.decodeIfPresent(String.self, forKey: .defaultCurrency) ?? "USD"
        isEnabled = try c.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        isPinnedToMenuBar = try c.decodeIfPresent(Bool.self, forKey: .isPinnedToMenuBar) ?? false
        lowBalanceThreshold = try c.decodeIfPresent(Double.self, forKey: .lowBalanceThreshold)
        referenceBudget = try c.decodeIfPresent(Double.self, forKey: .referenceBudget)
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
        isPinnedToMenuBar: Bool = false,
        lowQuotaThresholdPercent: Double? = 15.0,
        sortOrder: Int = 0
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
            isEnabled: true,
            isPinnedToMenuBar: isPinnedToMenuBar,
            lowBalanceThreshold: lowQuotaThresholdPercent,
            referenceBudget: nil,
            sortOrder: sortOrder
        )
    }

    public var isSubscription: Bool {
        kind == .subscription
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
}
