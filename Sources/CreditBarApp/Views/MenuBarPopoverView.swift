import SwiftUI
import CreditBarCore

struct MenuBarPopoverView: View {
    @Environment(CreditBarStore.self) private var store
    @Environment(\.openWindow) private var openWindow
    @State private var showingAddSheet = false

    var body: some View {
        VStack(spacing: 0) {
            if store.isDemoMode {
                DemoModeBanner(compact: true)
            }
            headerSection
            Divider()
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

    private var headerSection: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("CreditBar")
                    .font(.system(size: 13, weight: .semibold))
                if let primary = store.totalsByCurrency.first {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(BalanceFormatter.format(primary.total, currency: primary.currency))
                            .font(.system(size: 22, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                        Text(primary.currency)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Text("No providers yet")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 6) {
                HStack(spacing: 6) {
                    Button {
                        Task { await store.refreshAll() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 12, weight: .medium))
                            .rotationEffect(.degrees(store.isRefreshingAll ? 360 : 0))
                            .animation(
                                store.isRefreshingAll
                                    ? .linear(duration: 0.9).repeatForever(autoreverses: false)
                                    : .default,
                                value: store.isRefreshingAll
                            )
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("Refresh all accounts")
                    .disabled(store.isRefreshingAll || store.accounts.isEmpty)

                    Button {
                        openDashboard()
                    } label: {
                        Label("Dashboard", systemImage: "macwindow")
                            .font(.system(size: 12, weight: .medium))
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(CreditBarTheme.healthy)
                    .controlSize(.small)
                }

                Text("Synced \(BalanceFormatter.relativeTime(from: store.lastSyncDate))")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }

    @ViewBuilder
    private var accountListSection: some View {
        if store.sortedAccounts.isEmpty {
            VStack(spacing: 10) {
                Image(systemName: "creditcard")
                    .font(.system(size: 24))
                    .foregroundStyle(.secondary)
                Text("Track AI API credits in one place")
                    .font(.subheadline.weight(.medium))
                Text("Add OpenUncensored, OpenRouter, DeepSeek, or any custom JSON balance endpoint.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                HStack(spacing: 8) {
                    Button("Add provider") {
                        openDashboard()
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(CreditBarTheme.healthy)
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
            ScrollView {
                LazyVStack(spacing: 4) {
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
            }
            .frame(maxHeight: 340)
        }
    }

    private var footerSection: some View {
        HStack(spacing: 10) {
            Button {
                openDashboard()
            } label: {
                Label("Add / Manage", systemImage: "plus.circle")
                    .font(.caption)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)

            Spacer()

            if !store.isDemoMode {
                Button("Demo") {
                    store.enterDemoMode()
                }
                .buttonStyle(.plain)
                .font(.caption)
                .foregroundStyle(.secondary)
                .help("Preview with isolated offline simulated data")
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
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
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
                                .font(.system(size: 13, weight: .semibold, design: .rounded))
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
                                .fill(CreditBarTheme.color(for: snapshot?.status))
                                .frame(width: max(4, geo.size.width * fraction))
                        }
                    }
                    .frame(height: 3)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isHovered ? Color.primary.opacity(0.06) : Color.clear)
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
