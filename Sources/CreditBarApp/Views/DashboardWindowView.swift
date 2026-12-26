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

struct DashboardWindowView: View {
    @Environment(CreditBarStore.self) private var store
    @Environment(\.openWindow) private var openWindow

    @State private var selectedFilter: DashboardFilter = .all
    @State private var searchText: String = ""
    @State private var editorAccount: TrackedAccount?
    @State private var showingImportPresets = false
    @State private var showingExportPresets = false
    @State private var importExportAlert: String?

    var body: some View {
        @Bindable var bindableStore = store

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
                .inspectorColumnWidth(min: 296, ideal: 318, max: 360)
        }
        .frame(minWidth: 900, minHeight: 560)
        .searchable(text: $searchText, placement: .toolbar, prompt: "Search providers")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    Task { await store.refreshAll() }
                } label: {
                    Label("Refresh All", systemImage: "arrow.clockwise")
                }
                .disabled(store.isRefreshingAll || store.accounts.isEmpty)
                .help("Refresh all enabled providers")

                Button {
                    store.requestAddAccount(defaultDraftForCurrentFilter())
                } label: {
                    Label("Add Provider", systemImage: "plus")
                }
                .help("Add subscription or API credit provider")

                Menu {
                    Button {
                        store.scanLocalSubscriptions()
                    } label: {
                        Label("Scan Local Subscriptions", systemImage: "magnifyingglass")
                    }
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
                } label: {
                    Label("More", systemImage: "ellipsis.circle")
                }

                Button {
                    WindowLauncher.openSettings(using: openWindow)
                } label: {
                    Label("Settings", systemImage: "gearshape")
                }
                .help("Open Settings (⌘,)")

                Button {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        store.showInspector.toggle()
                    }
                } label: {
                    Label("Inspector", systemImage: "sidebar.right")
                }
                .disabled(store.accounts.isEmpty)
                .help(store.showInspector ? "Hide Inspector" : "Show Inspector")
            }
        }
        .sheet(isPresented: $bindableStore.shouldPresentAddSheet, onDismiss: {
            store.pendingNewAccountRequest = nil
        }) {
            AccountEditorSheet(
                existingAccount: nil,
                draftRequest: store.pendingNewAccountRequest
            )
            .environment(store)
        }
        .sheet(item: $editorAccount) { account in
            AccountEditorSheet(existingAccount: account)
                .environment(store)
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
                importExportAlert = "Export failed: \(error.localizedDescription)"
            }
        }
        .alert("Presets", isPresented: Binding(
            get: { importExportAlert != nil },
            set: { if !$0 { importExportAlert = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(importExportAlert ?? "")
        }
        .onAppear {
            store.scanLocalSubscriptions()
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
            if store.isDemoMode {
                DemoModeBanner(compact: false)
            }
            if store.accounts.isEmpty {
                emptyOnboardingView
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        if shouldShowOverviewHeader {
                            overviewHeaderRow
                        }

                        if !store.isDemoMode && !store.unconnectedDetectedSubscriptions.isEmpty && (selectedFilter == .all || selectedFilter == .subscriptions) {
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
                    .frame(maxWidth: 960, alignment: .leading)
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

    // MARK: - Overview Header Cards (Proportional 2-Up Bento)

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
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("Subscriptions")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .layoutPriority(1)
                Spacer(minLength: 4)
                Text("\(store.subscriptionAccounts.filter(\.isEnabled).count) active")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .monospacedDigit()
                    .lineLimit(1)
            }
            .frame(height: 20)

            if let tight = store.tightestSubscription {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(BalanceFormatter.formatPercent(tight.window.remainingPercent))
                        .font(.system(size: 26, weight: .semibold))
                        .monospacedDigit()
                        .tracking(-0.3)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                    Text("lowest \(tight.window.label.lowercased())")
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
                    if let reset = BalanceFormatter.resetCountdown(until: tight.window.resetsAt) {
                        Text("· \(reset)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }
                .lineLimit(1)
            } else if !store.subscriptionAccounts.isEmpty {
                Text("—")
                    .font(.system(size: 26, weight: .semibold))
                Text("Refresh to load active quota windows")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            } else {
                Text("Not connected")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(.secondary)
                Button {
                    store.requestAddAccount(NewAccountDraftRequest(kind: .subscription, subscriptionProvider: .chatgpt))
                } label: {
                    Label("Connect ChatGPT, Claude, or Antigravity", systemImage: "plus")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.link)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, minHeight: 108, maxHeight: 108, alignment: .topLeading)
        .hairlineSurface(cornerRadius: 10)
    }

    private var apiCreditsSummaryCard: some View {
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
                    Text("\(store.apiCreditAccounts.filter(\.isEnabled).count) wallets")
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

            HStack(spacing: 8) {
                Text("\(store.apiCreditAccounts.filter(\.isEnabled).count) active")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if store.totalsByCurrency.count > 1 {
                    ForEach(store.totalsByCurrency.dropFirst(), id: \.currency) { extra in
                        Text("· \(BalanceFormatter.format(extra.total, currency: extra.currency))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }

                if store.attentionCount > 0 {
                    Text("· \(store.attentionCount) alert\(store.attentionCount == 1 ? "" : "s")")
                        .font(.caption)
                        .foregroundStyle(CreditBarTheme.warning)
                }
            }
            .lineLimit(1)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, minHeight: 108, maxHeight: 108, alignment: .topLeading)
        .hairlineSurface(cornerRadius: 10)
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
                    ForEach(store.unconnectedDetectedSubscriptions) { detected in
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
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .hairlineSurface(cornerRadius: 10)
    }

    // MARK: - Subscriptions Grid Section

    private var subscriptionsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Subscriptions")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    store.requestAddAccount(NewAccountDraftRequest(kind: .subscription, subscriptionProvider: .chatgpt))
                } label: {
                    Label("Add", systemImage: "plus")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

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
                        onSelect: { selectAccount(account) },
                        onRefresh: { Task { await store.refreshAccount(id: account.id) } },
                        onEdit: { editorAccount = account },
                        onTogglePin: { store.togglePin(for: account.id) }
                    )
                }
            }
        }
    }

    // MARK: - API Credits Inset List Section

    private var apiCreditsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("API Credits")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    store.requestAddAccount(NewAccountDraftRequest(kind: .apiCredit, presetID: "openuncensored"))
                } label: {
                    Label("Add", systemImage: "plus")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            VStack(spacing: 0) {
                ForEach(Array(filteredAPIAccounts.enumerated()), id: \.element.id) { index, account in
                    DashboardAPICreditRow(
                        account: account,
                        snapshot: store.snapshots[account.id],
                        history: store.historyPoints(for: account.id, days: 7),
                        burnRate: store.dailyBurnRate(for: account.id),
                        daysRemaining: store.estimatedDaysRemaining(for: account.id),
                        isSelected: store.selectedAccountID == account.id,
                        isRefreshing: store.refreshingAccountIDs.contains(account.id),
                        onSelect: { selectAccount(account) },
                        onRefresh: { Task { await store.refreshAccount(id: account.id) } },
                        onEdit: { editorAccount = account },
                        onTogglePin: { store.togglePin(for: account.id) }
                    )

                    if index < filteredAPIAccounts.count - 1 {
                        Divider()
                            .padding(.leading, 48)
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .hairlineSurface(cornerRadius: 10)
        }
    }

    // MARK: - Inspector

    @ViewBuilder
    private var inspectorContent: some View {
        if let selected = selectedAccount {
            AccountDetailPanel(
                account: selected,
                onEdit: { editorAccount = selected }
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
                    HStack(spacing: 8) {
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
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                            }
                            .buttonStyle(.borderedProminent)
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
                    store.requestAddAccount(NewAccountDraftRequest(kind: .subscription, subscriptionProvider: .chatgpt))
                } label: {
                    Label("Add Provider", systemImage: "plus")
                }
                .buttonStyle(.borderedProminent)

                Button("Try Demo Mode") {
                    store.enterDemoMode()
                }
                .buttonStyle(.bordered)
            }
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(32)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func quickStartSubscriptionChip(_ provider: SubscriptionProvider) -> some View {
        Button {
            store.requestAddAccount(NewAccountDraftRequest(kind: .subscription, subscriptionProvider: provider))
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
            store.requestAddAccount(NewAccountDraftRequest(kind: .apiCredit, presetID: presetID))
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
            return NewAccountDraftRequest(kind: .subscription, subscriptionProvider: .chatgpt)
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
        store.sortedAccounts.filter { account in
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
    }

    private var filteredSubscriptions: [TrackedAccount] {
        filteredAccounts.filter(\.isSubscription)
    }

    private var filteredAPIAccounts: [TrackedAccount] {
        filteredAccounts.filter { !$0.isSubscription }
    }

    private var selectedAccount: TrackedAccount? {
        if let id = store.selectedAccountID,
           let match = store.accounts.first(where: { $0.id == id }) {
            return match
        }
        return filteredAccounts.first
    }

    private struct DailyTotalPoint {
        let day: Date
        let total: Double
    }

    private var combinedTrendPoints: [DailyTotalPoint] {
        let calendar = Calendar.current
        let cutoff = Date().addingTimeInterval(-7 * 86_400)
        let usdPoints = store.history.filter { $0.currency.uppercased() == "USD" && $0.timestamp >= cutoff }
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
                importExportAlert = "Imported \(count) provider preset\(count == 1 ? "" : "s")."
            } catch {
                importExportAlert = "Invalid preset JSON: \(error.localizedDescription)"
            }
        case .failure(let error):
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
    let onSelect: () -> Void
    let onRefresh: () -> Void
    let onEdit: () -> Void
    let onTogglePin: () -> Void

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
                    tint: CreditBarTheme.iconInk
                )
                .frame(width: 24, height: 24)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(account.displayName)
                            .font(.system(size: 14, weight: .semibold))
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
                        if account.isPinnedToMenuBar {
                            Image(systemName: "pin.fill")
                                .font(.system(size: 8.5))
                                .foregroundStyle(.secondary)
                        }
                    }

                    HStack(spacing: 5) {
                        StatusDot(status: snapshot?.status, size: 6)
                        Text(snapshot?.isError == true ? (snapshot?.errorMessage ?? "Sign-in needed") : account.hostDisplay)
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
                Text(snapshot?.errorMessage ?? "Unable to fetch quota.")
                    .font(.caption)
                    .foregroundStyle(CreditBarTheme.danger)
                    .lineLimit(2)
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
        }
    }
}

// MARK: - API Credit Ledger Row

private struct DashboardAPICreditRow: View {
    let account: TrackedAccount
    let snapshot: BalanceSnapshot?
    let history: [BalanceHistoryPoint]
    let burnRate: Double?
    let daysRemaining: Int?
    let isSelected: Bool
    let isRefreshing: Bool
    let onSelect: () -> Void
    let onRefresh: () -> Void
    let onEdit: () -> Void
    let onTogglePin: () -> Void

    @State private var isHovered = false

    private var currency: String {
        snapshot?.currency ?? account.defaultCurrency
    }

    private var ceiling: BalanceCeiling {
        snapshot?.ceiling(referenceBudget: account.referenceBudget) ?? .none
    }

    private var secondaryMetricText: String {
        if let pace = BalanceFormatter.paceSummary(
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

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 12) {
                ProviderMarkView(
                    account: account,
                    size: 19,
                    inset: 0.04,
                    tint: CreditBarTheme.iconInk
                )
                .frame(width: 24, height: 24)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(account.displayName)
                            .font(.system(size: 13.5, weight: .semibold))
                            .lineLimit(1)
                        if account.isPinnedToMenuBar {
                            Image(systemName: "pin.fill")
                                .font(.system(size: 8.5))
                                .foregroundStyle(.secondary)
                        }
                        if !account.isEnabled {
                            Text("Paused")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }

                    HStack(spacing: 5) {
                        StatusDot(status: snapshot?.status, size: 6)
                        Text(snapshot?.isError == true ? (snapshot?.errorMessage ?? "Error") : account.hostDisplay)
                            .font(.caption)
                            .foregroundStyle(snapshot?.isError == true ? CreditBarTheme.danger : .secondary)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 10)

                if history.count >= 2 {
                    Chart(history) { pt in
                        LineMark(
                            x: .value("T", pt.timestamp),
                            y: .value("Bal", pt.remaining)
                        )
                        .foregroundStyle(CreditBarTheme.gaugeColor(for: snapshot?.status))
                        .lineStyle(StrokeStyle(lineWidth: 1.4))
                        .interpolationMethod(.monotone)
                    }
                    .chartXAxis(.hidden)
                    .chartYAxis(.hidden)
                    .frame(width: 72, height: 22)
                }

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

            if let fraction = snapshot?.remainingFraction(referenceBudget: account.referenceBudget) {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.primary.opacity(0.07))
                        Capsule()
                            .fill(CreditBarTheme.gaugeColor(for: snapshot?.status))
                            .frame(width: max(3, geo.size.width * fraction))
                    }
                }
                .frame(height: 2.5)
                .padding(.leading, 36)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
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
