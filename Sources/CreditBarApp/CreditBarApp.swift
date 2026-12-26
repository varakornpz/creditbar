import SwiftUI
import CreditBarCore

@main
struct CreditBarApp: App {
    @State private var store = CreditBarStore()

    var body: some Scene {
        MenuBarExtra {
            MenuBarPopoverView()
                .environment(store)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: store.attentionCount > 0 ? "exclamationmark.circle.fill" : "creditcard.fill")
                if !store.menuBarTitle.isEmpty {
                    Text(store.menuBarTitle)
                        .monospacedDigit()
                }
            }
        }
        .menuBarExtraStyle(.window)

        Window("CreditBar", id: "dashboard") {
            DashboardWindowView()
                .environment(store)
        }
        .defaultSize(width: 980, height: 640)
        .commands {
            CommandGroup(replacing: .newItem) {}
        }

        Settings {
            SettingsView()
                .environment(store)
        }
    }
}
