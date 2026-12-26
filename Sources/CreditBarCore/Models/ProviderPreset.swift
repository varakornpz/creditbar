import Foundation

public enum HTTPMethod: String, Codable, CaseIterable, Sendable, Identifiable {
    case get = "GET"
    case post = "POST"

    public var id: String { rawValue }
}

/// Config-driven specification for polling a provider's balance/quota endpoint.
/// Users can share, import, and export custom presets as plain JSON files.
public struct ProviderPreset: Codable, Identifiable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var category: String
    public var iconName: String?
    public var iconSymbol: String
    public var accentHex: String
    public var method: HTTPMethod
    public var endpointURL: String
    public var authHeaderName: String
    public var authHeaderPrefix: String
    public var extraHeaders: [String: String]
    public var requestBody: String?
    /// Ordered candidate JSONPaths for the remaining balance value (first matching numeric value wins).
    public var remainingPaths: [String]
    /// Ordered candidate JSONPaths for the total granted/loaded balance.
    public var totalPaths: [String]
    /// Ordered candidate JSONPaths for the consumed usage value.
    public var usedPaths: [String]
    /// Ordered candidate JSONPaths for the currency code (e.g., "USD", "CNY").
    public var currencyPaths: [String]
    public var defaultCurrency: String
    public var apiKeyPlaceholder: String
    public var docsURL: String?
    public var notes: String?

    public init(
        id: String,
        name: String,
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
        apiKeyPlaceholder: String = "sk-...",
        docsURL: String? = nil,
        notes: String? = nil
    ) {
        self.id = id
        self.name = name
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
        self.apiKeyPlaceholder = apiKeyPlaceholder
        self.docsURL = docsURL
        self.notes = notes
    }
}
