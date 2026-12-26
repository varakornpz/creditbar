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
    let items: [WidgetAccountItem]
    let lastUpdated: Date?
    let isDemo: Bool
    let isPlaceholder: Bool

    static let preview = BalanceWidgetEntry(
        date: Date(),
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
                referenceBudget: 20.0,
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

    // MARK: - Small Widget (up to 4 providers)

    private var smallLayout: some View {
        VStack(alignment: .leading, spacing: 7) {
            compactHeader(showTimestamp: false)

            if entry.items.isEmpty {
                Spacer()
                Text("No providers")
                    .font(.subheadline.weight(.medium))
                Text("Open CreditBar to add an API key.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer()
            } else {
                VStack(spacing: 7) {
                    ForEach(entry.items.prefix(4)) { item in
                        HStack(spacing: 6) {
                            ProviderMarkView(
                                presetID: item.presetID,
                                iconName: item.iconName,
                                fallbackSymbol: item.iconSymbol,
                                size: 12,
                                inset: 0.04,
                                tint: Color.primary.opacity(0.76)
                            )
                            Text(item.name)
                                .font(.caption2.weight(.medium))
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            if item.status != .ok {
                                Circle()
                                    .fill(statusColor(item.status))
                                    .frame(width: 5, height: 5)
                            }
                            Text(BalanceFormatter.format(item.remaining, currency: item.currency, compact: true))
                                .font(.caption2.weight(.semibold))
                                .monospacedDigit()
                        }
                    }
                }
                Spacer(minLength: 0)
                Text("Synced \(BalanceFormatter.relativeTime(from: entry.lastUpdated))")
                    .font(.system(size: 9))
                    .foregroundStyle(.tertiary)
                    .monospacedDigit()
            }
        }
        .padding(2)
    }

    // MARK: - Medium Widget (up to 4 full rows or 8 in 2-column grid)

    private var mediumLayout: some View {
        VStack(alignment: .leading, spacing: 8) {
            compactHeader(showTimestamp: true)
            Divider()

            if entry.items.isEmpty {
                Spacer()
                VStack(alignment: .leading, spacing: 4) {
                    Text("Ready for your API keys")
                        .font(.caption.weight(.semibold))
                    Text("Supports OpenUncensored, OpenRouter, DeepSeek, NanoGPT, and custom JSON endpoints.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            } else if entry.items.count <= 4 {
                VStack(spacing: 8) {
                    ForEach(entry.items.prefix(4)) { item in
                        widgetAccountRow(item, showSubline: true)
                    }
                }
                Spacer(minLength: 0)
            } else {
                let columns = [
                    GridItem(.flexible(), spacing: 14),
                    GridItem(.flexible(), spacing: 14)
                ]
                LazyVGrid(columns: columns, spacing: 9) {
                    ForEach(entry.items.prefix(8)) { item in
                        HStack(spacing: 6) {
                            ProviderMarkView(
                                presetID: item.presetID,
                                iconName: item.iconName,
                                fallbackSymbol: item.iconSymbol,
                                size: 12,
                                inset: 0.04,
                                tint: Color.primary.opacity(0.76)
                            )
                            Text(item.name)
                                .font(.caption2.weight(.medium))
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            if item.status != .ok {
                                Circle()
                                    .fill(statusColor(item.status))
                                    .frame(width: 5, height: 5)
                            }
                            Text(BalanceFormatter.format(item.remaining, currency: item.currency, compact: true))
                                .font(.caption2.weight(.semibold))
                                .monospacedDigit()
                        }
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .padding(2)
    }

    // MARK: - Large Widget (up to 8 providers)

    private var largeLayout: some View {
        VStack(alignment: .leading, spacing: 9) {
            compactHeader(showTimestamp: true)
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
                    ForEach(entry.items.prefix(8)) { item in
                        widgetAccountRow(item, showSubline: true)
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .padding(2)
    }

    // MARK: - Shared Components

    private func compactHeader(showTimestamp: Bool) -> some View {
        HStack(spacing: 5) {
            Image(systemName: "creditcard")
                .font(.caption2.weight(.medium))
                .foregroundStyle(.secondary)
            Text("CreditBar")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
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
            if showTimestamp {
                Text("Synced \(BalanceFormatter.relativeTime(from: entry.lastUpdated))")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .monospacedDigit()
            }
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
                    tint: Color.primary.opacity(0.76)
                )

                Text(item.name)
                    .font(.caption.weight(.medium))
                    .lineLimit(1)

                Spacer(minLength: 6)

                if showSubline, item.remainingFraction == nil, let pace = item.paceText {
                    Text(pace)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }

                if item.status != .ok {
                    Circle()
                        .fill(statusColor(item.status))
                        .frame(width: 5, height: 5)
                }

                Text(BalanceFormatter.format(item.remaining, currency: item.currency))
                    .font(.caption.weight(.semibold))
                    .monospacedDigit()
            }

            if showSubline, let fraction = item.remainingFraction {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.primary.opacity(0.08))
                        Capsule()
                            .fill(gaugeColor(item.status))
                            .frame(width: max(4, geo.size.width * fraction))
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
