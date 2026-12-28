import Foundation
import Security

public enum SharedConstants {
    /// App Group used to share non-secret balance snapshots between the main macOS app and WidgetKit extension.
    /// Update the prefix if you sign with your own Apple Developer Team ID.
    public static let appGroupID = "group.com.creditbar.shared"
    public static let stateFileName = "creditbar-state.json"
    public static let demoStateFileName = "creditbar-demo-state.json"
    public static let widgetKind = "com.creditbar.widget.balance"
}

/// Persists non-secret app configuration, latest balance snapshots, and local balance history.
/// Automatically prefers the App Group container (for WidgetKit sharing) and falls back cleanly
/// to `~/Library/Application Support/CreditBar` when running unsigned or in unit tests.
public final class SharedStore: @unchecked Sendable {
    private let fileURL: URL
    private let fileManager: FileManager
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    public init(fileURL: URL? = nil, fileManager: FileManager = .default) {
        self.fileManager = fileManager
        self.fileURL = fileURL ?? SharedStore.resolveDefaultStateURL(fileManager: fileManager)

        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        self.encoder = enc

        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        self.decoder = dec
    }

    public var storagePath: String {
        fileURL.path
    }

    /// Separate file exclusively for Demo Mode so real user data in `creditbar-state.json` is never overwritten.
    public var demoFileURL: URL {
        fileURL.deletingLastPathComponent().appendingPathComponent(SharedConstants.demoStateFileName)
    }

    public var isDemoStateActive: Bool {
        fileManager.fileExists(atPath: demoFileURL.path)
    }

    public func loadState() -> SharedAppState {
        load(from: fileURL)
    }

    public func saveState(_ state: SharedAppState) throws {
        try save(state, to: fileURL)
    }

    public func loadDemoState() -> SharedAppState? {
        guard fileManager.fileExists(atPath: demoFileURL.path),
              let data = try? Data(contentsOf: demoFileURL),
              let decoded = try? decoder.decode(SharedAppState.self, from: data) else {
            return nil
        }
        return decoded
    }

    public func saveDemoState(_ state: SharedAppState) throws {
        try save(state, to: demoFileURL)
    }

    public func clearDemoState() {
        try? fileManager.removeItem(at: demoFileURL)
    }

    /// Used by WidgetKit to mirror Demo Mode while active and revert automatically to real state on exit.
    public func loadEffectiveState() -> (state: SharedAppState, isDemo: Bool) {
        if let demo = loadDemoState() {
            return (demo, true)
        }
        return (loadState(), false)
    }

    private func load(from url: URL) -> SharedAppState {
        guard fileManager.fileExists(atPath: url.path),
              let data = try? Data(contentsOf: url),
              var decoded = try? decoder.decode(SharedAppState.self, from: data) else {
            return SharedAppState()
        }
        decoded.accounts = PresetCatalog.migrateLegacyAccounts(decoded.accounts)
        return decoded
    }

    private func save(_ state: SharedAppState, to url: URL) throws {
        let directory = url.deletingLastPathComponent()
        if !fileManager.fileExists(atPath: directory.path) {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        var copy = state
        copy.updatedAt = Date()
        let data = try encoder.encode(copy)
        try data.write(to: url, options: [.atomic])
    }

    /// Appends a snapshot reading to history with deduplication and retention pruning (30 days / max 500 pts/account).
    public static func appendingHistory(
        from snapshot: BalanceSnapshot,
        into history: [BalanceHistoryPoint],
        minimumInterval: TimeInterval = 600,
        retentionDays: Int = 30
    ) -> [BalanceHistoryPoint] {
        guard let remaining = snapshot.remaining else { return history }

        var updated = history
        let lastForAccount = updated
            .filter { $0.accountID == snapshot.accountID }
            .max(by: { $0.timestamp < $1.timestamp })

        let shouldRecord: Bool
        if let last = lastForAccount {
            let valueChanged = abs(last.remaining - remaining) > 0.0001
            let intervalElapsed = snapshot.fetchedAt.timeIntervalSince(last.timestamp) >= minimumInterval
            shouldRecord = valueChanged || intervalElapsed
        } else {
            shouldRecord = true
        }

        if shouldRecord {
            updated.append(
                BalanceHistoryPoint(
                    accountID: snapshot.accountID,
                    remaining: remaining,
                    currency: snapshot.currency,
                    timestamp: snapshot.fetchedAt
                )
            )
        }

        let cutoff = Calendar.current.date(byAdding: .day, value: -retentionDays, to: snapshot.fetchedAt)
            ?? snapshot.fetchedAt.addingTimeInterval(-Double(retentionDays) * 86_400)
        updated = updated.filter { $0.timestamp >= cutoff }

        // Keep at most 500 points per account
        let grouped = Dictionary(grouping: updated, by: \.accountID)
        var pruned: [BalanceHistoryPoint] = []
        for (_, points) in grouped {
            let sorted = points.sorted(by: { $0.timestamp < $1.timestamp })
            if sorted.count > 500 {
                pruned.append(contentsOf: sorted.suffix(500))
            } else {
                pruned.append(contentsOf: sorted)
            }
        }
        return pruned.sorted(by: { $0.timestamp < $1.timestamp })
    }

    /// Estimates average daily spend (positive number = dollars/units spent per day) over recent history.
    /// Ignores top-up jumps (where balance increases) so burn rate stays accurate after recharging.
    public static func estimatedDailyBurnRate(
        for accountID: UUID,
        history: [BalanceHistoryPoint],
        windowDays: Int = 7,
        now: Date = Date()
    ) -> Double? {
        let cutoff = now.addingTimeInterval(-Double(windowDays) * 86_400)
        let points = history
            .filter { $0.accountID == accountID && $0.timestamp >= cutoff }
            .sorted(by: { $0.timestamp < $1.timestamp })

        guard points.count >= 2,
              let first = points.first,
              let last = points.last else {
            return nil
        }

        let elapsedDays = last.timestamp.timeIntervalSince(first.timestamp) / 86_400
        guard elapsedDays >= 0.05 else { return nil }

        var totalDropped = 0.0
        for index in 1..<points.count {
            let delta = points[index - 1].remaining - points[index].remaining
            if delta > 0 {
                totalDropped += delta
            }
        }

        return totalDropped / elapsedDays
    }

    /// Estimates remaining runway in days from current remaining balance and daily burn rate.
    public static func estimatedDaysRemaining(remaining: Double?, dailyBurnRate: Double?) -> Int? {
        guard let remaining, remaining.isFinite, remaining > 0,
              let rate = dailyBurnRate, rate.isFinite, rate > 0.001 else {
            return nil
        }
        let ratio = min(remaining / rate, 9999.0)
        return max(Int(ratio.rounded(.down)), 0)
    }

    /// Computes how many seconds to wait before the next automatic refresh given `lastSyncDate`
    /// and the user's configured `intervalMinutes`. Returns `0` immediately when data has never
    /// been synced or elapsed time already meets/exceeds the configured interval (for example,
    /// synced 13 minutes ago and interval was just changed to 5 minutes).
    public static func nextAutoRefreshDelay(
        lastSyncDate: Date?,
        intervalMinutes: Int,
        now: Date = Date()
    ) -> TimeInterval {
        let intervalSeconds = TimeInterval(max(intervalMinutes, 1) * 60)
        guard let lastSyncDate else { return 0 }
        let elapsed = now.timeIntervalSince(lastSyncDate)
        if elapsed < 0 {
            return intervalSeconds
        }
        return max(0, intervalSeconds - elapsed)
    }

    public static func resolveDefaultStateURL(fileManager: FileManager = .default) -> URL {
        if hasAppGroupEntitlement(SharedConstants.appGroupID),
           let groupContainer = fileManager.containerURL(forSecurityApplicationGroupIdentifier: SharedConstants.appGroupID) {
            return groupContainer.appendingPathComponent(SharedConstants.stateFileName)
        }
        if let pw = getpwuid(getuid()), let homeDir = pw.pointee.pw_dir {
            let realHome = URL(fileURLWithPath: String(cString: homeDir), isDirectory: true)
            return realHome
                .appendingPathComponent("Library", isDirectory: true)
                .appendingPathComponent("Application Support", isDirectory: true)
                .appendingPathComponent("CreditBar", isDirectory: true)
                .appendingPathComponent(SharedConstants.stateFileName)
        }
        let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.temporaryDirectory
        return appSupport
            .appendingPathComponent("CreditBar", isDirectory: true)
            .appendingPathComponent(SharedConstants.stateFileName)
    }

    /// Verifies that the running binary actually carries the App Group entitlement before
    /// attempting to read or write `~/Library/Group Containers/`. On macOS 15+, calling
    /// `containerURL(forSecurityApplicationGroupIdentifier:)` returns a non-nil path even
    /// for ad-hoc signed builds without the entitlement, whose writes then fail with EPERM.
    public static func hasAppGroupEntitlement(_ groupID: String) -> Bool {
        guard let task = SecTaskCreateFromSelf(nil),
              let raw = SecTaskCopyValueForEntitlement(
                task,
                "com.apple.security.application-groups" as CFString,
                nil
              ) else {
            return false
        }
        guard let groups = raw as? [String] else {
            return false
        }
        return groups.contains(groupID)
    }
}
