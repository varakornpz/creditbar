import AppKit
import SwiftUI
import Charts
import UniformTypeIdentifiers
import CreditBarCore

enum DashboardFilter: Hashable {
    case all
    case subscriptions
    case apiCredits
    case pinned
    case attention
    case category(String)
}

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

    var shortLabel: String {
        switch self {
        case .manual: return "Default"
        case .lowestRemaining: return "Lowest"
        case .highestRemaining: return "Highest"
        case .soonestReset: return "Soonest Reset"
        case .nameAZ: return "A–Z"
        }
    }
}

enum DashboardLayoutMode: String, CaseIterable, Identifiable {
    case cards
    case compact

    var id: String { rawValue }
}

struct DashboardWindowView: View {
    @Environment(CreditBarStore.self) private var store
    @Environment(\.openWindow) private var openWindow

    @State private var selectedFilter: DashboardFilter = .all
    @State private var sortOrder: DashboardSortOrder = .manual
    @State private var layoutMode: DashboardLayoutMode = .cards
    @State private var searchText: String = ""
    @State private var showingImportPresets = false
    @State private var showingExportPresets = false
    @State private var showingExportCSV = false
    @State private var importExportAlertTitle = "Presets"
    @State private var importExportAlert: String?
    @State private var pendingDeleteAccount: TrackedAccount?

    var body: some View {
        NavigationSplitView {
            sidebarContent
                .navigationSplitViewColumnWidth(min: 186, ideal: 200, max: 230)
        } detail: {
            mainCanvas
        }
        .inspector(isPresented: Binding(
            get: { store.showInspector && !store.accounts.isEmpty },
            set: { store.showInspector = $0 }
        )) {
            inspectorContent
                .inspectorColumnWidth(min: 296, ideal: 322, max: 368)
        }
        .frame(minWidth: 920, minHeight: 580)
        .searchable(text: $searchText, placement: .toolbar, prompt: "Search providers")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                if !store.accounts.isEmpty {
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
                        Label("Sort: \(sortOrder.shortLabel)", systemImage: "arrow.up.arrow.down")
                    }
                    .help("Sort providers (\(sortOrder.label))")

                    Picker("Layout", selection: $layoutMode) {
                        Image(systemName: "square.grid.2x2")
                            .tag(DashboardLayoutMode.cards)
                            .help("Card view")
                        Image(systemName: "list.bullet")
                            .tag(DashboardLayoutMode.compact)
                            .help("Compact table view")
                    }
                    .pickerStyle(.segmented)
                    .frame(width: 68)
                    .help("Switch between Card view and Compact list")
                }

                Button {
                    Task { await store.refreshAll() }
                } label: {
                    Label("Refresh All", systemImage: "arrow.clockwise")
                        .refreshSymbolRotation(isActive: store.isRefreshingAll)
                }
                .disabled(store.isRefreshingAll || !store.hasEnabledAccounts)
                .help("Refresh all enabled providers (⌘R)")

                Button {
                    openAddProvider(defaultDraftForCurrentFilter())
                } label: {
                    Label("Add Provider", systemImage: "plus")
                }
                .help("Add subscription or API credit provider (⌘N)")

                Menu {
                    Button {
                        store.scanLocalSubscriptions()
                    } label: {
                        Label("Scan Local Subscriptions", systemImage: "magnifyingglass")
                    }
                    Divider()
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
                        Label("Import Preset JSON…", systemImage: "square.and.arrow.down")
                    }
                    Button {
                        showingExportPresets = true
                    } label: {
                        Label("Export Presets JSON…", systemImage: "square.and.arrow.up")
                    }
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

                Button {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        store.showInspector.toggle()
                    }
                } label: {
                    Label("Inspector", systemImage: "sidebar.right")
                }
                .disabled(store.accounts.isEmpty)
                .help(store.showInspector ? "Hide Inspector (⌘⌥I)" : "Show Inspector (⌘⌥I)")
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
            defaultFilename: "creditbar-usage-history"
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
        .onChange(of: store.deepLinkRevealNonce) { _, _ in
            if let id = store.selectedAccountID,
               !filteredAccounts.contains(where: { $0.id == id }) {
                searchText = ""
                selectedFilter = .all
            }
        }
        .onChange(of: selectedFilter) { _, _ in
            syncSelectionToFilteredAccounts()
        }
        .onChange(of: searchText) { _, _ in
            syncSelectionToFilteredAccounts()
        }
    }

    // MARK: - Sidebar

    private var sidebarContent: some View {
        List(selection: $selectedFilter) {
            Section("Library") {
                sidebarRow(
                    title: "Overview",
                    icon: "square.grid.2x2",
                    count: store.accounts.count,
                    tag: .all
                )
                sidebarRow(
                    title: "Subscriptions",
                    icon: "person.crop.circle",
                    count: store.subscriptionAccounts.count,
                    tag: .subscriptions
                )
                sidebarRow(
                    title: "API Credits",
                    icon: "creditcard",
                    count: store.apiCreditAccounts.count,
                    tag: .apiCredits
                )
                sidebarRow(
                    title: "Pinned",
                    icon: "pin",
                    count: store.accounts.filter(\.isPinnedToMenuBar).count,
                    tag: .pinned
                )
                sidebarRow(
                    title: "Needs Attention",
                    icon: "exclamationmark.triangle",
                    count: store.attentionCount,
                    badgeColor: store.attentionCount > 0 ? CreditBarTheme.warning : nil,
                    tag: .attention
                )
            }

            if !apiCategories.isEmpty {
                Section("API Categories") {
                    ForEach(apiCategories, id: \.self) { category in
                        sidebarRow(
                            title: category,
                            icon: iconForCategory(category),
                            count: store.apiCreditAccounts.filter { $0.category == category }.count,
                            tag: .category(category)
                        )
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 0) {
                Divider()
                HStack(spacing: 8) {
                    HoverUtilityButton(helpText: "Open Settings (⌘,)") {
                        WindowLauncher.openSettings(using: openWindow)
                    } label: {
                        Label("Settings", systemImage: "gearshape")
                            .font(.caption.weight(.medium))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }

                    Spacer()

                    Text(BalanceFormatter.relativeTime(from: store.lastSyncDate))
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .monospacedDigit()
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }
        }
    }

    private func sidebarRow(
        title: String,
        icon: String,
        count: Int,
        badgeColor: Color? = nil,
        tag: DashboardFilter
    ) -> some View {
        HStack(spacing: 6) {
            Label(title, systemImage: icon)
            Spacer()
            if count > 0 {
                Text("\(count)")
                    .font(.caption2.weight(.medium))
                    .monospacedDigit()
                    .foregroundStyle(badgeColor ?? .secondary)
            }
        }
        .tag(tag)
    }

    // MARK: - Main Canvas

    private var mainCanvas: some View {
        VStack(spacing: 0) {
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
            if let message = store.statusBannerMessage, !message.isEmpty {
                statusBannerStrip(message)
            }
            if store.accounts.isEmpty {
                emptyOnboardingView
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        if shouldShowOverviewHeader {
                            overviewHeaderRow
                        }

                        if !store.isDemoMode && !store.visibleUnconnectedDetectedSubscriptions.isEmpty && (selectedFilter == .all || selectedFilter == .subscriptions) {
                            detectedSubscriptionsStrip
                        }

                        if !filteredSubscriptions.isEmpty {
                            subscriptionsSection
                        }

                        if !filteredAPIAccounts.isEmpty {
                            apiCreditsSection
                        }

                        if filteredSubscriptions.isEmpty && filteredAPIAccounts.isEmpty {
                            ContentUnavailableView(
                                "No matching providers",
                                systemImage: "magnifyingglass",
                                description: Text("Try clearing your search or switching sidebar views.")
                            )
                            .frame(maxWidth: .infinity)
                            .padding(.top, 56)
                        }
                    }
                    .padding(20)
                    .frame(maxWidth: 980, alignment: .leading)
                    .frame(maxWidth: .infinity, alignment: .top)
                    .suppressAppKitScrollBars()
                }
                .cleanScrollIndicators()
                .clipped()
                .background(Color(nsColor: .windowBackgroundColor))
            }
        }
        .navigationTitle(currentTitle)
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

    // MARK: - Overview Header Cards (Clickable 2-Up Bento)

    private var shouldShowOverviewHeader: Bool {
        switch selectedFilter {
        case .all, .subscriptions, .apiCredits:
            return searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        default:
            return false
        }
    }

    private var overviewHeaderRow: some View {
        HStack(alignment: .top, spacing: 12) {
            if selectedFilter == .all || selectedFilter == .subscriptions {
                subscriptionsSummaryCard
            }
            if selectedFilter == .all || selectedFilter == .apiCredits {
                apiCreditsSummaryCard
            }
        }
    }

    private var subscriptionsSummaryCard: some View {
        let activeCount = store.subscriptionAccounts.filter(\.isEnabled).count
        let subAlerts = store.subscriptionAttentionCount
        let tight = store.tightestSubscription
        let nextReset = store.nextSubscriptionReset

        return Button {
            if let tight {
                selectAccount(tight.account)
            } else {
                selectedFilter = .subscriptions
            }
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Text("Subscriptions")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .layoutPriority(1)
                    Spacer(minLength: 4)
                    if subAlerts > 0 {
                        Text("\(subAlerts) alert\(subAlerts == 1 ? "" : "s")")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(CreditBarTheme.warning)
                            .monospacedDigit()
                            .lineLimit(1)
                        Text("·")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                    Text("\(activeCount) active")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .monospacedDigit()
                        .lineLimit(1)
                }
                .frame(height: 20)

                if let tight {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(BalanceFormatter.formatPercent(tight.window.remainingPercent))
                            .font(.system(size: 26, weight: .semibold))
                            .monospacedDigit()
                            .tracking(-0.3)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                        Text("lowest \(tight.window.displayTitle.lowercased())")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    HStack(spacing: 6) {
                        ProviderMarkView(
                            account: tight.account,
                            size: 12,
                            inset: 0.04,
                            tint: CreditBarTheme.iconInk
                        )
                        Text(tight.account.displayName)
                            .font(.caption.weight(.medium))
                        if let exact = BalanceFormatter.exactResetTime(tight.window.resetsAt),
                           let short = BalanceFormatter.compactResetCountdown(until: tight.window.resetsAt) {
                            Text("· resets \(short) (\(exact))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        } else if let nextReset, nextReset.account.id != tight.account.id,
                                  let short = BalanceFormatter.compactResetCountdown(until: nextReset.resetsAt) {
                            Text("· next \(nextReset.account.displayName) \(short)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                    }
                    .lineLimit(1)
                } else if !store.subscriptionAccounts.isEmpty {
                    Text("—")
                        .font(.system(size: 26, weight: .semibold))
                    Text(
                        store.enabledSubscriptionAccounts.isEmpty
                            ? "All subscriptions are hidden"
                            : "Refresh to load active quota windows"
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                } else {
                    Text("Not connected")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(.secondary)
                    Text("Click + Add to connect ChatGPT, Claude, or Antigravity")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, minHeight: 108, maxHeight: 108, alignment: .topLeading)
            .hairlineSurface(cornerRadius: 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(tight != nil ? "Click to inspect \(tight!.account.displayName)" : "View Subscriptions")
    }

    private var apiCreditsSummaryCard: some View {
        let activeWallets = store.apiCreditAccounts.filter(\.isEnabled).count
        let apiAlerts = store.apiCreditAttentionCount
        let primaryBurn = store.totalDailyBurnByCurrency.first

        return Button {
            if let lowestAPI = store.apiCreditAccounts
                .filter({ $0.isEnabled && !$0.isSpendOnlyTracker && store.snapshots[$0.id]?.remaining != nil })
                .min(by: { (store.snapshots[$0.id]?.remaining ?? .greatestFiniteMagnitude) < (store.snapshots[$1.id]?.remaining ?? .greatestFiniteMagnitude) }) {
                selectAccount(lowestAPI)
            } else {
                selectedFilter = .apiCredits
            }
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .center, spacing: 6) {
                    Text("API Credits")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .layoutPriority(1)

                    Spacer(minLength: 4)

                    if combinedTrendPoints.count >= 2 {
                        Chart(combinedTrendPoints, id: \.day) { item in
                            AreaMark(
                                x: .value("Day", item.day),
                                y: .value("Balance", item.total)
                            )
                            .foregroundStyle(
                                LinearGradient(
                                    colors: [Color.primary.opacity(0.11), Color.primary.opacity(0.0)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                            .interpolationMethod(.monotone)

                            LineMark(
                                x: .value("Day", item.day),
                                y: .value("Balance", item.total)
                            )
                            .foregroundStyle(Color.primary.opacity(0.5))
                            .lineStyle(StrokeStyle(lineWidth: 1.4))
                            .interpolationMethod(.monotone)
                        }
                        .chartXAxis(.hidden)
                        .chartYAxis(.hidden)
                        .frame(width: 56, height: 18)
                    } else {
                        Text("\(activeWallets) wallet\(activeWallets == 1 ? "" : "s")")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                            .monospacedDigit()
                            .lineLimit(1)
                    }
                }
                .frame(height: 20)

                if let primary = store.totalsByCurrency.first {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(BalanceFormatter.format(primary.total, currency: primary.currency))
                            .font(.system(size: 26, weight: .semibold))
                            .monospacedDigit()
                            .tracking(-0.3)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                        Text(primary.currency)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                } else {
                    Text(store.apiCreditAccounts.isEmpty ? "No wallets" : "—")
                        .font(.system(size: store.apiCreditAccounts.isEmpty ? 18 : 26, weight: .medium))
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 6) {
                    Text("\(activeWallets) active")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    if let burn = primaryBurn {
                        Text("· -\(BalanceFormatter.format(burn.dailyRate, currency: burn.currency, compact: true))/d")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }

                    if store.totalsByCurrency.count > 1 {
                        ForEach(store.totalsByCurrency.dropFirst(), id: \.currency) { extra in
                            Text("· \(BalanceFormatter.format(extra.total, currency: extra.currency))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                    }

                    if apiAlerts > 0 {
                        Text("· \(apiAlerts) alert\(apiAlerts == 1 ? "" : "s")")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(CreditBarTheme.warning)
                    }
                }
                .lineLimit(1)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, minHeight: 108, maxHeight: 108, alignment: .topLeading)
            .hairlineSurface(cornerRadius: 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Click to inspect lowest-balance API wallet")
    }

    // MARK: - Detected Local Subscriptions Banner

    private var detectedSubscriptionsStrip: some View {
        HStack(spacing: 12) {
            Image(systemName: "sparkles")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 2) {
                Text("Detected on this Mac")
                    .font(.caption.weight(.semibold))
                Text("Connect your signed-in local apps in one click.")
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

    // MARK: - Subscriptions Section (Cards or Compact List)

    private var subscriptionsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Text("Subscriptions")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text("· \(filteredSubscriptions.count)")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .monospacedDigit()
                Spacer()
                Button {
                    openAddProvider(NewAccountDraftRequest(kind: .subscription))
                } label: {
                    Label("Add", systemImage: "plus")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            if layoutMode == .compact {
                VStack(spacing: 0) {
                    ForEach(Array(filteredSubscriptions.enumerated()), id: \.element.id) { index, account in
                        DashboardCompactSubscriptionRow(
                            account: account,
                            snapshot: store.snapshots[account.id],
                            preferences: store.preferences,
                            isSelected: store.selectedAccountID == account.id,
                            isRefreshing: store.refreshingAccountIDs.contains(account.id),
                            docsURL: account.subscriptionProvider?.docsURL,
                            onSelect: { selectAccount(account) },
                            onRefresh: { Task { await store.refreshAccount(id: account.id) } },
                            onEdit: { openEditProvider(account) },
                            onTogglePin: { store.togglePin(for: account.id) },
                            onToggleEnabled: { store.toggleEnabled(for: account.id) },
                            onDelete: { pendingDeleteAccount = account }
                        )
                        if index < filteredSubscriptions.count - 1 {
                            Divider().padding(.leading, 46)
                        }
                    }
                }
                .hairlineSurface(cornerRadius: 10)
            } else {
                let columns = [
                    GridItem(.adaptive(minimum: 250, maximum: 520), spacing: 12)
                ]

                LazyVGrid(columns: columns, spacing: 12) {
                    ForEach(filteredSubscriptions) { account in
                        DashboardSubscriptionCard(
                            account: account,
                            snapshot: store.snapshots[account.id],
                            preferences: store.preferences,
                            isSelected: store.selectedAccountID == account.id,
                            isRefreshing: store.refreshingAccountIDs.contains(account.id),
                            docsURL: account.subscriptionProvider?.docsURL,
                            onSelect: { selectAccount(account) },
                            onRefresh: { Task { await store.refreshAccount(id: account.id) } },
                            onEdit: { openEditProvider(account) },
                            onTogglePin: { store.togglePin(for: account.id) },
                            onToggleEnabled: { store.toggleEnabled(for: account.id) },
                            onDelete: { pendingDeleteAccount = account }
                        )
                    }
                }
            }
        }
    }

    // MARK: - API Credits Section (Ledger or Compact List)

    private var apiCreditsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Text("API Credits")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text("· \(filteredAPIAccounts.count)")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .monospacedDigit()
                Spacer()
                Button {
                    openAddProvider(NewAccountDraftRequest(kind: .apiCredit, presetID: "openuncensored"))
                } label: {
                    Label("Add", systemImage: "plus")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            VStack(spacing: 0) {
                ForEach(Array(filteredAPIAccounts.enumerated()), id: \.element.id) { index, account in
                    let presetDocs = store.allPresets.first(where: { $0.id == account.presetID })?.docsURL
                    DashboardAPICreditRow(
                        account: account,
                        snapshot: store.snapshots[account.id],
                        preferences: store.preferences,
                        history: store.historyPoints(for: account.id, days: 7),
                        burnRate: store.dailyBurnRate(for: account.id),
                        daysRemaining: store.estimatedDaysRemaining(for: account.id),
                        compact: layoutMode == .compact,
                        isSelected: store.selectedAccountID == account.id,
                        isRefreshing: store.refreshingAccountIDs.contains(account.id),
                        docsURL: presetDocs,
                        onSelect: { selectAccount(account) },
                        onRefresh: { Task { await store.refreshAccount(id: account.id) } },
                        onEdit: { openEditProvider(account) },
                        onTogglePin: { store.togglePin(for: account.id) },
                        onToggleEnabled: { store.toggleEnabled(for: account.id) },
                        onDelete: { pendingDeleteAccount = account }
                    )

                    if index < filteredAPIAccounts.count - 1 {
                        Divider()
                            .padding(.leading, layoutMode == .compact ? 46 : 48)
                    }
                }
            }
            .hairlineSurface(cornerRadius: 10)
        }
    }

    // MARK: - Inspector

    @ViewBuilder
    private var inspectorContent: some View {
        if let selected = selectedAccount {
            AccountDetailPanel(
                account: selected,
                onEdit: { openEditProvider(selected) }
            )
        } else {
            ContentUnavailableView(
                "No Selection",
                systemImage: "sidebar.right",
                description: Text("Select a subscription or API provider to inspect quotas, history, and configuration.")
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: - Empty Onboarding View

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
                    quickStartAPIChip("DeepSeek", presetID: "deepseek")
                    quickStartAPIChip("Custom JSON", presetID: "custom-json")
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

    private func syncSelectionToFilteredAccounts() {
        guard !filteredAccounts.isEmpty else { return }
        if let id = store.selectedAccountID,
           filteredAccounts.contains(where: { $0.id == id }) {
            return
        }
        store.selectedAccountID = filteredAccounts.first?.id
    }

    private func selectAccount(_ account: TrackedAccount) {
        store.selectedAccountID = account.id
        if !store.showInspector {
            withAnimation(.easeInOut(duration: 0.16)) {
                store.showInspector = true
            }
        }
    }

    private func defaultDraftForCurrentFilter() -> NewAccountDraftRequest {
        switch selectedFilter {
        case .apiCredits, .category:
            return NewAccountDraftRequest(kind: .apiCredit, presetID: "openuncensored")
        default:
            return NewAccountDraftRequest(kind: .subscription)
        }
    }

    private var currentTitle: String {
        switch selectedFilter {
        case .all: return "Overview"
        case .subscriptions: return "Subscriptions"
        case .apiCredits: return "API Credits"
        case .pinned: return "Pinned"
        case .attention: return "Needs Attention"
        case .category(let cat): return cat
        }
    }

    private var apiCategories: [String] {
        Array(Set(store.apiCreditAccounts.map(\.category))).sorted()
    }

    private var filteredAccounts: [TrackedAccount] {
        let base = store.sortedAccounts.filter { account in
            let matchesFilter: Bool
            switch selectedFilter {
            case .all:
                matchesFilter = true
            case .subscriptions:
                matchesFilter = account.isSubscription
            case .apiCredits:
                matchesFilter = !account.isSubscription
            case .pinned:
                matchesFilter = account.isPinnedToMenuBar
            case .attention:
                let status = store.snapshots[account.id]?.status
                matchesFilter = account.isEnabled && status != nil && status != .ok
            case .category(let cat):
                matchesFilter = !account.isSubscription && account.category == cat
            }

            guard matchesFilter else { return false }
            let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !query.isEmpty else { return true }
            return account.displayName.localizedCaseInsensitiveContains(query)
                || account.hostDisplay.localizedCaseInsensitiveContains(query)
                || account.category.localizedCaseInsensitiveContains(query)
                || (store.snapshots[account.id]?.planName?.localizedCaseInsensitiveContains(query) ?? false)
        }
        return sortAccounts(base)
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
        if account.isSubscription, let snap = store.snapshots[account.id] {
            let visible = account.visibleQuotaWindows(from: snap.quotaWindows)
            if let earliest = visible.compactMap(\.resetsAt).min() {
                return earliest
            }
        }
        if let days = store.estimatedDaysRemaining(for: account.id) {
            return Date().addingTimeInterval(Double(days) * 86_400)
        }
        return Date.distantFuture
    }

    private var filteredSubscriptions: [TrackedAccount] {
        filteredAccounts.filter(\.isSubscription)
    }

    private var filteredAPIAccounts: [TrackedAccount] {
        filteredAccounts.filter { !$0.isSubscription }
    }

    private var selectedAccount: TrackedAccount? {
        if let id = store.selectedAccountID,
           let match = filteredAccounts.first(where: { $0.id == id }) {
            return match
        }
        if let firstFiltered = filteredAccounts.first {
            return firstFiltered
        }
        if let id = store.selectedAccountID,
           let match = store.accounts.first(where: { $0.id == id }) {
            return match
        }
        return store.sortedAccounts.first
    }

    private struct DailyTotalPoint {
        let day: Date
        let total: Double
    }

    private var combinedTrendPoints: [DailyTotalPoint] {
        let calendar = Calendar.current
        let cutoff = Date().addingTimeInterval(-7 * 86_400)
        let spendOnlyIDs = Set(store.accounts.filter(\.isSpendOnlyTracker).map(\.id))
        let usdPoints = store.history.filter {
            $0.currency.uppercased() == "USD"
                && $0.timestamp >= cutoff
                && !spendOnlyIDs.contains($0.accountID)
        }
        guard !usdPoints.isEmpty else { return [] }

        let byDay = Dictionary(grouping: usdPoints) { calendar.startOfDay(for: $0.timestamp) }
        return byDay.keys.sorted().map { day in
            let dayPoints = byDay[day] ?? []
            let latestPerAccount = Dictionary(grouping: dayPoints, by: \.accountID)
                .compactMapValues { $0.max(by: { $0.timestamp < $1.timestamp })?.remaining }
            let sum = latestPerAccount.values.reduce(0, +)
            return DailyTotalPoint(day: day, total: sum)
        }
    }

    private func iconForCategory(_ category: String) -> String {
        switch category {
        case "Prepaid API": return "bolt.shield"
        case "Router": return "point.3.connected.trianglepath.dotted"
        case "Model Provider": return "cpu"
        case "Self-Hosted Proxy": return "server.rack"
        default: return "curlybraces"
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

// MARK: - Subscription Card

private struct DashboardSubscriptionCard: View {
    let account: TrackedAccount
    let snapshot: BalanceSnapshot?
    let preferences: AppPreferences
    let isSelected: Bool
    let isRefreshing: Bool
    let docsURL: String?
    let onSelect: () -> Void
    let onRefresh: () -> Void
    let onEdit: () -> Void
    let onTogglePin: () -> Void
    let onToggleEnabled: () -> Void
    let onDelete: () -> Void

    @State private var isHovered = false

    private var lowThreshold: Double {
        account.lowBalanceThreshold ?? 15.0
    }

    private var visibleWindows: [QuotaWindow] {
        account.visibleQuotaWindows(from: snapshot?.quotaWindows)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                ProviderMarkView(
                    account: account,
                    size: 19,
                    inset: 0.04,
                    tint: account.isEnabled ? CreditBarTheme.iconInk : .secondary
                )
                .frame(width: 24, height: 24)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(account.displayName)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(account.isEnabled ? .primary : .secondary)
                            .lineLimit(1)
                        if preferences.showPlanBadge, let plan = snapshot?.planName, !plan.isEmpty {
                            Text(plan)
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(
                                    Capsule().fill(Color.primary.opacity(0.06))
                                )
                        }
                        if !account.isEnabled {
                            Text("Hidden")
                                .font(.system(size: 9.5, weight: .medium))
                                .foregroundStyle(.tertiary)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(Color.primary.opacity(0.05)))
                        }
                        if account.isPinnedToMenuBar {
                            Image(systemName: "pin.fill")
                                .font(.system(size: 8.5))
                                .foregroundStyle(.secondary)
                        }
                    }

                    HStack(spacing: 5) {
                        StatusDot(status: snapshot?.status, size: 6)
                        let subtitle: String = {
                            if snapshot?.isError == true {
                                return snapshot?.errorMessage ?? "Sign-in needed"
                            }
                            if !preferences.showAccountEmail,
                               let auth = account.subscriptionAuthMode?.label {
                                return auth
                            }
                            return account.hostDisplay
                        }()
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(snapshot?.isError == true ? CreditBarTheme.danger : .secondary)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 6)

                if isRefreshing {
                    ProgressView()
                        .controlSize(.small)
                }
            }

            if !visibleWindows.isEmpty {
                VStack(spacing: 9) {
                    ForEach(visibleWindows.prefix(2)) { window in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(alignment: .firstTextBaseline) {
                                Text(window.displayTitle)
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.secondary)
                                if preferences.showResetCountdown,
                                   let reset = BalanceFormatter.compactResetCountdown(until: window.resetsAt) {
                                    Text("· resets \(reset)")
                                        .font(.caption2)
                                        .foregroundStyle(.tertiary)
                                        .monospacedDigit()
                                }
                                Spacer()
                                Text("\(BalanceFormatter.formatPercent(window.displayedPercent(style: preferences.quotaMetricStyle))) \(preferences.quotaMetricStyle.shortSuffix)")
                                    .font(.caption.weight(.semibold))
                                    .monospacedDigit()
                            }

                            if preferences.showProgressBars {
                                GeometryReader { geo in
                                    ZStack(alignment: .leading) {
                                        Capsule().fill(Color.primary.opacity(0.08))
                                        Capsule()
                                            .fill(CreditBarTheme.quotaGaugeColor(
                                                remainingPercent: window.remainingPercent,
                                                lowThreshold: lowThreshold,
                                                style: preferences.gaugeColorStyle
                                            ))
                                            .frame(width: max(3, geo.size.width * window.displayedFraction(style: preferences.quotaMetricStyle)))
                                    }
                                }
                                .frame(height: 4)
                            }
                        }
                    }
                }
            } else if snapshot?.isError == true {
                HStack(spacing: 8) {
                    Text(snapshot?.errorMessage ?? "Unable to fetch quota.")
                        .font(.caption)
                        .foregroundStyle(CreditBarTheme.danger)
                        .lineLimit(2)
                    Spacer(minLength: 4)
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

            if account.showExtraSpend, preferences.showExtraSpend, let extra = snapshot?.extraSpendText, !extra.isEmpty {
                Text(extra)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(1)
            } else if visibleWindows.count > 2 {
                Text("+\(visibleWindows.count - 2) more quota window\(visibleWindows.count - 2 == 1 ? "" : "s")")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }

            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isSelected
                      ? Color.accentColor.opacity(0.08)
                      : (isHovered ? Color(nsColor: .controlBackgroundColor).opacity(0.95) : Color(nsColor: .controlBackgroundColor)))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(
                    isSelected ? Color.accentColor.opacity(0.55) : CreditBarTheme.cardBorder,
                    lineWidth: 1
                )
        )
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .onTapGesture(perform: onSelect)
        .contextMenu {
            Button("Refresh Now", action: onRefresh)
            Button("Edit / Re-authenticate…", action: onEdit)
            Button(account.isPinnedToMenuBar ? "Unpin from Menu Bar" : "Pin to Menu Bar", action: onTogglePin)
            Button(account.isEnabled ? "Hide from Menu Bar" : "Show in Menu Bar", action: onToggleEnabled)
            if let docsURL, let url = URL(string: docsURL) {
                Divider()
                Button("Open Usage & Plan…") { NSWorkspace.shared.open(url) }
            }
            Divider()
            Button("Remove…", role: .destructive, action: onDelete)
        }
    }
}

// MARK: - Compact Subscription Table Row

private struct DashboardCompactSubscriptionRow: View {
    let account: TrackedAccount
    let snapshot: BalanceSnapshot?
    let preferences: AppPreferences
    let isSelected: Bool
    let isRefreshing: Bool
    let docsURL: String?
    let onSelect: () -> Void
    let onRefresh: () -> Void
    let onEdit: () -> Void
    let onTogglePin: () -> Void
    let onToggleEnabled: () -> Void
    let onDelete: () -> Void

    @State private var isHovered = false

    private var visibleWindows: [QuotaWindow] {
        account.visibleQuotaWindows(from: snapshot?.quotaWindows)
    }

    var body: some View {
        HStack(spacing: 10) {
            ProviderMarkView(
                account: account,
                size: 16,
                inset: 0.04,
                tint: account.isEnabled ? CreditBarTheme.iconInk : .secondary
            )
            .frame(width: 20, height: 20)

            StatusDot(status: snapshot?.status, size: 6)

            Text(account.displayName)
                .font(.system(size: 13, weight: .semibold))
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

            if !account.isEnabled {
                Text("Hidden")
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(.tertiary)
            }

            if account.isPinnedToMenuBar {
                Image(systemName: "pin.fill")
                    .font(.system(size: 8.5))
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            if isRefreshing {
                ProgressView().controlSize(.small)
            } else if !visibleWindows.isEmpty {
                HStack(spacing: 12) {
                    ForEach(visibleWindows.prefix(2)) { window in
                        HStack(spacing: 4) {
                            Text(window.compactTag)
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                            Text(BalanceFormatter.formatPercent(window.displayedPercent(style: preferences.quotaMetricStyle)))
                                .font(.system(size: 12.5, weight: .semibold))
                                .monospacedDigit()
                                .foregroundStyle(
                                    window.remainingPercent <= (account.lowBalanceThreshold ?? 15.0)
                                        ? CreditBarTheme.warning
                                        : .primary
                                )
                        }
                    }

                    if let soonest = visibleWindows.compactMap(\.resetsAt).min(),
                       let countdown = BalanceFormatter.compactResetCountdown(until: soonest) {
                        Text("↻ \(countdown)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                            .frame(minWidth: 52, alignment: .trailing)
                    }
                }
            } else if snapshot?.status == .authError {
                Button("Re-sign in", action: onEdit)
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
            } else {
                Text(snapshot?.errorMessage ?? "—")
                    .font(.caption2)
                    .foregroundStyle(snapshot?.isError == true ? CreditBarTheme.danger : .secondary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8.5)
        .background(
            isSelected
                ? Color.accentColor.opacity(0.10)
                : (isHovered ? Color.primary.opacity(0.035) : Color.clear)
        )
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .onTapGesture(perform: onSelect)
        .contextMenu {
            Button("Refresh Now", action: onRefresh)
            Button("Edit / Re-authenticate…", action: onEdit)
            Button(account.isPinnedToMenuBar ? "Unpin from Menu Bar" : "Pin to Menu Bar", action: onTogglePin)
            Button(account.isEnabled ? "Hide from Menu Bar" : "Show in Menu Bar", action: onToggleEnabled)
            if let docsURL, let url = URL(string: docsURL) {
                Divider()
                Button("Open Usage & Plan…") { NSWorkspace.shared.open(url) }
            }
            Divider()
            Button("Remove…", role: .destructive, action: onDelete)
        }
    }
}

// MARK: - API Credit Ledger Row

private struct DashboardAPICreditRow: View {
    let account: TrackedAccount
    let snapshot: BalanceSnapshot?
    let preferences: AppPreferences
    let history: [BalanceHistoryPoint]
    let burnRate: Double?
    let daysRemaining: Int?
    let compact: Bool
    let isSelected: Bool
    let isRefreshing: Bool
    let docsURL: String?
    let onSelect: () -> Void
    let onRefresh: () -> Void
    let onEdit: () -> Void
    let onTogglePin: () -> Void
    let onToggleEnabled: () -> Void
    let onDelete: () -> Void

    @State private var isHovered = false

    private var currency: String {
        snapshot?.currency ?? account.defaultCurrency
    }

    private var ceiling: BalanceCeiling {
        snapshot?.ceiling(referenceBudget: account.referenceBudget) ?? .none
    }

    private var secondaryMetricText: String {
        if account.isSpendOnlyTracker {
            return "MTD spend"
        }
        if preferences.showBurnRate && account.showBurnRate,
           let pace = BalanceFormatter.paceSummary(
            dailyBurnRate: burnRate,
            daysRemaining: daysRemaining,
            currency: currency
        ) {
            return pace
        }
        switch ceiling {
        case .apiTotal(let total):
            return "of \(BalanceFormatter.format(total, currency: currency, compact: true))"
        case .referenceBudget(let ref):
            return "ref \(BalanceFormatter.format(ref, currency: currency, compact: true))"
        case .none:
            return BalanceFormatter.relativeTime(from: snapshot?.fetchedAt)
        }
    }

    private var needsTopUpAction: Bool {
        guard let status = snapshot?.status else { return false }
        return (status == .lowBalance || status == .depleted) && docsURL != nil
    }

    var body: some View {
        VStack(spacing: compact ? 0 : 8) {
            HStack(spacing: compact ? 10 : 12) {
                ProviderMarkView(
                    account: account,
                    size: compact ? 16 : 19,
                    inset: 0.04,
                    tint: account.isEnabled ? CreditBarTheme.iconInk : .secondary
                )
                .frame(width: compact ? 20 : 24, height: compact ? 20 : 24)

                if compact {
                    StatusDot(status: snapshot?.status, size: 6)
                }

                VStack(alignment: .leading, spacing: compact ? 0 : 2) {
                    HStack(spacing: 6) {
                        Text(account.displayName)
                            .font(.system(size: compact ? 13 : 13.5, weight: .semibold))
                            .foregroundStyle(account.isEnabled ? .primary : .secondary)
                            .lineLimit(1)
                        if account.isPinnedToMenuBar {
                            Image(systemName: "pin.fill")
                                .font(.system(size: 8.5))
                                .foregroundStyle(.secondary)
                        }
                        if !account.isEnabled {
                            Text("Hidden")
                                .font(.system(size: 9.5, weight: .medium))
                                .foregroundStyle(.tertiary)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(Color.primary.opacity(0.05)))
                        }
                    }

                    if !compact {
                        HStack(spacing: 5) {
                            StatusDot(status: snapshot?.status, size: 6)
                            Text(snapshot?.isError == true ? (snapshot?.errorMessage ?? "Error") : account.hostDisplay)
                                .font(.caption)
                                .foregroundStyle(snapshot?.isError == true ? CreditBarTheme.danger : .secondary)
                                .lineLimit(1)
                        }
                    }
                }

                Spacer(minLength: 10)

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
                }

                if !compact && history.count >= 2 {
                    Chart(history) { pt in
                        LineMark(
                            x: .value("T", pt.timestamp),
                            y: .value("Bal", pt.remaining)
                        )
                        .foregroundStyle(CreditBarTheme.gaugeColor(for: snapshot?.status, style: preferences.gaugeColorStyle))
                        .lineStyle(StrokeStyle(lineWidth: 1.4))
                        .interpolationMethod(.monotone)
                    }
                    .chartXAxis(.hidden)
                    .chartYAxis(.hidden)
                    .frame(width: 72, height: 22)
                }

                if compact {
                    HStack(spacing: 10) {
                        Text(secondaryMetricText)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                            .lineLimit(1)

                        if isRefreshing {
                            ProgressView().controlSize(.small)
                        } else {
                            Text(BalanceFormatter.format(snapshot?.remaining, currency: currency))
                                .font(.system(size: 13, weight: .semibold))
                                .monospacedDigit()
                                .foregroundStyle(snapshot?.isError == true ? CreditBarTheme.danger : .primary)
                                .frame(minWidth: 74, alignment: .trailing)
                        }
                    }
                } else {
                    VStack(alignment: .trailing, spacing: 2) {
                        if isRefreshing {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Text(BalanceFormatter.format(snapshot?.remaining, currency: currency))
                                .font(.system(size: 14.5, weight: .semibold))
                                .monospacedDigit()
                                .foregroundStyle(snapshot?.isError == true ? CreditBarTheme.danger : .primary)
                        }

                        Text(secondaryMetricText)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    .frame(minWidth: 102, alignment: .trailing)
                }
            }

            if !compact && preferences.showProgressBars,
               let fraction = snapshot?.remainingFraction(referenceBudget: account.referenceBudget) {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.primary.opacity(0.07))
                        Capsule()
                            .fill(CreditBarTheme.gaugeColor(for: snapshot?.status, style: preferences.gaugeColorStyle))
                            .frame(width: max(3, geo.size.width * fraction))
                    }
                }
                .frame(height: 2.5)
                .padding(.leading, 36)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, compact ? 8.5 : 11)
        .background(
            isSelected
                ? Color.accentColor.opacity(0.10)
                : (isHovered ? Color.primary.opacity(0.035) : Color.clear)
        )
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .onTapGesture(perform: onSelect)
        .contextMenu {
            Button("Refresh Now", action: onRefresh)
            Button("Edit Endpoint & Key…", action: onEdit)
            Button(account.isPinnedToMenuBar ? "Unpin from Menu Bar" : "Pin to Menu Bar", action: onTogglePin)
            Button(account.isEnabled ? "Hide from Menu Bar" : "Show in Menu Bar", action: onToggleEnabled)
            if let docsURL, let url = URL(string: docsURL) {
                Divider()
                Button("Open Top-Up / Docs…") { NSWorkspace.shared.open(url) }
            }
            Divider()
            Button("Remove…", role: .destructive, action: onDelete)
        }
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
