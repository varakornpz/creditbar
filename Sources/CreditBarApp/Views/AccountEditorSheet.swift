import SwiftUI
import CreditBarCore

struct AccountEditorSheet: View {
    @Environment(CreditBarStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    let existingAccount: TrackedAccount?
    let initialPresetID: String?

    @State private var selectedPresetID: String = "openuncensored"
    @State private var displayName: String = ""
    @State private var apiKey: String = ""
    @State private var showAPIKey: Bool = false

    @State private var method: HTTPMethod = .get
    @State private var endpointURL: String = ""
    @State private var authHeaderName: String = "Authorization"
    @State private var authHeaderPrefix: String = "Bearer "
    @State private var requestBody: String = ""
    @State private var remainingPathsText: String = ""
    @State private var totalPathsText: String = ""
    @State private var usedPathsText: String = ""
    @State private var currencyPathsText: String = ""
    @State private var defaultCurrency: String = "USD"
    @State private var lowBalanceThresholdText: String = "2.00"
    @State private var referenceBudgetText: String = ""
    @State private var isPinnedToMenuBar: Bool = false

    @State private var showAdvancedConfig: Bool = false
    @State private var isTesting: Bool = false
    @State private var testResult: ConnectionTestResult?

    init(existingAccount: TrackedAccount?, initialPresetID: String? = nil) {
        self.existingAccount = existingAccount
        self.initialPresetID = initialPresetID
    }

    var body: some View {
        VStack(spacing: 0) {
            sheetHeader
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if existingAccount == nil {
                        presetPickerSection
                    }
                    identityAndSecretSection
                    advancedEndpointSection
                    liveTesterSection
                }
                .padding(20)
            }
            Divider()
            sheetFooter
        }
        .frame(width: 620, height: 660)
        .onAppear(perform: populateInitialValues)
    }

    private var sheetHeader: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(existingAccount == nil ? "Add provider" : "Edit provider")
                    .font(.headline)
                Text(
                    store.isDemoMode
                        ? "Demo mode — offline simulated responses; real Keychain and accounts are untouched."
                        : "API keys are saved locally in macOS Keychain and never written to JSON."
                )
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Cancel") { dismiss() }
                .keyboardShortcut(.cancelAction)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    private var presetPickerSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Provider preset")
                .font(.subheadline.weight(.semibold))

            HStack(spacing: 10) {
                ProviderMarkView(
                    presetID: selectedPresetID,
                    iconName: currentPreset?.iconName,
                    fallbackSymbol: currentPreset?.iconSymbol ?? "curlybraces",
                    size: 18,
                    inset: 0.04,
                    tint: CreditBarTheme.iconInk
                )
                .frame(width: 24, height: 24)

                Picker("Preset", selection: $selectedPresetID) {
                    ForEach(store.allPresets) { preset in
                        Text("\(preset.name) — \(preset.category)")
                            .tag(preset.id)
                    }
                }
                .labelsHidden()
                .onChange(of: selectedPresetID) { _, newValue in
                    if let preset = store.allPresets.first(where: { $0.id == newValue }) {
                        applyPreset(preset)
                    }
                }
            }

            if let note = currentPreset?.notes {
                Text(note)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var identityAndSecretSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Credentials & alerts")
                .font(.subheadline.weight(.semibold))

            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                GridRow {
                    Text("Display name")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(width: 110, alignment: .trailing)
                    TextField("e.g. OpenUncensored Personal", text: $displayName)
                        .textFieldStyle(.roundedBorder)
                }

                GridRow {
                    Text("API key")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(width: 110, alignment: .trailing)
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
                    }
                }

                GridRow {
                    Text("Low alert")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(width: 110, alignment: .trailing)
                    HStack(spacing: 10) {
                        TextField("2.00", text: $lowBalanceThresholdText)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 82)
                            .monospacedDigit()
                        Text(defaultCurrency)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Toggle("Pin to Menu Bar", isOn: $isPinnedToMenuBar)
                            .toggleStyle(.checkbox)
                    }
                }

                GridRow {
                    Text("Ref. budget")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(width: 110, alignment: .trailing)
                    HStack(spacing: 10) {
                        TextField("Optional", text: $referenceBudgetText)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 82)
                            .monospacedDigit()
                        Text("Optional gauge target for prepaid wallets")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }
        }
        .padding(14)
        .hairlineSurface(cornerRadius: 10)
    }

    private var advancedEndpointSection: some View {
        DisclosureGroup("Endpoint & JSONPath mapping", isExpanded: $showAdvancedConfig) {
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                GridRow {
                    Text("Endpoint URL")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(width: 110, alignment: .trailing)
                    HStack(spacing: 8) {
                        Picker("", selection: $method) {
                            ForEach(HTTPMethod.allCases) { m in
                                Text(m.rawValue).tag(m)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 78)

                        TextField("https://api.example.com/v1/credits", text: $endpointURL)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12, design: .monospaced))
                    }
                }

                GridRow {
                    Text("Auth header")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(width: 110, alignment: .trailing)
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
                            .frame(width: 110)
                    }
                }

                if method == .post {
                    GridRow {
                        Text("POST body")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(width: 110, alignment: .trailing)
                        TextField("{}", text: $requestBody)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12, design: .monospaced))
                    }
                }

                GridRow {
                    Text("Remaining path")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(width: 110, alignment: .trailing)
                    TextField("balance, data.credits (comma-separated fallbacks)", text: $remainingPathsText)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12, design: .monospaced))
                }

                GridRow {
                    Text("Total / Used")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(width: 110, alignment: .trailing)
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
                        .frame(width: 110, alignment: .trailing)
                    HStack(spacing: 8) {
                        TextField("USD", text: $defaultCurrency)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 72)
                        TextField("JSONPath for dynamic currency (optional)", text: $currencyPathsText)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12, design: .monospaced))
                    }
                }
            }
            .padding(.top, 10)
        }
        .font(.subheadline.weight(.semibold))
        .padding(14)
        .hairlineSurface(cornerRadius: 10)
    }

    private var liveTesterSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Live connection & JSON inspector")
                        .font(.subheadline.weight(.semibold))
                    Text("Test your key against the endpoint and click any discovered JSON field to map it.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    runLiveTest()
                } label: {
                    if isTesting {
                        ProgressView().controlSize(.small)
                    } else {
                        Label("Test connection", systemImage: "play.fill")
                    }
                }
                .buttonStyle(.bordered)
                .disabled(isTesting || endpointURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            if let result = testResult {
                HStack(spacing: 8) {
                    StatusDot(status: result.snapshot.status, size: 8)
                    if let remaining = result.snapshot.remaining {
                        Text("Parsed balance: \(BalanceFormatter.format(remaining, currency: result.snapshot.currency))")
                            .font(.callout.weight(.semibold))
                            .monospacedDigit()
                        if let path = result.snapshot.matchedRemainingPath {
                            Text("via \(path)")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        Text(result.snapshot.errorMessage ?? "Could not extract balance")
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
                        .strokeBorder(CreditBarTheme.hairline.opacity(0.75), lineWidth: 0.5)
                )

                if !result.discoveredNumericFields.isEmpty {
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
                    }
                    .frame(maxHeight: 140)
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
        .padding(14)
        .hairlineSurface(cornerRadius: 10)
    }

    private var sheetFooter: some View {
        HStack {
            Spacer()
            Button("Save provider") {
                let account = buildDraftAccount()
                store.upsertAccount(account, apiKey: apiKey)
                dismiss()
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut(.defaultAction)
            .disabled(displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || endpointURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    // MARK: - Helpers

    private var currentPreset: ProviderPreset? {
        store.allPresets.first { $0.id == selectedPresetID }
    }

    private func populateInitialValues() {
        if let account = existingAccount {
            selectedPresetID = account.presetID
            displayName = account.displayName
            apiKey = store.loadAPIKey(for: account.id)
            method = account.method
            endpointURL = account.endpointURL
            authHeaderName = account.authHeaderName
            authHeaderPrefix = account.authHeaderPrefix
            requestBody = account.requestBody ?? ""
            remainingPathsText = account.remainingPaths.joined(separator: ", ")
            totalPathsText = account.totalPaths.joined(separator: ", ")
            usedPathsText = account.usedPaths.joined(separator: ", ")
            currencyPathsText = account.currencyPaths.joined(separator: ", ")
            defaultCurrency = account.defaultCurrency
            lowBalanceThresholdText = account.lowBalanceThreshold.map { String(format: "%.2f", $0) } ?? ""
            referenceBudgetText = account.referenceBudget.map { String(format: "%.2f", $0) } ?? ""
            isPinnedToMenuBar = account.isPinnedToMenuBar
            showAdvancedConfig = true
        } else {
            let targetID = initialPresetID ?? "openuncensored"
            selectedPresetID = store.allPresets.contains(where: { $0.id == targetID })
                ? targetID
                : (store.allPresets.first?.id ?? "custom-json")
            if let preset = currentPreset {
                applyPreset(preset)
            }
        }
    }

    private func applyPreset(_ preset: ProviderPreset) {
        displayName = preset.name
        method = preset.method
        endpointURL = preset.endpointURL
        authHeaderName = preset.authHeaderName
        authHeaderPrefix = preset.authHeaderPrefix
        requestBody = preset.requestBody ?? ""
        remainingPathsText = preset.remainingPaths.joined(separator: ", ")
        totalPathsText = preset.totalPaths.joined(separator: ", ")
        usedPathsText = preset.usedPaths.joined(separator: ", ")
        currencyPathsText = preset.currencyPaths.joined(separator: ", ")
        defaultCurrency = preset.defaultCurrency
        // Expand endpoint editor automatically for customizable presets
        showAdvancedConfig = ["openuncensored", "custom-json", "oneapi-proxy"].contains(preset.id)
        testResult = nil
    }

    private func splitPaths(_ text: String) -> [String] {
        text
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private func buildDraftAccount() -> TrackedAccount {
        let preset = currentPreset
        let threshold = Double(lowBalanceThresholdText.trimmingCharacters(in: .whitespacesAndNewlines))
        let parsedRef = Double(referenceBudgetText.trimmingCharacters(in: .whitespacesAndNewlines))
        let referenceBudget = (parsedRef ?? 0) > 0 ? parsedRef : nil
        return TrackedAccount(
            id: existingAccount?.id ?? UUID(),
            displayName: displayName.trimmingCharacters(in: .whitespacesAndNewlines),
            presetID: selectedPresetID,
            category: existingAccount?.category ?? preset?.category ?? "Custom",
            iconName: existingAccount?.iconName ?? preset?.iconName,
            iconSymbol: existingAccount?.iconSymbol ?? preset?.iconSymbol ?? "creditcard",
            accentHex: existingAccount?.accentHex ?? preset?.accentHex ?? "#10B981",
            method: method,
            endpointURL: endpointURL.trimmingCharacters(in: .whitespacesAndNewlines),
            authHeaderName: authHeaderName.trimmingCharacters(in: .whitespacesAndNewlines),
            authHeaderPrefix: authHeaderPrefix,
            extraHeaders: existingAccount?.extraHeaders ?? preset?.extraHeaders ?? ["Accept": "application/json"],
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
            sortOrder: existingAccount?.sortOrder ?? store.accounts.count,
            createdAt: existingAccount?.createdAt ?? Date()
        )
    }

    private func runLiveTest() {
        isTesting = true
        let draft = buildDraftAccount()
        let key = apiKey
        Task {
            let result = await store.testConnection(account: draft, apiKey: key)
            testResult = result
            isTesting = false
        }
    }
}
