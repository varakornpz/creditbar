import AppKit
import SwiftUI
import Charts
import CreditBarCore

private enum HistoryRangeOption: Int, CaseIterable, Identifiable {
    case week = 7
    case month = 30

    var id: Int { rawValue }
    var label: String {
        switch self {
        case .week: return "7D"
        case .month: return "30D"
        }
    }
}

/// Full-width Provider Analytics & Diagnostics view occupying the right pane of the 2-column Dashboard.
struct AccountDetailPanel: View {
    @Environment(CreditBarStore.self) private var store
    let account: TrackedAccount
    let onEdit: () -> Void
    let onRequestDelete: () -> Void

    private enum InlineField: Hashable {
        case lowAlert
        case refBudget
    }

    private struct WindowControlOption: Identifiable {
        let id: String
        let title: String
    }

    @State private var showAlertsDrawer = false
    @State private var showDiagnosticsDrawer = false
    @State private var historyRange: HistoryRangeOption = .month
    @State private var hoveredPoint: BalanceHistoryPoint?
    @State private var copiedBalance = false
    @State private var lowAlertDraft: String = ""
    @State private var refBudgetDraft: String = ""
    @State private var savedThresholdPulse = false
    @FocusState private var focusedField: InlineField?

    private var snapshot: BalanceSnapshot? { store.snapshots[account.id] }
    private var history: [BalanceHistoryPoint] {
        let targetCurrency = currency.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return store.historyPoints(for: account.id, days: historyRange.rawValue)
            .filter { $0.currency.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() == targetCurrency }
    }
    private var burnRate: Double? { store.dailyBurnRate(for: account.id) }
    private var runwayDays: Int? { store.estimatedDaysRemaining(for: account.id) }
    private var preset: ProviderPreset? { store.allPresets.first { $0.id == account.presetID } }
    private var currency: String { snapshot?.currency ?? account.defaultCurrency }

    private var docsURL: URL? {
        let raw = account.isSubscription ? account.subscriptionProvider?.docsURL : preset?.docsURL
        guard let raw, let url = URL(string: raw) else { return nil }
        return url
    }

    private var docsLabel: String {
        if account.isSubscription { return "Usage & Plan" }
        return account.isAdminCostTracker ? "Admin Keys" : "Top up"
    }

    private var windowOptions: [WindowControlOption] {
        if let live = snapshot?.quotaWindows, !live.isEmpty {
            return live.map { WindowControlOption(id: $0.id, title: $0.displayTitle) }
        }
        if let provider = account.subscriptionProvider {
            return provider.defaultQuotaWindowSpecs.map { WindowControlOption(id: $0.id, title: $0.title) }
        }
        return [
            WindowControlOption(id: "session", title: "5h Session"),
            WindowControlOption(id: "weekly", title: "Weekly")
        ]
    }

    private var activeWindowIDs: Set<String> {
        let hidden = Set(account.hiddenQuotaWindowIDs)
        let visible = windowOptions.filter { !hidden.contains($0.id) }
        if visible.isEmpty, let first = windowOptions.first {
            return [first.id]
        }
        return Set(visible.map(\.id))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                heroHeaderBlock

                if account.isSubscription {
                    subscriptionKPIStrip
                    subscriptionQuotasCard
                    subscriptionAlertsDisclosure
                } else {
                    apiKPIStrip
                    apiBudgetProgressCard
                    historyChartCard
                    apiAlertsDisclosure
                }

                diagnosticsDisclosure
            }
            .padding(22)
            .frame(maxWidth: 960, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .top)
            .suppressAppKitScrollBars()
        }
        .cleanScrollIndicators()
        .clipped()
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear {
            syncInlineDrafts()
            showDiagnosticsDrawer = (snapshot?.isError == true)
        }
        .onDisappear {
            commitActiveThresholdDraftIfNeeded()
        }
        .onChange(of: focusedField) { oldValue, newValue in
            if oldValue != nil && oldValue != newValue {
                commitActiveThresholdDraftIfNeeded()
            }
        }
        .onChange(of: account.id) { _, _ in
            hoveredPoint = nil
            copiedBalance = false
            savedThresholdPulse = false
            focusedField = nil
            showAlertsDrawer = false
            showDiagnosticsDrawer = (snapshot?.isError == true)
            syncInlineDrafts()
        }
        .onChange(of: snapshot?.status) { _, newStatus in
            if let newStatus, newStatus == .authError || newStatus == .parseError || newStatus == .networkError {
                showDiagnosticsDrawer = true
            }
        }
        .onChange(of: account.lowBalanceThreshold) { _, _ in syncInlineDrafts() }
        .onChange(of: account.referenceBudget) { _, _ in syncInlineDrafts() }
    }

    // MARK: - Full-Width Hero Header (Identity + Slim 1-Row Action Bar)

    private var heroHeaderBlock: some View {
        HStack(alignment: .center, spacing: 14) {
            ProviderMarkView(
                account: account,
                size: 28,
                inset: 0.04,
                tint: account.isEnabled ? CreditBarTheme.iconInk : .secondary
            )
            .frame(width: 34, height: 34)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 7) {
                    Text(account.displayName)
                        .font(.system(size: 20, weight: .semibold))
                        .lineLimit(1)

                    if store.preferences.showPlanBadge, let plan = snapshot?.planName, !plan.isEmpty {
                        Text(plan)
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Color.primary.opacity(0.07)))
                    } else if account.isAdminCostTracker {
                        Text("Admin Costs")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Color.primary.opacity(0.07)))
                    }

                    if !account.isEnabled {
                        Text("Hidden")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.tertiary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Color.primary.opacity(0.05)))
                    }
                }

                HStack(spacing: 6) {
                    StatusDot(status: snapshot?.status, size: 6.5)
                    Text(CreditBarTheme.statusLabel(for: snapshot?.status, isSubscription: account.isSubscription))
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Text("·")
                        .foregroundStyle(.tertiary)

                    let showEmail = store.preferences.showAccountEmail && (account.accountEmail?.isEmpty == false)
                    Text(
                        account.isSubscription
                            ? (showEmail
                                ? account.accountEmail!
                                : (account.subscriptionProvider?.authModeLabel(for: account.subscriptionAuthMode ?? .oauth)
                                    ?? account.subscriptionAuthMode?.label
                                    ?? "Subscription"))
                            : account.hostDisplay
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                    if account.isSubscription,
                       showEmail,
                       let auth = account.subscriptionProvider?.authModeLabel(for: account.subscriptionAuthMode ?? .oauth) {
                        Text("· \(auth)")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }

                    if account.isPinnedToMenuBar {
                        HStack(spacing: 3) {
                            Text("·")
                                .foregroundStyle(.tertiary)
                            Image(systemName: "pin.fill")
                                .font(.system(size: 8.5))
                                .foregroundStyle(.secondary)
                            Text("Pinned")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .fixedSize()
                    }
                }
            }

            Spacer(minLength: 10)

            HStack(spacing: 7) {
                Button {
                    Task { await store.refreshAccount(id: account.id) }
                } label: {
                    RefreshActionIcon(
                        isRefreshing: store.refreshingAccountIDs.contains(account.id),
                        font: .system(size: 12, weight: .medium),
                        frameSize: 15
                    )
                }
                .buttonStyle(.bordered)
                .controlSize(.regular)
                .disabled(store.refreshingAccountIDs.contains(account.id))
                .help("Refresh \(account.displayName)")

                Button(action: onEdit) {
                    Label(account.isSubscription ? "Edit Auth…" : "Edit…", systemImage: "slider.horizontal.3")
                }
                .buttonStyle(.bordered)
                .fixedSize()

                if let docsURL {
                    Link(destination: docsURL) {
                        Label(docsLabel, systemImage: "arrow.up.right")
                    }
                    .buttonStyle(.bordered)
                    .fixedSize()
                }

                Menu {
                    Button {
                        store.togglePin(for: account.id)
                    } label: {
                        Label(
                            account.isPinnedToMenuBar ? "Unpin from Menu Bar" : "Pin to Menu Bar",
                            systemImage: account.isPinnedToMenuBar ? "pin.slash" : "pin"
                        )
                    }

                    Button {
                        store.toggleEnabled(for: account.id)
                    } label: {
                        Label(
                            account.isEnabled ? "Hide from Popover & Widgets" : "Show in Popover & Widgets",
                            systemImage: account.isEnabled ? "eye.slash" : "eye"
                        )
                    }

                    #if CREDITBAR_DEMO
                    if store.isDemoMode {
                        Divider()
                        if account.isSubscription {
                            Button {
                                store.simulateDemoQuotaReset(accountID: account.id)
                            } label: {
                                Label("Simulate Quota Reset", systemImage: "arrow.counterclockwise")
                            }
                        } else {
                            Button {
                                store.simulateDemoTopUp(accountID: account.id, amount: 10.0)
                            } label: {
                                Label("Simulate +$10 Top-Up", systemImage: "plus.circle")
                            }
                        }
                    }
                    #endif

                    Divider()

                    Button(role: .destructive, action: onRequestDelete) {
                        Label("Remove Provider…", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis")
                        .frame(width: 16, height: 16)
                }
                .menuStyle(.borderedButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("More actions")
            }
        }
    }

    // MARK: - Subscription KPI Strip (3-Up Full Width)

    private var subscriptionKPIStrip: some View {
        let windows = account.visibleQuotaWindows(from: snapshot?.quotaWindows)
        let metricStyle = store.preferences.quotaMetricStyle
        let tightest = windows.min(by: { $0.remainingPercent < $1.remainingPercent })
        let lowThreshold = account.lowBalanceThreshold
        let soonest = windows
            .compactMap { w -> (QuotaWindow, Date)? in
                guard let d = w.resetsAt, d > Date() else { return nil }
                return (w, d)
            }
            .min { $0.1 < $1.1 }

        return HStack(spacing: 12) {
            // KPI 1: Tightest Quota
            kpiCard(title: "Tightest Quota") {
                if let tightest {
                    let isLow = lowThreshold.map { tightest.remainingPercent <= $0 } ?? false
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Text(BalanceFormatter.formatPercent(tightest.displayedPercent(style: metricStyle)))
                            .font(.system(size: 24, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(
                                tightest.remainingPercent <= 0.5
                                    ? CreditBarTheme.danger
                                    : (isLow ? CreditBarTheme.warning : .primary)
                            )
                        Text(metricStyle.shortSuffix)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Text(tightest.displayTitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                } else {
                    Text("—")
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Text("Waiting for sync")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
            }

            // KPI 2: Soonest Reset
            kpiCard(title: "Soonest Reset") {
                if let soonest,
                   store.preferences.showResetCountdown,
                   let countdown = BalanceFormatter.compactResetCountdown(until: soonest.1) {
                    Text(countdown)
                        .font(.system(size: 24, weight: .semibold))
                        .monospacedDigit()
                    if let exact = BalanceFormatter.exactResetTime(soonest.1) {
                        Text("\(soonest.0.displayTitle) · \(exact)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                            .lineLimit(1)
                    } else {
                        Text(soonest.0.displayTitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                } else if let soonest,
                          let exact = BalanceFormatter.exactResetTime(soonest.1) {
                    Text(exact)
                        .font(.system(size: 22, weight: .semibold))
                        .monospacedDigit()
                        .lineLimit(1)
                    Text(soonest.0.displayTitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                } else {
                    Text("—")
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Text("No active reset timer")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
            }

            // KPI 3: Extra Usage OR Pace Summary
            let visibleExtraSpend: String? = {
                guard account.showExtraSpend, store.preferences.showExtraSpend,
                      let extra = snapshot?.extraSpendText, !extra.isEmpty else {
                    return nil
                }
                return extra
            }()
            kpiCard(title: visibleExtraSpend != nil ? "Additional Usage" : "Quota Pace") {
                if let extra = visibleExtraSpend {
                    Text(extra)
                        .font(.system(size: 20, weight: .semibold))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                    Text("Overage / extra spend")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else if let tightest, let pace = tightest.paceStatus() {
                    Text(pace.label)
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(pace == .fastPace ? CreditBarTheme.warning : .primary)
                    Text(paceCountdownSummary(for: tightest))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .help(paceTooltip(for: tightest, metricStyle: metricStyle))
                } else {
                    Text("\(windows.count)")
                        .font(.system(size: 24, weight: .semibold))
                        .monospacedDigit()
                    Text("Visible quota window\(windows.count == 1 ? "" : "s")")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    // MARK: - Hero Subscription Quotas & Pacing Card

    private var subscriptionQuotasCard: some View {
        let metricStyle = store.preferences.quotaMetricStyle
        let lowThreshold = account.lowBalanceThreshold

        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Usage Quotas & Reset Schedule")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if let windows = snapshot?.quotaWindows,
                   windows.contains(where: { $0.elapsedFraction() != nil }) {
                    HStack(spacing: 5) {
                        Rectangle()
                            .fill(Color.primary.opacity(0.45))
                            .frame(width: 2, height: 10)
                        Text("Clock pace marker")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                    .help("Vertical marker shows expected quota level based on how much of the reset window has elapsed.")
                }
            }

            if let windows = snapshot?.quotaWindows, !windows.isEmpty {
                VStack(alignment: .leading, spacing: 16) {
                    ForEach(windows) { window in
                        let isHidden = account.hiddenQuotaWindowIDs.contains(window.id)
                        let primaryPct = BalanceFormatter.formatPercent(window.displayedPercent(style: metricStyle))
                        let secondaryPct = metricStyle == .used
                            ? "\(BalanceFormatter.formatPercent(window.remainingPercent)) left"
                            : "\(BalanceFormatter.formatPercent(window.usedPercent)) used"
                        let pace = window.paceStatus()

                        VStack(alignment: .leading, spacing: 6) {
                            HStack(alignment: .firstTextBaseline, spacing: 7) {
                                Text(window.displayTitle)
                                    .font(.body.weight(.medium))
                                    .foregroundStyle(isHidden ? .secondary : .primary)

                                if isHidden {
                                    Text("Hidden on Bar")
                                        .font(.system(size: 9.5, weight: .medium))
                                        .foregroundStyle(.tertiary)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 1.5)
                                        .background(Capsule().fill(Color.primary.opacity(0.06)))
                                } else if let pace, !(window.usedPercent < 0.5 && (window.elapsedFraction() ?? 0) < 0.10) {
                                    Text(pace.label)
                                        .font(.system(size: 9.5, weight: .medium))
                                        .foregroundStyle(pace == .fastPace ? CreditBarTheme.warning : .secondary)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 1.5)
                                        .background(
                                            Capsule().fill(
                                                pace == .fastPace
                                                    ? CreditBarTheme.warning.opacity(0.14)
                                                    : Color.primary.opacity(0.06)
                                            )
                                        )
                                        .help(paceTooltip(for: window, metricStyle: metricStyle))
                                }

                                Spacer()

                                let isLow = lowThreshold.map { window.remainingPercent <= $0 } ?? false
                                Text("\(primaryPct) \(metricStyle.shortSuffix)")
                                    .font(.body.weight(.semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(
                                        window.remainingPercent <= 0.5
                                            ? CreditBarTheme.danger
                                            : (isLow ? CreditBarTheme.warning : .primary)
                                    )
                            }

                            QuotaBarWithPace(
                                fraction: window.displayedFraction(style: metricStyle),
                                paceMarkerFraction: window.elapsedFraction().map {
                                    metricStyle == .used ? $0 : (1.0 - $0)
                                },
                                fillColor: CreditBarTheme.quotaGaugeColor(
                                    remainingPercent: window.remainingPercent,
                                    lowThreshold: lowThreshold,
                                    style: store.preferences.gaugeColorStyle
                                ),
                                height: 7,
                                opacity: isHidden ? 0.45 : 1.0
                            )
                            .help(paceTooltip(for: window, metricStyle: metricStyle))

                            HStack(spacing: 6) {
                                Text(secondaryPct)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                                if let detail = window.detailText, !detail.isEmpty {
                                    Text("· \(detail)")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 8)
                                if store.preferences.showResetCountdown,
                                   let resetLabel = BalanceFormatter.resetCountdown(until: window.resetsAt) {
                                    if let exact = BalanceFormatter.exactResetTime(window.resetsAt) {
                                        Text("\(resetLabel) · \(exact)")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .monospacedDigit()
                                    } else {
                                        Text(resetLabel)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .monospacedDigit()
                                    }
                                } else if !store.preferences.showResetCountdown,
                                          let exact = BalanceFormatter.exactResetTime(window.resetsAt) {
                                    Text(exact)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .monospacedDigit()
                                }
                            }
                        }
                    }
                }
            } else if snapshot?.isError == true {
                let isNetwork = snapshot?.status == .networkError
                errorCallout(
                    snapshot?.errorMessage ?? "Authentication error",
                    actionTitle: isNetwork ? "Retry" : (snapshot?.status == .authError ? "Sign in again" : "Edit provider"),
                    action: {
                        if isNetwork {
                            Task { await store.refreshAccount(id: account.id) }
                        } else {
                            onEdit()
                        }
                    }
                )
            } else {
                Text("No quota data synced yet. Click Refresh or Edit Auth to sign in.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .hairlineSurface(cornerRadius: 10)
    }

    // MARK: - API Credit KPI Strip (3-Up Full Width)

    private var apiKPIStrip: some View {
        let formattedBalance = BalanceFormatter.format(snapshot?.remaining, currency: currency)
        let utcDayOfMonth: Int = {
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
            return max(cal.component(.day, from: snapshot?.fetchedAt ?? Date()), 1)
        }()

        return HStack(spacing: 12) {
            // KPI 1: Primary Balance / MTD Spend + Copy
            kpiCard(
                title: account.isSpendOnlyTracker
                    ? "Month-to-Date Spend"
                    : (account.isAdminCostTracker ? "Est. Remaining (Monthly)" : "Remaining Balance"),
                trailing: {
                    if snapshot?.remaining != nil {
                        HoverUtilityButton(helpText: copiedBalance ? "Copied" : (account.isSpendOnlyTracker ? "Copy MTD spend" : "Copy balance")) {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString("\(formattedBalance) \(currency)", forType: .string)
                            copiedBalance = true
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
                                copiedBalance = false
                            }
                        } label: {
                            Image(systemName: copiedBalance ? "checkmark" : "doc.on.doc")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(copiedBalance ? CreditBarTheme.healthy : .secondary)
                        }
                    }
                }
            ) {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text(formattedBalance)
                        .font(.system(size: 24, weight: .semibold))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                    Text(currency)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text(
                    account.isSpendOnlyTracker
                        ? "Current UTC month cumulative"
                        : (account.isAdminCostTracker ? "Monthly budget minus MTD spend" : account.category)
                )
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }

            // KPI 2: 7-Day Pace OR Avg Daily MTD
            kpiCard(title: account.isSpendOnlyTracker ? "Avg. Daily (MTD)" : "7-Day Burn Pace") {
                if account.isSpendOnlyTracker {
                    if let spend = snapshot?.used ?? snapshot?.remaining {
                        Text("\(BalanceFormatter.format(spend / Double(utcDayOfMonth), currency: currency))/day")
                            .font(.system(size: 22, weight: .semibold))
                            .monospacedDigit()
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                        Text("Across \(utcDayOfMonth) UTC day\(utcDayOfMonth == 1 ? "" : "s")")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("—")
                            .font(.system(size: 24, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Text("Collecting data")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                } else if let rate = burnRate {
                    Text("-\(BalanceFormatter.format(rate, currency: currency))/day")
                        .font(.system(size: 22, weight: .semibold))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                    Text("7-day rolling spend")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Text("—")
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Text("Needs 2+ syncs over time")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
            }

            // KPI 3: Est. Runway OR Monthly Budget
            kpiCard(
                title: account.isSpendOnlyTracker ? "Monthly Budget" : "Estimated Runway",
                trailing: {
                    if account.isSpendOnlyTracker {
                        AccentLinkButton("Set…") {
                            withAnimation(.easeInOut(duration: 0.16)) {
                                showAlertsDrawer = true
                            }
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
                                focusedField = .refBudget
                            }
                        }
                    }
                }
            ) {
                if account.isSpendOnlyTracker {
                    Text("Not set")
                        .font(.system(size: 22, weight: .medium))
                        .foregroundStyle(.secondary)
                    Text("Add a monthly cap to track remaining")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                } else if let days = runwayDays {
                    Text(days > 365 ? ">1 year" : "~\(days) days")
                        .font(.system(size: 24, weight: .semibold))
                        .monospacedDigit()
                    Text("At current 7-day pace")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Text("—")
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Text(account.lowBalanceThreshold.map { "Low alert at \(BalanceFormatter.format($0, currency: currency, compact: true))" } ?? "No low alert set")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }
        }
    }

    // MARK: - Optional Wide Budget / Error Strip for API Credits

    @ViewBuilder
    private var apiBudgetProgressCard: some View {
        let ceiling = snapshot?.ceiling(referenceBudget: account.referenceBudget) ?? .none
        let hasError = snapshot?.isError == true

        if ceiling != .none || hasError {
            VStack(alignment: .leading, spacing: 10) {
                switch ceiling {
                case .apiTotal(let total):
                    if let fraction = snapshot?.remainingFraction(referenceBudget: nil) {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(account.isAdminCostTracker ? "Monthly Budget Utilization" : "Credit Limit Utilization")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Text("\(Int((fraction * 100).rounded()))% remaining")
                                    .font(.caption.weight(.semibold))
                                    .monospacedDigit()
                            }
                            QuotaBarWithPace(
                                fraction: fraction,
                                paceMarkerFraction: nil,
                                fillColor: CreditBarTheme.gaugeColor(for: snapshot?.status, style: store.preferences.gaugeColorStyle),
                                height: 6.5
                            )
                            HStack {
                                if let used = snapshot?.used {
                                    Text("Used \(BalanceFormatter.format(used, currency: currency))")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .monospacedDigit()
                                }
                                Spacer()
                                Text(
                                    account.isAdminCostTracker
                                        ? "Monthly budget \(BalanceFormatter.format(total, currency: currency))"
                                        : "Loaded / Limit \(BalanceFormatter.format(total, currency: currency))"
                                )
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                            }
                        }
                    }
                case .referenceBudget(let ref):
                    if let fraction = snapshot?.remainingFraction(referenceBudget: ref) {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("Reference Budget")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Text("\(Int((fraction * 100).rounded()))% of \(BalanceFormatter.format(ref, currency: currency))")
                                    .font(.caption.weight(.semibold))
                                    .monospacedDigit()
                            }
                            QuotaBarWithPace(
                                fraction: fraction,
                                paceMarkerFraction: nil,
                                fillColor: CreditBarTheme.gaugeColor(for: snapshot?.status, style: store.preferences.gaugeColorStyle),
                                height: 6.5
                            )
                        }
                    }
                case .none:
                    EmptyView()
                }

                if let error = snapshot?.errorMessage, hasError {
                    let isNetwork = snapshot?.status == .networkError
                    let actionLabel: String? = switch snapshot?.status {
                    case .parseError: "Fix JSONPath"
                    case .authError: "Update key"
                    case .networkError: "Retry"
                    default: nil
                    }
                    errorCallout(error, actionTitle: actionLabel) {
                        if isNetwork {
                            Task { await store.refreshAccount(id: account.id) }
                        } else {
                            onEdit()
                        }
                    }
                }
            }
            .padding(14)
            .hairlineSurface(cornerRadius: 10)
        }
    }

    // MARK: - Hero Full-Width Interactive 7D / 30D History Chart (195pt tall!)

    private var periodDeltaSummary: String? {
        guard history.count >= 2,
              let first = history.first?.remaining,
              let last = history.last?.remaining else {
            return nil
        }
        let delta = last - first
        guard abs(delta) >= 0.005 else { return "No change" }
        let sign = delta >= 0 ? "+" : "-"
        let formatted = "\(sign)\(BalanceFormatter.format(abs(delta), currency: currency))"
        if first > 0.01 {
            let pct = Int(((delta / first) * 100).rounded())
            let pctSign = pct > 0 ? "+" : ""
            return "\(formatted) (\(pctSign)\(pct)%)"
        }
        return formatted
    }

    private var historyChartCard: some View {
        let chartColor = CreditBarTheme.gaugeColor(for: snapshot?.status, style: store.preferences.gaugeColorStyle)
        let thresholdLine: Double? = (!account.isSpendOnlyTracker) ? account.lowBalanceThreshold : nil

        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                if let hovered = hoveredPoint {
                    Text("\(Self.chartDateFormatter.string(from: hovered.timestamp)) · \(BalanceFormatter.format(hovered.remaining, currency: currency))")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .monospacedDigit()
                        .lineLimit(1)
                } else {
                    Text(account.isSpendOnlyTracker ? "Spend History" : "Balance History")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                    if let deltaText = periodDeltaSummary {
                        Text("· \(deltaText)")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }

                Spacer(minLength: 8)

                Picker("Range", selection: $historyRange) {
                    ForEach(HistoryRangeOption.allCases) { option in
                        Text(option.label).tag(option)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .controlSize(.small)
                .frame(width: 92)
            }

            if history.count >= 2 {
                Chart {
                    ForEach(history) { point in
                        AreaMark(
                            x: .value("Date", point.timestamp),
                            y: .value("Balance", point.remaining)
                        )
                        .foregroundStyle(
                            LinearGradient(
                                colors: [chartColor.opacity(0.18), chartColor.opacity(0.0)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .interpolationMethod(.monotone)

                        LineMark(
                            x: .value("Date", point.timestamp),
                            y: .value("Balance", point.remaining)
                        )
                        .foregroundStyle(chartColor)
                        .lineStyle(StrokeStyle(lineWidth: 2.0))
                        .interpolationMethod(.monotone)
                    }

                    if let threshold = thresholdLine, threshold > 0 {
                        RuleMark(y: .value("Low Alert", threshold))
                            .foregroundStyle(CreditBarTheme.warning.opacity(0.65))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                            .annotation(position: .top, alignment: .trailing) {
                                Text("Alert \(BalanceFormatter.format(threshold, currency: currency, compact: true))")
                                    .font(.system(size: 9.5, weight: .medium))
                                    .foregroundStyle(CreditBarTheme.warning)
                                    .monospacedDigit()
                            }
                    }

                    if let hovered = hoveredPoint {
                        RuleMark(x: .value("Selected", hovered.timestamp))
                            .foregroundStyle(Color.primary.opacity(0.25))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))

                        PointMark(
                            x: .value("Selected", hovered.timestamp),
                            y: .value("Balance", hovered.remaining)
                        )
                        .symbolSize(44)
                        .foregroundStyle(chartColor)
                    }
                }
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: 6)) { _ in
                        AxisGridLine()
                        AxisTick()
                        AxisValueLabel(format: .dateTime.day().month(.abbreviated), collisionResolution: .greedy)
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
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
                                        hoveredPoint = nil
                                        return
                                    }
                                    hoveredPoint = nearestHistoryPoint(to: date)
                                case .ended:
                                    hoveredPoint = nil
                                }
                            }
                    }
                }
                .frame(height: 195)
            } else {
                HStack(spacing: 8) {
                    Image(systemName: "chart.xyaxis.line")
                        .foregroundStyle(.tertiary)
                    Text(
                        historyRange == .week
                            ? "Fewer than two syncs recorded in the last 7 days."
                            : "History chart appears after two or more balance syncs."
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 16)
            }
        }
        .padding(16)
        .hairlineSurface(cornerRadius: 10)
    }

    // MARK: - Collapsed-by-Default Alerts & Visibility Disclosures

    private var subscriptionAlertsSummary: String {
        let alertText = account.lowBalanceThreshold.map { "Low alert \(Int($0.rounded()))%" } ?? "Alert off"
        let visibleCount = activeWindowIDs.count
        return "\(alertText) · \(visibleCount) of \(windowOptions.count) windows"
    }

    private var subscriptionAlertsDisclosure: some View {
        let showsExtraSpendToggle = (account.subscriptionProvider?.supportsExtraSpend ?? false) || snapshot?.extraSpendText != nil

        return FullRowDisclosure(
            title: "Alerts & Visibility",
            collapsedSummary: savedThresholdPulse ? "Saved" : subscriptionAlertsSummary,
            cardStyle: true,
            isExpanded: $showAlertsDrawer
        ) {
            VStack(spacing: 10) {
                HStack(spacing: 12) {
                    Text("Low quota alert")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    if savedThresholdPulse {
                        Label("Saved", systemImage: "checkmark")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(CreditBarTheme.healthy)
                    }
                    TextField("Off", text: $lowAlertDraft)
                        .textFieldStyle(.roundedBorder)
                        .font(.caption.monospacedDigit())
                        .multilineTextAlignment(.trailing)
                        .frame(width: 56)
                        .focused($focusedField, equals: .lowAlert)
                        .onSubmit {
                            commitSubscriptionThreshold()
                            focusedField = nil
                        }
                    Text("%")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if windowOptions.count > 1 {
                    Divider().opacity(0.5)
                    HStack {
                        Text("Visible windows on Bar & Widgets")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        if !account.hiddenQuotaWindowIDs.isEmpty {
                            AccentLinkButton("Show all") {
                                store.resetQuotaWindowVisibility(accountID: account.id)
                            }
                        }
                    }

                    ForEach(windowOptions) { option in
                        let isOn = activeWindowIDs.contains(option.id)
                        let isLast = isOn && activeWindowIDs.count == 1
                        HStack {
                            Text(option.title)
                                .font(.caption)
                            Spacer()
                            Toggle("", isOn: Binding(
                                get: { isOn },
                                set: { newValue in
                                    guard !(isLast && !newValue) else { return }
                                    store.setQuotaWindowVisibility(
                                        accountID: account.id,
                                        windowID: option.id,
                                        isVisible: newValue
                                    )
                                }
                            ))
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.mini)
                            .disabled(isLast)
                        }
                    }
                }

                if showsExtraSpendToggle {
                    Divider().opacity(0.5)
                    HStack {
                        Text("Show extra usage spend")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Toggle("", isOn: Binding(
                            get: { account.showExtraSpend },
                            set: { store.setShowExtraSpend(accountID: account.id, show: $0) }
                        ))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                    }
                }
            }
        }
    }

    private var apiAlertsSummary: String {
        let lowText = account.lowBalanceThreshold.map { "Low \(BalanceFormatter.format($0, currency: currency, compact: true))" } ?? "Alert off"
        let budgetText = account.referenceBudget.map { "Budget \(BalanceFormatter.format($0, currency: currency, compact: true))" } ?? "No budget"
        return "\(lowText) · \(budgetText)"
    }

    private var apiAlertsDisclosure: some View {
        FullRowDisclosure(
            title: "Alerts & Budget",
            collapsedSummary: savedThresholdPulse ? "Saved" : apiAlertsSummary,
            cardStyle: true,
            isExpanded: $showAlertsDrawer
        ) {
            VStack(spacing: 10) {
                HStack(spacing: 10) {
                    Text("Low alert")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    if savedThresholdPulse {
                        Label("Saved", systemImage: "checkmark")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(CreditBarTheme.healthy)
                    }
                    TextField("Off", text: $lowAlertDraft)
                        .textFieldStyle(.roundedBorder)
                        .font(.caption.monospacedDigit())
                        .multilineTextAlignment(.trailing)
                        .frame(width: 72)
                        .focused($focusedField, equals: .lowAlert)
                        .onSubmit {
                            commitAPIThresholds()
                            focusedField = nil
                        }
                    Text(currency)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .frame(width: 30, alignment: .leading)
                }

                HStack(spacing: 10) {
                    Text(account.isAdminCostTracker ? "Monthly budget" : "Ref. budget")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    TextField("Optional", text: $refBudgetDraft)
                        .textFieldStyle(.roundedBorder)
                        .font(.caption.monospacedDigit())
                        .multilineTextAlignment(.trailing)
                        .frame(width: 72)
                        .focused($focusedField, equals: .refBudget)
                        .onSubmit {
                            commitAPIThresholds()
                            focusedField = nil
                        }
                    Text(currency)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .frame(width: 30, alignment: .leading)
                }

                if !account.isSpendOnlyTracker {
                    Divider().opacity(0.5)
                    HStack {
                        Text("Show daily burn rate")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Toggle("", isOn: Binding(
                            get: { account.showBurnRate },
                            set: { store.setShowBurnRate(accountID: account.id, show: $0) }
                        ))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                    }
                }
            }
        }
    }

    // MARK: - Unified Collapsible Diagnostics & Raw JSON

    private var diagnosticsSummary: String {
        if let code = snapshot?.httpStatusCode {
            return "HTTP \(code) · \(BalanceFormatter.relativeTime(from: snapshot?.fetchedAt))"
        }
        return "Synced \(BalanceFormatter.relativeTime(from: snapshot?.fetchedAt))"
    }

    private var diagnosticsDisclosure: some View {
        FullRowDisclosure(
            title: "Diagnostics & Raw JSON",
            collapsedSummary: diagnosticsSummary,
            cardStyle: true,
            isExpanded: $showDiagnosticsDrawer
        ) {
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 6) {
                    if account.isSubscription {
                        detailRow("Provider", account.subscriptionProvider?.displayName ?? account.displayName)
                        detailRow(
                            "Auth mode",
                            account.subscriptionProvider?.authModeLabel(for: account.subscriptionAuthMode ?? .oauth)
                                ?? account.subscriptionAuthMode?.label
                                ?? "Browser OAuth"
                        )
                        if let email = account.accountEmail, !email.isEmpty {
                            detailRow("Account", email)
                        }
                        detailRow("Last synced", BalanceFormatter.relativeTime(from: snapshot?.fetchedAt))
                    } else {
                        detailRow("Request", "\(account.method.rawValue) \(account.endpointURL)")
                        detailRow("Auth header", account.authHeaderName.isEmpty ? "None" : "\(account.authHeaderName): \(account.authHeaderPrefix)•••")
                        detailRow("Matched path", snapshot?.matchedRemainingPath ?? account.remainingPaths.joined(separator: ", "))
                        detailRow("Last synced", BalanceFormatter.relativeTime(from: snapshot?.fetchedAt))
                    }
                }

                if let raw = snapshot?.rawResponsePreview, !raw.isEmpty {
                    Divider().opacity(0.5)
                    ScrollView([.horizontal, .vertical]) {
                        Text(raw)
                            .font(.system(size: 11, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(10)
                            .suppressAppKitScrollBars()
                    }
                    .cleanScrollIndicators()
                    .frame(maxHeight: 200)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(Color(nsColor: .textBackgroundColor))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(CreditBarTheme.cardBorder, lineWidth: 1)
                    )
                }
            }
        }
    }

    // MARK: - Reusable Layout Helpers

    private func kpiCard<Content: View>(
        title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        kpiCard(title: title, trailing: { EmptyView() }, content: content)
    }

    private func kpiCard<Trailing: View, Content: View>(
        title: String,
        @ViewBuilder trailing: () -> Trailing,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                trailing()
            }
            content()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, minHeight: 88, alignment: .topLeading)
        .hairlineSurface(cornerRadius: 10)
    }

    private func errorCallout(
        _ message: String,
        actionTitle: String? = nil,
        action: (() -> Void)? = nil
    ) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(CreditBarTheme.danger)
                .font(.caption)
            Text(message)
                .font(.caption)
                .foregroundStyle(CreditBarTheme.danger)
            Spacer(minLength: 8)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(CreditBarTheme.danger.opacity(0.09))
        )
    }

    private func paceCountdownSummary(for window: QuotaWindow) -> String {
        let usedPct = BalanceFormatter.formatPercent(window.usedPercent)
        guard let countdown = BalanceFormatter.compactResetCountdown(until: window.resetsAt) else {
            return "\(usedPct) used"
        }
        if countdown == "now" {
            return "\(usedPct) used · resetting soon"
        }
        return "\(usedPct) used · \(countdown) until reset"
    }

    private func paceTooltip(for window: QuotaWindow, metricStyle: QuotaMetricStyle) -> String {
        let usedPct = BalanceFormatter.formatPercent(window.usedPercent)
        let leftPct = BalanceFormatter.formatPercent(window.remainingPercent)
        let baseSummary = paceCountdownSummary(for: window)
        guard let elapsed = window.elapsedFraction() else {
            return "\(window.displayTitle): \(leftPct) left (\(usedPct) used)"
        }
        let timeElapsedPct = Int((elapsed * 100).rounded())
        let expectedLeftPct = max(0, 100 - timeElapsedPct)
        if metricStyle == .used {
            return "\(baseSummary) (\(timeElapsedPct)% through cycle · marker shows expected usage)"
        }
        return "\(baseSummary) (\(timeElapsedPct)% through cycle · marker shows \(expectedLeftPct)% expected left)"
    }

    private func detailRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 88, alignment: .leading)
            Text(value)
                .font(.system(size: 11.5, design: .monospaced))
                .foregroundStyle(.primary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: - Inline State Helpers

    private func syncInlineDrafts() {
        if account.isSubscription {
            lowAlertDraft = account.lowBalanceThreshold.map { String(Int($0.rounded())) } ?? ""
            refBudgetDraft = ""
        } else {
            lowAlertDraft = account.lowBalanceThreshold.map { String(format: "%.2f", $0) } ?? ""
            refBudgetDraft = account.referenceBudget.map { String(format: "%.2f", $0) } ?? ""
        }
    }

    private func commitActiveThresholdDraftIfNeeded() {
        if account.isSubscription {
            commitSubscriptionThreshold()
        } else {
            commitAPIThresholds()
        }
    }

    private func flashSavedPulse() {
        withAnimation(.easeInOut(duration: 0.15)) {
            savedThresholdPulse = true
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
            withAnimation(.easeInOut(duration: 0.2)) {
                savedThresholdPulse = false
            }
        }
    }

    private func commitSubscriptionThreshold() {
        let parsed = BalanceFormatter.parseThresholdInput(lowAlertDraft)
        guard parsed.valid else {
            syncInlineDrafts()
            return
        }
        let normalized = parsed.value.map { min(max($0.rounded(), 1), 99) }
        guard normalized != account.lowBalanceThreshold else {
            syncInlineDrafts()
            return
        }
        store.updateQuickThresholds(accountID: account.id, lowBalanceThreshold: normalized)
        syncInlineDrafts()
        flashSavedPulse()
    }

    private func commitAPIThresholds() {
        let lowParsed = BalanceFormatter.parseThresholdInput(lowAlertDraft)
        let refParsed = BalanceFormatter.parseThresholdInput(refBudgetDraft)
        let lowVal = lowParsed.valid ? lowParsed.value : account.lowBalanceThreshold
        let refVal: Double?
        if refParsed.valid {
            refVal = refParsed.value.flatMap { $0 > 0 ? $0 : nil }
        } else {
            refVal = account.referenceBudget
        }
        guard lowVal != account.lowBalanceThreshold || refVal != account.referenceBudget else {
            syncInlineDrafts()
            return
        }
        store.updateQuickThresholds(
            accountID: account.id,
            lowBalanceThreshold: lowVal,
            referenceBudget: refVal,
            updateReferenceBudget: true
        )
        syncInlineDrafts()
        flashSavedPulse()
    }

    private func nearestHistoryPoint(to date: Date) -> BalanceHistoryPoint? {
        history.min {
            abs($0.timestamp.timeIntervalSince(date)) < abs($1.timestamp.timeIntervalSince(date))
        }
    }

    private static let chartDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "MMM d, HH:mm"
        return f
    }()
}
