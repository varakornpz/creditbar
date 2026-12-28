import AppKit
import ServiceManagement
import SwiftUI
import UserNotifications
import CreditBarCore

struct SettingsView: View {
    @Environment(CreditBarStore.self) private var store
    @Environment(\.openWindow) private var openWindow
    @Environment(\.colorScheme) private var colorScheme

    @State private var copiedPath = false
    @State private var pendingDeleteAccount: TrackedAccount?
    @State private var launchAtLoginEnabled = (SMAppService.mainApp.status == .enabled)
    @State private var launchAtLoginStatusNote: String?
    @State private var notificationDenied = false
    @State private var rescanFeedbackText: String?
    @State private var expandedAccountIDs: Set<UUID> = []

    private var selectedTabBinding: Binding<SettingsTab> {
        Binding(
            get: { store.selectedSettingsTab },
            set: { store.selectedSettingsTab = $0 }
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            settingsHeaderBar
            Divider()

            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 18) {
                    switch store.selectedSettingsTab {
                    case .general:
                        generalTab
                    case .providers:
                        providersTab
                    case .display:
                        displayTab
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
        .frame(minWidth: 560, idealWidth: 560, maxWidth: 640, minHeight: 540, idealHeight: 680)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear {
            store.scanLocalSubscriptions()
            refreshSystemStatuses()
        }
        .background(tabKeyboardShortcuts)
        .alert(
            "Remove \(pendingDeleteAccount?.displayName ?? "Provider")?",
            isPresented: Binding(
                get: { pendingDeleteAccount != nil },
                set: { if !$0 { pendingDeleteAccount = nil } }
            ),
            presenting: pendingDeleteAccount
        ) { account in
            Button("Remove Provider", role: .destructive) {
                store.deleteAccount(id: account.id)
                pendingDeleteAccount = nil
            }
            Button("Cancel", role: .cancel) {
                pendingDeleteAccount = nil
            }
        } message: { account in
            Text("This removes \(account.displayName), its balance history, and its stored credentials from CreditBar.")
        }
    }

    private var tabKeyboardShortcuts: some View {
        HStack(spacing: 0) {
            Button("") { store.selectedSettingsTab = .general }
                .keyboardShortcut("1", modifiers: .command)
            Button("") { store.selectedSettingsTab = .providers }
                .keyboardShortcut("2", modifiers: .command)
            Button("") { store.selectedSettingsTab = .display }
                .keyboardShortcut("3", modifiers: .command)
        }
        .frame(width: 0, height: 0)
        .opacity(0)
        .accessibilityHidden(true)
    }

    // MARK: - Native macOS Categorized Header Bar (3 Tabs)

    private var settingsHeaderBar: some View {
        HStack(spacing: 8) {
            Spacer(minLength: 0)
            ForEach(SettingsTab.allCases) { tab in
                SettingsHeaderTabButton(
                    tab: tab,
                    isSelected: store.selectedSettingsTab == tab,
                    action: { store.selectedSettingsTab = tab }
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
        settingsSection(title: "Behavior & Startup") {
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
                    title: "Launch at login",
                    subtitle: launchAtLoginStatusNote ?? "Start CreditBar automatically in your Menu Bar when you log in.",
                    isOn: Binding(
                        get: { launchAtLoginEnabled },
                        set: { setLaunchAtLogin($0) }
                    )
                )

                SettingsRowDivider()

                SettingsToggleRow(
                    title: "Notify when balance or quota drops below threshold",
                    subtitle: notificationDenied
                        ? "Notifications are disabled for CreditBar in macOS System Settings."
                        : nil,
                    isOn: Binding(
                        get: { store.preferences.notifyOnLowBalance },
                        set: { newValue in
                            store.updatePreferences { $0.notifyOnLowBalance = newValue }
                            if newValue {
                                requestNotificationAuthorization()
                            }
                        }
                    )
                )

                if notificationDenied && store.preferences.notifyOnLowBalance {
                    SettingsRow {
                        Image(systemName: "bell.slash")
                            .font(.caption)
                            .foregroundStyle(CreditBarTheme.warning)
                        Text("Allow notifications in System Settings to receive low-balance alerts.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 8)
                        Button("System Settings…") {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }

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

        softwareUpdateSection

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
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Credentials")
                            .font(.body)
                        Text("Consolidated in a single macOS Keychain vault item (com.creditbar.apikeys).")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 12)
                    if store.needsKeychainUnlock {
                        Button(store.isUnlockingKeychain ? "Unlocking…" : "Unlock") {
                            Task { await store.unlockKeychainAndRefresh() }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(store.isUnlockingKeychain)
                    } else {
                        Label("Protected", systemImage: "lock.shield")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                SettingsRowDivider()

                SettingsRow {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Shared snapshot file")
                            .font(.body)
                        Text(store.storageLocationPath)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Spacer(minLength: 12)
                    HoverUtilityButton(helpText: copiedPath ? "Copied path" : "Copy snapshot file path") {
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
                }
            }
        }
    }

    // MARK: - Software Update Section

    @ViewBuilder
    private var softwareUpdateSection: some View {
        settingsSection(title: "Software Update") {
            SettingsCard {
                SettingsRow {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text("CreditBar \(store.currentAppVersionLabel)")
                                .font(.body.weight(.medium))
                                .monospacedDigit()
                            Text("Build \(store.currentAppBuildNumber)")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                                .padding(.horizontal, 5.5)
                                .padding(.vertical, 1.5)
                                .background(Capsule().fill(Color.primary.opacity(0.06)))
                        }
                        Text(updateStatusSubtitle)
                            .font(.caption)
                            .foregroundStyle(updateStatusIsError ? CreditBarTheme.danger : .secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 12)
                    softwareUpdateTrailingAction
                }

                if let release = store.updateState.availableRelease {
                    SettingsRowDivider()
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.down.circle.fill")
                                .font(.caption)
                                .foregroundStyle(Color.accentColor)
                            Text("CreditBar \(release.displayTag) available")
                                .font(.caption.weight(.semibold))
                            if release.hasChecksum {
                                let isVerifiedNow: Bool = {
                                    if case .downloaded = store.updateState { return true }
                                    return false
                                }()
                                Label(
                                    isVerifiedNow ? "SHA-256 verified" : "SHA-256 checksum included",
                                    systemImage: isVerifiedNow ? "checkmark.shield.fill" : "checkmark.shield"
                                )
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(isVerifiedNow ? CreditBarTheme.healthy : .secondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(Capsule().fill(Color.primary.opacity(0.06)))
                            } else {
                                Label("No SHA-256 checksum", systemImage: "exclamationmark.shield")
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundStyle(CreditBarTheme.warning)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1.5)
                                    .background(Capsule().fill(CreditBarTheme.warning.opacity(0.12)))
                            }
                            Spacer()
                        }

                        if let notes = release.releaseNotes, !notes.isEmpty {
                            Text(notes)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(5)
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        HStack(spacing: 8) {
                            if case .downloaded(_, let fileURL) = store.updateState {
                                Button("Open DMG") {
                                    store.openDownloadedUpdate(fileURL)
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)

                                Button("Show in Finder") {
                                    store.revealDownloadedUpdate(fileURL)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            } else if release.hasChecksum {
                                Button {
                                    Task { await store.downloadAndOpenUpdate(release) }
                                } label: {
                                    if case .downloading = store.updateState {
                                        HStack(spacing: 5) {
                                            ProgressView().controlSize(.mini)
                                            Text("Downloading & Verifying…")
                                        }
                                    } else if case .downloadFailed = store.updateState {
                                        Text("Retry Download")
                                    } else {
                                        Text("Download & Open DMG")
                                    }
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                                .disabled(store.updateState.isBusy)
                            } else if let pageURL = release.releasePageURL {
                                Button("Open Release Page") {
                                    NSWorkspace.shared.open(pageURL)
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                            }

                            if let pageURL = release.releasePageURL {
                                Button("Release Notes") {
                                    NSWorkspace.shared.open(pageURL)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }

                            Spacer(minLength: 4)

                            if store.updateState.availableRelease != nil,
                               !store.updateState.isBusy,
                               {
                                   if case .downloaded = store.updateState { return false }
                                   return true
                               }(),
                               store.preferences.skippedUpdateVersion != release.version {
                                AccentLinkButton("Skip This Version") {
                                    store.skipUpdateVersion(release.version)
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                }

                SettingsRowDivider()

                SettingsToggleRow(
                    title: "Automatically check for updates",
                    subtitle: "Quietly check once every 24 hours in the background.",
                    isOn: Binding(
                        get: { store.preferences.automaticallyChecksForUpdates },
                        set: { newValue in store.updatePreferences { $0.automaticallyChecksForUpdates = newValue } }
                    )
                )

                if let skipped = store.preferences.skippedUpdateVersion, !skipped.isEmpty {
                    SettingsRowDivider()
                    SettingsRow {
                        Text("Skipped version v\(skipped)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                        Spacer()
                        AccentLinkButton("Reset") {
                            store.clearSkippedUpdateVersion()
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var softwareUpdateTrailingAction: some View {
        switch store.updateState {
        case .checking:
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("Checking…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        case .downloading:
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("Downloading…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        default:
            Button("Check Now") {
                Task { await store.checkForUpdates(userInitiated: true) }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
    }

    private var updateStatusIsError: Bool {
        store.updateState.errorMessage != nil
    }

    private var updateStatusSubtitle: String {
        switch store.updateState {
        case .idle:
            if let lastChecked = store.preferences.lastUpdateCheckAt {
                return "Last checked \(BalanceFormatter.relativeTime(from: lastChecked))"
            }
            return "Check GitHub Releases for newer universal builds."
        case .checking:
            return "Checking for newer releases…"
        case .upToDate(let checkedAt):
            return "You’re up to date · Checked \(BalanceFormatter.relativeTime(from: checkedAt))"
        case .available(let release):
            if store.preferences.skippedUpdateVersion == release.version {
                return "CreditBar \(release.displayTag) is available (currently skipped)."
            }
            return "Update \(release.displayTag) is ready to download."
        case .downloading(let release):
            return release.hasChecksum
                ? "Downloading \(release.displayTag) and verifying SHA-256…"
                : "Downloading \(release.displayTag)…"
        case .downloaded(let release, _):
            return release.hasChecksum
                ? "Downloaded & verified \(release.displayTag). Drag CreditBar into Applications to update."
                : "Downloaded \(release.displayTag). Drag CreditBar into Applications to update."
        case .downloadFailed(_, let message):
            return message
        case .unsupportedOS(let release, let requiredOS):
            return "CreditBar \(release.displayTag) requires macOS \(requiredOS) or later."
        case .error(let message):
            return message
        }
    }

    // MARK: - Providers Tab (Unified Master List + Per-Service Fields + Auto-Detect)

    @ViewBuilder
    private var providersTab: some View {
        VStack(alignment: .leading, spacing: 9) {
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
                Button {
                    openAddProviderFromSettings()
                } label: {
                    Label("Add Provider…", systemImage: "plus")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            .frame(height: 24)
            .padding(.horizontal, 2)

            if store.sortedAccounts.isEmpty {
                SettingsCard {
                    SettingsRow {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("No providers connected yet")
                                .font(.body)
                            Text("Click Add Provider… above to connect a Subscription or API Credits provider, or connect a detected app below.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                }
            } else {
                let ordered = store.sortedAccounts
                VStack(spacing: 10) {
                    ForEach(ordered) { account in
                        unifiedProviderCard(
                            for: account,
                            canMoveUp: store.canMoveAccount(id: account.id, delta: -1),
                            canMoveDown: store.canMoveAccount(id: account.id, delta: 1)
                        )
                    }
                }
            }
        }

        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Text("Detected on This Mac")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)
                if let rescanFeedbackText {
                    Text(rescanFeedbackText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .transition(.opacity)
                }
                Spacer()
                Button {
                    triggerLocalRescan()
                } label: {
                    Label("Rescan", systemImage: "arrow.clockwise")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(store.isDemoMode)
            }
            .frame(height: 24)
            .padding(.horizontal, 2)

            SettingsCard {
                if store.isDemoMode {
                    SettingsRow {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Offline Demo Mode active")
                                .font(.body)
                            Text("Local CLI scanning and account linking are disabled while Demo Mode is active.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                } else if store.detectedLocalSubscriptions.isEmpty {
                    SettingsRow {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("No local CLI or desktop app sessions found")
                                .font(.body)
                            Text("Sign in to Antigravity (agy), Codex CLI, Claude Code, Cursor, GitHub Copilot, Gemini CLI, or Kiro CLI, then click Rescan above.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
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
    private func unifiedProviderCard(
        for account: TrackedAccount,
        canMoveUp: Bool,
        canMoveDown: Bool
    ) -> some View {
        let snapshot = store.snapshots[account.id]
        let badgeText = providerKindBadge(for: account, snapshot: snapshot)
        let subtitle = providerRowSummary(for: account, snapshot: snapshot)
        let isExpanded = account.isEnabled && expandedAccountIDs.contains(account.id)
        let showResetLink = account.isSubscription && !account.hiddenQuotaWindowIDs.isEmpty && account.isEnabled

        SettingsCard {
            SettingsRow {
                if account.isEnabled {
                    Button {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            if expandedAccountIDs.contains(account.id) {
                                expandedAccountIDs.remove(account.id)
                            } else {
                                expandedAccountIDs.insert(account.id)
                            }
                        }
                    } label: {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .rotationEffect(.degrees(isExpanded ? 90 : 0))
                            .frame(width: 14, height: 18)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(isExpanded ? "Collapse field options" : "Expand field options")
                } else {
                    Color.clear
                        .frame(width: 14, height: 18)
                }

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
                            .font(.body.weight(.medium))
                            .foregroundStyle(account.isEnabled ? .primary : .secondary)
                            .lineLimit(1)

                        Text(badgeText)
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 5.5)
                            .padding(.vertical, 1.5)
                            .background(Capsule().fill(Color.primary.opacity(0.06)))

                        if account.isPinnedToMenuBar && account.isEnabled {
                            Image(systemName: "pin.fill")
                                .font(.system(size: 8.5))
                                .foregroundStyle(.secondary)
                                .help("Pinned to Menu Bar")
                        }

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

                Spacer(minLength: 6)

                if canMoveUp || canMoveDown {
                    HStack(spacing: 1) {
                        SettingsSmallIconButton(
                            symbol: "chevron.up",
                            disabled: !canMoveUp,
                            helpText: "Move \(account.displayName) up"
                        ) {
                            store.moveAccount(id: account.id, delta: -1)
                        }
                        SettingsSmallIconButton(
                            symbol: "chevron.down",
                            disabled: !canMoveDown,
                            helpText: "Move \(account.displayName) down"
                        ) {
                            store.moveAccount(id: account.id, delta: 1)
                        }
                    }
                }

                Button("Edit…") {
                    openEditProviderFromSettings(account)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                SettingsDeleteIconButton(helpText: "Remove \(account.displayName)") {
                    pendingDeleteAccount = account
                }

                Toggle("", isOn: Binding(
                    get: { account.isEnabled },
                    set: { store.setEnabled(accountID: account.id, isEnabled: $0) }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .help(account.isEnabled ? "Hide \(account.displayName) from Menu Bar & Widgets" : "Show \(account.displayName)")
            }

            if isExpanded {
                SettingsRowDivider()

                if account.isSubscription {
                    let options = quotaWindowOptions(for: account, snapshot: snapshot)
                    let activeIDs = activeQuotaWindowIDs(for: account, options: options)
                    let showsExtraSpendRow = (account.subscriptionProvider?.supportsExtraSpend ?? false) || snapshot?.extraSpendText != nil

                    if options.count > 1 {
                        if showResetLink {
                            HStack {
                                Text("Visible quota fields")
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(.tertiary)
                                Spacer()
                                AccentLinkButton("Show all") {
                                    store.resetQuotaWindowVisibility(accountID: account.id)
                                }
                            }
                            .padding(.horizontal, 14)
                            .padding(.top, 7)
                            .padding(.bottom, 2)
                        }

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
                        subtitle: pinToMenuBarSubtitle(defaultText: "Show live quota % directly in the top Menu Bar"),
                        isOn: Binding(
                            get: { account.isPinnedToMenuBar },
                            set: { store.setPinned(accountID: account.id, isPinned: $0) }
                        )
                    )
                } else {
                    if !account.isSpendOnlyTracker {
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
                    }

                    SettingsToggleRow(
                        title: "Pin to Menu Bar",
                        subtitle: pinToMenuBarSubtitle(
                            defaultText: account.isSpendOnlyTracker
                                ? "Show live MTD spend directly in the top Menu Bar"
                                : "Show live balance directly in the top Menu Bar"
                        ),
                        isOn: Binding(
                            get: { account.isPinnedToMenuBar },
                            set: { store.setPinned(accountID: account.id, isPinned: $0) }
                        )
                    )
                }
            }
        }
    }

    // MARK: - Display Tab (Theme, Menu Bar, Global Quotas & Meters)

    @ViewBuilder
    private var displayTab: some View {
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
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 12) {
                        Text("Show in Menu Bar")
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
                    Text(store.preferences.menuBarDisplayMode.summary)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)

                if store.preferences.menuBarDisplayMode != .iconOnly {
                    SettingsRowDivider()
                    SettingsRow {
                        Text("Readout style")
                        Spacer(minLength: 12)
                        Picker("", selection: Binding(
                            get: { store.preferences.menuBarLayoutStyle },
                            set: { newValue in store.updatePreferences { $0.menuBarLayoutStyle = newValue } }
                        )) {
                            ForEach(MenuBarLayoutStyle.allCases) { style in
                                Text(style.label).tag(style)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .frame(width: 260)
                    }

                    SettingsRowDivider()
                    SettingsToggleRow(
                        title: "Hide values (Privacy)",
                        subtitle: "Temporarily mask Menu Bar numbers during screen sharing",
                        isOn: Binding(
                            get: { store.preferences.hideMenuBarValues },
                            set: { newValue in store.updatePreferences { $0.hideMenuBarValues = newValue } }
                        )
                    )
                }

                if store.preferences.menuBarDisplayMode == .pinnedAccount,
                   !store.sortedAccounts.filter(\.isEnabled).isEmpty {
                    let enabled = store.sortedAccounts.filter(\.isEnabled)
                    let pinnedCount = enabled.filter(\.isPinnedToMenuBar).count
                    SettingsRowDivider()
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Pinned to Menu Bar")
                                .font(.body)
                            Spacer()
                            Text(pinnedCount == 0 ? "None pinned" : "\(pinnedCount) of \(enabled.count) pinned")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }

                        LazyVGrid(
                            columns: [GridItem(.adaptive(minimum: 118, maximum: 170), spacing: 6)],
                            alignment: .leading,
                            spacing: 6
                        ) {
                            ForEach(enabled) { item in
                                let isPinned = item.isPinnedToMenuBar
                                Button {
                                    store.setPinned(accountID: item.id, isPinned: !isPinned)
                                } label: {
                                    HStack(spacing: 5) {
                                        ProviderMarkView(
                                            account: item,
                                            size: 12,
                                            inset: 0.04,
                                            tint: isPinned ? Color.accentColor : CreditBarTheme.iconInk
                                        )
                                        .frame(width: 14, height: 14)
                                        Text(item.displayName)
                                            .font(.caption.weight(isPinned ? .semibold : .medium))
                                            .foregroundStyle(isPinned ? .primary : .secondary)
                                            .lineLimit(1)
                                        Spacer(minLength: 2)
                                        Image(systemName: isPinned ? "pin.fill" : "pin")
                                            .font(.system(size: 9))
                                            .foregroundStyle(isPinned ? Color.accentColor : Color(nsColor: .tertiaryLabelColor))
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 5)
                                    .frame(maxWidth: .infinity)
                                    .background(
                                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                                            .fill(isPinned ? Color.accentColor.opacity(0.11) : Color.primary.opacity(0.04))
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                                            .strokeBorder(
                                                isPinned ? Color.accentColor.opacity(0.45) : CreditBarTheme.cardBorder,
                                                lineWidth: 1
                                            )
                                    )
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        Text("Pinned providers appear side-by-side in the top Menu Bar. Compact and Pill Chips fit more on smaller or notched screens.")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                }

                SettingsRowDivider()

                SettingsRow {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Preview")
                        if let note = menuBarPreviewNote {
                            Text(note)
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                    }
                    Spacer(minLength: 12)
                    if isShowingOnlyWhenLowTransitionPreview {
                        HStack(spacing: 6) {
                            menuBarPreviewPill {
                                menuBarBrandIconView
                            }
                            Image(systemName: "arrow.right")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.tertiary)
                            menuBarPreviewPill {
                                menuBarRenderedPreviewContent(entries: menuBarPreviewEntries)
                            }
                        }
                    } else {
                        menuBarPreviewPill {
                            menuBarRenderedPreviewContent(entries: menuBarPreviewEntries)
                        }
                    }
                }
            }
        }

        settingsSection(
            title: "Quotas & Labels",
            footer: "Global display defaults applied across the Menu Bar, Popover, Dashboard, and Desktop Widgets."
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

                SettingsRowDivider()

                SettingsToggleRow(
                    title: "Show 7-day burn rate",
                    isOn: Binding(
                        get: { store.preferences.showBurnRate },
                        set: { newValue in store.updatePreferences { $0.showBurnRate = newValue } }
                    )
                )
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

                if store.preferences.showProgressBars {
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
    }

    // MARK: - Actions & System Status Helpers

    private func openAddProviderFromSettings() {
        if store.isAddProviderWindowOpen && (store.standaloneEditorAccount == nil || store.isAddProviderSigningIn) {
            WindowLauncher.focusAddProviderIfOpen()
            return
        }
        store.prepareStandaloneAdd()
        WindowLauncher.openAddProvider(using: openWindow)
    }

    private func openEditProviderFromSettings(_ account: TrackedAccount) {
        if store.isAddProviderWindowOpen && store.isAddProviderSigningIn {
            WindowLauncher.focusAddProviderIfOpen()
            return
        }
        store.prepareStandaloneEdit(account)
        WindowLauncher.openAddProvider(using: openWindow)
    }

    private func triggerLocalRescan() {
        store.scanLocalSubscriptions()
        let count = store.detectedLocalSubscriptions.count
        withAnimation(.easeInOut(duration: 0.15)) {
            rescanFeedbackText = count == 0 ? "Checked · none found" : "Checked · \(count) found"
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
            withAnimation(.easeInOut(duration: 0.2)) {
                rescanFeedbackText = nil
            }
        }
    }

    private func refreshSystemStatuses() {
        let status = SMAppService.mainApp.status
        launchAtLoginEnabled = (status == .enabled)
        if status == .requiresApproval {
            launchAtLoginStatusNote = "Requires approval in System Settings → General → Login Items."
        } else {
            launchAtLoginStatusNote = nil
        }

        UNUserNotificationCenter.current().getNotificationSettings { settings in
            let denied = settings.authorizationStatus == .denied
            Task { @MainActor in
                notificationDenied = denied
            }
        }
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            refreshSystemStatuses()
        } catch {
            launchAtLoginEnabled = (SMAppService.mainApp.status == .enabled)
            launchAtLoginStatusNote = "Could not update Login Item: \(error.localizedDescription)"
        }
    }

    private func requestNotificationAuthorization() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { granted, _ in
            Task { @MainActor in
                notificationDenied = !granted
            }
        }
    }

    // MARK: - Formatting Helpers

    private func pinToMenuBarSubtitle(defaultText: String) -> String {
        if store.preferences.hideMenuBarValues && store.preferences.menuBarDisplayMode != .iconOnly {
            return "Hidden while Privacy mode is on in Display settings"
        }
        let mode = store.preferences.menuBarDisplayMode
        if mode != .pinnedAccount && mode != .iconOnly {
            return "Menu Bar currently shows \(mode.label) (change in Display)"
        }
        return defaultText
    }

    private func providerKindBadge(for account: TrackedAccount, snapshot: BalanceSnapshot?) -> String {
        if account.isSubscription {
            if let plan = snapshot?.planName, !plan.isEmpty {
                return plan
            }
            return "Subscription"
        }
        return account.isAdminCostTracker ? "Admin Costs" : "API Credits"
    }

    private func providerRowSummary(for account: TrackedAccount, snapshot: BalanceSnapshot?) -> String {
        var parts: [String] = []
        if account.isSubscription {
            if store.preferences.showAccountEmail,
               let email = account.accountEmail?.trimmingCharacters(in: .whitespacesAndNewlines), !email.isEmpty {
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
                let formatted = BalanceFormatter.format(remaining, currency: snapshot?.currency ?? account.defaultCurrency)
                parts.append(account.isSpendOnlyTracker ? "\(formatted) MTD" : "\(formatted) left")
            }
            if !account.hostDisplay.isEmpty {
                parts.append(account.hostDisplay)
            }
        }
        return parts.joined(separator: " · ")
    }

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
                if let resetLabel = BalanceFormatter.resetCountdown(until: window.resetsAt) {
                    summary += " · \(resetLabel.lowercased())"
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

    private var isShowingOnlyWhenLowTransitionPreview: Bool {
        !store.preferences.hideMenuBarValues
            && store.preferences.menuBarDisplayMode == .onlyWhenLow
            && store.menuBarM2Entries.isEmpty
    }

    @ViewBuilder
    private var menuBarBrandIconView: some View {
        if let icon = MenuBarLogo.templateImage {
            Image(nsImage: icon)
                .renderingMode(.template)
        } else {
            Image(systemName: "creditcard")
                .font(.system(size: 12, weight: .medium))
        }
    }

    private func menuBarPreviewPill<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content()
            .padding(.horizontal, 9)
            .padding(.vertical, 3)
            .frame(minHeight: 28)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.primary.opacity(0.07))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(CreditBarTheme.cardBorder, lineWidth: 1)
            )
    }

    @ViewBuilder
    private func menuBarRenderedPreviewContent(entries: [MenuBarM2Entry]) -> some View {
        if let rendered = MenuBarItemRenderer.render(
            entries: entries,
            style: store.preferences.menuBarLayoutStyle,
            isDark: colorScheme == .dark
        ) {
            let mode: Image.TemplateRenderingMode = rendered.isTemplate ? .template : .original
            if rendered.size.width > 340 {
                ScrollView(.horizontal, showsIndicators: false) {
                    Image(nsImage: rendered)
                        .renderingMode(mode)
                }
                .frame(maxWidth: 340)
            } else {
                Image(nsImage: rendered)
                    .renderingMode(mode)
            }
        } else {
            menuBarBrandIconView
        }
    }

    private var menuBarPreviewNote: String? {
        if store.preferences.hideMenuBarValues && store.preferences.menuBarDisplayMode != .iconOnly {
            return "Privacy mode active"
        }
        if isShowingOnlyWhenLowTransitionPreview {
            return "Healthy → on low alert (sample)"
        }
        if store.preferences.menuBarDisplayMode == .pinnedAccount && store.menuBarM2Entries.isEmpty {
            return store.hasEnabledAccounts ? "Sample · pin providers above" : "Sample preview"
        }
        if store.preferences.menuBarDisplayMode == .mostUrgent && store.menuBarM2Entries.isEmpty {
            return "Sample preview"
        }
        return nil
    }

    private func simulatedPreviewEntry(lowAlertSample: Bool) -> MenuBarM2Entry {
        let isUsed = store.preferences.quotaMetricStyle == .used
        let sampleAccount = MenuBarAccountSelector.mostUrgentAccount(
            accounts: store.sortedAccounts,
            snapshots: store.snapshots
        ) ?? store.sortedAccounts.first(where: \.isEnabled)

        if let account = sampleAccount {
            let markID = ProviderMarkCatalog.markID(forPresetID: account.presetID, iconName: account.iconName)
            if account.isSubscription {
                let topPct = lowAlertSample ? (isUsed ? "88%" : "12%") : (isUsed ? "9%" : "91%")
                let botPct = lowAlertSample ? (isUsed ? "62%" : "38%") : (isUsed ? "15%" : "85%")
                let windows = store.snapshots[account.id]?.quotaWindows ?? []
                let firstTag = windows.first.map { MenuBarM2Entry.microTag(for: $0) } ?? "5H"
                let secondTag = windows.dropFirst().first.map { MenuBarM2Entry.microTag(for: $0) } ?? "7D"
                return MenuBarM2Entry(
                    markID: markID,
                    content: .dual(
                        topTag: firstTag,
                        topValue: topPct,
                        bottomTag: secondTag,
                        bottomValue: botPct
                    )
                )
            }
            let currency = (store.snapshots[account.id]?.currency ?? account.defaultCurrency).uppercased()
            let amount: Double
            if lowAlertSample {
                let threshold = account.lowBalanceThreshold ?? (currency == "CNY" ? 15.0 : 2.0)
                amount = max(threshold * 0.65, 0.5)
            } else {
                amount = currency == "CNY" ? 48.50 : 14.25
            }
            let topLabel = currency == "USD" ? "API" : currency
            return MenuBarM2Entry(
                markID: markID,
                content: .single(
                    topLabel: topLabel,
                    bottomValue: BalanceFormatter.format(amount, currency: currency, compact: true)
                )
            )
        }

        if lowAlertSample {
            return MenuBarM2Entry(
                markID: "chatgpt",
                content: .dual(
                    topTag: "5H",
                    topValue: isUsed ? "88%" : "12%",
                    bottomTag: "7D",
                    bottomValue: isUsed ? "62%" : "38%"
                )
            )
        }
        return MenuBarM2Entry(
            markID: "chatgpt",
            content: .dual(
                topTag: "5H",
                topValue: isUsed ? "9%" : "91%",
                bottomTag: "7D",
                bottomValue: isUsed ? "15%" : "85%"
            )
        )
    }

    private var menuBarPreviewEntries: [MenuBarM2Entry] {
        if store.preferences.hideMenuBarValues || store.preferences.menuBarDisplayMode == .iconOnly {
            return []
        }
        let live = store.menuBarM2Entries
        if !live.isEmpty {
            return live
        }
        switch store.preferences.menuBarDisplayMode {
        case .iconOnly:
            return []
        case .pinnedAccount:
            return [simulatedPreviewEntry(lowAlertSample: false)]
        case .mostUrgent, .onlyWhenLow:
            return [simulatedPreviewEntry(lowAlertSample: true)]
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
            Toggle(title, isOn: $isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .disabled(isDisabled)
                .accessibilityLabel(title)
                .accessibilityValue(subtitle ?? "")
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

private struct SettingsSmallIconButton: View {
    let symbol: String
    var disabled: Bool = false
    let helpText: String
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(disabled ? .quaternary : (isHovered ? .primary : .secondary))
                .frame(width: 20, height: 22)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(isHovered && !disabled ? Color.primary.opacity(0.08) : Color.clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .onHover { isHovered = $0 }
        .help(helpText)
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
            .frame(width: 86, height: 46)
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

// MARK: - Visual Theme Selector Card (Display Tab)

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
