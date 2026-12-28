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
        /// Guards against re-registering a closing window during SwiftUI state updates triggered by `willClose`.
        private var isClosing: Bool = false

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
            guard let window, !isClosing else { return }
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
            isClosing = false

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
            isClosing = true
            let closingWindow = notification.object as? NSWindow ?? observedWindow
            AppWindowCoordinator.shared.unregister(window: closingWindow, id: windowID)
        }

        @objc private func handleWindowDidBecomeKey(_ notification: Notification) {
            isClosing = false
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
    private(set) var didReceiveDeepLink: Bool = false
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
        if !urls.isEmpty {
            didReceiveDeepLink = true
        }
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
            MenuBarStatusLabel(store: store)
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
        .defaultSize(width: 1040, height: 680)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") {
                    store.selectedSettingsTab = .general
                    WindowLauncher.openSettings(using: openWindow)
                    Task { await store.checkForUpdates(userInitiated: true) }
                }
                .disabled(store.updateState.isBusy)
            }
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

                Button("Overview") {
                    store.dashboardSelection = .overview
                    WindowLauncher.openDashboard(using: openWindow)
                }
                .keyboardShortcut("0", modifiers: .command)

                Divider()

                Button(store.preferences.hideMenuBarValues ? "Show Menu Bar Values" : "Hide Menu Bar Values") {
                    store.updatePreferences { $0.hideMenuBarValues.toggle() }
                }
                .keyboardShortcut("p", modifiers: [.command, .shift])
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
        .defaultSize(width: 620, height: 670)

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
            if store.accounts.isEmpty
                && !appDelegate.didReceiveDeepLink
                && !AppWindowCoordinator.shared.hasActiveAppWindow {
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
        case "updates":
            store.selectedSettingsTab = .general
            WindowLauncher.openSettings(using: openWindow)
            Task { await store.checkForUpdates(userInitiated: true) }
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

/// Single provider block rendered in the macOS top Menu Bar using the M2 Stacked 2-Line Micro layout.
struct MenuBarM2Entry: Equatable {
    enum Content: Equatable {
        /// Two stacked rows with baseline-aligned micro tags and right-aligned tabular values (e.g. `5H 91%` / `7D 85%`).
        case dual(topTag: String, topValue: String, bottomTag: String, bottomValue: String)
        /// Stacked micro label above a single bold tabular value (e.g. `API` / `$14.25` or `5H` / `91%`).
        case single(topLabel: String, bottomValue: String)
    }

    /// Bundled provider SVG mark ID, or `nil` to render CreditBar's own Menu Bar card emblem.
    let markID: String?
    let content: Content

    static func microTag(for window: QuotaWindow) -> String {
        let raw = window.compactTag.uppercased()
        switch raw {
        case "FLASH": return "FL"
        case "SONNET": return "SON"
        case "AGENT": return "AGT"
        case "3P 5H": return "3P"
        case "3P 7D": return "3P7"
        default:
            return raw.count > 4 ? String(raw.prefix(4)) : raw
        }
    }
}

/// Renders the macOS `MenuBarExtra` status label with live system Menu Bar appearance awareness
/// so M11 Soft Pill Chips adapt their frosted dark/light scrim cleanly to the actual macOS Menu Bar
/// even when the user forces Light or Dark mode inside CreditBar's own windows.
private struct MenuBarStatusLabel: View {
    let store: CreditBarStore
    @Environment(\.colorScheme) private var colorScheme
    @State private var systemMenuBarIsDark: Bool = Self.readSystemIsDark()

    private var effectiveMenuBarIsDark: Bool {
        store.preferences.theme == .system ? (colorScheme == .dark) : systemMenuBarIsDark
    }

    private static func readSystemIsDark() -> Bool {
        UserDefaults.standard.string(forKey: "AppleInterfaceStyle")?
            .caseInsensitiveCompare("Dark") == .orderedSame
    }

    var body: some View {
        Group {
            if let rendered = MenuBarItemRenderer.render(
                entries: store.menuBarM2Entries,
                style: store.preferences.menuBarLayoutStyle,
                isDark: effectiveMenuBarIsDark
            ) {
                Image(nsImage: rendered)
                    .renderingMode(rendered.isTemplate ? .template : .original)
            } else if let icon = MenuBarLogo.templateImage {
                Image(nsImage: icon)
                    .renderingMode(.template)
            } else {
                Image(systemName: "creditcard")
            }
        }
        .accessibilityLabel(store.menuBarAccessibilitySummary)
        .onReceive(
            DistributedNotificationCenter.default().publisher(
                for: Notification.Name("AppleInterfaceThemeChangedNotification")
            )
        ) { _ in
            systemMenuBarIsDark = Self.readSystemIsDark()
        }
    }
}

/// Renders one or more `MenuBarM2Entry` items into a Retina-crisp `NSImage` (22pt tall)
/// for macOS `MenuBarExtra` and the live `Settings → Display` preview.
@MainActor
enum MenuBarItemRenderer {
    private static let barHeight: CGFloat = 22.0
    private static let iconSide: CGFloat = 13.5
    private static let brandLogoSize = NSSize(width: 17.5, height: 14.0)
    private static let horizontalInset: CGFloat = 1.5
    private static let iconTextGap: CGFloat = 4.5
    private static let tagValueGap: CGFloat = 3.5
    private static let dividerSidePadding: CGFloat = 6.5

    // M11 Adaptive Scrim Pill metrics
    private static let pillHeight: CGFloat = 19.0
    private static let pillCornerRadius: CGFloat = 5.5
    private static let pillPadX: CGFloat = 6.0
    private static let pillIconSide: CGFloat = 12.5
    private static let pillBrandLogoSize = NSSize(width: 15.0, height: 12.0)
    private static let pillIconGap: CGFloat = 4.5
    private static let pillDualGap: CGFloat = 4.0
    private static let pillInterSpacing: CGFloat = 4.5

    private static let tagFont = NSFont.systemFont(ofSize: 7.5, weight: .semibold)
    private static let primaryValFont = NSFont.monospacedDigitSystemFont(ofSize: 9.5, weight: .semibold)
    private static let secondaryValFont = NSFont.monospacedDigitSystemFont(ofSize: 9.5, weight: .medium)
    private static let singleValFont = NSFont.monospacedDigitSystemFont(ofSize: 10.0, weight: .semibold)
    private static let compactTopFont = NSFont.monospacedDigitSystemFont(ofSize: 10.0, weight: .semibold)
    private static let compactBottomFont = NSFont.monospacedDigitSystemFont(ofSize: 8.5, weight: .medium)
    private static let compactInlineFont = NSFont.monospacedDigitSystemFont(ofSize: 12.0, weight: .medium)
    private static let pillPrimaryFont = NSFont.monospacedDigitSystemFont(ofSize: 11.0, weight: .semibold)
    private static let pillSecondaryFont = NSFont.monospacedDigitSystemFont(ofSize: 10.0, weight: .medium)
    private static let pillSingleFont = NSFont.monospacedDigitSystemFont(ofSize: 11.0, weight: .semibold)

    private static var lastEntries: [MenuBarM2Entry] = []
    private static var lastStyle: MenuBarLayoutStyle = .labeledTwoLine
    private static var lastIsDark: Bool = true
    private static var lastScale: CGFloat = 2.0
    private static var lastImage: NSImage?

    static func render(
        entries: [MenuBarM2Entry],
        style: MenuBarLayoutStyle = .labeledTwoLine,
        isDark: Bool = true
    ) -> NSImage? {
        guard !entries.isEmpty else { return nil }
        let backingScale = max(NSScreen.screens.map(\.backingScaleFactor).max() ?? 2.0, 2.0)
        if entries == lastEntries, style == lastStyle, isDark == lastIsDark, backingScale == lastScale, let cached = lastImage {
            return cached
        }

        // Adaptive dark/light scrim palette for M11 Pill Chips so busy wallpapers never bleed through.
        let pillFillColor = isDark
            ? NSColor(calibratedWhite: 0.07, alpha: 0.78)
            : NSColor(calibratedWhite: 1.0, alpha: 0.80)
        let pillBorderColor = isDark
            ? NSColor(calibratedWhite: 1.0, alpha: 0.16)
            : NSColor(calibratedWhite: 0.0, alpha: 0.14)
        let pillIconTint = isDark
            ? NSColor(calibratedWhite: 1.0, alpha: 0.96)
            : NSColor(calibratedWhite: 0.0, alpha: 0.90)

        let measured = entries.map {
            measureBlock($0, style: style, isDark: isDark, pillIconTint: pillIconTint, scale: backingScale)
        }
        let isPillStyle = (style == .pillChips)
        let separatorUnit: CGFloat = isPillStyle ? pillInterSpacing : (dividerSidePadding * 2 + 1.0)
        let dividersWidth = CGFloat(max(0, measured.count - 1)) * separatorUnit
        let contentWidth = measured.reduce(0) { $0 + $1.totalWidth } + dividersWidth
        let totalWidth = ceil(contentWidth + horizontalInset * 2)

        let drawContent: () -> Void = {
            var x = horizontalInset
            let dualTopBaseline: CGFloat = 9.7
            let dualBottomBaseline: CGFloat = 18.8
            let singleTopBaseline: CGFloat = 8.9
            let singleBottomBaseline: CGFloat = 18.8
            let compactTopBaseline: CGFloat = 9.8
            let compactBottomBaseline: CGFloat = 18.6

            for (index, block) in measured.enumerated() {
                let blockStartX = isPillStyle ? (round(x * backingScale) / backingScale) : x
                if block.isPill {
                    let pillY = round(((barHeight - pillHeight) / 2.0) * backingScale) / backingScale
                    let pillW = round(block.totalWidth * backingScale) / backingScale
                    let pillRect = NSRect(x: blockStartX, y: pillY, width: pillW, height: pillHeight)
                    let pillPath = NSBezierPath(
                        roundedRect: pillRect,
                        xRadius: pillCornerRadius,
                        yRadius: pillCornerRadius
                    )
                    pillFillColor.setFill()
                    pillPath.fill()

                    let strokeRect = pillRect.insetBy(dx: 0.25, dy: 0.25)
                    let strokePath = NSBezierPath(
                        roundedRect: strokeRect,
                        xRadius: pillCornerRadius - 0.25,
                        yRadius: pillCornerRadius - 0.25
                    )
                    strokePath.lineWidth = 0.5
                    pillBorderColor.setStroke()
                    strokePath.stroke()

                    x = blockStartX + pillPadX
                }

                // Draw provider icon (pre-rendered 2x/3x Retina tinted bitmap for M11; template vector otherwise)
                if let icon = block.icon {
                    let iconSize = block.iconSize
                    let iconX = isPillStyle ? (round(x * backingScale) / backingScale) : x
                    let iconY = isPillStyle
                        ? (round(((barHeight - iconSize.height) / 2.0) * backingScale) / backingScale)
                        : ((barHeight - iconSize.height) / 2.0)
                    let iconRect = NSRect(
                        x: iconX,
                        y: iconY,
                        width: iconSize.width,
                        height: iconSize.height
                    )
                    icon.draw(
                        in: iconRect,
                        from: .zero,
                        operation: .sourceOver,
                        fraction: block.isPill ? 1.0 : 0.96,
                        respectFlipped: true,
                        hints: nil
                    )
                    x += iconSize.width + (block.isPill ? pillIconGap : iconTextGap)
                }

                // Draw text block according to chosen Menu Bar layout style
                switch block.textLayout {
                case .dual(let t1, let v1, let t2, let v2, let tagW, let valW):
                    t1.draw(at: NSPoint(x: x, y: dualTopBaseline - tagFont.ascender))
                    t2.draw(at: NSPoint(x: x, y: dualBottomBaseline - tagFont.ascender))
                    let valRightEdge = x + tagW + tagValueGap + valW
                    v1.draw(at: NSPoint(x: valRightEdge - v1.size().width, y: dualTopBaseline - primaryValFont.ascender))
                    v2.draw(at: NSPoint(x: valRightEdge - v2.size().width, y: dualBottomBaseline - secondaryValFont.ascender))
                    x = valRightEdge

                case .single(let top, let bottom, let colW):
                    top.draw(at: NSPoint(x: x, y: singleTopBaseline - tagFont.ascender))
                    bottom.draw(at: NSPoint(x: x, y: singleBottomBaseline - singleValFont.ascender))
                    x += colW

                case .compactDual(let top, let bottom, let colW):
                    let rightEdge = x + colW
                    top.draw(at: NSPoint(x: rightEdge - top.size().width, y: compactTopBaseline - compactTopFont.ascender))
                    bottom.draw(at: NSPoint(x: rightEdge - bottom.size().width, y: compactBottomBaseline - compactBottomFont.ascender))
                    x = rightEdge

                case .compactInline(let value, let colW):
                    let centeredBaseline = (barHeight + compactInlineFont.capHeight) / 2.0
                    value.draw(at: NSPoint(x: x, y: centeredBaseline - compactInlineFont.ascender))
                    x += colW

                case .pillDual(let primary, let secondary, let primaryW, _):
                    let baseline = (barHeight + pillPrimaryFont.capHeight) / 2.0
                    primary.draw(at: NSPoint(x: x, y: baseline - pillPrimaryFont.ascender))
                    secondary.draw(at: NSPoint(x: x + primaryW + pillDualGap, y: baseline - pillSecondaryFont.ascender))
                    x = blockStartX + block.totalWidth

                case .pillSingle(let value, _):
                    let baseline = (barHeight + pillSingleFont.capHeight) / 2.0
                    value.draw(at: NSPoint(x: x, y: baseline - pillSingleFont.ascender))
                    x = blockStartX + block.totalWidth
                }

                if index < measured.count - 1 {
                    if isPillStyle {
                        x += pillInterSpacing
                    } else {
                        x += dividerSidePadding
                        NSColor.black.withAlphaComponent(0.24).setFill()
                        NSRect(x: floor(x), y: 4.5, width: 1.0, height: 13.0).fill()
                        x += 1.0 + dividerSidePadding
                    }
                }
            }
        }

        let composite: NSImage
        if isPillStyle {
            // Render non-template M11 pills directly into an explicit 2x/3x Retina NSBitmapImageRep
            // so SwiftUI MenuBarExtra never downsamples to 1x or blurs detailed vector marks.
            let pixelW = max(Int(ceil(totalWidth * backingScale)), 1)
            let pixelH = max(Int(ceil(barHeight * backingScale)), 1)
            if let bitmap = NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: pixelW,
                pixelsHigh: pixelH,
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: .deviceRGB,
                bytesPerRow: 0,
                bitsPerPixel: 0
            ),
            let baseContext = NSGraphicsContext(bitmapImageRep: bitmap) {
                NSGraphicsContext.saveGraphicsState()
                let cg = baseContext.cgContext
                cg.translateBy(x: 0, y: CGFloat(pixelH))
                cg.scaleBy(x: backingScale, y: -backingScale)
                cg.setAllowsAntialiasing(true)
                cg.setShouldAntialias(true)
                cg.setShouldSmoothFonts(false)
                let flipped = NSGraphicsContext(cgContext: cg, flipped: true)
                NSGraphicsContext.current = flipped
                flipped.shouldAntialias = true
                flipped.imageInterpolation = .high
                drawContent()
                NSGraphicsContext.restoreGraphicsState()

                let pointSize = NSSize(width: totalWidth, height: barHeight)
                bitmap.size = pointSize
                let rendered = NSImage(size: pointSize)
                rendered.addRepresentation(bitmap)
                rendered.isTemplate = false
                composite = rendered
            } else {
                let fallback = NSImage(size: NSSize(width: totalWidth, height: barHeight), flipped: true) { _ in
                    drawContent()
                    return true
                }
                fallback.isTemplate = false
                composite = fallback
            }
        } else {
            let rendered = NSImage(size: NSSize(width: totalWidth, height: barHeight), flipped: true) { _ in
                drawContent()
                return true
            }
            rendered.isTemplate = true
            composite = rendered
        }

        lastEntries = entries
        lastStyle = style
        lastIsDark = isDark
        lastScale = backingScale
        lastImage = composite
        return composite
    }

    /// Tints a fallback `NSImage` (such as `MenuBarLogo`) into an explicit Retina `NSBitmapImageRep`.
    private static func tintedFallbackImage(
        _ source: NSImage,
        color: NSColor,
        size: NSSize,
        scale: CGFloat
    ) -> NSImage {
        let backingScale = max(scale, 2.0)
        let pixelW = max(Int(ceil(size.width * backingScale)), 1)
        let pixelH = max(Int(ceil(size.height * backingScale)), 1)
        guard let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelW,
            pixelsHigh: pixelH,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ),
        let nsContext = NSGraphicsContext(bitmapImageRep: bitmap) else {
            return source
        }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = nsContext
        nsContext.shouldAntialias = true
        nsContext.imageInterpolation = .high
        let pixelRect = NSRect(x: 0, y: 0, width: CGFloat(pixelW), height: CGFloat(pixelH))
        source.draw(in: pixelRect, from: .zero, operation: .sourceOver, fraction: 1.0)
        color.setFill()
        pixelRect.fill(using: .sourceAtop)
        NSGraphicsContext.restoreGraphicsState()

        bitmap.size = size
        let image = NSImage(size: size)
        image.addRepresentation(bitmap)
        image.isTemplate = false
        return image
    }

    private struct MeasuredBlock {
        enum TextLayout {
            case dual(
                t1: NSAttributedString,
                v1: NSAttributedString,
                t2: NSAttributedString,
                v2: NSAttributedString,
                tagW: CGFloat,
                valW: CGFloat
            )
            case single(top: NSAttributedString, bottom: NSAttributedString, colW: CGFloat)
            case compactDual(top: NSAttributedString, bottom: NSAttributedString, colW: CGFloat)
            case compactInline(value: NSAttributedString, colW: CGFloat)
            case pillDual(primary: NSAttributedString, secondary: NSAttributedString, primaryW: CGFloat, secondaryW: CGFloat)
            case pillSingle(value: NSAttributedString, valueW: CGFloat)
        }

        let icon: NSImage?
        let iconSize: NSSize
        let isPill: Bool
        let textLayout: TextLayout
        let totalWidth: CGFloat
    }

    private static func measureBlock(
        _ entry: MenuBarM2Entry,
        style: MenuBarLayoutStyle,
        isDark: Bool,
        pillIconTint: NSColor,
        scale: CGFloat
    ) -> MeasuredBlock {
        let isPill = (style == .pillChips)
        let targetIconSide = isPill ? pillIconSide : iconSide
        let targetBrandSize = isPill ? pillBrandLogoSize : brandLogoSize

        let icon: NSImage?
        let iconSize: NSSize
        if let markID = entry.markID {
            if isPill {
                icon = ProviderMarks.tintedImage(
                    for: markID,
                    side: targetIconSide,
                    inset: 0.04,
                    color: pillIconTint,
                    scale: scale
                ) ?? MenuBarLogo.templateImage.map {
                    tintedFallbackImage($0, color: pillIconTint, size: NSSize(width: targetIconSide, height: targetIconSide), scale: scale)
                }
            } else {
                icon = ProviderMarks.image(for: markID, side: targetIconSide, inset: 0.04) ?? MenuBarLogo.templateImage
            }
            iconSize = NSSize(width: targetIconSide, height: targetIconSide)
        } else {
            if isPill {
                icon = MenuBarLogo.templateImage.map {
                    tintedFallbackImage($0, color: pillIconTint, size: targetBrandSize, scale: scale)
                }
            } else {
                icon = MenuBarLogo.templateImage
            }
            iconSize = targetBrandSize
        }

        let tagAttrs: [NSAttributedString.Key: Any] = [
            .font: tagFont,
            .foregroundColor: NSColor.black.withAlphaComponent(0.56)
        ]
        let primaryValAttrs: [NSAttributedString.Key: Any] = [
            .font: primaryValFont,
            .foregroundColor: NSColor.black
        ]
        let secondaryValAttrs: [NSAttributedString.Key: Any] = [
            .font: secondaryValFont,
            .foregroundColor: NSColor.black.withAlphaComponent(0.80)
        ]
        let singleValAttrs: [NSAttributedString.Key: Any] = [
            .font: singleValFont,
            .foregroundColor: NSColor.black
        ]
        let compactTopAttrs: [NSAttributedString.Key: Any] = [
            .font: compactTopFont,
            .foregroundColor: NSColor.black
        ]
        let compactBottomAttrs: [NSAttributedString.Key: Any] = [
            .font: compactBottomFont,
            .foregroundColor: NSColor.black.withAlphaComponent(0.56)
        ]
        let compactInlineAttrs: [NSAttributedString.Key: Any] = [
            .font: compactInlineFont,
            .foregroundColor: NSColor.black
        ]

        let pillPrimaryColor = isDark
            ? NSColor(calibratedWhite: 1.0, alpha: 0.98)
            : NSColor(calibratedWhite: 0.0, alpha: 0.94)
        let pillSecondaryColor = isDark
            ? NSColor(calibratedWhite: 1.0, alpha: 0.74)
            : NSColor(calibratedWhite: 0.0, alpha: 0.64)

        let pillPrimaryAttrs: [NSAttributedString.Key: Any] = [
            .font: pillPrimaryFont,
            .foregroundColor: pillPrimaryColor
        ]
        let pillSecondaryAttrs: [NSAttributedString.Key: Any] = [
            .font: pillSecondaryFont,
            .foregroundColor: pillSecondaryColor
        ]
        let pillSingleAttrs: [NSAttributedString.Key: Any] = [
            .font: pillSingleFont,
            .foregroundColor: pillPrimaryColor
        ]

        let iconPrefix = icon != nil ? (iconSize.width + (isPill ? pillIconGap : iconTextGap)) : 0

        switch (style, entry.content) {
        case (.labeledTwoLine, .dual(let topTag, let topValue, let bottomTag, let bottomValue)):
            let t1 = NSAttributedString(string: topTag, attributes: tagAttrs)
            let t2 = NSAttributedString(string: bottomTag, attributes: tagAttrs)
            let v1 = NSAttributedString(string: topValue, attributes: primaryValAttrs)
            let v2 = NSAttributedString(string: bottomValue, attributes: secondaryValAttrs)
            let tagW = ceil(max(t1.size().width, t2.size().width))
            let valW = ceil(max(v1.size().width, v2.size().width))
            return MeasuredBlock(
                icon: icon,
                iconSize: iconSize,
                isPill: false,
                textLayout: .dual(t1: t1, v1: v1, t2: t2, v2: v2, tagW: tagW, valW: valW),
                totalWidth: iconPrefix + tagW + tagValueGap + valW
            )

        case (.labeledTwoLine, .single(let topLabel, let bottomValue)):
            let top = NSAttributedString(string: topLabel, attributes: tagAttrs)
            let bottom = NSAttributedString(string: bottomValue, attributes: singleValAttrs)
            let colW = ceil(max(top.size().width, bottom.size().width))
            return MeasuredBlock(
                icon: icon,
                iconSize: iconSize,
                isPill: false,
                textLayout: .single(top: top, bottom: bottom, colW: colW),
                totalWidth: iconPrefix + colW
            )

        case (.compactTwoLine, .dual(_, let topValue, _, let bottomValue)):
            let top = NSAttributedString(string: topValue, attributes: compactTopAttrs)
            let bottom = NSAttributedString(string: bottomValue, attributes: compactBottomAttrs)
            let colW = ceil(max(top.size().width, bottom.size().width))
            return MeasuredBlock(
                icon: icon,
                iconSize: iconSize,
                isPill: false,
                textLayout: .compactDual(top: top, bottom: bottom, colW: colW),
                totalWidth: iconPrefix + colW
            )

        case (.compactTwoLine, .single(_, let bottomValue)):
            let value = NSAttributedString(string: bottomValue, attributes: compactInlineAttrs)
            let colW = ceil(value.size().width)
            return MeasuredBlock(
                icon: icon,
                iconSize: iconSize,
                isPill: false,
                textLayout: .compactInline(value: value, colW: colW),
                totalWidth: iconPrefix + colW
            )

        case (.pillChips, .dual(_, let topValue, _, let bottomValue)):
            let primary = NSAttributedString(string: topValue, attributes: pillPrimaryAttrs)
            let secondary = NSAttributedString(string: bottomValue, attributes: pillSecondaryAttrs)
            let primaryW = ceil(primary.size().width)
            let secondaryW = ceil(secondary.size().width)
            let contentW = iconPrefix + primaryW + pillDualGap + secondaryW
            return MeasuredBlock(
                icon: icon,
                iconSize: iconSize,
                isPill: true,
                textLayout: .pillDual(primary: primary, secondary: secondary, primaryW: primaryW, secondaryW: secondaryW),
                totalWidth: pillPadX + contentW + pillPadX
            )

        case (.pillChips, .single(_, let bottomValue)):
            let value = NSAttributedString(string: bottomValue, attributes: pillSingleAttrs)
            let valueW = ceil(value.size().width)
            let contentW = iconPrefix + valueW
            return MeasuredBlock(
                icon: icon,
                iconSize: iconSize,
                isPill: true,
                textLayout: .pillSingle(value: value, valueW: valueW),
                totalWidth: pillPadX + contentW + pillPadX
            )
        }
    }
}
