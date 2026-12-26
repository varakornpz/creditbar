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
                    Button("Rescan") {
                        store.scanLocalSubscriptions()
                    }
                    .buttonStyle(.borderless)
                    .font(.caption)
                }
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
                        Button {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(store.storageLocationPath, forType: .string)
                            copiedPath = true
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                                copiedPath = false
                            }
                        } label: {
                            Image(systemName: copiedPath ? "checkmark" : "doc.on.doc")
                                .font(.caption)
                        }
                        .buttonStyle(.borderless)
                        .help("Copy path")
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - Info Tab (Per-Service Quota Fields & Display Toggles)

    private var infoTab: some View {
        Form {
            Section {
                if store.subscriptionAccounts.isEmpty {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("No subscription services connected yet")
                                .font(.body)
                            Text("Connect ChatGPT, Claude, Antigravity, or another subscription to choose which quota windows (5h, Weekly, etc.) appear on your bar.")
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
                } else {
                    ForEach(store.subscriptionAccounts) { account in
                        ProviderQuotaFieldsRow(
                            account: account,
                            snapshot: store.snapshots[account.id],
                            onToggleWindow: { windowID, isVisible in
                                store.setQuotaWindowVisibility(
                                    accountID: account.id,
                                    windowID: windowID,
                                    isVisible: isVisible
                                )
                            },
                            onReset: {
                                store.resetQuotaWindowVisibility(accountID: account.id)
                            }
                        )
                    }
                }
            } header: {
                Text("Quota Windows per Service")
            } footer: {
                Text("Choose which quota windows (such as 5h Session or Weekly) are shown for each service across the Menu Bar, Popover, and Desktop Widgets. At least one window stays enabled per service.")
            }

            Section("Subscription Fields") {
                Picker("Quota percentage", selection: Binding(
                    get: { store.preferences.quotaMetricStyle },
                    set: { newValue in store.updatePreferences { $0.quotaMetricStyle = newValue } }
                )) {
                    ForEach(QuotaMetricStyle.allCases) { style in
                        Text(style.label).tag(style)
                    }
                }
                .pickerStyle(.segmented)

                Toggle("Show reset countdown (e.g. resets 1h 50m)", isOn: Binding(
                    get: { store.preferences.showResetCountdown },
                    set: { newValue in store.updatePreferences { $0.showResetCountdown = newValue } }
                ))

                Toggle("Show progress bars", isOn: Binding(
                    get: { store.preferences.showProgressBars },
                    set: { newValue in store.updatePreferences { $0.showProgressBars = newValue } }
                ))

                Toggle("Show plan badge (Plus, Pro, AI Pro)", isOn: Binding(
                    get: { store.preferences.showPlanBadge },
                    set: { newValue in store.updatePreferences { $0.showPlanBadge = newValue } }
                ))

                Toggle("Show account email in Menu Bar", isOn: Binding(
                    get: { store.preferences.showAccountEmail },
                    set: { newValue in store.updatePreferences { $0.showAccountEmail = newValue } }
                ))

                Toggle("Show extra usage spend", isOn: Binding(
                    get: { store.preferences.showExtraSpend },
                    set: { newValue in store.updatePreferences { $0.showExtraSpend = newValue } }
                ))
            }

            Section("API Credit Fields") {
                Toggle("Show daily burn rate & estimated runway", isOn: Binding(
                    get: { store.preferences.showBurnRate },
                    set: { newValue in store.updatePreferences { $0.showBurnRate = newValue } }
                ))
            }
        }
        .formStyle(.grouped)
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

// MARK: - Per-Provider Quota Fields Row (Info Tab)

private struct ProviderQuotaFieldsRow: View {
    let account: TrackedAccount
    let snapshot: BalanceSnapshot?
    let onToggleWindow: (String, Bool) -> Void
    let onReset: () -> Void

    private struct WindowOption: Identifiable {
        let id: String
        let title: String
        let compactTag: String
    }

    private var options: [WindowOption] {
        if let live = snapshot?.quotaWindows, !live.isEmpty {
            return live.map { WindowOption(id: $0.id, title: $0.displayTitle, compactTag: $0.compactTag) }
        }
        if let provider = account.subscriptionProvider {
            return provider.defaultQuotaWindowSpecs.map {
                WindowOption(id: $0.id, title: $0.title, compactTag: $0.title)
            }
        }
        return [
            WindowOption(id: "session", title: "5h Session", compactTag: "5h"),
            WindowOption(id: "weekly", title: "Weekly", compactTag: "7d")
        ]
    }

    private var activeOptionIDs: Set<String> {
        let hidden = Set(account.hiddenQuotaWindowIDs)
        let visible = options.filter { !hidden.contains($0.id) }
        if visible.isEmpty, let first = options.first {
            return [first.id]
        }
        return Set(visible.map(\.id))
    }

    private var isCustomized: Bool {
        !account.hiddenQuotaWindowIDs.isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                ProviderMarkView(
                    account: account,
                    size: 16,
                    inset: 0.04,
                    tint: CreditBarTheme.iconInk
                )
                .frame(width: 20, height: 20)

                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 5) {
                        Text(account.displayName)
                            .font(.system(size: 13, weight: .medium))
                        if let plan = snapshot?.planName, !plan.isEmpty {
                            Text(plan)
                                .font(.system(size: 9.5, weight: .medium))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(Color.primary.opacity(0.06)))
                        }
                    }
                    if let email = account.accountEmail, !email.isEmpty {
                        Text(email)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 8)

                if isCustomized {
                    Button("Show all") {
                        onReset()
                    }
                    .buttonStyle(.borderless)
                    .font(.caption)
                    .foregroundStyle(Color.accentColor)
                } else {
                    Text("All shown")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }

            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 122), spacing: 6, alignment: .leading)],
                alignment: .leading,
                spacing: 6
            ) {
                ForEach(options) { option in
                    let isOn = activeOptionIDs.contains(option.id)
                    let isLastActive = isOn && activeOptionIDs.count == 1
                    Button {
                        guard !isLastActive else { return }
                        onToggleWindow(option.id, !isOn)
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 11.5))
                                .foregroundStyle(isOn ? Color.accentColor : .secondary)
                            Text(option.title)
                                .font(.system(size: 11.5, weight: isOn ? .medium : .regular))
                                .foregroundStyle(isOn ? .primary : .secondary)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(isOn ? Color.accentColor.opacity(0.11) : Color.primary.opacity(0.035))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(
                                    isOn ? Color.accentColor.opacity(0.45) : CreditBarTheme.hairline.opacity(0.65),
                                    lineWidth: 0.75
                                )
                        )
                    }
                    .buttonStyle(.plain)
                    .opacity(isLastActive ? 0.75 : 1.0)
                    .help(isLastActive ? "At least one quota window stays visible" : "Toggle \(option.title)")
                }
            }
            .padding(.leading, 28)
        }
        .padding(.vertical, 3)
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
