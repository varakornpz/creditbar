import AppKit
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
                if let icon = MenuBarLogo.templateImage {
                    Image(nsImage: icon)
                        .renderingMode(.template)
                } else {
                    Image(systemName: "creditcard")
                }
                if !store.menuBarTitle.isEmpty {
                    Text(store.menuBarTitle)
                        .monospacedDigit()
                }
            }
            .accessibilityLabel("CreditBar")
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

@MainActor
private enum MenuBarLogo {
    static let templateImage: NSImage? = {
        guard let url = Bundle.main.url(forResource: "MenuBarIcon", withExtension: "svg"),
              let raw = NSImage(contentsOf: url) else {
            return nil
        }
        let targetSize = NSSize(width: 21, height: 17)
        let image = NSImage(size: targetSize, flipped: false) { rect in
            raw.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1.0)
            return true
        }
        image.isTemplate = true
        return image
    }()
}
