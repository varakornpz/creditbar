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

/// UI state for CreditBar's native software update checker and DMG downloader.
enum AppUpdateState: Equatable {
    case idle
    case checking
    case upToDate(checkedAt: Date)
    case available(UpdateReleaseInfo)
    case downloading(UpdateReleaseInfo)
    case downloaded(UpdateReleaseInfo, fileURL: URL)
    case downloadFailed(UpdateReleaseInfo, message: String)
    case unsupportedOS(UpdateReleaseInfo, requiredOS: String)
    case error(String)

    var availableRelease: UpdateReleaseInfo? {
        switch self {
        case .available(let release),
             .downloading(let release),
             .downloaded(let release, _),
             .downloadFailed(let release, _):
            return release
        default:
            return nil
        }
    }

    var errorMessage: String? {
        switch self {
        case .error(let message), .downloadFailed(_, let message):
            return message
        default:
            return nil
        }
    }

    var isBusy: Bool {
        switch self {
        case .checking, .downloading:
            return true
        default:
            return false
        }
    }
}

/// Top-level navigation selection in the 2-column Master–Detail Dashboard.
enum DashboardDestination: Hashable {
    case overview
    case account(UUID)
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

    var dashboardSelection: DashboardDestination = .overview
    var selectedAccountID: UUID? {
        get {
            if case .account(let id) = dashboardSelection { return id }
            return nil
        }
        set {
            if let id = newValue {
                dashboardSelection = .account(id)
            } else {
                dashboardSelection = .overview
            }
        }
    }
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
    /// Tracks the last full `refreshAll()` timestamp so single-account refreshes never postpone auto-refresh for stale providers.
    private var lastFullSyncDate: Date?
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
    var hasUnsavedEditorDraft: Bool = false
    var pendingEditorReplacement: (account: TrackedAccount?, request: NewAccountDraftRequest?)?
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

    /// Native software update checker state.
    var updateState: AppUpdateState = .idle
    var dismissedUpdateBannerVersion: String?

    var currentAppVersion: AppVersion {
        AppVersion.currentAppVersion()
    }

    var currentAppVersionLabel: String {
        "v\(currentAppVersion.description)"
    }

    var currentAppBuildNumber: String {
        AppVersion.currentBuildNumber()
    }

    /// Active update release that should appear in Dashboard / Popover banners
    /// (respecting "Skip This Version" and session-level "Later" dismissal).
    var visibleAvailableUpdate: UpdateReleaseInfo? {
        guard let release = updateState.availableRelease else { return nil }
        if preferences.skippedUpdateVersion == release.version {
            return nil
        }
        if dismissedUpdateBannerVersion == release.version {
            return nil
        }
        return release
    }

    private let sharedStore: SharedStore
    private let liveSecretStore: SecretStoreProtocol
    private var liveFetcher: BalanceFetching
    private let updateChecker: UpdateChecking
    #if CREDITBAR_DEMO
    private var demoSecretStore: InMemorySecretStore = InMemorySecretStore()
    private let demoFetcher: DemoBalanceFetcher = DemoBalanceFetcher()
    private var stashedLiveState: SharedAppState?
    #endif
    private var autoRefreshTask: Task<Void, Never>?
    private var autoUpdateTask: Task<Void, Never>?
    private var localScanTask: Task<Void, Never>?
    private var widgetReloadTask: Task<Void, Never>?
    private var wakeObserver: NSObjectProtocol?
    private var isCheckingUpdatesInBackground: Bool = false
    private var accountRevisions: [UUID: Int] = [:]
    private var pendingRefreshAccountIDs: Set<UUID> = []
    private var inFlightRefreshBaselines: [UUID: (revision: Int, secret: String)] = [:]
    private var unmigratedSensitiveAccountIDs: Set<UUID> = []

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
        fetcher: BalanceFetching? = nil,
        updateChecker: UpdateChecking = UpdateChecker()
    ) {
        self.sharedStore = sharedStore
        self.liveSecretStore = secretStore
        self.updateChecker = updateChecker
        self.liveFetcher = fetcher ?? BalanceFetcher()
        if fetcher == nil {
            self.liveFetcher = BalanceFetcher(
                onSubscriptionTokenRefreshed: { [weak self] accountID, expectedOldSecret, updatedBundle in
                    let encoded = updatedBundle.encodedString()
                    Task { @MainActor [weak self] in
                        guard let self,
                              !self.isDemoMode,
                              !self.isAddProviderSigningIn,
                              let account = self.accounts.first(where: { $0.id == accountID }),
                              account.usesKeychainSecret,
                              let baseline = self.inFlightRefreshBaselines[accountID],
                              baseline.revision == self.accountRevisions[accountID, default: 0],
                              baseline.secret == expectedOldSecret else {
                            return
                        }
                        // Confirm the live stored secret still matches the expired token that started
                        // this refresh so an older response can never overwrite a newly saved session.
                        guard secretStore.loadSecretResult(for: accountID, allowInteraction: false).value == expectedOldSecret else {
                            return
                        }
                        if (try? secretStore.saveSecret(encoded, for: accountID)) != nil {
                            self.inFlightRefreshBaselines[accountID] = (baseline.revision, encoded)
                        }
                    }
                }
            )
        }
        loadInitialSession()
        probeKeychainAccess()
        if !isDemoMode {
            scanLocalSubscriptions()
        }
        observeSystemWake()
        startAutoRefreshLoop(refreshImmediately: true, initialSettleSeconds: 0.5)
        startAutoUpdateLoop()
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

    var budgetRemainingByCurrency: [(currency: String, total: Double)] {
        BalanceFormatter.budgetRemainingByCurrency(accounts: accounts, snapshots: snapshots)
    }

    var monthlySpendByCurrency: [(currency: String, total: Double)] {
        BalanceFormatter.monthlySpendByCurrency(accounts: accounts, snapshots: snapshots)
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

    /// The enabled subscription currently tightest on visible quota (lowest remaining %).
    var tightestSubscription: (account: TrackedAccount, window: QuotaWindow)? {
        var best: (TrackedAccount, QuotaWindow)?
        for account in subscriptionAccounts where account.isEnabled {
            guard let snap = snapshots[account.id], let windows = snap.quotaWindows else { continue }
            for window in account.visibleQuotaWindows(from: windows) {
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

    /// Active accounts currently selected to appear in the top macOS Menu Bar under `menuBarDisplayMode`.
    var menuBarDisplayAccounts: [TrackedAccount] {
        guard !preferences.hideMenuBarValues else { return [] }
        switch preferences.menuBarDisplayMode {
        case .iconOnly:
            return []
        case .pinnedAccount:
            return sortedAccounts.filter { $0.isPinnedToMenuBar && $0.isEnabled }
        case .mostUrgent:
            if let urgent = MenuBarAccountSelector.mostUrgentAccount(accounts: sortedAccounts, snapshots: snapshots) {
                return [urgent]
            }
            return []
        case .onlyWhenLow:
            return MenuBarAccountSelector.alertAccounts(accounts: sortedAccounts, snapshots: snapshots)
        }
    }

    /// Structured readout entries rendered into the top macOS Menu Bar.
    var menuBarM2Entries: [MenuBarM2Entry] {
        menuBarDisplayAccounts.compactMap { makeMenuBarM2Entry(for: $0) }
    }

    private func makeMenuBarM2Entry(for account: TrackedAccount) -> MenuBarM2Entry? {
        guard let snap = snapshots[account.id] else { return nil }
        let markID = ProviderMarkCatalog.markID(forPresetID: account.presetID, iconName: account.iconName)
        let style = preferences.quotaMetricStyle

        if account.isSubscription {
            let visible = account.visibleQuotaWindows(from: snap.quotaWindows)
            if !visible.isEmpty {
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
            if snap.isError {
                return MenuBarM2Entry(
                    markID: markID,
                    content: .single(topLabel: "ERR", bottomValue: snap.status == .authError ? "Auth" : "Err")
                )
            }
            return nil
        }

        if let rem = snap.remaining {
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
        if snap.isError {
            return MenuBarM2Entry(
                markID: markID,
                content: .single(topLabel: "ERR", bottomValue: snap.status == .authError ? "Auth" : "Err")
            )
        }
        return nil
    }

    var menuBarTitle: String {
        let activeAccounts = menuBarDisplayAccounts
        guard !activeAccounts.isEmpty else { return "" }

        if activeAccounts.count == 1, let only = activeAccounts.first, let snap = snapshots[only.id] {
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
            if snap.isError {
                return "\(only.displayName) \(snap.status == .authError ? "Auth" : "Err")"
            }
            return ""
        }

        let segments: [String] = activeAccounts.compactMap { account in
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
            if let value = snap.compactMultiPinMenuBarValue(
                visibleWindows: visible,
                metricStyle: preferences.quotaMetricStyle
            ) {
                return "\(shortName) \(value)"
            }
            if snap.isError {
                return "\(shortName) \(snap.status == .authError ? "Auth" : "Err")"
            }
            return nil
        }
        return segments.joined(separator: "  ·  ")
    }

    var storageLocationPath: String {
        sharedStore.storagePath
    }

    // MARK: - Window / Editor Coordination

    func prepareStandaloneAdd(_ request: NewAccountDraftRequest = NewAccountDraftRequest(), force: Bool = false) {
        if !force && isAddProviderWindowOpen && hasUnsavedEditorDraft {
            pendingEditorReplacement = (account: nil, request: request)
            return
        }
        pendingEditorReplacement = nil
        hasUnsavedEditorDraft = false
        standaloneEditorAccount = nil
        standaloneDraftRequest = request
        standaloneEditorNonce = UUID()
    }

    func prepareStandaloneEdit(_ account: TrackedAccount, force: Bool = false) {
        if !force && isAddProviderWindowOpen && hasUnsavedEditorDraft {
            pendingEditorReplacement = (account: account, request: nil)
            return
        }
        pendingEditorReplacement = nil
        hasUnsavedEditorDraft = false
        standaloneEditorAccount = account
        standaloneDraftRequest = nil
        standaloneEditorNonce = UUID()
    }

    func confirmPendingEditorReplacement() {
        guard let pending = pendingEditorReplacement else { return }
        pendingEditorReplacement = nil
        hasUnsavedEditorDraft = false
        if let account = pending.account {
            prepareStandaloneEdit(account, force: true)
        } else {
            prepareStandaloneAdd(pending.request ?? NewAccountDraftRequest(), force: true)
        }
    }

    func cancelPendingEditorReplacement() {
        pendingEditorReplacement = nil
    }

    func selectAccountFromDeepLink(id: UUID) {
        if accounts.contains(where: { $0.id == id }) {
            dashboardSelection = .account(id)
            deepLinkRevealNonce = UUID()
        }
    }

    // MARK: - Local Subscription Detection

    func scanLocalSubscriptions() {
        #if CREDITBAR_DEMO
        if isDemoMode {
            localScanTask?.cancel()
            detectedLocalSubscriptions = []
            return
        }
        #endif
        localScanTask?.cancel()
        let sessionIsDemo = isDemoMode
        localScanTask = Task { [weak self] in
            let detected = await Task.detached(priority: .utility) {
                LocalCredentialDetector.detectAll()
            }.value
            guard !Task.isCancelled else { return }
            guard let self, self.isDemoMode == sessionIsDemo else { return }
            self.detectedLocalSubscriptions = detected
        }
    }

    var visibleUnconnectedDetectedSubscriptions: [DetectedSubscription] {
        guard !isDemoMode else { return [] }
        return detectedLocalSubscriptions.filter { detected in
            !dismissedDetectedProviders.contains(detected.provider)
                && !accounts.contains(where: { $0.subscriptionProvider == detected.provider })
        }
    }

    func dismissDetectedSubscription(_ provider: SubscriptionProvider) {
        dismissedDetectedProviders.insert(provider)
    }

    func connectAllDetectedSubscriptions() {
        guard !isDemoMode else { return }
        let targets = detectedLocalSubscriptions.filter { detected in
            !accounts.contains(where: { $0.subscriptionProvider == detected.provider })
        }
        for detected in targets {
            connectDetectedSubscription(detected)
        }
    }

    /// One-click connect for an auto-detected local CLI/app subscription.
    /// Never mutates live state while isolated Demo Mode is active.
    func connectDetectedSubscription(_ detected: DetectedSubscription) {
        #if CREDITBAR_DEMO
        if isDemoMode {
            statusBannerMessage = "Exit Demo Mode first to connect real local accounts."
            return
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
            _ = upsertAccount(updated, apiKey: "")
            return
        }
        _ = upsertAccount(draft, apiKey: "")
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
        if !isDemoMode, sharedStore.lastCorruptBackupURL != nil {
            statusBannerMessage = "Previous saved state could not be read and was backed up before resetting."
        }
    }

    private func apply(state: SharedAppState) {
        self.snapshots = state.snapshots
        self.history = state.history
        self.customPresets = state.customPresets
        self.preferences = state.preferences
        self.lastSyncDate = state.snapshots.values.map(\.fetchedAt).max()
        self.lastFullSyncDate = self.lastSyncDate
        self.unmigratedSensitiveAccountIDs.removeAll()
        self.accounts = hydrateSensitiveConfigs(for: state.accounts, sourceState: state)
        applyThemePreference()
        applyDockIconPreference()
        if case .account(let existing) = dashboardSelection,
           !state.accounts.contains(where: { $0.id == existing }) {
            dashboardSelection = .overview
        }
    }

    /// Hydrates any sensitive custom headers, request bodies, and query credentials stored in Keychain
    /// for API accounts, and migrates legacy plaintext ones into Keychain without losing unrelated state.
    private func hydrateSensitiveConfigs(
        for loadedAccounts: [TrackedAccount],
        sourceState: SharedAppState
    ) -> [TrackedAccount] {
        var didMigrateLegacyPlaintext = false
        var failedMigrationCount = 0
        let hydrated = loadedAccounts.map { account -> TrackedAccount in
            guard !account.isSubscription else { return account }
            var copy = account
            let configKeyID = TrackedAccount.sensitiveConfigSecretID(for: account.id)
            let legacySensitive = account.sensitiveRequestConfig
            if !legacySensitive.isEmpty {
                if let encoded = try? JSONEncoder().encode(legacySensitive),
                   let str = String(data: encoded, encoding: .utf8),
                   (try? activeSecretStore.saveSecret(str, for: configKeyID)) != nil {
                    didMigrateLegacyPlaintext = true
                    unmigratedSensitiveAccountIDs.remove(account.id)
                    copy.sensitiveConfigOrigin = TrackedAccount.endpointOrigin(for: copy.endpointURL)
                } else {
                    failedMigrationCount += 1
                    unmigratedSensitiveAccountIDs.insert(account.id)
                }
                return copy
            }
            copy = applyingSidecarSecret(from: activeSecretStore, to: copy)
            return copy
        }
        if failedMigrationCount > 0 {
            statusBannerMessage = "Could not move private request headers or body into Keychain yet. Original settings were kept on disk until Keychain is writable."
        }
        if didMigrateLegacyPlaintext {
            // Re-save sanitized JSON from the full loaded `sourceState` so history, snapshots,
            // customPresets, and preferences are preserved while purging migrated plaintext secrets.
            var sanitized = sourceState
            sanitized.accounts = hydrated
            sanitized.keychainApprovalNeeded = needsKeychainUnlock
            sanitized.updatedAt = Date()
            #if CREDITBAR_DEMO
            if !isDemoMode {
                try? sharedStore.saveState(
                    sanitized,
                    preservingUnmigratedAccountIDs: unmigratedSensitiveAccountIDs
                )
            }
            #else
            try? sharedStore.saveState(
                sanitized,
                preservingUnmigratedAccountIDs: unmigratedSensitiveAccountIDs
            )
            #endif
        }
        return hydrated
    }

    private func applyingSidecarSecret(
        from secretStore: SecretStoreProtocol,
        to account: TrackedAccount
    ) -> TrackedAccount {
        guard !account.isSubscription else { return account }
        let configKeyID = TrackedAccount.sensitiveConfigSecretID(for: account.id)
        guard let raw = secretStore.loadSecretResult(for: configKeyID, allowInteraction: false).value,
              let data = raw.data(using: .utf8),
              let config = try? JSONDecoder().decode(SensitiveRequestConfig.self, from: data) else {
            return account
        }
        var copy = account
        for (k, v) in config.extraHeaders {
            copy.extraHeaders[k] = v
        }
        if let body = config.requestBody, !body.isEmpty {
            copy.requestBody = body
        }
        if !config.sensitiveQueryItems.isEmpty {
            copy.endpointURL = PresetCatalog.restoringSensitiveQueryItems(
                config.sensitiveQueryItems,
                into: copy.endpointURL
            )
        }
        if !copy.sensitiveRequestConfig.isEmpty {
            copy.sensitiveConfigOrigin = TrackedAccount.endpointOrigin(for: copy.endpointURL)
        }
        return copy
    }

    /// Re-hydrates Keychain-backed private headers, bodies, and query params after interactive unlock
    /// so the very first refresh after unlocking uses the full request configuration (A04).
    private func rehydrateSensitiveConfigsAfterUnlock() {
        guard !isDemoMode else { return }
        accounts = accounts.map { account in
            guard !account.isSubscription else { return account }
            return applyingSidecarSecret(from: activeSecretStore, to: account)
        }
    }

    private func retryPendingSensitiveMigrations() {
        guard !isDemoMode, !unmigratedSensitiveAccountIDs.isEmpty else { return }
        for account in accounts where unmigratedSensitiveAccountIDs.contains(account.id) {
            let sensitive = account.sensitiveRequestConfig
            if sensitive.isEmpty {
                unmigratedSensitiveAccountIDs.remove(account.id)
                continue
            }
            let configKeyID = TrackedAccount.sensitiveConfigSecretID(for: account.id)
            if let encoded = try? JSONEncoder().encode(sensitive),
               let str = String(data: encoded, encoding: .utf8),
               (try? activeSecretStore.saveSecret(str, for: configKeyID)) != nil {
                unmigratedSensitiveAccountIDs.remove(account.id)
            }
        }
    }

    private func scheduleWidgetReload() {
        widgetReloadTask?.cancel()
        widgetReloadTask = Task {
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            WidgetCenter.shared.reloadAllTimelines()
        }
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

    private func persistStateThrowing() throws {
        retryPendingSensitiveMigrations()
        let state = currentStateSnapshot()
        #if CREDITBAR_DEMO
        if isDemoMode {
            try sharedStore.saveDemoState(state)
        } else {
            try sharedStore.saveState(
                state,
                preservingUnmigratedAccountIDs: unmigratedSensitiveAccountIDs
            )
        }
        #else
        try sharedStore.saveState(
            state,
            preservingUnmigratedAccountIDs: unmigratedSensitiveAccountIDs
        )
        #endif
        scheduleWidgetReload()
    }

    func persistState() {
        do {
            try persistStateThrowing()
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
        localScanTask?.cancel()
        detectedLocalSubscriptions = []
        keychainLockedAccountIDs.removeAll()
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
        updateState = .idle
        dismissedUpdateBannerVersion = nil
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
        scanLocalSubscriptions()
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

    @discardableResult
    func upsertAccount(_ account: TrackedAccount, apiKey: String) -> Result<Void, Error> {
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let previousAccount = accounts.first(where: { $0.id == account.id })
        let previousAccounts = accounts
        let previousSnapshots = snapshots
        let previousHistory = history
        let previousPreferences = preferences
        let previousUnmigrated = unmigratedSensitiveAccountIDs

        let configKeyID = TrackedAccount.sensitiveConfigSecretID(for: account.id)
        let previousMainSecret = activeSecretStore.loadSecretResult(for: account.id, allowInteraction: false).value
        let previousSidecarSecret = activeSecretStore.loadSecretResult(for: configKeyID, allowInteraction: false).value

        var didMutateMainSecret = false
        var didMutateSidecarSecret = false

        func rollbackKeychainMutations() -> Bool {
            var allRestored = true
            if didMutateSidecarSecret {
                do {
                    if let previousSidecarSecret {
                        try activeSecretStore.saveSecret(previousSidecarSecret, for: configKeyID)
                    } else {
                        try activeSecretStore.deleteSecret(for: configKeyID)
                    }
                } catch {
                    allRestored = false
                }
            }
            if didMutateMainSecret {
                do {
                    if let previousMainSecret {
                        try activeSecretStore.saveSecret(previousMainSecret, for: account.id)
                    } else {
                        try activeSecretStore.deleteSecret(for: account.id)
                    }
                } catch {
                    allRestored = false
                }
            }
            return allRestored
        }

        do {
            if account.usesKeychainSecret {
                if !trimmedKey.isEmpty {
                    try activeSecretStore.saveSecret(trimmedKey, for: account.id)
                    didMutateMainSecret = true
                    keychainLockedAccountIDs.remove(account.id)
                }
            } else {
                // Switched from Keychain-backed auth (e.g. OAuth/Manual) to Local CLI: purge old stored token.
                if previousAccount?.usesKeychainSecret == true || previousMainSecret != nil {
                    try activeSecretStore.deleteSecret(for: account.id)
                    didMutateMainSecret = true
                }
                keychainLockedAccountIDs.remove(account.id)
            }

            if !account.isSubscription {
                let sensitive = account.sensitiveRequestConfig
                if !sensitive.isEmpty {
                    let encoded = try JSONEncoder().encode(sensitive)
                    if let str = String(data: encoded, encoding: .utf8) {
                        try activeSecretStore.saveSecret(str, for: configKeyID)
                        didMutateSidecarSecret = true
                    }
                } else if previousSidecarSecret != nil {
                    try activeSecretStore.deleteSecret(for: configKeyID)
                    didMutateSidecarSecret = true
                }
            } else if previousSidecarSecret != nil {
                try activeSecretStore.deleteSecret(for: configKeyID)
                didMutateSidecarSecret = true
            }
        } catch {
            let restored = rollbackKeychainMutations()
            statusBannerMessage = restored
                ? "Could not save credentials to Keychain: \(error.localizedDescription)"
                : "Could not save credentials to Keychain and rollback was incomplete: \(error.localizedDescription)"
            return .failure(error)
        }

        var normalizedAccount = account
        if !normalizedAccount.isSubscription && !normalizedAccount.sensitiveRequestConfig.isEmpty {
            normalizedAccount.sensitiveConfigOrigin = TrackedAccount.endpointOrigin(for: normalizedAccount.endpointURL)
        }

        let previouslyPinned = previousAccount?.isPinnedToMenuBar ?? false
        if let index = accounts.firstIndex(where: { $0.id == normalizedAccount.id }) {
            accounts[index] = normalizedAccount
        } else {
            var newAccount = normalizedAccount
            newAccount.sortOrder = (accounts.map(\.sortOrder).max() ?? -1) + 1
            accounts.append(newAccount)
        }
        unmigratedSensitiveAccountIDs.remove(normalizedAccount.id)

        // If an Admin Cost Tracker switched between MTD spend and Monthly Budget mode,
        // drop prior history points whose Y-axis units no longer match.
        if let previousAccount, previousAccount.isSpendOnlyTracker != normalizedAccount.isSpendOnlyTracker {
            history.removeAll { $0.accountID == normalizedAccount.id }
        }

        recomputeSnapshotStatus(for: normalizedAccount.id)

        // If the user explicitly pinned a provider while Menu Bar was Icon Only, switch to Pinned mode
        // so the percentage/balance immediately appears in the top Menu Bar.
        if normalizedAccount.isPinnedToMenuBar && !previouslyPinned && preferences.menuBarDisplayMode == .iconOnly {
            preferences.menuBarDisplayMode = .pinnedAccount
        }

        do {
            try persistStateThrowing()
        } catch {
            accounts = previousAccounts
            snapshots = previousSnapshots
            history = previousHistory
            preferences = previousPreferences
            unmigratedSensitiveAccountIDs = previousUnmigrated
            let restored = rollbackKeychainMutations()
            statusBannerMessage = restored
                ? "Could not save provider settings: \(error.localizedDescription)"
                : "Could not save provider settings and Keychain rollback was incomplete: \(error.localizedDescription)"
            return .failure(error)
        }

        accountRevisions[normalizedAccount.id, default: 0] += 1
        inFlightRefreshBaselines.removeValue(forKey: normalizedAccount.id)
        if didMutateMainSecret || didMutateSidecarSecret {
            probeKeychainAccess()
        }

        if refreshingAccountIDs.contains(normalizedAccount.id) {
            pendingRefreshAccountIDs.insert(normalizedAccount.id)
        } else {
            Task {
                await refreshAccount(id: normalizedAccount.id)
            }
        }
        return .success(())
    }

    @discardableResult
    func deleteAccount(id: UUID) -> Result<Void, Error> {
        let removedAccount = accounts.first(where: { $0.id == id })
        let previousAccounts = accounts
        let previousSnapshots = snapshots
        let previousHistory = history
        let previousSelection = dashboardSelection
        let previousRevision = accountRevisions[id]
        let previousUnmigrated = unmigratedSensitiveAccountIDs

        let configKeyID = TrackedAccount.sensitiveConfigSecretID(for: id)
        let previousMainSecret = activeSecretStore.loadSecretResult(for: id, allowInteraction: false).value
        let previousSidecarSecret = activeSecretStore.loadSecretResult(for: configKeyID, allowInteraction: false).value

        var didDeleteMainSecret = false
        var didDeleteSidecarSecret = false

        func restoreDeletedSecrets() -> Bool {
            var allRestored = true
            if didDeleteMainSecret, let previousMainSecret {
                do {
                    try activeSecretStore.saveSecret(previousMainSecret, for: id)
                } catch {
                    allRestored = false
                }
            }
            if didDeleteSidecarSecret, let previousSidecarSecret {
                do {
                    try activeSecretStore.saveSecret(previousSidecarSecret, for: configKeyID)
                } catch {
                    allRestored = false
                }
            }
            return allRestored
        }

        // Purge stored credentials BEFORE mutating UI/state so UI never pretends deletion succeeded
        // when Keychain rejects removing either the primary key or private request config sidecar.
        do {
            if removedAccount?.usesKeychainSecret ?? true {
                try activeSecretStore.deleteSecret(for: id)
                didDeleteMainSecret = true
            } else if previousMainSecret != nil {
                try activeSecretStore.deleteSecret(for: id)
                didDeleteMainSecret = true
            }

            let hasSidecar = previousSidecarSecret != nil || !(removedAccount?.sensitiveRequestConfig.isEmpty ?? true)
            if hasSidecar {
                try activeSecretStore.deleteSecret(for: configKeyID)
                didDeleteSidecarSecret = true
            }
        } catch {
            let restored = restoreDeletedSecrets()
            statusBannerMessage = restored
                ? "Could not remove stored credential from Keychain: \(error.localizedDescription)"
                : "Could not remove stored credential from Keychain and rollback was incomplete: \(error.localizedDescription)"
            return .failure(error)
        }

        accounts.removeAll { $0.id == id }
        snapshots.removeValue(forKey: id)
        history.removeAll { $0.accountID == id }
        refreshingAccountIDs.remove(id)
        pendingRefreshAccountIDs.remove(id)
        inFlightRefreshBaselines.removeValue(forKey: id)
        accountRevisions.removeValue(forKey: id)
        unmigratedSensitiveAccountIDs.remove(id)
        keychainLockedAccountIDs.remove(id)
        if standaloneEditorAccount?.id == id {
            standaloneEditorAccount = nil
            hasUnsavedEditorDraft = false
        }
        if dashboardSelection == .account(id) {
            dashboardSelection = .overview
        }

        do {
            try persistStateThrowing()
            return .success(())
        } catch {
            accounts = previousAccounts
            snapshots = previousSnapshots
            history = previousHistory
            dashboardSelection = previousSelection
            unmigratedSensitiveAccountIDs = previousUnmigrated
            if let previousRevision {
                accountRevisions[id] = previousRevision
            }
            let restored = restoreDeletedSecrets()
            statusBannerMessage = restored
                ? "Could not save removal: \(error.localizedDescription)"
                : "Could not save removal and Keychain rollback was incomplete: \(error.localizedDescription)"
            return .failure(error)
        }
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
        probeKeychainAccess()
        persistState()
    }

    func setEnabled(accountID: UUID, isEnabled: Bool) {
        guard let index = accounts.firstIndex(where: { $0.id == accountID }) else { return }
        accounts[index].isEnabled = isEnabled
        probeKeychainAccess()
        persistState()
    }

    func enableAllAccounts() {
        var changed = false
        for index in accounts.indices where !accounts[index].isEnabled {
            accounts[index].isEnabled = true
            changed = true
        }
        if changed {
            probeKeychainAccess()
            persistState()
            Task { await refreshAll() }
        }
    }

    /// Returns whether an account can move up (`delta < 0`) or down (`delta > 0`) within its Pinned/Unpinned group.
    func canMoveAccount(id: UUID, delta: Int) -> Bool {
        let ordered = sortedAccounts
        guard let currentIndex = ordered.firstIndex(where: { $0.id == id }) else { return false }
        let targetIndex = currentIndex + delta
        guard ordered.indices.contains(targetIndex) else { return false }
        return ordered[currentIndex].isPinnedToMenuBar == ordered[targetIndex].isPinnedToMenuBar
    }

    /// Moves an account up (`delta < 0`) or down (`delta > 0`) in the display order (`sortOrder`),
    /// staying strictly inside its Pinned or Unpinned partition so order never snaps back.
    func moveAccount(id: UUID, delta: Int) {
        var ordered = sortedAccounts
        guard let currentIndex = ordered.firstIndex(where: { $0.id == id }) else { return }
        let targetIndex = currentIndex + delta
        guard ordered.indices.contains(targetIndex),
              ordered[currentIndex].isPinnedToMenuBar == ordered[targetIndex].isPinnedToMenuBar else {
            return
        }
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
        let previousSpendOnly = accounts[index].isSpendOnlyTracker
        accounts[index].lowBalanceThreshold = lowBalanceThreshold
        if updateReferenceBudget {
            accounts[index].referenceBudget = referenceBudget
        }
        if previousSpendOnly != accounts[index].isSpendOnlyTracker {
            history.removeAll { $0.accountID == accountID }
        }
        accountRevisions[accountID, default: 0] += 1
        recomputeSnapshotStatus(for: accountID)
        persistState()
    }

    /// Re-evaluates a cached snapshot's status (and Admin Cost Tracker remaining/used projection)
    /// immediately after threshold, reference budget, or visible-window changes.
    private func recomputeSnapshotStatus(for accountID: UUID) {
        guard let account = accounts.first(where: { $0.id == accountID }),
              var existingSnap = snapshots[accountID],
              !existingSnap.isError else {
            return
        }

        if account.isSubscription {
            let visible = account.visibleQuotaWindows(from: existingSnap.quotaWindows)
            existingSnap.status = SubscriptionUsageParser.computeSubscriptionStatus(
                windows: visible,
                lowThresholdPercent: account.lowBalanceThreshold
            )
            snapshots[accountID] = existingSnap
            return
        }

        if account.isAdminCostTracker {
            if let monthlySpend = existingSnap.used ?? existingSnap.remaining {
                snapshots[accountID] = BalanceFetcher.makeAdminCostSnapshot(
                    account: account,
                    monthlySpend: monthlySpend,
                    currency: existingSnap.currency,
                    httpStatusCode: existingSnap.httpStatusCode,
                    rawResponsePreview: existingSnap.rawResponsePreview,
                    fetchedAt: existingSnap.fetchedAt
                )
            }
            return
        }

        if let remaining = existingSnap.remaining {
            if remaining <= 0.0001 {
                existingSnap.status = .depleted
            } else if let threshold = account.lowBalanceThreshold, remaining <= threshold {
                existingSnap.status = .lowBalance
            } else {
                existingSnap.status = .ok
            }
            snapshots[accountID] = existingSnap
        }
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
        let previousAutoUpdates = preferences.automaticallyChecksForUpdates
        update(&preferences)
        applyThemePreference()
        applyDockIconPreference()
        persistState()
        if preferences.refreshIntervalMinutes != previousInterval {
            // Re-evaluate staleness immediately: if last sync was 13m ago and interval became 5m,
            // nextAutoRefreshDelay returns 0 and refreshes right away.
            startAutoRefreshLoop(refreshImmediately: false, initialSettleSeconds: 0)
        }
        if preferences.automaticallyChecksForUpdates != previousAutoUpdates {
            startAutoUpdateLoop()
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
        accountRevisions[accountID, default: 0] += 1
        recomputeSnapshotStatus(for: accountID)
        persistState()
    }

    func resetQuotaWindowVisibility(accountID: UUID) {
        guard let index = accounts.firstIndex(where: { $0.id == accountID }) else { return }
        accounts[index].hiddenQuotaWindowIDs = []
        accountRevisions[accountID, default: 0] += 1
        recomputeSnapshotStatus(for: accountID)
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

        let sessionIsDemo = isDemoMode
        let previouslyLocked = keychainLockedAccountIDs
        let secretStore = activeSecretStore
        let keychainIDs = accounts
            .filter { $0.isEnabled && $0.usesKeychainSecret }
            .flatMap { account -> [UUID] in
                if account.isSubscription {
                    return [account.id]
                }
                return [account.id, TrackedAccount.sensitiveConfigSecretID(for: account.id)]
            }

        let stillLocked: Set<UUID> = await Task.detached(priority: .userInitiated) {
            secretStore.unlockAll(knownAccountIDs: keychainIDs)
        }.value

        isUnlockingKeychain = false
        guard sessionIsDemo == isDemoMode else { return }

        let activeEnabledKeychainIDs = Set(
            accounts
                .filter { $0.isEnabled && $0.usesKeychainSecret }
                .map(\.id)
        )
        let filteredStillLocked = stillLocked.intersection(activeEnabledKeychainIDs)
        keychainLockedAccountIDs = filteredStillLocked
        rehydrateSensitiveConfigsAfterUnlock()
        persistState()

        if filteredStillLocked.count < keychainIDs.count || filteredStillLocked.isEmpty {
            if !isRefreshingAll {
                await refreshAll(allowKeychainInteraction: false)
            } else {
                let newlyUnlocked = previouslyLocked
                    .subtracting(filteredStillLocked)
                    .intersection(activeEnabledKeychainIDs)
                for id in newlyUnlocked {
                    await refreshAccount(id: id, allowKeychainInteraction: false)
                }
            }
        }
    }

    func refreshAll(allowKeychainInteraction: Bool = false) async {
        guard !isRefreshingAll else { return }
        // Deduplicate against any single-account refresh already in flight (B12) so an older
        // overlapping request can never race and overwrite a newer snapshot or OAuth token.
        let targets = accounts.filter { $0.isEnabled && !refreshingAccountIDs.contains($0.id) }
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

        var startedRevisions: [UUID: Int] = [:]
        for (account, key) in pairs {
            refreshingAccountIDs.insert(account.id)
            let rev = accountRevisions[account.id, default: 0]
            startedRevisions[account.id] = rev
            inFlightRefreshBaselines[account.id] = (rev, key)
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
            pendingRefreshAccountIDs.removeAll()
            inFlightRefreshBaselines.removeAll()
            return
        }

        var queuedResyncIDs: [UUID] = []
        for snap in fetchedSnapshots {
            refreshingAccountIDs.remove(snap.accountID)
            guard let account = accounts.first(where: { $0.id == snap.accountID }) else {
                pendingRefreshAccountIDs.remove(snap.accountID)
                continue
            }
            if pendingRefreshAccountIDs.remove(snap.accountID) != nil {
                queuedResyncIDs.append(snap.accountID)
                continue
            }
            let previousSnap = snapshots[snap.accountID]
            let previousStatus = previousSnap?.status
            snapshots[snap.accountID] = mergingIncompleteSnapshot(incoming: snap, previous: previousSnap)
            if startedRevisions[snap.accountID] != accountRevisions[snap.accountID, default: 0] {
                recomputeSnapshotStatus(for: snap.accountID)
            }
            let effectiveSnap = snapshots[snap.accountID] ?? snap
            history = SharedStore.appendingHistory(from: effectiveSnap, into: history)
            maybeNotifyLowBalance(account: account, previous: previousStatus, current: effectiveSnap)
        }

        let now = Date()
        lastSyncDate = now
        lastFullSyncDate = now
        persistState()

        for id in queuedResyncIDs {
            Task { await refreshAccount(id: id) }
        }
    }

    func refreshAccount(id: UUID, allowKeychainInteraction: Bool = false) async {
        guard !refreshingAccountIDs.contains(id) else { return }
        guard let account = accounts.first(where: { $0.id == id }) else { return }
        let sessionIsDemo = isDemoMode
        let startedRevision = accountRevisions[id, default: 0]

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
        inFlightRefreshBaselines[id] = (startedRevision, key)
        defer { refreshingAccountIDs.remove(id) }

        let previousSnap = snapshots[id]
        let previousStatus = previousSnap?.status
        let snap = await activeFetcher.fetchBalance(for: account, apiKey: key)

        guard sessionIsDemo == isDemoMode,
              let currentAccount = accounts.first(where: { $0.id == id }) else {
            pendingRefreshAccountIDs.remove(id)
            return
        }

        if pendingRefreshAccountIDs.remove(id) != nil {
            refreshingAccountIDs.remove(id)
            Task { await refreshAccount(id: id) }
            return
        }

        snapshots[id] = mergingIncompleteSnapshot(incoming: snap, previous: previousSnap)
        if startedRevision != accountRevisions[id, default: 0] {
            recomputeSnapshotStatus(for: id)
        }
        let effectiveSnap = snapshots[id] ?? snap
        history = SharedStore.appendingHistory(from: effectiveSnap, into: history)
        lastSyncDate = Date()
        maybeNotifyLowBalance(account: currentAccount, previous: previousStatus, current: effectiveSnap)
        persistState()
    }

    /// Preserves the last known complete reading across one or more consecutive error/incomplete refreshes
    /// (e.g. truncated Admin Costs pagination) while keeping the error status so low-balance alerts and
    /// history are never polluted (A10).
    private func mergingIncompleteSnapshot(
        incoming: BalanceSnapshot,
        previous: BalanceSnapshot?
    ) -> BalanceSnapshot {
        guard incoming.isError,
              incoming.remaining == nil,
              incoming.used == nil,
              incoming.quotaWindows == nil,
              let previous,
              (previous.remaining != nil || previous.used != nil || previous.quotaWindows != nil) else {
            return incoming
        }
        var merged = incoming
        let completeAt = previous.lastCompleteFetchedAt ?? previous.fetchedAt
        merged.remaining = previous.remaining
        merged.total = previous.total
        merged.used = previous.used
        merged.currency = previous.currency
        merged.planName = previous.planName
        merged.quotaWindows = previous.quotaWindows
        merged.extraSpendText = previous.extraSpendText
        merged.lastCompleteFetchedAt = completeAt
        let timestamp = completeAt.formatted(date: .abbreviated, time: .shortened)
        if let message = merged.errorMessage, !message.isEmpty {
            merged.errorMessage = "\(message) Showing last complete reading from \(timestamp)."
        } else {
            merged.errorMessage = "Showing last complete reading from \(timestamp)."
        }
        return merged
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
        return SharedStore.estimatedDailyBurnRate(
            for: accountID,
            history: history,
            windowDays: 7,
            currency: snapshots[accountID]?.currency
        )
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
                        lastSyncDate: self.lastFullSyncDate,
                        intervalMinutes: intervalMinutes
                    )
                forceThisTick = false

                if delay > 0 {
                    try? await Task.sleep(for: .seconds(delay))
                    guard !Task.isCancelled else { break }
                }

                // Re-check after waking from sleep in case a manual full refresh occurred while waiting.
                let remaining = SharedStore.nextAutoRefreshDelay(
                    lastSyncDate: self.lastFullSyncDate,
                    intervalMinutes: max(self.preferences.refreshIntervalMinutes, 1)
                )
                if delay > 0 && remaining > 1 {
                    continue
                }

                if !self.isDemoMode && self.hasEnabledAccounts {
                    await self.refreshAll(allowKeychainInteraction: false)
                }

                // Always wait at least 1 full interval if nothing updated `lastFullSyncDate`
                // (e.g. all accounts are locked in Keychain or empty) so we never spin in a tight loop.
                let nextDelay = SharedStore.nextAutoRefreshDelay(
                    lastSyncDate: self.lastFullSyncDate,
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
            let visibleLowest = account.visibleQuotaWindows(from: current.quotaWindows)
                .map(\.remainingPercent)
                .min() ?? current.lowestRemainingPercent
            let lowest = BalanceFormatter.formatPercent(visibleLowest)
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

    // MARK: - Software Updates (Hybrid Native Checker + Verified DMG Downloader)

    private func startAutoUpdateLoop() {
        autoUpdateTask?.cancel()
        guard preferences.automaticallyChecksForUpdates else { return }

        autoUpdateTask = Task { [weak self] in
            // Wait 8 seconds after launch so startup stays instant and quiet.
            try? await Task.sleep(for: .seconds(8))
            while !Task.isCancelled {
                guard let self else { break }
                if !self.isDemoMode && self.preferences.automaticallyChecksForUpdates {
                    if UpdateChecker.shouldAutoCheck(
                        lastCheckedAt: self.preferences.lastUpdateCheckAt,
                        intervalHours: 24.0
                    ) {
                        await self.checkForUpdates(userInitiated: false)
                    }
                }
                // Re-check once every 6 hours; `shouldAutoCheck` enforces the 24h throttle.
                try? await Task.sleep(for: .seconds(6 * 3600))
            }
        }
    }

    func checkForUpdates(userInitiated: Bool) async {
        guard !updateState.isBusy else { return }
        if !userInitiated && isCheckingUpdatesInBackground {
            return
        }

        let sessionIsDemo = isDemoMode
        if userInitiated {
            dismissedUpdateBannerVersion = nil
            updateState = .checking
        } else {
            isCheckingUpdatesInBackground = true
        }
        defer {
            if !userInitiated {
                isCheckingUpdatesInBackground = false
            }
        }

        #if CREDITBAR_DEMO
        if isDemoMode {
            guard userInitiated else { return }
            try? await Task.sleep(for: .milliseconds(350))
            guard sessionIsDemo == isDemoMode else { return }
            let nextMinor = AppVersion(
                major: currentAppVersion.major,
                minor: currentAppVersion.minor + 1,
                patch: 0
            )
            let sampleRelease = UpdateReleaseInfo(
                version: nextMinor.description,
                build: "\(max((Int(currentAppBuildNumber) ?? 1) + 1, 2))",
                downloadURL: URL(string: "https://github.com/varakornpz/creditbar/releases")!,
                releasePageURL: URL(string: "https://github.com/varakornpz/creditbar/releases")!,
                sha256: "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",
                releaseNotes: """
                - Improved Menu Bar pill contrast on dynamic wallpapers
                - Added OpenAI & Claude Organization Admin Cost trackers
                - Fixed Keychain vault concurrency during background refreshes
                """,
                minimumMacOS: "14.0",
                publishedAt: Date(),
                isPrerelease: false
            )
            updateState = .available(sampleRelease)
            return
        }
        #endif

        let etagToSend = userInitiated ? nil : preferences.lastUpdateETag
        let outcome = await updateChecker.checkForUpdates(
            currentVersion: currentAppVersion,
            currentOSVersion: AppVersion.currentOSVersion,
            etag: etagToSend,
            includePrereleases: false
        )

        guard sessionIsDemo == isDemoMode else { return }
        if !userInitiated && updateState.isBusy {
            return
        }

        let now = Date()
        switch outcome {
        case .updateAvailable(let release, _):
            preferences.lastUpdateCheckAt = now
            // Never cache an ETag while an update is pending; otherwise a 304 on next launch hides it.
            preferences.lastUpdateETag = nil
            if userInitiated && preferences.skippedUpdateVersion == release.version {
                preferences.skippedUpdateVersion = nil
            }
            if case .downloaded(let existing, let fileURL) = updateState,
               existing.version == release.version,
               FileManager.default.fileExists(atPath: fileURL.path) {
                updateState = .downloaded(release, fileURL: fileURL)
            } else {
                updateState = .available(release)
            }
            persistState()

        case .upToDate(_, _, let newETag):
            preferences.lastUpdateCheckAt = now
            preferences.lastUpdateETag = newETag
            if userInitiated {
                updateState = .upToDate(checkedAt: now)
            } else {
                switch updateState {
                case .available, .error, .downloadFailed:
                    updateState = .idle
                default:
                    break
                }
            }
            persistState()

        case .notModified(let newETag):
            preferences.lastUpdateCheckAt = now
            if let newETag { preferences.lastUpdateETag = newETag }
            if userInitiated {
                updateState = .upToDate(checkedAt: now)
            }
            persistState()

        case .unsupportedOS(let release, let requiredOS, _):
            preferences.lastUpdateCheckAt = now
            // Clear ETag so upgrading macOS later immediately re-evaluates compatibility.
            preferences.lastUpdateETag = nil
            if userInitiated {
                updateState = .unsupportedOS(release, requiredOS: requiredOS.description)
            }
            persistState()

        case .failed(let message):
            if userInitiated {
                updateState = .error(message)
            }
        }
    }

    func downloadAndOpenUpdate(_ release: UpdateReleaseInfo) async {
        guard !updateState.isBusy else { return }
        let sessionIsDemo = isDemoMode

        #if CREDITBAR_DEMO
        if isDemoMode {
            statusBannerMessage = "Demo mode: live DMG download is disabled."
            return
        }
        #endif

        // Never download or auto-open a DMG without a valid published SHA-256 checksum.
        guard release.hasChecksum else {
            updateState = .downloadFailed(release, message: UpdateDownloadError.missingChecksum.localizedDescription)
            return
        }

        // If the release URL is a webpage (not a direct .dmg download), open it in the browser cleanly.
        guard release.downloadURL.pathExtension.lowercased() == "dmg" else {
            NSWorkspace.shared.open(release.downloadURL)
            return
        }

        updateState = .downloading(release)
        do {
            let fileURL = try await updateChecker.downloadAndVerifyUpdate(release, destinationDirectory: nil)
            guard sessionIsDemo == isDemoMode else { return }
            switch UpdateChecker.verifyBeforeOpening(fileURL: fileURL, release: release) {
            case .success(let verifiedURL):
                updateState = .downloaded(release, fileURL: verifiedURL)
                NSWorkspace.shared.open(verifiedURL)
            case .failure(let error):
                updateState = .downloadFailed(release, message: error.localizedDescription)
            }
        } catch {
            guard sessionIsDemo == isDemoMode else { return }
            updateState = .downloadFailed(release, message: error.localizedDescription)
        }
    }

    func openDownloadedUpdate(_ fileURL: URL) {
        guard case .downloaded(let release, _) = updateState else {
            statusBannerMessage = UpdateDownloadError.fileMissing.localizedDescription
            return
        }
        switch UpdateChecker.verifyBeforeOpening(fileURL: fileURL, release: release) {
        case .success(let verifiedURL):
            NSWorkspace.shared.open(verifiedURL)
        case .failure(let error):
            updateState = .downloadFailed(release, message: error.localizedDescription)
            statusBannerMessage = error.localizedDescription
        }
    }

    func revealDownloadedUpdate(_ fileURL: URL) {
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: fileURL.path, isDirectory: &isDir), !isDir.boolValue else {
            if case .downloaded(let release, _) = updateState {
                updateState = .available(release)
            }
            statusBannerMessage = UpdateDownloadError.fileMissing.localizedDescription
            return
        }
        NSWorkspace.shared.activateFileViewerSelecting([fileURL])
    }

    func skipUpdateVersion(_ version: String) {
        preferences.skippedUpdateVersion = version
        dismissedUpdateBannerVersion = version
        persistState()
    }

    func clearSkippedUpdateVersion() {
        preferences.skippedUpdateVersion = nil
        dismissedUpdateBannerVersion = nil
        persistState()
    }

    func dismissUpdateBannerForSession(_ version: String) {
        dismissedUpdateBannerVersion = version
    }
}
