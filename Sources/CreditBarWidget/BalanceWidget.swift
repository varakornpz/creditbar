import SwiftUI
import WidgetKit
import CreditBarCore

struct WidgetAccountItem: Identifiable {
    let id: UUID
    let kind: AccountKind
    let presetID: String
    let iconName: String?
    let name: String
    let iconSymbol: String
    let accentHex: String

    // API Credit metrics
    let remaining: Double?
    let total: Double?
    let referenceBudget: Double?
    let dailyBurnRate: Double?
    let daysRemaining: Int?
    let currency: String

    // Subscription metrics
    let planName: String?
    let quotaWindows: [QuotaWindow]

    let status: SnapshotStatus?
    let isPinned: Bool
    let showBurnRate: Bool
    let lowBalanceThreshold: Double?
    let isSpendOnly: Bool

    init(
        id: UUID,
        kind: AccountKind,
        presetID: String,
        iconName: String?,
        name: String,
        iconSymbol: String,
        accentHex: String,
        remaining: Double?,
        total: Double?,
        referenceBudget: Double?,
        dailyBurnRate: Double?,
        daysRemaining: Int?,
        currency: String,
        planName: String?,
        quotaWindows: [QuotaWindow],
        status: SnapshotStatus?,
        isPinned: Bool,
        showBurnRate: Bool = true,
        lowBalanceThreshold: Double? = nil,
        isSpendOnly: Bool = false
    ) {
        self.id = id
        self.kind = kind
        self.presetID = presetID
        self.iconName = iconName
        self.name = name
        self.iconSymbol = iconSymbol
        self.accentHex = accentHex
        self.remaining = remaining
        self.total = total
        self.referenceBudget = referenceBudget
        self.dailyBurnRate = dailyBurnRate
        self.daysRemaining = daysRemaining
        self.currency = currency
        self.planName = planName
        self.quotaWindows = quotaWindows
        self.status = status
        self.isPinned = isPinned
        self.showBurnRate = showBurnRate
        self.lowBalanceThreshold = lowBalanceThreshold
        self.isSpendOnly = isSpendOnly
    }

    var isSubscription: Bool { kind == .subscription }

    var primaryQuotaWindow: QuotaWindow? { quotaWindows.first }

    var secondaryQuotaWindow: QuotaWindow? {
        guard quotaWindows.count >= 2 else { return nil }
        return quotaWindows.dropFirst().first(where: {
            $0.periodSeconds == 604_800 || $0.label.localizedCaseInsensitiveContains("weekly")
        }) ?? quotaWindows[1]
    }

    var displayQuotaWindows: [QuotaWindow] {
        guard let first = primaryQuotaWindow else { return [] }
        if let second = secondaryQuotaWindow {
            return [first, second]
        }
        return [first]
    }

    var deepLinkURL: URL {
        URL(string: "creditbar://account/\(id.uuidString)") ?? URL(string: "creditbar://dashboard")!
    }

    var ceilingAmount: Double? {
        if let total, total > 0 { return total }
        if let referenceBudget, referenceBudget > 0 { return referenceBudget }
        return nil
    }

    var gaugeFraction: Double? {
        if isSubscription {
            guard let pct = primaryQuotaWindow?.remainingPercent else { return nil }
            return min(max(pct / 100.0, 0), 1)
        }
        guard let remaining, let ceiling = ceilingAmount, ceiling > 0 else { return nil }
        return min(max(remaining / ceiling, 0), 1)
    }

    var compactValueText: String {
        compactValueText(metricStyle: .remaining)
    }

    func compactValueText(metricStyle: QuotaMetricStyle) -> String {
        if isSubscription {
            if let first = primaryQuotaWindow, let second = secondaryQuotaWindow {
                return "\(BalanceFormatter.formatPercent(first.displayedPercent(style: metricStyle)))·\(BalanceFormatter.formatPercent(second.displayedPercent(style: metricStyle)))"
            }
            if let only = primaryQuotaWindow {
                return BalanceFormatter.formatPercent(only.displayedPercent(style: metricStyle))
            }
            if let status, status.isError {
                return status == .authError ? "Auth" : "Err"
            }
            return "—"
        }
        if let remaining {
            return BalanceFormatter.format(remaining, currency: currency, compact: true)
        }
        if let status, status.isError {
            return status == .authError ? "Auth" : "Err"
        }
        return "—"
    }

    var fullValueText: String {
        fullValueText(metricStyle: .remaining)
    }

    func fullValueText(metricStyle: QuotaMetricStyle) -> String {
        if isSubscription {
            if let first = primaryQuotaWindow, let second = secondaryQuotaWindow {
                let firstTag = first.compactTag
                let secondTag = second.compactTag == firstTag ? second.label : second.compactTag
                let suffix = metricStyle == .used ? " used" : ""
                return "\(firstTag) \(BalanceFormatter.formatPercent(first.displayedPercent(style: metricStyle))) · \(secondTag) \(BalanceFormatter.formatPercent(second.displayedPercent(style: metricStyle)))\(suffix)"
            }
            if let only = primaryQuotaWindow {
                let pct = BalanceFormatter.formatPercent(only.displayedPercent(style: metricStyle))
                return metricStyle == .used ? "\(only.compactTag) \(pct) used" : "\(only.compactTag) \(pct)"
            }
            if let status, status.isError {
                return status == .authError ? "Sign-in needed" : "Error"
            }
            return "—"
        }
        if let remaining {
            return BalanceFormatter.format(remaining, currency: currency)
        }
        if let status, status.isError {
            return status == .authError ? "Auth error" : "Error"
        }
        return "—"
    }

    func inlineHintText(showReset: Bool, showBurnRate: Bool, now: Date = Date()) -> String? {
        if isSubscription {
            if secondaryQuotaWindow != nil {
                return nil
            }
            if showReset, let reset = BalanceFormatter.compactResetCountdown(until: primaryQuotaWindow?.resetsAt, now: now) {
                return "resets \(reset)"
            }
            return nil
        }
        if isSpendOnly {
            return "MTD spend"
        }
        if gaugeFraction == nil, showBurnRate {
            return BalanceFormatter.paceSummary(
                dailyBurnRate: dailyBurnRate,
                daysRemaining: daysRemaining,
                currency: currency
            )
        }
        return nil
    }
}

struct BalanceWidgetEntry: TimelineEntry {
    let date: Date
    let items: [WidgetAccountItem]
    let totalAccountCount: Int
    let preferences: AppPreferences
    let lastUpdated: Date?
    let isDemo: Bool
    let keychainApprovalNeeded: Bool
    let isPlaceholder: Bool

    var allAccountsHidden: Bool {
        totalAccountCount > 0 && items.isEmpty
    }

    init(
        date: Date,
        items: [WidgetAccountItem],
        totalAccountCount: Int? = nil,
        preferences: AppPreferences = AppPreferences(),
        lastUpdated: Date?,
        isDemo: Bool,
        keychainApprovalNeeded: Bool = false,
        isPlaceholder: Bool
    ) {
        self.date = date
        self.items = items
        self.totalAccountCount = totalAccountCount ?? items.count
        self.preferences = preferences
        self.lastUpdated = lastUpdated
        self.isDemo = isDemo
        self.keychainApprovalNeeded = keychainApprovalNeeded
        self.isPlaceholder = isPlaceholder
    }

    static let preview = BalanceWidgetEntry(
        date: Date(),
        items: [
            WidgetAccountItem(
                id: UUID(),
                kind: .subscription,
                presetID: "chatgpt-subscription",
                iconName: "chatgpt",
                name: "ChatGPT",
                iconSymbol: "bubble.left.and.text.bubble.right",
                accentHex: "#64748B",
                remaining: nil,
                total: nil,
                referenceBudget: nil,
                dailyBurnRate: nil,
                daysRemaining: nil,
                currency: "USD",
                planName: "Plus",
                quotaWindows: [
                    QuotaWindow(id: "session", label: "Session", usedPercent: 24, resetsAt: Date().addingTimeInterval(3 * 3600 + 18 * 60), periodSeconds: 18_000),
                    QuotaWindow(id: "weekly", label: "Weekly", usedPercent: 38, resetsAt: Date().addingTimeInterval(5 * 86_400), periodSeconds: 604_800)
                ],
                status: .ok,
                isPinned: true
            ),
            WidgetAccountItem(
                id: UUID(),
                kind: .subscription,
                presetID: "claude-subscription",
                iconName: "claude",
                name: "Claude",
                iconSymbol: "sun.max",
                accentHex: "#64748B",
                remaining: nil,
                total: nil,
                referenceBudget: nil,
                dailyBurnRate: nil,
                daysRemaining: nil,
                currency: "USD",
                planName: "Pro",
                quotaWindows: [
                    QuotaWindow(id: "session", label: "Session", usedPercent: 58, resetsAt: Date().addingTimeInterval(1 * 3600 + 42 * 60), periodSeconds: 18_000),
                    QuotaWindow(id: "weekly", label: "Weekly", usedPercent: 22, resetsAt: Date().addingTimeInterval(4 * 86_400), periodSeconds: 604_800)
                ],
                status: .ok,
                isPinned: true
            ),
            WidgetAccountItem(
                id: UUID(),
                kind: .subscription,
                presetID: "antigravity-subscription",
                iconName: "antigravity",
                name: "Antigravity",
                iconSymbol: "arrow.up.forward.circle",
                accentHex: "#64748B",
                remaining: nil,
                total: nil,
                referenceBudget: nil,
                dailyBurnRate: nil,
                daysRemaining: nil,
                currency: "USD",
                planName: "AI Pro",
                quotaWindows: [
                    QuotaWindow(id: "gemini-5h", label: "Gemini 5h", usedPercent: 16, resetsAt: Date().addingTimeInterval(2 * 3600 + 50 * 60), periodSeconds: 18_000),
                    QuotaWindow(id: "gemini-weekly", label: "Gemini Weekly", usedPercent: 32, resetsAt: Date().addingTimeInterval(5 * 86_400), periodSeconds: 604_800)
                ],
                status: .ok,
                isPinned: true
            ),
            WidgetAccountItem(
                id: UUID(),
                kind: .apiCredit,
                presetID: "openuncensored",
                iconName: "openuncensored",
                name: "OpenUncensored",
                iconSymbol: "bolt.shield",
                accentHex: "#10B981",
                remaining: 8.42,
                total: nil,
                referenceBudget: nil,
                dailyBurnRate: 0.26,
                daysRemaining: 32,
                currency: "USD",
                planName: nil,
                quotaWindows: [],
                status: .ok,
                isPinned: false
            ),
            WidgetAccountItem(
                id: UUID(),
                kind: .apiCredit,
                presetID: "openrouter-credits",
                iconName: "openrouter",
                name: "OpenRouter",
                iconSymbol: "point.3.connected.trianglepath.dotted",
                accentHex: "#0EA5E9",
                remaining: 31.65,
                total: 50.0,
                referenceBudget: nil,
                dailyBurnRate: 2.42,
                daysRemaining: 13,
                currency: "USD",
                planName: nil,
                quotaWindows: [],
                status: .ok,
                isPinned: true
            ),
            WidgetAccountItem(
                id: UUID(),
                kind: .apiCredit,
                presetID: "deepseek",
                iconName: "deepseek",
                name: "DeepSeek",
                iconSymbol: "cpu",
                accentHex: "#2563EB",
                remaining: 1.38,
                total: nil,
                referenceBudget: nil,
                dailyBurnRate: 0.60,
                daysRemaining: 2,
                currency: "USD",
                planName: nil,
                quotaWindows: [],
                status: .lowBalance,
                isPinned: false
            )
        ],
        lastUpdated: Date(),
        isDemo: false,
        isPlaceholder: true
    )
}

struct BalanceTimelineProvider: TimelineProvider {
    func placeholder(in context: Context) -> BalanceWidgetEntry {
        .preview
    }

    func getSnapshot(in context: Context, completion: @escaping (BalanceWidgetEntry) -> Void) {
        let entry = loadEntry()
        if context.isPreview && entry.items.isEmpty {
            completion(.preview)
        } else {
            completion(entry)
        }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<BalanceWidgetEntry>) -> Void) {
        let now = Date()
        let baseEntry = loadEntry(asOf: now)
        let minutes = max(baseEntry.preferences.refreshIntervalMinutes, 5)
        let stepMinutes = 5
        let stepCount = min(max(minutes / stepMinutes, 1), 12)

        var entries: [BalanceWidgetEntry] = []
        entries.reserveCapacity(stepCount)
        for step in 0..<stepCount {
            let entryDate = now.addingTimeInterval(TimeInterval(step * stepMinutes * 60))
            entries.append(
                BalanceWidgetEntry(
                    date: entryDate,
                    items: baseEntry.items,
                    totalAccountCount: baseEntry.totalAccountCount,
                    preferences: baseEntry.preferences,
                    lastUpdated: baseEntry.lastUpdated,
                    isDemo: baseEntry.isDemo,
                    keychainApprovalNeeded: baseEntry.keychainApprovalNeeded,
                    isPlaceholder: baseEntry.isPlaceholder
                )
            )
        }

        let nextRefresh = Calendar.current.date(byAdding: .minute, value: minutes, to: now)
            ?? now.addingTimeInterval(Double(minutes * 60))
        completion(Timeline(entries: entries, policy: .after(nextRefresh)))
    }

    private func loadEntry(asOf now: Date = Date()) -> BalanceWidgetEntry {
        #if CREDITBAR_DEMO
        let (state, isDemo) = SharedStore().loadEffectiveState()
        #else
        let state = SharedStore().loadState()
        let isDemo = false
        #endif
        let enabledAccounts = state.accounts
            .filter(\.isEnabled)
            .sorted {
                if $0.isPinnedToMenuBar != $1.isPinnedToMenuBar {
                    return $0.isPinnedToMenuBar && !$1.isPinnedToMenuBar
                }
                if $0.isSubscription != $1.isSubscription {
                    return $0.isSubscription && !$1.isSubscription
                }
                return $0.sortOrder < $1.sortOrder
            }

        let items = enabledAccounts.map { account in
            let snap = state.snapshots[account.id]
            let rate = (account.isSubscription || account.isSpendOnlyTracker)
                ? nil
                : SharedStore.estimatedDailyBurnRate(
                    for: account.id,
                    history: state.history,
                    windowDays: 7,
                    currency: snap?.currency ?? account.defaultCurrency,
                    now: now
                )
            let runway = (account.isSubscription || account.isSpendOnlyTracker)
                ? nil
                : SharedStore.estimatedDaysRemaining(remaining: snap?.remaining, dailyBurnRate: rate)

            return WidgetAccountItem(
                id: account.id,
                kind: account.kind,
                presetID: account.presetID,
                iconName: account.iconName,
                name: account.displayName,
                iconSymbol: account.iconSymbol,
                accentHex: account.accentHex,
                remaining: snap?.remaining,
                total: snap?.total,
                referenceBudget: account.referenceBudget,
                dailyBurnRate: rate,
                daysRemaining: runway,
                currency: snap?.currency ?? account.defaultCurrency,
                planName: snap?.planName,
                quotaWindows: account.visibleQuotaWindows(from: snap?.quotaWindows),
                status: snap?.status,
                isPinned: account.isPinnedToMenuBar,
                showBurnRate: account.showBurnRate,
                lowBalanceThreshold: account.lowBalanceThreshold,
                isSpendOnly: account.isSpendOnlyTracker
            )
        }

        let latest = state.snapshots.values.map(\.fetchedAt).max()

        return BalanceWidgetEntry(
            date: now,
            items: items,
            totalAccountCount: state.accounts.count,
            preferences: state.preferences,
            lastUpdated: latest,
            isDemo: isDemo,
            keychainApprovalNeeded: state.keychainApprovalNeeded,
            isPlaceholder: false
        )
    }
}

struct BalanceWidget: Widget {
    let kind: String = SharedConstants.widgetKind

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: BalanceTimelineProvider()) { entry in
            BalanceWidgetEntryView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("AI Credits & Quotas")
        .description("Track ChatGPT, Claude, Antigravity, Cursor, Copilot, and 10 more AI subscriptions alongside prepaid API balances.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct BalanceWidgetEntryView: View {
    @Environment(\.widgetFamily) private var envFamily
    let entry: BalanceWidgetEntry
    var previewFamily: WidgetFamily? = nil

    private var family: WidgetFamily {
        previewFamily ?? envFamily
    }

    private let dashboardURL = URL(string: "creditbar://dashboard")!
    private let addProviderURL = URL(string: "creditbar://add")!
    private let settingsProvidersURL = URL(string: "creditbar://settings/providers")!
    private let unlockURL = URL(string: "creditbar://unlock")!

    private var resolvedWidgetURL: URL {
        if entry.allAccountsHidden {
            return settingsProvidersURL
        }
        if entry.items.isEmpty {
            return addProviderURL
        }
        if family == .systemSmall && entry.keychainApprovalNeeded {
            return unlockURL
        }
        return dashboardURL
    }

    var body: some View {
        Group {
            switch family {
            case .systemSmall:
                smallLayout
            case .systemMedium:
                mediumLayout
            default:
                largeLayout
            }
        }
        .widgetURL(resolvedWidgetURL)
    }

    // MARK: - Small Widget (up to 5 providers, headerless)

    private var smallLayout: some View {
        VStack(alignment: .leading, spacing: 6) {
            if entry.allAccountsHidden {
                Spacer()
                Text("All providers hidden")
                    .font(.subheadline.weight(.medium))
                Text("Click to re-enable in Settings.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer()
            } else if entry.items.isEmpty {
                Spacer()
                Text("No providers")
                    .font(.subheadline.weight(.medium))
                Text("Click to connect ChatGPT, Claude, or an API key.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer()
            } else {
                VStack(spacing: 7) {
                    ForEach(entry.items.prefix(5)) { item in
                        compactRow(item)
                    }
                }
                Spacer(minLength: 0)
                subtleFooter(hiddenOverflowCount: max(0, entry.items.count - 5))
            }
        }
    }

    // MARK: - Medium Widget (up to 4 rich rows or 10 in 2-column grid, headerless)

    private var mediumLayout: some View {
        VStack(alignment: .leading, spacing: 6) {
            if entry.allAccountsHidden {
                Spacer()
                VStack(alignment: .leading, spacing: 4) {
                    Text("All providers are hidden")
                        .font(.caption.weight(.semibold))
                    Text("Click to re-enable your providers in Settings → Providers.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            } else if entry.items.isEmpty {
                Spacer()
                VStack(alignment: .leading, spacing: 4) {
                    Text("Ready for your AI providers")
                        .font(.caption.weight(.semibold))
                    Text("Click to connect ChatGPT, Claude, Cursor, OpenUncensored, OpenRouter, or custom JSON APIs.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            } else if entry.items.count <= 4 {
                let expandedMeters = entry.items.count <= 2
                VStack(spacing: expandedMeters ? 10 : 8) {
                    ForEach(entry.items.prefix(4)) { item in
                        Link(destination: item.deepLinkURL) {
                            widgetAccountRow(item, showSubline: true, expandedMeters: expandedMeters)
                        }
                        .tint(Color(nsColor: .labelColor))
                        .foregroundStyle(Color(nsColor: .labelColor))
                    }
                }
                Spacer(minLength: 0)
                subtleFooter(hiddenOverflowCount: 0)
            } else {
                let columns = [
                    GridItem(.flexible(), spacing: 14),
                    GridItem(.flexible(), spacing: 14)
                ]
                LazyVGrid(columns: columns, spacing: 8) {
                    ForEach(entry.items.prefix(10)) { item in
                        Link(destination: item.deepLinkURL) {
                            compactRow(item)
                        }
                        .tint(Color(nsColor: .labelColor))
                        .foregroundStyle(Color(nsColor: .labelColor))
                    }
                }
                Spacer(minLength: 0)
                subtleFooter(hiddenOverflowCount: max(0, entry.items.count - 10))
            }
        }
    }

    // MARK: - Large Widget (up to 10 providers, headerless)

    private var largeLayout: some View {
        VStack(alignment: .leading, spacing: 8) {
            if entry.allAccountsHidden {
                Spacer()
                VStack(spacing: 6) {
                    Text("All providers are hidden")
                        .font(.subheadline.weight(.medium))
                    Text("Click to open Settings → Providers and re-enable the providers you want to display.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                Spacer()
            } else if entry.items.isEmpty {
                Spacer()
                VStack(spacing: 6) {
                    Text("No providers configured")
                        .font(.subheadline.weight(.medium))
                    Text("Click to open CreditBar and connect ChatGPT, Claude, OpenUncensored, OpenRouter, or a custom JSON endpoint.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                Spacer()
            } else {
                let visible = Array(entry.items.prefix(10))
                let subCount = visible.filter { $0.isSubscription && $0.displayQuotaWindows.count >= 2 }.count
                let compactCount = visible.count - subCount
                let expandedMeters = visible.count <= 6 && (subCount * 56 + compactCount * 30 + max(0, visible.count - 1) * 9) <= 322
                VStack(spacing: expandedMeters ? 9 : 5.5) {
                    ForEach(visible) { item in
                        Link(destination: item.deepLinkURL) {
                            widgetAccountRow(item, showSubline: true, expandedMeters: expandedMeters)
                        }
                        .tint(Color(nsColor: .labelColor))
                        .foregroundStyle(Color(nsColor: .labelColor))
                    }
                }
                Spacer(minLength: 0)
                subtleFooter(hiddenOverflowCount: max(0, entry.items.count - 10))
            }
        }
    }

    // MARK: - Shared Components

    private func subtleFooter(hiddenOverflowCount: Int) -> some View {
        HStack(spacing: 6) {
            if entry.keychainApprovalNeeded {
                let pill = HStack(spacing: 3.5) {
                    Image(systemName: "lock.shield.fill")
                        .font(.system(size: 8.5, weight: .semibold))
                    Text("Unlock Keychain")
                        .font(.system(size: 8.5, weight: .semibold))
                        .lineLimit(1)
                }
                .foregroundStyle(Color(nsColor: .systemOrange))
                .padding(.horizontal, 5.5)
                .padding(.vertical, 1.5)
                .background(
                    Capsule().fill(Color(nsColor: .systemOrange).opacity(0.14))
                )

                if family == .systemSmall {
                    pill
                } else {
                    Link(destination: unlockURL) { pill }
                }
            } else {
                if entry.isDemo {
                    Text("DEMO")
                        .font(.system(size: 8, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .overlay(
                            Capsule()
                                .strokeBorder(Color.secondary.opacity(0.35), lineWidth: 1)
                        )
                }
                if hiddenOverflowCount > 0 {
                    Text("+\(hiddenOverflowCount) more")
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
            Spacer()
            Text(BalanceFormatter.relativeTime(from: entry.lastUpdated, now: entry.date))
                .font(.system(size: 9))
                .foregroundStyle(.tertiary)
                .monospacedDigit()
        }
    }

    private func compactRow(_ item: WidgetAccountItem) -> some View {
        HStack(spacing: 6) {
            ProviderMarkView(
                presetID: item.presetID,
                iconName: item.iconName,
                fallbackSymbol: item.iconSymbol,
                size: 12,
                inset: 0.04,
                tint: Color(nsColor: .secondaryLabelColor)
            )
            Text(item.name)
                .font(.caption2.weight(.medium))
                .foregroundStyle(Color(nsColor: .labelColor))
                .lineLimit(1)
            Spacer(minLength: 4)
            if item.status != .ok {
                Circle()
                    .fill(statusColor(item.status))
                    .frame(width: 5, height: 5)
            }
            Text(item.compactValueText(metricStyle: entry.preferences.quotaMetricStyle))
                .font(.caption2.weight(.semibold))
                .foregroundStyle(Color(nsColor: .labelColor))
                .monospacedDigit()
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
        }
    }

    private func widgetAccountRow(_ item: WidgetAccountItem, showSubline: Bool, expandedMeters: Bool = false) -> some View {
        let prefs = entry.preferences
        let windows = item.displayQuotaWindows
        let showStackedMeters = showSubline && expandedMeters && item.isSubscription && windows.count >= 2

        return VStack(spacing: showStackedMeters ? 5 : 4) {
            HStack(spacing: 7) {
                ProviderMarkView(
                    presetID: item.presetID,
                    iconName: item.iconName,
                    fallbackSymbol: item.iconSymbol,
                    size: 13,
                    inset: 0.04,
                    tint: Color(nsColor: .secondaryLabelColor)
                )

                Text(item.name)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(Color(nsColor: .labelColor))
                    .lineLimit(1)

                if prefs.showPlanBadge, item.isSubscription, let plan = item.planName, !plan.isEmpty {
                    Text(plan)
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                        .lineLimit(1)
                }

                Spacer(minLength: 6)

                if !showStackedMeters {
                    if showSubline, let hint = item.inlineHintText(
                        showReset: prefs.showResetCountdown,
                        showBurnRate: prefs.showBurnRate && item.showBurnRate,
                        now: entry.date
                    ) {
                        Text(hint)
                            .font(.system(size: 10))
                            .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                            .monospacedDigit()
                            .lineLimit(1)
                    }

                    if item.status != .ok {
                        Circle()
                            .fill(statusColor(item.status))
                            .frame(width: 5, height: 5)
                    }

                    Text(item.fullValueText(metricStyle: prefs.quotaMetricStyle))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color(nsColor: .labelColor))
                        .monospacedDigit()
                        .lineLimit(1)
                } else if item.status != .ok {
                    Circle()
                        .fill(statusColor(item.status))
                        .frame(width: 5, height: 5)
                }
            }

            if showStackedMeters {
                VStack(spacing: 4) {
                    ForEach(windows) { window in
                        VStack(spacing: 2.5) {
                            HStack(spacing: 4) {
                                Text(window.displayTitle)
                                    .font(.system(size: 9.5, weight: .medium))
                                    .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                                    .lineLimit(1)
                                if prefs.showResetCountdown,
                                   let reset = BalanceFormatter.compactResetCountdown(until: window.resetsAt, now: entry.date) {
                                    Text("· \(reset)")
                                        .font(.system(size: 9))
                                        .foregroundStyle(Color(nsColor: .tertiaryLabelColor))
                                        .monospacedDigit()
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 4)
                                let pct = BalanceFormatter.formatPercent(window.displayedPercent(style: prefs.quotaMetricStyle))
                                Text(prefs.quotaMetricStyle == .used ? "\(pct) used" : pct)
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(Color(nsColor: .labelColor))
                                    .monospacedDigit()
                            }
                            if prefs.showProgressBars {
                                widgetProgressBar(
                                    fraction: window.displayedFraction(style: prefs.quotaMetricStyle),
                                    color: quotaGaugeColor(
                                        window.remainingPercent,
                                        lowThreshold: item.lowBalanceThreshold,
                                        style: prefs.gaugeColorStyle
                                    )
                                )
                            }
                        }
                    }
                }
            } else if showSubline && prefs.showProgressBars && item.isSubscription && windows.count >= 2 {
                HStack(spacing: 5) {
                    ForEach(windows) { window in
                        widgetProgressBar(
                            fraction: window.displayedFraction(style: prefs.quotaMetricStyle),
                            color: quotaGaugeColor(
                                window.remainingPercent,
                                lowThreshold: item.lowBalanceThreshold,
                                style: prefs.gaugeColorStyle
                            )
                        )
                    }
                }
            } else if showSubline && prefs.showProgressBars && item.isSubscription,
                      let only = item.primaryQuotaWindow {
                widgetProgressBar(
                    fraction: only.displayedFraction(style: prefs.quotaMetricStyle),
                    color: quotaGaugeColor(
                        only.remainingPercent,
                        lowThreshold: item.lowBalanceThreshold,
                        style: prefs.gaugeColorStyle
                    )
                )
            } else if showSubline && prefs.showProgressBars, let fraction = item.gaugeFraction {
                widgetProgressBar(fraction: fraction, color: gaugeColor(item.status, style: prefs.gaugeColorStyle))
            }
        }
    }

    private func widgetProgressBar(fraction: Double, color: Color) -> some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.08))
                Capsule()
                    .fill(color)
                    .frame(width: max(3, geo.size.width * fraction))
            }
        }
        .frame(height: 2.5)
    }

    private func quotaGaugeColor(_ remainingPercent: Double, lowThreshold: Double?, style: GaugeColorStyle) -> Color {
        if remainingPercent <= 0.5 {
            return Color(nsColor: .systemRed)
        }
        if let lowThreshold, remainingPercent <= lowThreshold {
            return Color(nsColor: .systemOrange)
        }
        switch style {
        case .monochrome:
            return Color.primary.opacity(0.42)
        case .accent:
            return Color.accentColor.opacity(0.85)
        case .semantic:
            let warnCeiling = lowThreshold.map { max($0 + 20.0, 35.0) } ?? 35.0
            return remainingPercent <= warnCeiling
                ? Color(nsColor: .systemOrange).opacity(0.9)
                : Color(nsColor: .systemGreen).opacity(0.82)
        }
    }

    private func gaugeColor(_ status: SnapshotStatus?, style: GaugeColorStyle) -> Color {
        guard let status else { return Color.secondary.opacity(0.5) }
        switch status {
        case .ok:
            switch style {
            case .monochrome:
                return Color.primary.opacity(0.42)
            case .accent:
                return Color.accentColor.opacity(0.85)
            case .semantic:
                return Color(nsColor: .systemGreen).opacity(0.82)
            }
        case .lowBalance:
            return Color(nsColor: .systemOrange)
        case .depleted, .authError, .networkError, .parseError:
            return Color(nsColor: .systemRed)
        }
    }

    private func statusColor(_ status: SnapshotStatus?) -> Color {
        guard let status else { return .secondary }
        switch status {
        case .ok:
            return Color(nsColor: .systemGreen)
        case .lowBalance:
            return Color(nsColor: .systemOrange)
        case .depleted, .authError, .networkError, .parseError:
            return Color(nsColor: .systemRed)
        }
    }
}
