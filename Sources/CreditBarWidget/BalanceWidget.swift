import SwiftUI
import WidgetKit
import CreditBarCore

struct WidgetAccountItem: Identifiable {
    let id: UUID
    let presetID: String
    let iconName: String?
    let name: String
    let iconSymbol: String
    let accentHex: String
    let remaining: Double?
    let total: Double?
    let referenceBudget: Double?
    let dailyBurnRate: Double?
    let daysRemaining: Int?
    let currency: String
    let status: SnapshotStatus?
    let isPinned: Bool

    var ceilingAmount: Double? {
        if let total, total > 0 { return total }
        if let referenceBudget, referenceBudget > 0 { return referenceBudget }
        return nil
    }

    var remainingFraction: Double? {
        guard let remaining, let ceiling = ceilingAmount, ceiling > 0 else { return nil }
        return min(max(remaining / ceiling, 0), 1)
    }

    var paceText: String? {
        BalanceFormatter.paceSummary(
            dailyBurnRate: dailyBurnRate,
            daysRemaining: daysRemaining,
            currency: currency
        )
    }
}

struct BalanceWidgetEntry: TimelineEntry {
    let date: Date
    let primaryTotal: Double?
    let primaryCurrency: String
    let items: [WidgetAccountItem]
    let lastUpdated: Date?
    let isDemo: Bool
    let isPlaceholder: Bool

    static let preview = BalanceWidgetEntry(
        date: Date(),
        primaryTotal: 56.35,
        primaryCurrency: "USD",
        items: [
            WidgetAccountItem(
                id: UUID(),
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
                status: .ok,
                isPinned: true
            ),
            WidgetAccountItem(
                id: UUID(),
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
                status: .ok,
                isPinned: true
            ),
            WidgetAccountItem(
                id: UUID(),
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
                status: .lowBalance,
                isPinned: false
            ),
            WidgetAccountItem(
                id: UUID(),
                presetID: "nanogpt",
                iconName: "nanogpt",
                name: "NanoGPT",
                iconSymbol: "sparkles.rectangle.stack",
                accentHex: "#F59E0B",
                remaining: 14.90,
                total: nil,
                referenceBudget: nil,
                dailyBurnRate: 0.75,
                daysRemaining: 19,
                currency: "USD",
                status: .ok,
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
                return $0.sortOrder < $1.sortOrder
            }

        let items = enabledAccounts.map { account in
            let snap = state.snapshots[account.id]
            let rate = SharedStore.estimatedDailyBurnRate(for: account.id, history: state.history, windowDays: 7)
            let runway = SharedStore.estimatedDaysRemaining(remaining: snap?.remaining, dailyBurnRate: rate)
            return WidgetAccountItem(
                id: account.id,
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
                status: snap?.status,
                isPinned: account.isPinnedToMenuBar
            )
        }

        let totals = BalanceFormatter.totalsByCurrency(accounts: state.accounts, snapshots: state.snapshots)
        let primary = totals.first
        let latest = state.snapshots.values.map(\.fetchedAt).max()

        return BalanceWidgetEntry(
            date: Date(),
            primaryTotal: primary?.total,
            primaryCurrency: primary?.currency ?? "USD",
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
        .configurationDisplayName("AI API Credits")
        .description("Track remaining prepaid balances across OpenUncensored, OpenRouter, DeepSeek, and custom JSON APIs.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct BalanceWidgetEntryView: View {
    @Environment(\.widgetFamily) private var family
    let entry: BalanceWidgetEntry

    var body: some View {
        switch family {
        case .systemSmall:
            smallLayout
        case .systemMedium:
            mediumLayout
        default:
            largeLayout
        }
    }

    // MARK: - Small Widget

    private var smallLayout: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 5) {
                Image(systemName: "creditcard.fill")
                    .font(.caption2)
                    .foregroundStyle(widgetAccent)
                Text("CreditBar")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if entry.isDemo {
                    Text("DEMO")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(Color(red: 0.85, green: 0.47, blue: 0.02))
                }
            }

            if entry.items.isEmpty {
                Spacer()
                Text("No providers")
                    .font(.subheadline.weight(.medium))
                Text("Open CreditBar to add an API key.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer()
            } else {
                VStack(alignment: .leading, spacing: 1) {
                    Text(BalanceFormatter.format(entry.primaryTotal, currency: entry.primaryCurrency))
                        .font(.system(size: 22, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .minimumScaleFactor(0.75)
                        .lineLimit(1)
                    Text("\(entry.items.count) active · \(entry.primaryCurrency)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 2)

                VStack(spacing: 5) {
                    ForEach(entry.items.prefix(2)) { item in
                        HStack(spacing: 5) {
                            ProviderMarkView(
                                presetID: item.presetID,
                                iconName: item.iconName,
                                fallbackSymbol: item.iconSymbol,
                                size: 11,
                                inset: 0.04,
                                tint: Color.primary.opacity(0.75)
                            )
                            Text(item.name)
                                .font(.caption2)
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            Text(BalanceFormatter.format(item.remaining, currency: item.currency, compact: true))
                                .font(.caption2.weight(.semibold))
                                .monospacedDigit()
                        }
                    }
                }
            }
        }
        .padding(2)
    }

    // MARK: - Medium Widget

    private var mediumLayout: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 5) {
                    Image(systemName: "creditcard.fill")
                        .font(.caption)
                        .foregroundStyle(widgetAccent)
                    Text("CreditBar")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    if entry.isDemo {
                        Text("DEMO")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundStyle(Color(red: 0.85, green: 0.47, blue: 0.02))
                    }
                }

                Spacer(minLength: 4)

                Text(BalanceFormatter.format(entry.primaryTotal, currency: entry.primaryCurrency))
                    .font(.system(size: 26, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .minimumScaleFactor(0.75)
                    .lineLimit(1)

                Text(entry.items.isEmpty ? "Add providers in app" : "\(entry.items.count) providers · \(entry.primaryCurrency)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)

                Spacer(minLength: 4)

                Text("Synced \(BalanceFormatter.relativeTime(from: entry.lastUpdated))")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .monospacedDigit()
            }
            .frame(maxWidth: 130, alignment: .leading)

            Divider()

            if entry.items.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Ready for your API keys")
                        .font(.caption.weight(.semibold))
                    Text("Supports OpenUncensored, OpenRouter, DeepSeek, NanoGPT, and custom JSON endpoints.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                VStack(spacing: 7) {
                    ForEach(entry.items.prefix(4)) { item in
                        widgetAccountRow(item, showBar: false)
                    }
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .padding(2)
    }

    // MARK: - Large Widget

    private var largeLayout: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Image(systemName: "creditcard.fill")
                            .font(.caption)
                            .foregroundStyle(widgetAccent)
                        Text("CreditBar")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        if entry.isDemo {
                            Text("DEMO")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(Color(red: 0.85, green: 0.47, blue: 0.02))
                        }
                    }
                    Text(BalanceFormatter.format(entry.primaryTotal, currency: entry.primaryCurrency))
                        .font(.system(size: 28, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text(entry.primaryCurrency)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Text("Synced \(BalanceFormatter.relativeTime(from: entry.lastUpdated))")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .monospacedDigit()
                }
            }

            Divider()

            if entry.items.isEmpty {
                Spacer()
                VStack(spacing: 6) {
                    Text("No providers configured")
                        .font(.subheadline.weight(.medium))
                    Text("Open CreditBar to connect OpenUncensored, OpenRouter, DeepSeek, or a custom JSON endpoint.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                Spacer()
            } else {
                VStack(spacing: 9) {
                    ForEach(entry.items.prefix(6)) { item in
                        widgetAccountRow(item, showBar: true)
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .padding(2)
    }

    // MARK: - Shared Row & Colors

    private func widgetAccountRow(_ item: WidgetAccountItem, showBar: Bool) -> some View {
        VStack(spacing: 4) {
            HStack(spacing: 7) {
                ProviderMarkView(
                    presetID: item.presetID,
                    iconName: item.iconName,
                    fallbackSymbol: item.iconSymbol,
                    size: 13,
                    inset: 0.04,
                    tint: Color.primary.opacity(0.76)
                )

                Text(item.name)
                    .font(.caption.weight(.medium))
                    .lineLimit(1)

                Spacer(minLength: 6)

                Circle()
                    .fill(statusColor(item.status))
                    .frame(width: 5, height: 5)

                Text(BalanceFormatter.format(item.remaining, currency: item.currency))
                    .font(.caption.weight(.semibold))
                    .monospacedDigit()
            }

            if showBar {
                if let fraction = item.remainingFraction {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.primary.opacity(0.09))
                            Capsule()
                                .fill(statusColor(item.status))
                                .frame(width: max(4, geo.size.width * fraction))
                        }
                    }
                    .frame(height: 3)
                } else if let pace = item.paceText {
                    HStack {
                        Spacer()
                        Text(pace)
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }
            }
        }
    }

    private var widgetAccent: Color {
        Color(red: 0.06, green: 0.72, blue: 0.51)
    }

    private func statusColor(_ status: SnapshotStatus?) -> Color {
        guard let status else { return .secondary }
        switch status {
        case .ok:
            return Color(red: 0.06, green: 0.72, blue: 0.51)
        case .lowBalance:
            return Color(red: 0.85, green: 0.47, blue: 0.02)
        case .depleted, .authError, .networkError, .parseError:
            return Color(red: 0.86, green: 0.15, blue: 0.15)
        }
    }
}
