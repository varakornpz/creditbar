import SwiftUI
import CreditBarCore

struct SettingsView: View {
    @Environment(CreditBarStore.self) private var store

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

            Section("Refresh & alerts") {
                Picker("Auto-refresh interval", selection: Binding(
                    get: { store.preferences.refreshIntervalMinutes },
                    set: { newValue in store.updatePreferences { $0.refreshIntervalMinutes = newValue } }
                )) {
                    Text("Every 5 minutes").tag(5)
                    Text("Every 15 minutes").tag(15)
                    Text("Every 30 minutes").tag(30)
                    Text("Every 60 minutes").tag(60)
                }

                Toggle("Notify when balance drops below threshold", isOn: Binding(
                    get: { store.preferences.notifyOnLowBalance },
                    set: { newValue in store.updatePreferences { $0.notifyOnLowBalance = newValue } }
                ))
            }

            Section("Demo & preview") {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(store.isDemoMode ? "Demo mode is active" : "Isolated demo mode")
                            .font(.body)
                        Text("Test Refresh, JSON Inspector, burn rate, and Desktop Widgets offline without touching real keys.")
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
                        .buttonStyle(.borderedProminent)
                        .tint(CreditBarTheme.warning)
                    } else {
                        Button("Enter demo") {
                            store.enterDemoMode()
                        }
                    }
                }
            }

            Section("Storage & security") {
                LabeledContent("API keys") {
                    Text("macOS Keychain (com.creditbar.apikeys)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                LabeledContent("Shared snapshot file") {
                    Text(store.storageLocationPath)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 480, height: 410)
    }
}
