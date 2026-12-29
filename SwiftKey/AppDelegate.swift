import AppKit
import Carbon.HIToolbox
import Combine
import os
import SwiftKeyCore
import SwiftKeyRuntime
import SwiftKeyLauncher
import SwiftUI

class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, ObservableObject {
    @Published private(set) var showsLauncherIcon = true
    // Static container for initializing new AppDelegate instances
    static var initialContainer: DependencyContainer?

    private let logger = AppLogger.app

    // Dependencies - now properly initialized in constructor
    private(set) var container: DependencyContainer
    private(set) var settings: SettingsStore
    private(set) var menuState: MenuState
    private(set) var configManager: ConfigManager
    private(set) var keyboardManager: KeyboardManager
    private(set) var deepLinkHandler: DeepLinkHandler
    private(set) var dynamicMenuLoader: DynamicMenuLoader

    override init() {
        logger.debug("AppDelegate init called")

        // Use the provided initial container if available, or create a new one
        let container = AppDelegate.initialContainer ?? DependencyContainer()
        self.container = container
        self.settings = container.settingsStore
        self.menuState = container.menuState
        self.configManager = container.configManager
        self.keyboardManager = container.keyboardManager
        self.deepLinkHandler = container.deepLinkHandler
        self.dynamicMenuLoader = container.dynamicMenuLoader

        super.init()

        // Reset the static container to avoid memory leaks
        AppDelegate.initialContainer = nil

        guard !AppPaths.isHostingTests else { return }
        // Start loading the config immediately
        Task {
            logger.notice("Loading initial configuration in AppDelegate.init")
            await configManager.setupAfterDependenciesInjected()
        }
    }

    // Local state
    var overlayWindow: OverlayWindow?
    var notchContext: NotchContext?
    var cornerToastController: CornerToastWindowController?
    var cornerToastState: CornerToastState?
    var lastHideTime: Date?
    var statusItem: NSStatusItem?
    var facelessMenuController: FacelessMenuController?
    var defaultsObserver: AnyCancellable?
    private(set) var launcher: Launcher?
    private var menuSubscription: AnyCancellable?
    private var openSubscription: AnyCancellable?
    /// Shows the panel after the configured delay.
    private let overlayReveal = DelayedReveal()
    /// Tells a second press of the main key apart from a first one.
    private var doubleTap = LeaderDoubleTap()
    // Gallery window management
    private static var activeGalleryWindow: NSWindow?

    var isOverlayVisible: Bool {
        [
            overlayWindow?.isVisible == true,
            notchContext?.presented == true,
            facelessMenuController?.sessionActive == true,
            cornerToastController?.window?.isVisible == true
        ].contains(true)
    }

    func applicationDidFinishLaunching(_: Notification) {
        guard !AppPaths.isHostingTests else { return }
        WorkingApp.shared.start()
        logger.notice("SwiftKey application starting")

        setupLauncher()
        let contentView = OverlayView(state: menuState, schedule: launcher?.menuSchedule)
            .environmentObject(settings)
            .environmentObject(keyboardManager)
        overlayWindow = OverlayWindow.makeWindow(view: contentView)
        overlayWindow?.delegate = self
        overlayWindow?.handleScheduleKey = { [weak self] in self?.handleScheduleKey($0) ?? false }

        setupFacelessMenuController()

        _ = SparkleUpdater.shared


        if settings.needsOnboarding {
            Task {
                await showOnboardingWindow()
            }
        }

        defaultsObserver = settings.settingsChanged
            .sink { [weak self] _ in
                guard let self = self else { return }
                Task {
                    await self.applySettings()
                }
            }

        NotificationCenter.default.addObserver(forName: .hideOverlay, object: nil, queue: nil) { [weak self] _ in
            guard let self = self else { return }
            Task {
                await self.hideWindow()
            }
        }
        NotificationCenter.default
            .addObserver(forName: .presentOverlay, object: nil, queue: nil) { [weak self] notification in
                guard let self = self else { return }
                let loadsDynamicMenu = notification.userInfo?[PresentOverlayKey.loadsDynamicMenu] as? Bool ?? true
                Task {
                    await self.presentOverlay(loadsDynamicMenu: loadsDynamicMenu)
                }
            }

        NotificationCenter.default
            .addObserver(forName: .showAccessibilityHelp, object: nil, queue: nil) { [weak self] _ in
                Task { @MainActor in self?.container.accessibilityWindow.show() }
            }

        NotificationCenter.default
            .addObserver(forName: .presentGalleryWindow, object: nil, queue: nil) { [weak self] notification in
                guard let self = self else { return }
                let snippetId = notification.userInfo?["snippetId"] as? String
                Task { @MainActor in
                    await self.showGalleryWindow(preselectedSnippetId: snippetId)
                }
            }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        logger.notice("Received URL open request with \(urls.count) URLs")

        for url in urls {
            logger.info("Processing URL: \(url.absoluteString)")

            // Start a task to handle the URL
            Task {
                await deepLinkHandler.handle(url: url)
            }
        }
    }

    @MainActor private var menuURL: URL {
        AppPaths.current.configOverride ?? settings.configFileResolvedURL ?? configManager.resolveConfigFileURL()
            ?? URL.documentsDirectory.appendingPathComponent("menu.yaml")
    }

    @MainActor
    private func setupLauncher() {
        LegacyHotkeyMigration.migrate(AppPaths.defaults)
        let launcher = Launcher(menuURL: menuURL, override: AppPaths.current.configOverride)
        self.launcher = launcher
        let gate = container.approvalGate
        gate.microApps = launcher
        let hotkeys = container.hotkeyCenter
        hotkeys.onRecording = { [weak launcher] in launcher?.setRecording($0) }
        doubleTap = LeaderDoubleTap(settings.launchaSettings)
        launcher.useAccessibilityGuide { [weak self] in self?.container.accessibilityWindow.show() }
        let onGranted = container.accessibilityWindow.onGranted
        container.accessibilityWindow.onGranted = { [weak launcher] in
            onGranted?()
            launcher?.refreshAccessibility()
        }
        launcher.start(
            preferences: { [weak self] config in
                guard let self else { return }
                let search = settings.launchaSettings
                config.leader = settings.mainHotkeyValue
                config.showDelay = settings.showMenuDelay
                config.launcha.hotkey = search.hotkey
                config.launcha.calculator = search.calculator
                config.launcha.doubleTap = search.doubleTap
                config.launcha.doubleTapWindow = search.doubleTapWindow
            },
            menuIcon: { [weak self] id in
                guard let uuid = UUID(uuidString: id) else { return nil }
                return self?.menuState.rootMenu.findItem(with: uuid)?.iconImage
            },
            runMenu: { [weak self] path in Task { await self?.runFromLauncha(path) } },
            catalog: { [weak self] in self?.container.microAppDirectory.update($0, folder: $1) },
            approvals: { [store = gate.store] in store.load(); return store.approvals.micro },
            approve: { [store = gate.store] in try store.approveMicro(id: $0, hash: $1) },
            workingApp: { WorkingApp.shared.current },
            prompt: { [weak self] in self.map { AgentPromptSource.text(configURL: $0.menuURL) } ?? "" },
            leader: { [weak self] source, pressed in
                guard let self else { return }
                if pressed { mainKeyPressed(source) }
                else {
                    doubleTap.release(source)
                    if settings.triggerKeyHoldMode && !doubleTap.isHeld { Task { await self.hideWindow() } }
                }
            },
            item: { [weak self] id in
                guard let self, let item = menuState.rootMenu.findItem(with: id) else { return }
                keyboardManager.runItemHotkey(item)
            },
            extended: { [weak self] code in
                guard let self, isOverlayVisible, let key = KeyCodes.extendedNames[code] else { return }
                Task {
                    switch await self.keyboardManager.handleKey(key: key) {
                    case .escape, .actionExecuted(sticky: false): await self.hideWindow()
                    default: break
                    }
                }
            },
            status: { [weak hotkeys] in hotkeys?.update($0, status: $1) },
            changed: { [weak self] config in
                guard let self else { return }
                if showsLauncherIcon != config.showMenuBarIcon {
                    showsLauncherIcon = config.showMenuBarIcon
                    facelessMenuController?.updateStatusItem()
                }
                configManager.launcherConfig = config
            },
            repair: { [weak self] in
                self?.doubleTap.forgetKeys()
                if self?.isOverlayVisible == true { Task { await self?.hideWindow() } }
            })
        keyboardManager.onKeyInput = { [weak self] in self?.doubleTap.sequenceInput() }
        keyboardManager.onLaunch = { [weak launcher] id in Task { await launcher?.record(id) } }
        menuSubscription = menuState.$rootMenu.receive(on: RunLoop.main).sink { [weak self] menu in
            MainActor.assumeIsolated {
                guard let self else { return }
                hotkeys.clearItemProblems()
                self.launcher?.setMenu(MenuItemTree.build(menu).items, keys: HotkeyCenter.orderedKeys(menu),
                                       url: self.menuURL)
            }
        }
        openSubscription = NotificationCenter.default.publisher(for: .openLauncha)
            .receive(on: RunLoop.main).sink { [weak launcher] _ in
                MainActor.assumeIsolated { launcher?.openSearch() }
            }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { launcher?.settings() }
        return true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let launcher else { return .terminateNow }
        launcher.shutdown { sender.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }

    /// The main key went down. The first press opens the menu at once; a second press soon after,
    /// with the menu still at its top level and nothing typed, closes it and opens launcha.
    @MainActor
    private func mainKeyPressed(_ source: LauncherHotkey) {
        let menuOpen = isOverlayVisible
        let press = doubleTap.press(at: ProcessInfo.processInfo.systemUptime, menuOpen: menuOpen,
                                    menuOpenAtRoot: menuOpen && menuState.keyPath.isEmpty, source: source)
        switch press {
        case .ignored:
            return
        case .double:
            Task {
                await hideWindow()
                launcher?.openSearch()
            }
        case .single:
            Task { await toggleSession() }
        }
    }

    /// Runs a menu item chosen in launcha. A group, a dynamic menu or a sticky action shows the menu.
    @MainActor
    private func runFromLauncha(_ path: [String]) async {
        let result = await keyboardManager.runFromLauncha(path: path)
        switch result {
        case .submenuPushed:
            await launcher?.record(LaunchaCandidate.menu(path: path, name: "").id)
            presentOverlay()
        case .actionExecuted(sticky: true):
            presentOverlay()
        default:
            menuState.reset()
        }
    }

    @MainActor
    func applySettings() async {
        launcher?.updatePreferences()
        let launchaSettings = settings.launchaSettings
        doubleTap.isEnabled = launchaSettings.doubleTap
        doubleTap.window = launchaSettings.doubleTapWindow

        if isOverlayVisible {
            logger.debug("Hiding overlay due to settings change")
            NotificationCenter.default.post(name: .hideOverlay, object: nil)
        }

        if settings.facelessMode {
            setupFacelessMenuController()
        } else {
            facelessMenuController?.endSession()
            facelessMenuController = nil
            if let item = statusItem {
                NSStatusBar.system.removeStatusItem(item)
                statusItem = nil
            }
        }
    }

    @objc func statusItemClicked() {
        Task {
            await configManager.refreshIfNeeded()

            await MainActor.run {
                if let controller = facelessMenuController {
                    if controller.sessionActive {
                        controller.endSession()
                    } else {
                        controller.startSession()
                    }
                }
            }
        }
    }

    @MainActor
    func toggleSession() async {
        if isOverlayVisible {
            logger.debug("Overlay is visible, hiding it on repeated trigger")
            await hideWindow()
            return
        }

        await configManager.refreshIfNeeded()

        switch settings.overlayStyle {
        case .faceless:
            facelessMenuController?.startSession()

        case .hud:
            setupNotchContextIfNeeded()
            if notchContext != nil { launcher?.menuVisibilityChanged(true) }
            notchContext?.open(revealAfter: settings.showMenuDelay)

        case .panel:
            if settings.menuStateResetDelay == 0 {
                menuState.reset()
            } else if let lastHide = lastHideTime,
                      Date().timeIntervalSince(lastHide) >= settings.menuStateResetDelay
            {
                menuState.reset()
            }
            presentOverlay(revealAfter: settings.showMenuDelay)
            
        case .cornerToast:
            setupCornerToastIfNeeded()
            if cornerToastController?.window != nil { launcher?.menuVisibilityChanged(true) }
            cornerToastController?.show(revealAfter: settings.showMenuDelay)
        }
    }

    @MainActor
    private func setupNotchContextIfNeeded() {
        if notchContext == nil {
            notchContext = NotchContext(
                headerLeadingView: EmptyView(),
                headerTrailingView: EmptyView(),
                bodyView: AnyView(
                    MinimalHUDView(state: menuState)
                        .environmentObject(settings)
                        .environment(keyboardManager)
                ),
                animated: true,
                settingsStore: settings
            )
        }
    }
    
    @MainActor
    private func setupCornerToastIfNeeded() {
        if cornerToastController == nil {
            // Create a shared toast state
            let toastState = CornerToastState()
            self.cornerToastState = toastState
            
            let toastView = CornerToastView(state: menuState, toastState: toastState)
                .environmentObject(settings)
                .environmentObject(keyboardManager)
            
            cornerToastController = CornerToastWindowController(
                contentView: toastView,
                resetHandler: { [weak toastState] in
                    toastState?.reset()
                }
            )
        }
    }

    @MainActor
    func hideWindow() async {
        if !isOverlayVisible {
            return
        }

        // Check if gallery window is visible - if so, don't hide the overlay
        if let galleryWindow = Self.activeGalleryWindow,
           galleryWindow.isVisible,
           NSApp.keyWindow === galleryWindow
        {
            // Only skip hiding when gallery window is showing and active
            logger.debug("hideWindow: skipping hide because gallery window is active")
            return
        }

        logger.debug("hideWindow: hiding \(self.settings.overlayStyle.rawValue) overlay")
        overlayReveal.cancel()
        doubleTap.reset()

        // Perform style-specific cleanup for every overlay that is showing, not only the current
        // style's: the style may have changed in Settings while an overlay was open.
        let style = settings.overlayStyle
        let panelShown = overlayWindow?.isVisible == true || style == .panel
        let hudShown = notchContext?.presented == true || style == .hud
        let toastShown = cornerToastController?.window?.isVisible == true || style == .cornerToast
        let facelessShown = facelessMenuController?.sessionActive == true || style == .faceless

        launcher?.menuVisibilityChanged(false)
        launcher?.menuSchedule.hide()
        menuState.clearEventSelection()
        overlayWindow?.orderOut(nil)
        if panelShown {
            lastHideTime = Date()
        }
        if hudShown {
            menuState.reset()
            notchContext?.close()
        }
        if facelessShown {
            facelessMenuController?.endSession()
        }
        if toastShown {
            cornerToastController?.hide()
            menuState.reset()
        }
        if NSApp.windows.isEmpty {
            NSApp.hide(nil)
        }
    }

    func windowDidResignKey(_ notification: Notification) {
        // Check if we should suppress overlay hiding when snippets gallery is active
        if let window = notification.object as? NSWindow,
           window === overlayWindow,
           let galleryWindow = Self.activeGalleryWindow,
           galleryWindow.isVisible,
           NSApp.keyWindow === galleryWindow
        {
            // Don't hide the overlay if it's losing focus to the gallery window
            return
        }

        Task {
            await hideWindow()
        }
    }

    @objc func applicationDidResignActive(_: Notification) {
        logger.debug("Application resigned active state")
        // Only hide windows if app is already initialized
        if overlayWindow != nil {
            Task {
                await hideWindow()
            }
        }
    }

    /// Shows the panel. With a delay the panel takes keys at once but appears only after
    /// `revealAfter` seconds, and never when it closes first. `loadsDynamicMenu` false shows a
    /// lone `dynamic://` item as it is instead of running its command.
    @MainActor
    func presentOverlay(revealAfter delay: TimeInterval = 0, loadsDynamicMenu: Bool = true) {
        notchContext?.close()

        // Check if current menu consists of a single dynamic menu item
        if loadsDynamicMenu, menuState.hasSingleDynamicMenuItem,
           let item = menuState.singleDynamicMenuItem
        {
            logger.debug("Detected single dynamic menu item: \(item.title, privacy: .public)")

            Task {
                // Don't show the UI yet - first load the dynamic menu
                let path = await MainActor.run { self.menuState.breadcrumbs }
                if let submenu = await dynamicMenuLoader.loadDynamicMenu(for: item, path: path) {
                    // Update the menu state with the loaded submenu on the main actor
                    await MainActor.run {
                        self.menuState.push(key: SequenceKey.normalize(item.key) ?? item.key, title: item.title,
                                            items: submenu)

                        // Now that the menu is loaded, present the UI
                        self.showOverlayWindow(revealAfter: delay)
                    }
                } else {
                    // Handle failure
                    await MainActor.run {
                        self.logger.error("Failed to load dynamic menu for: \(item.title, privacy: .public)")
                        self.showOverlayWindow(revealAfter: delay)
                    }
                }
            }
            return
        }

        // Regular case - show the window directly
        showOverlayWindow(revealAfter: delay)
    }

    @MainActor
    private func handleScheduleKey(_ event: NSEvent) -> Bool {
        guard let schedule = launcher?.menuSchedule, menuState.menuStack.isEmpty,
              !schedule.eventIDs.isEmpty else { return false }
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if [125, 126].contains(event.keyCode), flags.isEmpty || flags == .command {
            keyboardManager.onKeyInput?()
            menuState.moveSelection(by: event.keyCode == 125 ? 1 : -1, events: schedule.eventIDs,
                                    above: schedule.isAboveMenu, jump: flags == .command)
            return true
        }
        guard let id = menuState.selectedEventID, schedule.eventIDs.contains(id),
              let action = schedule.action(for: event) else {
            menuState.clearEventSelection()
            return false
        }
        if !event.isARepeat {
            if schedule.perform(action, id: id) { Task { await self.hideWindow() } }
            else { menuState.hint = "Event unavailable. Check My Schedule." }
        }
        return true
    }

    /// Shows the overlay window positioned appropriately on screen

    @MainActor
    private func showOverlayWindow(revealAfter delay: TimeInterval = 0) {
        guard let window = overlayWindow, let screen = chosenScreen() else { return }
        launcher?.menuVisibilityChanged(true)
        launcher?.menuSchedule.show()
        let frame = window.frame
        let screenFrame = screen.visibleFrame

        let verticalAdjustment = min(150, max(0, (screenFrame.height - frame.height) / 2))
        let newOrigin = NSPoint(
            x: screenFrame.origin.x + (screenFrame.width - frame.width) / 2,
            y: screenFrame.origin.y + (screenFrame.height - frame.height) / 2 + verticalAdjustment
        )
        window.setFrameOrigin(newOrigin)
        // Key at once, visible only after the delay: fast typing never shows the panel.
        window.alphaValue = delay > 0 ? 0 : 1
        window.makeKeyAndOrderFront(nil)
        overlayReveal.start(after: delay) { [weak window] in
            window?.alphaValue = 1
        }
    }

    @MainActor
    func setupFacelessMenuController() {
        guard settings.facelessMode else { return }

        if statusItem == nil {
            statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            if let button = statusItem?.button {
                button.action = #selector(statusItemClicked)
                button.target = self
            }
        }

        let resetDelay = settings.menuStateResetDelay == 0 ? 2 : settings.menuStateResetDelay

        if facelessMenuController == nil, let statusItem = statusItem {
            facelessMenuController = FacelessMenuController(
                rootMenu: menuState.rootMenu,
                statusItem: statusItem,
                resetDelay: resetDelay
            )
        } else {
            facelessMenuController?.resetDelay = resetDelay
        }

        facelessMenuController?.injectDependencies(container)
    }

    private func chosenScreen() -> NSScreen? {
        let screens = NSScreen.screens
        switch settings.overlayScreenOption {
        case .primary:
            return screens.first
        case .mouse:
            let mouseLocation = NSEvent.mouseLocation
            return screens.first { NSMouseInRect(mouseLocation, $0.frame, false) }
        }
    }
}

extension AppDelegate {
    @MainActor
    func showOnboardingWindow() async {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
                              styleMask: [.titled, .closable],
                              backing: .buffered,
                              defer: false)
        window.center()
        window.title = "Welcome to SwiftKey"
        let onboardingView = OnboardingView(onFinish: { [weak window, self] in
            window?.orderOut(nil)
            Task {
                await self.toggleSession()
            }
        })
        .environmentObject(settings)
        .environmentObject(container.hotkeyCenter)
        window.contentView = NSHostingView(rootView: onboardingView)
        window.makeKeyAndOrderFront(nil)
    }

    @MainActor
    func showGalleryWindow(preselectedSnippetId: String? = nil) async {
        if let existingWindow = Self.activeGalleryWindow, existingWindow.isVisible {
            existingWindow.makeKeyAndOrderFront(nil)
            return
        }

        Self.activeGalleryWindow = nil

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = "SwiftKey Snippets Gallery"
        window.center()
        window.delegate = self

        let viewModel = SnippetsGalleryViewModel(
            snippetsStore: container.snippetsStore,
            preselectedSnippetId: preselectedSnippetId
        )

        let hostingController = NSHostingController(
            rootView: SnippetsGalleryView(viewModel: viewModel)
                .environmentObject(container.configManager)
                .environmentObject(container.settingsStore)
        )
        window.contentViewController = hostingController

        NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: window,
            queue: nil
        ) { _ in
            if Self.activeGalleryWindow === window {
                Self.activeGalleryWindow = nil
            }
        }

        Self.activeGalleryWindow = window

        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}
