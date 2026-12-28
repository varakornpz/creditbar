import AppKit
import SwiftUI
import CreditBarCore

enum SettingsTab: String, CaseIterable, Identifiable {
    case general
    case providers
    case info
    case appearance

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return "General"
        case .providers: return "Providers"
        case .info: return "Info"
        case .appearance: return "Appearance"
        }
    }

    var symbol: String {
        switch self {
        case .general: return "gearshape"
        case .providers: return "square.grid.2x2"
        case .info: return "list.bullet.rectangle.portrait"
        case .appearance: return "paintbrush"
        }
    }
}

struct SettingsView: View {
    @Environment(CreditBarStore.self) private var store
    @Environment(\.openWindow) private var openWindow

    @State private var selectedTab: SettingsTab
    @State private var copiedPath = false
    @State private var pendingDeleteAccount: TrackedAccount?

    init(initialTab: SettingsTab = .general) {
        _selectedTab = State(initialValue: initialTab)
    }

    var body: some View {
        VStack(spacing: 0) {
            settingsHeaderBar
            Divider()

            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 18) {
                    switch selectedTab {
                    case .general:
                        generalTab
                    case .providers:
                        providersTab
                    case .info:
                        infoTab
                    case .appearance:
                        appearanceTab
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 16)
                .padding(.bottom, 22)
                .suppressAppKitScrollBars()
            }
            .cleanScrollIndicators()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 560, height: 676)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear {
            store.scanLocalSubscriptions()
        }
        .alert(
            "Remove \(pendingDeleteAccount?.displayName ?? "Provider")?",
            isPresented: Binding(
                get: { pendingDeleteAccount != nil },
                set: { if !$0 { pendingDeleteAccount = nil } }
            ),
            presenting: pendingDeleteAccount
        ) { account in
            Button("Remove", role: .destructive) {
                store.deleteAccount(id: account.id)
                pendingDeleteAccount = nil
            }
            Button("Cancel", role: .cancel) {
                pendingDeleteAccount = nil
            }
        } message: { account in
            Text("This removes \(account.displayName) and its stored credentials from CreditBar.")
        }
    }

    // MARK: - Native macOS Categorized Header Bar

    private var settingsHeaderBar: some View {
        HStack(spacing: 8) {
            Spacer(minLength: 0)
            ForEach(SettingsTab.allCases) { tab in
                SettingsHeaderTabButton(
                    tab: tab,
                    isSelected: selectedTab == tab,
                    action: { selectedTab = tab }
                )
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    // MARK: - General Tab

    @ViewBuilder
    private var generalTab: some View {
        settingsSection(title: "Behavior & Alerts") {
            SettingsCard {
                SettingsRow {
                    Text("Auto-refresh interval")
                    Spacer(minLength: 12)
                    Picker("", selection: Binding(
                        get: { store.preferences.refreshIntervalMinutes },
                        set: { newValue in store.updatePreferences { $0.refreshIntervalMinutes = newValue } }
                    )) {
                        Text("Every 5 minutes").tag(5)
                        Text("Every 15 minutes").tag(15)
                        Text("Every 30 minutes").tag(30)
                        Text("Every 60 minutes").tag(60)
                    }
                    .labelsHidden()
                    .frame(width: 158)
                }

                SettingsRowDivider()

                SettingsToggleRow(
                    title: "Notify when balance or quota drops below threshold",
                    isOn: Binding(
                        get: { store.preferences.notifyOnLowBalance },
                        set: { newValue in store.updatePreferences { $0.notifyOnLowBalance = newValue } }
                    )
                )

                SettingsRowDivider()

                SettingsToggleRow(
                    title: "Always show icon in Dock",
                    subtitle: "When off, CreditBar appears in the Dock and ⌘Tab only while a window is open, then hides quietly in the Menu Bar.",
                    isOn: Binding(
                        get: { store.preferences.showDockIcon },
                        set: { newValue in store.updatePreferences { $0.showDockIcon = newValue } }
                    )
                )
            }
        }

        #if CREDITBAR_DEMO
        settingsSection(title: "Demo & Preview") {
            SettingsCard {
                SettingsRow {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(store.isDemoMode ? "Demo mode is active" : "Isolated demo mode")
                            .font(.body)
                        Text("Preview ChatGPT, Claude, Antigravity, prepaid APIs, and Desktop Widgets offline without touching real keys.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 12)
                    if store.isDemoMode {
                        HStack(spacing: 8) {
                            Button("Reset") {
                                store.resetDemoMode()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            Button("Exit demo") {
                                store.exitDemoMode()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    } else {
                        Button("Enter demo") {
                            store.enterDemoMode()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
            }
        }
        #endif

        settingsSection(title: "Storage & Security") {
            SettingsCard {
                SettingsRow {
                    Text("Secrets")
                    Spacer(minLength: 12)
                    Text("macOS Keychain (com.creditbar.apikeys)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                SettingsRowDivider()

                SettingsRow {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Shared snapshot file")
                        Text(store.storageLocationPath)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                    }
                    Spacer(minLength: 8)
                    HoverUtilityButton(helpText: copiedPath ? "Copied" : "Copy path") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(store.storageLocationPath, forType: .string)
                        copiedPath = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                            copiedPath = false
                        }
                    } label: {
                        Image(systemName: copiedPath ? "checkmark" : "doc.on.doc")
                            .font(.caption)
                            .foregroundStyle(copiedPath ? CreditBarTheme.healthy : .secondary)
                    }
                }
            }
        }
    }

    // MARK: - Providers Tab (Add, Manage & Auto-Detect Providers)

    @ViewBuilder
    private var providersTab: some View {
        settingsSection(title: "Add Provider") {
            HStack(spacing: 10) {
                SettingsQuickAddCard(
                    symbol: "gauge.with.dots.needle.67percent",
                    title: "Add Subscription",
                    subtitle: "\(SubscriptionProvider.allCases.count) AI plans · ChatGPT, Claude, Antigravity…",
                    action: {
                        store.prepareStandaloneAdd(NewAccountDraftRequest(kind: .subscription))
                        WindowLauncher.openAddProvider(using: openWindow)
                    }
                )

                SettingsQuickAddCard(
                    symbol: "key",
                    title: "Add API Credits",
                    subtitle: "Pay-as-you-go · Prepaid wallets & JSON",
                    action: {
                        store.prepareStandaloneAdd(NewAccountDraftRequest(kind: .apiCredit))
                        WindowLauncher.openAddProvider(using: openWindow)
                    }
                )
            }
        }

        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Text("Connected Providers")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)
                if !store.sortedAccounts.isEmpty {
                    Text("· \(store.sortedAccounts.count)")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .monospacedDigit()
                }
                Spacer()
            }
            .frame(height: 22)
            .padding(.horizontal, 2)

            SettingsCard {
                if store.sortedAccounts.isEmpty {
                    SettingsRow {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("No providers connected yet")
                                .font(.body)
                            Text("Add a Subscription or Pay-as-you-go API above, or connect a detected app below.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                } else {
                    ForEach(Array(store.sortedAccounts.enumerated()), id: \.element.id) { index, account in
                        connectedProviderRow(for: account)
                        if index < store.sortedAccounts.count - 1 {
                            SettingsRowDivider()
                        }
                    }
                }
            }
        }

        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("Detected on This Mac")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)
                Spacer()
                Button {
                    store.scanLocalSubscriptions()
                } label: {
                    Label("Rescan", systemImage: "arrow.clockwise")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            .frame(height: 22)
            .padding(.horizontal, 2)

            SettingsCard {
                if store.detectedLocalSubscriptions.isEmpty {
                    SettingsRow {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("No local CLI or desktop app sessions found")
                                .font(.body)
                            Text("Sign in to Antigravity (agy), Codex CLI, Claude Code, Cursor, or Gemini CLI, then click Rescan.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 12)
                        Button("Scan again") {
                            store.scanLocalSubscriptions()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                } else {
                    ForEach(Array(store.detectedLocalSubscriptions.enumerated()), id: \.element.id) { index, detected in
                        let alreadyAdded = store.accounts.contains { $0.subscriptionProvider == detected.provider }
                        SettingsRow {
                            ProviderMarkView(
                                presetID: detected.provider.presetID,
                                iconName: detected.provider.iconName,
                                fallbackSymbol: detected.provider.iconSymbol,
                                size: 16,
                                inset: 0.04,
                                tint: CreditBarTheme.iconInk
                            )
                            .frame(width: 20, height: 20)

                            VStack(alignment: .leading, spacing: 1) {
                                Text(detected.provider.displayName)
                                    .font(.body)
                                Text(detected.accountLabel ?? detected.sourceDescription)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 12)
                            if alreadyAdded && !store.isDemoMode {
                                Label("Connected", systemImage: "checkmark.circle.fill")
                                    .font(.caption)
                                    .foregroundStyle(CreditBarTheme.healthy)
                            } else {
                                Button("Connect") {
                                    store.connectDetectedSubscription(detected)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                        }
                        if index < store.detectedLocalSubscriptions.count - 1 {
                            SettingsRowDivider()
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func connectedProviderRow(for account: TrackedAccount) -> some View {
        let snapshot = store.snapshots[account.id]
        let badgeText = providerKindBadge(for: account, snapshot: snapshot)
        let subtitle = providerRowSummary(for: account, snapshot: snapshot)

        SettingsRow {
            ProviderMarkView(
                account: account,
                size: 16,
                inset: 0.04,
                tint: account.isEnabled ? CreditBarTheme.iconInk : .secondary
            )
            .frame(width: 20, height: 20)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(account.displayName)
                        .font(.body)
                        .foregroundStyle(account.isEnabled ? .primary : .secondary)
                        .lineLimit(1)

                    Text(badgeText)
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 5.5)
                        .padding(.vertical, 1.5)
                        .background(Capsule().fill(Color.primary.opacity(0.06)))

                    if !account.isEnabled {
                        Text("Hidden")
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(.tertiary)
                    }
                }

                if !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }

            Spacer(minLength: 8)

            Button("Edit…") {
                store.prepareStandaloneEdit(account)
                WindowLauncher.openAddProvider(using: openWindow)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            SettingsDeleteIconButton(helpText: "Remove \(account.displayName)") {
                pendingDeleteAccount = account
            }
        }
    }

    private func providerKindBadge(for account: TrackedAccount, snapshot: BalanceSnapshot?) -> String {
        if account.isSubscription {
            if let plan = snapshot?.planName, !plan.isEmpty {
                return plan
            }
            return "Subscription"
        }
        return "Pay-as-you-go"
    }

    private func providerRowSummary(for account: TrackedAccount, snapshot: BalanceSnapshot?) -> String {
        var parts: [String] = []
        if account.isSubscription {
            if let email = account.accountEmail?.trimmingCharacters(in: .whitespacesAndNewlines), !email.isEmpty {
                parts.append(email)
            } else if let auth = account.subscriptionAuthMode {
                parts.append(auth.label)
            }
            if let windows = snapshot?.quotaWindows, !windows.isEmpty {
                let visible = account.visibleQuotaWindows(from: windows)
                let style = store.preferences.quotaMetricStyle
                let metrics = visible.prefix(2).map { window in
                    "\(window.compactTag) \(BalanceFormatter.formatPercent(window.displayedPercent(style: style)))"
                }.joined(separator: " · ")
                if !metrics.isEmpty {
                    parts.append(metrics)
                }
            }
        } else {
            if let remaining = snapshot?.remaining {
                parts.append("\(BalanceFormatter.format(remaining, currency: snapshot?.currency ?? account.defaultCurrency)) left")
            }
            if !account.hostDisplay.isEmpty {
                parts.append(account.hostDisplay)
            }
        }
        return parts.joined(separator: " · ")
    }

    // MARK: - Info Tab (Global Defaults + Per-Service OpenUsage-Style Switches)

    @ViewBuilder
    private var infoTab: some View {
        settingsSection(
            title: "All Services",
            footer: "Global display defaults applied across every service in the Menu Bar, Popover, and Desktop Widgets."
        ) {
            SettingsCard {
                SettingsRow {
                    Text("Show usage as")
                    Spacer(minLength: 12)
                    Picker("", selection: Binding(
                        get: { store.preferences.quotaMetricStyle },
                        set: { newValue in store.updatePreferences { $0.quotaMetricStyle = newValue } }
                    )) {
                        ForEach(QuotaMetricStyle.allCases) { style in
                            Text(style.label).tag(style)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 210)
                }

                SettingsRowDivider()

                SettingsToggleRow(
                    title: "Show reset countdown",
                    isOn: Binding(
                        get: { store.preferences.showResetCountdown },
                        set: { newValue in store.updatePreferences { $0.showResetCountdown = newValue } }
                    )
                )

                SettingsRowDivider()

                SettingsToggleRow(
                    title: "Show progress bars",
                    isOn: Binding(
                        get: { store.preferences.showProgressBars },
                        set: { newValue in store.updatePreferences { $0.showProgressBars = newValue } }
                    )
                )

                SettingsRowDivider()

                SettingsToggleRow(
                    title: "Show plan badge",
                    isOn: Binding(
                        get: { store.preferences.showPlanBadge },
                        set: { newValue in store.updatePreferences { $0.showPlanBadge = newValue } }
                    )
                )

                SettingsRowDivider()

                SettingsToggleRow(
                    title: "Show account email",
                    isOn: Binding(
                        get: { store.preferences.showAccountEmail },
                        set: { newValue in store.updatePreferences { $0.showAccountEmail = newValue } }
                    )
                )
            }
        }

        if store.sortedAccounts.isEmpty {
            settingsSection(title: "Services") {
                SettingsCard {
                    SettingsRow {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("No services connected yet")
                                .font(.body)
                            Text("Connect ChatGPT, Claude, Antigravity, or an API provider to customize each service’s fields individually.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 12)
                        Button("Add Provider") {
                            store.prepareStandaloneAdd()
                            WindowLauncher.openAddProvider(using: openWindow)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
            }
        } else {
            ForEach(store.sortedAccounts) { account in
                serviceInfoSection(for: account)
            }
        }
    }

    @ViewBuilder
    private func serviceInfoSection(for account: TrackedAccount) -> some View {
        let snapshot = store.snapshots[account.id]
        let showResetLink = account.isSubscription && !account.hiddenQuotaWindowIDs.isEmpty && account.isEnabled

        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                ProviderMarkView(
                    account: account,
                    size: 15,
                    inset: 0.04,
                    tint: CreditBarTheme.iconInk
                )
                .frame(width: 18, height: 18)

                Text(account.displayName)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(account.isEnabled ? .primary : .secondary)

                if let plan = snapshot?.planName, !plan.isEmpty {
                    Text(plan)
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(Color.primary.opacity(0.06)))
                }

                if let detail = serviceHeaderDetail(for: account), !detail.isEmpty {
                    Text("· \(detail)")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Spacer(minLength: 8)

                AccentLinkButton("Show all") {
                    store.resetQuotaWindowVisibility(accountID: account.id)
                }
                .opacity(showResetLink ? 1 : 0)
                .allowsHitTesting(showResetLink)
                .accessibilityHidden(!showResetLink)
                .animation(.easeInOut(duration: 0.14), value: showResetLink)

                Button("Edit…") {
                    store.prepareStandaloneEdit(account)
                    WindowLauncher.openAddProvider(using: openWindow)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Toggle("", isOn: Binding(
                    get: { account.isEnabled },
                    set: { store.setEnabled(accountID: account.id, isEnabled: $0) }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .help(account.isEnabled ? "Hide \(account.displayName) from Menu Bar & Widgets" : "Enable \(account.displayName)")
            }
            .frame(height: 22)
            .padding(.leading, 2)
            .padding(.trailing, 14)

            SettingsCard {
                if !account.isEnabled {
                    SettingsRow {
                        Text("Hidden from Menu Bar and Desktop Widgets")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                    }
                } else if account.isSubscription {
                    let options = quotaWindowOptions(for: account, snapshot: snapshot)
                    let activeIDs = activeQuotaWindowIDs(for: account, options: options)
                    let showsExtraSpendRow = (account.subscriptionProvider?.supportsExtraSpend ?? false) || snapshot?.extraSpendText != nil

                    ForEach(options) { option in
                        let isOn = activeIDs.contains(option.id)
                        let isLastActive = isOn && activeIDs.count == 1
                        SettingsToggleRow(
                            title: option.title,
                            subtitle: option.liveSummary,
                            isDisabled: isLastActive,
                            helpText: isLastActive ? "At least one quota window stays visible" : "Show or hide \(option.title)",
                            isOn: Binding(
                                get: { isOn },
                                set: { newValue in
                                    guard !(isLastActive && !newValue) else { return }
                                    store.setQuotaWindowVisibility(
                                        accountID: account.id,
                                        windowID: option.id,
                                        isVisible: newValue
                                    )
                                }
                            )
                        )
                        SettingsRowDivider()
                    }

                    if showsExtraSpendRow {
                        SettingsToggleRow(
                            title: "Extra usage spend",
                            subtitle: snapshot?.extraSpendText,
                            isOn: Binding(
                                get: { account.showExtraSpend },
                                set: { store.setShowExtraSpend(accountID: account.id, show: $0) }
                            )
                        )
                        SettingsRowDivider()
                    }

                    SettingsToggleRow(
                        title: "Pin to Menu Bar",
                        isOn: Binding(
                            get: { account.isPinnedToMenuBar },
                            set: { store.setPinned(accountID: account.id, isPinned: $0) }
                        )
                    )
                } else {
                    let pace = BalanceFormatter.paceSummary(
                        dailyBurnRate: store.dailyBurnRate(for: account.id),
                        daysRemaining: store.estimatedDaysRemaining(for: account.id),
                        currency: snapshot?.currency ?? account.defaultCurrency
                    )

                    SettingsToggleRow(
                        title: "Daily burn rate & runway",
                        subtitle: pace,
                        isOn: Binding(
                            get: { account.showBurnRate },
                            set: { store.setShowBurnRate(accountID: account.id, show: $0) }
                        )
                    )

                    SettingsRowDivider()

                    SettingsToggleRow(
                        title: "Pin to Menu Bar",
                        isOn: Binding(
                            get: { account.isPinnedToMenuBar },
                            set: { store.setPinned(accountID: account.id, isPinned: $0) }
                        )
                    )
                }
            }
        }
    }

    // MARK: - Appearance Tab

    @ViewBuilder
    private var appearanceTab: some View {
        settingsSection(title: "Theme") {
            SettingsCard {
                HStack(spacing: 12) {
                    ForEach(AppThemePreference.allCases) { option in
                        ThemeChoiceCard(
                            theme: option,
                            isSelected: store.preferences.theme == option,
                            action: {
                                store.updatePreferences { $0.theme = option }
                            }
                        )
                    }
                }
                .padding(14)
            }
        }

        settingsSection(title: "Menu Bar") {
            SettingsCard {
                SettingsRow {
                    Text("Display mode")
                    Spacer(minLength: 12)
                    Picker("", selection: Binding(
                        get: { store.preferences.menuBarDisplayMode },
                        set: { newValue in store.updatePreferences { $0.menuBarDisplayMode = newValue } }
                    )) {
                        ForEach(MenuBarDisplayMode.allCases) { mode in
                            Text(mode.label).tag(mode)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 170)
                }

                SettingsRowDivider()

                SettingsRow {
                    Text("Preview")
                    Spacer(minLength: 12)
                    HStack(spacing: 6) {
                        Image(systemName: "creditcard")
                            .font(.system(size: 12, weight: .medium))
                        if !menuBarPreviewText.isEmpty {
                            Text(menuBarPreviewText)
                                .font(.system(size: 12, weight: .medium))
                                .monospacedDigit()
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color.primary.opacity(0.07))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(CreditBarTheme.cardBorder, lineWidth: 1)
                    )
                }
            }
        }

        settingsSection(title: "Popover & Meters") {
            SettingsCard {
                SettingsRow {
                    Text("Row density")
                    Spacer(minLength: 12)
                    Picker("", selection: Binding(
                        get: { store.preferences.popoverDensity },
                        set: { newValue in store.updatePreferences { $0.popoverDensity = newValue } }
                    )) {
                        ForEach(PopoverDensity.allCases) { density in
                            Text(density.label).tag(density)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .frame(width: 210)
                }

                SettingsRowDivider()

                SettingsRow {
                    Text("Progress bar color")
                    Spacer(minLength: 12)
                    Picker("", selection: Binding(
                        get: { store.preferences.gaugeColorStyle },
                        set: { newValue in store.updatePreferences { $0.gaugeColorStyle = newValue } }
                    )) {
                        ForEach(GaugeColorStyle.allCases) { style in
                            Text(style.label).tag(style)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 150)
                }

                SettingsRowDivider()

                SettingsRow {
                    Text("Bar preview")
                    Spacer(minLength: 12)
                    HStack(spacing: 8) {
                        meterSwatch(percent: 78)
                        meterSwatch(percent: 28)
                        meterSwatch(percent: 10)
                    }
                }
            }
        }
    }

    // MARK: - Helpers

    private func settingsSection<Content: View>(
        title: String,
        footer: String? = nil,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.primary)
                .padding(.horizontal, 2)

            content()

            if let footer, !footer.isEmpty {
                Text(footer)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 2)
                    .padding(.top, 1)
            }
        }
    }

    private struct ServiceWindowOption: Identifiable {
        let id: String
        let title: String
        let liveSummary: String?
    }

    private func quotaWindowOptions(for account: TrackedAccount, snapshot: BalanceSnapshot?) -> [ServiceWindowOption] {
        if let live = snapshot?.quotaWindows, !live.isEmpty {
            let metricStyle = store.preferences.quotaMetricStyle
            return live.map { window in
                let pct = BalanceFormatter.formatPercent(window.displayedPercent(style: metricStyle))
                var summary = "\(pct) \(metricStyle.shortSuffix)"
                if let reset = BalanceFormatter.compactResetCountdown(until: window.resetsAt) {
                    summary += " · resets \(reset)"
                } else if let detail = window.detailText, !detail.isEmpty {
                    summary += " · \(detail)"
                }
                return ServiceWindowOption(id: window.id, title: window.displayTitle, liveSummary: summary)
            }
        }
        if let provider = account.subscriptionProvider {
            return provider.defaultQuotaWindowSpecs.map {
                ServiceWindowOption(id: $0.id, title: $0.title, liveSummary: nil)
            }
        }
        return [
            ServiceWindowOption(id: "session", title: "5h Session", liveSummary: nil),
            ServiceWindowOption(id: "weekly", title: "Weekly", liveSummary: nil)
        ]
    }

    private func activeQuotaWindowIDs(for account: TrackedAccount, options: [ServiceWindowOption]) -> Set<String> {
        let hidden = Set(account.hiddenQuotaWindowIDs)
        let visible = options.filter { !hidden.contains($0.id) }
        if visible.isEmpty, let first = options.first {
            return [first.id]
        }
        return Set(visible.map(\.id))
    }

    private func serviceHeaderDetail(for account: TrackedAccount) -> String? {
        if account.isSubscription {
            if let email = account.accountEmail?.trimmingCharacters(in: .whitespacesAndNewlines), !email.isEmpty {
                return email
            }
            return nil
        }
        return account.hostDisplay
    }

    private var menuBarPreviewText: String {
        let live = store.menuBarTitle
        if !live.isEmpty || store.preferences.menuBarDisplayMode == .iconOnly {
            return live
        }
        switch store.preferences.menuBarDisplayMode {
        case .iconOnly: return ""
        case .pinnedAccount:
            return store.preferences.quotaMetricStyle == .used
                ? "5h 9% · 7d 15%"
                : "5h 91% · 7d 85%"
        case .totalUSD: return "$54.97"
        case .lowestBalance: return "$1.38"
        }
    }

    private func meterSwatch(percent: Double) -> some View {
        let fraction = store.preferences.quotaMetricStyle == .used
            ? (100.0 - percent) / 100.0
            : percent / 100.0
        return GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.09))
                Capsule()
                    .fill(CreditBarTheme.quotaGaugeColor(
                        remainingPercent: percent,
                        lowThreshold: 15.0,
                        style: store.preferences.gaugeColorStyle
                    ))
                    .frame(width: max(4, geo.size.width * fraction))
            }
        }
        .frame(width: 48, height: 4)
    }
}

// MARK: - Crisp Native Settings Card & Row Primitives

private struct SettingsCard<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(spacing: 0) {
            content()
        }
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(CreditBarTheme.cardBorder, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

private struct SettingsRow<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        HStack(spacing: 10) {
            content()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9.5)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct SettingsToggleRow: View {
    let title: String
    var subtitle: String? = nil
    var isDisabled: Bool = false
    var helpText: String? = nil
    @Binding var isOn: Bool

    var body: some View {
        SettingsRow {
            VStack(alignment: .leading, spacing: 1.5) {
                Text(title)
                    .font(.body)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
            Spacer(minLength: 12)
            Toggle("", isOn: $isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .disabled(isDisabled)
                .help(helpText ?? "")
        }
    }
}

private struct SettingsRowDivider: View {
    var body: some View {
        Divider()
            .opacity(0.6)
            .padding(.horizontal, 14)
    }
}

// MARK: - Quick-Add Provider Action Card & Delete Icon Button

private struct SettingsQuickAddCard: View {
    let symbol: String
    let title: String
    let subtitle: String
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 7) {
                    Image(systemName: symbol)
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(isHovered ? Color.accentColor : CreditBarTheme.iconInk)
                        .frame(width: 18, height: 18)

                    Text(title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    Spacer(minLength: 4)

                    Image(systemName: "plus")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(isHovered ? Color.accentColor : .secondary)
                        .frame(width: 20, height: 20)
                        .background(
                            Circle()
                                .fill(isHovered ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.06))
                        )
                }

                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isHovered ? Color.primary.opacity(0.05) : Color(nsColor: .controlBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(
                        isHovered ? Color.accentColor.opacity(0.45) : CreditBarTheme.cardBorder,
                        lineWidth: 1
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}

private struct SettingsDeleteIconButton: View {
    let helpText: String
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: "trash")
                .font(.system(size: 11.5))
                .foregroundStyle(isHovered ? CreditBarTheme.danger : .secondary)
                .frame(width: 24, height: 22)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(isHovered ? CreditBarTheme.danger.opacity(0.12) : Color.clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(helpText)
    }
}

// MARK: - Categorized Settings Header Button

private struct SettingsHeaderTabButton: View {
    let tab: SettingsTab
    let isSelected: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: tab.symbol)
                    .font(.system(size: 16, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                    .frame(height: 18)
                Text(tab.title)
                    .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? .primary : .secondary)
            }
            .frame(width: 82, height: 46)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(
                        isSelected
                            ? Color.primary.opacity(0.085)
                            : (isHovered ? Color.primary.opacity(0.045) : Color.clear)
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(
                        isSelected ? CreditBarTheme.cardBorder : Color.clear,
                        lineWidth: 1
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}

// MARK: - Visual Theme Selector Card (Appearance Tab)

private struct ThemeChoiceCard: View {
    let theme: AppThemePreference
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                themeThumbnail
                    .frame(height: 52)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(
                                isSelected ? Color.accentColor : CreditBarTheme.cardBorder,
                                lineWidth: isSelected ? 2 : 1
                            )
                    )

                Text(theme.label)
                    .font(.caption.weight(isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? .primary : .secondary)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var themeThumbnail: some View {
        switch theme {
        case .light:
            miniWindowCanvas(dark: false)
        case .dark:
            miniWindowCanvas(dark: true)
        case .system:
            HStack(spacing: 0) {
                miniWindowCanvas(dark: false)
                miniWindowCanvas(dark: true)
            }
        }
    }

    private func miniWindowCanvas(dark: Bool) -> some View {
        ZStack(alignment: .topLeading) {
            (dark ? Color(red: 0.14, green: 0.14, blue: 0.15) : Color(red: 0.95, green: 0.95, blue: 0.96))
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 3) {
                    Circle().fill(Color.red.opacity(0.75)).frame(width: 4.5, height: 4.5)
                    Circle().fill(Color.orange.opacity(0.75)).frame(width: 4.5, height: 4.5)
                    Circle().fill(Color.green.opacity(0.75)).frame(width: 4.5, height: 4.5)
                }
                RoundedRectangle(cornerRadius: 2)
                    .fill(dark ? Color.white.opacity(0.22) : Color.black.opacity(0.18))
                    .frame(height: 4)
                    .padding(.trailing, 14)
                RoundedRectangle(cornerRadius: 2)
                    .fill(dark ? Color.white.opacity(0.14) : Color.black.opacity(0.10))
                    .frame(height: 3.5)
                    .padding(.trailing, 26)
            }
            .padding(8)
        }
    }
}
