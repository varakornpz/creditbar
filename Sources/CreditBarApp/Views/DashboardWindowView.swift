import SwiftUI
import Charts
import UniformTypeIdentifiers
import CreditBarCore

enum DashboardFilter: Hashable {
    case all
    case pinned
    case attention
    case category(String)
}

struct DashboardWindowView: View {
    @Environment(CreditBarStore.self) private var store
    @State private var selectedFilter: DashboardFilter = .all
    @State private var searchText: String = ""
    @State private var editorAccount: TrackedAccount?
    @State private var showingNewAccountSheet = false
    @State private var preselectedPresetID: String?
    @State private var showingImportPresets = false
    @State private var showingExportPresets = false
    @State private var importExportAlert: String?

    var body: some View {
        NavigationSplitView {
            sidebarContent
                .navigationSplitViewColumnWidth(min: 190, ideal: 215, max: 250)
        } detail: {
            detailWorkspace
        }
        .frame(minWidth: 880, minHeight: 560)
        .searchable(text: $searchText, placement: .toolbar, prompt: "Filter providers or hosts")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    Task { await store.refreshAll() }
                } label: {
                    Label("Refresh all", systemImage: "arrow.clockwise")
                }
                .disabled(store.isRefreshingAll || store.accounts.isEmpty)

                Menu {
                    Button {
                        showingImportPresets = true
                    } label: {
                        Label("Import preset JSON…", systemImage: "square.and.arrow.down")
                    }
                    Button {
                        showingExportPresets = true
                    } label: {
                        Label("Export presets JSON…", systemImage: "square.and.arrow.up")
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
                    preselectedPresetID = nil
                    showingNewAccountSheet = true
                } label: {
                    Label("Add provider", systemImage: "plus")
                }
                .buttonStyle(.borderedProminent)
                .tint(CreditBarTheme.healthy)
            }
        }
        .sheet(isPresented: $showingNewAccountSheet) {
            AccountEditorSheet(existingAccount: nil, initialPresetID: preselectedPresetID)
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
    }

    // MARK: - Sidebar

    private var sidebarContent: some View {
        List(selection: $selectedFilter) {
            Section("Overview") {
                sidebarRow(
                    title: "All providers",
                    icon: "square.grid.2x2",
                    count: store.accounts.count,
                    tag: .all
                )
                sidebarRow(
                    title: "Pinned",
                    icon: "pin",
                    count: store.accounts.filter(\.isPinnedToMenuBar).count,
                    tag: .pinned
                )
                sidebarRow(
                    title: "Needs attention",
                    icon: "exclamationmark.triangle",
                    count: store.attentionCount,
                    badgeColor: store.attentionCount > 0 ? CreditBarTheme.warning : nil,
                    tag: .attention
                )
            }

            if !categories.isEmpty {
                Section("Categories") {
                    ForEach(categories, id: \.self) { category in
                        sidebarRow(
                            title: category,
                            icon: iconForCategory(category),
                            count: store.accounts.filter { $0.category == category }.count,
                            tag: .category(category)
                        )
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom) {
            VStack(alignment: .leading, spacing: 4) {
                Divider()
                HStack {
                    Text("\(store.allPresets.count) presets ready")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(BalanceFormatter.relativeTime(from: store.lastSyncDate))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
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
        HStack {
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

    // MARK: - Main Workspace

    @ViewBuilder
    private var detailWorkspace: some View {
        VStack(spacing: 0) {
            if store.isDemoMode {
                DemoModeBanner(compact: false)
            }
            if store.accounts.isEmpty {
                emptyOnboardingView
            } else {
                HSplitView {
                    VStack(spacing: 0) {
                        summaryHeroStrip
                            .padding(16)
                        Divider()
                        accountLedgerList
                    }
                    .frame(minWidth: 420)

                    if let selected = selectedAccount {
                        AccountDetailPanel(
                            account: selected,
                            onEdit: { editorAccount = selected }
                        )
                        .frame(minWidth: 300, idealWidth: 340, maxWidth: 420)
                    } else {
                        ContentUnavailableView(
                            "Select a provider",
                            systemImage: "sidebar.right",
                            description: Text("Choose an account to inspect balance history, burn rate, and endpoint details.")
                        )
                        .frame(minWidth: 300, idealWidth: 340, maxWidth: 420)
                    }
                }
            }
        }
    }

    private var summaryHeroStrip: some View {
        HStack(alignment: .center, spacing: 20) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Combined balance")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)

                if let primary = store.totalsByCurrency.first {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(BalanceFormatter.format(primary.total, currency: primary.currency))
                            .font(.system(size: 32, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .tracking(-0.5)
                        Text(primary.currency)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Text("—")
                        .font(.system(size: 32, weight: .semibold, design: .rounded))
                }

                HStack(spacing: 12) {
                    Text("\(store.accounts.filter(\.isEnabled).count) active")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    if store.totalsByCurrency.count > 1 {
                        ForEach(store.totalsByCurrency.dropFirst(), id: \.currency) { extra in
                            Text("· \(BalanceFormatter.format(extra.total, currency: extra.currency)) \(extra.currency)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                    }

                    if store.attentionCount > 0 {
                        Text("· \(store.attentionCount) needs attention")
                            .font(.caption)
                            .foregroundStyle(CreditBarTheme.warning)
                    }
                }
            }

            Spacer(minLength: 16)

            if combinedTrendPoints.count >= 2 {
                VStack(alignment: .trailing, spacing: 4) {
                    Text("7-day USD trend")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Chart(combinedTrendPoints, id: \.day) { item in
                        AreaMark(
                            x: .value("Day", item.day),
                            y: .value("Balance", item.total)
                        )
                        .foregroundStyle(
                            LinearGradient(
                                colors: [CreditBarTheme.healthy.opacity(0.18), CreditBarTheme.healthy.opacity(0.0)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .interpolationMethod(.monotone)

                        LineMark(
                            x: .value("Day", item.day),
                            y: .value("Balance", item.total)
                        )
                        .foregroundStyle(CreditBarTheme.healthy)
                        .lineStyle(StrokeStyle(lineWidth: 1.75))
                        .interpolationMethod(.monotone)
                    }
                    .chartXAxis(.hidden)
                    .chartYAxis(.hidden)
                    .frame(width: 210, height: 54)
                }
            }
        }
        .padding(16)
        .hairlineSurface(cornerRadius: 12)
    }

    private var accountLedgerList: some View {
        ScrollView {
            LazyVStack(spacing: 8) {
                ForEach(filteredAccounts) { account in
                    DashboardAccountRow(
                        account: account,
                        snapshot: store.snapshots[account.id],
                        history: store.historyPoints(for: account.id, days: 7),
                        burnRate: store.dailyBurnRate(for: account.id),
                        daysRemaining: store.estimatedDaysRemaining(for: account.id),
                        isSelected: store.selectedAccountID == account.id,
                        isRefreshing: store.refreshingAccountIDs.contains(account.id),
                        onSelect: { store.selectedAccountID = account.id },
                        onRefresh: { Task { await store.refreshAccount(id: account.id) } },
                        onEdit: { editorAccount = account },
                        onTogglePin: { store.togglePin(for: account.id) }
                    )
                }

                if filteredAccounts.isEmpty {
                    ContentUnavailableView(
                        "No matching providers",
                        systemImage: "magnifyingglass",
                        description: Text("Try clearing your search or switching sidebar filters.")
                    )
                    .padding(.top, 40)
                }
            }
            .padding(16)
        }
    }

    private var emptyOnboardingView: some View {
        VStack(spacing: 18) {
            Image(systemName: "creditcard.and.123")
                .font(.system(size: 38))
                .foregroundStyle(CreditBarTheme.healthy)

            VStack(spacing: 6) {
                Text("Your AI credit ledger is empty")
                    .font(.title2.weight(.semibold))
                Text("Connect prepaid API keys from OpenUncensored, OpenRouter, DeepSeek, or any custom JSON endpoint. Keys stay in your macOS Keychain.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 440)
            }

            HStack(spacing: 10) {
                quickStartChip("OpenUncensored", presetID: "openuncensored")
                quickStartChip("OpenRouter", presetID: "openrouter-credits")
                quickStartChip("DeepSeek", presetID: "deepseek")
                quickStartChip("Custom JSON", presetID: "custom-json")
            }

            HStack(spacing: 12) {
                Button {
                    preselectedPresetID = nil
                    showingNewAccountSheet = true
                } label: {
                    Label("Add provider", systemImage: "plus")
                }
                .buttonStyle(.borderedProminent)
                .tint(CreditBarTheme.healthy)

                Button("Try Demo Mode") {
                    store.enterDemoMode()
                }
                .buttonStyle(.bordered)
            }
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(32)
    }

    private func quickStartChip(_ title: String, presetID: String) -> some View {
        Button {
            preselectedPresetID = presetID
            showingNewAccountSheet = true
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
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
        }
        .buttonStyle(.bordered)
    }

    // MARK: - Derived Data

    private var categories: [String] {
        Array(Set(store.accounts.map(\.category))).sorted()
    }

    private var filteredAccounts: [TrackedAccount] {
        store.sortedAccounts.filter { account in
            let matchesFilter: Bool
            switch selectedFilter {
            case .all:
                matchesFilter = true
            case .pinned:
                matchesFilter = account.isPinnedToMenuBar
            case .attention:
                let status = store.snapshots[account.id]?.status
                matchesFilter = account.isEnabled && status != nil && status != .ok
            case .category(let cat):
                matchesFilter = account.category == cat
            }

            guard matchesFilter else { return false }
            let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !query.isEmpty else { return true }
            return account.displayName.localizedCaseInsensitiveContains(query)
                || account.hostDisplay.localizedCaseInsensitiveContains(query)
                || account.category.localizedCaseInsensitiveContains(query)
        }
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

private struct DashboardAccountRow: View {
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
                    size: 20,
                    inset: 0.04,
                    tint: CreditBarTheme.iconInk
                )
                .frame(width: 26, height: 26)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(account.displayName)
                            .font(.system(size: 14, weight: .semibold))
                            .lineLimit(1)
                        if account.isPinnedToMenuBar {
                            Image(systemName: "pin.fill")
                                .font(.system(size: 9))
                                .foregroundStyle(.secondary)
                        }
                        if !account.isEnabled {
                            Text("Paused")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    HStack(spacing: 6) {
                        StatusDot(status: snapshot?.status, size: 6)
                        Text(snapshot?.isError == true ? (snapshot?.errorMessage ?? "Error") : account.hostDisplay)
                            .font(.caption)
                            .foregroundStyle(snapshot?.isError == true ? CreditBarTheme.danger : .secondary)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 8)

                if history.count >= 2 {
                    Chart(history) { pt in
                        LineMark(
                            x: .value("T", pt.timestamp),
                            y: .value("Bal", pt.remaining)
                        )
                        .foregroundStyle(CreditBarTheme.color(for: snapshot?.status))
                        .lineStyle(StrokeStyle(lineWidth: 1.5))
                        .interpolationMethod(.monotone)
                    }
                    .chartXAxis(.hidden)
                    .chartYAxis(.hidden)
                    .frame(width: 68, height: 26)
                }

                VStack(alignment: .trailing, spacing: 3) {
                    if isRefreshing {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Text(BalanceFormatter.format(snapshot?.remaining, currency: currency))
                            .font(.system(size: 16, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(snapshot?.isError == true ? CreditBarTheme.danger : .primary)
                    }

                    Text(secondaryMetricText)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                .frame(minWidth: 96, alignment: .trailing)
            }

            if let fraction = snapshot?.remainingFraction(referenceBudget: account.referenceBudget) {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.primary.opacity(0.07))
                        Capsule()
                            .fill(CreditBarTheme.color(for: snapshot?.status))
                            .frame(width: max(4, geo.size.width * fraction))
                    }
                }
                .frame(height: 3)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isSelected ? CreditBarTheme.healthy.opacity(0.09) : Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(
                    isSelected ? CreditBarTheme.healthy.opacity(0.45) : Color.primary.opacity(0.08),
                    lineWidth: 1
                )
        )
        .contentShape(Rectangle())
        .onTapGesture(perform: onSelect)
        .contextMenu {
            Button("Refresh now", action: onRefresh)
            Button("Edit endpoint & key…", action: onEdit)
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
