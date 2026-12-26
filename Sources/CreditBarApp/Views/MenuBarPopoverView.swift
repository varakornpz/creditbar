import AppKit
import SwiftUI
import CreditBarCore

struct MenuBarPopoverView: View {
    @Environment(CreditBarStore.self) private var store
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismiss) private var dismiss
    @State private var listContentHeight: CGFloat = 0

    private var maxListHeight: CGFloat {
        let visibleHeight = NSScreen.main?.visibleFrame.height ?? 840
        return max(360, min(visibleHeight - 160, 720))
    }

    private var resolvedListHeight: CGFloat {
        guard listContentHeight > 0 else {
            return min(CGFloat(store.sortedAccounts.count) * 56 + 24, maxListHeight)
        }
        return min(listContentHeight, maxListHeight)
    }

    private var hasBothKinds: Bool {
        !store.subscriptionAccounts.isEmpty && !store.apiCreditAccounts.isEmpty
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
        .frame(width: 354)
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
                Text("Connect ChatGPT, Claude, Antigravity, Cursor, and 11+ more subscriptions — or prepaid APIs like OpenUncensored and OpenRouter.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)

                if !store.detectedLocalSubscriptions.isEmpty {
                    VStack(spacing: 5) {
                        Text("Detected on this Mac")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.tertiary)
                        HStack(spacing: 6) {
                            ForEach(store.detectedLocalSubscriptions.prefix(3)) { detected in
                                Button {
                                    store.connectDetectedSubscription(detected)
                                } label: {
                                    HStack(spacing: 4) {
                                        ProviderMarkView(
                                            presetID: detected.provider.presetID,
                                            iconName: detected.provider.iconName,
                                            fallbackSymbol: detected.provider.iconSymbol,
                                            size: 11,
                                            inset: 0.04,
                                            tint: CreditBarTheme.iconInk
                                        )
                                        Text(detected.provider.compactName)
                                            .font(.caption2.weight(.medium))
                                    }
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }
                    }
                    .padding(.top, 2)
                }

                HStack(spacing: 8) {
                    Button("Add provider") {
                        openAddProvider()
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
            .onAppear {
                store.scanLocalSubscriptions()
            }
        } else {
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 3) {
                    if !store.subscriptionAccounts.isEmpty {
                        if hasBothKinds {
                            sectionMicroLabel("Subscriptions")
                        }
                        ForEach(store.subscriptionAccounts) { account in
                            MenuBarSubscriptionRow(
                                account: account,
                                snapshot: store.snapshots[account.id],
                                isRefreshing: store.refreshingAccountIDs.contains(account.id),
                                onSelect: {
                                    store.selectedAccountID = account.id
                                    store.showInspector = true
                                    openDashboard()
                                },
                                onRefresh: {
                                    Task { await store.refreshAccount(id: account.id) }
                                },
                                onEdit: {
                                    openEditProvider(account)
                                },
                                onTogglePin: {
                                    store.togglePin(for: account.id)
                                },
                                onDelete: {
                                    store.deleteAccount(id: account.id)
                                }
                            )
                        }
                    }

                    if !store.apiCreditAccounts.isEmpty {
                        if hasBothKinds {
                            sectionMicroLabel("API Credits")
                                .padding(.top, 4)
                        }
                        ForEach(store.apiCreditAccounts) { account in
                            MenuBarAPIRow(
                                account: account,
                                snapshot: store.snapshots[account.id],
                                burnRate: store.dailyBurnRate(for: account.id),
                                daysRemaining: store.estimatedDaysRemaining(for: account.id),
                                isRefreshing: store.refreshingAccountIDs.contains(account.id),
                                onSelect: {
                                    store.selectedAccountID = account.id
                                    store.showInspector = true
                                    openDashboard()
                                },
                                onRefresh: {
                                    Task { await store.refreshAccount(id: account.id) }
                                },
                                onEdit: {
                                    openEditProvider(account)
                                },
                                onTogglePin: {
                                    store.togglePin(for: account.id)
                                },
                                onDelete: {
                                    store.deleteAccount(id: account.id)
                                }
                            )
                        }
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

    private func sectionMicroLabel(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(.tertiary)
            .padding(.horizontal, 10)
            .padding(.top, 2)
            .padding(.bottom, 1)
    }

    private var footerSection: some View {
        HStack(spacing: 4) {
            FooterActionButton(help: "Open full Dashboard window") {
                openDashboard()
            } label: {
                Label("Dashboard", systemImage: "macwindow")
                    .font(.caption.weight(.medium))
            }

            FooterActionButton(help: "Add Subscription or API provider") {
                openAddProvider()
            } label: {
                Image(systemName: "plus")
                    .font(.caption.weight(.medium))
            }

            Spacer(minLength: 4)

            if let synced = store.lastSyncDate, !store.accounts.isEmpty {
                Text(BalanceFormatter.relativeTime(from: synced))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .monospacedDigit()
                    .padding(.trailing, 2)
            }

            FooterActionButton(
                disabled: store.isRefreshingAll || store.accounts.isEmpty,
                help: "Refresh all providers"
            ) {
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

            if !store.isDemoMode {
                FooterActionButton(help: "Enter Demo Mode") {
                    store.enterDemoMode()
                } label: {
                    Image(systemName: "flask")
                        .font(.caption)
                }
            }

            FooterActionButton(help: "Settings (⌘,)") {
                openSettingsWindow()
            } label: {
                Image(systemName: "gearshape")
                    .font(.caption)
            }

            FooterActionButton(help: "Quit CreditBar") {
                NSApplication.shared.terminate(nil)
            } label: {
                Text("Quit")
                    .font(.caption)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
    }

    private func openDashboard() {
        WindowLauncher.openDashboard(using: openWindow)
        dismiss()
    }

    private func openAddProvider() {
        store.prepareStandaloneAdd()
        WindowLauncher.openAddProvider(using: openWindow)
        dismiss()
    }

    private func openEditProvider(_ account: TrackedAccount) {
        store.prepareStandaloneEdit(account)
        WindowLauncher.openAddProvider(using: openWindow)
        dismiss()
    }

    private func openSettingsWindow() {
        WindowLauncher.openSettings(using: openWindow)
        dismiss()
    }
}

// MARK: - Footer Button with Reliable Hit Target & Hover Pill

private struct FooterActionButton<Label: View>: View {
    var disabled: Bool = false
    var help: String
    let action: () -> Void
    @ViewBuilder let label: () -> Label

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            label()
                .foregroundStyle(disabled ? .tertiary : (isHovered ? .primary : .secondary))
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(isHovered && !disabled ? Color.primary.opacity(0.07) : Color.clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .onHover { isHovered = $0 }
        .help(help)
    }
}

// MARK: - Subscription Row

private struct MenuBarSubscriptionRow: View {
    let account: TrackedAccount
    let snapshot: BalanceSnapshot?
    let isRefreshing: Bool
    let onSelect: () -> Void
    let onRefresh: () -> Void
    let onEdit: () -> Void
    let onTogglePin: () -> Void
    let onDelete: () -> Void

    @State private var isHovered = false

    private var primaryWindow: QuotaWindow? {
        snapshot?.primaryQuotaWindow
    }

    private var secondaryWindow: QuotaWindow? {
        snapshot?.secondaryQuotaWindow
    }

    private var subtitleText: String {
        if let error = snapshot?.errorMessage, snapshot?.isError == true {
            return error
        }
        if let primary = primaryWindow {
            if let reset = BalanceFormatter.compactResetCountdown(until: primary.resetsAt) {
                return "\(primary.label) · resets \(reset)"
            }
            return primary.label
        }
        return account.hostDisplay
    }

    private func shortWindowTag(_ window: QuotaWindow) -> String {
        switch window.label.lowercased() {
        case "weekly", "gemini weekly", "claude / 3p weekly", "argon weekly": return "7d"
        case "session", "gemini 5h": return "5h"
        case "claude / 3p 5h": return "3P"
        case "daily": return "24h"
        case "monthly", "plan usage": return "Mo"
        case "gemini flash": return "Flash"
        case "flash lite": return "Lite"
        case "agent usage": return "Agent"
        case "orb hours": return "Orb"
        case "web searches": return "Web"
        default: return window.label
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
                            if let plan = snapshot?.planName, !plan.isEmpty {
                                Text(plan)
                                    .font(.system(size: 9.5, weight: .medium))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(Capsule().fill(Color.primary.opacity(0.06)))
                            }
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
                                .foregroundStyle(snapshot?.isError == true ? CreditBarTheme.danger : .secondary)
                                .lineLimit(1)
                        }
                    }

                    Spacer(minLength: 8)

                    if isRefreshing {
                        ProgressView()
                            .controlSize(.small)
                    } else if let primary = primaryWindow {
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(BalanceFormatter.formatPercent(primary.remainingPercent))
                                .font(.system(size: 13, weight: .semibold))
                                .monospacedDigit()
                            if let secondary = secondaryWindow {
                                Text("\(shortWindowTag(secondary)) \(BalanceFormatter.formatPercent(secondary.remainingPercent))")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }
                        }
                    } else {
                        Text(snapshot?.isError == true ? "!" : "—")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(snapshot?.isError == true ? CreditBarTheme.danger : .secondary)
                    }
                }

                if let primary = primaryWindow {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(Color.primary.opacity(0.08))
                            Capsule()
                                .fill(CreditBarTheme.quotaGaugeColor(
                                    remainingPercent: primary.remainingPercent,
                                    lowThreshold: account.lowBalanceThreshold ?? 15.0
                                ))
                                .frame(width: max(3, geo.size.width * primary.remainingFraction))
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
            Button("Edit…", action: onEdit)
            Button(account.isPinnedToMenuBar ? "Unpin from Menu Bar" : "Pin to Menu Bar", action: onTogglePin)
            Divider()
            Button("Open in Dashboard", action: onSelect)
            Divider()
            Button("Delete", role: .destructive, action: onDelete)
        }
    }
}

// MARK: - API Credit Row

private struct MenuBarAPIRow: View {
    let account: TrackedAccount
    let snapshot: BalanceSnapshot?
    let burnRate: Double?
    let daysRemaining: Int?
    let isRefreshing: Bool
    let onSelect: () -> Void
    let onRefresh: () -> Void
    let onEdit: () -> Void
    let onTogglePin: () -> Void
    let onDelete: () -> Void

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
                                .foregroundStyle(snapshot?.isError == true ? CreditBarTheme.danger : .secondary)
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
                                .frame(width: max(3, geo.size.width * fraction))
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
            Button("Edit…", action: onEdit)
            Button(account.isPinnedToMenuBar ? "Unpin from Menu Bar" : "Pin to Menu Bar", action: onTogglePin)
            Divider()
            Button("Open in Dashboard", action: onSelect)
            Divider()
            Button("Delete", role: .destructive, action: onDelete)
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
