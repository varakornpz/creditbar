import AppKit
import SwiftUI
import CreditBarCore

struct AccountEditorSheet: View {
    @Environment(CreditBarStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dismissWindow) private var dismissWindow

    let existingAccount: TrackedAccount?
    let draftRequest: NewAccountDraftRequest?
    let isStandaloneWindow: Bool

    // Common state
    @State private var accountKind: AccountKind = .subscription
    @State private var displayName: String = ""
    @State private var lastAutoDisplayName: String = ""
    @State private var isPinnedToMenuBar: Bool = false

    // Subscription state
    @State private var subscriptionProvider: SubscriptionProvider = .chatgpt
    @State private var subscriptionAuthMode: SubscriptionAuthMode = .oauth
    @State private var providerFilterText: String = ""
    @State private var accountEmail: String = ""
    @State private var lowQuotaThresholdText: String = "15"
    @State private var tokenBundle: SubscriptionTokenBundle?
    @State private var didAuthenticateFreshOAuth: Bool = false
    @State private var manualTokenText: String = ""
    @State private var showManualToken: Bool = false
    @State private var detectedLocal: DetectedSubscription?

    // Interactive OAuth sign-in state
    @State private var isSigningIn: Bool = false
    @State private var activeLoginPrompt: SubscriptionLoginPrompt?
    @State private var loginErrorMessage: String?
    @State private var pastedCodeText: String = ""
    @State private var loginTask: Task<Void, Never>?
    @State private var pastedCodeContinuation: AsyncStream<String>.Continuation?
    @State private var copiedDeviceCode: Bool = false

    // API Credit state
    @State private var selectedPresetID: String = "openuncensored"
    @State private var presetFilterText: String = ""
    @State private var apiKey: String = ""
    @State private var keyBoundOrigin: String? = nil
    @State private var showAPIKey: Bool = false
    @State private var method: HTTPMethod = .get
    @State private var endpointURL: String = ""
    @State private var authHeaderName: String = "Authorization"
    @State private var authHeaderPrefix: String = "Bearer "
    @State private var extraHeaders: [String: String] = ["Accept": "application/json"]
    @State private var requestBody: String = ""
    @State private var remainingPathsText: String = ""
    @State private var totalPathsText: String = ""
    @State private var usedPathsText: String = ""
    @State private var currencyPathsText: String = ""
    @State private var defaultCurrency: String = "USD"
    @State private var lowBalanceThresholdText: String = "2.00"
    @State private var referenceBudgetText: String = ""
    @State private var showAdvancedConfig: Bool = false

    // Live tester & draft safety state
    @State private var isTesting: Bool = false
    @State private var testResult: ConnectionTestResult?
    @State private var testRequestRevision: Int = 0
    @State private var liveTestTask: Task<Void, Never>?
    @State private var saveErrorMessage: String? = nil
    @State private var isPopulatingInitialValues: Bool = false

    // Duplicate confirmation state
    @State private var pendingDuplicateSave: (draft: TrackedAccount, secret: String, match: DuplicateAccountMatch)?

    init(
        existingAccount: TrackedAccount?,
        draftRequest: NewAccountDraftRequest? = nil,
        isStandaloneWindow: Bool = false
    ) {
        self.existingAccount = existingAccount
        self.draftRequest = draftRequest
        self.isStandaloneWindow = isStandaloneWindow
    }

    var body: some View {
        VStack(spacing: 0) {
            sheetHeader
            Divider()
            ScrollViewReader { outerProxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if let existing = existingAccount,
                           store.keychainLockedAccountIDs.contains(existing.id) {
                            keychainLockedEditNotice(for: existing)
                        }

                        if existingAccount == nil {
                            accountKindSwitcher
                        }

                        if accountKind == .subscription {
                            subscriptionProviderPicker
                            subscriptionAuthSection
                            subscriptionIdentitySection
                            liveTesterSection
                                .id("live-test-section")
                        } else {
                            if existingAccount == nil {
                                presetPickerSection
                            } else {
                                existingAPIPresetSummaryCard
                            }
                            identityAndSecretSection
                            advancedEndpointSection
                            liveTesterSection
                                .id("live-test-section")
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 14)
                    .suppressAppKitScrollBars()
                }
                .cleanScrollIndicators()
                .onChange(of: testResult != nil) { _, hasResult in
                    if hasResult {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            outerProxy.scrollTo("live-test-section", anchor: .bottom)
                        }
                    }
                }
            }
            Divider()
            sheetFooter
        }
        .frame(minWidth: 600, idealWidth: 620, maxWidth: 680, minHeight: 520, idealHeight: 670)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear(perform: populateInitialValues)
        .onDisappear(perform: cancelActiveSignIn)
        .onChange(of: store.accounts) { _, currentAccounts in
            if let existing = existingAccount,
               !currentAccounts.contains(where: { $0.id == existing.id }) {
                closeEditor()
            }
        }
        .onChange(of: store.isAddProviderWindowOpen) { _, isOpen in
            if isStandaloneWindow && !isOpen {
                cancelActiveSignIn()
            }
        }
        .alert(
            duplicateAlertTitle,
            isPresented: Binding(
                get: { pendingDuplicateSave != nil },
                set: { if !$0 { pendingDuplicateSave = nil } }
            ),
            presenting: pendingDuplicateSave
        ) { payload in
            if payload.match.severity == .exactAccount {
                Button("Update Existing") {
                    var updated = payload.draft
                    updated.id = payload.match.existing.id
                    updated.isEnabled = payload.match.existing.isEnabled
                    updated.sortOrder = payload.match.existing.sortOrder
                    updated.createdAt = payload.match.existing.createdAt
                    updated.hiddenQuotaWindowIDs = payload.match.existing.hiddenQuotaWindowIDs
                    updated.showExtraSpend = payload.match.existing.showExtraSpend
                    updated.showBurnRate = payload.match.existing.showBurnRate
                    pendingDuplicateSave = nil
                    commitSave(account: updated, secret: payload.secret)
                }
                Button("Add Duplicate") {
                    pendingDuplicateSave = nil
                    commitSave(account: payload.draft, secret: payload.secret)
                }
                Button("Cancel", role: .cancel) {
                    pendingDuplicateSave = nil
                }
            } else {
                Button("Add Anyway") {
                    pendingDuplicateSave = nil
                    commitSave(account: payload.draft, secret: payload.secret)
                }
                Button("Cancel", role: .cancel) {
                    pendingDuplicateSave = nil
                }
            }
        } message: { payload in
            Text(duplicateAlertMessage(for: payload.match))
        }
        .alert(
            "Discard Unsaved Changes?",
            isPresented: Binding(
                get: { store.pendingEditorReplacement != nil },
                set: { presented in
                    if !presented {
                        store.cancelPendingEditorReplacement()
                    }
                }
            )
        ) {
            Button("Keep Editing", role: .cancel) {
                store.cancelPendingEditorReplacement()
            }
            Button("Discard & Switch", role: .destructive) {
                store.confirmPendingEditorReplacement()
            }
        } message: {
            Text("You have unsaved edits in this provider form. Switching now will discard them.")
        }
        .onChange(of: displayName) { _, _ in markDraftDirtyIfInteractive() }
        .onChange(of: apiKey) { _, _ in
            markDraftDirtyIfInteractive()
            if !isPopulatingInitialValues {
                invalidateLiveTest()
            }
        }
        .onChange(of: manualTokenText) { _, _ in
            markDraftDirtyIfInteractive()
            if !isPopulatingInitialValues {
                invalidateLiveTest()
            }
        }
        .onChange(of: endpointURL) { _, newURL in
            markDraftDirtyIfInteractive()
            guard !isPopulatingInitialValues else { return }
            let newOrigin = TrackedAccount.endpointOrigin(for: newURL)
            if let bound = keyBoundOrigin, newOrigin != bound {
                // Origin changed manually: clear API key, private custom headers, and non-{} POST body
                // so credentials intended for one host can never cross to a different host (A01/A04).
                apiKey = ""
                showAPIKey = false
                extraHeaders = PresetCatalog.sanitizedHeadersForPlaintext(extraHeaders)
                if !PresetCatalog.isSafePlaintextRequestBody(requestBody) {
                    requestBody = ""
                }
                keyBoundOrigin = newOrigin
            } else if keyBoundOrigin == nil {
                keyBoundOrigin = newOrigin
            }
            invalidateLiveTest()
        }
        .onChange(of: remainingPathsText) { _, _ in
            markDraftDirtyIfInteractive()
            if !isPopulatingInitialValues {
                invalidateLiveTest()
            }
        }
        .onChange(of: referenceBudgetText) { _, _ in markDraftDirtyIfInteractive() }
        .onChange(of: lowBalanceThresholdText) { _, _ in markDraftDirtyIfInteractive() }
        .onChange(of: lowQuotaThresholdText) { _, _ in markDraftDirtyIfInteractive() }
        .onDisappear {
            store.hasUnsavedEditorDraft = false
        }
    }

    // MARK: - Header & Full-Width Type Switcher

    private var sheetHeader: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(existingAccount == nil ? "Add Provider" : "Edit Provider")
                    .font(.headline)
                Text(
                    store.isDemoMode
                        ? "Demo mode — offline simulated responses; real Keychain and accounts are untouched."
                        : "Credentials and tokens are saved locally in macOS Keychain and never written to JSON."
                )
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
            Spacer(minLength: 8)
            if isStandaloneWindow {
                Button {
                    store.isAddProviderFloating.toggle()
                } label: {
                    Image(systemName: store.isAddProviderFloating ? "pin.fill" : "pin")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(store.isAddProviderFloating ? Color.accentColor : .secondary)
                        .frame(width: 14, height: 14)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .tint(store.isAddProviderFloating ? Color.accentColor : nil)
                .help(
                    store.isAddProviderFloating
                        ? "Unpin window from staying above other apps"
                        : "Keep window above your browser while signing in or copying keys"
                )
                .accessibilityLabel(store.isAddProviderFloating ? "Unpin window" : "Keep window on top")
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
    }

    private func keychainLockedEditNotice(for account: TrackedAccount) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: "lock.shield.fill")
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(CreditBarTheme.warning)
            VStack(alignment: .leading, spacing: 1.5) {
                Text("Saved credential is locked in Keychain")
                    .font(.caption.weight(.semibold))
                Text("Click Unlock to load your existing key, or paste a new key below to replace it.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Button(store.isUnlockingKeychain ? "Unlocking…" : "Unlock") {
                Task {
                    await store.unlockKeychainAndRefresh()
                    reloadExistingSecretIfUnlocked(account)
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(store.isUnlockingKeychain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(CreditBarTheme.warning.opacity(0.11))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(CreditBarTheme.warning.opacity(0.32), lineWidth: 1)
        )
    }

    private func reloadExistingSecretIfUnlocked(_ account: TrackedAccount) {
        let saved = store.loadAPIKey(for: account.id)
        guard !saved.isEmpty else { return }
        if account.isSubscription {
            if let bundle = SubscriptionTokenBundle.decode(from: saved) {
                tokenBundle = bundle
                if subscriptionAuthMode == .manualToken {
                    manualTokenText = bundle.accessToken
                }
            }
        } else {
            apiKey = saved
        }
    }

    private var accountKindSwitcher: some View {
        EqualWidthSegmentedControl(
            selection: $accountKind,
            items: [
                (.subscription, "Subscription", "\(SubscriptionProvider.allCases.count) AI plans · ChatGPT, Claude, Antigravity…"),
                (.apiCredit, "API Credits", "Prepaid wallets, admin costs & custom JSON")
            ]
        )
        .onChange(of: accountKind) { _, newKind in
            cancelActiveSignIn()
            testResult = nil
            if newKind == .subscription {
                applySubscriptionProvider(subscriptionProvider)
            } else if let preset = currentPreset {
                applyPreset(preset)
            }
        }
    }

    // MARK: - Subscription Configuration

    private var detectedSubscriptionProviders: Set<SubscriptionProvider> {
        Set(store.detectedLocalSubscriptions.map(\.provider))
    }

    private var trackedSubscriptionProviders: Set<SubscriptionProvider> {
        store.isDemoMode ? [] : Set(store.accounts.compactMap(\.subscriptionProvider))
    }

    /// Promotes locally detected services to the top of the picker (unconnected detected first,
    /// then already-added detected, then remaining providers in curated order).
    private var orderedSubscriptionProviders: [SubscriptionProvider] {
        let detected = detectedSubscriptionProviders
        let tracked = trackedSubscriptionProviders
        let readyDetected = SubscriptionProvider.allCases.filter { detected.contains($0) && !tracked.contains($0) }
        let addedDetected = SubscriptionProvider.allCases.filter { detected.contains($0) && tracked.contains($0) }
        let remaining = SubscriptionProvider.allCases.filter { !detected.contains($0) }
        return readyDetected + addedDetected + remaining
    }

    private var filteredSubscriptionProviders: [SubscriptionProvider] {
        let query = providerFilterText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return orderedSubscriptionProviders }
        let detected = detectedSubscriptionProviders
        return orderedSubscriptionProviders.filter { provider in
            provider.displayName.localizedCaseInsensitiveContains(query)
                || provider.defaultSubtitle.localizedCaseInsensitiveContains(query)
                || provider.searchKeywords.localizedCaseInsensitiveContains(query)
                || (detected.contains(provider) && "detected".localizedCaseInsensitiveContains(query))
        }
    }

    private var subscriptionProviderPicker: some View {
        VStack(alignment: .leading, spacing: 8) {
            if existingAccount != nil {
                Text("Subscription Service")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                HStack(spacing: 10) {
                    ProviderMarkView(
                        presetID: subscriptionProvider.presetID,
                        iconName: subscriptionProvider.iconName,
                        fallbackSymbol: subscriptionProvider.iconSymbol,
                        size: 18,
                        inset: 0.04,
                        tint: .primary
                    )
                    .frame(width: 22, height: 22)

                    VStack(alignment: .leading, spacing: 1) {
                        Text(subscriptionProvider.displayName)
                            .font(.system(size: 13, weight: .semibold))
                        Text(subscriptionProvider.defaultSubtitle)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .hairlineSurface(cornerRadius: 8)
            } else {
                HStack(alignment: .center, spacing: 6) {
                    Text("Subscription Service")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text("· \(SubscriptionProvider.allCases.count) supported")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                    if !detectedSubscriptionProviders.isEmpty {
                        Text("·")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                        HStack(spacing: 4) {
                            Circle()
                                .fill(CreditBarTheme.healthy)
                                .frame(width: 5.5, height: 5.5)
                            Text("\(detectedSubscriptionProviders.count) detected")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 8)
                    HStack(spacing: 5) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.tertiary)
                        TextField("Filter…", text: $providerFilterText)
                            .textFieldStyle(.plain)
                            .font(.caption)
                            .frame(width: 126)
                        if !providerFilterText.isEmpty {
                            Button {
                                providerFilterText = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.tertiary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color(nsColor: .controlBackgroundColor))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(CreditBarTheme.cardBorder, lineWidth: 1)
                    )
                }

                let columns = [
                    GridItem(.flexible(), spacing: 7),
                    GridItem(.flexible(), spacing: 7),
                    GridItem(.flexible(), spacing: 7)
                ]

                ScrollViewReader { scrollProxy in
                    ScrollView(.vertical) {
                        Group {
                            if filteredSubscriptionProviders.isEmpty {
                                Text("No matching subscription provider")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 28)
                            } else {
                                LazyVGrid(columns: columns, spacing: 7) {
                                    ForEach(filteredSubscriptionProviders) { provider in
                                        subscriptionProviderTile(provider)
                                    }
                                }
                                .padding(8)
                            }
                        }
                        .suppressAppKitScrollBars()
                    }
                    .cleanScrollIndicators()
                    .frame(height: 170)
                    .onAppear {
                        DispatchQueue.main.async {
                            scrollProxy.scrollTo(subscriptionProvider, anchor: .center)
                        }
                    }
                }
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.primary.opacity(0.025))
                )
                .overlay(alignment: .bottom) {
                    if filteredSubscriptionProviders.count > 9 {
                        LinearGradient(
                            colors: [
                                Color.clear,
                                Color(nsColor: .windowBackgroundColor).opacity(0.75)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                        .frame(height: 16)
                        .allowsHitTesting(false)
                    }
                }
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(CreditBarTheme.cardBorder, lineWidth: 1)
                )
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }
    }

    private func subscriptionProviderTile(_ provider: SubscriptionProvider) -> some View {
        let isSelected = subscriptionProvider == provider
        let isDetected = detectedSubscriptionProviders.contains(provider)
        let isTracked = trackedSubscriptionProviders.contains(provider)
        let tileFill: Color = isSelected
            ? Color.accentColor.opacity(0.10)
            : Color(nsColor: .controlBackgroundColor)
        let tileBorder: Color = isSelected
            ? Color.accentColor.opacity(0.55)
            : CreditBarTheme.cardBorder

        return Button {
            subscriptionProvider = provider
            applySubscriptionProvider(provider)
        } label: {
            HStack(spacing: 8) {
                ProviderMarkView(
                    presetID: provider.presetID,
                    iconName: provider.iconName,
                    fallbackSymbol: provider.iconSymbol,
                    size: 15,
                    inset: 0.04,
                    tint: isSelected ? .primary : CreditBarTheme.iconInk
                )
                .frame(width: 18, height: 18)

                VStack(alignment: .leading, spacing: 1.5) {
                    Text(provider.compactName)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    if isDetected {
                        HStack(spacing: 4) {
                            Circle()
                                .fill(CreditBarTheme.healthy)
                                .frame(width: 5, height: 5)
                            Text(isTracked ? "Detected · Added" : "Detected on Mac")
                                .font(.system(size: 9.5, weight: .medium))
                                .foregroundStyle(isTracked ? Color.secondary : Color.primary.opacity(0.78))
                                .lineLimit(1)
                        }
                    } else if isTracked {
                        Text("Added · \(provider.defaultSubtitle)")
                            .font(.system(size: 9.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    } else {
                        Text(provider.defaultSubtitle)
                            .font(.system(size: 9.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 2)
                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.accentColor)
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                    .fill(tileFill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                    .strokeBorder(tileBorder, lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .id(provider)
    }

    private var subscriptionAuthSection: some View {
        let supportedModes = subscriptionProvider.supportedAuthModes
        return VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 8) {
                Text("Authentication")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                if supportedModes.count == 1, let onlyMode = supportedModes.first {
                    Text("· \(subscriptionProvider.authModeLabel(for: onlyMode))")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.tertiary)
                }
                Spacer()
            }

            if supportedModes.count > 1 {
                EqualWidthSegmentedControl(
                    selection: $subscriptionAuthMode,
                    items: supportedModes.map { mode in
                        (mode, subscriptionProvider.authModeLabel(for: mode), nil)
                    },
                    compact: true
                )
                .onChange(of: subscriptionAuthMode) { _, _ in
                    cancelActiveSignIn()
                    loginErrorMessage = nil
                    refreshLocalDetection()
                }
            }

            switch subscriptionAuthMode {
            case .oauth:
                oauthAuthContent
            case .localApp:
                localAppAuthContent
            case .manualToken:
                manualTokenAuthContent
            }
        }
        .padding(13)
        .hairlineSurface(cornerRadius: 10)
    }

    @ViewBuilder
    private var oauthAuthContent: some View {
        VStack(alignment: .leading, spacing: 9) {
            if let bundle = tokenBundle, !isSigningIn {
                HStack(spacing: 10) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(CreditBarTheme.healthy)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Signed in to \(subscriptionProvider.displayName)")
                            .font(.callout.weight(.medium))
                        if let label = bundle.accountLabel, !label.isEmpty {
                            Text(label)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 8)
                    Button("Sign in again") {
                        startBrowserSignIn()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            } else if isSigningIn {
                VStack(alignment: .leading, spacing: 9) {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Waiting for \(subscriptionProvider.displayName) authorization…")
                            .font(.callout.weight(.medium))
                        Spacer(minLength: 8)
                        Button("Cancel") {
                            cancelActiveSignIn()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }

                    if let prompt = activeLoginPrompt {
                        switch prompt {
                        case .deviceCode(let userCode, let verifyURL):
                            VStack(alignment: .leading, spacing: 6) {
                                Text("Code copied to your clipboard — press ⌘V in your browser to approve.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)

                                HStack(spacing: 8) {
                                    Text(userCode)
                                        .font(.system(size: 15, weight: .semibold, design: .monospaced))
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 4)
                                        .background(
                                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                                .fill(Color.primary.opacity(0.06))
                                        )
                                        .textSelection(.enabled)

                                    Button(copiedDeviceCode ? "Copied" : "Copy Code") {
                                        NSPasteboard.general.clearContents()
                                        NSPasteboard.general.setString(userCode, forType: .string)
                                        copiedDeviceCode = true
                                        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
                                            copiedDeviceCode = false
                                        }
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)

                                    Button("Open Page") {
                                        NSWorkspace.shared.open(verifyURL)
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .controlSize(.small)
                                }
                            }
                        case .browser(let authURL, let acceptsPaste, let hint):
                            Text(hint)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            HStack(spacing: 8) {
                                Button("Reopen Browser") {
                                    NSWorkspace.shared.open(authURL)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                            if acceptsPaste {
                                HStack(spacing: 6) {
                                    TextField("Optional: paste redirect URL or code here", text: $pastedCodeText)
                                        .textFieldStyle(.roundedBorder)
                                        .font(.system(size: 11.5, design: .monospaced))
                                        .onSubmit {
                                            submitPastedOAuthCode()
                                        }
                                    Button("Submit") {
                                        submitPastedOAuthCode()
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                    .disabled(pastedCodeText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                                }
                            }
                        }
                    }
                }
            } else {
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Sign in directly with your \(subscriptionProvider.displayName) account.")
                            .font(.callout)
                            .lineLimit(1)
                        Text("No CLI required. OAuth token stays local in macOS Keychain.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    Button {
                        startBrowserSignIn()
                    } label: {
                        Label(subscriptionProvider.signInButtonTitle, systemImage: "safari")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.regular)
                    .fixedSize()
                }
            }

            if let err = loginErrorMessage {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(CreditBarTheme.danger)
                        .font(.caption)
                    Text(err)
                        .font(.caption)
                        .foregroundStyle(CreditBarTheme.danger)
                }
            }
        }
    }

    @ViewBuilder
    private var localAppAuthContent: some View {
        HStack(spacing: 10) {
            if let detected = detectedLocal {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(CreditBarTheme.healthy)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Detected from \(detected.sourceDescription)")
                        .font(.callout.weight(.medium))
                    if let label = detected.accountLabel, !label.isEmpty {
                        Text(label)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            } else {
                Image(systemName: "info.circle")
                    .foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Not detected in \(subscriptionProvider.localSourceDescription)")
                        .font(.callout)
                    Text(subscriptionProvider.localSetupHint)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 8)
            Button("Rescan") {
                refreshLocalDetection()
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .fixedSize()
        }
    }

    private var manualTokenAuthContent: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Group {
                    if showManualToken {
                        TextField(subscriptionProvider.manualTokenHint, text: $manualTokenText)
                    } else {
                        SecureField(subscriptionProvider.manualTokenHint, text: $manualTokenText)
                    }
                }
                .textFieldStyle(.roundedBorder)
                .font(.system(.body, design: .monospaced))

                Button {
                    showManualToken.toggle()
                } label: {
                    Image(systemName: showManualToken ? "eye.slash" : "eye")
                }
                .buttonStyle(.bordered)
                .help(showManualToken ? "Hide token" : "Reveal token")
            }
            Text(
                subscriptionProvider.usesAPIKeyForManualAuth
                    ? "Stored securely in macOS Keychain. Paste your \(subscriptionProvider.displayName) API key."
                    : "Stored securely in macOS Keychain. Accepts an access token or raw JSON token bundle."
            )
            .font(.caption2)
            .foregroundStyle(.secondary)
        }
    }

    private var subscriptionIdentitySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Display & Alerts")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 9) {
                GridRow {
                    Text("Display name")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(width: 96, alignment: .trailing)
                    TextField("e.g. ChatGPT Personal", text: $displayName)
                        .textFieldStyle(.roundedBorder)
                }

                GridRow {
                    Text("Account label")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(width: 96, alignment: .trailing)
                    TextField("Optional email or workspace", text: $accountEmail)
                        .textFieldStyle(.roundedBorder)
                }

                GridRow {
                    Text("Low quota alert")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(width: 96, alignment: .trailing)
                    HStack(spacing: 8) {
                        TextField("Off", text: $lowQuotaThresholdText)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 60)
                            .monospacedDigit()
                        Text("% remaining")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Toggle("Pin to Menu Bar", isOn: $isPinnedToMenuBar)
                            .toggleStyle(.checkbox)
                            .help("Show this provider's live quota % or balance directly in the top Menu Bar")
                    }
                }
            }
        }
        .padding(13)
        .hairlineSurface(cornerRadius: 10)
    }

    // MARK: - API Credit Configuration

    private var trackedAPIPresetIDs: Set<String> {
        store.isDemoMode ? [] : Set(store.apiCreditAccounts.map(\.presetID))
    }

    private var filteredAPIPresets: [ProviderPreset] {
        let query = presetFilterText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return store.allPresets }
        return store.allPresets.filter { preset in
            preset.name.localizedCaseInsensitiveContains(query)
                || preset.category.localizedCaseInsensitiveContains(query)
                || preset.id.localizedCaseInsensitiveContains(query)
                || apiPresetCompactTitle(preset).localizedCaseInsensitiveContains(query)
                || apiPresetSubtitle(preset).localizedCaseInsensitiveContains(query)
                || (preset.notes?.localizedCaseInsensitiveContains(query) ?? false)
        }
    }

    private func apiPresetCompactTitle(_ preset: ProviderPreset) -> String {
        switch preset.id {
        case "openrouter-credits", "openrouter-key":
            return "OpenRouter"
        case "openai-admin-costs":
            return "OpenAI API"
        case "anthropic-admin-costs":
            return "Claude API"
        case "siliconflow-global", "siliconflow-cn":
            return "SiliconFlow"
        case "moonshot-ai", "moonshot-cn":
            return "Moonshot · Kimi"
        case "oneapi-proxy":
            return "OneAPI / NewAPI"
        case "custom-json":
            return "Custom JSON"
        default:
            return preset.name
        }
    }

    private func apiPresetSubtitle(_ preset: ProviderPreset) -> String {
        switch preset.id {
        case "openrouter-credits":
            return "Account Credits"
        case "openrouter-key":
            return "API Key Limit"
        case "openai-admin-costs", "anthropic-admin-costs":
            return "Admin Key · MTD"
        case "deepseek":
            return "USD / CNY"
        case "siliconflow-global":
            return "Global (USD)"
        case "siliconflow-cn":
            return "China (CNY)"
        case "moonshot-ai":
            return "Global (USD)"
        case "moonshot-cn":
            return "China (CNY)"
        case "oneapi-proxy":
            return "Self-Hosted Proxy"
        case "custom-json":
            return "Any REST Endpoint"
        default:
            return preset.category
        }
    }

    private var isSelectedAdminCostPreset: Bool {
        selectedPresetID == "openai-admin-costs"
            || selectedPresetID == "anthropic-admin-costs"
            || endpointURL.localizedCaseInsensitiveContains("/v1/organization/costs")
            || endpointURL.localizedCaseInsensitiveContains("/v1/organizations/cost_report")
    }

    private var parsedReferenceBudget: Double? {
        let parsed = BalanceFormatter.parseThresholdInput(referenceBudgetText)
        guard parsed.valid, let value = parsed.value, value > 0 else {
            return nil
        }
        return value
    }

    private var selectableCurrencies: [String]? {
        guard selectedPresetID == "deepseek" else { return nil }
        var list = ["USD", "CNY"]
        let current = defaultCurrency.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if !current.isEmpty && !list.contains(current) {
            list.append(current)
        }
        return list
    }

    private var presetPickerSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 6) {
                Text("API Provider")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text("· \(store.allPresets.count) presets")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                Spacer(minLength: 8)
                HStack(spacing: 5) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.tertiary)
                    TextField("Filter…", text: $presetFilterText)
                        .textFieldStyle(.plain)
                        .font(.caption)
                        .frame(width: 126)
                    if !presetFilterText.isEmpty {
                        Button {
                            presetFilterText = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.tertiary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color(nsColor: .controlBackgroundColor))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(CreditBarTheme.cardBorder, lineWidth: 1)
                )
            }

            let columns = [
                GridItem(.flexible(), spacing: 7),
                GridItem(.flexible(), spacing: 7),
                GridItem(.flexible(), spacing: 7)
            ]

            ScrollViewReader { scrollProxy in
                ScrollView(.vertical) {
                    Group {
                        if filteredAPIPresets.isEmpty {
                            Text("No matching API preset")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 28)
                        } else {
                            LazyVGrid(columns: columns, spacing: 7) {
                                ForEach(filteredAPIPresets) { preset in
                                    apiPresetTile(preset)
                                }
                            }
                            .padding(8)
                        }
                    }
                    .suppressAppKitScrollBars()
                }
                .cleanScrollIndicators()
                .frame(height: 170)
                .onAppear {
                    DispatchQueue.main.async {
                        scrollProxy.scrollTo(selectedPresetID, anchor: .center)
                    }
                }
            }
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.primary.opacity(0.025))
            )
            .overlay(alignment: .bottom) {
                if filteredAPIPresets.count > 9 {
                    LinearGradient(
                        colors: [
                            Color.clear,
                            Color(nsColor: .windowBackgroundColor).opacity(0.75)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                    .frame(height: 16)
                    .allowsHitTesting(false)
                }
            }
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(CreditBarTheme.cardBorder, lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

            if let note = currentPreset?.notes, !note.isEmpty {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "info.circle")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                        .padding(.top, 1.5)
                    Text(note)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 2)
            }
        }
    }

    private var existingAPIPresetSummaryCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("API Provider")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            HStack(spacing: 10) {
                ProviderMarkView(
                    presetID: selectedPresetID,
                    iconName: existingAccount?.iconName ?? currentPreset?.iconName,
                    fallbackSymbol: existingAccount?.iconSymbol ?? currentPreset?.iconSymbol ?? "creditcard",
                    size: 18,
                    inset: 0.04,
                    tint: .primary
                )
                .frame(width: 22, height: 22)

                VStack(alignment: .leading, spacing: 1) {
                    Text(currentPreset?.name ?? existingAccount?.displayName ?? "Custom API")
                        .font(.system(size: 13, weight: .semibold))
                    Text(currentPreset?.category ?? existingAccount?.category ?? "Prepaid API")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .hairlineSurface(cornerRadius: 8)

            if let note = currentPreset?.notes, !note.isEmpty {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "info.circle")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                        .padding(.top, 1.5)
                    Text(note)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 2)
            }
        }
    }

    private func apiPresetTile(_ preset: ProviderPreset) -> some View {
        let isSelected = selectedPresetID == preset.id
        let isTracked = trackedAPIPresetIDs.contains(preset.id)
        let baseSubtitle = apiPresetSubtitle(preset)
        let subtitle = isTracked ? "Added · \(baseSubtitle)" : baseSubtitle
        let tileFill: Color = isSelected
            ? Color.accentColor.opacity(0.10)
            : Color(nsColor: .controlBackgroundColor)
        let tileBorder: Color = isSelected
            ? Color.accentColor.opacity(0.55)
            : CreditBarTheme.cardBorder

        return Button {
            selectedPresetID = preset.id
            applyPreset(preset)
        } label: {
            HStack(spacing: 8) {
                ProviderMarkView(
                    presetID: preset.id,
                    iconName: preset.iconName,
                    fallbackSymbol: preset.iconSymbol,
                    size: 15,
                    inset: 0.04,
                    tint: isSelected ? .primary : CreditBarTheme.iconInk
                )
                .frame(width: 18, height: 18)

                VStack(alignment: .leading, spacing: 1.5) {
                    Text(apiPresetCompactTitle(preset))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    Text(subtitle)
                        .font(.system(size: 9.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 2)
                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.accentColor)
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                    .fill(tileFill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                    .strokeBorder(tileBorder, lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .id(preset.id)
    }

    private var identityAndSecretSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Credentials & Alerts")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 9) {
                GridRow {
                    Text("Display name")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(width: 96, alignment: .trailing)
                    TextField("e.g. OpenUncensored Personal", text: $displayName)
                        .textFieldStyle(.roundedBorder)
                }

                GridRow {
                    Text(isSelectedAdminCostPreset ? "Admin key" : "API key")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(width: 96, alignment: .trailing)
                    HStack(spacing: 6) {
                        Group {
                            if showAPIKey {
                                TextField(currentPreset?.apiKeyPlaceholder ?? "API key", text: $apiKey)
                            } else {
                                SecureField(currentPreset?.apiKeyPlaceholder ?? "API key", text: $apiKey)
                            }
                        }
                        .textFieldStyle(.roundedBorder)
                        .font(.system(.body, design: .monospaced))

                        Button {
                            showAPIKey.toggle()
                        } label: {
                            Image(systemName: showAPIKey ? "eye.slash" : "eye")
                        }
                        .buttonStyle(.bordered)
                        .help(showAPIKey ? "Hide API key" : "Reveal API key")
                        .accessibilityLabel(showAPIKey ? "Hide API key" : "Reveal API key")
                    }
                }

                if let targetHost = URL(string: endpointURL.trimmingCharacters(in: .whitespacesAndNewlines))?.host,
                   !targetHost.isEmpty {
                    GridRow {
                        Color.clear.frame(width: 96, height: 1)
                        HStack(spacing: 5) {
                            Image(systemName: endpointIsSecureForSecret ? "lock.fill" : "exclamationmark.triangle.fill")
                                .font(.system(size: 9.5))
                                .foregroundStyle(endpointIsSecureForSecret ? Color.secondary : CreditBarTheme.danger)
                            Text(
                                endpointIsSecureForSecret
                                    ? "Key will be sent only to \(targetHost) over HTTPS"
                                    : "Insecure HTTP endpoint (\(targetHost)): HTTPS is required to send API keys"
                            )
                            .font(.caption2)
                            .foregroundStyle(endpointIsSecureForSecret ? Color.secondary : CreditBarTheme.danger)
                            .lineLimit(1)
                        }
                    }
                }

                GridRow {
                    Text("Low alert")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(width: 96, alignment: .trailing)
                    HStack(spacing: 10) {
                        TextField("2.00", text: $lowBalanceThresholdText)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 78)
                            .monospacedDigit()
                        if let currencies = selectableCurrencies {
                            Picker("", selection: $defaultCurrency) {
                                ForEach(currencies, id: \.self) { code in
                                    Text(code).tag(code)
                                }
                            }
                            .labelsHidden()
                            .pickerStyle(.segmented)
                            .controlSize(.small)
                            .frame(width: 92)
                            .help("Currency for Low alert & Ref. budget (auto-detected on live sync)")
                        } else {
                            Text(defaultCurrency)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Toggle("Pin to Menu Bar", isOn: $isPinnedToMenuBar)
                            .toggleStyle(.checkbox)
                            .help("Show this provider's live quota % or balance directly in the top Menu Bar")
                    }
                }

                GridRow {
                    Text(isSelectedAdminCostPreset ? "Monthly budget" : "Ref. budget")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(width: 96, alignment: .trailing)
                    HStack(spacing: 8) {
                        TextField("Optional", text: $referenceBudgetText)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 78)
                            .monospacedDigit()
                        Text(defaultCurrency)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(
                            isSelectedAdminCostPreset
                                ? "· Optional cap (computes remaining = budget − spend)"
                                : "· Optional gauge target for prepaid wallets"
                        )
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    }
                }
            }
        }
        .padding(13)
        .hairlineSurface(cornerRadius: 10)
    }

    private var collapsedEndpointSummary: String? {
        let trimmed = endpointURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let host = URL(string: trimmed)?.host, !host.isEmpty {
            return "\(method.rawValue) · \(host)"
        }
        return "\(method.rawValue) · \(trimmed)"
    }

    private var advancedEndpointSection: some View {
        FullRowDisclosure(
            title: "Endpoint & JSONPath Mapping",
            collapsedSummary: collapsedEndpointSummary,
            cardStyle: true,
            isExpanded: $showAdvancedConfig
        ) {
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 9) {
                GridRow {
                    Text("Endpoint URL")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(width: 96, alignment: .trailing)
                    HStack(spacing: 8) {
                        Picker("", selection: $method) {
                            ForEach(HTTPMethod.allCases) { m in
                                Text(m.rawValue).tag(m)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 76)

                        TextField("https://api.example.com/v1/credits", text: $endpointURL)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12, design: .monospaced))
                    }
                }

                GridRow {
                    Text("Auth header")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(width: 96, alignment: .trailing)
                    HStack(spacing: 8) {
                        TextField("Authorization", text: $authHeaderName)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12, design: .monospaced))
                        Text("Prefix:")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        TextField("Bearer ", text: $authHeaderPrefix)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12, design: .monospaced))
                            .frame(width: 100)
                    }
                }

                if method == .post {
                    GridRow {
                        Text("POST body")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(width: 96, alignment: .trailing)
                        TextField("{}", text: $requestBody)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12, design: .monospaced))
                    }
                }

                GridRow {
                    Text("Remaining path")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(width: 96, alignment: .trailing)
                    TextField("balance, data.credits (comma-separated fallbacks)", text: $remainingPathsText)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12, design: .monospaced))
                }

                GridRow {
                    Text("Total / Used")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(width: 96, alignment: .trailing)
                    HStack(spacing: 8) {
                        TextField("total path (optional)", text: $totalPathsText)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12, design: .monospaced))
                        TextField("used path (optional)", text: $usedPathsText)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12, design: .monospaced))
                    }
                }

                GridRow {
                    Text("Currency")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(width: 96, alignment: .trailing)
                    HStack(spacing: 8) {
                        TextField("USD", text: $defaultCurrency)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 70)
                        TextField("JSONPath for dynamic currency (optional)", text: $currencyPathsText)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12, design: .monospaced))
                    }
                }
            }
        }
    }

    // MARK: - Live Tester

    private var liveTesterSection: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(accountKind == .subscription ? "Test Quota Fetch" : "Live Connection & JSON Inspector")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(
                        accountKind == .subscription
                            ? "Verify sign-in and preview Session / Weekly quota meters before saving."
                            : (isSelectedAdminCostPreset
                                ? "Verify your Admin key and sum Month-to-Date USD spend before saving."
                                : "Test your key and click any discovered JSON field to map it.")
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                }
                Spacer(minLength: 8)
                Button {
                    runLiveTest()
                } label: {
                    if isTesting {
                        HStack(spacing: 5) {
                            ProgressView().controlSize(.mini)
                            Text("Testing…")
                        }
                    } else {
                        Label("Test Connection", systemImage: "play.fill")
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .fixedSize()
                .disabled(isTesting || !canTest)
            }

            if let result = testResult {
                HStack(spacing: 8) {
                    StatusDot(status: result.snapshot.status, size: 8)
                    if accountKind == .subscription, let windows = result.snapshot.quotaWindows, !windows.isEmpty {
                        let style = store.preferences.quotaMetricStyle
                        let summary = windows
                            .prefix(2)
                            .map { "\($0.label): \(BalanceFormatter.formatPercent($0.displayedPercent(style: style))) \(style.shortSuffix)" }
                            .joined(separator: " · ")
                        Text(summary)
                            .font(.callout.weight(.semibold))
                            .monospacedDigit()
                        if let plan = result.snapshot.planName {
                            Text("(\(plan))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    } else if let remaining = result.snapshot.remaining {
                        if isSelectedAdminCostPreset {
                            let mtdSpend = result.snapshot.used ?? remaining
                            if let budget = parsedReferenceBudget {
                                let computedRemaining = max(budget - mtdSpend, 0)
                                Text("Est. remaining: \(BalanceFormatter.format(computedRemaining, currency: result.snapshot.currency))")
                                    .font(.callout.weight(.semibold))
                                    .monospacedDigit()
                                Text("(MTD \(BalanceFormatter.format(mtdSpend, currency: result.snapshot.currency)))")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            } else {
                                Text("MTD spend: \(BalanceFormatter.format(mtdSpend, currency: result.snapshot.currency))")
                                    .font(.callout.weight(.semibold))
                                    .monospacedDigit()
                            }
                        } else {
                            Text("Parsed balance: \(BalanceFormatter.format(remaining, currency: result.snapshot.currency))")
                                .font(.callout.weight(.semibold))
                                .monospacedDigit()
                        }
                        if let path = result.snapshot.matchedRemainingPath {
                            Text("via \(path)")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        Text(result.snapshot.errorMessage ?? "Could not fetch usage")
                            .font(.caption)
                            .foregroundStyle(CreditBarTheme.danger)
                    }
                    Spacer()
                    if let code = result.snapshot.httpStatusCode {
                        Text("HTTP \(code)")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(10)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Color.primary.opacity(0.04))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(CreditBarTheme.cardBorder, lineWidth: 1)
                )

                if accountKind == .apiCredit && !isSelectedAdminCostPreset && !result.discoveredNumericFields.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Click a numeric field to use as Remaining Path:")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(result.discoveredNumericFields) { field in
                                    Button {
                                        remainingPathsText = field.path
                                        showAdvancedConfig = true
                                        reparseTestResultLocally(path: field.path, value: field.value)
                                    } label: {
                                        HStack(spacing: 4) {
                                            Text(field.path)
                                                .font(.system(size: 11, design: .monospaced))
                                            Text("= \(field.rawDisplay)")
                                                .font(.system(size: 11, design: .monospaced))
                                                .foregroundStyle(.secondary)
                                        }
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                }
                            }
                        }
                    }
                }

                if !result.prettyJSON.isEmpty {
                    ScrollView([.horizontal, .vertical]) {
                        Text(result.prettyJSON)
                            .font(.system(size: 11, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(10)
                            .suppressAppKitScrollBars()
                    }
                    .cleanScrollIndicators()
                    .frame(maxHeight: 120)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color(nsColor: .textBackgroundColor))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                    )
                }
            }
        }
        .padding(13)
        .hairlineSurface(cornerRadius: 10)
    }

    // MARK: - Footer

    private var currentDuplicateMatch: DuplicateAccountMatch? {
        guard existingAccount == nil else { return nil }
        let draft = buildDraftAccount()
        return store.findDuplicate(for: draft, secret: resolvedSecretToSave(), checkStoredSecrets: false)
    }

    private var duplicateAlertTitle: String {
        guard let match = pendingDuplicateSave?.match else { return "Duplicate Provider" }
        if match.severity == .exactAccount {
            return "Duplicate Account Detected"
        }
        let name = accountKind == .subscription
            ? subscriptionProvider.displayName
            : (currentPreset?.name ?? displayName)
        return "\(name) Already Added"
    }

    private func duplicateAlertMessage(for match: DuplicateAccountMatch) -> String {
        if match.severity == .exactAccount {
            return "You already track “\(match.existing.displayName)” (\(match.reason)). Adding it again will create a duplicate card tracking the same quota. Are you sure you want to add another copy, or update the existing one?"
        }
        return "You already have “\(match.existing.displayName)” in CreditBar. If this is a separate account, workspace, or API key, you can add it alongside the existing one. Are you sure you want to continue?"
    }

    private var sheetFooter: some View {
        HStack(spacing: 8) {
            if let saveError = saveErrorMessage, !saveError.isEmpty {
                Label(saveError, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(CreditBarTheme.danger)
                    .lineLimit(2)
            } else if let dup = currentDuplicateMatch {
                HStack(spacing: 5) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption2)
                        .foregroundStyle(CreditBarTheme.warning)
                    Text(
                        dup.severity == .exactAccount
                            ? "Already added as “\(dup.existing.displayName)”"
                            : "You already track “\(dup.existing.displayName)”"
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                }
            } else if accountKind == .subscription && !canSave && !isSigningIn {
                Text(subscriptionFooterHint)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            } else if accountKind == .apiCredit, let apiHint = apiCreditFooterHint {
                Text(apiHint)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Button("Cancel") {
                closeEditor()
            }
            .keyboardShortcut(.cancelAction)

            if isSigningIn {
                Button(existingAccount == nil ? "Add Provider" : "Save Changes") {
                    handleSaveAction()
                }
                .buttonStyle(.borderedProminent)
                .disabled(true)
            } else {
                Button(existingAccount == nil ? "Add Provider" : "Save Changes") {
                    handleSaveAction()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(!canSave)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
    }

    private func handleSaveAction() {
        saveErrorMessage = nil
        let account = buildDraftAccount()
        let preserveExistingOAuthToken = existingAccount != nil
            && existingAccount?.subscriptionAuthMode == .oauth
            && accountKind == .subscription
            && subscriptionAuthMode == .oauth
            && !didAuthenticateFreshOAuth
        let secret = preserveExistingOAuthToken ? "" : resolvedSecretToSave()
        if existingAccount == nil, let match = store.findDuplicate(for: account, secret: secret) {
            pendingDuplicateSave = (draft: account, secret: secret, match: match)
            return
        }
        commitSave(account: account, secret: secret)
    }

    private func commitSave(account: TrackedAccount, secret: String) {
        switch store.upsertAccount(account, apiKey: secret) {
        case .success:
            saveErrorMessage = nil
            closeEditor()
        case .failure(let error):
            saveErrorMessage = error.localizedDescription
        }
    }

    private func closeEditor() {
        cancelActiveSignIn()
        invalidateLiveTest()
        store.hasUnsavedEditorDraft = false
        store.cancelPendingEditorReplacement()
        if isStandaloneWindow {
            dismissWindow(id: CreditBarWindowID.addProvider)
        } else {
            dismiss()
        }
    }

    private func markDraftDirtyIfInteractive() {
        guard !isPopulatingInitialValues else { return }
        store.hasUnsavedEditorDraft = true
    }

    private func invalidateLiveTest() {
        liveTestTask?.cancel()
        liveTestTask = nil
        testRequestRevision += 1
        isTesting = false
        testResult = nil
    }

    private var endpointIsSecureForSecret: Bool {
        let trimmed = endpointURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed) else { return false }
        return BalanceFetcher.isSecureEndpointForSecret(url)
    }

    private var subscriptionFooterHint: String {
        if displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "Enter a display name to continue."
        }
        switch subscriptionAuthMode {
        case .oauth:
            return "Sign in with \(subscriptionProvider.displayName) or switch auth mode to continue."
        case .localApp:
            return subscriptionProvider == .antigravity
                ? "Install and sign in to Antigravity CLI (agy), then click Rescan."
                : "Sign in locally or switch auth mode to continue."
        case .manualToken:
            return subscriptionProvider.usesAPIKeyForManualAuth
                ? "Paste your \(subscriptionProvider.displayName) API key to continue."
                : "Paste an access token to continue."
        }
    }

    // MARK: - Validation & Helpers

    private var apiCreditFooterHint: String? {
        if displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "Enter a display name to continue."
        }
        if !hasValidEndpointURL {
            return "Enter a valid http:// or https:// balance endpoint URL."
        }
        if !hasConfiguredBalancePaths {
            return "Configure a Remaining path (or Total + Used paths) in Endpoint Mapping."
        }
        let requiresAuth = !authHeaderName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if existingAccount == nil && requiresAuth && apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !store.isDemoMode {
            return isSelectedAdminCostPreset
                ? "Paste your Organization Admin key to fetch cost reports."
                : "Paste your API key to authenticate requests."
        }
        return nil
    }

    private var hasValidEndpointURL: Bool {
        let trimmed = endpointURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              (scheme == "http" || scheme == "https"),
              let host = url.host, !host.isEmpty else {
            return false
        }
        let hasSecret = !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || (existingAccount != nil && !authHeaderName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            || !PresetCatalog.sensitiveHeadersOnly(extraHeaders).isEmpty
            || !PresetCatalog.isSafePlaintextRequestBody(requestBody)
            || !PresetCatalog.sensitiveQueryItems(in: trimmed).isEmpty
        if hasSecret && !BalanceFetcher.isSecureEndpointForSecret(url) {
            return false
        }
        return true
    }

    private var hasConfiguredBalancePaths: Bool {
        if isSelectedAdminCostPreset {
            return true
        }
        return !splitPaths(remainingPathsText).isEmpty
            || (!splitPaths(totalPathsText).isEmpty && !splitPaths(usedPathsText).isEmpty)
    }

    private var canTest: Bool {
        if accountKind == .subscription {
            return store.isDemoMode || !resolvedSecretToSave().isEmpty || (subscriptionAuthMode == .localApp && detectedLocal != nil)
        }
        return hasValidEndpointURL
    }

    private var canSave: Bool {
        let hasName = !displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        guard hasName else { return false }
        if accountKind == .subscription {
            if store.isDemoMode { return true }
            let keepingExistingAuthMode = existingAccount != nil
                && existingAccount?.subscriptionProvider == subscriptionProvider
                && existingAccount?.subscriptionAuthMode == subscriptionAuthMode
            switch subscriptionAuthMode {
            case .oauth:
                return tokenBundle != nil || keepingExistingAuthMode
            case .localApp:
                return detectedLocal != nil || keepingExistingAuthMode
            case .manualToken:
                return !manualTokenText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || keepingExistingAuthMode
            }
        }
        guard hasValidEndpointURL && hasConfiguredBalancePaths else { return false }
        let requiresAuth = !authHeaderName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let originMatchesExisting = existingAccount.flatMap { TrackedAccount.endpointOrigin(for: $0.endpointURL) }
            == TrackedAccount.endpointOrigin(for: endpointURL)
        if (existingAccount == nil || !originMatchesExisting) && requiresAuth && !store.isDemoMode {
            return !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        return true
    }

    private var currentPreset: ProviderPreset? {
        store.allPresets.first { $0.id == selectedPresetID }
    }

    private func populateInitialValues() {
        isPopulatingInitialValues = true
        defer {
            isPopulatingInitialValues = false
            store.hasUnsavedEditorDraft = false
        }
        saveErrorMessage = nil
        didAuthenticateFreshOAuth = false
        showAPIKey = false
        if let account = existingAccount {
            accountKind = account.kind
            displayName = account.displayName
            isPinnedToMenuBar = account.isPinnedToMenuBar

            if account.isSubscription {
                subscriptionProvider = account.subscriptionProvider ?? .chatgpt
                subscriptionAuthMode = account.subscriptionAuthMode ?? .oauth
                accountEmail = account.accountEmail ?? ""
                lowQuotaThresholdText = account.lowBalanceThreshold.map { String(Int($0.rounded())) } ?? ""
                let saved = store.loadAPIKey(for: account.id)
                if let bundle = SubscriptionTokenBundle.decode(from: saved) {
                    tokenBundle = bundle
                    if subscriptionAuthMode == .manualToken {
                        manualTokenText = bundle.accessToken
                    }
                }
                refreshLocalDetection()
            } else {
                selectedPresetID = account.presetID
                apiKey = store.loadAPIKey(for: account.id)
                method = account.method
                endpointURL = account.endpointURL
                keyBoundOrigin = TrackedAccount.endpointOrigin(for: account.endpointURL)
                authHeaderName = account.authHeaderName
                authHeaderPrefix = account.authHeaderPrefix
                extraHeaders = account.extraHeaders
                requestBody = account.requestBody ?? ""
                remainingPathsText = account.remainingPaths.joined(separator: ", ")
                totalPathsText = account.totalPaths.joined(separator: ", ")
                usedPathsText = account.usedPaths.joined(separator: ", ")
                currencyPathsText = account.currencyPaths.joined(separator: ", ")
                let syncedCurrency = store.snapshots[account.id]?.currency.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
                if !account.currencyPaths.isEmpty, let syncedCurrency, !syncedCurrency.isEmpty {
                    defaultCurrency = syncedCurrency
                } else {
                    let normalized = account.defaultCurrency.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
                    defaultCurrency = normalized.isEmpty ? "USD" : normalized
                }
                lowBalanceThresholdText = account.lowBalanceThreshold.map { String(format: "%.2f", $0) } ?? ""
                referenceBudgetText = account.referenceBudget.map { String(format: "%.2f", $0) } ?? ""
                showAdvancedConfig = ["custom-json", "oneapi-proxy"].contains(account.presetID)
                    || store.snapshots[account.id]?.status == .parseError
            }
            return
        }

        store.scanLocalSubscriptions()

        let defaultSubscription: SubscriptionProvider = {
            if let ready = orderedSubscriptionProviders.first(where: {
                detectedSubscriptionProviders.contains($0) && !trackedSubscriptionProviders.contains($0)
            }) {
                return ready
            }
            if let detected = orderedSubscriptionProviders.first(where: { detectedSubscriptionProviders.contains($0) }) {
                return detected
            }
            return .chatgpt
        }()

        if let req = draftRequest {
            accountKind = req.kind
            if req.kind == .subscription {
                subscriptionProvider = req.subscriptionProvider ?? defaultSubscription
                subscriptionAuthMode = req.subscriptionAuthMode ?? .oauth
                applySubscriptionProvider(subscriptionProvider)
            } else {
                let targetID = req.presetID ?? "openuncensored"
                selectedPresetID = store.allPresets.contains(where: { $0.id == targetID })
                    ? targetID
                    : (store.allPresets.first?.id ?? "custom-json")
                if let preset = currentPreset {
                    applyPreset(preset)
                }
            }
        } else {
            accountKind = .subscription
            subscriptionProvider = defaultSubscription
            applySubscriptionProvider(defaultSubscription)
        }
    }

    private func applySubscriptionProvider(_ provider: SubscriptionProvider) {
        cancelActiveSignIn()
        let trimmedName = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedName.isEmpty || trimmedName == lastAutoDisplayName {
            displayName = provider.displayName
        }
        lastAutoDisplayName = provider.displayName
        tokenBundle = nil
        didAuthenticateFreshOAuth = false
        manualTokenText = ""
        accountEmail = ""
        loginErrorMessage = nil
        testResult = nil
        refreshLocalDetection()

        let supported = provider.supportedAuthModes
        if let requested = draftRequest?.subscriptionAuthMode, supported.contains(requested) {
            subscriptionAuthMode = requested
        } else if supported.contains(.localApp) && detectedLocal != nil {
            subscriptionAuthMode = .localApp
            accountEmail = detectedLocal?.accountLabel ?? ""
        } else {
            subscriptionAuthMode = provider.defaultAuthMode
        }
    }

    private func refreshLocalDetection() {
        if store.isDemoMode {
            detectedLocal = nil
            return
        }
        store.scanLocalSubscriptions()
        detectedLocal = store.detectedLocalSubscriptions.first { $0.provider == subscriptionProvider }
            ?? LocalCredentialDetector.detect(provider: subscriptionProvider)
        if subscriptionAuthMode == .localApp,
           let label = detectedLocal?.accountLabel,
           accountEmail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            accountEmail = label
        }
    }

    private func applyPreset(_ preset: ProviderPreset) {
        let newOrigin = TrackedAccount.endpointOrigin(for: preset.endpointURL)
        if keyBoundOrigin != newOrigin {
            // Clear credential and mask toggle when switching to a different provider/origin (A01).
            apiKey = ""
            showAPIKey = false
            keyBoundOrigin = newOrigin
        }
        let trimmedName = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedName.isEmpty || trimmedName == lastAutoDisplayName {
            displayName = preset.name
        }
        lastAutoDisplayName = preset.name
        method = preset.method
        endpointURL = preset.endpointURL
        authHeaderName = preset.authHeaderName
        authHeaderPrefix = preset.authHeaderPrefix
        extraHeaders = preset.extraHeaders
        requestBody = preset.requestBody ?? ""
        remainingPathsText = preset.remainingPaths.joined(separator: ", ")
        totalPathsText = preset.totalPaths.joined(separator: ", ")
        usedPathsText = preset.usedPaths.joined(separator: ", ")
        currencyPathsText = preset.currencyPaths.joined(separator: ", ")
        defaultCurrency = preset.defaultCurrency
        showAdvancedConfig = ["custom-json", "oneapi-proxy"].contains(preset.id)
        invalidateLiveTest()
    }

    private func submitPastedOAuthCode() {
        let trimmed = pastedCodeText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            pastedCodeContinuation?.yield(trimmed)
        }
    }

    private func reparseTestResultLocally(path: String, value: Double) {
        guard var updated = testResult else { return }
        updated.snapshot.remaining = value
        updated.snapshot.matchedRemainingPath = path
        updated.snapshot.errorMessage = nil
        let lowParsed = BalanceFormatter.parseThresholdInput(lowBalanceThresholdText)
        let lowThreshold = lowParsed.valid ? lowParsed.value : nil
        if value <= 0 {
            updated.snapshot.status = .depleted
        } else if let lowThreshold, value <= lowThreshold {
            updated.snapshot.status = .lowBalance
        } else {
            updated.snapshot.status = .ok
        }
        testResult = updated
    }

    private func startBrowserSignIn() {
        cancelActiveSignIn()
        loginErrorMessage = nil

        if store.isDemoMode {
            // Stay 100% offline in Demo Mode: simulate OAuth completion without launching a browser.
            let provider = subscriptionProvider
            tokenBundle = SubscriptionTokenBundle(
                accessToken: "demo-oauth-\(provider.rawValue)",
                accountLabel: "demo@creditbar.local"
            )
            didAuthenticateFreshOAuth = true
            markDraftDirtyIfInteractive()
            if accountEmail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                accountEmail = "demo@creditbar.local"
            }
            if displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                displayName = provider.displayName
            }
            runLiveTest()
            return
        }

        isSigningIn = true
        pastedCodeText = ""
        activeLoginPrompt = nil
        copiedDeviceCode = false

        let provider = subscriptionProvider
        store.isAddProviderSigningIn = true
        store.activeSignInProviderName = provider.displayName

        let (stream, continuation) = AsyncStream<String>.makeStream()
        pastedCodeContinuation = continuation

        loginTask = Task {
            let client = SubscriptionOAuthClient()
            do {
                let result = try await client.signIn(
                    provider: provider,
                    onPrompt: { prompt in
                        await MainActor.run {
                            self.activeLoginPrompt = prompt
                            switch prompt {
                            case .browser(let url, _, _):
                                NSWorkspace.shared.open(url)
                            case .deviceCode(let userCode, let verifyURL):
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(userCode, forType: .string)
                                self.copiedDeviceCode = true
                                DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
                                    self.copiedDeviceCode = false
                                }
                                NSWorkspace.shared.open(verifyURL)
                            }
                        }
                    },
                    pastedCodes: stream
                )
                await MainActor.run {
                    self.tokenBundle = result.tokenBundle
                    self.didAuthenticateFreshOAuth = true
                    if self.accountEmail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        self.accountEmail = result.tokenBundle.accountLabel ?? ""
                    }
                    if self.displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        self.displayName = provider.displayName
                    }
                    self.isSigningIn = false
                    self.activeLoginPrompt = nil
                    self.store.isAddProviderSigningIn = false
                    self.store.activeSignInProviderName = nil
                    if !WindowLauncher.focusAddProviderIfOpen() {
                        NSRunningApplication.current.activate(options: [.activateAllWindows])
                        NSApplication.shared.activate(ignoringOtherApps: true)
                    }
                    self.runLiveTest()
                }
            } catch is CancellationError {
                await MainActor.run {
                    self.isSigningIn = false
                    self.activeLoginPrompt = nil
                    self.store.isAddProviderSigningIn = false
                    self.store.activeSignInProviderName = nil
                }
            } catch {
                await MainActor.run {
                    self.isSigningIn = false
                    self.activeLoginPrompt = nil
                    self.store.isAddProviderSigningIn = false
                    self.store.activeSignInProviderName = nil
                    self.loginErrorMessage = error.localizedDescription
                    _ = WindowLauncher.focusAddProviderIfOpen()
                }
            }
        }
    }

    private func cancelActiveSignIn() {
        loginTask?.cancel()
        loginTask = nil
        pastedCodeContinuation?.finish()
        pastedCodeContinuation = nil
        isSigningIn = false
        activeLoginPrompt = nil
        store.isAddProviderSigningIn = false
        store.activeSignInProviderName = nil
    }

    private func splitPaths(_ text: String) -> [String] {
        text
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private func resolvedSecretToSave() -> String {
        if accountKind == .subscription {
            switch subscriptionAuthMode {
            case .oauth:
                return tokenBundle?.encodedString() ?? ""
            case .localApp:
                return detectedLocal?.tokenBundle.encodedString() ?? ""
            case .manualToken:
                let trimmed = manualTokenText.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { return "" }
                if let bundle = SubscriptionTokenBundle.decode(from: trimmed) {
                    return bundle.encodedString()
                }
                return trimmed
            }
        }
        return apiKey
    }

    private func buildDraftAccount() -> TrackedAccount {
        if accountKind == .subscription {
            let parsedThreshold = BalanceFormatter.parseThresholdInput(lowQuotaThresholdText)
            let threshold: Double? = parsedThreshold.valid
                ? parsedThreshold.value.map { min(max($0.rounded(), 1), 99) }
                : (existingAccount?.lowBalanceThreshold ?? 15.0)
            let trimmedEmail = accountEmail.trimmingCharacters(in: .whitespacesAndNewlines)
            return TrackedAccount.subscription(
                id: existingAccount?.id ?? UUID(),
                provider: subscriptionProvider,
                displayName: displayName.trimmingCharacters(in: .whitespacesAndNewlines),
                authMode: subscriptionAuthMode,
                accountEmail: trimmedEmail.isEmpty ? nil : trimmedEmail,
                isEnabled: existingAccount?.isEnabled ?? true,
                isPinnedToMenuBar: isPinnedToMenuBar,
                lowQuotaThresholdPercent: threshold,
                hiddenQuotaWindowIDs: existingAccount?.hiddenQuotaWindowIDs ?? [],
                showExtraSpend: existingAccount?.showExtraSpend ?? true,
                sortOrder: existingAccount?.sortOrder ?? store.accounts.count,
                createdAt: existingAccount?.createdAt ?? Date()
            )
        }

        let preset = currentPreset
        let parsedLow = BalanceFormatter.parseThresholdInput(lowBalanceThresholdText)
        let threshold: Double? = parsedLow.valid ? parsedLow.value : existingAccount?.lowBalanceThreshold
        let parsedRef = BalanceFormatter.parseThresholdInput(referenceBudgetText)
        let referenceBudget: Double? = parsedRef.valid
            ? parsedRef.value.flatMap { $0 > 0 ? $0 : nil }
            : existingAccount?.referenceBudget
        return TrackedAccount(
            id: existingAccount?.id ?? UUID(),
            displayName: displayName.trimmingCharacters(in: .whitespacesAndNewlines),
            presetID: selectedPresetID,
            category: existingAccount?.category ?? preset?.category ?? "Custom",
            iconName: existingAccount?.iconName ?? preset?.iconName,
            iconSymbol: existingAccount?.iconSymbol ?? preset?.iconSymbol ?? "creditcard",
            accentHex: existingAccount?.accentHex ?? preset?.accentHex ?? "#10B981",
            kind: .apiCredit,
            method: method,
            endpointURL: endpointURL.trimmingCharacters(in: .whitespacesAndNewlines),
            authHeaderName: authHeaderName.trimmingCharacters(in: .whitespacesAndNewlines),
            authHeaderPrefix: authHeaderPrefix,
            extraHeaders: extraHeaders,
            requestBody: requestBody.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : requestBody,
            remainingPaths: splitPaths(remainingPathsText),
            totalPaths: splitPaths(totalPathsText),
            usedPaths: splitPaths(usedPathsText),
            currencyPaths: splitPaths(currencyPathsText),
            defaultCurrency: defaultCurrency.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(),
            isEnabled: existingAccount?.isEnabled ?? true,
            isPinnedToMenuBar: isPinnedToMenuBar,
            lowBalanceThreshold: threshold,
            referenceBudget: referenceBudget,
            hiddenQuotaWindowIDs: existingAccount?.hiddenQuotaWindowIDs ?? [],
            showExtraSpend: existingAccount?.showExtraSpend ?? true,
            showBurnRate: existingAccount?.showBurnRate ?? true,
            sortOrder: existingAccount?.sortOrder ?? store.accounts.count,
            createdAt: existingAccount?.createdAt ?? Date()
        )
    }

    private func runLiveTest() {
        liveTestTask?.cancel()
        testRequestRevision += 1
        let expectedRevision = testRequestRevision
        isTesting = true
        let draft = buildDraftAccount()
        let key = resolvedSecretToSave()
        let authenticatedFreshlyBeforeTest = didAuthenticateFreshOAuth
        liveTestTask = Task {
            defer {
                if expectedRevision == testRequestRevision {
                    isTesting = false
                    liveTestTask = nil
                }
            }
            let result = await store.testConnection(account: draft, apiKey: key)
            guard !Task.isCancelled, expectedRevision == testRequestRevision else {
                return
            }
            testResult = result
            // Only pick up a Keychain-rotated token when testing the existing stored OAuth session;
            // NEVER overwrite a freshly authenticated new OAuth session (A03)!
            if !authenticatedFreshlyBeforeTest,
               !didAuthenticateFreshOAuth,
               let existing = existingAccount,
               accountKind == .subscription,
               existing.subscriptionAuthMode == .oauth,
               subscriptionAuthMode == .oauth,
               let latestStored = SubscriptionTokenBundle.decode(from: store.loadAPIKey(for: existing.id)) {
                tokenBundle = latestStored
            }
            if accountKind == .apiCredit,
               !result.snapshot.isError {
                let detected = result.snapshot.currency.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
                if !detected.isEmpty && detected != defaultCurrency.uppercased() {
                    defaultCurrency = detected
                }
            }
        }
    }
}

/// Full-width, overflow-proof macOS segmented control whose segments always divide
/// the container evenly and never clip past card boundaries.
private struct EqualWidthSegmentedControl<Selection: Hashable>: View {
    @Binding var selection: Selection
    let items: [(value: Selection, title: String, subtitle: String?)]
    var compact: Bool = false

    var body: some View {
        HStack(spacing: 3) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                let isSelected = selection == item.value
                Button {
                    withAnimation(.easeInOut(duration: 0.14)) {
                        selection = item.value
                    }
                } label: {
                    VStack(spacing: 1) {
                        Text(item.title)
                            .font(.system(size: compact ? 12 : 12.5, weight: isSelected ? .semibold : .medium))
                            .foregroundStyle(isSelected ? .primary : .secondary)
                            .lineLimit(1)
                        if let subtitle = item.subtitle {
                            Text(subtitle)
                                .font(.system(size: 10))
                                .foregroundStyle(isSelected ? .secondary : .tertiary)
                                .lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, compact ? 5.5 : 7)
                    .padding(.horizontal, 8)
                    .background(
                        RoundedRectangle(cornerRadius: compact ? 6 : 7, style: .continuous)
                            .fill(isSelected ? Color(nsColor: .controlBackgroundColor) : Color.clear)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: compact ? 6 : 7, style: .continuous)
                            .strokeBorder(
                                isSelected ? CreditBarTheme.cardBorder : Color.clear,
                                lineWidth: 1
                            )
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(
            RoundedRectangle(cornerRadius: compact ? 8 : 9, style: .continuous)
                .fill(Color.primary.opacity(0.055))
        )
        .overlay(
            RoundedRectangle(cornerRadius: compact ? 8 : 9, style: .continuous)
                .strokeBorder(CreditBarTheme.cardBorder, lineWidth: 1)
        )
    }
}
