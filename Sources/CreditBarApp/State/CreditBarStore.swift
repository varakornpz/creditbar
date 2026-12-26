import Foundation
import Observation
import UserNotifications
import WidgetKit
import CreditBarCore

@Observable
@MainActor
final class CreditBarStore {
    var accounts: [TrackedAccount] = []
    var snapshots: [UUID: BalanceSnapshot] = [:]
    var history: [BalanceHistoryPoint] = []
    var customPresets: [ProviderPreset] = []
    var preferences: AppPreferences = AppPreferences()

    var selectedAccountID: UUID?
    var isRefreshingAll: Bool = false
    var refreshingAccountIDs: Set<UUID> = []
    var lastSyncDate: Date?
    var statusBannerMessage: String?

    private let sharedStore: SharedStore
    private let secretStore: SecretStoreProtocol
    private let fetcher: BalanceFetcher
    private var autoRefreshTask: Task<Void, Never>?

    init(
        sharedStore: SharedStore = SharedStore(),
        secretStore: SecretStoreProtocol = KeychainSecretStore(),
        fetcher: BalanceFetcher = BalanceFetcher()
    ) {
        self.sharedStore = sharedStore
        self.secretStore = secretStore
        self.fetcher = fetcher
        loadPersistedState()
        startAutoRefreshLoop()
    }

    var allPresets: [ProviderPreset] {
        PresetCatalog.mergedPresets(customPresets: customPresets)
    }

    var sortedAccounts: [TrackedAccount] {
        accounts.sorted {
            if $0.isPinnedToMenuBar != $1.isPinnedToMenuBar {
                return $0.isPinnedToMenuBar && !$1.isPinnedToMenuBar
            }
            if $0.sortOrder != $1.sortOrder {
                return $0.sortOrder < $1.sortOrder
            }
            return $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending
        }
    }

    var totalsByCurrency: [(currency: String, total: Double)] {
        BalanceFormatter.totalsByCurrency(accounts: accounts, snapshots: snapshots)
    }

    var attentionCount: Int {
        accounts.filter { account in
            guard account.isEnabled, let snap = snapshots[account.id] else { return false }
            return snap.status != .ok
        }.count
    }

    var menuBarTitle: String {
        switch preferences.menuBarDisplayMode {
        case .iconOnly:
            return ""
        case .totalUSD:
            if let primary = totalsByCurrency.first {
                return BalanceFormatter.format(primary.total, currency: primary.currency, compact: true)
            }
            return accounts.isEmpty ? "CreditBar" : "—"
        case .pinnedAccount:
            if let pinned = sortedAccounts.first(where: { $0.isPinnedToMenuBar && $0.isEnabled }),
               let snap = snapshots[pinned.id] {
                return BalanceFormatter.format(snap.remaining, currency: snap.currency, compact: true)
            }
            if let primary = totalsByCurrency.first {
                return BalanceFormatter.format(primary.total, currency: primary.currency, compact: true)
            }
            return "—"
        case .lowestBalance:
            let lowest = accounts
                .filter(\.isEnabled)
                .compactMap { snapshots[$0.id] }
                .filter { $0.remaining != nil }
                .min { ($0.remaining ?? .greatestFiniteMagnitude) < ($1.remaining ?? .greatestFiniteMagnitude) }
            if let lowest {
                return BalanceFormatter.format(lowest.remaining, currency: lowest.currency, compact: true)
            }
            return "—"
        }
    }

    var storageLocationPath: String {
        sharedStore.storagePath
    }

    // MARK: - Persistence

    func loadPersistedState() {
        let state = sharedStore.loadState()
        self.accounts = state.accounts
        self.snapshots = state.snapshots
        self.history = state.history
        self.customPresets = state.customPresets
        self.preferences = state.preferences
        self.lastSyncDate = state.snapshots.values.map(\.fetchedAt).max()
        if selectedAccountID == nil {
            selectedAccountID = sortedAccounts.first?.id
        }
    }

    func persistState() {
        let state = SharedAppState(
            accounts: accounts,
            snapshots: snapshots,
            history: history,
            customPresets: customPresets,
            preferences: preferences,
            updatedAt: Date()
        )
        do {
            try sharedStore.saveState(state)
            WidgetCenter.shared.reloadAllTimelines()
        } catch {
            statusBannerMessage = "Could not save state: \(error.localizedDescription)"
        }
    }

    // MARK: - Account CRUD

    func loadAPIKey(for accountID: UUID) -> String {
        secretStore.loadSecret(for: accountID) ?? ""
    }

    func upsertAccount(_ account: TrackedAccount, apiKey: String) {
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedKey.isEmpty {
            do {
                try secretStore.saveSecret(trimmedKey, for: account.id)
            } catch {
                statusBannerMessage = error.localizedDescription
            }
        }

        if let index = accounts.firstIndex(where: { $0.id == account.id }) {
            accounts[index] = account
        } else {
            var newAccount = account
            newAccount.sortOrder = (accounts.map(\.sortOrder).max() ?? -1) + 1
            accounts.append(newAccount)
        }

        selectedAccountID = account.id
        persistState()

        Task {
            await refreshAccount(id: account.id)
        }
    }

    func deleteAccount(id: UUID) {
        accounts.removeAll { $0.id == id }
        snapshots.removeValue(forKey: id)
        history.removeAll { $0.accountID == id }
        try? secretStore.deleteSecret(for: id)
        if selectedAccountID == id {
            selectedAccountID = sortedAccounts.first?.id
        }
        persistState()
    }

    func togglePin(for id: UUID) {
        guard let index = accounts.firstIndex(where: { $0.id == id }) else { return }
        accounts[index].isPinnedToMenuBar.toggle()
        persistState()
    }

    func toggleEnabled(for id: UUID) {
        guard let index = accounts.firstIndex(where: { $0.id == id }) else { return }
        accounts[index].isEnabled.toggle()
        persistState()
    }

    func updatePreferences(_ update: (inout AppPreferences) -> Void) {
        update(&preferences)
        persistState()
        startAutoRefreshLoop()
    }

    // MARK: - Refreshing

    func refreshAll() async {
        guard !isRefreshingAll else { return }
        let targets = accounts.filter(\.isEnabled)
        guard !targets.isEmpty else { return }

        isRefreshingAll = true
        defer { isRefreshingAll = false }

        let fetcher = self.fetcher
        let pairs: [(TrackedAccount, String)] = targets.map { ($0, secretStore.loadSecret(for: $0.id) ?? "") }

        for account in targets {
            refreshingAccountIDs.insert(account.id)
        }

        let fetchedSnapshots: [BalanceSnapshot] = await withTaskGroup(of: BalanceSnapshot.self) { group in
            for (account, key) in pairs {
                group.addTask {
                    await fetcher.fetchBalance(for: account, apiKey: key)
                }
            }
            var results: [BalanceSnapshot] = []
            for await snap in group {
                results.append(snap)
            }
            return results
        }

        for snap in fetchedSnapshots {
            let previousStatus = snapshots[snap.accountID]?.status
            snapshots[snap.accountID] = snap
            history = SharedStore.appendingHistory(from: snap, into: history)
            refreshingAccountIDs.remove(snap.accountID)

            if let account = accounts.first(where: { $0.id == snap.accountID }) {
                maybeNotifyLowBalance(account: account, previous: previousStatus, current: snap)
            }
        }

        lastSyncDate = Date()
        persistState()
    }

    func refreshAccount(id: UUID) async {
        guard let account = accounts.first(where: { $0.id == id }) else { return }
        refreshingAccountIDs.insert(id)
        defer { refreshingAccountIDs.remove(id) }

        let key = secretStore.loadSecret(for: id) ?? ""
        let previousStatus = snapshots[id]?.status
        let snap = await fetcher.fetchBalance(for: account, apiKey: key)
        snapshots[id] = snap
        history = SharedStore.appendingHistory(from: snap, into: history)
        lastSyncDate = Date()
        maybeNotifyLowBalance(account: account, previous: previousStatus, current: snap)
        persistState()
    }

    func testConnection(account: TrackedAccount, apiKey: String) async -> ConnectionTestResult {
        await fetcher.testConnection(for: account, apiKey: apiKey)
    }

    // MARK: - Presets Import / Export

    func importPresets(from data: Data) throws -> Int {
        let decoded = try PresetCatalog.decodePresets(from: data)
        for preset in decoded {
            if let idx = customPresets.firstIndex(where: { $0.id == preset.id }) {
                customPresets[idx] = preset
            } else {
                customPresets.append(preset)
            }
        }
        persistState()
        return decoded.count
    }

    func exportPresetsData() throws -> Data {
        try PresetCatalog.encodePresets(allPresets)
    }

    // MARK: - History & Analytics

    func historyPoints(for accountID: UUID, days: Int = 14) -> [BalanceHistoryPoint] {
        let cutoff = Date().addingTimeInterval(-Double(days) * 86_400)
        return history
            .filter { $0.accountID == accountID && $0.timestamp >= cutoff }
            .sorted { $0.timestamp < $1.timestamp }
    }

    func dailyBurnRate(for accountID: UUID) -> Double? {
        SharedStore.estimatedDailyBurnRate(for: accountID, history: history, windowDays: 7)
    }

    func estimatedDaysRemaining(for accountID: UUID) -> Int? {
        guard let remaining = snapshots[accountID]?.remaining,
              remaining > 0,
              let rate = dailyBurnRate(for: accountID),
              rate > 0.001 else {
            return nil
        }
        return max(Int((remaining / rate).rounded(.down)), 0)
    }

    /// Loads realistic sample accounts & 7-day history so the Dashboard & Widget can be previewed immediately.
    func loadDemoData() {
        let now = Date()
        let presets = allPresets
        func preset(_ id: String) -> ProviderPreset {
            presets.first { $0.id == id } ?? presets[0]
        }

        let ou = TrackedAccount.from(preset: preset("openuncensored"), displayName: "OpenUncensored", sortOrder: 0)
        var orAcc = TrackedAccount.from(preset: preset("openrouter-credits"), displayName: "OpenRouter Main", sortOrder: 1)
        orAcc.isPinnedToMenuBar = true
        let ds = TrackedAccount.from(preset: preset("deepseek"), displayName: "DeepSeek API", sortOrder: 2)
        let ng = TrackedAccount.from(preset: preset("nanogpt"), displayName: "NanoGPT Prepaid", sortOrder: 3)

        accounts = [ou, orAcc, ds, ng]
        snapshots = [
            ou.id: BalanceSnapshot(
                accountID: ou.id,
                remaining: 8.42,
                total: 10.0,
                used: 1.58,
                currency: "USD",
                status: .ok,
                httpStatusCode: 200,
                matchedRemainingPath: "balance",
                fetchedAt: now
            ),
            orAcc.id: BalanceSnapshot(
                accountID: orAcc.id,
                remaining: 31.65,
                total: 50.0,
                used: 18.35,
                currency: "USD",
                status: .ok,
                httpStatusCode: 200,
                matchedRemainingPath: "data.total_credits - data.total_usage",
                fetchedAt: now
            ),
            ds.id: BalanceSnapshot(
                accountID: ds.id,
                remaining: 1.38,
                total: nil,
                used: nil,
                currency: "USD",
                status: .lowBalance,
                httpStatusCode: 200,
                matchedRemainingPath: "balance_infos[0].total_balance",
                fetchedAt: now
            ),
            ng.id: BalanceSnapshot(
                accountID: ng.id,
                remaining: 14.90,
                total: 20.0,
                used: 5.10,
                currency: "USD",
                status: .ok,
                httpStatusCode: 200,
                matchedRemainingPath: "usd_balance",
                fetchedAt: now
            )
        ]

        var demoHistory: [BalanceHistoryPoint] = []
        let series: [(UUID, [Double])] = [
            (ou.id, [10.00, 9.75, 9.40, 9.12, 8.85, 8.60, 8.42]),
            (orAcc.id, [46.20, 43.90, 41.10, 38.45, 35.80, 33.40, 31.65]),
            (ds.id, [5.00, 4.30, 3.65, 2.95, 2.30, 1.82, 1.38]),
            (ng.id, [19.40, 18.50, 17.80, 17.10, 16.40, 15.55, 14.90])
        ]
        for (id, values) in series {
            for (idx, val) in values.enumerated() {
                let dayOffset = -(values.count - 1 - idx)
                let date = now.addingTimeInterval(Double(dayOffset) * 86_400)
                demoHistory.append(BalanceHistoryPoint(accountID: id, remaining: val, currency: "USD", timestamp: date))
            }
        }
        history = demoHistory
        selectedAccountID = ou.id
        lastSyncDate = now
        persistState()
    }

    // MARK: - Background Refresh & Notifications

    private func startAutoRefreshLoop() {
        autoRefreshTask?.cancel()
        let intervalSeconds = max(preferences.refreshIntervalMinutes, 1) * 60
        autoRefreshTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(intervalSeconds))
                guard !Task.isCancelled else { break }
                await self?.refreshAll()
            }
        }
    }

    private func maybeNotifyLowBalance(
        account: TrackedAccount,
        previous: SnapshotStatus?,
        current: BalanceSnapshot
    ) {
        guard preferences.notifyOnLowBalance else { return }
        guard current.status == .lowBalance || current.status == .depleted else { return }
        guard previous != current.status else { return }

        let title = current.status == .depleted
            ? "\(account.displayName) credits depleted"
            : "\(account.displayName) balance running low"
        let formatted = BalanceFormatter.format(current.remaining, currency: current.currency)
        let identifier = "creditbar.low.\(account.id.uuidString)"

        Task {
            let center = UNUserNotificationCenter.current()
            let granted = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = "Remaining balance: \(formatted)"
            content.sound = .default

            let request = UNNotificationRequest(
                identifier: identifier,
                content: content,
                trigger: nil
            )
            try? await center.add(request)
        }
    }
}
