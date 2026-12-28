import AppKit
import SwiftUI
import CreditBarCore

enum CreditBarWindowID {
    static let dashboard = "dashboard"
    static let settings = "settings"
    static let addProvider = "add-provider"
}

/// Tracks CreditBar's real app windows (Dashboard, Add/Edit Provider, Settings) independently of
/// MenuBarExtra system windows so CreditBar automatically appears in the Dock and ⌘Tab while any
/// real window is open, then hides quietly back into the Menu Bar once all windows close.
@MainActor
final class AppWindowCoordinator {
    static let shared = AppWindowCoordinator()

    private final class WeakWindowBox {
        weak var window: NSWindow?
        init(_ window: NSWindow) { self.window = window }
    }

    private var trackedWindows: [String: WeakWindowBox] = [:]
    private var openWindowIDs: Set<String> = []
    private var accessoryRevertWorkItem: DispatchWorkItem?

    private(set) var alwaysShowDockIcon: Bool = false
    var onAddProviderPresenceChanged: ((Bool) -> Void)?

    private init() {}

    var hasActiveAppWindow: Bool {
        pruneDeallocatedWindows()
        return !openWindowIDs.isEmpty
    }

    var isAddProviderOpen: Bool {
        pruneDeallocatedWindows()
        return openWindowIDs.contains(CreditBarWindowID.addProvider)
    }

    func window(for id: String) -> NSWindow? {
        pruneDeallocatedWindows()
        return trackedWindows[id]?.window
    }

    func register(window: NSWindow, id: String, isFloating: Bool = false) {
        accessoryRevertWorkItem?.cancel()
        accessoryRevertWorkItem = nil

        trackedWindows[id] = WeakWindowBox(window)
        let inserted = openWindowIDs.insert(id).inserted
        window.level = isFloating ? .floating : .normal

        if id == CreditBarWindowID.addProvider && inserted {
            onAddProviderPresenceChanged?(true)
        }
        syncActivationPolicy(immediate: true)
    }

    func unregister(window: NSWindow?, id: String) {
        if let window {
            window.level = .normal
        }
        if let existing = trackedWindows[id]?.window, let closing = window, existing !== closing {
            return
        }
        trackedWindows.removeValue(forKey: id)
        let removed = openWindowIDs.remove(id) != nil

        if id == CreditBarWindowID.addProvider && removed {
            onAddProviderPresenceChanged?(false)
        }
        syncActivationPolicy(immediate: false)
    }

    func setFloating(_ floating: Bool, for id: String) {
        guard let window = trackedWindows[id]?.window else { return }
        window.level = floating ? .floating : .normal
    }

    func updateAlwaysShowDockIcon(_ alwaysShow: Bool) {
        alwaysShowDockIcon = alwaysShow
        syncActivationPolicy(immediate: true)
    }

    /// Promotes the app to `.regular` right before opening or focusing a window so macOS
    /// shows CreditBar in the Dock & ⌘Tab and grants foreground focus reliably.
    func promoteToRegularIfNeeded() {
        accessoryRevertWorkItem?.cancel()
        accessoryRevertWorkItem = nil
        if NSApplication.shared.activationPolicy() != .regular {
            NSApplication.shared.setActivationPolicy(.regular)
            AppDockIcon.apply()
            DispatchQueue.main.async {
                AppDockIcon.apply()
            }
        }
    }

    func syncActivationPolicy(immediate: Bool) {
        pruneDeallocatedWindows()
        let shouldBeRegular = alwaysShowDockIcon || !openWindowIDs.isEmpty

        if shouldBeRegular {
            accessoryRevertWorkItem?.cancel()
            accessoryRevertWorkItem = nil
            if NSApplication.shared.activationPolicy() != .regular {
                let activeWindow = NSApplication.shared.keyWindow ?? NSApplication.shared.mainWindow
                NSApplication.shared.setActivationPolicy(.regular)
                AppDockIcon.apply()
                DispatchQueue.main.async {
                    AppDockIcon.apply()
                    if let activeWindow {
                        NSApplication.shared.activate(ignoringOtherApps: true)
                        activeWindow.makeKeyAndOrderFront(nil)
                        activeWindow.orderFrontRegardless()
                    }
                }
            }
            return
        }

        // Reverting to `.accessory` silently (no `activate` call so we don't steal focus).
        // Use a short coalesce delay on window close to avoid Dock flicker when switching windows.
        accessoryRevertWorkItem?.cancel()
        let applyAccessory = { [weak self] in
            guard let self else { return }
            self.pruneDeallocatedWindows()
            guard !self.alwaysShowDockIcon, self.openWindowIDs.isEmpty else { return }
            if NSApplication.shared.activationPolicy() != .accessory {
                NSApplication.shared.setActivationPolicy(.accessory)
            }
        }

        if immediate {
            applyAccessory()
        } else {
            let work = DispatchWorkItem(block: applyAccessory)
            accessoryRevertWorkItem = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work)
        }
    }

    private func pruneDeallocatedWindows() {
        let staleIDs = trackedWindows.compactMap { key, box -> String? in
            box.window == nil ? key : nil
        }
        for id in staleIDs {
            trackedWindows.removeValue(forKey: id)
            let removed = openWindowIDs.remove(id) != nil
            if id == CreditBarWindowID.addProvider && removed {
                onAddProviderPresenceChanged?(false)
            }
        }
    }
}

/// Bridges a SwiftUI `Window` scene to its underlying `NSWindow` for lifecycle registration and
/// optional floating (`Keep on top`) window level control.
private struct AppWindowBridge: NSViewRepresentable {
    let windowID: String
    var isFloating: Bool = false

    func makeNSView(context: Context) -> BridgeNSView {
        let view = BridgeNSView()
        view.windowID = windowID
        view.isFloating = isFloating
        return view
    }

    func updateNSView(_ nsView: BridgeNSView, context: Context) {
        nsView.windowID = windowID
        nsView.isFloating = isFloating
        nsView.syncWindowState()
    }

    final class BridgeNSView: NSView {
        var windowID: String = ""
        var isFloating: Bool = false

        private weak var observedWindow: NSWindow?

        deinit {
            NotificationCenter.default.removeObserver(self)
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            attachIfNeeded(to: window)
        }

        @MainActor
        func syncWindowState() {
            attachIfNeeded(to: window)
            guard let window else { return }
            window.level = isFloating ? .floating : .normal
            if window.isVisible {
                AppWindowCoordinator.shared.register(window: window, id: windowID, isFloating: isFloating)
            }
        }

        @MainActor
        private func attachIfNeeded(to newWindow: NSWindow?) {
            guard newWindow !== observedWindow else { return }
            if let oldWindow = observedWindow {
                NotificationCenter.default.removeObserver(self, name: NSWindow.willCloseNotification, object: oldWindow)
                NotificationCenter.default.removeObserver(self, name: NSWindow.didBecomeKeyNotification, object: oldWindow)
            }
            observedWindow = newWindow

            guard let newWindow, !windowID.isEmpty else { return }
            AppWindowCoordinator.shared.register(window: newWindow, id: windowID, isFloating: isFloating)

            NotificationCenter.default.addObserver(
                self,
                selector: #selector(handleWindowWillClose(_:)),
                name: NSWindow.willCloseNotification,
                object: newWindow
            )
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(handleWindowDidBecomeKey(_:)),
                name: NSWindow.didBecomeKeyNotification,
                object: newWindow
            )
        }

        @objc private func handleWindowWillClose(_ notification: Notification) {
            let closingWindow = notification.object as? NSWindow ?? observedWindow
            AppWindowCoordinator.shared.unregister(window: closingWindow, id: windowID)
        }

        @objc private func handleWindowDidBecomeKey(_ notification: Notification) {
            guard let keyWindow = notification.object as? NSWindow ?? observedWindow else { return }
            AppWindowCoordinator.shared.register(
                window: keyWindow,
                id: windowID,
                isFloating: isFloating
            )
        }
    }
}

private extension View {
    func trackAppWindow(id: String, isFloating: Bool = false) -> some View {
        background(AppWindowBridge(windowID: id, isFloating: isFloating))
    }
}

@MainActor
enum WindowLauncher {
    static func openDashboard(using openWindow: OpenWindowAction) {
        AppWindowCoordinator.shared.promoteToRegularIfNeeded()
        openWindow(id: CreditBarWindowID.dashboard)
        activateAppAndFocusWindow(
            id: CreditBarWindowID.dashboard,
            fallbackTitles: ["CreditBar"]
        )
    }

    static func openSettings(using openWindow: OpenWindowAction) {
        AppWindowCoordinator.shared.promoteToRegularIfNeeded()
        openWindow(id: CreditBarWindowID.settings)
        activateAppAndFocusWindow(
            id: CreditBarWindowID.settings,
            fallbackTitles: ["CreditBar Settings"]
        )
    }

    static func openAddProvider(using openWindow: OpenWindowAction) {
        AppWindowCoordinator.shared.promoteToRegularIfNeeded()
        openWindow(id: CreditBarWindowID.addProvider)
        activateAppAndFocusWindow(
            id: CreditBarWindowID.addProvider,
            fallbackTitles: ["Add Provider", "Edit Provider"]
        )
    }

    @discardableResult
    static func focusAddProviderIfOpen() -> Bool {
        guard let window = findWindow(
            id: CreditBarWindowID.addProvider,
            fallbackTitles: ["Add Provider", "Edit Provider"]
        ), window.isVisible || window.isMiniaturized || AppWindowCoordinator.shared.isAddProviderOpen else {
            return false
        }
        AppWindowCoordinator.shared.promoteToRegularIfNeeded()
        bringToFront(window)
        DispatchQueue.main.async {
            bringToFront(window)
        }
        return true
    }

    private static func findWindow(id: String, fallbackTitles: [String]) -> NSWindow? {
        if let tracked = AppWindowCoordinator.shared.window(for: id) {
            return tracked
        }
        return NSApplication.shared.windows.first {
            ($0.identifier?.rawValue.contains(id) ?? false) || fallbackTitles.contains($0.title)
        }
    }

    private static func bringToFront(_ window: NSWindow) {
        NSRunningApplication.current.activate(options: [.activateAllWindows])
        NSApplication.shared.activate(ignoringOtherApps: true)
        if window.isMiniaturized {
            window.deminiaturize(nil)
        }
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
    }

    private static func activateAppAndFocusWindow(id: String, fallbackTitles: [String]) {
        NSRunningApplication.current.activate(options: [.activateAllWindows])
        NSApplication.shared.activate(ignoringOtherApps: true)
        DispatchQueue.main.async {
            NSRunningApplication.current.activate(options: [.activateAllWindows])
            NSApplication.shared.activate(ignoringOtherApps: true)
            if let window = findWindow(id: id, fallbackTitles: fallbackTitles) {
                bringToFront(window)
            }
        }
    }
}

@MainActor
final class CreditBarAppDelegate: NSObject, NSApplicationDelegate {
    private var pendingURLs: [URL] = []
    var onReopenApp: (() -> Void)?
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

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppDockIcon.apply()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            onReopenApp?()
        }
        return true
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
            .onAppear {
                wireDeepLinkHandler()
            }
        }
        .menuBarExtraStyle(.window)

        Window("CreditBar", id: CreditBarWindowID.dashboard) {
            DashboardWindowView()
                .environment(store)
                .trackAppWindow(id: CreditBarWindowID.dashboard)
                .onAppear {
                    wireDeepLinkHandler()
                }
        }
        .defaultSize(width: 1140, height: 700)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Add Provider…") {
                    if store.isAddProviderWindowOpen && (store.standaloneEditorAccount == nil || store.isAddProviderSigningIn) {
                        WindowLauncher.focusAddProviderIfOpen()
                    } else {
                        store.prepareStandaloneAdd()
                        WindowLauncher.openAddProvider(using: openWindow)
                    }
                }
                .keyboardShortcut("n", modifiers: .command)
            }
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") {
                    WindowLauncher.openSettings(using: openWindow)
                }
                .keyboardShortcut(",", modifiers: .command)
            }
            CommandGroup(after: .toolbar) {
                Button("Refresh All") {
                    Task { await store.refreshAll() }
                }
                .keyboardShortcut("r", modifiers: .command)
                .disabled(store.isRefreshingAll || !store.hasEnabledAccounts)

                Button(store.showInspector ? "Hide Inspector" : "Show Inspector") {
                    store.showInspector.toggle()
                }
                .keyboardShortcut("i", modifiers: [.command, .option])
            }
        }

        Window("Add Provider", id: CreditBarWindowID.addProvider) {
            AccountEditorSheet(
                existingAccount: store.standaloneEditorAccount,
                draftRequest: store.standaloneDraftRequest,
                isStandaloneWindow: true
            )
            .id(store.standaloneEditorNonce)
            .navigationTitle(store.standaloneEditorAccount == nil ? "Add Provider" : "Edit Provider")
            .environment(store)
            .trackAppWindow(id: CreditBarWindowID.addProvider, isFloating: store.isAddProviderFloating)
            .onAppear {
                wireDeepLinkHandler()
            }
        }
        .windowResizability(.contentSize)
        .defaultSize(width: 620, height: 760)

        Window("CreditBar Settings", id: CreditBarWindowID.settings) {
            SettingsView()
                .environment(store)
                .trackAppWindow(id: CreditBarWindowID.settings)
                .onAppear {
                    wireDeepLinkHandler()
                }
        }
        .defaultSize(width: 560, height: 676)
    }

    private static let initialLaunchDefaultsKey = "creditbar.hasCompletedInitialLaunch"

    private func wireDeepLinkHandler() {
        AppWindowCoordinator.shared.onAddProviderPresenceChanged = { [store] isOpen in
            store.isAddProviderWindowOpen = isOpen
            if !isOpen {
                store.isAddProviderSigningIn = false
                store.isAddProviderFloating = false
                store.activeSignInProviderName = nil
            }
        }
        store.isAddProviderWindowOpen = AppWindowCoordinator.shared.isAddProviderOpen

        appDelegate.onOpenDeepLink = { [self] url in
            handleDeepLink(url)
        }
        appDelegate.onReopenApp = { [self] in
            WindowLauncher.openDashboard(using: openWindow)
        }

        // First launch with 0 configured accounts: open Dashboard once so new users
        // double-clicking CreditBar see an immediate welcome screen instead of an invisible Menu Bar icon.
        if !UserDefaults.standard.bool(forKey: Self.initialLaunchDefaultsKey) {
            UserDefaults.standard.set(true, forKey: Self.initialLaunchDefaultsKey)
            if store.accounts.isEmpty && !AppWindowCoordinator.shared.hasActiveAppWindow {
                DispatchQueue.main.async {
                    WindowLauncher.openDashboard(using: openWindow)
                }
            }
        }
    }

    private func handleDeepLink(_ url: URL) {
        guard url.scheme?.lowercased() == "creditbar" else { return }
        let host = (url.host ?? "").lowercased()
        let pathParts = url.pathComponents.filter { $0 != "/" }

        switch host {
        case "settings":
            if let rawTab = pathParts.first?.lowercased(), let tab = SettingsTab(rawValue: rawTab) {
                store.selectedSettingsTab = tab
            }
            WindowLauncher.openSettings(using: openWindow)
        case "unlock":
            WindowLauncher.openDashboard(using: openWindow)
            Task { await store.unlockKeychainAndRefresh() }
        case "resume-add":
            if !WindowLauncher.focusAddProviderIfOpen() {
                store.prepareStandaloneAdd()
                WindowLauncher.openAddProvider(using: openWindow)
            }
        case "add":
            if store.isAddProviderWindowOpen && (store.standaloneEditorAccount == nil || store.isAddProviderSigningIn) {
                WindowLauncher.focusAddProviderIfOpen()
            } else {
                store.prepareStandaloneAdd()
                WindowLauncher.openAddProvider(using: openWindow)
            }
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
enum AppDockIcon {
    static let image: NSImage? = {
        guard let url = Bundle.main.url(forResource: "AppIcon", withExtension: "icns") else {
            return nil
        }
        return NSImage(contentsOf: url)
    }()

    /// Explicitly binds `AppIcon.icns` onto `NSApp.applicationIconImage` and refreshes the Dock tile.
    /// Needed because `LSUIElement = true` apps transitioning dynamically from `.accessory` to `.regular`
    /// (and Xcode DerivedData launches) can otherwise show macOS's blank generic app icon in the Dock.
    static func apply() {
        guard let image else { return }
        NSApplication.shared.applicationIconImage = image
        NSApplication.shared.dockTile.display()
    }
}

@MainActor
enum MenuBarLogo {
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
