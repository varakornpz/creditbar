import Foundation

/// A user-configured provider account tracked by CreditBar.
/// Secrets (API keys) are never stored in this struct; they live in the Keychain keyed by `id`.
public struct TrackedAccount: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var displayName: String
    public var presetID: String
    public var category: String
    public var iconName: String?
    public var iconSymbol: String
    public var accentHex: String

    // Endpoint & Request configuration (copied from preset and freely customizable per account)
    public var method: HTTPMethod
    public var endpointURL: String
    public var authHeaderName: String
    public var authHeaderPrefix: String
    public var extraHeaders: [String: String]
    public var requestBody: String?

    // JSONPath extraction rules
    public var remainingPaths: [String]
    public var totalPaths: [String]
    public var usedPaths: [String]
    public var currencyPaths: [String]
    public var defaultCurrency: String

    // User preferences
    public var isEnabled: Bool
    public var isPinnedToMenuBar: Bool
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

    public var hostDisplay: String {
        URL(string: endpointURL)?.host ?? endpointURL
    }
}
