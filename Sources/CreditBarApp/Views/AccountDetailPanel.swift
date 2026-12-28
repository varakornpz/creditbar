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

struct AccountDetailPanel: View {
    @Environment(CreditBarStore.self) private var store
    let account: TrackedAccount
    let onEdit: () -> Void

    private enum InlineField: Hashable {
        case lowAlert
        case refBudget
    }

    @State private var showingRawJSON = false
    @State private var showingDeleteConfirm = false
    @State private var historyRange: HistoryRangeOption = .month
    @State private var hoveredPoint: BalanceHistoryPoint?
    @State private var copiedBalance = false
    @State private var lowAlertDraft: String = ""
    @State private var refBudgetDraft: String = ""
    @State private var savedThresholdPulse = false
    @FocusState private var focusedField: InlineField?

    private var snapshot: BalanceSnapshot? { store.snapshots[account.id] }
    private var history: [BalanceHistoryPoint] { store.historyPoints(for: account.id, days: historyRange.rawValue) }
    private var burnRate: Double? { store.dailyBurnRate(for: account.id) }
    private var runwayDays: Int? { store.estimatedDaysRemaining(for: account.id) }
    private var preset: ProviderPreset? { store.allPresets.first { $0.id == account.presetID } }

    var body: some View {
        VStack(spacing: 0) {
            headerBlock
                .padding(.horizontal, 16)
                .padding(.vertical, 12)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if account.isSubscription {
                        subscriptionQuotasBlock
                        subscriptionQuickControlsBlock
                        subscriptionDetailsBlock
                    } else {
                        balanceMetricsBlock
                        historyChartBlock
                        apiQuickControlsBlock
                        endpointDetailsBlock
                    }

                    if let raw = snapshot?.rawResponsePreview, !raw.isEmpty {
                        rawResponseBlock(raw)
                    }
                }
                .padding(16)
                .suppressAppKitScrollBars()
            }
            .cleanScrollIndicators()
            .clipped()

            Divider()

            actionsBlock
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear(perform: syncInlineDrafts)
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
            syncInlineDrafts()
        }
        .onChange(of: account.lowBalanceThreshold) { _, _ in syncInlineDrafts() }
        .onChange(of: account.referenceBudget) { _, _ in syncInlineDrafts() }
        .alert(
            "Remove \(account.displayName)?",
            isPresented: $showingDeleteConfirm
        ) {
            Button("Remove Provider", role: .destructive) {
                store.deleteAccount(id: account.id)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes \(account.displayName), its balance history, and its stored credentials from CreditBar.")
        }
    }

    // MARK: - Header

    private var headerBlock: some View {
        HStack(alignment: .center, spacing: 12) {
            ProviderMarkView(
                account: account,
                size: 24,
                inset: 0.04,
                tint: account.isEnabled ? CreditBarTheme.iconInk : .secondary
            )
            .frame(width: 30, height: 30)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(account.displayName)
                        .font(.headline)
                        .lineLimit(1)
                    if let plan = snapshot?.planName, !plan.isEmpty {
                        Text(plan)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(Capsule().fill(Color.primary.opacity(0.07)))
                    }
                }
                HStack(spacing: 5) {
                    StatusDot(status: snapshot?.status, size: 6.5)
                    Text(CreditBarTheme.statusLabel(for: snapshot?.status, isSubscription: account.isSubscription))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("·")
                        .foregroundStyle(.tertiary)
                    Text(
                        account.isSubscription
                            ? (account.subscriptionProvider?.authModeLabel(for: account.subscriptionAuthMode ?? .oauth)
                                ?? account.subscriptionAuthMode?.label
                                ?? "Subscription")
                            : account.category
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                }
            }

            Spacer(minLength: 4)

            Button {
                Task { await store.refreshAccount(id: account.id) }
            } label: {
                RefreshActionIcon(
                    isRefreshing: store.refreshingAccountIDs.contains(account.id),
                    font: .system(size: 11.5, weight: .medium),
                    frameSize: 14
                )
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(store.refreshingAccountIDs.contains(account.id))
            .help("Refresh now")
        }
    }

    // MARK: - Subscription Quotas (with Exact Reset Schedule)

    private var subscriptionQuotasBlock: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Usage Quotas & Reset Schedule")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)

            if let windows = snapshot?.quotaWindows, !windows.isEmpty {
                let metricStyle = store.preferences.quotaMetricStyle
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(windows) { window in
                        let isHidden = account.hiddenQuotaWindowIDs.contains(window.id)
                        let primaryPct = BalanceFormatter.formatPercent(window.displayedPercent(style: metricStyle))
                        let secondaryPct = metricStyle == .used
                            ? "\(BalanceFormatter.formatPercent(window.remainingPercent)) left"
                            : "\(BalanceFormatter.formatPercent(window.usedPercent)) used"

                        VStack(alignment: .leading, spacing: 5) {
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Text(window.displayTitle)
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(isHidden ? .secondary : .primary)
                                if isHidden {
                                    Text("Hidden")
                                        .font(.system(size: 9, weight: .medium))
                                        .foregroundStyle(.tertiary)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background(Capsule().fill(Color.primary.opacity(0.05)))
                                }
                                Spacer()
                                Text("\(primaryPct) \(metricStyle.shortSuffix)")
                                    .font(.subheadline.weight(.semibold))
                                    .monospacedDigit()
                            }

                            if store.preferences.showProgressBars {
                                GeometryReader { geo in
                                    ZStack(alignment: .leading) {
                                        Capsule().fill(Color.primary.opacity(0.08))
                                        Capsule()
                                            .fill(CreditBarTheme.quotaGaugeColor(
                                                remainingPercent: window.remainingPercent,
                                                lowThreshold: account.lowBalanceThreshold ?? 15.0,
                                                style: store.preferences.gaugeColorStyle
                                            ))
                                            .opacity(isHidden ? 0.45 : 1.0)
                                            .frame(width: max(4, geo.size.width * window.displayedFraction(style: metricStyle)))
                                    }
                                }
                                .frame(height: 5.5)
                            }

                            HStack(spacing: 4) {
                                Text(secondaryPct)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                                if let detail = window.detailText {
                                    Text("· \(detail)")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 4)
                                if store.preferences.showResetCountdown,
                                   let reset = BalanceFormatter.compactResetCountdown(until: window.resetsAt) {
                                    if let exact = BalanceFormatter.exactResetTime(window.resetsAt) {
                                        Text("\(reset) · \(exact)")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                            .monospacedDigit()
                                    } else {
                                        Text("Resets \(reset)")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                            .monospacedDigit()
                                    }
                                }
                            }
                        }
                    }

                    if let extra = snapshot?.extraSpendText, !extra.isEmpty {
                        Divider()
                        HStack {
                            Text("Additional usage")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text(extra)
                                .font(.caption.weight(.medium))
                                .monospacedDigit()
                        }
                    }
                }
            } else if snapshot?.isError == true {
                let isNetworkError = snapshot?.status == .networkError
                errorCallout(
                    snapshot?.errorMessage ?? "Authentication error",
                    actionTitle: isNetworkError
                        ? "Retry"
                        : (snapshot?.status == .authError ? "Sign in again" : "Edit provider"),
                    action: {
                        if isNetworkError {
                            Task { await store.refreshAccount(id: account.id) }
                        } else {
                            onEdit()
                        }
                    }
                )
            } else {
                Text("No quota data synced yet. Click Refresh or Edit to sign in.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .hairlineSurface(cornerRadius: 10)
    }

    // MARK: - Subscription Inline Quick Controls

    private var subscriptionQuickControlsBlock: some View {
        let windows = snapshot?.quotaWindows ?? []
        let activeIDs = Set(account.visibleQuotaWindows(from: windows).map(\.id))
        let showsExtraSpendToggle = (account.subscriptionProvider?.supportsExtraSpend ?? false) || snapshot?.extraSpendText != nil

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Quick Controls")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer()
                if savedThresholdPulse {
                    Label("Saved", systemImage: "checkmark")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(CreditBarTheme.healthy)
                        .transition(.opacity)
                }
            }

            VStack(spacing: 8) {
                HStack {
                    Text("Show in Menu Bar & Widgets")
                        .font(.caption)
                    Spacer()
                    Toggle("", isOn: Binding(
                        get: { account.isEnabled },
                        set: { store.setEnabled(accountID: account.id, isEnabled: $0) }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                }

                if windows.count > 1 {
                    Divider().opacity(0.6)
                    ForEach(windows) { window in
                        let isOn = activeIDs.contains(window.id)
                        let isLast = isOn && activeIDs.count == 1
                        HStack {
                            Text("Show \(window.displayTitle)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Toggle("", isOn: Binding(
                                get: { isOn },
                                set: { newValue in
                                    guard !(isLast && !newValue) else { return }
                                    store.setQuotaWindowVisibility(accountID: account.id, windowID: window.id, isVisible: newValue)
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
                    Divider().opacity(0.6)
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

                Divider().opacity(0.6)

                HStack(spacing: 8) {
                    Text("Low quota alert")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    TextField("15", text: $lowAlertDraft)
                        .textFieldStyle(.roundedBorder)
                        .font(.caption.monospacedDigit())
                        .multilineTextAlignment(.trailing)
                        .frame(width: 52)
                        .focused($focusedField, equals: .lowAlert)
                        .onSubmit {
                            commitSubscriptionThreshold()
                            focusedField = nil
                        }
                    Text("%")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(12)
            .hairlineSurface(cornerRadius: 10)
        }
    }

    private var subscriptionDetailsBlock: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Connection Details")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 6) {
                detailRow("Provider", account.subscriptionProvider?.displayName ?? account.displayName)
                if let plan = snapshot?.planName {
                    detailRow("Plan", plan)
                }
                if let email = account.accountEmail, !email.isEmpty {
                    detailRow("Account", email)
                }
                detailRow(
                    "Auth mode",
                    account.subscriptionProvider?.authModeLabel(for: account.subscriptionAuthMode ?? .oauth)
                        ?? account.subscriptionAuthMode?.label
                        ?? "Browser OAuth"
                )
                detailRow("Last synced", BalanceFormatter.relativeTime(from: snapshot?.fetchedAt))
            }
            .padding(12)
            .hairlineSurface(cornerRadius: 10)
        }
    }

    // MARK: - API Credit Metrics

    private var balanceMetricsBlock: some View {
        let currency = snapshot?.currency ?? account.defaultCurrency
        let formattedBalance = BalanceFormatter.format(snapshot?.remaining, currency: currency)

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(
                    account.isSpendOnlyTracker
                        ? "Month-to-Date Spend"
                        : (account.isAdminCostTracker ? "Est. Remaining (Monthly)" : "Remaining Balance")
                )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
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
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(copiedBalance ? CreditBarTheme.healthy : .secondary)
                    }
                }
            }

            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(formattedBalance)
                    .font(.system(size: 27, weight: .semibold))
                    .monospacedDigit()
                Text(currency)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            let ceiling = snapshot?.ceiling(referenceBudget: account.referenceBudget) ?? .none

            switch ceiling {
            case .apiTotal(let total):
                if let fraction = snapshot?.remainingFraction(referenceBudget: nil) {
                    VStack(alignment: .leading, spacing: 4) {
                        if store.preferences.showProgressBars {
                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(Color.primary.opacity(0.08))
                                    Capsule()
                                        .fill(CreditBarTheme.gaugeColor(for: snapshot?.status, style: store.preferences.gaugeColorStyle))
                                        .frame(width: max(4, geo.size.width * fraction))
                                }
                            }
                            .frame(height: 5)
                        }

                        HStack {
                            if let used = snapshot?.used {
                                Text("Used \(BalanceFormatter.format(used, currency: currency))")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }
                            Spacer()
                            Text(
                                account.isAdminCostTracker
                                    ? "Monthly budget \(BalanceFormatter.format(total, currency: currency))"
                                    : "Loaded / Limit \(BalanceFormatter.format(total, currency: currency))"
                            )
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                    }
                }
            case .referenceBudget(let ref):
                if let fraction = snapshot?.remainingFraction(referenceBudget: ref) {
                    VStack(alignment: .leading, spacing: 4) {
                        if store.preferences.showProgressBars {
                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(Color.primary.opacity(0.08))
                                    Capsule()
                                        .fill(CreditBarTheme.gaugeColor(for: snapshot?.status, style: store.preferences.gaugeColorStyle))
                                        .frame(width: max(4, geo.size.width * fraction))
                                }
                            }
                            .frame(height: 5)
                        }

                        HStack {
                            Text("\(Int((fraction * 100).rounded()))% of reference")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                            Spacer()
                            Text("Ref. budget \(BalanceFormatter.format(ref, currency: currency))")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                    }
                }
            case .none:
                Text(
                    account.isAdminCostTracker
                        ? "Admin cost tracker · set Ref. budget to estimate remaining"
                        : "Prepaid wallet · no fixed cap"
                )
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            if let error = snapshot?.errorMessage {
                let isNetworkError = snapshot?.status == .networkError
                let actionLabel: String? = switch snapshot?.status {
                case .parseError: "Fix JSONPath"
                case .authError: "Update API key"
                case .networkError: "Retry"
                default: nil
                }
                errorCallout(error, actionTitle: actionLabel) {
                    if isNetworkError {
                        Task { await store.refreshAccount(id: account.id) }
                    } else {
                        onEdit()
                    }
                }
            }

            Divider()

            HStack {
                if account.isSpendOnlyTracker {
                    let utcDayOfMonth: Int = {
                        var cal = Calendar(identifier: .gregorian)
                        cal.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
                        return max(cal.component(.day, from: snapshot?.fetchedAt ?? Date()), 1)
                    }()
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Avg. daily (MTD)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        if let spend = snapshot?.used ?? snapshot?.remaining {
                            let avg = spend / Double(utcDayOfMonth)
                            Text("\(BalanceFormatter.format(avg, currency: currency))/day")
                                .font(.subheadline.weight(.medium))
                                .monospacedDigit()
                        } else {
                            Text("Collecting data")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    Spacer()

                    VStack(alignment: .trailing, spacing: 2) {
                        Text("Monthly budget")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Text("Not set")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("7-day pace")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        if let rate = burnRate {
                            Text("\(BalanceFormatter.format(rate, currency: currency))/day")
                                .font(.subheadline.weight(.medium))
                                .monospacedDigit()
                        } else {
                            Text("Collecting data")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    Spacer()

                    VStack(alignment: .trailing, spacing: 2) {
                        Text("Est. runway")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        if let days = runwayDays {
                            Text("~\(days) days")
                                .font(.subheadline.weight(.medium))
                                .monospacedDigit()
                        } else {
                            Text("—")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .padding(14)
        .hairlineSurface(cornerRadius: 10)
    }

    // MARK: - Interactive 7D / 30D Balance History Chart

    private var historyChartBlock: some View {
        let currency = snapshot?.currency ?? account.defaultCurrency
        let chartColor = CreditBarTheme.gaugeColor(for: snapshot?.status, style: store.preferences.gaugeColorStyle)

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                if let hovered = hoveredPoint {
                    Text("\(Self.chartDateFormatter.string(from: hovered.timestamp)) · \(BalanceFormatter.format(hovered.remaining, currency: currency))")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                        .monospacedDigit()
                        .lineLimit(1)
                } else {
                    Text(account.isSpendOnlyTracker ? "Spend History" : "Balance History")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 6)

                Picker("Range", selection: $historyRange) {
                    ForEach(HistoryRangeOption.allCases) { option in
                        Text(option.label).tag(option)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .controlSize(.mini)
                .frame(width: 78)
            }
            .frame(height: 20)

            if history.count >= 2 {
                Chart {
                    ForEach(history) { point in
                        AreaMark(
                            x: .value("Date", point.timestamp),
                            y: .value("Balance", point.remaining)
                        )
                        .foregroundStyle(
                            LinearGradient(
                                colors: [chartColor.opacity(0.16), chartColor.opacity(0.0)],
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
                        .lineStyle(StrokeStyle(lineWidth: 1.75))
                        .interpolationMethod(.monotone)
                    }

                    if let hovered = hoveredPoint {
                        RuleMark(x: .value("Selected", hovered.timestamp))
                            .foregroundStyle(Color.primary.opacity(0.22))
                            .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))

                        PointMark(
                            x: .value("Selected", hovered.timestamp),
                            y: .value("Balance", hovered.remaining)
                        )
                        .symbolSize(34)
                        .foregroundStyle(chartColor)
                    }
                }
                .chartXAxis {
                    AxisMarks(values: .automatic(desiredCount: 3)) { value in
                        AxisGridLine()
                        AxisTick()
                        AxisValueLabel(format: .dateTime.day().month(.abbreviated), collisionResolution: .greedy)
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .leading, values: .automatic(desiredCount: 3))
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
                .frame(height: 126)
                .padding(.leading, 10)
                .padding(.trailing, 18)
                .padding(.vertical, 12)
                .hairlineSurface(cornerRadius: 10)
            } else {
                Text(
                    historyRange == .week
                        ? "Fewer than two balance syncs in the last 7 days."
                        : "History appears after two or more balance syncs."
                )
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .hairlineSurface(cornerRadius: 10)
            }
        }
    }

    // MARK: - API Inline Quick Controls

    private var apiQuickControlsBlock: some View {
        let currency = snapshot?.currency ?? account.defaultCurrency

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Quick Controls")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer()
                if savedThresholdPulse {
                    Label("Saved", systemImage: "checkmark")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(CreditBarTheme.healthy)
                        .transition(.opacity)
                }
            }

            VStack(spacing: 8) {
                HStack {
                    Text("Show in Menu Bar & Widgets")
                        .font(.caption)
                    Spacer()
                    Toggle("", isOn: Binding(
                        get: { account.isEnabled },
                        set: { store.setEnabled(accountID: account.id, isEnabled: $0) }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                }

                Divider().opacity(0.6)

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

                Divider().opacity(0.6)

                HStack(spacing: 8) {
                    Text("Low alert")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    TextField("Off", text: $lowAlertDraft)
                        .textFieldStyle(.roundedBorder)
                        .font(.caption.monospacedDigit())
                        .multilineTextAlignment(.trailing)
                        .frame(width: 68)
                        .focused($focusedField, equals: .lowAlert)
                        .onSubmit {
                            commitAPIThresholds()
                            focusedField = nil
                        }
                    Text(currency)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .frame(width: 28, alignment: .leading)
                }

                HStack(spacing: 8) {
                    Text("Ref. budget")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    TextField("Optional", text: $refBudgetDraft)
                        .textFieldStyle(.roundedBorder)
                        .font(.caption.monospacedDigit())
                        .multilineTextAlignment(.trailing)
                        .frame(width: 68)
                        .focused($focusedField, equals: .refBudget)
                        .onSubmit {
                            commitAPIThresholds()
                            focusedField = nil
                        }
                    Text(currency)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .frame(width: 28, alignment: .leading)
                }
            }
            .padding(12)
            .hairlineSurface(cornerRadius: 10)
        }
    }

    private var endpointDetailsBlock: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Endpoint Configuration")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 6) {
                detailRow("Request", "\(account.method.rawValue) \(account.endpointURL)")
                detailRow("Auth header", account.authHeaderName.isEmpty ? "None" : "\(account.authHeaderName): \(account.authHeaderPrefix)•••")
                detailRow("Matched path", snapshot?.matchedRemainingPath ?? account.remainingPaths.joined(separator: ", "))
                detailRow("Last synced", BalanceFormatter.relativeTime(from: snapshot?.fetchedAt))
            }
            .padding(12)
            .hairlineSurface(cornerRadius: 10)
        }
    }

    // MARK: - Shared Helpers

    private func errorCallout(
        _ message: String,
        actionTitle: String? = nil,
        action: (() -> Void)? = nil
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(CreditBarTheme.danger)
                    .font(.caption)
                Text(message)
                    .font(.caption)
                    .foregroundStyle(CreditBarTheme.danger)
            }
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

    private func detailRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 82, alignment: .leading)
            Text(value)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.primary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func rawResponseBlock(_ raw: String) -> some View {
        FullRowDisclosure(
            title: "Last JSON Response",
            cardStyle: false,
            isExpanded: $showingRawJSON
        ) {
            ScrollView([.horizontal, .vertical]) {
                Text(raw)
                    .font(.system(size: 11, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .suppressAppKitScrollBars()
            }
            .cleanScrollIndicators()
            .frame(maxHeight: 160)
            .hairlineSurface(cornerRadius: 8)
        }
    }

    private var actionsBlock: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Button(action: onEdit) {
                    Label(account.isSubscription ? "Edit / Sign In" : "Edit & Test", systemImage: "slider.horizontal.3")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)

                Button {
                    store.togglePin(for: account.id)
                } label: {
                    Label(account.isPinnedToMenuBar ? "Unpin" : "Pin", systemImage: account.isPinnedToMenuBar ? "pin.slash" : "pin")
                }
                .buttonStyle(.bordered)
            }

            HStack(spacing: 8) {
                #if CREDITBAR_DEMO
                if store.isDemoMode {
                    if account.isSubscription {
                        Button {
                            store.simulateDemoQuotaReset(accountID: account.id)
                        } label: {
                            Label("Reset quota", systemImage: "arrow.counterclockwise")
                                .font(.caption)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    } else {
                        Button {
                            store.simulateDemoTopUp(accountID: account.id, amount: 10.0)
                        } label: {
                            Label("+$10 top-up", systemImage: "plus.circle")
                                .font(.caption)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                } else if let docsString = (account.isSubscription ? account.subscriptionProvider?.docsURL : preset?.docsURL),
                          let url = URL(string: docsString) {
                    Link(destination: url) {
                        Label(account.isSubscription ? "Usage & Plan" : "Top up / Docs", systemImage: "arrow.up.right.square")
                            .font(.caption)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                #else
                if let docsString = (account.isSubscription ? account.subscriptionProvider?.docsURL : preset?.docsURL),
                   let url = URL(string: docsString) {
                    Link(destination: url) {
                        Label(account.isSubscription ? "Usage & Plan" : "Top up / Docs", systemImage: "arrow.up.right.square")
                            .font(.caption)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                #endif

                Spacer()

                Button(role: .destructive) {
                    showingDeleteConfirm = true
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Delete provider")
            }
        }
    }

    // MARK: - Inline State Helpers

    private func syncInlineDrafts() {
        if account.isSubscription {
            lowAlertDraft = account.lowBalanceThreshold.map { String(Int($0.rounded())) } ?? "15"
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
        let trimmed = lowAlertDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let parsed = trimmed.isEmpty ? nil : min(max(Double(trimmed) ?? 15, 1), 99)
        guard parsed != account.lowBalanceThreshold else { return }
        store.updateQuickThresholds(accountID: account.id, lowBalanceThreshold: parsed)
        flashSavedPulse()
    }

    private func commitAPIThresholds() {
        let lowTrimmed = lowAlertDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let refTrimmed = refBudgetDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let lowVal = lowTrimmed.isEmpty ? nil : Double(lowTrimmed)
        let refVal: Double?
        if let parsed = Double(refTrimmed), parsed > 0 {
            refVal = parsed
        } else {
            refVal = nil
        }
        guard lowVal != account.lowBalanceThreshold || refVal != account.referenceBudget else { return }
        store.updateQuickThresholds(
            accountID: account.id,
            lowBalanceThreshold: lowVal,
            referenceBudget: refVal,
            updateReferenceBudget: true
        )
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
