import AppKit
import Foundation
import Observation
import UserNotifications
import WidgetKit
import CreditBarCore

/// The 3 unified tabs in CreditBar Settings.
enum SettingsTab: String, CaseIterable, Identifiable {
    case general
    case providers
    case display

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return "General"
        case .providers: return "Providers"
        case .display: return "Display"
        }
    }

    var symbol: String {
        switch self {
        case .general: return "gearshape"
        case .providers: return "square.stack.3d.up"
        case .display: return "paintbrush"
        }
    }
}

/// Pre-configuration payload when launching the Add Provider sheet from Menu Bar, empty state, or shortcuts.
struct NewAccountDraftRequest: Equatable {
    var kind: AccountKind = .subscription
    var presetID: String?
    var subscriptionProvider: SubscriptionProvider?
    var subscriptionAuthMode: SubscriptionAuthMode?
}

@Observable
@MainActor
final class CreditBarStore {
    var accounts: [TrackedAccount] = []
    var snapshots: [UUID: BalanceSnapshot] = [:]
    var history: [BalanceHistoryPoint] = []
    var customPresets: [ProviderPreset] = []
    var preferences: AppPreferences = AppPreferences()

    var selectedAccountID: UUID?
    var showInspector: Bool = true
    #if CREDITBAR_DEMO
    var isDemoMode: Bool = false
    #else
    var isDemoMode: Bool { false }
    #endif
    var isRefreshingAll: Bool = false
    var isUnlockingKeychain: Bool = false
    var refreshingAccountIDs: Set<UUID> = []
    var keychainLockedAccountIDs: Set<UUID> = []
    var lastSyncDate: Date?
    var statusBannerMessage: String?

    var selectedSettingsTab: SettingsTab = .general
    var deepLinkRevealNonce: UUID = UUID()
    var dismissedDetectedProviders: Set<SubscriptionProvider> = []

    var needsKeychainUnlock: Bool {
        !keychainLockedAccountIDs.isEmpty
    }

    var hasEnabledAccounts: Bool {
        accounts.contains(where: \.isEnabled)
    }

    var keychainLockedAccountNames: [String] {
        accounts
            .filter { keychainLockedAccountIDs.contains($0.id) }
            .map(\.displayName)
    }

    /// Standalone widget-first Add/Edit Provider window state (never opens Dashboard).
    var standaloneEditorAccount: TrackedAccount?
    var standaloneDraftRequest: NewAccountDraftRequest?
    var standaloneEditorNonce: UUID = UUID()
    var isAddProviderWindowOpen: Bool = false
    var isAddProviderSigningIn: Bool = false
    var isAddProviderFloating: Bool = false
    var activeSignInProviderName: String?

    var activeAddProviderBannerTitle: String {
        if isAddProviderSigningIn, let name = activeSignInProviderName, !name.isEmpty {
            return "Waiting for \(name) sign-in…"
        }
        return standaloneEditorAccount == nil ? "Add Provider is open" : "Edit Provider is open"
    }

    var activeAddProviderBannerSubtitle: String {
        if isAddProviderSigningIn {
            return "Bring back the window to finish connecting or paste a code."
        }
        return "Return to your open provider window."
    }

    /// Subscriptions locally detected from Codex CLI, Claude Code, Cursor, or GitHub Copilot on this Mac.
    var detectedLocalSubscriptions: [DetectedSubscription] = []

    private let sharedStore: SharedStore
    private let liveSecretStore: SecretStoreProtocol
    private let liveFetcher: BalanceFetching
    #if CREDITBAR_DEMO
    private var demoSecretStore: InMemorySecretStore = InMemorySecretStore()
    private let demoFetcher: DemoBalanceFetcher = DemoBalanceFetcher()
    private var stashedLiveState: SharedAppState?
    #endif
    private var autoRefreshTask: Task<Void, Never>?
    private var wakeObserver: NSObjectProtocol?

    private var activeSecretStore: SecretStoreProtocol {
        #if CREDITBAR_DEMO
        isDemoMode ? demoSecretStore : liveSecretStore
        #else
        liveSecretStore
        #endif
    }

    private var activeFetcher: BalanceFetching {
        #if CREDITBAR_DEMO
        isDemoMode ? demoFetcher : liveFetcher
        #else
        liveFetcher
        #endif
    }

    init(
        sharedStore: SharedStore = SharedStore(),
        secretStore: SecretStoreProtocol = KeychainSecretStore(),
        fetcher: BalanceFetching? = nil
    ) {
        self.sharedStore = sharedStore
        self.liveSecretStore = secretStore
        self.liveFetcher = fetcher ?? BalanceFetcher(
            onSubscriptionTokenRefreshed: { accountID, updatedBundle in
                try? secretStore.saveSecret(updatedBundle.encodedString(), for: accountID)
            }
        )
        loadInitialSession()
        probeKeychainAccess()
        scanLocalSubscriptions()
        observeSystemWake()
        startAutoRefreshLoop(refreshImmediately: true, initialSettleSeconds: 0.5)
    }

    // MARK: - Derived Collections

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

    var subscriptionAccounts: [TrackedAccount] {
        sortedAccounts.filter(\.isSubscription)
    }

    var apiCreditAccounts: [TrackedAccount] {
        sortedAccounts.filter { !$0.isSubscription }
    }

    var enabledSubscriptionAccounts: [TrackedAccount] {
        subscriptionAccounts.filter(\.isEnabled)
    }

    var enabledAPICreditAccounts: [TrackedAccount] {
        apiCreditAccounts.filter(\.isEnabled)
    }

    /// Detected local subscriptions that the user hasn't already added yet (only relevant in Live mode).
    var unconnectedDetectedSubscriptions: [DetectedSubscription] {
        let connectedProviders = Set(accounts.compactMap(\.subscriptionProvider))
        return detectedLocalSubscriptions.filter { !connectedProviders.contains($0.provider) }
    }

    var totalsByCurrency: [(currency: String, total: Double)] {
        BalanceFormatter.totalsByCurrency(accounts: accounts, snapshots: snapshots)
    }

    var attentionCount: Int {
        subscriptionAttentionCount + apiCreditAttentionCount
    }

    var subscriptionAttentionCount: Int {
        subscriptionAccounts.filter { account in
            guard account.isEnabled, let snap = snapshots[account.id] else { return false }
            return snap.status != .ok
        }.count
    }

    var apiCreditAttentionCount: Int {
        apiCreditAccounts.filter { account in
            guard account.isEnabled, let snap = snapshots[account.id] else { return false }
            return snap.status != .ok
        }.count
    }

    /// Soonest upcoming quota reset across enabled subscriptions.
    var nextSubscriptionReset: (account: TrackedAccount, window: QuotaWindow, resetsAt: Date)? {
        let now = Date()
        var soonest: (TrackedAccount, QuotaWindow, Date)?
        for account in subscriptionAccounts where account.isEnabled {
            guard let snap = snapshots[account.id], let windows = snap.quotaWindows else { continue }
            for window in account.visibleQuotaWindows(from: windows) {
                guard let resetDate = window.resetsAt, resetDate > now else { continue }
                if let current = soonest {
                    if resetDate < current.2 {
                        soonest = (account, window, resetDate)
                    }
                } else {
                    soonest = (account, window, resetDate)
                }
            }
        }
        return soonest
    }

    /// Combined 7-day daily burn rate grouped by currency across enabled API credit wallets.
    var totalDailyBurnByCurrency: [(currency: String, dailyRate: Double)] {
        var totals: [String: Double] = [:]
        for account in apiCreditAccounts where account.isEnabled && !account.isSpendOnlyTracker {
            guard let rate = dailyBurnRate(for: account.id), rate > 0.001 else { continue }
            let currency = (snapshots[account.id]?.currency ?? account.defaultCurrency).uppercased()
            totals[currency, default: 0] += rate
        }
        return totals
            .map { ($0.key, $0.value) }
            .sorted { lhs, rhs in
                if lhs.0 == "USD" { return true }
                if rhs.0 == "USD" { return false }
                return lhs.1 > rhs.1
            }
    }

    func dismissStatusBanner() {
        statusBannerMessage = nil
    }

    /// The enabled subscription currently tightest on quota (lowest remaining %).
    var tightestSubscription: (account: TrackedAccount, window: QuotaWindow)? {
        var best: (TrackedAccount, QuotaWindow)?
        for account in subscriptionAccounts where account.isEnabled {
            guard let snap = snapshots[account.id], let windows = snap.quotaWindows else { continue }
            for window in windows {
                if let currentBest = best {
                    if window.remainingPercent < currentBest.1.remainingPercent {
                        best = (account, window)
                    }
                } else {
                    best = (account, window)
                }
            }
        }
        return best
    }

    var menuBarAccessibilitySummary: String {
        let text = menuBarTitle
        return text.isEmpty ? "CreditBar" : "CreditBar: \(text)"
    }

    /// Structured M2 Stacked 2-Line Micro entries rendered into the top macOS Menu Bar.
    var menuBarM2Entries: [MenuBarM2Entry] {
        switch preferences.menuBarDisplayMode {
        case .iconOnly:
            return []

        case .pinnedAccount:
            let pinnedAccounts = sortedAccounts.filter { $0.isPinnedToMenuBar && $0.isEnabled }
            return pinnedAccounts.compactMap { makeMenuBarM2Entry(for: $0) }

        case .totalUSD:
            if let primary = totalsByCurrency.first {
                let formatted = BalanceFormatter.format(primary.total, currency: primary.currency, compact: true)
                let label = primary.currency.uppercased() == "USD" ? "TOTAL" : primary.currency.uppercased()
                return [MenuBarM2Entry(markID: nil, content: .single(topLabel: label, bottomValue: formatted))]
            }
            if let tight = tightestSubscription, let entry = makeMenuBarM2Entry(for: tight.account) {
                return [entry]
            }
            return []

        case .lowestBalance:
            let lowestAccount = apiCreditAccounts
                .filter { $0.isEnabled && !$0.isSpendOnlyTracker }
                .compactMap { account -> (TrackedAccount, BalanceSnapshot)? in
                    guard let snap = snapshots[account.id], snap.remaining != nil else { return nil }
                    return (account, snap)
                }
                .min { ($0.1.remaining ?? .greatestFiniteMagnitude) < ($1.1.remaining ?? .greatestFiniteMagnitude) }
            if let (account, snap) = lowestAccount, let rem = snap.remaining {
                let markID = ProviderMarkCatalog.markID(forPresetID: account.presetID, iconName: account.iconName)
                let formatted = BalanceFormatter.format(rem, currency: snap.currency, compact: true)
                return [MenuBarM2Entry(markID: markID, content: .single(topLabel: "LOW", bottomValue: formatted))]
            }
            if let tight = tightestSubscription, let entry = makeMenuBarM2Entry(for: tight.account) {
                return [entry]
            }
            return []
        }
    }

    private func makeMenuBarM2Entry(for account: TrackedAccount) -> MenuBarM2Entry? {
        guard let snap = snapshots[account.id] else { return nil }
        let markID = ProviderMarkCatalog.markID(forPresetID: account.presetID, iconName: account.iconName)
        let style = preferences.quotaMetricStyle

        if account.isSubscription {
            let visible = account.visibleQuotaWindows(from: snap.quotaWindows)
            guard !visible.isEmpty else { return nil }
            if visible.count >= 2 {
                let first = visible[0]
                let second = visible.dropFirst().first(where: {
                    $0.periodSeconds == 604_800 || $0.label.localizedCaseInsensitiveContains("weekly")
                }) ?? visible[1]
                return MenuBarM2Entry(
                    markID: markID,
                    content: .dual(
                        topTag: MenuBarM2Entry.microTag(for: first),
                        topValue: BalanceFormatter.formatPercent(first.displayedPercent(style: style)),
                        bottomTag: MenuBarM2Entry.microTag(for: second),
                        bottomValue: BalanceFormatter.formatPercent(second.displayedPercent(style: style))
                    )
                )
            }
            let only = visible[0]
            return MenuBarM2Entry(
                markID: markID,
                content: .single(
                    topLabel: MenuBarM2Entry.microTag(for: only),
                    bottomValue: BalanceFormatter.formatPercent(only.displayedPercent(style: style))
                )
            )
        }

        guard let rem = snap.remaining else { return nil }
        if account.isSpendOnlyTracker {
            let spend = snap.used ?? rem
            let formatted = BalanceFormatter.format(spend, currency: snap.currency, compact: true)
            return MenuBarM2Entry(markID: markID, content: .single(topLabel: "MTD", bottomValue: formatted))
        }
        let formatted = BalanceFormatter.format(rem, currency: snap.currency, compact: true)
        let topLabel: String
        if let frac = snap.remainingFraction(referenceBudget: account.referenceBudget) {
            topLabel = "\(Int((frac * 100).rounded()))%"
        } else {
            let curr = snap.currency.uppercased()
            topLabel = curr == "USD" ? "API" : curr
        }
        return MenuBarM2Entry(markID: markID, content: .single(topLabel: topLabel, bottomValue: formatted))
    }

    var menuBarTitle: String {
        switch preferences.menuBarDisplayMode {
        case .iconOnly:
            return ""
        case .totalUSD:
            if let primary = totalsByCurrency.first {
                return BalanceFormatter.format(primary.total, currency: primary.currency, compact: true)
            }
            if let tight = tightestSubscription,
               let snap = snapshots[tight.account.id],
               let summary = snap.compactMenuBarQuotaSummary(
                   visibleWindows: tight.account.visibleQuotaWindows(from: snap.quotaWindows),
                   metricStyle: preferences.quotaMetricStyle
               ) {
                return summary
            }
            return ""
        case .pinnedAccount:
            let pinnedAccounts = sortedAccounts.filter { $0.isPinnedToMenuBar && $0.isEnabled }
            guard !pinnedAccounts.isEmpty else {
                return ""
            }
            if pinnedAccounts.count == 1, let only = pinnedAccounts.first, let snap = snapshots[only.id] {
                if only.isSubscription,
                   let summary = snap.compactMenuBarQuotaSummary(
                       visibleWindows: only.visibleQuotaWindows(from: snap.quotaWindows),
                       metricStyle: preferences.quotaMetricStyle
                   ) {
                    return summary
                }
                if let rem = snap.remaining {
                    return BalanceFormatter.format(rem, currency: snap.currency, compact: true)
                }
                return ""
            }
            let segments: [String] = pinnedAccounts.compactMap { account in
                guard let snap = snapshots[account.id] else { return nil }
                let shortName: String
                if account.isSubscription,
                   let provider = account.subscriptionProvider,
                   account.displayName == provider.displayName {
                    shortName = provider.compactName
                } else {
                    shortName = account.displayName
                }
                let visible = account.isSubscription ? account.visibleQuotaWindows(from: snap.quotaWindows) : nil
                guard let value = snap.compactMultiPinMenuBarValue(
                    visibleWindows: visible,
                    metricStyle: preferences.quotaMetricStyle
                ) else {
                    return nil
                }
                return "\(shortName) \(value)"
            }
            return segments.joined(separator: "  ·  ")
        case .lowestBalance:
            let lowest = apiCreditAccounts
                .filter { $0.isEnabled && !$0.isSpendOnlyTracker }
                .compactMap { snapshots[$0.id] }
                .filter { $0.remaining != nil }
                .min { ($0.remaining ?? .greatestFiniteMagnitude) < ($1.remaining ?? .greatestFiniteMagnitude) }
            if let lowest {
                return BalanceFormatter.format(lowest.remaining, currency: lowest.currency, compact: true)
            }
            if let tight = tightestSubscription,
               let snap = snapshots[tight.account.id],
               let summary = snap.compactMenuBarQuotaSummary(
                   visibleWindows: tight.account.visibleQuotaWindows(from: snap.quotaWindows),
                   metricStyle: preferences.quotaMetricStyle
               ) {
                return summary
            }
            return ""
        }
    }

    var storageLocationPath: String {
        sharedStore.storagePath
    }

    // MARK: - Window / Editor Coordination

    func prepareStandaloneAdd(_ request: NewAccountDraftRequest = NewAccountDraftRequest()) {
        standaloneEditorAccount = nil
        standaloneDraftRequest = request
        standaloneEditorNonce = UUID()
    }

    func prepareStandaloneEdit(_ account: TrackedAccount) {
        standaloneEditorAccount = account
        standaloneDraftRequest = nil
        standaloneEditorNonce = UUID()
    }

    func selectAccountFromDeepLink(id: UUID) {
        if accounts.contains(where: { $0.id == id }) {
            selectedAccountID = id
            showInspector = true
            deepLinkRevealNonce = UUID()
        }
    }

    // MARK: - Local Subscription Detection

    func scanLocalSubscriptions() {
        detectedLocalSubscriptions = LocalCredentialDetector.detectAll()
    }

    var visibleUnconnectedDetectedSubscriptions: [DetectedSubscription] {
        detectedLocalSubscriptions.filter { detected in
            !dismissedDetectedProviders.contains(detected.provider)
                && !accounts.contains(where: { $0.subscriptionProvider == detected.provider })
        }
    }

    func dismissDetectedSubscription(_ provider: SubscriptionProvider) {
        dismissedDetectedProviders.insert(provider)
    }

    func connectAllDetectedSubscriptions() {
        let targets = detectedLocalSubscriptions.filter { detected in
            !accounts.contains(where: { $0.subscriptionProvider == detected.provider })
        }
        for detected in targets {
            connectDetectedSubscription(detected)
        }
    }

    /// One-click connect for an auto-detected local CLI/app subscription.
    /// Idempotent if the same local session is already tracked.
    func connectDetectedSubscription(_ detected: DetectedSubscription) {
        #if CREDITBAR_DEMO
        if isDemoMode {
            exitDemoMode()
        }
        #endif
        let draft = TrackedAccount.subscription(
            provider: detected.provider,
            displayName: detected.provider.displayName,
            authMode: .localApp,
            accountEmail: detected.accountLabel,
            isPinnedToMenuBar: accounts.isEmpty,
            lowQuotaThresholdPercent: 15.0,
            sortOrder: (accounts.map(\.sortOrder).max() ?? -1) + 1
        )
        if let match = findDuplicate(for: draft, secret: "", checkStoredSecrets: false),
           match.severity == .exactAccount {
            var updated = match.existing
            updated.subscriptionAuthMode = .localApp
            if let label = detected.accountLabel, !label.isEmpty {
                updated.accountEmail = label
            }
            upsertAccount(updated, apiKey: "")
            return
        }
        upsertAccount(draft, apiKey: "")
    }

    /// Checks whether `candidate` matches an already-tracked account in the active session.
    /// Never triggers interactive macOS Keychain prompts — uses only silently readable/cached secrets.
    func findDuplicate(
        for candidate: TrackedAccount,
        secret: String,
        checkStoredSecrets: Bool = true
    ) -> DuplicateAccountMatch? {
        TrackedAccount.findDuplicate(
            candidate: candidate,
            candidateSecret: secret,
            in: accounts,
            secretProvider: { id in
                guard checkStoredSecrets,
                      let existing = accounts.first(where: { $0.id == id }),
                      existing.usesKeychainSecret else {
                    return nil
                }
                return activeSecretStore.loadSecretResult(for: id, allowInteraction: false).value
            }
        )
    }

    // MARK: - Persistence & Session Mode

    private func loadInitialSession() {
        #if CREDITBAR_DEMO
        if let demoState = sharedStore.loadDemoState() {
            isDemoMode = true
            demoSecretStore = DemoFixtures.makeInitialSecretStore(for: demoState.accounts)
            demoFetcher.seed(from: demoState.snapshots)
            apply(state: demoState)
        } else {
            isDemoMode = false
            apply(state: sharedStore.loadState())
        }
        #else
        apply(state: sharedStore.loadState())
        #endif
    }

    private func apply(state: SharedAppState) {
        self.accounts = state.accounts
        self.snapshots = state.snapshots
        self.history = state.history
        self.customPresets = state.customPresets
        self.preferences = state.preferences
        self.lastSyncDate = state.snapshots.values.map(\.fetchedAt).max()
        applyThemePreference()
        applyDockIconPreference()
        if let existing = selectedAccountID, state.accounts.contains(where: { $0.id == existing }) {
            self.selectedAccountID = existing
        } else {
            self.selectedAccountID = sortedAccounts.first?.id
        }
    }

    func loadPersistedState() {
        #if CREDITBAR_DEMO
        let state = isDemoMode ? (sharedStore.loadDemoState() ?? DemoFixtures.makeInitialState()) : sharedStore.loadState()
        #else
        let state = sharedStore.loadState()
        #endif
        apply(state: state)
    }

    private func currentStateSnapshot() -> SharedAppState {
        SharedAppState(
            accounts: accounts,
            snapshots: snapshots,
            history: history,
            customPresets: customPresets,
            preferences: preferences,
            keychainApprovalNeeded: needsKeychainUnlock,
            updatedAt: Date()
        )
    }

    func persistState() {
        let state = currentStateSnapshot()
        do {
            #if CREDITBAR_DEMO
            if isDemoMode {
                try sharedStore.saveDemoState(state)
            } else {
                try sharedStore.saveState(state)
            }
            #else
            try sharedStore.saveState(state)
            #endif
            WidgetCenter.shared.reloadAllTimelines()
        } catch {
            statusBannerMessage = "Could not save state: \(error.localizedDescription)"
        }
    }

    #if CREDITBAR_DEMO
    /// Switches into a completely isolated Demo Mode without touching real accounts or Keychain keys.
    func enterDemoMode() {
        guard !isDemoMode else { return }
        let liveSnapshot = currentStateSnapshot()
        stashedLiveState = liveSnapshot
        try? sharedStore.saveState(liveSnapshot)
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
        let persistedLive = sharedStore.loadState()
        if !persistedLive.accounts.isEmpty || stashedLiveState == nil {
            apply(state: persistedLive)
        } else if let stashed = stashedLiveState {
            apply(state: stashed)
            persistState()
        }
        stashedLiveState = nil
        probeKeychainAccess()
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

    /// Demo-only helper to simulate a fresh subscription quota reset.
    func simulateDemoQuotaReset(accountID: UUID) {
        guard isDemoMode else { return }
        demoFetcher.resetDemoSubscription(accountID: accountID)
        Task {
            await refreshAccount(id: accountID)
        }
    }
    #endif

    // MARK: - Account CRUD

    func loadAPIKey(for accountID: UUID) -> String {
        if let account = accounts.first(where: { $0.id == accountID }), !account.usesKeychainSecret {
            return ""
        }
        return activeSecretStore.loadSecretResult(for: accountID, allowInteraction: false).value ?? ""
    }

    func upsertAccount(_ account: TrackedAccount, apiKey: String) {
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if account.usesKeychainSecret && !trimmedKey.isEmpty {
            do {
                try activeSecretStore.saveSecret(trimmedKey, for: account.id)
                keychainLockedAccountIDs.remove(account.id)
            } catch {
                statusBannerMessage = error.localizedDescription
            }
        } else if !account.usesKeychainSecret {
            keychainLockedAccountIDs.remove(account.id)
        }

        let previouslyPinned = accounts.first(where: { $0.id == account.id })?.isPinnedToMenuBar ?? false
        if let index = accounts.firstIndex(where: { $0.id == account.id }) {
            accounts[index] = account
        } else {
            var newAccount = account
            newAccount.sortOrder = (accounts.map(\.sortOrder).max() ?? -1) + 1
            accounts.append(newAccount)
        }

        // If the user explicitly pinned a provider while Menu Bar was Icon Only, switch to Pinned mode
        // so the percentage/balance immediately appears in the top Menu Bar.
        if account.isPinnedToMenuBar && !previouslyPinned && preferences.menuBarDisplayMode == .iconOnly {
            preferences.menuBarDisplayMode = .pinnedAccount
        }

        selectedAccountID = account.id
        showInspector = true
        persistState()

        Task {
            await refreshAccount(id: account.id)
        }
    }

    func deleteAccount(id: UUID) {
        let removedAccount = accounts.first(where: { $0.id == id })
        accounts.removeAll { $0.id == id }
        snapshots.removeValue(forKey: id)
        history.removeAll { $0.accountID == id }
        keychainLockedAccountIDs.remove(id)
        if removedAccount?.usesKeychainSecret ?? true {
            try? activeSecretStore.deleteSecret(for: id)
        }
        if selectedAccountID == id {
            selectedAccountID = sortedAccounts.first?.id
        }
        persistState()
    }

    func togglePin(for id: UUID) {
        guard let index = accounts.firstIndex(where: { $0.id == id }) else { return }
        accounts[index].isPinnedToMenuBar.toggle()
        if accounts[index].isPinnedToMenuBar && preferences.menuBarDisplayMode == .iconOnly {
            preferences.menuBarDisplayMode = .pinnedAccount
        }
        persistState()
    }

    func toggleEnabled(for id: UUID) {
        guard let index = accounts.firstIndex(where: { $0.id == id }) else { return }
        accounts[index].isEnabled.toggle()
        persistState()
    }

    func setEnabled(accountID: UUID, isEnabled: Bool) {
        guard let index = accounts.firstIndex(where: { $0.id == accountID }) else { return }
        accounts[index].isEnabled = isEnabled
        persistState()
    }

    func enableAllAccounts() {
        var changed = false
        for index in accounts.indices where !accounts[index].isEnabled {
            accounts[index].isEnabled = true
            changed = true
        }
        if changed {
            persistState()
            Task { await refreshAll() }
        }
    }

    /// Moves an account up (`delta < 0`) or down (`delta > 0`) in the display order (`sortOrder`).
    func moveAccount(id: UUID, delta: Int) {
        var ordered = sortedAccounts
        guard let currentIndex = ordered.firstIndex(where: { $0.id == id }) else { return }
        let targetIndex = currentIndex + delta
        guard ordered.indices.contains(targetIndex) else { return }
        let moving = ordered.remove(at: currentIndex)
        ordered.insert(moving, at: targetIndex)
        for (idx, item) in ordered.enumerated() {
            if let storeIdx = accounts.firstIndex(where: { $0.id == item.id }) {
                accounts[storeIdx].sortOrder = idx
            }
        }
        persistState()
    }

    func setPinned(accountID: UUID, isPinned: Bool) {
        guard let index = accounts.firstIndex(where: { $0.id == accountID }) else { return }
        accounts[index].isPinnedToMenuBar = isPinned
        if isPinned && preferences.menuBarDisplayMode == .iconOnly {
            preferences.menuBarDisplayMode = .pinnedAccount
        }
        persistState()
    }

    func setShowExtraSpend(accountID: UUID, show: Bool) {
        guard let index = accounts.firstIndex(where: { $0.id == accountID }) else { return }
        accounts[index].showExtraSpend = show
        persistState()
    }

    func setShowBurnRate(accountID: UUID, show: Bool) {
        guard let index = accounts.firstIndex(where: { $0.id == accountID }) else { return }
        accounts[index].showBurnRate = show
        persistState()
    }

    func updateQuickThresholds(
        accountID: UUID,
        lowBalanceThreshold: Double?,
        referenceBudget: Double? = nil,
        updateReferenceBudget: Bool = false
    ) {
        guard let index = accounts.firstIndex(where: { $0.id == accountID }) else { return }
        accounts[index].lowBalanceThreshold = lowBalanceThreshold
        if updateReferenceBudget {
            accounts[index].referenceBudget = referenceBudget
        }
        // Immediately recalculate cached snapshot for Admin Cost Trackers when Ref. budget or Low alert changes
        // so switching between MTD spend mode and Monthly Budget mode takes effect without waiting for a network fetch.
        let updatedAccount = accounts[index]
        if updatedAccount.isAdminCostTracker,
           let existingSnap = snapshots[accountID],
           !existingSnap.isError,
           let monthlySpend = existingSnap.used ?? existingSnap.remaining {
            snapshots[accountID] = BalanceFetcher.makeAdminCostSnapshot(
                account: updatedAccount,
                monthlySpend: monthlySpend,
                currency: existingSnap.currency,
                httpStatusCode: existingSnap.httpStatusCode,
                rawResponsePreview: existingSnap.rawResponsePreview,
                fetchedAt: existingSnap.fetchedAt
            )
        }
        persistState()
    }

    func exportHistoryCSVData() -> Data {
        BalanceFormatter.exportHistoryCSV(
            accounts: accounts,
            snapshots: snapshots,
            history: history
        )
    }

    func updatePreferences(_ update: (inout AppPreferences) -> Void) {
        let previousInterval = preferences.refreshIntervalMinutes
        update(&preferences)
        applyThemePreference()
        applyDockIconPreference()
        persistState()
        if preferences.refreshIntervalMinutes != previousInterval {
            // Re-evaluate staleness immediately: if last sync was 13m ago and interval became 5m,
            // nextAutoRefreshDelay returns 0 and refreshes right away.
            startAutoRefreshLoop(refreshImmediately: false, initialSettleSeconds: 0)
        }
    }

    func applyDockIconPreference() {
        AppWindowCoordinator.shared.updateAlwaysShowDockIcon(preferences.showDockIcon)
    }

    func applyThemePreference() {
        switch preferences.theme {
        case .system:
            NSApplication.shared.appearance = nil
        case .light:
            NSApplication.shared.appearance = NSAppearance(named: .aqua)
        case .dark:
            NSApplication.shared.appearance = NSAppearance(named: .darkAqua)
        }
    }

    /// Shows or hides a specific quota window (e.g. "session" 5h or "weekly") for a subscription account.
    func setQuotaWindowVisibility(accountID: UUID, windowID: String, isVisible: Bool) {
        guard let index = accounts.firstIndex(where: { $0.id == accountID }) else { return }
        if isVisible {
            accounts[index].hiddenQuotaWindowIDs.removeAll { $0 == windowID }
        } else if !accounts[index].hiddenQuotaWindowIDs.contains(windowID) {
            accounts[index].hiddenQuotaWindowIDs.append(windowID)
        }
        persistState()
    }

    func resetQuotaWindowVisibility(accountID: UUID) {
        guard let index = accounts.firstIndex(where: { $0.id == accountID }) else { return }
        accounts[index].hiddenQuotaWindowIDs = []
        persistState()
    }

    // MARK: - Keychain Probe & Refreshing

    /// Non-interactively checks whether any saved Keychain secret requires macOS approval
    /// (for example after an ad-hoc build update), surfacing a calm amber notice instead of a surprise popup.
    func probeKeychainAccess() {
        guard !isDemoMode else {
            keychainLockedAccountIDs.removeAll()
            return
        }
        var locked: Set<UUID> = []
        for account in accounts where account.isEnabled && account.usesKeychainSecret {
            if case .interactionRequired = activeSecretStore.loadSecretResult(for: account.id, allowInteraction: false) {
                locked.insert(account.id)
            }
        }
        let changed = locked != keychainLockedAccountIDs
        keychainLockedAccountIDs = locked
        if changed {
            persistState()
        }
    }

    /// Unlocks the consolidated Keychain vault off the main thread (single macOS password prompt)
    /// and then refreshes all enabled providers.
    func unlockKeychainAndRefresh() async {
        guard !isUnlockingKeychain else { return }
        isUnlockingKeychain = true

        let secretStore = activeSecretStore
        let keychainIDs = accounts.filter(\.usesKeychainSecret).map(\.id)

        let stillLocked: Set<UUID> = await Task.detached(priority: .userInitiated) {
            secretStore.unlockAll(knownAccountIDs: keychainIDs)
        }.value

        isUnlockingKeychain = false
        keychainLockedAccountIDs = stillLocked
        persistState()

        if stillLocked.count < keychainIDs.count || stillLocked.isEmpty {
            await refreshAll(allowKeychainInteraction: false)
        }
    }

    func refreshAll(allowKeychainInteraction: Bool = false) async {
        guard !isRefreshingAll else { return }
        let targets = accounts.filter(\.isEnabled)
        guard !targets.isEmpty else { return }

        isRefreshingAll = true
        defer { isRefreshingAll = false }

        let sessionIsDemo = isDemoMode
        let fetcher = activeFetcher
        let secretStore = activeSecretStore

        var pairs: [(TrackedAccount, String)] = []
        var lockedNow: Set<UUID> = []
        for account in targets {
            if !account.usesKeychainSecret {
                pairs.append((account, ""))
                keychainLockedAccountIDs.remove(account.id)
                continue
            }
            switch secretStore.loadSecretResult(for: account.id, allowInteraction: allowKeychainInteraction) {
            case .found(let secret):
                keychainLockedAccountIDs.remove(account.id)
                pairs.append((account, secret))
            case .notFound:
                keychainLockedAccountIDs.remove(account.id)
                pairs.append((account, ""))
            case .interactionRequired:
                lockedNow.insert(account.id)
            }
        }

        if !lockedNow.isEmpty {
            keychainLockedAccountIDs.formUnion(lockedNow)
        }

        guard !pairs.isEmpty else {
            persistState()
            return
        }

        for (account, _) in pairs {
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

    func refreshAccount(id: UUID, allowKeychainInteraction: Bool = false) async {
        guard let account = accounts.first(where: { $0.id == id }) else { return }
        let sessionIsDemo = isDemoMode

        let key: String
        if account.usesKeychainSecret {
            switch activeSecretStore.loadSecretResult(for: id, allowInteraction: allowKeychainInteraction) {
            case .found(let secret):
                keychainLockedAccountIDs.remove(id)
                key = secret
            case .notFound:
                keychainLockedAccountIDs.remove(id)
                key = ""
            case .interactionRequired:
                keychainLockedAccountIDs.insert(id)
                persistState()
                return
            }
        } else {
            keychainLockedAccountIDs.remove(id)
            key = ""
        }

        refreshingAccountIDs.insert(id)
        defer { refreshingAccountIDs.remove(id) }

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
        if let account = accounts.first(where: { $0.id == accountID }), account.isSpendOnlyTracker {
            return nil
        }
        return SharedStore.estimatedDailyBurnRate(for: accountID, history: history, windowDays: 7)
    }

    func estimatedDaysRemaining(for accountID: UUID) -> Int? {
        if let account = accounts.first(where: { $0.id == accountID }), account.isSpendOnlyTracker {
            return nil
        }
        return SharedStore.estimatedDaysRemaining(
            remaining: snapshots[accountID]?.remaining,
            dailyBurnRate: dailyBurnRate(for: accountID)
        )
    }

    // MARK: - Background Refresh & Notifications

    private func observeSystemWake() {
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                // Allow 2s for Wi-Fi/network stack to reconnect after macOS wake, then refresh if stale.
                self?.startAutoRefreshLoop(refreshImmediately: false, initialSettleSeconds: 2.0)
            }
        }
    }

    private func startAutoRefreshLoop(
        refreshImmediately: Bool = false,
        initialSettleSeconds: TimeInterval = 0
    ) {
        autoRefreshTask?.cancel()
        autoRefreshTask = Task { [weak self] in
            guard let self else { return }

            var forceThisTick = refreshImmediately
            if initialSettleSeconds > 0 {
                try? await Task.sleep(for: .seconds(initialSettleSeconds))
                guard !Task.isCancelled else { return }
            }

            while !Task.isCancelled {
                let intervalMinutes = max(self.preferences.refreshIntervalMinutes, 1)
                let delay: TimeInterval = forceThisTick
                    ? 0
                    : SharedStore.nextAutoRefreshDelay(
                        lastSyncDate: self.lastSyncDate,
                        intervalMinutes: intervalMinutes
                    )
                forceThisTick = false

                if delay > 0 {
                    try? await Task.sleep(for: .seconds(delay))
                    guard !Task.isCancelled else { break }
                }

                // Re-check after waking from sleep in case a manual refresh occurred while waiting.
                let remaining = SharedStore.nextAutoRefreshDelay(
                    lastSyncDate: self.lastSyncDate,
                    intervalMinutes: max(self.preferences.refreshIntervalMinutes, 1)
                )
                if delay > 0 && remaining > 1 {
                    continue
                }

                if !self.isDemoMode && self.hasEnabledAccounts {
                    await self.refreshAll(allowKeychainInteraction: false)
                }

                // Always wait at least 1 full interval if nothing updated `lastSyncDate`
                // (e.g. all accounts are locked in Keychain or empty) so we never spin in a tight loop.
                let nextDelay = SharedStore.nextAutoRefreshDelay(
                    lastSyncDate: self.lastSyncDate,
                    intervalMinutes: max(self.preferences.refreshIntervalMinutes, 1)
                )
                if nextDelay < 1 {
                    let fallbackSeconds = TimeInterval(max(self.preferences.refreshIntervalMinutes, 1) * 60)
                    try? await Task.sleep(for: .seconds(fallbackSeconds))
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

        let title: String
        let bodyText: String
        if account.isSubscription {
            let lowest = BalanceFormatter.formatPercent(current.lowestRemainingPercent)
            title = current.status == .depleted
                ? "\(account.displayName) quota reached"
                : "\(account.displayName) quota running low"
            bodyText = "Remaining quota: \(lowest)"
        } else {
            title = current.status == .depleted
                ? "\(account.displayName) credits depleted"
                : "\(account.displayName) balance running low"
            let formatted = BalanceFormatter.format(current.remaining, currency: current.currency)
            bodyText = "Remaining balance: \(formatted)"
        }

        let identifier = "creditbar.low.\(account.id.uuidString)"

        Task {
            let center = UNUserNotificationCenter.current()
            let granted = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = bodyText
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
