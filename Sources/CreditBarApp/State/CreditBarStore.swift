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
    var isDemoMode: Bool = false
    var isRefreshingAll: Bool = false
    var refreshingAccountIDs: Set<UUID> = []
    var lastSyncDate: Date?
    var statusBannerMessage: String?

    private let sharedStore: SharedStore
    private let liveSecretStore: SecretStoreProtocol
    private let liveFetcher: BalanceFetching
    private var demoSecretStore: InMemorySecretStore = InMemorySecretStore()
    private let demoFetcher: DemoBalanceFetcher = DemoBalanceFetcher()
    private var autoRefreshTask: Task<Void, Never>?

    private var activeSecretStore: SecretStoreProtocol {
        isDemoMode ? demoSecretStore : liveSecretStore
    }

    private var activeFetcher: BalanceFetching {
        isDemoMode ? demoFetcher : liveFetcher
    }

    init(
        sharedStore: SharedStore = SharedStore(),
        secretStore: SecretStoreProtocol = KeychainSecretStore(),
        fetcher: BalanceFetching = BalanceFetcher()
    ) {
        self.sharedStore = sharedStore
        self.liveSecretStore = secretStore
        self.liveFetcher = fetcher
        loadInitialSession()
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

    // MARK: - Persistence & Session Mode

    private func loadInitialSession() {
        if let demoState = sharedStore.loadDemoState() {
            isDemoMode = true
            demoSecretStore = DemoFixtures.makeInitialSecretStore(for: demoState.accounts)
            demoFetcher.seed(from: demoState.snapshots)
            apply(state: demoState)
        } else {
            isDemoMode = false
            apply(state: sharedStore.loadState())
        }
    }

    private func apply(state: SharedAppState) {
        self.accounts = state.accounts
        self.snapshots = state.snapshots
        self.history = state.history
        self.customPresets = state.customPresets
        self.preferences = state.preferences
        self.lastSyncDate = state.snapshots.values.map(\.fetchedAt).max()
        self.selectedAccountID = sortedAccounts.first?.id
    }

    func loadPersistedState() {
        let state = isDemoMode ? (sharedStore.loadDemoState() ?? DemoFixtures.makeInitialState()) : sharedStore.loadState()
        apply(state: state)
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
            if isDemoMode {
                try sharedStore.saveDemoState(state)
            } else {
                try sharedStore.saveState(state)
            }
            WidgetCenter.shared.reloadAllTimelines()
        } catch {
            statusBannerMessage = "Could not save state: \(error.localizedDescription)"
        }
    }

    /// Switches into a completely isolated Demo Mode without touching real accounts or Keychain keys.
    func enterDemoMode() {
        isDemoMode = true
        resetDemoMode()
    }

    /// Resets Demo Mode back to a clean initial fixture snapshot.
    func resetDemoMode() {
        guard isDemoMode else { return }
        let initial = DemoFixtures.makeInitialState()
        demoSecretStore = DemoFixtures.makeInitialSecretStore(for: initial.accounts)
        demoFetcher.seed(from: initial.snapshots)
        apply(state: initial)
        persistState()
    }

    /// Exits Demo Mode, deletes the temporary demo snapshot file, and restores real Live data.
    func exitDemoMode() {
        guard isDemoMode else { return }
        isDemoMode = false
        sharedStore.clearDemoState()
        demoSecretStore = InMemorySecretStore()
        demoFetcher.seed(from: [:])
        apply(state: sharedStore.loadState())
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// Demo-only helper to simulate topping up a prepaid wallet and watching status/history recover.
    func simulateDemoTopUp(accountID: UUID, amount: Double = 10.0) {
        guard isDemoMode else { return }
        _ = demoFetcher.topUp(accountID: accountID, amount: amount)
        Task {
            await refreshAccount(id: accountID)
        }
    }

    // MARK: - Account CRUD

    func loadAPIKey(for accountID: UUID) -> String {
        activeSecretStore.loadSecret(for: accountID) ?? ""
    }

    func upsertAccount(_ account: TrackedAccount, apiKey: String) {
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedKey.isEmpty {
            do {
                try activeSecretStore.saveSecret(trimmedKey, for: account.id)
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
        try? activeSecretStore.deleteSecret(for: id)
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

        let sessionIsDemo = isDemoMode
        let fetcher = activeFetcher
        let secretStore = activeSecretStore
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

        // Ignore stale results if user toggled Demo/Live mode mid-flight
        guard sessionIsDemo == isDemoMode else {
            refreshingAccountIDs.removeAll()
            return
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
        let sessionIsDemo = isDemoMode
        refreshingAccountIDs.insert(id)
        defer { refreshingAccountIDs.remove(id) }

        let key = activeSecretStore.loadSecret(for: id) ?? ""
        let previousStatus = snapshots[id]?.status
        let snap = await activeFetcher.fetchBalance(for: account, apiKey: key)

        guard sessionIsDemo == isDemoMode else { return }

        snapshots[id] = snap
        history = SharedStore.appendingHistory(from: snap, into: history)
        lastSyncDate = Date()
        maybeNotifyLowBalance(account: account, previous: previousStatus, current: snap)
        persistState()
    }

    func testConnection(account: TrackedAccount, apiKey: String) async -> ConnectionTestResult {
        await activeFetcher.testConnection(for: account, apiKey: apiKey)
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
        SharedStore.estimatedDaysRemaining(
            remaining: snapshots[accountID]?.remaining,
            dailyBurnRate: dailyBurnRate(for: accountID)
        )
    }

    // MARK: - Background Refresh & Notifications

    private func startAutoRefreshLoop() {
        autoRefreshTask?.cancel()
        let intervalSeconds = max(preferences.refreshIntervalMinutes, 1) * 60
        autoRefreshTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(intervalSeconds))
                guard !Task.isCancelled else { break }
                if self?.isDemoMode == false {
                    await self?.refreshAll()
                }
            }
        }
    }

    private func maybeNotifyLowBalance(
        account: TrackedAccount,
        previous: SnapshotStatus?,
        current: BalanceSnapshot
    ) {
        guard !isDemoMode else { return }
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
