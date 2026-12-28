import AppKit
import SwiftUI
import Charts
import UniformTypeIdentifiers
import CreditBarCore

enum DashboardSortOrder: String, CaseIterable, Identifiable {
    case manual
    case lowestRemaining
    case highestRemaining
    case soonestReset
    case nameAZ

    var id: String { rawValue }

    var label: String {
        switch self {
        case .manual: return "Default (Pinned)"
        case .lowestRemaining: return "Lowest Remaining"
        case .highestRemaining: return "Highest Remaining"
        case .soonestReset: return "Soonest Reset"
        case .nameAZ: return "Name (A–Z)"
        }
    }
}

struct DashboardWindowView: View {
    @Environment(CreditBarStore.self) private var store
    @Environment(\.openWindow) private var openWindow

    @State private var sortOrder: DashboardSortOrder = .manual
    @State private var showingImportPresets = false
    @State private var showingExportPresets = false
    @State private var showingExportCSV = false
    @State private var importExportAlertTitle = "Presets"
    @State private var importExportAlert: String?
    @State private var pendingDeleteAccount: TrackedAccount?
    @State private var hoveredPortfolioPoint: DailyTotalPoint?
    @State private var hoveredTelemetryCell: Int? = nil

    private var selectionBinding: Binding<DashboardDestination?> {
        Binding(
            get: { store.dashboardSelection },
            set: { newValue in
                store.dashboardSelection = newValue ?? .overview
            }
        )
    }

    private var activeDetailAccount: TrackedAccount? {
        guard case .account(let id) = store.dashboardSelection else { return nil }
        return store.accounts.first(where: { $0.id == id })
    }

    private var windowTitle: String {
        if store.accounts.isEmpty {
            return "CreditBar"
        }
        if let account = activeDetailAccount {
            return account.displayName
        }
        return "Overview"
    }

    private var windowSubtitle: String {
        guard !store.accounts.isEmpty else { return "" }
        if let account = activeDetailAccount, let snap = store.snapshots[account.id] {
            return "Synced \(BalanceFormatter.relativeTime(from: snap.fetchedAt))"
        }
        if let synced = store.lastSyncDate {
            return "Updated \(BalanceFormatter.relativeTime(from: synced))"
        }
        return ""
    }

    var body: some View {
        Group {
            if store.accounts.isEmpty {
                emptyOnboardingView
            } else {
                NavigationSplitView {
                    sidebarContent
                        .navigationSplitViewColumnWidth(min: 214, ideal: 238, max: 270)
                } detail: {
                    detailPane
                }
            }
        }
        .frame(minWidth: 840, minHeight: 540)
        .navigationTitle(windowTitle)
        .navigationSubtitle(windowSubtitle)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                if !store.accounts.isEmpty && activeDetailAccount == nil && store.accounts.count > 1 {
                    Menu {
                        ForEach(DashboardSortOrder.allCases) { option in
                            Button {
                                sortOrder = option
                            } label: {
                                if sortOrder == option {
                                    Label(option.label, systemImage: "checkmark")
                                } else {
                                    Text(option.label)
                                }
                            }
                        }
                    } label: {
                        Label(
                            "Sort",
                            systemImage: sortOrder == .manual ? "arrow.up.arrow.down" : "line.3.horizontal.decrease.circle.fill"
                        )
                    }
                    .help("Sort overview (\(sortOrder.label))")
                }

                if !store.accounts.isEmpty {
                    Button {
                        Task { await store.refreshAll() }
                    } label: {
                        Label("Refresh All", systemImage: "arrow.clockwise")
                            .refreshSymbolRotation(isActive: store.isRefreshingAll)
                    }
                    .disabled(store.isRefreshingAll || !store.hasEnabledAccounts)
                    .help("Refresh all enabled providers (⌘R)")
                }

                Button {
                    openAddProvider(defaultDraftForCurrentSelection())
                } label: {
                    Label("Add Provider", systemImage: "plus")
                }
                .help("Add subscription or API credit provider (⌘N)")

                Menu {
                    Button {
                        showingExportCSV = true
                    } label: {
                        Label("Export Balance History CSV…", systemImage: "tablecells")
                    }
                    .disabled(store.apiCreditAccounts.isEmpty)

                    Divider()

                    Button {
                        showingImportPresets = true
                    } label: {
                        Label("Import Presets JSON…", systemImage: "square.and.arrow.down")
                    }
                    Button {
                        showingExportPresets = true
                    } label: {
                        Label("Export Presets JSON…", systemImage: "square.and.arrow.up")
                    }

                    Divider()

                    Button {
                        WindowLauncher.openSettings(using: openWindow)
                    } label: {
                        Label("Settings…", systemImage: "gearshape")
                    }

                    Button {
                        store.selectedSettingsTab = .general
                        WindowLauncher.openSettings(using: openWindow)
                        Task { await store.checkForUpdates(userInitiated: true) }
                    } label: {
                        Label("Check for Updates…", systemImage: "arrow.down.circle")
                    }
                    .disabled(store.updateState.isBusy)

                    #if CREDITBAR_DEMO
                    Divider()
                    if store.isDemoMode {
                        Button {
                            store.resetDemoMode()
                        } label: {
                            Label("Reset Demo Data", systemImage: "arrow.counterclockwise")
                        }
                        Button {
                            store.exitDemoMode()
                        } label: {
                            Label("Exit Demo Mode", systemImage: "xmark.circle")
                        }
                    } else {
                        Button {
                            store.enterDemoMode()
                        } label: {
                            Label("Enter Demo Mode", systemImage: "flask")
                        }
                    }
                    #endif
                } label: {
                    Label("More", systemImage: "ellipsis.circle")
                }
                .help("More actions")
            }
        }
        .fileImporter(
            isPresented: $showingImportPresets,
            allowedContentTypes: [.json],
            allowsMultipleSelection: false
        ) { result in
            handlePresetImport(result)
        }
        .fileExporter(
            isPresented: $showingExportPresets,
            document: PresetJSONDocument(data: (try? store.exportPresetsData()) ?? Data()),
            contentType: .json,
            defaultFilename: "creditbar-presets"
        ) { result in
            if case .failure(let error) = result {
                importExportAlertTitle = "Preset Export"
                importExportAlert = "Export failed: \(error.localizedDescription)"
            }
        }
        .fileExporter(
            isPresented: $showingExportCSV,
            document: UsageCSVDocument(data: store.exportHistoryCSVData()),
            contentType: .commaSeparatedText,
            defaultFilename: "creditbar-balance-history"
        ) { result in
            switch result {
            case .success:
                store.statusBannerMessage = "Exported balance history CSV."
            case .failure(let error):
                importExportAlertTitle = "CSV Export"
                importExportAlert = "CSV export failed: \(error.localizedDescription)"
            }
        }
        .alert(importExportAlertTitle, isPresented: Binding(
            get: { importExportAlert != nil },
            set: { if !$0 { importExportAlert = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(importExportAlert ?? "")
        }
        .alert(
            "Remove \(pendingDeleteAccount?.displayName ?? "Provider")?",
            isPresented: Binding(
                get: { pendingDeleteAccount != nil },
                set: { if !$0 { pendingDeleteAccount = nil } }
            ),
            presenting: pendingDeleteAccount
        ) { account in
            Button("Remove Provider", role: .destructive) {
                store.deleteAccount(id: account.id)
                pendingDeleteAccount = nil
            }
            Button("Cancel", role: .cancel) {
                pendingDeleteAccount = nil
            }
        } message: { account in
            Text("This removes \(account.displayName), its balance history, and its stored credentials from CreditBar.")
        }
        .onAppear {
            store.scanLocalSubscriptions()
        }
    }

    // MARK: - Master Sidebar (Overview + Direct Provider List)

    private var sidebarContent: some View {
        List(selection: selectionBinding) {
            HStack(spacing: 8) {
                Label("Overview", systemImage: "square.grid.2x2")
                    .font(.body.weight(.medium))
                Spacer()
                if store.attentionCount > 0 {
                    Text("\(store.attentionCount)")
                        .font(.caption2.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(CreditBarTheme.warning)
                        .padding(.horizontal, 5.5)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(CreditBarTheme.warning.opacity(0.14)))
                }
            }
            .tag(DashboardDestination.overview)
            .help("Overview (⌘0)")

            if !store.subscriptionAccounts.isEmpty {
                Section("Subscriptions") {
                    ForEach(store.subscriptionAccounts) { account in
                        sidebarProviderRow(account)
                            .tag(DashboardDestination.account(account.id))
                            .contextMenu { providerContextMenu(for: account) }
                    }
                }
            }

            if !store.apiCreditAccounts.isEmpty {
                Section("API Credits") {
                    ForEach(store.apiCreditAccounts) { account in
                        sidebarProviderRow(account)
                            .tag(DashboardDestination.account(account.id))
                            .contextMenu { providerContextMenu(for: account) }
                    }
                }
            }
        }
        .listStyle(.sidebar)
    }

    private func sidebarProviderRow(_ account: TrackedAccount) -> some View {
        let snapshot = store.snapshots[account.id]
        return HStack(spacing: 8) {
            ProviderMarkView(
                account: account,
                size: 14.5,
                inset: 0.04,
                tint: account.isEnabled ? CreditBarTheme.iconInk : .secondary
            )
            .frame(width: 17, height: 17)
            .opacity(account.isEnabled ? 1.0 : 0.55)

            Text(account.displayName)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(account.isEnabled ? .primary : .secondary)
                .lineLimit(1)

            Spacer(minLength: 4)

            if !account.isEnabled {
                Text("Hidden")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.tertiary)
            } else if store.refreshingAccountIDs.contains(account.id) {
                ProgressView()
                    .controlSize(.mini)
            } else {
                HStack(spacing: 4) {
                    if let status = snapshot?.status, status != .ok {
                        StatusDot(status: status, size: 5.5)
                    }
                    if let metric = sidebarCompactMetric(for: account, snapshot: snapshot) {
                        Text(metric)
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                            .lineLimit(1)
                    }
                }
            }
        }
        .padding(.vertical, 1.5)
    }

    private func sidebarCompactMetric(for account: TrackedAccount, snapshot: BalanceSnapshot?) -> String? {
        guard let snapshot else { return nil }
        if account.isSubscription {
            let visible = account.visibleQuotaWindows(from: snapshot.quotaWindows)
            guard let tightest = visible.min(by: { $0.remainingPercent < $1.remainingPercent }) else {
                return snapshot.isError ? "Err" : nil
            }
            return BalanceFormatter.formatPercent(tightest.displayedPercent(style: store.preferences.quotaMetricStyle))
        }
        if let remaining = snapshot.remaining {
            return BalanceFormatter.format(remaining, currency: snapshot.currency, compact: true)
        }
        return snapshot.isError ? "Err" : nil
    }

    @ViewBuilder
    private func providerContextMenu(for account: TrackedAccount) -> some View {
        let docsURL = account.isSubscription
            ? account.subscriptionProvider?.docsURL
            : store.allPresets.first(where: { $0.id == account.presetID })?.docsURL

        Button("Refresh Now") {
            Task { await store.refreshAccount(id: account.id) }
        }
        Button(account.isSubscription ? "Edit Auth…" : "Edit Key & Endpoint…") {
            openEditProvider(account)
        }
        Button(account.isPinnedToMenuBar ? "Unpin from Menu Bar" : "Pin to Menu Bar") {
            store.togglePin(for: account.id)
        }
        Button(account.isEnabled ? "Hide from Popover & Widgets" : "Show in Popover & Widgets") {
            store.toggleEnabled(for: account.id)
        }
        if let docsURL, let url = URL(string: docsURL) {
            Divider()
            Button(account.isSubscription ? "Open Usage & Plan…" : "Open Top-Up / Docs…") {
                NSWorkspace.shared.open(url)
            }
        }
        Divider()
        Button("Remove…", role: .destructive) {
            pendingDeleteAccount = account
        }
    }

    // MARK: - Detail Pane (Overview OR Full-Width Provider Deep-Dive)

    private var detailPane: some View {
        TimelineView(.periodic(from: .now, by: 60)) { _ in
            VStack(spacing: 0) {
                globalBanners

                if let selected = activeDetailAccount {
                    AccountDetailPanel(
                        account: selected,
                        onEdit: { openEditProvider(selected) },
                        onRequestDelete: { pendingDeleteAccount = selected }
                    )
                    .id(selected.id)
                } else {
                    overviewCanvas
                }
            }
            .background(Color(nsColor: .windowBackgroundColor))
        }
    }

    @ViewBuilder
    private var globalBanners: some View {
        #if CREDITBAR_DEMO
        if store.isDemoMode {
            DemoModeBanner(compact: false)
        }
        #endif
        if store.needsKeychainUnlock {
            let firstLocked = store.accounts.first { store.keychainLockedAccountIDs.contains($0.id) }
            KeychainApprovalBanner(
                lockedNames: store.keychainLockedAccountNames,
                compact: false,
                isUnlocking: store.isUnlockingKeychain,
                onUnlock: {
                    Task { await store.unlockKeychainAndRefresh() }
                },
                onEditFirst: firstLocked.map { account in
                    { openEditProvider(account) }
                }
            )
        }
        if let update = store.visibleAvailableUpdate {
            let isDownloading: Bool = {
                if case .downloading = store.updateState { return true }
                return false
            }()
            let downloadedURL: URL? = {
                if case .downloaded(_, let url) = store.updateState { return url }
                return nil
            }()
            UpdateAvailableBanner(
                release: update,
                compact: false,
                isDownloading: isDownloading,
                downloadedFileURL: downloadedURL,
                errorMessage: store.updateState.errorMessage,
                onPrimaryAction: {
                    if let downloadedURL {
                        store.openDownloadedUpdate(downloadedURL)
                    } else if !update.hasChecksum, let pageURL = update.releasePageURL {
                        NSWorkspace.shared.open(pageURL)
                    } else {
                        Task { await store.downloadAndOpenUpdate(update) }
                    }
                },
                onOpenNotes: update.releasePageURL.map { url in
                    { NSWorkspace.shared.open(url) }
                },
                onSkip: {
                    store.skipUpdateVersion(update.version)
                },
                onDismiss: {
                    store.dismissUpdateBannerForSession(update.version)
                }
            )
        }
        if let message = store.statusBannerMessage, !message.isEmpty {
            statusBannerStrip(message)
        }
    }

    private func statusBannerStrip(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "info.circle.fill")
                .font(.caption)
                .foregroundStyle(Color.accentColor)
            Text(message)
                .font(.caption)
                .foregroundStyle(.primary)
                .lineLimit(1)
            Spacer(minLength: 8)
            Button {
                store.dismissStatusBanner()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Dismiss")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Color.accentColor.opacity(0.08))
        .overlay(alignment: .bottom) {
            Divider()
        }
    }

    // MARK: - Overview Canvas (Spacious, Single Aligned Layout)

    private var overviewCanvas: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                telemetryStrip

                if !store.hasEnabledAccounts {
                    allHiddenNoticeStrip
                }

                if !store.isDemoMode && !store.visibleUnconnectedDetectedSubscriptions.isEmpty {
                    detectedSubscriptionsStrip
                }

                if !orderedSubscriptions.isEmpty {
                    subscriptionsTableSection
                }

                if !orderedAPIAccounts.isEmpty {
                    apiCreditsTableSection
                }

                if portfolioTrendPoints.count >= 2 {
                    portfolioTrendCard
                }
            }
            .padding(22)
            .frame(maxWidth: 960, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .top)
            .suppressAppKitScrollBars()
        }
        .cleanScrollIndicators()
        .clipped()
    }

    private var allHiddenNoticeStrip: some View {
        HStack(spacing: 12) {
            Image(systemName: "eye.slash")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 1) {
                Text("All providers are hidden from Popover & Widgets")
                    .font(.caption.weight(.semibold))
                Text("Re-enable providers to resume auto-refresh and Menu Bar display.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Button("Show All") {
                store.enableAllAccounts()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .hairlineSurface(cornerRadius: 10)
    }

    // MARK: - Single-Row Executive Telemetry Strip

    private var totalMTDSpendUSD: (currency: String, total: Double, count: Int)? {
        let trackers = store.enabledAPICreditAccounts.filter(\.isAdminCostTracker)
        guard !trackers.isEmpty, let primary = store.monthlySpendByCurrency.first else { return nil }
        let syncedCount = trackers.filter { store.snapshots[$0.id] != nil }.count
        guard syncedCount > 0 else { return nil }
        return (primary.currency, primary.total, syncedCount)
    }

    private var telemetryStrip: some View {
        let primaryTotal = store.totalsByCurrency.first
        let secondaryTotals = Array(store.totalsByCurrency.dropFirst())
        let primaryBurn = primaryTotal.flatMap { total in
            store.totalDailyBurnByCurrency.first(where: { $0.currency == total.currency })
        }
        let budgetRemaining = store.budgetRemainingByCurrency.first
        let mtdSpend = totalMTDSpendUSD
        let prepaidWalletCount = store.enabledAPICreditAccounts.filter { !$0.isAdminCostTracker }.count
        let nextReset = store.nextSubscriptionReset
        let alerts = store.attentionCount
        let activeCount = store.accounts.filter(\.isEnabled).count
        let cell1Interactive = primaryTotal != nil || mtdSpend != nil || store.tightestSubscription != nil

        return HStack(spacing: 0) {
            // Cell 1: Prepaid API Balance + Burn OR MTD Spend OR Tightest Quota
            Button {
                if let urgentAPI = MenuBarAccountSelector.mostUrgentAccount(
                    accounts: store.apiCreditAccounts,
                    snapshots: store.snapshots
                ) {
                    store.dashboardSelection = .account(urgentAPI.id)
                } else if let tight = store.tightestSubscription {
                    store.dashboardSelection = .account(tight.account.id)
                }
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    if let primaryTotal {
                        Text("Prepaid API Total")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.secondary)
                        HStack(alignment: .firstTextBaseline, spacing: 5) {
                            Text(BalanceFormatter.format(primaryTotal.total, currency: primaryTotal.currency))
                                .font(.system(size: 18, weight: .semibold))
                                .monospacedDigit()
                            Text(primaryTotal.currency)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        HStack(spacing: 5) {
                            if let burn = primaryBurn {
                                Text("-\(BalanceFormatter.format(burn.dailyRate, currency: burn.currency, compact: true))/day")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            } else {
                                Text("\(prepaidWalletCount) prepaid wallet\(prepaidWalletCount == 1 ? "" : "s")")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            if let budget = budgetRemaining {
                                Text("· Budget \(BalanceFormatter.format(budget.total, currency: budget.currency, compact: true))")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            } else if let mtd = mtdSpend {
                                Text("· MTD \(BalanceFormatter.format(mtd.total, currency: mtd.currency, compact: true))")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }
                            ForEach(secondaryTotals.prefix(1), id: \.currency) { extra in
                                Text("· \(BalanceFormatter.format(extra.total, currency: extra.currency, compact: true))")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }
                        }
                        .lineLimit(1)
                    } else if let mtdSpend {
                        Text("Month-to-Date Spend")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.secondary)
                        HStack(alignment: .firstTextBaseline, spacing: 5) {
                            Text(BalanceFormatter.format(mtdSpend.total, currency: mtdSpend.currency))
                                .font(.system(size: 18, weight: .semibold))
                                .monospacedDigit()
                            Text(mtdSpend.currency)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Text("\(mtdSpend.count) admin cost tracker\(mtdSpend.count == 1 ? "" : "s")")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    } else if let tight = store.tightestSubscription {
                        Text("Tightest Quota")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.secondary)
                        HStack(alignment: .firstTextBaseline, spacing: 5) {
                            Text(BalanceFormatter.formatPercent(tight.window.displayedPercent(style: store.preferences.quotaMetricStyle)))
                                .font(.system(size: 18, weight: .semibold))
                                .monospacedDigit()
                            Text(store.preferences.quotaMetricStyle.shortSuffix)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Text("\(tight.account.displayName) · \(tight.window.displayTitle)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    } else {
                        Text("Active Providers")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.secondary)
                        Text("\(activeCount)")
                            .font(.system(size: 18, weight: .semibold))
                            .monospacedDigit()
                        Text("Refresh to load live telemetry")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(hoveredTelemetryCell == 1 && cell1Interactive ? Color.primary.opacity(0.035) : Color.clear)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!cell1Interactive)
            .onHover { hoveredTelemetryCell = $0 ? 1 : (hoveredTelemetryCell == 1 ? nil : hoveredTelemetryCell) }
            .help(cell1Interactive ? "Jump to most urgent provider" : "")

            Divider()
                .padding(.vertical, 10)

            // Cell 2: Soonest Upcoming Quota Reset
            Button {
                if let nextReset {
                    store.dashboardSelection = .account(nextReset.account.id)
                }
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Next Quota Reset")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                    if let nextReset,
                       store.preferences.showResetCountdown,
                       let countdown = BalanceFormatter.compactResetCountdown(until: nextReset.resetsAt) {
                        HStack(alignment: .firstTextBaseline, spacing: 5) {
                            Text(countdown)
                                .font(.system(size: 18, weight: .semibold))
                                .monospacedDigit()
                            if let clock = BalanceFormatter.exactResetTime(nextReset.resetsAt) {
                                Text(clock)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }
                        }
                        .lineLimit(1)
                        Text("\(nextReset.account.displayName) · \(nextReset.window.displayTitle)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    } else if let nextReset,
                              let clock = BalanceFormatter.exactResetTime(nextReset.resetsAt) {
                        Text(clock)
                            .font(.system(size: 18, weight: .semibold))
                            .monospacedDigit()
                            .lineLimit(1)
                        Text("\(nextReset.account.displayName) · \(nextReset.window.displayTitle)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    } else {
                        Text("—")
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Text(store.enabledSubscriptionAccounts.isEmpty ? "No active subscriptions" : "No reset schedule")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(hoveredTelemetryCell == 2 && nextReset != nil ? Color.primary.opacity(0.035) : Color.clear)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(nextReset == nil)
            .onHover { hoveredTelemetryCell = $0 ? 2 : (hoveredTelemetryCell == 2 ? nil : hoveredTelemetryCell) }
            .help(nextReset.map { "Inspect \($0.account.displayName)" } ?? "")

            Divider()
                .padding(.vertical, 10)

            // Cell 3: Health & Attention
            Button {
                if alerts > 0, let urgent = MenuBarAccountSelector.mostUrgentAccount(
                    accounts: store.sortedAccounts,
                    snapshots: store.snapshots
                ) {
                    store.dashboardSelection = .account(urgent.id)
                }
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Health")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                    if alerts > 0 {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(CreditBarTheme.warning)
                                .frame(width: 7, height: 7)
                            Text("\(alerts) alert\(alerts == 1 ? "" : "s")")
                                .font(.system(size: 18, weight: .semibold))
                                .monospacedDigit()
                        }
                        if let urgent = MenuBarAccountSelector.mostUrgentAccount(
                            accounts: store.sortedAccounts,
                            snapshots: store.snapshots
                        ) {
                            Text("Check \(urgent.displayName)")
                                .font(.caption2)
                                .foregroundStyle(CreditBarTheme.warning)
                                .lineLimit(1)
                        }
                    } else {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(CreditBarTheme.healthy)
                                .frame(width: 7, height: 7)
                            Text("All healthy")
                                .font(.system(size: 18, weight: .semibold))
                        }
                        Text("\(activeCount) active · \(store.accounts.filter(\.isPinnedToMenuBar).count) pinned")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(hoveredTelemetryCell == 3 && alerts > 0 ? Color.primary.opacity(0.035) : Color.clear)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(alerts == 0)
            .onHover { hoveredTelemetryCell = $0 ? 3 : (hoveredTelemetryCell == 3 ? nil : hoveredTelemetryCell) }
            .help(alerts > 0 ? "Jump to provider needing attention" : "")
        }
        .hairlineSurface(cornerRadius: 10)
    }

    // MARK: - Detected Local Subscriptions Strip

    private var detectedSubscriptionsStrip: some View {
        HStack(spacing: 12) {
            Image(systemName: "sparkles")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 1) {
                Text("Detected on this Mac")
                    .font(.caption.weight(.semibold))
                Text("Connect signed-in local apps in one click.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(store.visibleUnconnectedDetectedSubscriptions) { detected in
                        Button {
                            store.connectDetectedSubscription(detected)
                        } label: {
                            HStack(spacing: 5) {
                                ProviderMarkView(
                                    presetID: detected.provider.presetID,
                                    iconName: detected.provider.iconName,
                                    fallbackSymbol: detected.provider.iconSymbol,
                                    size: 12,
                                    inset: 0.04,
                                    tint: CreditBarTheme.iconInk
                                )
                                Text("Connect \(detected.provider.compactName)")
                                    .font(.caption.weight(.medium))
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
            }

            Button {
                for detected in store.visibleUnconnectedDetectedSubscriptions {
                    store.dismissDetectedSubscription(detected.provider)
                }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.tertiary)
                    .frame(width: 20, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Dismiss detected local apps banner")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .hairlineSurface(cornerRadius: 10)
    }

    // MARK: - Unified Subscriptions Table

    private var subscriptionsTableSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("Subscriptions")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text("· \(orderedSubscriptions.count)")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .monospacedDigit()
                Spacer()
            }

            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    Text("Provider")
                        .frame(width: 196, alignment: .leading)
                    Text("Quota Windows")
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text("Next Reset")
                        .frame(width: 112, alignment: .trailing)
                    Spacer()
                        .frame(width: 12)
                }
                .font(.caption2.weight(.medium))
                .foregroundStyle(.tertiary)
                .padding(.horizontal, 14)
                .padding(.vertical, 7)

                Divider()

                ForEach(Array(orderedSubscriptions.enumerated()), id: \.element.id) { index, account in
                    OverviewSubscriptionRow(
                        account: account,
                        snapshot: store.snapshots[account.id],
                        preferences: store.preferences,
                        isRefreshing: store.refreshingAccountIDs.contains(account.id),
                        onSelect: { store.dashboardSelection = .account(account.id) },
                        onEdit: { openEditProvider(account) }
                    )
                    .contextMenu { providerContextMenu(for: account) }

                    if index < orderedSubscriptions.count - 1 {
                        Divider().padding(.leading, 48)
                    }
                }
            }
            .hairlineSurface(cornerRadius: 10)
        }
    }

    // MARK: - Unified API Credits Table

    private var apiCreditsTableSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("API Credits")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text("· \(orderedAPIAccounts.count)")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .monospacedDigit()
                Spacer()
            }

            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    Text("Provider")
                        .frame(minWidth: 160, maxWidth: .infinity, alignment: .leading)
                    Text("Budget / Cap")
                        .frame(width: 140, alignment: .leading)
                    Text("7d Pace")
                        .frame(width: 120, alignment: .trailing)
                    Text("Balance / MTD")
                        .frame(width: 98, alignment: .trailing)
                    Spacer()
                        .frame(width: 12)
                }
                .font(.caption2.weight(.medium))
                .foregroundStyle(.tertiary)
                .padding(.horizontal, 14)
                .padding(.vertical, 7)

                Divider()

                ForEach(Array(orderedAPIAccounts.enumerated()), id: \.element.id) { index, account in
                    let docsURL = store.allPresets.first(where: { $0.id == account.presetID })?.docsURL
                    OverviewAPICreditRow(
                        account: account,
                        snapshot: store.snapshots[account.id],
                        preferences: store.preferences,
                        burnRate: store.dailyBurnRate(for: account.id),
                        daysRemaining: store.estimatedDaysRemaining(for: account.id),
                        isRefreshing: store.refreshingAccountIDs.contains(account.id),
                        docsURL: docsURL,
                        onSelect: { store.dashboardSelection = .account(account.id) },
                        onEdit: { openEditProvider(account) }
                    )
                    .contextMenu { providerContextMenu(for: account) }

                    if index < orderedAPIAccounts.count - 1 {
                        Divider().padding(.leading, 48)
                    }
                }
            }
            .hairlineSurface(cornerRadius: 10)
        }
    }

    // MARK: - Portfolio Balance Trend (Carry-Forward, Primary Currency)

    private var primaryPortfolioCurrency: String {
        store.totalsByCurrency.first?.currency ?? "USD"
    }

    private var portfolioTrendCard: some View {
        let currency = primaryPortfolioCurrency
        let points = portfolioTrendPoints
        let firstVal = points.first?.total
        let lastVal = points.last?.total
        let delta: Double? = (firstVal != nil && lastVal != nil) ? (lastVal! - firstVal!) : nil

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                if let hovered = hoveredPortfolioPoint {
                    Text("\(Self.portfolioDayFormatter.string(from: hovered.day)) · \(BalanceFormatter.format(hovered.total, currency: currency))")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .monospacedDigit()
                } else {
                    Text("Prepaid Balance Trend (7D · \(currency))")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if hoveredPortfolioPoint == nil, let delta, abs(delta) >= 0.01 {
                    let sign = delta >= 0 ? "+" : "-"
                    Text("\(sign)\(BalanceFormatter.format(abs(delta), currency: currency)) over 7d")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(delta < 0 ? .secondary : CreditBarTheme.healthy)
                        .monospacedDigit()
                }
            }

            Chart {
                ForEach(points, id: \.day) { item in
                    AreaMark(
                        x: .value("Day", item.day),
                        y: .value("Total", item.total)
                    )
                    .foregroundStyle(
                        LinearGradient(
                            colors: [Color.accentColor.opacity(0.16), Color.accentColor.opacity(0.0)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .interpolationMethod(.monotone)

                    LineMark(
                        x: .value("Day", item.day),
                        y: .value("Total", item.total)
                    )
                    .foregroundStyle(Color.accentColor)
                    .lineStyle(StrokeStyle(lineWidth: 1.75))
                    .interpolationMethod(.monotone)
                }

                if let hovered = hoveredPortfolioPoint {
                    RuleMark(x: .value("Selected", hovered.day))
                        .foregroundStyle(Color.primary.opacity(0.25))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    PointMark(
                        x: .value("Selected", hovered.day),
                        y: .value("Total", hovered.total)
                    )
                    .symbolSize(40)
                    .foregroundStyle(Color.accentColor)
                }
            }
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 5)) { _ in
                    AxisGridLine()
                    AxisValueLabel(format: .dateTime.day().month(.abbreviated))
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { value in
                    AxisGridLine()
                    AxisValueLabel {
                        if let amount = value.as(Double.self) {
                            Text(BalanceFormatter.format(amount, currency: currency, compact: true))
                                .font(.caption2)
                                .monospacedDigit()
                        }
                    }
                }
            }
            .chartOverlay { proxy in
                GeometryReader { geo in
                    Rectangle()
                        .fill(.clear)
                        .contentShape(Rectangle())
                        .onContinuousHover { phase in
                            switch phase {
                            case .active(let location):
                                guard let plotFrame = proxy.plotFrame else { return }
                                let origin = geo[plotFrame].origin
                                let xPos = location.x - origin.x
                                guard xPos >= 0, xPos <= geo[plotFrame].width,
                                      let date: Date = proxy.value(atX: xPos) else {
                                    hoveredPortfolioPoint = nil
                                    return
                                }
                                hoveredPortfolioPoint = points.min {
                                    abs($0.day.timeIntervalSince(date)) < abs($1.day.timeIntervalSince(date))
                                }
                            case .ended:
                                hoveredPortfolioPoint = nil
                            }
                        }
                }
            }
            .frame(height: 112)
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .hairlineSurface(cornerRadius: 10)
        }
    }

    private static let portfolioDayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "MMM d"
        return f
    }()

    // MARK: - Empty Onboarding View (No Empty Sidebar)

    private var emptyOnboardingView: some View {
        VStack(spacing: 22) {
            Image(systemName: "creditcard")
                .font(.system(size: 32, weight: .light))
                .foregroundStyle(.secondary)

            VStack(spacing: 6) {
                Text("Track AI Subscriptions & API Credits")
                    .font(.title2.weight(.semibold))
                Text("Connect ChatGPT, Claude, Antigravity, Cursor, Copilot, Gemini, Grok, and 8 more AI subscriptions alongside prepaid APIs.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 480)
            }

            if !store.detectedLocalSubscriptions.isEmpty {
                VStack(spacing: 8) {
                    Text("Detected on this Mac")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: 145, maximum: 200), spacing: 8)],
                        spacing: 8
                    ) {
                        ForEach(store.detectedLocalSubscriptions) { detected in
                            Button {
                                store.connectDetectedSubscription(detected)
                            } label: {
                                HStack(spacing: 6) {
                                    ProviderMarkView(
                                        presetID: detected.provider.presetID,
                                        iconName: detected.provider.iconName,
                                        fallbackSymbol: detected.provider.iconSymbol,
                                        size: 13,
                                        inset: 0.04,
                                        tint: CreditBarTheme.iconInk
                                    )
                                    Text("Connect \(detected.provider.displayName)")
                                        .font(.caption.weight(.medium))
                                        .lineLimit(1)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                    .frame(maxWidth: 480)

                    if store.detectedLocalSubscriptions.count > 1 {
                        AccentLinkButton("Connect all detected (\(store.detectedLocalSubscriptions.count))") {
                            store.connectAllDetectedSubscriptions()
                        }
                    }
                }
            }

            VStack(spacing: 10) {
                HStack(spacing: 8) {
                    quickStartSubscriptionChip(.chatgpt)
                    quickStartSubscriptionChip(.claude)
                    quickStartSubscriptionChip(.antigravity)
                    quickStartSubscriptionChip(.cursor)
                    quickStartSubscriptionChip(.copilot)
                }

                HStack(spacing: 8) {
                    quickStartAPIChip("OpenUncensored", presetID: "openuncensored")
                    quickStartAPIChip("OpenRouter", presetID: "openrouter-credits")
                    quickStartAPIChip("OpenAI API", presetID: "openai-admin-costs")
                    quickStartAPIChip("Claude API", presetID: "anthropic-admin-costs")
                    quickStartAPIChip("DeepSeek", presetID: "deepseek")
                }
            }

            HStack(spacing: 10) {
                Button {
                    openAddProvider(NewAccountDraftRequest(kind: .subscription))
                } label: {
                    Label("Add Provider", systemImage: "plus")
                }
                .buttonStyle(.borderedProminent)

                #if CREDITBAR_DEMO
                Button("Try Demo Mode") {
                    store.enterDemoMode()
                }
                .buttonStyle(.bordered)
                #endif
            }
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(32)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func quickStartSubscriptionChip(_ provider: SubscriptionProvider) -> some View {
        Button {
            openAddProvider(NewAccountDraftRequest(kind: .subscription, subscriptionProvider: provider))
        } label: {
            HStack(spacing: 6) {
                ProviderMarkView(
                    presetID: provider.presetID,
                    iconName: provider.iconName,
                    fallbackSymbol: provider.iconSymbol,
                    size: 13,
                    inset: 0.04,
                    tint: CreditBarTheme.iconInk
                )
                Text(provider.displayName)
                    .font(.caption.weight(.medium))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
        }
        .buttonStyle(.bordered)
    }

    private func quickStartAPIChip(_ title: String, presetID: String) -> some View {
        Button {
            openAddProvider(NewAccountDraftRequest(kind: .apiCredit, presetID: presetID))
        } label: {
            HStack(spacing: 6) {
                ProviderMarkView(
                    presetID: presetID,
                    size: 13,
                    inset: 0.04,
                    tint: CreditBarTheme.iconInk
                )
                Text(title)
                    .font(.caption.weight(.medium))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
        }
        .buttonStyle(.bordered)
    }

    // MARK: - Helpers & Derived Data

    private func openAddProvider(_ request: NewAccountDraftRequest) {
        if store.isAddProviderWindowOpen && store.isAddProviderSigningIn {
            WindowLauncher.focusAddProviderIfOpen()
            return
        }
        store.prepareStandaloneAdd(request)
        WindowLauncher.openAddProvider(using: openWindow)
    }

    private func openEditProvider(_ account: TrackedAccount) {
        if store.isAddProviderWindowOpen && store.isAddProviderSigningIn {
            WindowLauncher.focusAddProviderIfOpen()
            return
        }
        store.prepareStandaloneEdit(account)
        WindowLauncher.openAddProvider(using: openWindow)
    }

    private func defaultDraftForCurrentSelection() -> NewAccountDraftRequest {
        if let selected = activeDetailAccount, !selected.isSubscription {
            return NewAccountDraftRequest(kind: .apiCredit, presetID: "openuncensored")
        }
        return NewAccountDraftRequest(kind: .subscription)
    }

    private var orderedSubscriptions: [TrackedAccount] {
        sortAccounts(store.subscriptionAccounts)
    }

    private var orderedAPIAccounts: [TrackedAccount] {
        sortAccounts(store.apiCreditAccounts)
    }

    private func sortAccounts(_ list: [TrackedAccount]) -> [TrackedAccount] {
        switch sortOrder {
        case .manual:
            return list
        case .nameAZ:
            return list.sorted { $0.displayName.localizedCaseInsensitiveCompare($1.displayName) == .orderedAscending }
        case .lowestRemaining:
            return list.sorted { remainingSortKey($0) < remainingSortKey($1) }
        case .highestRemaining:
            return list.sorted { remainingSortKey($0) > remainingSortKey($1) }
        case .soonestReset:
            return list.sorted { soonestResetSortKey($0) < soonestResetSortKey($1) }
        }
    }

    private func remainingSortKey(_ account: TrackedAccount) -> Double {
        guard let snap = store.snapshots[account.id] else {
            return sortOrder == .lowestRemaining ? .greatestFiniteMagnitude : -.greatestFiniteMagnitude
        }
        if account.isSubscription {
            let visible = account.visibleQuotaWindows(from: snap.quotaWindows)
            return visible.map(\.remainingPercent).min() ?? snap.lowestRemainingPercent ?? 100
        }
        return snap.remaining ?? 0
    }

    private func soonestResetSortKey(_ account: TrackedAccount) -> Date {
        let now = Date()
        if account.isSubscription, let snap = store.snapshots[account.id] {
            let visible = account.visibleQuotaWindows(from: snap.quotaWindows)
            if let earliest = visible.compactMap(\.resetsAt).filter({ $0 > now }).min() {
                return earliest
            }
        }
        if let days = store.estimatedDaysRemaining(for: account.id) {
            return now.addingTimeInterval(Double(days) * 86_400)
        }
        return Date.distantFuture
    }

    private struct DailyTotalPoint {
        let day: Date
        let total: Double
    }

    /// Computes a 7-day daily balance total for the primary currency with carry-forward
    /// per account so missed syncs on an individual day never cause artificial drops.
    private var portfolioTrendPoints: [DailyTotalPoint] {
        let calendar = Calendar.current
        let cutoff = Date().addingTimeInterval(-7 * 86_400)
        let targetCurrency = primaryPortfolioCurrency.uppercased()
        let eligibleIDs = Set(
            store.apiCreditAccounts
                .filter { $0.isEnabled && !$0.isAdminCostTracker }
                .map(\.id)
        )
        let matchingPoints = store.history
            .filter {
                eligibleIDs.contains($0.accountID)
                    && $0.currency.uppercased() == targetCurrency
                    && $0.timestamp >= cutoff
            }
            .sorted { $0.timestamp < $1.timestamp }

        guard !matchingPoints.isEmpty else { return [] }

        let byDay = Dictionary(grouping: matchingPoints) { calendar.startOfDay(for: $0.timestamp) }
        let sortedDays = byDay.keys.sorted()

        var carriedValues: [UUID: Double] = [:]
        // Seed carried values with any pre-cutoff latest reading so day 1 reflects all active wallets.
        for accountID in eligibleIDs {
            if let prior = store.history
                .filter({ $0.accountID == accountID && $0.currency.uppercased() == targetCurrency && $0.timestamp < cutoff })
                .max(by: { $0.timestamp < $1.timestamp }) {
                carriedValues[accountID] = prior.remaining
            }
        }

        return sortedDays.map { day in
            let dayPoints = byDay[day] ?? []
            for point in dayPoints {
                carriedValues[point.accountID] = point.remaining
            }
            let sum = carriedValues.values.reduce(0, +)
            return DailyTotalPoint(day: day, total: sum)
        }
    }

    private func handlePresetImport(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            do {
                let data = try Data(contentsOf: url)
                let count = try store.importPresets(from: data)
                store.statusBannerMessage = "Imported \(count) provider preset\(count == 1 ? "" : "s")."
            } catch {
                importExportAlertTitle = "Preset Import"
                importExportAlert = "Invalid preset JSON: \(error.localizedDescription)"
            }
        case .failure(let error):
            importExportAlertTitle = "Preset Import"
            importExportAlert = "Import failed: \(error.localizedDescription)"
        }
    }
}

// MARK: - Overview Aligned Subscription Row (All Visible Windows, Zero Truncation)

private struct OverviewSubscriptionRow: View {
    let account: TrackedAccount
    let snapshot: BalanceSnapshot?
    let preferences: AppPreferences
    let isRefreshing: Bool
    let onSelect: () -> Void
    let onEdit: () -> Void

    @State private var isHovered = false

    private var lowThreshold: Double? {
        account.lowBalanceThreshold
    }

    private var visibleWindows: [QuotaWindow] {
        account.visibleQuotaWindows(from: snapshot?.quotaWindows)
    }

    private var soonestReset: (window: QuotaWindow, date: Date)? {
        let now = Date()
        return visibleWindows
            .compactMap { w -> (QuotaWindow, Date)? in
                guard let d = w.resetsAt, d > now else { return nil }
                return (w, d)
            }
            .min { $0.1 < $1.1 }
    }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
                // Col 1: Provider identity
                HStack(spacing: 10) {
                    ProviderMarkView(
                        account: account,
                        size: 18,
                        inset: 0.04,
                        tint: account.isEnabled ? CreditBarTheme.iconInk : .secondary
                    )
                    .frame(width: 22, height: 22)

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            Text(account.displayName)
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(account.isEnabled ? .primary : .secondary)
                                .lineLimit(1)
                            if preferences.showPlanBadge, let plan = snapshot?.planName, !plan.isEmpty {
                                Text(plan)
                                    .font(.system(size: 9.5, weight: .medium))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(Capsule().fill(Color.primary.opacity(0.06)))
                            }
                            if account.isPinnedToMenuBar {
                                Image(systemName: "pin.fill")
                                    .font(.system(size: 8))
                                    .foregroundStyle(.secondary)
                            }
                            if !account.isEnabled {
                                Text("Hidden")
                                    .font(.system(size: 9, weight: .medium))
                                    .foregroundStyle(.tertiary)
                            }
                        }

                        HStack(spacing: 5) {
                            StatusDot(status: snapshot?.status, size: 6)
                            let subtitle: String = {
                                if snapshot?.isError == true {
                                    return snapshot?.errorMessage ?? "Sign-in needed"
                                }
                                if !preferences.showAccountEmail, let auth = account.subscriptionAuthMode?.label {
                                    return auth
                                }
                                return account.hostDisplay
                            }()
                            Text(subtitle)
                                .font(.caption2)
                                .foregroundStyle(snapshot?.isError == true ? CreditBarTheme.danger : .secondary)
                                .lineLimit(1)
                        }
                    }
                }
                .frame(width: 196, alignment: .leading)

                // Col 2: All Visible Quota Windows + Optional Extra Spend
                VStack(alignment: .leading, spacing: 6) {
                    if isRefreshing && visibleWindows.isEmpty {
                        ProgressView().controlSize(.small)
                    } else if !visibleWindows.isEmpty {
                        LazyVGrid(
                            columns: [
                                GridItem(.flexible(minimum: 110), spacing: 14),
                                GridItem(.flexible(minimum: 110), spacing: 14)
                            ],
                            alignment: .leading,
                            spacing: 6
                        ) {
                            ForEach(visibleWindows) { window in
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 4) {
                                        Text(window.displayTitle)
                                            .font(.caption2.weight(.medium))
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                        Spacer(minLength: 4)
                                        let isLow = lowThreshold.map { window.remainingPercent <= $0 } ?? false
                                        Text("\(BalanceFormatter.formatPercent(window.displayedPercent(style: preferences.quotaMetricStyle))) \(preferences.quotaMetricStyle.shortSuffix)")
                                            .font(.caption2.weight(.semibold))
                                            .monospacedDigit()
                                            .foregroundStyle(
                                                window.remainingPercent <= 0.5
                                                    ? CreditBarTheme.danger
                                                    : (isLow ? CreditBarTheme.warning : .primary)
                                            )
                                    }

                                    if preferences.showProgressBars {
                                        QuotaBarWithPace(
                                            fraction: window.displayedFraction(style: preferences.quotaMetricStyle),
                                            paceMarkerFraction: window.elapsedFraction().map {
                                                preferences.quotaMetricStyle == .used ? $0 : (1.0 - $0)
                                            },
                                            fillColor: CreditBarTheme.quotaGaugeColor(
                                                remainingPercent: window.remainingPercent,
                                                lowThreshold: lowThreshold,
                                                style: preferences.gaugeColorStyle
                                            ),
                                            height: 4
                                        )
                                    }
                                }
                            }
                        }

                        if account.showExtraSpend, preferences.showExtraSpend,
                           let extra = snapshot?.extraSpendText, !extra.isEmpty {
                            Text(extra)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                                .lineLimit(1)
                        }
                    } else if snapshot?.isError == true {
                        HStack(spacing: 8) {
                            Text(snapshot?.errorMessage ?? "Unable to fetch quota")
                                .font(.caption)
                                .foregroundStyle(CreditBarTheme.danger)
                                .lineLimit(1)
                            if snapshot?.status == .authError {
                                Button("Re-sign in", action: onEdit)
                                    .buttonStyle(.bordered)
                                    .controlSize(.mini)
                            }
                        }
                    } else {
                        Text("Waiting for first sync…")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                // Col 3: Soonest Reset
                VStack(alignment: .trailing, spacing: 2) {
                    if isRefreshing {
                        ProgressView().controlSize(.small)
                    } else if let soonest = soonestReset,
                              preferences.showResetCountdown,
                              let countdown = BalanceFormatter.compactResetCountdown(until: soonest.date) {
                        Text(countdown)
                            .font(.caption.weight(.semibold))
                            .monospacedDigit()
                        if let exact = BalanceFormatter.exactResetTime(soonest.date) {
                            Text(exact)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        } else {
                            Text(soonest.window.compactTag)
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                    } else if let soonest = soonestReset,
                              let exact = BalanceFormatter.exactResetTime(soonest.date) {
                        Text(exact)
                            .font(.caption.weight(.semibold))
                            .monospacedDigit()
                        Text(soonest.window.compactTag)
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    } else {
                        Text("—")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                }
                .frame(width: 112, alignment: .trailing)

                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.tertiary)
                    .opacity(isHovered ? 0.9 : 0.35)
                    .frame(width: 12)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(isHovered ? Color.primary.opacity(0.035) : Color.clear)
        .contentShape(Rectangle())
        .onTapGesture(perform: onSelect)
        .onHover { isHovered = $0 }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(account.displayName)
        .accessibilityAction { onSelect() }
    }
}

// MARK: - Overview Aligned API Credit Row (Dedicated Columns)

private struct OverviewAPICreditRow: View {
    let account: TrackedAccount
    let snapshot: BalanceSnapshot?
    let preferences: AppPreferences
    let burnRate: Double?
    let daysRemaining: Int?
    let isRefreshing: Bool
    let docsURL: String?
    let onSelect: () -> Void
    let onEdit: () -> Void

    @State private var isHovered = false

    private var currency: String {
        snapshot?.currency ?? account.defaultCurrency
    }

    private var ceiling: BalanceCeiling {
        snapshot?.ceiling(referenceBudget: account.referenceBudget) ?? .none
    }

    private var needsTopUpAction: Bool {
        guard !account.isAdminCostTracker, let status = snapshot?.status else { return false }
        return (status == .lowBalance || status == .depleted) && docsURL != nil
    }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
                // Col 1: Identity
                HStack(spacing: 10) {
                    ProviderMarkView(
                        account: account,
                        size: 18,
                        inset: 0.04,
                        tint: account.isEnabled ? CreditBarTheme.iconInk : .secondary
                    )
                    .frame(width: 22, height: 22)

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            Text(account.displayName)
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(account.isEnabled ? .primary : .secondary)
                                .lineLimit(1)
                            if account.isPinnedToMenuBar {
                                Image(systemName: "pin.fill")
                                    .font(.system(size: 8))
                                    .foregroundStyle(.secondary)
                            }
                            if !account.isEnabled {
                                Text("Hidden")
                                    .font(.system(size: 9, weight: .medium))
                                    .foregroundStyle(.tertiary)
                            }
                        }

                        HStack(spacing: 5) {
                            StatusDot(status: snapshot?.status, size: 6)
                            Text(snapshot?.isError == true ? (snapshot?.errorMessage ?? "Error") : account.hostDisplay)
                                .font(.caption2)
                                .foregroundStyle(snapshot?.isError == true ? CreditBarTheme.danger : .secondary)
                                .lineLimit(1)
                        }
                    }
                }
                .frame(minWidth: 160, maxWidth: .infinity, alignment: .leading)

                // Col 2: Budget / Cap OR Actionable Recovery
                VStack(alignment: .leading, spacing: 3) {
                    if snapshot?.status == .parseError {
                        Button("Fix mapping", action: onEdit)
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                    } else if snapshot?.status == .authError {
                        Button("Fix key", action: onEdit)
                            .buttonStyle(.bordered)
                            .controlSize(.mini)
                    } else if needsTopUpAction, let docsURL, let url = URL(string: docsURL) {
                        Button {
                            NSWorkspace.shared.open(url)
                        } label: {
                            Label("Top up", systemImage: "arrow.up.right")
                                .font(.caption2.weight(.medium))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    } else {
                        switch ceiling {
                        case .apiTotal(let total):
                            let pct = snapshot?.remainingFraction(referenceBudget: nil).map { Int(($0 * 100).rounded()) }
                            HStack(spacing: 4) {
                                Text(account.isAdminCostTracker ? "Budget \(BalanceFormatter.format(total, currency: currency, compact: true))" : "of \(BalanceFormatter.format(total, currency: currency, compact: true))")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                                if let pct {
                                    Spacer(minLength: 2)
                                    Text("\(pct)%")
                                        .font(.caption2.weight(.medium))
                                        .foregroundStyle(.tertiary)
                                        .monospacedDigit()
                                }
                            }
                            if preferences.showProgressBars, let frac = snapshot?.remainingFraction(referenceBudget: nil) {
                                QuotaBarWithPace(
                                    fraction: frac,
                                    paceMarkerFraction: nil,
                                    fillColor: CreditBarTheme.gaugeColor(for: snapshot?.status, style: preferences.gaugeColorStyle),
                                    height: 3.5
                                )
                            }
                        case .referenceBudget(let ref):
                            let pct = snapshot?.remainingFraction(referenceBudget: ref).map { Int(($0 * 100).rounded()) }
                            HStack(spacing: 4) {
                                Text("Ref \(BalanceFormatter.format(ref, currency: currency, compact: true))")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                                if let pct {
                                    Spacer(minLength: 2)
                                    Text("\(pct)%")
                                        .font(.caption2.weight(.medium))
                                        .foregroundStyle(.tertiary)
                                        .monospacedDigit()
                                }
                            }
                            if preferences.showProgressBars, let frac = snapshot?.remainingFraction(referenceBudget: ref) {
                                QuotaBarWithPace(
                                    fraction: frac,
                                    paceMarkerFraction: nil,
                                    fillColor: CreditBarTheme.gaugeColor(for: snapshot?.status, style: preferences.gaugeColorStyle),
                                    height: 3.5
                                )
                            }
                        case .none:
                            Text(account.isSpendOnlyTracker ? "Admin MTD tracker" : "Prepaid · no cap")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                        }
                    }
                }
                .frame(width: 140, alignment: .leading)

                // Col 3: 7d Pace & Runway
                VStack(alignment: .trailing, spacing: 1) {
                    if account.isSpendOnlyTracker {
                        let utcDay: Int = {
                            var cal = Calendar(identifier: .gregorian)
                            cal.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
                            return max(cal.component(.day, from: snapshot?.fetchedAt ?? Date()), 1)
                        }()
                        if let spend = snapshot?.used ?? snapshot?.remaining {
                            Text("\(BalanceFormatter.format(spend / Double(utcDay), currency: currency, compact: true))/d avg")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        } else {
                            Text("—")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                    } else if preferences.showBurnRate && account.showBurnRate,
                              let pace = BalanceFormatter.paceSummary(
                                dailyBurnRate: burnRate,
                                daysRemaining: daysRemaining,
                                currency: currency
                              ) {
                        Text(pace)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    } else {
                        Text("—")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                }
                .frame(width: 120, alignment: .trailing)

                // Col 4: Primary Balance / MTD Spend
                VStack(alignment: .trailing, spacing: 1) {
                    if isRefreshing {
                        ProgressView().controlSize(.small)
                    } else {
                        Text(BalanceFormatter.format(snapshot?.remaining, currency: currency))
                            .font(.system(size: 14, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(snapshot?.isError == true ? CreditBarTheme.danger : .primary)
                        Text(account.isSpendOnlyTracker ? "MTD spend" : currency)
                            .font(.system(size: 9.5))
                            .foregroundStyle(.tertiary)
                    }
                }
                .frame(width: 98, alignment: .trailing)

                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.tertiary)
                    .opacity(isHovered ? 0.9 : 0.35)
                    .frame(width: 12)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(isHovered ? Color.primary.opacity(0.035) : Color.clear)
        .contentShape(Rectangle())
        .onTapGesture(perform: onSelect)
        .onHover { isHovered = $0 }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(account.displayName)
        .accessibilityAction { onSelect() }
    }
}

/// Shared clean progress bar with an optional subtle vertical time-elapsed pace marker.
struct QuotaBarWithPace: View {
    let fraction: Double
    let paceMarkerFraction: Double?
    let fillColor: Color
    var height: CGFloat = 5
    var opacity: Double = 1.0

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.primary.opacity(0.08))
                Capsule()
                    .fill(fillColor)
                    .opacity(opacity)
                    .frame(width: max(3, geo.size.width * min(max(fraction, 0), 1)))
                if let marker = paceMarkerFraction, marker > 0.04, marker < 0.96 {
                    Rectangle()
                        .fill(Color.primary.opacity(0.42))
                        .frame(width: 1.5, height: height + 3)
                        .offset(x: geo.size.width * marker - 0.75)
                }
            }
        }
        .frame(height: height)
    }
}

struct PresetJSONDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    var data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        self.data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

struct UsageCSVDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.commaSeparatedText] }
    var data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        self.data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
