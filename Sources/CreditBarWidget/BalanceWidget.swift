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
    let primaryWindowLabel: String?
    let primaryRemainingPercent: Double?
    let primaryResetsAt: Date?
    let secondaryRemainingPercent: Double?

    let status: SnapshotStatus?
    let isPinned: Bool

    var isSubscription: Bool { kind == .subscription }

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
            guard let pct = primaryRemainingPercent else { return nil }
            return min(max(pct / 100.0, 0), 1)
        }
        guard let remaining, let ceiling = ceilingAmount, ceiling > 0 else { return nil }
        return min(max(remaining / ceiling, 0), 1)
    }

    var compactValueText: String {
        if isSubscription {
            return BalanceFormatter.formatPercent(primaryRemainingPercent)
        }
        return BalanceFormatter.format(remaining, currency: currency, compact: true)
    }

    var fullValueText: String {
        if isSubscription {
            return BalanceFormatter.formatPercent(primaryRemainingPercent)
        }
        return BalanceFormatter.format(remaining, currency: currency)
    }

    var inlineHintText: String? {
        if isSubscription {
            if let reset = BalanceFormatter.compactResetCountdown(until: primaryResetsAt) {
                return "resets \(reset)"
            }
            return planName
        }
        if gaugeFraction == nil {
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
    let lastUpdated: Date?
    let isDemo: Bool
    let isPlaceholder: Bool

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
                primaryWindowLabel: "Session",
                primaryRemainingPercent: 76,
                primaryResetsAt: Date().addingTimeInterval(3 * 3600 + 18 * 60),
                secondaryRemainingPercent: 62,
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
                primaryWindowLabel: "Session",
                primaryRemainingPercent: 42,
                primaryResetsAt: Date().addingTimeInterval(1 * 3600 + 42 * 60),
                secondaryRemainingPercent: 78,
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
                primaryWindowLabel: "Gemini 5h",
                primaryRemainingPercent: 84,
                primaryResetsAt: Date().addingTimeInterval(2 * 3600 + 50 * 60),
                secondaryRemainingPercent: 68,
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
                primaryWindowLabel: nil,
                primaryRemainingPercent: nil,
                primaryResetsAt: nil,
                secondaryRemainingPercent: nil,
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
                primaryWindowLabel: nil,
                primaryRemainingPercent: nil,
                primaryResetsAt: nil,
                secondaryRemainingPercent: nil,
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
                primaryWindowLabel: nil,
                primaryRemainingPercent: nil,
                primaryResetsAt: nil,
                secondaryRemainingPercent: nil,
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
        let entry = loadEntry()
        let nextRefresh = Calendar.current.date(byAdding: .minute, value: 15, to: Date()) ?? Date().addingTimeInterval(900)
        completion(Timeline(entries: [entry], policy: .after(nextRefresh)))
    }

    private func loadEntry() -> BalanceWidgetEntry {
        let (state, isDemo) = SharedStore().loadEffectiveState()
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
            let rate = account.isSubscription
                ? nil
                : SharedStore.estimatedDailyBurnRate(for: account.id, history: state.history, windowDays: 7)
            let runway = account.isSubscription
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
                primaryWindowLabel: snap?.primaryQuotaWindow?.label,
                primaryRemainingPercent: snap?.primaryQuotaWindow?.remainingPercent,
                primaryResetsAt: snap?.primaryQuotaWindow?.resetsAt,
                secondaryRemainingPercent: snap?.secondaryQuotaWindow?.remainingPercent,
                status: snap?.status,
                isPinned: account.isPinnedToMenuBar
            )
        }

        let latest = state.snapshots.values.map(\.fetchedAt).max()

        return BalanceWidgetEntry(
            date: Date(),
            items: items,
            lastUpdated: latest,
            isDemo: isDemo,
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
        .description("Track ChatGPT, Claude, Antigravity, Cursor, Copilot, and 10+ more AI subscriptions alongside prepaid API balances.")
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
        .widgetURL(entry.items.isEmpty ? addProviderURL : dashboardURL)
    }

    // MARK: - Small Widget (up to 5 providers, headerless)

    private var smallLayout: some View {
        VStack(alignment: .leading, spacing: 6) {
            if entry.items.isEmpty {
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
                subtleFooter
            }
        }
    }

    // MARK: - Medium Widget (up to 5 rich rows or 10 in 2-column grid, headerless)

    private var mediumLayout: some View {
        VStack(alignment: .leading, spacing: 6) {
            if entry.items.isEmpty {
                Spacer()
                VStack(alignment: .leading, spacing: 4) {
                    Text("Ready for your AI providers")
                        .font(.caption.weight(.semibold))
                    Text("Click to connect ChatGPT, Claude, Cursor, OpenUncensored, OpenRouter, or custom JSON APIs.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            } else if entry.items.count <= 5 {
                VStack(spacing: 8) {
                    ForEach(entry.items.prefix(5)) { item in
                        Link(destination: item.deepLinkURL) {
                            widgetAccountRow(item, showSubline: true)
                        }
                        .tint(Color(nsColor: .labelColor))
                        .foregroundStyle(Color(nsColor: .labelColor))
                    }
                }
                Spacer(minLength: 0)
                subtleFooter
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
                subtleFooter
            }
        }
    }

    // MARK: - Large Widget (up to 10 providers, headerless)

    private var largeLayout: some View {
        VStack(alignment: .leading, spacing: 8) {
            if entry.items.isEmpty {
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
                VStack(spacing: 9) {
                    ForEach(entry.items.prefix(10)) { item in
                        Link(destination: item.deepLinkURL) {
                            widgetAccountRow(item, showSubline: true)
                        }
                        .tint(Color(nsColor: .labelColor))
                        .foregroundStyle(Color(nsColor: .labelColor))
                    }
                }
                Spacer(minLength: 0)
                subtleFooter
            }
        }
    }

    // MARK: - Shared Components

    private var subtleFooter: some View {
        HStack(spacing: 6) {
            if entry.isDemo {
                Text("DEMO")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .overlay(
                        Capsule()
                            .strokeBorder(Color.secondary.opacity(0.35), lineWidth: 0.5)
                    )
            }
            Spacer()
            Text(BalanceFormatter.relativeTime(from: entry.lastUpdated))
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
            Text(item.compactValueText)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(Color(nsColor: .labelColor))
                .monospacedDigit()
        }
    }

    private func widgetAccountRow(_ item: WidgetAccountItem, showSubline: Bool) -> some View {
        VStack(spacing: 4) {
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

                if item.isSubscription, let plan = item.planName, !plan.isEmpty {
                    Text(plan)
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                        .lineLimit(1)
                }

                Spacer(minLength: 6)

                if showSubline, let hint = item.inlineHintText {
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

                Text(item.fullValueText)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color(nsColor: .labelColor))
                    .monospacedDigit()
            }

            if showSubline, let fraction = item.gaugeFraction {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.primary.opacity(0.08))
                        Capsule()
                            .fill(gaugeColor(item.status))
                            .frame(width: max(3, geo.size.width * fraction))
                    }
                }
                .frame(height: 2.5)
            }
        }
    }

    private func gaugeColor(_ status: SnapshotStatus?) -> Color {
        guard let status else { return Color.secondary.opacity(0.5) }
        switch status {
        case .ok:
            return Color.primary.opacity(0.42)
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
