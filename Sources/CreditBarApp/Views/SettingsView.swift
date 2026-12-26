import AppKit
import SwiftUI
import CreditBarCore

struct SettingsView: View {
    @Environment(CreditBarStore.self) private var store
    @Environment(\.openWindow) private var openWindow
    @State private var copiedPath = false

    var body: some View {
        Form {
            Section("Menu Bar") {
                Picker("Display mode", selection: Binding(
                    get: { store.preferences.menuBarDisplayMode },
                    set: { newValue in store.updatePreferences { $0.menuBarDisplayMode = newValue } }
                )) {
                    ForEach(MenuBarDisplayMode.allCases) { mode in
                        Text(mode.label).tag(mode)
                    }
                }
            }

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
                                    WindowLauncher.openDashboard(using: openWindow)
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
        .frame(width: 520, height: 642)
        .onAppear {
            store.scanLocalSubscriptions()
        }
    }
}
