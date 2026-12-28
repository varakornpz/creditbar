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
    case antigravity = "antigravity"
    case cursor = "cursor"
    case copilot = "copilot"
    case gemini = "gemini"
    case grok = "grok"
    case opencode = "opencode"
    case amp = "amp"
    case devin = "devin"
    case kiro = "kiro"
    case zai = "zai"
    case minimax = "minimax"
    case kimi = "kimi"
    case ollama = "ollama"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .chatgpt: return "ChatGPT"
        case .claude: return "Claude"
        case .antigravity: return "Antigravity"
        case .cursor: return "Cursor"
        case .copilot: return "GitHub Copilot"
        case .gemini: return "Gemini CLI"
        case .grok: return "Grok"
        case .opencode: return "OpenCode Go"
        case .amp: return "Amp"
        case .devin: return "Devin"
        case .kiro: return "Kiro"
        case .zai: return "Z.AI"
        case .minimax: return "MiniMax"
        case .kimi: return "Kimi Code"
        case .ollama: return "Ollama Cloud"
        }
    }

    /// Shorter label for compact picker tiles where space is tight.
    public var compactName: String {
        switch self {
        case .copilot: return "Copilot"
        case .ollama: return "Ollama"
        default: return displayName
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
        case .antigravity: return "arrow.up.forward.circle"
        case .cursor: return "cursorarrow.rays"
        case .copilot: return "chevron.left.forwardslash.chevron.right"
        case .gemini: return "sparkles"
        case .grok: return "bolt.circle"
        case .opencode: return "terminal"
        case .amp: return "waveform.path.ecg"
        case .devin: return "hexagon"
        case .kiro: return "cpu"
        case .zai: return "z.square"
        case .minimax: return "waveform"
        case .kimi: return "moon.stars"
        case .ollama: return "cloud"
        }
    }

    public var defaultSubtitle: String {
        switch self {
        case .chatgpt: return "Plus · Pro · Team"
        case .claude: return "Pro · Max · Team"
        case .antigravity: return "Gemini · Claude · 3P"
        case .cursor: return "Pro · Ultra · Teams"
        case .copilot: return "Pro · Pro+ · Business"
        case .gemini: return "Pro · Flash · Lite"
        case .grok: return "SuperGrok · xAI"
        case .opencode: return "Go · Go+ · Teams"
        case .amp: return "Free · Megawatt"
        case .devin: return "Core · Team"
        case .kiro: return "AWS · Pro · Pro+"
        case .zai: return "GLM Coding Plan"
        case .minimax: return "Coding · Token Plan"
        case .kimi: return "Coding Membership"
        case .ollama: return "Pro · Max · Credits"
        }
    }

    /// Authentication modes supported by this provider, in preferred display order.
    public var supportedAuthModes: [SubscriptionAuthMode] {
        switch self {
        case .chatgpt, .claude, .cursor, .copilot:
            return [.oauth, .localApp, .manualToken]
        case .antigravity:
            return [.localApp]
        case .gemini, .kiro:
            return [.localApp, .manualToken]
        case .grok, .opencode, .amp, .devin:
            return [.oauth, .manualToken]
        case .zai, .minimax, .kimi, .ollama:
            return [.manualToken]
        }
    }

    public var defaultAuthMode: SubscriptionAuthMode {
        supportedAuthModes.first ?? .oauth
    }

    /// True when this provider's `.manualToken` input is an official API key rather than a session JWT.
    public var usesAPIKeyForManualAuth: Bool {
        switch self {
        case .opencode, .zai, .minimax, .kimi, .ollama:
            return true
        default:
            return false
        }
    }

    public func authModeLabel(for mode: SubscriptionAuthMode) -> String {
        switch mode {
        case .oauth:
            return "Browser Sign-In"
        case .localApp:
            switch self {
            case .antigravity: return "Antigravity CLI (agy)"
            case .gemini: return "Gemini CLI"
            case .kiro: return "Kiro CLI"
            default: return "Local App / CLI"
            }
        case .manualToken:
            return usesAPIKeyForManualAuth ? "API Key" : "Paste Token"
        }
    }

    public var usageEndpointDisplay: String {
        switch self {
        case .chatgpt: return "https://chatgpt.com/backend-api/wham/usage"
        case .claude: return "https://api.anthropic.com/api/oauth/usage"
        case .antigravity: return "agy usage --json"
        case .cursor: return "https://cursor.com/api/usage-summary"
        case .copilot: return "https://api.github.com/copilot_internal/user"
        case .gemini: return "https://cloudcode-pa.googleapis.com/v1internal:retrieveUserQuota"
        case .grok: return "https://cli-chat-proxy.grok.com/v1/billing?format=credits"
        case .opencode: return "https://opencode.ai/zen/go/v1/usage"
        case .amp: return "https://ampcode.com/api/internal?userDisplayBalanceInfo"
        case .devin: return "https://server.codeium.com/exa.seat_management_pb.SeatManagementService/GetUserStatus"
        case .kiro: return "https://codewhisperer.us-east-1.amazonaws.com/"
        case .zai: return "https://api.z.ai/api/monitor/usage/quota/limit"
        case .minimax: return "https://api.minimax.io/v1/token_plan/remains"
        case .kimi: return "https://api.kimi.ai/coding/v1/usages"
        case .ollama: return "https://ollama.com/api/balance"
        }
    }

    public var docsURL: String {
        switch self {
        case .chatgpt: return "https://chatgpt.com/#settings"
        case .claude: return "https://claude.ai/settings/usage"
        case .antigravity: return "https://antigravity.google"
        case .cursor: return "https://cursor.com/dashboard?tab=usage"
        case .copilot: return "https://github.com/settings/copilot"
        case .gemini: return "https://github.com/google-gemini/gemini-cli"
        case .grok: return "https://accounts.x.ai"
        case .opencode: return "https://opencode.ai/console"
        case .amp: return "https://ampcode.com/settings"
        case .devin: return "https://app.devin.ai/settings"
        case .kiro: return "https://kiro.dev"
        case .zai: return "https://z.ai/manage-apikey/apikey-list"
        case .minimax: return "https://platform.minimax.io/user-center/payment/coding-plan"
        case .kimi: return "https://www.kimi.com/code/console"
        case .ollama: return "https://ollama.com/settings/keys"
        }
    }

    /// Default quota windows expected for this provider before its first live sync.
    public var defaultQuotaWindowSpecs: [(id: String, title: String)] {
        switch self {
        case .chatgpt, .claude, .opencode, .minimax, .kimi, .ollama:
            return [("session", "5h Session"), ("weekly", "Weekly")]
        case .antigravity:
            return [
                ("gemini-5h", "Gemini 5h"),
                ("gemini-weekly", "Gemini Weekly"),
                ("3p-5h", "Claude / 3P 5h"),
                ("3p-weekly", "Claude / 3P Weekly")
            ]
        case .cursor:
            return [("plan", "Plan usage"), ("auto", "Cursor models"), ("api", "Other models")]
        case .copilot:
            return [("premium", "Premium"), ("chat", "Chat"), ("completions", "Completions")]
        case .gemini:
            return [("pro", "Gemini Pro"), ("flash", "Gemini Flash"), ("flash-lite", "Flash Lite")]
        case .grok:
            return [("weekly", "Weekly")]
        case .amp:
            return [("agent", "Agent usage"), ("orb", "Orb hours")]
        case .devin:
            return [("daily", "Daily"), ("weekly", "Weekly")]
        case .kiro:
            return [("monthly", "Monthly")]
        case .zai:
            return [("session-18000", "5h Session"), ("weekly-604800", "Weekly")]
        }
    }

    /// Whether this subscription provider can report optional overage / extra spend alongside quota windows.
    public var supportsExtraSpend: Bool {
        switch self {
        case .claude, .chatgpt, .cursor, .copilot, .grok, .amp, .devin, .ollama:
            return true
        case .antigravity, .gemini, .opencode, .kiro, .zai, .minimax, .kimi:
            return false
        }
    }

    public var localSourceDescription: String {
        switch self {
        case .chatgpt: return "Codex CLI (~/.codex/auth.json)"
        case .claude: return "Claude Code (~/.claude/.credentials.json)"
        case .antigravity: return "Antigravity CLI (agy)"
        case .cursor: return "Cursor Desktop app (local state)"
        case .copilot: return "GitHub Copilot (~/.config/github-copilot)"
        case .gemini: return "Gemini CLI (~/.gemini/oauth_creds.json)"
        case .kiro: return "Kiro CLI (kiro-cli/data.sqlite3)"
        default: return "\(displayName) local session"
        }
    }

    public var localSetupHint: String {
        switch self {
        case .antigravity:
            return "Install Antigravity CLI (agy) and sign in via Terminal, then click Rescan."
        case .gemini:
            return "Run 'gemini' in Terminal to sign in with Google, or switch to Paste Token."
        case .kiro:
            return "Sign in with Kiro CLI in Terminal, then click Rescan."
        default:
            return "Sign in to that app/CLI first, or switch to Browser Sign-In above."
        }
    }

    public var manualTokenHint: String {
        switch self {
        case .chatgpt: return "ChatGPT / Codex OAuth access token (eyJ…)"
        case .claude: return "Claude OAuth access token (sk-ant-oat01-…)"
        case .antigravity: return "Antigravity CLI (uses local agy binary)"
        case .cursor: return "Cursor session JWT (eyJ…)"
        case .copilot: return "GitHub OAuth token (ghu_… or gho_…)"
        case .gemini: return "Google OAuth access token (ya29.…)"
        case .grok: return "xAI OAuth access token"
        case .opencode: return "OpenCode API key or Console token"
        case .amp: return "Amp session token"
        case .devin: return "Devin session token (devin-session-token$…)"
        case .kiro: return "Kiro / AWS CodeWhisperer access token"
        case .zai: return "Z.AI GLM Coding Plan API key"
        case .minimax: return "MiniMax Coding Plan API key (sk-cp-…)"
        case .kimi: return "Kimi Code API key (sk-kimi-…)"
        case .ollama: return "Ollama Cloud API key"
        }
    }

    public var signInButtonTitle: String {
        switch self {
        case .chatgpt: return "Sign in with ChatGPT"
        case .claude: return "Sign in with Claude"
        case .antigravity: return "Use Antigravity CLI"
        case .cursor: return "Sign in with Cursor"
        case .copilot: return "Sign in with GitHub"
        case .gemini: return "Use Gemini CLI"
        case .grok: return "Sign in with xAI"
        case .opencode: return "Sign in with OpenCode"
        case .amp: return "Sign in with Amp"
        case .devin: return "Sign in with Devin"
        case .kiro: return "Use Kiro CLI"
        case .zai: return "Save Z.AI Key"
        case .minimax: return "Save MiniMax Key"
        case .kimi: return "Save Kimi Key"
        case .ollama: return "Save Ollama Key"
        }
    }

    /// Keywords matched when filtering providers in the Add Provider sheet.
    public var searchKeywords: String {
        switch self {
        case .chatgpt: return "chatgpt openai codex plus pro team"
        case .claude: return "claude anthropic pro max sonnet opus code"
        case .antigravity: return "antigravity agy google gemini claude argon"
        case .cursor: return "cursor ide pro ultra"
        case .copilot: return "github copilot pro business"
        case .gemini: return "gemini google cli flash pro code assist"
        case .grok: return "grok xai supergrok x.ai"
        case .opencode: return "opencode zen go"
        case .amp: return "amp ampcode sourcegraph megawatt"
        case .devin: return "devin cognition windsurf codeium"
        case .kiro: return "kiro aws amazon codewhisperer q"
        case .zai: return "zai z.ai zhipu glm coding plan"
        case .minimax: return "minimax coding plan token plan"
        case .kimi: return "kimi moonshot code coding"
        case .ollama: return "ollama cloud pro max"
        }
    }
}

/// How CreditBar obtains authentication credentials for a subscription provider.
public enum SubscriptionAuthMode: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    /// Direct browser / device-code OAuth sign-in stored inside CreditBar's own Keychain entry.
    case oauth = "oauth"
    /// Automatically reads credentials written locally by the official CLI or desktop app.
    case localApp = "localApp"
    /// Manually pasted access token or API key stored in CreditBar's Keychain.
    case manualToken = "manualToken"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .oauth: return "Sign in with Browser"
        case .localApp: return "Local App / CLI"
        case .manualToken: return "Token / API Key"
        }
    }
}

/// OAuth / session credential bundle serialized into the Keychain for a subscription account.
public struct SubscriptionTokenBundle: Codable, Hashable, Sendable {
    public var accessToken: String
    public var refreshToken: String?
    public var expiresAt: Date?
    /// Provider-specific account / workspace / org / profile ARN identifier.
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
/// (for example: ChatGPT 5-hour Session window, 7-day Weekly window, or Antigravity Gemini 5h).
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

    public func displayedPercent(style: QuotaMetricStyle) -> Double {
        switch style {
        case .remaining: return remainingPercent
        case .used: return usedPercent
        }
    }

    public func displayedFraction(style: QuotaMetricStyle) -> Double {
        switch style {
        case .remaining: return remainingFraction
        case .used: return usedFraction
        }
    }

    /// Fraction of the current quota window duration that has already elapsed (`0.0...1.0`),
    /// when both `periodSeconds` and a future `resetsAt` timestamp are available.
    public func elapsedFraction(now: Date = Date()) -> Double? {
        guard let periodSeconds, periodSeconds > 0, let resetsAt else { return nil }
        let remainingSec = resetsAt.timeIntervalSince(now)
        guard remainingSec > 0 else { return nil }
        let total = Double(periodSeconds)
        guard remainingSec <= total else { return nil }
        return min(max(1.0 - (remainingSec / total), 0.0), 1.0)
    }

    /// Compares consumed quota against elapsed window time to classify consumption pace.
    public enum PaceStatus: Equatable, Sendable {
        case underPace
        case onPace
        case fastPace

        public var label: String {
            switch self {
            case .underPace: return "Under pace"
            case .onPace: return "On pace"
            case .fastPace: return "Fast pace"
            }
        }
    }

    public func paceStatus(now: Date = Date()) -> PaceStatus? {
        guard let elapsed = elapsedFraction(now: now) else { return nil }
        if remainingPercent <= 0.01 && elapsed < 0.99 {
            return .fastPace
        }
        let delta = usedFraction - elapsed
        if delta >= 0.15 { return .fastPace }
        if delta <= -0.10 { return .underPace }
        return .onPace
    }

    /// Clear window label for meters and popovers, always calling out 5h vs Weekly explicitly.
    public var displayTitle: String {
        let lower = label.lowercased()
        if lower == "session" {
            if let seconds = periodSeconds, seconds >= 3600, seconds < 86_400 {
                let hours = max(1, Int((Double(seconds) / 3600.0).rounded()))
                return "\(hours)h Session"
            }
            return "5h Session"
        }
        if lower == "weekly" {
            return "Weekly"
        }
        return label
    }

    /// Ultra-compact badge for the macOS top Menu Bar and dense widget rows (e.g. "5h", "7d").
    public var compactTag: String {
        switch label.lowercased() {
        case "session":
            if let seconds = periodSeconds, seconds >= 3600, seconds < 86_400 {
                let hours = max(1, Int((Double(seconds) / 3600.0).rounded()))
                return "\(hours)h"
            }
            return "5h"
        case "weekly", "gemini weekly", "argon weekly":
            return "7d"
        case "gemini 5h":
            return "5h"
        case "claude / 3p 5h":
            return "3P 5h"
        case "claude / 3p weekly":
            return "3P 7d"
        case "daily":
            return "24h"
        case "monthly", "plan usage":
            return "Mo"
        case "gemini pro":
            return "Pro"
        case "gemini flash":
            return "Flash"
        case "flash lite":
            return "Lite"
        case "agent usage":
            return "Agent"
        case "orb hours":
            return "Orb"
        case "web searches":
            return "Web"
        case "premium":
            return "Prem"
        case "sonnet":
            return "Sonnet"
        default:
            if let seconds = periodSeconds {
                if seconds == 604_800 { return "7d" }
                if seconds == 86_400 { return "24h" }
                if seconds >= 3600, seconds < 86_400 {
                    return "\(max(1, seconds / 3600))h"
                }
            }
            return label
        }
    }
}
