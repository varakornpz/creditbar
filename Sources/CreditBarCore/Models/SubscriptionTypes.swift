import Foundation

/// Distinguishes between prepaid/pay-as-you-go API balance accounts and
/// recurring AI subscriptions with time-windowed percentage quotas.
public enum AccountKind: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case apiCredit = "apiCredit"
    case subscription = "subscription"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .apiCredit: return "API Credits"
        case .subscription: return "Subscription"
        }
    }
}

/// Built-in consumer & developer AI subscription providers supported by CreditBar.
public enum SubscriptionProvider: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case chatgpt = "chatgpt"
    case claude = "claude"
    case cursor = "cursor"
    case copilot = "copilot"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .chatgpt: return "ChatGPT"
        case .claude: return "Claude"
        case .cursor: return "Cursor"
        case .copilot: return "GitHub Copilot"
        }
    }

    public var presetID: String {
        "\(rawValue)-subscription"
    }

    public var iconName: String {
        rawValue
    }

    public var iconSymbol: String {
        switch self {
        case .chatgpt: return "bubble.left.and.text.bubble.right"
        case .claude: return "sun.max"
        case .cursor: return "cursorarrow.rays"
        case .copilot: return "chevron.left.forwardslash.chevron.right"
        }
    }

    public var defaultSubtitle: String {
        switch self {
        case .chatgpt: return "Plus · Pro · Team"
        case .claude: return "Pro · Max · Team"
        case .cursor: return "Pro · Ultra · Teams"
        case .copilot: return "Pro · Pro+ · Business"
        }
    }

    public var usageEndpointDisplay: String {
        switch self {
        case .chatgpt: return "https://chatgpt.com/backend-api/wham/usage"
        case .claude: return "https://api.anthropic.com/api/oauth/usage"
        case .cursor: return "https://cursor.com/api/usage-summary"
        case .copilot: return "https://api.github.com/copilot_internal/user"
        }
    }

    public var docsURL: String {
        switch self {
        case .chatgpt: return "https://chatgpt.com/#settings"
        case .claude: return "https://claude.ai/settings/usage"
        case .cursor: return "https://cursor.com/dashboard?tab=usage"
        case .copilot: return "https://github.com/settings/copilot"
        }
    }

    public var localSourceDescription: String {
        switch self {
        case .chatgpt: return "Codex CLI (~/.codex/auth.json)"
        case .claude: return "Claude Code (~/.claude/.credentials.json)"
        case .cursor: return "Cursor Desktop app (local state)"
        case .copilot: return "GitHub Copilot (~/.config/github-copilot)"
        }
    }

    public var manualTokenHint: String {
        switch self {
        case .chatgpt: return "ChatGPT / Codex OAuth access token (eyJ…)"
        case .claude: return "Claude OAuth access token (sk-ant-oat01-…)"
        case .cursor: return "Cursor session JWT (eyJ…)"
        case .copilot: return "GitHub OAuth token (ghu_… or gho_…)"
        }
    }

    public var signInButtonTitle: String {
        switch self {
        case .chatgpt: return "Sign in with ChatGPT"
        case .claude: return "Sign in with Claude"
        case .cursor: return "Sign in with Cursor"
        case .copilot: return "Sign in with GitHub"
        }
    }
}

/// How CreditBar obtains authentication credentials for a subscription provider.
public enum SubscriptionAuthMode: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    /// Direct browser / device-code OAuth sign-in stored inside CreditBar's own Keychain entry.
    case oauth = "oauth"
    /// Automatically reads credentials written locally by the official CLI or desktop app.
    case localApp = "localApp"
    /// Manually pasted access token stored in CreditBar's Keychain.
    case manualToken = "manualToken"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .oauth: return "Sign in with Browser"
        case .localApp: return "Local App / CLI"
        case .manualToken: return "Paste Token"
        }
    }
}

/// OAuth / session credential bundle serialized into the Keychain for a subscription account.
public struct SubscriptionTokenBundle: Codable, Hashable, Sendable {
    public var accessToken: String
    public var refreshToken: String?
    public var expiresAt: Date?
    /// Provider-specific account / workspace identifier (e.g. ChatGPT-Account-Id).
    public var accountID: String?
    /// Optional email or handle discovered during sign-in.
    public var accountLabel: String?

    public init(
        accessToken: String,
        refreshToken: String? = nil,
        expiresAt: Date? = nil,
        accountID: String? = nil,
        accountLabel: String? = nil
    ) {
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.expiresAt = expiresAt
        self.accountID = accountID
        self.accountLabel = accountLabel
    }

    public var isExpiringSoon: Bool {
        guard let expiresAt else { return false }
        return expiresAt.timeIntervalSinceNow <= 300
    }

    public func encodedString() -> String {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(self),
              let string = String(data: data, encoding: .utf8) else {
            return accessToken
        }
        return string
    }

    /// Decodes a stored Keychain string into a `SubscriptionTokenBundle`.
    /// Falls back gracefully if the secret is a plain raw access token string.
    public static func decode(from raw: String) -> SubscriptionTokenBundle? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.hasPrefix("{"), let data = trimmed.data(using: .utf8) {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            if let bundle = try? decoder.decode(SubscriptionTokenBundle.self, from: data),
               !bundle.accessToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return bundle
            }
        }
        return SubscriptionTokenBundle(accessToken: trimmed)
    }
}

/// A single rate-limit or monthly quota meter for a subscription provider
/// (for example: ChatGPT 5-hour Session window, 7-day Weekly window, or Copilot Monthly Premium).
public struct QuotaWindow: Codable, Identifiable, Hashable, Sendable {
    public var id: String
    public var label: String
    /// Percentage of quota already consumed in `[0, 100]`.
    public var usedPercent: Double
    /// Timestamp when this window resets, if reported by the provider.
    public var resetsAt: Date?
    /// Nominal duration of the window in seconds (e.g. 18_000 for 5h, 604_800 for 7d).
    public var periodSeconds: Int?
    /// Optional human-readable breakdown (e.g. "124 / 500 requests" or "$4.20 / $20.00").
    public var detailText: String?

    public init(
        id: String,
        label: String,
        usedPercent: Double,
        resetsAt: Date? = nil,
        periodSeconds: Int? = nil,
        detailText: String? = nil
    ) {
        self.id = id
        self.label = label
        self.usedPercent = min(max(usedPercent, 0), 100)
        self.resetsAt = resetsAt
        self.periodSeconds = periodSeconds
        self.detailText = detailText
    }

    public var remainingPercent: Double {
        min(max(100.0 - usedPercent, 0.0), 100.0)
    }

    public var remainingFraction: Double {
        remainingPercent / 100.0
    }

    public var usedFraction: Double {
        min(max(usedPercent / 100.0, 0.0), 1.0)
    }
}
