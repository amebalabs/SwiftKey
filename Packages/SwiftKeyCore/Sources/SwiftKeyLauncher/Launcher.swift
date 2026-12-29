import SwiftUI
import AppKit
import BobukSystem
import SwiftKeyCore
import SwiftKeyRuntime

public enum LauncherRunResult: Equatable, Sendable {
    case notRun
    case ran(Bool)
}

public enum LauncherKeyStatus: Equatable, Sendable {
    case inactive, active, failed(String)
}

public enum LauncherRegistration: Equatable, Sendable {
    case main, search, item(UUID)
}

extension GlobalHotkeyCenter.Status {
    var hostStatus: LauncherKeyStatus {
        switch self {
        case .inactive: .inactive
        case .active: .active
        case .failed(let reason): .failed(reason)
        }
    }
}

/// The SwiftKey host owns the YAML menu, paths, permissions and command execution.
/// This interface keeps the native panels and their shared services in one place.
@MainActor
public final class Launcher {
    public static private(set) weak var current: Launcher?
    private let model: AppModel
    public var showsMenuBarIcon: Bool {
        get { model.config.showMenuBarIcon }
        set { model.update { $0.showMenuBarIcon = newValue } }
    }

    public init(menuURL: URL, override: URL?) {
        model = AppModel.makeShared(menuURL: menuURL, override: override)
        Self.current = self
    }

    public func start(
        preferences: @escaping (inout LauncherConfig) -> Void,
        menuIcon: @escaping (String) -> Image?,
        runMenu: @escaping ([String]) -> Void,
        catalog: @escaping (MicroAppCatalog, URL) -> Void,
        approvals: @escaping () -> MicroAppApprovals,
        approve: @escaping (String, String) throws -> Void,
        workingApp: @escaping () -> NSRunningApplication?,
        prompt: @escaping () -> String,
        leader: @escaping (LauncherHotkey, Bool) -> Void,
        item: @escaping (UUID) -> Void,
        extended: @escaping (UInt16) -> Void,
        status: @escaping (LauncherRegistration, LauncherKeyStatus) -> Void,
        changed: @escaping (LauncherConfig) -> Void,
        repair: @escaping () -> Void
    ) {
        model.hostPreferences = preferences
        model.launchaModel.menuIcon = menuIcon
        model.launchaModel.runMenu = runMenu
        model.onCatalog = catalog
        model.microFlow.approvals.readHost = approvals
        model.microFlow.approvals.approveHost = approve
        model.microFlow.frontmost = {
            guard let app = workingApp() else { return nil }
            return MicroAppTarget(pid: app.processIdentifier, bundleID: app.bundleIdentifier,
                                  name: app.localizedName ?? "the app", path: app.bundleURL?.path)
        }
        model.agentPrompt = prompt
        model.onLeader = leader
        model.onMenuKey = item
        model.onExtended = extended
        model.onKeyStatus = status
        model.onConfigChange = changed
        model.onRepair = repair
        model.start()
    }

    public func useAccessibilityGuide(_ show: @escaping () -> Void) {
        model.accessibility.showHelp = show
    }

    public func refreshAccessibility() { model.accessibility.close() }

    public func setMenu(_ items: [Item], keys: [(UUID, Hotkey)], url: URL) {
        model.menuItems = items
        model.launchaModel.setMenu(items, url: url)
        model.menuKeys = keys
        model.applyHotkey()
        if model.menuURL != url {
            model.microFlow.close()
            model.microStore.stopWatching()
            model.menuURL = url
            model.chatta.configURL = url
            let store = MicroAppStore(configURL: url, environment: model.pathEnvironment)
            store.maxTimeLimit = model.config.microApps.maxTimeout
            store.onLoad = { UserPATH.refresh() }
            model.microStore = store
            store.watch { [weak model] _, catalog in model?.applyMicroApps(catalog) }
            model.applyMicroApps(store.load())
        } else {
            model.applyMicroApps(model.microStore.catalog)
        }
    }

    public func conflict(_ key: Hotkey, excluding: LauncherHotkey? = nil) -> String? {
        if excluding != nil, let message = model.menuConflict(for: key) { return message }
        return HotkeyAssignments(model.config).conflict(for: key, excluding: excluding)
    }

    public func updatePreferences() { model.apply(model.config) }
    public func setRecording(_ active: Bool) { model.setRecordingHotkey(active) }
    /// The host owns the Settings scene, including presentation from nonactivating panels.
    public static func routeSettings(to show: @escaping (SettingsPage) -> Void) {
        SettingsOpener.show = show
    }

    public func settings(_ page: SettingsPage = .general) { model.openSettingsFromLauncher(page: page) }
    public func record(_ id: String) async { await model.launchaModel.record(.opened, id: id) }
    public func openSearch() { model.openLauncha() }
    public var isPaused: Bool { model.isPaused }
    public func togglePause() { model.isPaused.toggle() }
    public func closePickers() { model.closePickers() }

    public func menuVisibilityChanged(_ visible: Bool) { model.prepareSound(visible, for: .menu) }
    public func playLaunchSound() { model.playSound() }

    public var lowkeyInstalled: Bool { model.lowkey.isInstalled }
    public var lowkeySites: [LowkeySite] { model.lowkey.sites }
    public var lowkeyProblem: String? { model.lowkey.problem }
    public func refreshLowkeySites() { model.lowkey.refresh() }

    public func openLowkeySite(_ url: URL, name: String) async {
        await model.openLowkeySite(url, name: name)
    }

    public var windowSettings: WindowManagementSettings { model.config.windowManagement }
    public var legacyBindings: [PanelItem] { model.config.items }
    public var menuSchedule: MenuSchedule { model.menuSchedule }

    public func recordExtendedKeys(for owner: AnyObject, receive: @escaping (String) -> Void) {
        model.listenForExtendedKeys(owner) { event in
            if event.pressed, let key = KeyCodes.extendedNames[event.keyCode] { receive(key) }
        }
    }

    public func stopRecordingExtendedKeys(for owner: AnyObject) {
        model.stopListeningForExtendedKeys(owner)
    }

    public func open(_ panel: TingPanel) {
        switch panel {
        case .launcha: model.openLauncha()
        case .clipbawd:
            if model.config.clipbawd.enabled { model.openClipbawd() }
            else { settings(.clipbawd) }
        case .schedule: model.openSchedule()
        case .chatta: model.openChatta()
        case .emojja: model.openEmojja()
        case .windows: model.openWindowSwitch()
        }
    }

    public func moveWindow(_ command: WindowCommand) { _ = model.runWindowCommand(command) }
    public func restoreLayout(_ name: String) { _ = model.restoreLayout(named: name) }

    public func runMicroApp(_ start: LaunchaMicroStart) async -> LauncherRunResult {
        await model.microFlow.run(start)
    }

    public func shutdown(_ finished: @escaping @MainActor () -> Void) {
        model.microFlow.close()
        model.clipbawd.finishStorage { [model] in
            Task { @MainActor in
                await model.chatta.shutdown()
                finished()
            }
        }
    }
}
