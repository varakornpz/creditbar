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
        let isCompact = store.preferences.popoverDensity == .compact
        guard listContentHeight > 0 else {
            let estimatedSubHeight = CGFloat(store.enabledSubscriptionAccounts.count) * (isCompact ? 76 : 92)
            let estimatedAPIHeight = CGFloat(store.enabledAPICreditAccounts.count) * (isCompact ? 48 : 58)
            return min(estimatedSubHeight + estimatedAPIHeight + 24, maxListHeight)
        }
        return min(listContentHeight, maxListHeight)
    }

    private var hasBothKinds: Bool {
        !store.enabledSubscriptionAccounts.isEmpty && !store.enabledAPICreditAccounts.isEmpty
    }

    var body: some View {
        VStack(spacing: 0) {
            #if CREDITBAR_DEMO
            if store.isDemoMode {
                DemoModeBanner(compact: true)
            }
            #endif
            if store.isAddProviderWindowOpen {
                ActiveEditorResumeBanner(
                    title: store.activeAddProviderBannerTitle,
                    subtitle: store.activeAddProviderBannerSubtitle,
                    isSigningIn: store.isAddProviderSigningIn,
                    onResume: {
                        WindowLauncher.focusAddProviderIfOpen()
                        dismiss()
                    }
                )
            }
            if store.needsKeychainUnlock {
                KeychainApprovalBanner(
                    lockedNames: store.keychainLockedAccountNames,
                    compact: true,
                    isUnlocking: store.isUnlockingKeychain,
                    onUnlock: {
                        WindowLauncher.openDashboard(using: openWindow)
                        dismiss()
                        Task { await store.unlockKeychainAndRefresh() }
                    }
                )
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
                Text("Connect ChatGPT, Claude, Antigravity, Cursor, and 11 more subscriptions — or prepaid APIs like OpenUncensored and OpenRouter.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)

                if !store.detectedLocalSubscriptions.isEmpty {
                    VStack(spacing: 6) {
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
                        if store.detectedLocalSubscriptions.count > 1 {
                            AccentLinkButton("Connect all (\(store.detectedLocalSubscriptions.count))") {
                                store.connectAllDetectedSubscriptions()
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

                    #if CREDITBAR_DEMO
                    Button("Try demo") {
                        store.enterDemoMode()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    #endif
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity)
            .onAppear {
                store.scanLocalSubscriptions()
            }
        } else if store.enabledSubscriptionAccounts.isEmpty && store.enabledAPICreditAccounts.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "pause.circle")
                    .font(.system(size: 20, weight: .light))
                    .foregroundStyle(.secondary)
                Text("All services are hidden")
                    .font(.subheadline.weight(.medium))
                Text("Re-enable a service in Settings → Providers to display it here.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                HStack(spacing: 8) {
                    Button("Show All") {
                        store.enableAllAccounts()
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)

                    Button("Open Settings") {
                        openSettingsWindow(tab: .providers)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity)
        } else {
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 3) {
                    if !store.enabledSubscriptionAccounts.isEmpty {
                        if hasBothKinds {
                            sectionMicroLabel("Subscriptions")
                        }
                        ForEach(Array(store.enabledSubscriptionAccounts.enumerated()), id: \.element.id) { index, account in
                            MenuBarSubscriptionRow(
                                account: account,
                                snapshot: store.snapshots[account.id],
                                preferences: store.preferences,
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
                                onHide: {
                                    store.setEnabled(accountID: account.id, isEnabled: false)
                                }
                            )
                            if index < store.enabledSubscriptionAccounts.count - 1 {
                                Divider()
                                    .opacity(0.45)
                                    .padding(.leading, 38)
                                    .padding(.trailing, 10)
                            }
                        }
                    }

                    if !store.enabledAPICreditAccounts.isEmpty {
                        if hasBothKinds {
                            sectionMicroLabel("API Credits")
                                .padding(.top, 4)
                        }
                        ForEach(Array(store.enabledAPICreditAccounts.enumerated()), id: \.element.id) { index, account in
                            MenuBarAPIRow(
                                account: account,
                                snapshot: store.snapshots[account.id],
                                preferences: store.preferences,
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
                                onHide: {
                                    store.setEnabled(accountID: account.id, isEnabled: false)
                                }
                            )
                            if index < store.enabledAPICreditAccounts.count - 1 {
                                Divider()
                                    .opacity(0.45)
                                    .padding(.leading, 38)
                                    .padding(.trailing, 10)
                            }
                        }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 8)
                .suppressAppKitScrollBars()
                .background(
                    GeometryReader { proxy in
                        Color.clear.preference(key: PopoverContentHeightKey.self, value: proxy.size.height)
                    }
                )
            }
            .cleanScrollIndicators()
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
                disabled: !store.hasEnabledAccounts,
                isBusy: store.isRefreshingAll,
                help: "Refresh all enabled providers"
            ) {
                Task { await store.refreshAll() }
            } label: {
                RefreshActionIcon(isRefreshing: store.isRefreshingAll, font: .caption, frameSize: 14)
            }

            #if CREDITBAR_DEMO
            if !store.isDemoMode {
                FooterActionButton(help: "Enter Demo Mode") {
                    store.enterDemoMode()
                } label: {
                    Image(systemName: "flask")
                        .font(.caption)
                }
            }
            #endif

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
        if store.isAddProviderWindowOpen && (store.standaloneEditorAccount == nil || store.isAddProviderSigningIn) {
            WindowLauncher.focusAddProviderIfOpen()
            dismiss()
            return
        }
        store.prepareStandaloneAdd()
        WindowLauncher.openAddProvider(using: openWindow)
        dismiss()
    }

    private func openEditProvider(_ account: TrackedAccount) {
        if store.isAddProviderWindowOpen && store.isAddProviderSigningIn {
            WindowLauncher.focusAddProviderIfOpen()
            dismiss()
            return
        }
        store.prepareStandaloneEdit(account)
        WindowLauncher.openAddProvider(using: openWindow)
        dismiss()
    }

    private func openSettingsWindow(tab: SettingsTab? = nil) {
        if let tab {
            store.selectedSettingsTab = tab
        }
        WindowLauncher.openSettings(using: openWindow)
        dismiss()
    }
}

// MARK: - Footer Button with Reliable Hit Target & Hover Pill

private struct FooterActionButton<Label: View>: View {
    var disabled: Bool = false
    var isBusy: Bool = false
    var help: String
    let action: () -> Void
    @ViewBuilder let label: () -> Label

    @State private var isHovered = false

    private var isInteractive: Bool {
        !disabled && !isBusy
    }

    var body: some View {
        Button(action: action) {
            label()
                .foregroundStyle(
                    disabled ? .tertiary : (isHovered && isInteractive ? .primary : .secondary)
                )
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(isHovered && isInteractive ? Color.primary.opacity(0.07) : Color.clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isInteractive)
        .onHover { isHovered = $0 }
        .help(help)
    }
}

// MARK: - Subscription Row

private struct MenuBarSubscriptionRow: View {
    let account: TrackedAccount
    let snapshot: BalanceSnapshot?
    let preferences: AppPreferences
    let isRefreshing: Bool
    let onSelect: () -> Void
    let onRefresh: () -> Void
    let onEdit: () -> Void
    let onTogglePin: () -> Void
    let onHide: () -> Void

    @State private var isHovered = false

    private var isCompact: Bool {
        preferences.popoverDensity == .compact
    }

    private var lowThreshold: Double {
        account.lowBalanceThreshold ?? 15.0
    }

    private var filteredWindows: [QuotaWindow] {
        account.visibleQuotaWindows(from: snapshot?.quotaWindows)
    }

    private var visibleWindows: [QuotaWindow] {
        Array(filteredWindows.prefix(4))
    }

    private var hiddenWindowCount: Int {
        max(0, filteredWindows.count - visibleWindows.count)
    }

    private func percentInk(for window: QuotaWindow) -> Color {
        if window.remainingPercent <= 0.5 {
            return CreditBarTheme.danger
        }
        if window.remainingPercent <= lowThreshold {
            return CreditBarTheme.warning
        }
        return .primary
    }

    private func formattedPercent(for window: QuotaWindow) -> String {
        let pct = BalanceFormatter.formatPercent(window.displayedPercent(style: preferences.quotaMetricStyle))
        return preferences.quotaMetricStyle == .used ? "\(pct) used" : pct
    }

    var body: some View {
        Button(action: onSelect) {
            VStack(alignment: .leading, spacing: isCompact ? 5 : 7) {
                HStack(spacing: 8) {
                    ProviderMarkView(
                        account: account,
                        size: isCompact ? 15 : 16,
                        inset: 0.04,
                        tint: CreditBarTheme.iconInk
                    )
                    .frame(width: 20, height: 20)

                    HStack(spacing: 5) {
                        Text(account.displayName)
                            .font(.system(size: isCompact ? 12.5 : 13, weight: .semibold))
                            .lineLimit(1)
                        if preferences.showPlanBadge, let plan = snapshot?.planName, !plan.isEmpty {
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

                    Spacer(minLength: 6)

                    if isRefreshing {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        HStack(spacing: 5) {
                            StatusDot(status: snapshot?.status, size: 6)
                            if snapshot?.isError == true {
                                let isNetworkErr = snapshot?.status == .networkError
                                Button(isNetworkErr ? "Retry" : "Fix") {
                                    if isNetworkErr {
                                        onRefresh()
                                    } else {
                                        onEdit()
                                    }
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                            } else if preferences.showAccountEmail, let email = account.accountEmail, !email.isEmpty {
                                Text(email)
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                    .layoutPriority(-1)
                            }
                        }
                    }
                }

                if !visibleWindows.isEmpty {
                    VStack(alignment: .leading, spacing: isCompact ? 4.5 : 6) {
                        ForEach(visibleWindows) { window in
                            VStack(alignment: .leading, spacing: isCompact ? 2 : 3) {
                                HStack(alignment: .firstTextBaseline, spacing: 4) {
                                    Text(window.displayTitle)
                                        .font(.system(size: isCompact ? 10.5 : 11, weight: .medium))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)

                                    if preferences.showResetCountdown,
                                       let reset = BalanceFormatter.compactResetCountdown(until: window.resetsAt) {
                                        Text("· resets \(reset)")
                                            .font(.system(size: isCompact ? 10 : 10.5))
                                            .foregroundStyle(.tertiary)
                                            .monospacedDigit()
                                            .lineLimit(1)
                                    } else if let detail = window.detailText, !detail.isEmpty {
                                        Text("· \(detail)")
                                            .font(.system(size: isCompact ? 10 : 10.5))
                                            .foregroundStyle(.tertiary)
                                            .monospacedDigit()
                                            .lineLimit(1)
                                    }

                                    Spacer(minLength: 6)

                                    Text(formattedPercent(for: window))
                                        .font(.system(size: isCompact ? 11 : 11.5, weight: .semibold))
                                        .foregroundStyle(percentInk(for: window))
                                        .monospacedDigit()
                                }

                                if preferences.showProgressBars {
                                    GeometryReader { geo in
                                        ZStack(alignment: .leading) {
                                            Capsule()
                                                .fill(Color.primary.opacity(0.08))
                                            Capsule()
                                                .fill(CreditBarTheme.quotaGaugeColor(
                                                    remainingPercent: window.remainingPercent,
                                                    lowThreshold: lowThreshold,
                                                    style: preferences.gaugeColorStyle
                                                ))
                                                .frame(width: max(3, geo.size.width * window.displayedFraction(style: preferences.quotaMetricStyle)))
                                        }
                                    }
                                    .frame(height: isCompact ? 2.5 : 3.5)
                                }
                            }
                        }

                        if hiddenWindowCount > 0 {
                            Text("+\(hiddenWindowCount) more in Dashboard")
                                .font(.system(size: 10))
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .padding(.leading, 28)
                } else if snapshot?.isError == true {
                    Text(snapshot?.errorMessage ?? "Unable to fetch quota")
                        .font(.caption2)
                        .foregroundStyle(CreditBarTheme.danger)
                        .lineLimit(2)
                        .padding(.leading, 28)
                } else {
                    Text("Waiting for first sync…")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .padding(.leading, 28)
                }

                if account.showExtraSpend, preferences.showExtraSpend, let extra = snapshot?.extraSpendText, !extra.isEmpty {
                    Text(extra)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .lineLimit(1)
                        .padding(.leading, 28)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, isCompact ? 5.5 : 8)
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
            Button("Hide from Menu Bar", action: onHide)
        }
    }
}

// MARK: - API Credit Row

private struct MenuBarAPIRow: View {
    let account: TrackedAccount
    let snapshot: BalanceSnapshot?
    let preferences: AppPreferences
    let burnRate: Double?
    let daysRemaining: Int?
    let isRefreshing: Bool
    let onSelect: () -> Void
    let onRefresh: () -> Void
    let onEdit: () -> Void
    let onTogglePin: () -> Void
    let onHide: () -> Void

    @State private var isHovered = false

    private var isCompact: Bool {
        preferences.popoverDensity == .compact
    }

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
        if account.isSpendOnlyTracker {
            return "MTD spend"
        }
        switch ceiling {
        case .apiTotal(let total):
            return "of \(BalanceFormatter.format(total, currency: currency, compact: true))"
        case .referenceBudget(let ref):
            return "ref \(BalanceFormatter.format(ref, currency: currency, compact: true))"
        case .none:
            guard account.showBurnRate && preferences.showBurnRate else { return nil }
            return BalanceFormatter.paceSummary(
                dailyBurnRate: burnRate,
                daysRemaining: daysRemaining,
                currency: currency
            )
        }
    }

    var body: some View {
        Button(action: onSelect) {
            VStack(spacing: isCompact ? 4 : 6) {
                HStack(spacing: 10) {
                    ProviderMarkView(
                        account: account,
                        size: isCompact ? 15 : 16,
                        inset: 0.04,
                        tint: CreditBarTheme.iconInk
                    )
                    .frame(width: 20, height: 20)

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            Text(account.displayName)
                                .font(.system(size: isCompact ? 12.5 : 13, weight: .medium))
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
                    } else if snapshot?.isError == true {
                        let isNetworkErr = snapshot?.status == .networkError
                        Button(isNetworkErr ? "Retry" : "Fix") {
                            if isNetworkErr {
                                onRefresh()
                            } else {
                                onEdit()
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    } else {
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(BalanceFormatter.format(snapshot?.remaining, currency: currency))
                                .font(.system(size: isCompact ? 12.5 : 13, weight: .semibold))
                                .monospacedDigit()
                                .foregroundStyle(.primary)
                            if let secondary = secondaryMetricText {
                                Text(secondary)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }
                        }
                    }
                }

                if preferences.showProgressBars, let fraction = gaugeFraction {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(Color.primary.opacity(0.08))
                            Capsule()
                                .fill(CreditBarTheme.gaugeColor(for: snapshot?.status, style: preferences.gaugeColorStyle))
                                .frame(width: max(3, geo.size.width * fraction))
                        }
                    }
                    .frame(height: isCompact ? 2 : 2.5)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, isCompact ? 5 : 7)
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
            Button("Hide from Menu Bar", action: onHide)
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
