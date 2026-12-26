import Foundation

public enum SnapshotStatus: String, Codable, Sendable {
    case ok
    case lowBalance
    case depleted
    case authError
    case networkError
    case parseError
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

/// Latest balance snapshot for a single tracked account.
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
        fetchedAt: Date = Date()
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
    case totalUSD = "totalUSD"
    case pinnedAccount = "pinnedAccount"
    case lowestBalance = "lowestBalance"
    case iconOnly = "iconOnly"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .totalUSD: return "Total USD balance"
        case .pinnedAccount: return "Pinned account"
        case .lowestBalance: return "Lowest balance"
        case .iconOnly: return "Icon only"
        }
    }
}

public struct AppPreferences: Codable, Hashable, Sendable {
    public var refreshIntervalMinutes: Int
    public var menuBarDisplayMode: MenuBarDisplayMode
    public var notifyOnLowBalance: Bool

    public init(
        refreshIntervalMinutes: Int = 15,
        menuBarDisplayMode: MenuBarDisplayMode = .iconOnly,
        notifyOnLowBalance: Bool = true
    ) {
        self.refreshIntervalMinutes = refreshIntervalMinutes
        self.menuBarDisplayMode = menuBarDisplayMode
        self.notifyOnLowBalance = notifyOnLowBalance
    }
}

/// Complete state file shared between the main macOS app and the WidgetKit extension.
public struct SharedAppState: Codable, Hashable, Sendable {
    public var accounts: [TrackedAccount]
    public var snapshots: [UUID: BalanceSnapshot]
    public var history: [BalanceHistoryPoint]
    public var customPresets: [ProviderPreset]
    public var preferences: AppPreferences
    public var updatedAt: Date

    public init(
        accounts: [TrackedAccount] = [],
        snapshots: [UUID: BalanceSnapshot] = [:],
        history: [BalanceHistoryPoint] = [],
        customPresets: [ProviderPreset] = [],
        preferences: AppPreferences = AppPreferences(),
        updatedAt: Date = Date()
    ) {
        self.accounts = accounts
        self.snapshots = snapshots
        self.history = history
        self.customPresets = customPresets
        self.preferences = preferences
        self.updatedAt = updatedAt
    }
}
