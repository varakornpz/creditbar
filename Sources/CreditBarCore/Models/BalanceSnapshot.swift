import Foundation

public enum SnapshotStatus: String, Codable, Sendable {
    case ok
    case lowBalance
    case depleted
    case authError
    case networkError
    case parseError

    public var isError: Bool {
        switch self {
        case .authError, .networkError, .parseError:
            return true
        case .ok, .lowBalance, .depleted:
            return false
        }
    }
}

/// Distinguishes between a true ceiling/total returned by the provider's API,
/// an optional user-defined reference budget, or an open-ended prepaid wallet.
public enum BalanceCeiling: Equatable, Sendable {
    case apiTotal(Double)
    case referenceBudget(Double)
    case none

    public var amount: Double? {
        switch self {
        case .apiTotal(let value), .referenceBudget(let value):
            return value > 0 ? value : nil
        case .none:
            return nil
        }
    }

    public var isUserReference: Bool {
        if case .referenceBudget = self { return true }
        return false
    }
}

/// Latest balance or subscription quota snapshot for a single tracked account.
public struct BalanceSnapshot: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID { accountID }
    public var accountID: UUID
    public var remaining: Double?
    public var total: Double?
    public var used: Double?
    public var currency: String
    public var status: SnapshotStatus
    public var errorMessage: String?
    public var httpStatusCode: Int?
    public var matchedRemainingPath: String?
    public var rawResponsePreview: String?
    public var fetchedAt: Date
    /// Timestamp of the last complete non-error reading when an error snapshot carries forward prior values.
    public var lastCompleteFetchedAt: Date?

    // Subscription quota telemetry (nil for pure prepaid API credit accounts)
    public var planName: String?
    public var quotaWindows: [QuotaWindow]?
    public var extraSpendText: String?

    public init(
        accountID: UUID,
        remaining: Double? = nil,
        total: Double? = nil,
        used: Double? = nil,
        currency: String = "USD",
        status: SnapshotStatus,
        errorMessage: String? = nil,
        httpStatusCode: Int? = nil,
        matchedRemainingPath: String? = nil,
        rawResponsePreview: String? = nil,
        fetchedAt: Date = Date(),
        lastCompleteFetchedAt: Date? = nil,
        planName: String? = nil,
        quotaWindows: [QuotaWindow]? = nil,
        extraSpendText: String? = nil
    ) {
        self.accountID = accountID
        self.remaining = remaining
        self.total = total
        self.used = used
        self.currency = currency
        self.status = status
        self.errorMessage = errorMessage
        self.httpStatusCode = httpStatusCode
        self.matchedRemainingPath = matchedRemainingPath
        self.rawResponsePreview = rawResponsePreview
        self.fetchedAt = fetchedAt
        self.lastCompleteFetchedAt = lastCompleteFetchedAt
        self.planName = planName
        self.quotaWindows = quotaWindows
        self.extraSpendText = extraSpendText
    }

    /// Resolves whether a progress gauge should compare against an API-reported total,
    /// an optional user reference budget, or none (open-ended prepaid wallet).
    public func ceiling(referenceBudget: Double?) -> BalanceCeiling {
        if let total, total > 0 {
            return .apiTotal(total)
        }
        if let referenceBudget, referenceBudget > 0 {
            return .referenceBudget(referenceBudget)
        }
        return .none
    }

    /// Fraction of credit remaining in [0, 1] when an API total or optional user reference budget exists.
    public func remainingFraction(referenceBudget: Double? = nil) -> Double? {
        guard let remaining, let ceilingValue = ceiling(referenceBudget: referenceBudget).amount else {
            return nil
        }
        return min(max(remaining / ceilingValue, 0.0), 1.0)
    }

    /// Convenience property for API-only remaining fraction.
    public var remainingFraction: Double? {
        remainingFraction(referenceBudget: nil)
    }

    public var hasQuotaWindows: Bool {
        !(quotaWindows?.isEmpty ?? true)
    }

    public var primaryQuotaWindow: QuotaWindow? {
        quotaWindows?.first
    }

    public var secondaryQuotaWindow: QuotaWindow? {
        guard let windows = quotaWindows, windows.count > 1 else { return nil }
        return windows[1]
    }

    public var lowestRemainingPercent: Double? {
        quotaWindows?.map(\.remainingPercent).min()
    }

    /// Compact readout for the macOS top Menu Bar showing both primary (e.g. 5h) and secondary (e.g. 7d) windows.
    public func compactMenuBarQuotaSummary(
        visibleWindows: [QuotaWindow]? = nil,
        metricStyle: QuotaMetricStyle = .remaining
    ) -> String? {
        let windows = visibleWindows ?? (quotaWindows ?? [])
        guard !windows.isEmpty else { return nil }
        guard windows.count >= 2 else {
            let only = windows[0]
            let pct = BalanceFormatter.formatPercent(only.displayedPercent(style: metricStyle))
            return visibleWindows != nil && (quotaWindows?.count ?? 0) > 1
                ? "\(only.compactTag) \(pct)"
                : pct
        }
        let first = windows[0]
        let second = windows.dropFirst().first(where: {
            $0.periodSeconds == 604_800 || $0.label.localizedCaseInsensitiveContains("weekly")
        }) ?? windows[1]
        let firstTag = first.compactTag
        let secondTag = second.compactTag == firstTag ? second.label : second.compactTag
        let firstPct = BalanceFormatter.formatPercent(first.displayedPercent(style: metricStyle))
        let secondPct = BalanceFormatter.formatPercent(second.displayedPercent(style: metricStyle))
        return "\(firstTag) \(firstPct) · \(secondTag) \(secondPct)"
    }

    /// Ultra-compact value segment used when 2+ providers are pinned side-by-side in the Menu Bar
    /// (e.g. `91%·85%` for dual-window subscriptions or `$14.25` for API credits).
    public func compactMultiPinMenuBarValue(
        visibleWindows: [QuotaWindow]? = nil,
        metricStyle: QuotaMetricStyle = .remaining
    ) -> String? {
        let windows = visibleWindows ?? (quotaWindows ?? [])
        if !windows.isEmpty {
            if windows.count >= 2 {
                let first = windows[0]
                let second = windows.dropFirst().first(where: {
                    $0.periodSeconds == 604_800 || $0.label.localizedCaseInsensitiveContains("weekly")
                }) ?? windows[1]
                let firstPct = BalanceFormatter.formatPercent(first.displayedPercent(style: metricStyle))
                let secondPct = BalanceFormatter.formatPercent(second.displayedPercent(style: metricStyle))
                return "\(firstPct)·\(secondPct)"
            }
            return BalanceFormatter.formatPercent(windows[0].displayedPercent(style: metricStyle))
        }
        if let rem = remaining {
            return BalanceFormatter.format(rem, currency: currency, compact: true)
        }
        return nil
    }

    public var isHealthy: Bool {
        status == .ok
    }

    public var isError: Bool {
        switch status {
        case .authError, .networkError, .parseError:
            return true
        case .ok, .lowBalance, .depleted:
            return false
        }
    }
}

/// Lightweight historical balance reading for sparklines and daily burn rate estimates.
public struct BalanceHistoryPoint: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var accountID: UUID
    public var remaining: Double
    public var currency: String
    public var timestamp: Date

    public init(
        id: UUID = UUID(),
        accountID: UUID,
        remaining: Double,
        currency: String,
        timestamp: Date = Date()
    ) {
        self.id = id
        self.accountID = accountID
        self.remaining = remaining
        self.currency = currency
        self.timestamp = timestamp
    }
}

public enum MenuBarDisplayMode: String, Codable, CaseIterable, Sendable, Identifiable {
    case pinnedAccount = "pinnedAccount"
    case mostUrgent = "mostUrgent"
    case onlyWhenLow = "onlyWhenLow"
    case iconOnly = "iconOnly"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .pinnedAccount: return "Pinned providers"
        case .mostUrgent: return "Most urgent"
        case .onlyWhenLow: return "Only when low"
        case .iconOnly: return "Icon only"
        }
    }

    public var summary: String {
        switch self {
        case .pinnedAccount:
            return "Always show your pinned providers side-by-side."
        case .mostUrgent:
            return "Show 1 auto-updating slot for whichever subscription or API is closest to running out."
        case .onlyWhenLow:
            return "Stay as a minimal icon while healthy; expand automatically when a provider hits Low alert or an error."
        case .iconOnly:
            return "Show only the CreditBar icon in the Menu Bar."
        }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        switch raw {
        case "pinnedAccount":
            self = .pinnedAccount
        case "mostUrgent", "lowestBalance":
            self = .mostUrgent
        case "onlyWhenLow":
            self = .onlyWhenLow
        case "iconOnly":
            self = .iconOnly
        case "totalUSD":
            self = .pinnedAccount
        default:
            self = .pinnedAccount
        }
    }
}

/// Pure, currency-agnostic selection logic for `Most urgent` and `Only when low` Menu Bar modes.
public enum MenuBarAccountSelector {
    /// Returns the single enabled account most urgently needing attention across Subscriptions and API Credits.
    /// Priority: Depleted > Below Low Alert (normalized ratio) > Auth/Fetch Error > Tightest healthy headroom.
    public static func mostUrgentAccount(
        accounts: [TrackedAccount],
        snapshots: [UUID: BalanceSnapshot]
    ) -> TrackedAccount? {
        let enabled = accounts.filter(\.isEnabled)
        guard !enabled.isEmpty else { return nil }

        let ranked: [(account: TrackedAccount, tier: Int, ratio: Double, order: Int)] = enabled.compactMap { account in
            guard let snap = snapshots[account.id] else { return nil }
            let score = urgencyScore(for: account, snapshot: snap)
            return (account, score.tier, score.ratio, account.sortOrder)
        }

        return ranked
            .min { lhs, rhs in
                if lhs.tier != rhs.tier { return lhs.tier < rhs.tier }
                if abs(lhs.ratio - rhs.ratio) > 0.0001 { return lhs.ratio < rhs.ratio }
                return lhs.order < rhs.order
            }?
            .account
    }

    /// Returns enabled accounts currently in `.depleted`, `.lowBalance`, or error states, ordered by urgency.
    public static func alertAccounts(
        accounts: [TrackedAccount],
        snapshots: [UUID: BalanceSnapshot]
    ) -> [TrackedAccount] {
        accounts
            .filter(\.isEnabled)
            .compactMap { account -> (account: TrackedAccount, tier: Int, ratio: Double, order: Int)? in
                guard let snap = snapshots[account.id], snap.status != .ok else { return nil }
                let score = urgencyScore(for: account, snapshot: snap)
                return (account, score.tier, score.ratio, account.sortOrder)
            }
            .sorted { lhs, rhs in
                if lhs.tier != rhs.tier { return lhs.tier < rhs.tier }
                if abs(lhs.ratio - rhs.ratio) > 0.0001 { return lhs.ratio < rhs.ratio }
                return lhs.order < rhs.order
            }
            .map(\.account)
    }

    private static func urgencyScore(
        for account: TrackedAccount,
        snapshot: BalanceSnapshot
    ) -> (tier: Int, ratio: Double) {
        if snapshot.status == .depleted {
            return (0, 0.0)
        }
        if snapshot.status == .lowBalance {
            if account.isSubscription {
                let visible = account.visibleQuotaWindows(from: snapshot.quotaWindows)
                let minPct = visible.map(\.remainingPercent).min() ?? snapshot.lowestRemainingPercent ?? 0
                let threshold = max(account.lowBalanceThreshold ?? 15.0, 1.0)
                return (1, min(max(minPct / threshold, 0.0), 1.0))
            }
            let remaining = max(snapshot.remaining ?? 0, 0)
            let threshold = max(account.lowBalanceThreshold ?? 2.0, 0.01)
            return (1, min(max(remaining / threshold, 0.0), 1.0))
        }
        if snapshot.isError {
            return (2, 0.0)
        }

        // Healthy (.ok)
        if account.isSpendOnlyTracker {
            return (4, 0.0)
        }
        if account.isSubscription {
            let visible = account.visibleQuotaWindows(from: snapshot.quotaWindows)
            let minPct = visible.map(\.remainingPercent).min() ?? snapshot.lowestRemainingPercent ?? 100.0
            return (3, min(max(minPct / 100.0, 0.0), 1.0))
        }
        if let fraction = snapshot.remainingFraction(referenceBudget: account.referenceBudget) {
            return (3, min(max(fraction, 0.0), 1.0))
        }
        let remaining = max(snapshot.remaining ?? 0, 0)
        let threshold = max(account.lowBalanceThreshold ?? 2.0, 0.01)
        // Normalize open-ended prepaid headroom (1x alert = 0.20, 2.5x = 0.50, >=5x = 1.0)
        // so USD, CNY, and Subscription % compare fairly without currency conversion.
        let normalizedHeadroom = min(max((remaining / threshold) / 5.0, 0.0), 1.0)
        return (3, normalizedHeadroom)
    }
}

public enum MenuBarLayoutStyle: String, Codable, CaseIterable, Sendable, Identifiable {
    case labeledTwoLine = "labeledTwoLine"
    case compactTwoLine = "compactTwoLine"
    case pillChips = "pillChips"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .labeledTwoLine: return "Labeled"
        case .compactTwoLine: return "Compact"
        case .pillChips: return "Pill Chips"
        }
    }

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = Self(rawValue: raw) ?? .labeledTwoLine
    }
}

public enum AppThemePreference: String, Codable, CaseIterable, Sendable, Identifiable {
    case system = "system"
    case light = "light"
    case dark = "dark"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .system: return "System"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = Self(rawValue: raw) ?? .system
    }
}

public enum QuotaMetricStyle: String, Codable, CaseIterable, Sendable, Identifiable {
    case remaining = "remaining"
    case used = "used"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .remaining: return "Remaining %"
        case .used: return "Used %"
        }
    }

    public var shortSuffix: String {
        switch self {
        case .remaining: return "left"
        case .used: return "used"
        }
    }

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = Self(rawValue: raw) ?? .remaining
    }
}

public enum PopoverDensity: String, Codable, CaseIterable, Sendable, Identifiable {
    case comfortable = "comfortable"
    case compact = "compact"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .comfortable: return "Comfortable"
        case .compact: return "Compact"
        }
    }

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = Self(rawValue: raw) ?? .comfortable
    }
}

public enum GaugeColorStyle: String, Codable, CaseIterable, Sendable, Identifiable {
    case monochrome = "monochrome"
    case accent = "accent"
    case semantic = "semantic"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .monochrome: return "Monochrome"
        case .accent: return "System accent"
        case .semantic: return "Status color"
        }
    }

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        self = Self(rawValue: raw) ?? .monochrome
    }
}

public struct AppPreferences: Codable, Hashable, Sendable {
    public var refreshIntervalMinutes: Int
    public var menuBarDisplayMode: MenuBarDisplayMode
    public var menuBarLayoutStyle: MenuBarLayoutStyle
    public var hideMenuBarValues: Bool
    public var notifyOnLowBalance: Bool
    public var showDockIcon: Bool

    // Info / display fields
    public var quotaMetricStyle: QuotaMetricStyle
    public var showResetCountdown: Bool
    public var showPlanBadge: Bool
    public var showAccountEmail: Bool
    public var showExtraSpend: Bool
    public var showBurnRate: Bool
    public var showProgressBars: Bool

    // Appearance
    public var theme: AppThemePreference
    public var popoverDensity: PopoverDensity
    public var gaugeColorStyle: GaugeColorStyle

    // Software Updates
    public var automaticallyChecksForUpdates: Bool
    public var skippedUpdateVersion: String?
    public var lastUpdateCheckAt: Date?
    public var lastUpdateETag: String?

    public init(
        refreshIntervalMinutes: Int = 15,
        menuBarDisplayMode: MenuBarDisplayMode = .pinnedAccount,
        menuBarLayoutStyle: MenuBarLayoutStyle = .labeledTwoLine,
        hideMenuBarValues: Bool = false,
        notifyOnLowBalance: Bool = true,
        showDockIcon: Bool = false,
        quotaMetricStyle: QuotaMetricStyle = .remaining,
        showResetCountdown: Bool = true,
        showPlanBadge: Bool = true,
        showAccountEmail: Bool = true,
        showExtraSpend: Bool = true,
        showBurnRate: Bool = true,
        showProgressBars: Bool = true,
        theme: AppThemePreference = .system,
        popoverDensity: PopoverDensity = .comfortable,
        gaugeColorStyle: GaugeColorStyle = .monochrome,
        automaticallyChecksForUpdates: Bool = true,
        skippedUpdateVersion: String? = nil,
        lastUpdateCheckAt: Date? = nil,
        lastUpdateETag: String? = nil
    ) {
        self.refreshIntervalMinutes = refreshIntervalMinutes
        self.menuBarDisplayMode = menuBarDisplayMode
        self.menuBarLayoutStyle = menuBarLayoutStyle
        self.hideMenuBarValues = hideMenuBarValues
        self.notifyOnLowBalance = notifyOnLowBalance
        self.showDockIcon = showDockIcon
        self.quotaMetricStyle = quotaMetricStyle
        self.showResetCountdown = showResetCountdown
        self.showPlanBadge = showPlanBadge
        self.showAccountEmail = showAccountEmail
        self.showExtraSpend = showExtraSpend
        self.showBurnRate = showBurnRate
        self.showProgressBars = showProgressBars
        self.theme = theme
        self.popoverDensity = popoverDensity
        self.gaugeColorStyle = gaugeColorStyle
        self.automaticallyChecksForUpdates = automaticallyChecksForUpdates
        self.skippedUpdateVersion = skippedUpdateVersion
        self.lastUpdateCheckAt = lastUpdateCheckAt
        self.lastUpdateETag = lastUpdateETag
    }

    private enum CodingKeys: String, CodingKey {
        case refreshIntervalMinutes, menuBarDisplayMode, menuBarLayoutStyle, hideMenuBarValues, notifyOnLowBalance, showDockIcon
        case quotaMetricStyle, showResetCountdown, showPlanBadge, showAccountEmail
        case showExtraSpend, showBurnRate, showProgressBars
        case theme, popoverDensity, gaugeColorStyle
        case automaticallyChecksForUpdates, skippedUpdateVersion, lastUpdateCheckAt, lastUpdateETag
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        refreshIntervalMinutes = try c.decodeIfPresent(Int.self, forKey: .refreshIntervalMinutes) ?? 15
        menuBarDisplayMode = try c.decodeIfPresent(MenuBarDisplayMode.self, forKey: .menuBarDisplayMode) ?? .pinnedAccount
        menuBarLayoutStyle = try c.decodeIfPresent(MenuBarLayoutStyle.self, forKey: .menuBarLayoutStyle) ?? .labeledTwoLine
        hideMenuBarValues = try c.decodeIfPresent(Bool.self, forKey: .hideMenuBarValues) ?? false
        notifyOnLowBalance = try c.decodeIfPresent(Bool.self, forKey: .notifyOnLowBalance) ?? true
        showDockIcon = try c.decodeIfPresent(Bool.self, forKey: .showDockIcon) ?? false
        quotaMetricStyle = try c.decodeIfPresent(QuotaMetricStyle.self, forKey: .quotaMetricStyle) ?? .remaining
        showResetCountdown = try c.decodeIfPresent(Bool.self, forKey: .showResetCountdown) ?? true
        showPlanBadge = try c.decodeIfPresent(Bool.self, forKey: .showPlanBadge) ?? true
        showAccountEmail = try c.decodeIfPresent(Bool.self, forKey: .showAccountEmail) ?? true
        showExtraSpend = try c.decodeIfPresent(Bool.self, forKey: .showExtraSpend) ?? true
        showBurnRate = try c.decodeIfPresent(Bool.self, forKey: .showBurnRate) ?? true
        showProgressBars = try c.decodeIfPresent(Bool.self, forKey: .showProgressBars) ?? true
        theme = try c.decodeIfPresent(AppThemePreference.self, forKey: .theme) ?? .system
        popoverDensity = try c.decodeIfPresent(PopoverDensity.self, forKey: .popoverDensity) ?? .comfortable
        gaugeColorStyle = try c.decodeIfPresent(GaugeColorStyle.self, forKey: .gaugeColorStyle) ?? .monochrome
        automaticallyChecksForUpdates = try c.decodeIfPresent(Bool.self, forKey: .automaticallyChecksForUpdates) ?? true
        skippedUpdateVersion = try c.decodeIfPresent(String.self, forKey: .skippedUpdateVersion)
        lastUpdateCheckAt = try c.decodeIfPresent(Date.self, forKey: .lastUpdateCheckAt)
        lastUpdateETag = try c.decodeIfPresent(String.self, forKey: .lastUpdateETag)
    }
}

/// Complete state file shared between the main macOS app and the WidgetKit extension.
public struct SharedAppState: Codable, Hashable, Sendable {
    public var accounts: [TrackedAccount]
    public var snapshots: [UUID: BalanceSnapshot]
    public var history: [BalanceHistoryPoint]
    public var customPresets: [ProviderPreset]
    public var preferences: AppPreferences
    public var keychainApprovalNeeded: Bool
    public var updatedAt: Date

    public init(
        accounts: [TrackedAccount] = [],
        snapshots: [UUID: BalanceSnapshot] = [:],
        history: [BalanceHistoryPoint] = [],
        customPresets: [ProviderPreset] = [],
        preferences: AppPreferences = AppPreferences(),
        keychainApprovalNeeded: Bool = false,
        updatedAt: Date = Date()
    ) {
        self.accounts = accounts
        self.snapshots = snapshots
        self.history = history
        self.customPresets = customPresets
        self.preferences = preferences
        self.keychainApprovalNeeded = keychainApprovalNeeded
        self.updatedAt = updatedAt
    }

    private enum CodingKeys: String, CodingKey {
        case accounts, snapshots, history, customPresets, preferences, keychainApprovalNeeded, updatedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        accounts = (try? c.decodeIfPresent([LossyElement<TrackedAccount>].self, forKey: .accounts))?
            .compactMap(\.value) ?? []
        snapshots = (try? c.decodeIfPresent([UUID: BalanceSnapshot].self, forKey: .snapshots)) ?? [:]
        history = (try? c.decodeIfPresent([LossyElement<BalanceHistoryPoint>].self, forKey: .history))?
            .compactMap(\.value) ?? []
        customPresets = (try? c.decodeIfPresent([LossyElement<ProviderPreset>].self, forKey: .customPresets))?
            .compactMap(\.value) ?? []
        preferences = (try? c.decodeIfPresent(AppPreferences.self, forKey: .preferences)) ?? AppPreferences()
        keychainApprovalNeeded = (try? c.decodeIfPresent(Bool.self, forKey: .keychainApprovalNeeded)) ?? false
        updatedAt = (try? c.decodeIfPresent(Date.self, forKey: .updatedAt)) ?? Date()
    }
}

/// Decodes array items individually so a single schema-incompatible item (e.g. after downgrading)
/// never discards the rest of the user's saved state.
private struct LossyElement<Element: Decodable>: Decodable {
    let value: Element?

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        self.value = try? container.decode(Element.self)
    }
}
