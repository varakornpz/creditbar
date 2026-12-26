import AppKit
import SwiftUI
import CreditBarCore

enum CreditBarWindowID {
    static let dashboard = "dashboard"
    static let settings = "settings"
}

@MainActor
enum WindowLauncher {
    static func openDashboard(using openWindow: OpenWindowAction) {
        openWindow(id: CreditBarWindowID.dashboard)
        activateAppAndFocusWindow(
            identifierPrefix: CreditBarWindowID.dashboard,
            fallbackTitle: "CreditBar"
        )
    }

    static func openSettings(using openWindow: OpenWindowAction) {
        openWindow(id: CreditBarWindowID.settings)
        activateAppAndFocusWindow(
            identifierPrefix: CreditBarWindowID.settings,
            fallbackTitle: "CreditBar Settings"
        )
    }

    private static func activateAppAndFocusWindow(identifierPrefix prefix: String, fallbackTitle: String) {
        NSApplication.shared.activate(ignoringOtherApps: true)
        DispatchQueue.main.async {
            NSApplication.shared.activate(ignoringOtherApps: true)
            if let window = NSApplication.shared.windows.first(where: {
                ($0.identifier?.rawValue.contains(prefix) ?? false) || $0.title == fallbackTitle
            }) {
                window.makeKeyAndOrderFront(nil)
                window.orderFrontRegardless()
            }
        }
    }
}

@MainActor
final class CreditBarAppDelegate: NSObject, NSApplicationDelegate {
    private var pendingURLs: [URL] = []
    var onOpenDeepLink: ((URL) -> Void)? {
        didSet {
            guard let handler = onOpenDeepLink, !pendingURLs.isEmpty else { return }
            let queued = pendingURLs
            pendingURLs.removeAll()
            for url in queued {
                handler(url)
            }
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        if let handler = onOpenDeepLink {
            for url in urls {
                handler(url)
            }
        } else {
            pendingURLs.append(contentsOf: urls)
        }
    }
}

@main
struct CreditBarApp: App {
    @NSApplicationDelegateAdaptor(CreditBarAppDelegate.self) private var appDelegate
    @Environment(\.openWindow) private var openWindow
    @State private var store = CreditBarStore()

    var body: some Scene {
        MenuBarExtra {
            MenuBarPopoverView()
                .environment(store)
                .onAppear {
                    wireDeepLinkHandler()
                }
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

        Window("CreditBar", id: CreditBarWindowID.dashboard) {
            DashboardWindowView()
                .environment(store)
                .onAppear {
                    wireDeepLinkHandler()
                }
                .onOpenURL { url in
                    handleDeepLink(url)
                }
        }
        .defaultSize(width: 1080, height: 680)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Add Provider…") {
                    store.requestAddAccount()
                    WindowLauncher.openDashboard(using: openWindow)
                }
                .keyboardShortcut("n", modifiers: .command)
            }
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") {
                    WindowLauncher.openSettings(using: openWindow)
                }
                .keyboardShortcut(",", modifiers: .command)
            }
        }

        Window("CreditBar Settings", id: CreditBarWindowID.settings) {
            SettingsView()
                .environment(store)
        }
        .windowResizability(.contentSize)
        .defaultSize(width: 520, height: 500)
    }

    private func wireDeepLinkHandler() {
        appDelegate.onOpenDeepLink = { [self] url in
            handleDeepLink(url)
        }
    }

    private func handleDeepLink(_ url: URL) {
        guard url.scheme?.lowercased() == "creditbar" else { return }
        let host = (url.host ?? "").lowercased()
        let pathParts = url.pathComponents.filter { $0 != "/" }

        switch host {
        case "settings":
            WindowLauncher.openSettings(using: openWindow)
        case "add":
            store.requestAddAccount()
            WindowLauncher.openDashboard(using: openWindow)
        case "account":
            if let rawID = pathParts.first, let uuid = UUID(uuidString: rawID) {
                store.selectAccountFromDeepLink(id: uuid)
            }
            WindowLauncher.openDashboard(using: openWindow)
        default:
            WindowLauncher.openDashboard(using: openWindow)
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
