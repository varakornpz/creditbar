import AppKit
import SwiftUI
import CreditBarCore

enum SettingsTab: String, CaseIterable, Identifiable {
    case general
    case info
    case appearance

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return "General"
        case .info: return "Info"
        case .appearance: return "Appearance"
        }
    }

    var symbol: String {
        switch self {
        case .general: return "gearshape"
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

    init(initialTab: SettingsTab = .general) {
        _selectedTab = State(initialValue: initialTab)
    }

    var body: some View {
        VStack(spacing: 0) {
            settingsHeaderBar
            Divider()

            Group {
                switch selectedTab {
                case .general:
                    generalTab
                case .info:
                    infoTab
                case .appearance:
                    appearanceTab
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 560, height: 676)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear {
            store.scanLocalSubscriptions()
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

    private var generalTab: some View {
        Form {
            Section("Refresh & Alerts") {
                Picker("Auto-refresh interval", selection: Binding(
                    get: { store.preferences.refreshIntervalMinutes },
                    set: { newValue in store.updatePreferences { $0.refreshIntervalMinutes = newValue } }
                )) {
                    Text("Every 5 minutes").tag(5)
                    Text("Every 15 minutes").tag(15)
                    Text("Every 30 minutes").tag(30)
                    Text("Every 60 minutes").tag(60)
                }

                Toggle("Notify when balance or quota drops below threshold", isOn: Binding(
                    get: { store.preferences.notifyOnLowBalance },
                    set: { newValue in store.updatePreferences { $0.notifyOnLowBalance = newValue } }
                ))
            }

            Section {
                if store.detectedLocalSubscriptions.isEmpty {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("No local CLI or desktop app sessions found")
                                .font(.body)
                            Text("You can connect Antigravity (agy), ChatGPT, Claude, Cursor, Copilot, Gemini, Grok, and more directly in Add Provider.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Scan again") {
                            store.scanLocalSubscriptions()
                        }
                        .controlSize(.small)
                    }
                } else {
                    ForEach(store.detectedLocalSubscriptions) { detected in
                        let alreadyAdded = store.accounts.contains { $0.subscriptionProvider == detected.provider }
                        HStack(spacing: 10) {
                            ProviderMarkView(
                                presetID: detected.provider.presetID,
                                iconName: detected.provider.iconName,
                                fallbackSymbol: detected.provider.iconSymbol,
                                size: 16,
                                inset: 0.04,
                                tint: CreditBarTheme.iconInk
                            )
                            VStack(alignment: .leading, spacing: 1) {
                                Text(detected.provider.displayName)
                                    .font(.body)
                                Text(detected.accountLabel ?? detected.sourceDescription)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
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
                    }
                }
            } header: {
                HStack {
                    Text("Local Subscriptions on This Mac")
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
            }

            Section("Demo & Preview") {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(store.isDemoMode ? "Demo mode is active" : "Isolated demo mode")
                            .font(.body)
                        Text("Preview ChatGPT, Claude, Antigravity, prepaid APIs, and Desktop Widgets offline without touching real keys.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if store.isDemoMode {
                        Button("Reset") {
                            store.resetDemoMode()
                        }
                        Button("Exit demo") {
                            store.exitDemoMode()
                        }
                        .buttonStyle(.bordered)
                    } else {
                        Button("Enter demo") {
                            store.enterDemoMode()
                        }
                    }
                }
            }

            Section("Storage & Security") {
                LabeledContent("Secrets") {
                    Text("macOS Keychain (com.creditbar.apikeys)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                LabeledContent("Shared snapshot file") {
                    HStack(spacing: 6) {
                        Text(store.storageLocationPath)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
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
        .formStyle(.grouped)
    }

    // MARK: - Info Tab (Global Defaults + Per-Service OpenUsage-Style Switches)

    private var infoTab: some View {
        Form {
            Section {
                Picker("Show usage as", selection: Binding(
                    get: { store.preferences.quotaMetricStyle },
                    set: { newValue in store.updatePreferences { $0.quotaMetricStyle = newValue } }
                )) {
                    ForEach(QuotaMetricStyle.allCases) { style in
                        Text(style.label).tag(style)
                    }
                }
                .pickerStyle(.segmented)

                Toggle("Show reset countdown", isOn: Binding(
                    get: { store.preferences.showResetCountdown },
                    set: { newValue in store.updatePreferences { $0.showResetCountdown = newValue } }
                ))

                Toggle("Show progress bars", isOn: Binding(
                    get: { store.preferences.showProgressBars },
                    set: { newValue in store.updatePreferences { $0.showProgressBars = newValue } }
                ))

                Toggle("Show plan badge", isOn: Binding(
                    get: { store.preferences.showPlanBadge },
                    set: { newValue in store.updatePreferences { $0.showPlanBadge = newValue } }
                ))

                Toggle("Show account email", isOn: Binding(
                    get: { store.preferences.showAccountEmail },
                    set: { newValue in store.updatePreferences { $0.showAccountEmail = newValue } }
                ))
            } header: {
                Text("All Services")
            } footer: {
                Text("Global display defaults applied across every service in the Menu Bar, Popover, and Desktop Widgets.")
            }

            if store.sortedAccounts.isEmpty {
                Section("Services") {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("No services connected yet")
                                .font(.body)
                            Text("Connect ChatGPT, Claude, Antigravity, or an API provider to customize each service’s fields individually.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Add Provider") {
                            store.prepareStandaloneAdd()
                            WindowLauncher.openAddProvider(using: openWindow)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
            } else {
                ForEach(store.sortedAccounts) { account in
                    serviceInfoSection(for: account)
                }
            }
        }
        .formStyle(.grouped)
    }

    @ViewBuilder
    private func serviceInfoSection(for account: TrackedAccount) -> some View {
        let snapshot = store.snapshots[account.id]
        Section {
            if !account.isEnabled {
                Text("Hidden from Menu Bar and Desktop Widgets")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if account.isSubscription {
                let options = quotaWindowOptions(for: account, snapshot: snapshot)
                let activeIDs = activeQuotaWindowIDs(for: account, options: options)

                ForEach(options) { option in
                    let isOn = activeIDs.contains(option.id)
                    let isLastActive = isOn && activeIDs.count == 1
                    Toggle(isOn: Binding(
                        get: { isOn },
                        set: { newValue in
                            guard !(isLastActive && !newValue) else { return }
                            store.setQuotaWindowVisibility(
                                accountID: account.id,
                                windowID: option.id,
                                isVisible: newValue
                            )
                        }
                    )) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(option.title)
                                .font(.body)
                            if let subtitle = option.liveSummary {
                                Text(subtitle)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }
                        }
                    }
                    .disabled(isLastActive)
                    .help(isLastActive ? "At least one quota window stays visible" : "Show or hide \(option.title)")
                }

                if (account.subscriptionProvider?.supportsExtraSpend ?? false) || snapshot?.extraSpendText != nil {
                    Toggle(isOn: Binding(
                        get: { account.showExtraSpend },
                        set: { store.setShowExtraSpend(accountID: account.id, show: $0) }
                    )) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Extra usage spend")
                                .font(.body)
                            if let extra = snapshot?.extraSpendText, !extra.isEmpty {
                                Text(extra)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }
                        }
                    }
                }

                Toggle("Pin to Menu Bar", isOn: Binding(
                    get: { account.isPinnedToMenuBar },
                    set: { store.setPinned(accountID: account.id, isPinned: $0) }
                ))
            } else {
                let pace = BalanceFormatter.paceSummary(
                    dailyBurnRate: store.dailyBurnRate(for: account.id),
                    daysRemaining: store.estimatedDaysRemaining(for: account.id),
                    currency: snapshot?.currency ?? account.defaultCurrency
                )

                Toggle(isOn: Binding(
                    get: { account.showBurnRate },
                    set: { store.setShowBurnRate(accountID: account.id, show: $0) }
                )) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Daily burn rate & runway")
                            .font(.body)
                        if let pace {
                            Text(pace)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                    }
                }

                Toggle("Pin to Menu Bar", isOn: Binding(
                    get: { account.isPinnedToMenuBar },
                    set: { store.setPinned(accountID: account.id, isPinned: $0) }
                ))
            }
        } header: {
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

                let showResetLink = account.isSubscription && !account.hiddenQuotaWindowIDs.isEmpty && account.isEnabled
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
                .controlSize(.mini)
                .help(account.isEnabled ? "Hide \(account.displayName) from Menu Bar & Widgets" : "Enable \(account.displayName)")
            }
            .frame(height: 22)
            .textCase(nil)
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

    // MARK: - Appearance Tab

    private var appearanceTab: some View {
        Form {
            Section("Theme") {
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
                .padding(.vertical, 4)
            }

            Section("Menu Bar") {
                Picker("Display mode", selection: Binding(
                    get: { store.preferences.menuBarDisplayMode },
                    set: { newValue in store.updatePreferences { $0.menuBarDisplayMode = newValue } }
                )) {
                    ForEach(MenuBarDisplayMode.allCases) { mode in
                        Text(mode.label).tag(mode)
                    }
                }

                LabeledContent("Preview") {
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
                            .strokeBorder(CreditBarTheme.hairline.opacity(0.6), lineWidth: 0.5)
                    )
                }
            }

            Section("Popover & Meters") {
                Picker("Row density", selection: Binding(
                    get: { store.preferences.popoverDensity },
                    set: { newValue in store.updatePreferences { $0.popoverDensity = newValue } }
                )) {
                    ForEach(PopoverDensity.allCases) { density in
                        Text(density.label).tag(density)
                    }
                }
                .pickerStyle(.segmented)

                Picker("Progress bar color", selection: Binding(
                    get: { store.preferences.gaugeColorStyle },
                    set: { newValue in store.updatePreferences { $0.gaugeColorStyle = newValue } }
                )) {
                    ForEach(GaugeColorStyle.allCases) { style in
                        Text(style.label).tag(style)
                    }
                }

                LabeledContent("Bar preview") {
                    HStack(spacing: 8) {
                        meterSwatch(percent: 78)
                        meterSwatch(percent: 28)
                        meterSwatch(percent: 10)
                    }
                }
            }
        }
        .formStyle(.grouped)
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
                        isSelected ? CreditBarTheme.hairline.opacity(0.8) : Color.clear,
                        lineWidth: 0.5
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
                                isSelected ? Color.accentColor : CreditBarTheme.hairline.opacity(0.9),
                                lineWidth: isSelected ? 2 : 0.75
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
