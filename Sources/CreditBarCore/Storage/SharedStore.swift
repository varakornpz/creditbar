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
    private let stateLock = NSLock()
    private var _lastCorruptBackupURL: URL?

    public init(fileURL: URL? = nil, fileManager: FileManager = .default) {
        self.fileManager = fileManager
        self.fileURL = fileURL ?? SharedStore.resolveDefaultStateURL(fileManager: fileManager)
    }

    /// Populated if `loadState()` had to quarantine an unreadable/corrupt state file before resetting.
    public var lastCorruptBackupURL: URL? {
        stateLock.lock()
        defer { stateLock.unlock() }
        return _lastCorruptBackupURL
    }

    private static func makeEncoder() -> JSONEncoder {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        return enc
    }

    private static func makeDecoder() -> JSONDecoder {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return dec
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
        load(from: fileURL, backupOnCorruption: true)
    }

    public func saveState(
        _ state: SharedAppState,
        preservingUnmigratedAccountIDs: Set<UUID> = []
    ) throws {
        try save(state, to: fileURL, preservingUnmigratedAccountIDs: preservingUnmigratedAccountIDs)
    }

    public func loadDemoState() -> SharedAppState? {
        guard fileManager.fileExists(atPath: demoFileURL.path),
              let data = try? Data(contentsOf: demoFileURL),
              let decoded = try? Self.makeDecoder().decode(SharedAppState.self, from: data) else {
            return nil
        }
        return decoded
    }

    public func saveDemoState(_ state: SharedAppState) throws {
        try save(state, to: demoFileURL, preservingUnmigratedAccountIDs: [])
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

    private func load(from url: URL, backupOnCorruption: Bool = false) -> SharedAppState {
        guard fileManager.fileExists(atPath: url.path) else {
            return SharedAppState()
        }
        guard let data = try? Data(contentsOf: url), !data.isEmpty else {
            return SharedAppState()
        }
        do {
            var decoded = try Self.makeDecoder().decode(SharedAppState.self, from: data)
            decoded.accounts = PresetCatalog.migrateLegacyAccounts(decoded.accounts)
            return decoded
        } catch {
            if backupOnCorruption {
                let backup = quarantineCorruptStateFile(at: url)
                stateLock.lock()
                _lastCorruptBackupURL = backup
                stateLock.unlock()
            }
            return SharedAppState()
        }
    }

    private func quarantineCorruptStateFile(at url: URL) -> URL? {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let stamp = formatter.string(from: Date())
        let baseName = url.deletingPathExtension().lastPathComponent
        let backupURL = url.deletingLastPathComponent()
            .appendingPathComponent("\(baseName).corrupt-\(stamp).json")
        do {
            if fileManager.fileExists(atPath: backupURL.path) {
                try fileManager.removeItem(at: backupURL)
            }
            try fileManager.copyItem(at: url, to: backupURL)
            return backupURL
        } catch {
            return nil
        }
    }

    private func save(
        _ state: SharedAppState,
        to url: URL,
        preservingUnmigratedAccountIDs: Set<UUID> = []
    ) throws {
        let directory = url.deletingLastPathComponent()
        if !fileManager.fileExists(atPath: directory.path) {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        var copy = Self.sanitizedForPersistence(
            state,
            preservingUnmigratedAccountIDs: preservingUnmigratedAccountIDs
        )
        copy.updatedAt = Date()
        let data = try Self.makeEncoder().encode(copy)
        try data.write(to: url, options: [.atomic])
    }

    /// Strips volatile raw API payloads and potentially sensitive custom headers, request bodies,
    /// and URL query parameters before writing `creditbar-state.json` (which is also readable by the WidgetKit extension).
    public static func sanitizedForPersistence(
        _ state: SharedAppState,
        preservingUnmigratedAccountIDs: Set<UUID> = []
    ) -> SharedAppState {
        var sanitized = state
        sanitized.accounts = state.accounts.map { account in
            var copy = account
            if !preservingUnmigratedAccountIDs.contains(account.id) {
                copy.endpointURL = PresetCatalog.sanitizedEndpointURLForPlaintext(account.endpointURL)
                copy.extraHeaders = PresetCatalog.sanitizedHeadersForPlaintext(account.extraHeaders)
                if !PresetCatalog.isSafePlaintextRequestBody(account.requestBody) {
                    copy.requestBody = nil
                }
            }
            return copy
        }
        sanitized.snapshots = state.snapshots.mapValues { snapshot in
            var copy = snapshot
            copy.rawResponsePreview = nil
            return copy
        }
        sanitized.customPresets = state.customPresets.map(PresetCatalog.sanitizedForExport)
        return sanitized
    }

    /// Appends a snapshot reading to history with currency-aware deduplication and tiered downsampling
    /// so full 7-day and 30-day charts keep complete time coverage without exceeding storage limits.
    public static func appendingHistory(
        from snapshot: BalanceSnapshot,
        into history: [BalanceHistoryPoint],
        minimumInterval: TimeInterval = 600,
        retentionDays: Int = 30
    ) -> [BalanceHistoryPoint] {
        guard !snapshot.isError, let remaining = snapshot.remaining else { return history }

        var updated = history
        let lastForAccount = updated
            .filter { $0.accountID == snapshot.accountID }
            .max(by: { $0.timestamp < $1.timestamp })

        let normalizedCurrency = snapshot.currency.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let shouldRecord: Bool
        if let last = lastForAccount {
            let valueChanged = abs(last.remaining - remaining) > 0.0001
            let currencyChanged = last.currency.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() != normalizedCurrency
            let intervalElapsed = snapshot.fetchedAt.timeIntervalSince(last.timestamp) >= minimumInterval
            shouldRecord = valueChanged || currencyChanged || intervalElapsed
        } else {
            shouldRecord = true
        }

        if shouldRecord {
            updated.append(
                BalanceHistoryPoint(
                    accountID: snapshot.accountID,
                    remaining: remaining,
                    currency: normalizedCurrency.isEmpty ? "USD" : normalizedCurrency,
                    timestamp: snapshot.fetchedAt
                )
            )
        }

        let referenceNow = max(snapshot.fetchedAt, updated.map(\.timestamp).max() ?? snapshot.fetchedAt)
        let cutoff = Calendar.current.date(byAdding: .day, value: -retentionDays, to: referenceNow)
            ?? referenceNow.addingTimeInterval(-Double(retentionDays) * 86_400)
        updated = updated.filter { $0.timestamp >= cutoff }

        // Tiered retention per account:
        // - Recent 48h: keep fine-grained samples
        // - 2d..7d: downsample to 1 point per (currency, hour) when over cap
        // - 7d..30d: downsample to 1 point per (currency, day) when over cap
        // Always preserves the earliest retained point so full 7D/30D spans never truncate.
        let grouped = Dictionary(grouping: updated, by: \.accountID)
        var pruned: [BalanceHistoryPoint] = []
        for (_, points) in grouped {
            let sorted = points.sorted(by: { $0.timestamp < $1.timestamp })
            pruned.append(contentsOf: downsampleAccountHistory(sorted, referenceNow: referenceNow, maxPoints: 500))
        }
        return pruned.sorted(by: { $0.timestamp < $1.timestamp })
    }

    private static func downsampleAccountHistory(
        _ sorted: [BalanceHistoryPoint],
        referenceNow: Date,
        maxPoints: Int
    ) -> [BalanceHistoryPoint] {
        guard sorted.count > maxPoints else { return sorted }

        let fineCutoff = referenceNow.addingTimeInterval(-48 * 3600)
        let hourlyCutoff = referenceNow.addingTimeInterval(-7 * 86_400)

        let recent = sorted.filter { $0.timestamp >= fineCutoff }
        let mid = sorted.filter { $0.timestamp >= hourlyCutoff && $0.timestamp < fineCutoff }
        let older = sorted.filter { $0.timestamp < hourlyCutoff }

        let compactMid = bucketKeepLatest(mid, bucketSeconds: 3600)
        let compactOlder = bucketKeepLatest(older, bucketSeconds: 86_400)

        var merged = (compactOlder + compactMid + recent).sorted(by: { $0.timestamp < $1.timestamp })
        if merged.count <= maxPoints {
            return merged
        }

        // If recent 48h itself is extremely dense (e.g. rapid manual refreshes), thin recent points
        // to 30m buckets while always preserving the earliest and latest endpoints.
        let compactRecent = bucketKeepLatest(recent, bucketSeconds: 1800)
        merged = (compactOlder + compactMid + compactRecent).sorted(by: { $0.timestamp < $1.timestamp })
        if merged.count <= maxPoints {
            return merged
        }

        // Final uniform stride fallback preserving both first and last points.
        guard let first = merged.first, let last = merged.last else { return merged }
        let inner = Array(merged.dropFirst().dropLast())
        let targetInner = max(0, maxPoints - 2)
        guard targetInner > 0, !inner.isEmpty else { return [first, last] }
        let step = Double(inner.count) / Double(targetInner)
        var sampled: [BalanceHistoryPoint] = [first]
        for idx in 0..<targetInner {
            let pick = min(Int(Double(idx) * step), inner.count - 1)
            sampled.append(inner[pick])
        }
        sampled.append(last)
        return sampled
    }

    private static func bucketKeepLatest(
        _ sorted: [BalanceHistoryPoint],
        bucketSeconds: TimeInterval
    ) -> [BalanceHistoryPoint] {
        guard !sorted.isEmpty else { return [] }
        struct BucketKey: Hashable {
            let bucket: Int64
            let currency: String
        }
        var order: [BucketKey] = []
        var latestByKey: [BucketKey: BalanceHistoryPoint] = [:]
        for point in sorted {
            let b = Int64(floor(point.timestamp.timeIntervalSince1970 / bucketSeconds))
            let curr = point.currency.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
            let key = BucketKey(bucket: b, currency: curr)
            if latestByKey[key] == nil {
                order.append(key)
            }
            // Keep the first point in the earliest bucket so start-of-window timestamps stay exact,
            // and keep the latest point in subsequent buckets.
            if key == order.first && latestByKey[key] != nil {
                // Keep earliest anchor AND allow later reading if significantly different
                continue
            }
            latestByKey[key] = point
        }
        return order.compactMap { latestByKey[$0] }
    }

    /// Estimates average daily spend (positive number = dollars/units spent per day) over recent history.
    /// Ignores top-up jumps (where balance increases) so burn rate stays accurate after recharging.
    public static func estimatedDailyBurnRate(
        for accountID: UUID,
        history: [BalanceHistoryPoint],
        windowDays: Int = 7,
        currency: String? = nil,
        now: Date = Date()
    ) -> Double? {
        let cutoff = now.addingTimeInterval(-Double(windowDays) * 86_400)
        let recent = history
            .filter { $0.accountID == accountID && $0.timestamp >= cutoff }
            .sorted(by: { $0.timestamp < $1.timestamp })

        guard let latestPoint = recent.last else { return nil }
        let targetCurrency = (currency ?? latestPoint.currency)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .uppercased()
        let points = recent.filter {
            $0.currency.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() == targetCurrency
        }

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
