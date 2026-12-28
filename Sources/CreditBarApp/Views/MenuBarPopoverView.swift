import AppKit
import SwiftUI
import CreditBarCore

struct MenuBarPopoverView: View {
    @Environment(CreditBarStore.self) private var store
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismiss) private var dismiss
    @State private var listContentHeight: CGFloat = 0
    @State private var detailAccountID: UUID? = nil

    private var selectedDetailAccount: TrackedAccount? {
        guard let detailAccountID else { return nil }
        return store.accounts.first(where: { $0.id == detailAccountID })
    }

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
            if let detailAccount = selectedDetailAccount {
                MenuBarAccountDetailView(
                    account: detailAccount,
                    maxScrollHeight: maxListHeight,
                    onBack: {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            detailAccountID = nil
                        }
                    },
                    onEdit: {
                        openEditProvider(detailAccount)
                    },
                    onOpenDashboard: {
                        store.dashboardSelection = .account(detailAccount.id)
                        openDashboard()
                    }
                )
                .id(detailAccount.id)
                .transition(.opacity)
            } else {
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
                if let update = store.visibleAvailableUpdate {
                    let isDownloading: Bool = {
                        if case .downloading = store.updateState { return true }
                        return false
                    }()
                    let downloadedURL: URL? = {
                        if case .downloaded(_, let url) = store.updateState { return url }
                        return nil
                    }()
                    UpdateAvailableBanner(
                        release: update,
                        compact: true,
                        isDownloading: isDownloading,
                        downloadedFileURL: downloadedURL,
                        errorMessage: store.updateState.errorMessage,
                        onPrimaryAction: {
                            if let downloadedURL {
                                store.openDownloadedUpdate(downloadedURL)
                                dismiss()
                            } else {
                                openSettingsWindow(tab: .general)
                            }
                        },
                        onDismiss: {
                            store.dismissUpdateBannerForSession(update.version)
                        }
                    )
                }
                if store.preferences.hideMenuBarValues && store.preferences.menuBarDisplayMode != .iconOnly {
                    privacyModeBanner
                }
                accountListSection
                Divider()
                footerSection
            }
        }
        .frame(width: 354)
        .animation(.easeInOut(duration: 0.16), value: detailAccountID)
        .onDisappear {
            detailAccountID = nil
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
                Text("All providers are hidden")
                    .font(.subheadline.weight(.medium))
                Text("Re-enable a provider in Settings → Providers to display it here.")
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
                                onInspect: {
                                    withAnimation(.easeInOut(duration: 0.16)) {
                                        detailAccountID = account.id
                                    }
                                },
                                onOpenDashboard: {
                                    store.dashboardSelection = .account(account.id)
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
                                onInspect: {
                                    withAnimation(.easeInOut(duration: 0.16)) {
                                        detailAccountID = account.id
                                    }
                                },
                                onOpenDashboard: {
                                    store.dashboardSelection = .account(account.id)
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

    private var privacyModeBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "eye.slash")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
            Text("Menu Bar values hidden (Privacy)")
                .font(.caption2.weight(.medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 4)
            AccentLinkButton("Show") {
                store.updatePreferences { $0.hideMenuBarValues = false }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color.primary.opacity(0.04))
        .overlay(alignment: .bottom) {
            Divider().opacity(0.6)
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
    let onInspect: () -> Void
    let onOpenDashboard: () -> Void
    let onRefresh: () -> Void
    let onEdit: () -> Void
    let onTogglePin: () -> Void
    let onHide: () -> Void

    @State private var isHovered = false

    private var isCompact: Bool {
        preferences.popoverDensity == .compact
    }

    private var lowThreshold: Double? {
        account.lowBalanceThreshold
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
        if let lowThreshold, window.remainingPercent <= lowThreshold {
            return CreditBarTheme.warning
        }
        return .primary
    }

    private func formattedPercent(for window: QuotaWindow) -> String {
        let pct = BalanceFormatter.formatPercent(window.displayedPercent(style: preferences.quotaMetricStyle))
        return preferences.quotaMetricStyle == .used ? "\(pct) used" : pct
    }

    var body: some View {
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
                            Image(systemName: "chevron.right")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(.tertiary)
                                .opacity(isHovered ? 0.9 : 0.0)
                                .frame(width: 8)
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
                            Text("+\(hiddenWindowCount) more window\(hiddenWindowCount == 1 ? "" : "s")")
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
        .onTapGesture(perform: onInspect)
        .onHover { isHovered = $0 }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(account.displayName)
        .accessibilityAction { onInspect() }
        .contextMenu {
            Button("Quick Controls", action: onInspect)
            Button("Refresh now", action: onRefresh)
            Button("Edit Auth…", action: onEdit)
            Button(account.isPinnedToMenuBar ? "Unpin from Menu Bar" : "Pin to Menu Bar", action: onTogglePin)
            Divider()
            Button("Open in Dashboard", action: onOpenDashboard)
            Divider()
            Button("Hide from Popover & Widgets", action: onHide)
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
    let onInspect: () -> Void
    let onOpenDashboard: () -> Void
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
        VStack(spacing: isCompact ? 4 : 6) {
                HStack(spacing: 8) {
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
                                .font(.system(size: isCompact ? 12.5 : 13, weight: .semibold))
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
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(.tertiary)
                            .opacity(isHovered ? 0.9 : 0.0)
                            .frame(width: 8)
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
        .onTapGesture(perform: onInspect)
        .onHover { isHovered = $0 }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(account.displayName)
        .accessibilityAction { onInspect() }
        .contextMenu {
            Button("Quick Controls", action: onInspect)
            Button("Refresh now", action: onRefresh)
            Button("Edit Key / Endpoint…", action: onEdit)
            Button(account.isPinnedToMenuBar ? "Unpin from Menu Bar" : "Pin to Menu Bar", action: onTogglePin)
            Divider()
            Button("Open in Dashboard", action: onOpenDashboard)
            Divider()
            Button("Hide from Popover & Widgets", action: onHide)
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

private struct PopoverDetailHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

// MARK: - Control Center-Style In-Place Provider Drill-Down

private struct MenuBarAccountDetailView: View {
    @Environment(CreditBarStore.self) private var store
    let account: TrackedAccount
    let maxScrollHeight: CGFloat
    let onBack: () -> Void
    let onEdit: () -> Void
    let onOpenDashboard: () -> Void

    private enum InlineField: Hashable {
        case lowAlert
        case refBudget
    }

    private struct WindowControlOption: Identifiable {
        let id: String
        let title: String
    }

    @State private var detailContentHeight: CGFloat = 0
    @State private var copiedValue = false
    @State private var lowAlertDraft: String = ""
    @State private var refBudgetDraft: String = ""
    @State private var savedPulse = false
    @FocusState private var focusedField: InlineField?

    private var snapshot: BalanceSnapshot? { store.snapshots[account.id] }
    private var isRefreshing: Bool { store.refreshingAccountIDs.contains(account.id) }
    private var burnRate: Double? { store.dailyBurnRate(for: account.id) }
    private var runwayDays: Int? { store.estimatedDaysRemaining(for: account.id) }
    private var currency: String { snapshot?.currency ?? account.defaultCurrency }
    private var preset: ProviderPreset? { store.allPresets.first { $0.id == account.presetID } }

    private var docsURL: URL? {
        let raw = account.isSubscription ? account.subscriptionProvider?.docsURL : preset?.docsURL
        guard let raw, let url = URL(string: raw) else { return nil }
        return url
    }

    private var docsLabel: String {
        if account.isSubscription {
            return "Usage"
        }
        return account.isAdminCostTracker ? "Admin Keys" : "Top up"
    }

    private var resolvedDetailScrollHeight: CGFloat {
        guard detailContentHeight > 0 else {
            return min(340, maxScrollHeight)
        }
        return min(detailContentHeight, maxScrollHeight)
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
        VStack(spacing: 0) {
            detailHeader
            Divider()

            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 10) {
                    if account.isSubscription {
                        subscriptionMetricsCard
                    } else {
                        apiMetricsCard
                    }

                    quickControlsCard
                }
                .padding(10)
                .suppressAppKitScrollBars()
                .background(
                    GeometryReader { proxy in
                        Color.clear.preference(key: PopoverDetailHeightKey.self, value: proxy.size.height)
                    }
                )
            }
            .cleanScrollIndicators()
            .frame(height: resolvedDetailScrollHeight)
            .onPreferenceChange(PopoverDetailHeightKey.self) { height in
                if abs(detailContentHeight - height) > 0.5 {
                    detailContentHeight = height
                }
            }

            Divider()
            detailFooter
        }
        .onAppear(perform: syncDrafts)
        .onDisappear {
            commitActiveDraftIfNeeded()
        }
        .onChange(of: focusedField) { oldValue, newValue in
            if oldValue != nil && oldValue != newValue {
                commitActiveDraftIfNeeded()
            }
        }
        .onChange(of: account.lowBalanceThreshold) { _, _ in syncDrafts() }
        .onChange(of: account.referenceBudget) { _, _ in syncDrafts() }
    }

    // MARK: - Header

    private var detailHeader: some View {
        HStack(spacing: 8) {
            FooterActionButton(help: "Back to providers (⌘[)") {
                commitActiveDraftIfNeeded()
                onBack()
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 11, weight: .semibold))
                    Text("Back")
                        .font(.caption.weight(.medium))
                }
            }
            .keyboardShortcut("[", modifiers: .command)

            Divider()
                .frame(height: 14)
                .opacity(0.6)

            ProviderMarkView(
                account: account,
                size: 15,
                inset: 0.04,
                tint: account.isEnabled ? CreditBarTheme.iconInk : .secondary
            )
            .frame(width: 18, height: 18)

            HStack(spacing: 5) {
                Text(account.displayName)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                if store.preferences.showPlanBadge, let plan = snapshot?.planName, !plan.isEmpty {
                    Text(plan)
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(Color.primary.opacity(0.06)))
                }
                if !account.isEnabled {
                    Text("Hidden")
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(Color.primary.opacity(0.05)))
                }
            }

            Spacer(minLength: 4)

            FooterActionButton(isBusy: isRefreshing, help: "Refresh \(account.displayName)") {
                Task { await store.refreshAccount(id: account.id) }
            } label: {
                RefreshActionIcon(isRefreshing: isRefreshing, font: .caption, frameSize: 14)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 7)
    }

    // MARK: - Live Subscription Metrics Card

    private var subscriptionMetricsCard: some View {
        let metricStyle = store.preferences.quotaMetricStyle
        let lowThreshold = account.lowBalanceThreshold

        return VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                StatusDot(status: snapshot?.status, size: 6.5)
                Text(CreditBarTheme.statusLabel(for: snapshot?.status, isSubscription: true))
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
                if store.preferences.showAccountEmail, let email = account.accountEmail, !email.isEmpty {
                    Text("·")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                    Text(email)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 4)
                Text(BalanceFormatter.relativeTime(from: snapshot?.fetchedAt))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .monospacedDigit()
            }

            if let windows = snapshot?.quotaWindows, !windows.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(windows) { window in
                        let isHidden = account.hiddenQuotaWindowIDs.contains(window.id)
                        let pctText = BalanceFormatter.formatPercent(window.displayedPercent(style: metricStyle))
                        let isLow = lowThreshold.map { window.remainingPercent <= $0 } ?? false

                        VStack(alignment: .leading, spacing: 4) {
                            HStack(alignment: .firstTextBaseline, spacing: 5) {
                                Text(window.displayTitle)
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(isHidden ? .secondary : .primary)
                                if isHidden {
                                    Text("Hidden")
                                        .font(.system(size: 8.5, weight: .medium))
                                        .foregroundStyle(.tertiary)
                                        .padding(.horizontal, 4.5)
                                        .padding(.vertical, 1)
                                        .background(Capsule().fill(Color.primary.opacity(0.06)))
                                }
                                Spacer(minLength: 4)
                                Text("\(pctText) \(metricStyle.shortSuffix)")
                                    .font(.caption.weight(.semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(
                                        window.remainingPercent <= 0.5
                                            ? CreditBarTheme.danger
                                            : (isLow ? CreditBarTheme.warning : .primary)
                                    )
                            }

                            if store.preferences.showProgressBars {
                                GeometryReader { geo in
                                    ZStack(alignment: .leading) {
                                        Capsule().fill(Color.primary.opacity(0.08))
                                        Capsule()
                                            .fill(CreditBarTheme.quotaGaugeColor(
                                                remainingPercent: window.remainingPercent,
                                                lowThreshold: lowThreshold,
                                                style: store.preferences.gaugeColorStyle
                                            ))
                                            .opacity(isHidden ? 0.45 : 1.0)
                                            .frame(width: max(3, geo.size.width * window.displayedFraction(style: metricStyle)))
                                    }
                                }
                                .frame(height: 4)
                            }

                            HStack(spacing: 4) {
                                let oppositeText = metricStyle == .used
                                    ? "\(BalanceFormatter.formatPercent(window.remainingPercent)) left"
                                    : "\(BalanceFormatter.formatPercent(window.usedPercent)) used"
                                Text(oppositeText)
                                    .font(.system(size: 10))
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                                if let detail = window.detailText, !detail.isEmpty {
                                    Text("· \(detail)")
                                        .font(.system(size: 10))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 4)
                                if store.preferences.showResetCountdown,
                                   let short = BalanceFormatter.compactResetCountdown(until: window.resetsAt) {
                                    if let exact = BalanceFormatter.exactResetTime(window.resetsAt) {
                                        Text("\(short) · \(exact)")
                                            .font(.system(size: 10))
                                            .foregroundStyle(.secondary)
                                            .monospacedDigit()
                                    } else if let countdown = BalanceFormatter.resetCountdown(until: window.resetsAt) {
                                        Text(countdown)
                                            .font(.system(size: 10))
                                            .foregroundStyle(.secondary)
                                            .monospacedDigit()
                                    }
                                } else if !store.preferences.showResetCountdown,
                                          let exact = BalanceFormatter.exactResetTime(window.resetsAt) {
                                    Text(exact)
                                        .font(.system(size: 10))
                                        .foregroundStyle(.secondary)
                                        .monospacedDigit()
                                }
                            }
                        }
                    }
                }
            } else if snapshot?.isError == true {
                detailErrorBox(
                    message: snapshot?.errorMessage ?? "Authentication error",
                    actionTitle: snapshot?.status == .networkError ? "Retry" : "Sign in again",
                    action: {
                        if snapshot?.status == .networkError {
                            Task { await store.refreshAccount(id: account.id) }
                        } else {
                            onEdit()
                        }
                    }
                )
            } else {
                Text("Waiting for first sync…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if account.showExtraSpend, store.preferences.showExtraSpend,
               let extra = snapshot?.extraSpendText, !extra.isEmpty {
                Divider().opacity(0.5)
                HStack {
                    Text("Additional usage")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(extra)
                        .font(.caption2.weight(.medium))
                        .monospacedDigit()
                }
            }
        }
        .padding(11)
        .hairlineSurface(cornerRadius: 8)
    }

    // MARK: - Live API Credit / Admin Cost Metrics Card

    private var apiMetricsCard: some View {
        let formatted = BalanceFormatter.format(snapshot?.remaining, currency: currency)
        let ceiling = snapshot?.ceiling(referenceBudget: account.referenceBudget) ?? .none

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                StatusDot(status: snapshot?.status, size: 6.5)
                Text(
                    account.isSpendOnlyTracker
                        ? "Month-to-Date Spend"
                        : (account.isAdminCostTracker ? "Est. Remaining (Monthly)" : "Remaining Balance")
                )
                .font(.caption2.weight(.medium))
                .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                if snapshot?.remaining != nil {
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString("\(formatted) \(currency)", forType: .string)
                        copiedValue = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.3) {
                            copiedValue = false
                        }
                    } label: {
                        Image(systemName: copiedValue ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(copiedValue ? CreditBarTheme.healthy : .secondary)
                    }
                    .buttonStyle(.plain)
                    .help(copiedValue ? "Copied" : (account.isSpendOnlyTracker ? "Copy MTD spend" : "Copy balance"))
                }
            }

            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(formatted)
                    .font(.system(size: 22, weight: .semibold))
                    .monospacedDigit()
                Text(currency)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Text(BalanceFormatter.relativeTime(from: snapshot?.fetchedAt))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .monospacedDigit()
            }

            switch ceiling {
            case .apiTotal(let total):
                if let fraction = snapshot?.remainingFraction(referenceBudget: nil) {
                    VStack(alignment: .leading, spacing: 3.5) {
                        if store.preferences.showProgressBars {
                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(Color.primary.opacity(0.08))
                                    Capsule()
                                        .fill(CreditBarTheme.gaugeColor(for: snapshot?.status, style: store.preferences.gaugeColorStyle))
                                        .frame(width: max(3, geo.size.width * fraction))
                                }
                            }
                            .frame(height: 4)
                        }
                        HStack {
                            if let used = snapshot?.used {
                                Text("Used \(BalanceFormatter.format(used, currency: currency))")
                                    .font(.system(size: 10))
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }
                            Spacer()
                            Text(
                                account.isAdminCostTracker
                                    ? "Budget \(BalanceFormatter.format(total, currency: currency))"
                                    : "Limit \(BalanceFormatter.format(total, currency: currency))"
                            )
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                        }
                    }
                }
            case .referenceBudget(let ref):
                if let fraction = snapshot?.remainingFraction(referenceBudget: ref) {
                    VStack(alignment: .leading, spacing: 3.5) {
                        if store.preferences.showProgressBars {
                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(Color.primary.opacity(0.08))
                                    Capsule()
                                        .fill(CreditBarTheme.gaugeColor(for: snapshot?.status, style: store.preferences.gaugeColorStyle))
                                        .frame(width: max(3, geo.size.width * fraction))
                                }
                            }
                            .frame(height: 4)
                        }
                        HStack {
                            Text("\(Int((fraction * 100).rounded()))% of reference")
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                            Spacer()
                            Text("Ref. \(BalanceFormatter.format(ref, currency: currency))")
                                .font(.system(size: 10))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                    }
                }
            case .none:
                Text(
                    account.isAdminCostTracker
                        ? "Admin cost tracker · set Ref. budget below to track remaining"
                        : "Prepaid wallet · \(account.hostDisplay)"
                )
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }

            if let error = snapshot?.errorMessage, snapshot?.isError == true {
                let isNet = snapshot?.status == .networkError
                detailErrorBox(
                    message: error,
                    actionTitle: isNet ? "Retry" : (snapshot?.status == .parseError ? "Fix mapping" : "Update key"),
                    action: {
                        if isNet {
                            Task { await store.refreshAccount(id: account.id) }
                        } else {
                            onEdit()
                        }
                    }
                )
            }

            Divider().opacity(0.5)

            HStack {
                if account.isSpendOnlyTracker {
                    let utcDay: Int = {
                        var cal = Calendar(identifier: .gregorian)
                        cal.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
                        return max(cal.component(.day, from: snapshot?.fetchedAt ?? Date()), 1)
                    }()
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Avg. daily (MTD)")
                            .font(.system(size: 10))
                            .foregroundStyle(.tertiary)
                        if let spend = snapshot?.used ?? snapshot?.remaining {
                            Text("\(BalanceFormatter.format(spend / Double(utcDay), currency: currency))/day")
                                .font(.caption.weight(.medium))
                                .monospacedDigit()
                        } else {
                            Text("—")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 1) {
                        Text("Monthly budget")
                            .font(.system(size: 10))
                            .foregroundStyle(.tertiary)
                        Text("Not set")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("7-day pace")
                            .font(.system(size: 10))
                            .foregroundStyle(.tertiary)
                        if let rate = burnRate {
                            Text("-\(BalanceFormatter.format(rate, currency: currency))/day")
                                .font(.caption.weight(.medium))
                                .monospacedDigit()
                        } else {
                            Text("Collecting data")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 1) {
                        Text("Est. runway")
                            .font(.system(size: 10))
                            .foregroundStyle(.tertiary)
                        if let days = runwayDays {
                            Text(days > 365 ? ">1 year" : "~\(days) days")
                                .font(.caption.weight(.medium))
                                .monospacedDigit()
                        } else {
                            Text("—")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
        .padding(11)
        .hairlineSurface(cornerRadius: 8)
    }

    // MARK: - Inline Quick Controls Card

    private var pinModeContextNote: String? {
        if store.preferences.hideMenuBarValues && store.preferences.menuBarDisplayMode != .iconOnly {
            return "Hidden while Privacy mode is on"
        }
        let mode = store.preferences.menuBarDisplayMode
        if mode != .pinnedAccount && mode != .iconOnly {
            return "Menu Bar currently shows \(mode.label)"
        }
        return nil
    }

    private var quickControlsCard: some View {
        let showsExtraSpendToggle = account.isSubscription
            && ((account.subscriptionProvider?.supportsExtraSpend ?? false) || snapshot?.extraSpendText != nil)

        return VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("Quick Controls")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if savedPulse {
                    Label("Saved", systemImage: "checkmark")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(CreditBarTheme.healthy)
                        .transition(.opacity)
                } else if account.isSubscription && !account.hiddenQuotaWindowIDs.isEmpty {
                    AccentLinkButton("Show all") {
                        store.resetQuotaWindowVisibility(accountID: account.id)
                    }
                }
            }

            VStack(spacing: 7) {
                controlToggleRow(
                    title: "Pin to Menu Bar",
                    subtitle: pinModeContextNote,
                    isOn: Binding(
                        get: { account.isPinnedToMenuBar },
                        set: { store.setPinned(accountID: account.id, isPinned: $0) }
                    )
                )

                Divider().opacity(0.45)

                controlToggleRow(
                    title: "Show in Popover & Widgets",
                    isOn: Binding(
                        get: { account.isEnabled },
                        set: { store.setEnabled(accountID: account.id, isEnabled: $0) }
                    )
                )

                if account.isSubscription {
                    if windowOptions.count > 1 {
                        Divider().opacity(0.45)
                        ForEach(windowOptions) { option in
                            let isOn = activeWindowIDs.contains(option.id)
                            let isLast = isOn && activeWindowIDs.count == 1
                            controlToggleRow(
                                title: "Show \(option.title)",
                                secondaryTitle: true,
                                isDisabled: isLast,
                                isOn: Binding(
                                    get: { isOn },
                                    set: { newValue in
                                        guard !(isLast && !newValue) else { return }
                                        store.setQuotaWindowVisibility(
                                            accountID: account.id,
                                            windowID: option.id,
                                            isVisible: newValue
                                        )
                                    }
                                )
                            )
                        }
                    }

                    if showsExtraSpendToggle {
                        Divider().opacity(0.45)
                        controlToggleRow(
                            title: "Show extra usage spend",
                            secondaryTitle: true,
                            isOn: Binding(
                                get: { account.showExtraSpend },
                                set: { store.setShowExtraSpend(accountID: account.id, show: $0) }
                            )
                        )
                    }

                    Divider().opacity(0.45)

                    HStack(spacing: 6) {
                        Text("Low quota alert")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        TextField("Off", text: $lowAlertDraft)
                            .textFieldStyle(.roundedBorder)
                            .font(.caption.monospacedDigit())
                            .multilineTextAlignment(.trailing)
                            .frame(width: 50)
                            .focused($focusedField, equals: .lowAlert)
                            .onSubmit {
                                commitSubscriptionThreshold()
                                focusedField = nil
                            }
                        Text("%")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    if !account.isSpendOnlyTracker {
                        Divider().opacity(0.45)
                        controlToggleRow(
                            title: "Show daily burn rate",
                            secondaryTitle: true,
                            isOn: Binding(
                                get: { account.showBurnRate },
                                set: { store.setShowBurnRate(accountID: account.id, show: $0) }
                            )
                        )
                    }

                    Divider().opacity(0.45)

                    HStack(spacing: 6) {
                        Text("Low alert")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        TextField("Off", text: $lowAlertDraft)
                            .textFieldStyle(.roundedBorder)
                            .font(.caption.monospacedDigit())
                            .multilineTextAlignment(.trailing)
                            .frame(width: 64)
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

                    HStack(spacing: 6) {
                        Text(account.isAdminCostTracker ? "Monthly budget" : "Ref. budget")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        TextField("Optional", text: $refBudgetDraft)
                            .textFieldStyle(.roundedBorder)
                            .font(.caption.monospacedDigit())
                            .multilineTextAlignment(.trailing)
                            .frame(width: 64)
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
            }
            .padding(10)
            .hairlineSurface(cornerRadius: 8)
        }
    }

    private func controlToggleRow(
        title: String,
        subtitle: String? = nil,
        secondaryTitle: Bool = false,
        isDisabled: Bool = false,
        isOn: Binding<Bool>
    ) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.caption)
                    .foregroundStyle(secondaryTitle ? .secondary : .primary)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 9.5))
                        .foregroundStyle(.tertiary)
                }
            }
            Spacer(minLength: 8)
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
                .disabled(isDisabled)
        }
    }

    private func detailErrorBox(message: String, actionTitle: String, action: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(message)
                .font(.caption2)
                .foregroundStyle(CreditBarTheme.danger)
                .fixedSize(horizontal: false, vertical: true)
            Button(actionTitle, action: action)
                .buttonStyle(.bordered)
                .controlSize(.mini)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(CreditBarTheme.danger.opacity(0.09))
        )
    }

    // MARK: - Detail Footer

    private var detailFooter: some View {
        HStack(spacing: 4) {
            FooterActionButton(help: account.isSubscription ? "Edit sign-in & account settings" : "Edit API key & endpoint") {
                commitActiveDraftIfNeeded()
                onEdit()
            } label: {
                Label(account.isSubscription ? "Edit Auth…" : "Edit Key…", systemImage: "slider.horizontal.3")
                    .font(.caption.weight(.medium))
            }

            FooterActionButton(help: "Inspect \(account.displayName) in full Dashboard") {
                commitActiveDraftIfNeeded()
                onOpenDashboard()
            } label: {
                Label("Dashboard", systemImage: "macwindow")
                    .font(.caption.weight(.medium))
            }

            Spacer(minLength: 4)

            if let docsURL {
                FooterActionButton(help: "Open \(docsLabel) in browser") {
                    NSWorkspace.shared.open(docsURL)
                } label: {
                    HStack(spacing: 3) {
                        Text(docsLabel)
                            .font(.caption)
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 9, weight: .semibold))
                    }
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
    }

    // MARK: - Inline Threshold Helpers

    private func syncDrafts() {
        if account.isSubscription {
            lowAlertDraft = account.lowBalanceThreshold.map { String(Int($0.rounded())) } ?? ""
            refBudgetDraft = ""
        } else {
            lowAlertDraft = account.lowBalanceThreshold.map { String(format: "%.2f", $0) } ?? ""
            refBudgetDraft = account.referenceBudget.map { String(format: "%.2f", $0) } ?? ""
        }
    }

    private func commitActiveDraftIfNeeded() {
        if account.isSubscription {
            commitSubscriptionThreshold()
        } else {
            commitAPIThresholds()
        }
    }

    private func flashSaved() {
        withAnimation(.easeInOut(duration: 0.15)) {
            savedPulse = true
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.3) {
            withAnimation(.easeInOut(duration: 0.2)) {
                savedPulse = false
            }
        }
    }

    private func commitSubscriptionThreshold() {
        let parsed = BalanceFormatter.parseThresholdInput(lowAlertDraft)
        guard parsed.valid else {
            syncDrafts()
            return
        }
        let normalized = parsed.value.map { min(max($0.rounded(), 1), 99) }
        guard normalized != account.lowBalanceThreshold else {
            syncDrafts()
            return
        }
        store.updateQuickThresholds(accountID: account.id, lowBalanceThreshold: normalized)
        syncDrafts()
        flashSaved()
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
            syncDrafts()
            return
        }
        store.updateQuickThresholds(
            accountID: account.id,
            lowBalanceThreshold: lowVal,
            referenceBudget: refVal,
            updateReferenceBudget: true
        )
        syncDrafts()
        flashSaved()
    }
}
