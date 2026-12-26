import SwiftUI
import CreditBarCore

struct MenuBarPopoverView: View {
    @Environment(CreditBarStore.self) private var store
    @Environment(\.openWindow) private var openWindow
    @State private var showingAddSheet = false
    @State private var listContentHeight: CGFloat = 0

    private var maxListHeight: CGFloat {
        let visibleHeight = NSScreen.main?.visibleFrame.height ?? 840
        return max(360, min(visibleHeight - 160, 720))
    }

    private var resolvedListHeight: CGFloat {
        guard listContentHeight > 0 else {
            return min(CGFloat(store.sortedAccounts.count) * 54 + 16, maxListHeight)
        }
        return min(listContentHeight, maxListHeight)
    }

    var body: some View {
        VStack(spacing: 0) {
            if store.isDemoMode {
                DemoModeBanner(compact: true)
            }
            accountListSection
            Divider()
            footerSection
        }
        .frame(width: 348)
        .sheet(isPresented: $showingAddSheet) {
            AccountEditorSheet(existingAccount: nil)
                .environment(store)
        }
    }

    @ViewBuilder
    private var accountListSection: some View {
        if store.sortedAccounts.isEmpty {
            VStack(spacing: 10) {
                Image(systemName: "creditcard")
                    .font(.system(size: 22, weight: .light))
                    .foregroundStyle(.secondary)
                Text("No providers yet")
                    .font(.subheadline.weight(.medium))
                Text("Add OpenUncensored, OpenRouter, DeepSeek, or any custom JSON endpoint.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                HStack(spacing: 8) {
                    Button("Add provider") {
                        openDashboard()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)

                    Button("Try demo") {
                        store.enterDemoMode()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity)
        } else {
            ScrollView(.vertical) {
                VStack(spacing: 3) {
                    ForEach(store.sortedAccounts) { account in
                        MenuBarAccountRow(
                            account: account,
                            snapshot: store.snapshots[account.id],
                            burnRate: store.dailyBurnRate(for: account.id),
                            daysRemaining: store.estimatedDaysRemaining(for: account.id),
                            isRefreshing: store.refreshingAccountIDs.contains(account.id),
                            onSelect: {
                                store.selectedAccountID = account.id
                                openDashboard()
                            },
                            onRefresh: {
                                Task { await store.refreshAccount(id: account.id) }
                            }
                        )
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 8)
                .background(
                    GeometryReader { proxy in
                        Color.clear.preference(key: PopoverContentHeightKey.self, value: proxy.size.height)
                    }
                )
            }
            .scrollIndicators(.never)
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: resolvedListHeight)
            .onPreferenceChange(PopoverContentHeightKey.self) { height in
                if abs(listContentHeight - height) > 0.5 {
                    listContentHeight = height
                }
            }
        }
    }

    private var footerSection: some View {
        HStack(spacing: 10) {
            Button {
                openDashboard()
            } label: {
                Label("Dashboard", systemImage: "macwindow")
                    .font(.caption.weight(.medium))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.primary.opacity(0.85))
            .help("Open full Dashboard window")

            Button {
                showingAddSheet = true
            } label: {
                Image(systemName: "plus")
                    .font(.caption.weight(.medium))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help("Add provider")

            Spacer(minLength: 4)

            if let synced = store.lastSyncDate, !store.accounts.isEmpty {
                Text(BalanceFormatter.relativeTime(from: synced))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .monospacedDigit()
            }

            Button {
                Task { await store.refreshAll() }
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.caption)
                    .rotationEffect(.degrees(store.isRefreshingAll ? 360 : 0))
                    .animation(
                        store.isRefreshingAll
                            ? .linear(duration: 0.9).repeatForever(autoreverses: false)
                            : .default,
                        value: store.isRefreshingAll
                    )
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .disabled(store.isRefreshingAll || store.accounts.isEmpty)
            .help("Refresh all accounts")

            if !store.isDemoMode {
                Button {
                    store.enterDemoMode()
                } label: {
                    Image(systemName: "flask")
                        .font(.caption)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("Enter Demo Mode")
            }

            SettingsLink {
                Image(systemName: "gearshape")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .help("Settings")

            Button("Quit") {
                NSApplication.shared.terminate(nil)
            }
            .buttonStyle(.plain)
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private func openDashboard() {
        openWindow(id: "dashboard")
        NSApplication.shared.activate(ignoringOtherApps: true)
    }
}

private struct MenuBarAccountRow: View {
    let account: TrackedAccount
    let snapshot: BalanceSnapshot?
    let burnRate: Double?
    let daysRemaining: Int?
    let isRefreshing: Bool
    let onSelect: () -> Void
    let onRefresh: () -> Void

    @State private var isHovered = false

    private var currency: String {
        snapshot?.currency ?? account.defaultCurrency
    }

    private var ceiling: BalanceCeiling {
        snapshot?.ceiling(referenceBudget: account.referenceBudget) ?? .none
    }

    private var gaugeFraction: Double? {
        snapshot?.remainingFraction(referenceBudget: account.referenceBudget)
    }

    private var secondaryMetricText: String? {
        switch ceiling {
        case .apiTotal(let total):
            return "of \(BalanceFormatter.format(total, currency: currency, compact: true))"
        case .referenceBudget(let ref):
            return "ref \(BalanceFormatter.format(ref, currency: currency, compact: true))"
        case .none:
            return BalanceFormatter.paceSummary(
                dailyBurnRate: burnRate,
                daysRemaining: daysRemaining,
                currency: currency
            )
        }
    }

    var body: some View {
        Button(action: onSelect) {
            VStack(spacing: 6) {
                HStack(spacing: 10) {
                    ProviderMarkView(
                        account: account,
                        size: 17,
                        inset: 0.04,
                        tint: CreditBarTheme.iconInk
                    )
                    .frame(width: 22, height: 22)

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            Text(account.displayName)
                                .font(.system(size: 13, weight: .medium))
                                .lineLimit(1)
                            if account.isPinnedToMenuBar {
                                Image(systemName: "pin.fill")
                                    .font(.system(size: 8))
                                    .foregroundStyle(.secondary)
                            }
                        }
                        HStack(spacing: 5) {
                            StatusDot(status: snapshot?.status, size: 6)
                            Text(subtitleText)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }

                    Spacer(minLength: 8)

                    if isRefreshing {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(BalanceFormatter.format(snapshot?.remaining, currency: currency))
                                .font(.system(size: 13, weight: .semibold))
                                .monospacedDigit()
                                .foregroundStyle(snapshot?.isError == true ? CreditBarTheme.danger : .primary)
                            if let secondary = secondaryMetricText {
                                Text(secondary)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }
                        }
                    }
                }

                if let fraction = gaugeFraction {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(Color.primary.opacity(0.08))
                            Capsule()
                                .fill(CreditBarTheme.gaugeColor(for: snapshot?.status))
                                .frame(width: max(4, geo.size.width * fraction))
                        }
                    }
                    .frame(height: 2.5)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isHovered ? Color.primary.opacity(0.055) : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .contextMenu {
            Button("Refresh now", action: onRefresh)
            Button("Open in Dashboard", action: onSelect)
        }
    }

    private var subtitleText: String {
        if let error = snapshot?.errorMessage, snapshot?.isError == true {
            return error
        }
        return account.hostDisplay
    }
}

private struct PopoverContentHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}
