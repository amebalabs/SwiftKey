import BobukCore
import AppKit
import BobukSystem
import EventKit
import SwiftUI
import SwiftKeyCore

final class SchedulePanel: LauncherPanel {
    /// ⌘+ / ⌘− (1 or -1) and ⌘0 (0): the panel text scale.
    var onTextZoom: ((Int) -> Void)?

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if let steps = PanelTextScale.zoomSteps(event), let onTextZoom { onTextZoom(steps); return true }
        return super.performKeyEquivalent(with: event)
    }

    /// The standard width; the card fills the window, so the visible edge is the resize edge.
    static let width: CGFloat = 600

    var onMove: ((Int) -> Void)?
    var onJoin: (() -> Void)?
    var onRefresh: (() -> Void)?
    var onOpenSettings: (() -> Void)?

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: Self.width, height: 620), kind: .launcher)
        // A titled window, as Chatta's: macOS puts its resize zone on the edge and a few points outside it.
        // A borderless one only resizes from a thin band inside the edge, over the content.
        styleMask.formUnion([.titled, .fullSizeContentView, .resizable])
        titlebarAppearsTransparent = true
        titleVisibility = .hidden
        for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            standardWindowButton(button)?.isHidden = true
        }
        // The panel opens at the top of the screen under the pointer; the title bar must not drag it.
        isMovable = false
        onCommandKey = { [unowned self] event, _ in
            if KeyEquivalent.isCommand(event, latin: "r") {
                if !event.isARepeat { onRefresh?() }
                return true
            }
            if SettingsOpener.isShortcut(latin: KeyEquivalent.latin(of: event), flags: event.modifierFlags) {
                if !event.isARepeat { onOpenSettings?() }
                return true
            }
            return false
        }
    }

    /// A double-click on the hidden title bar zooms a titled window (System Settings › Desktop & Dock);
    /// the panel keeps the size the person dragged.
    override func zoom(_ sender: Any?) {}

    override func sendEvent(_ event: NSEvent) {
        let composing = KeyEquivalent.isComposing(in: self)
        if event.type == .keyDown,
           let delta = LaunchaPanel.navigationDelta(keyCode: event.keyCode, flags: event.modifierFlags,
                                                    composing: composing) {
            onMove?(delta)
            return
        }
        if event.type == .keyDown, VirtualKey.isReturn(event.keyCode), !composing,
           event.modifierFlags.intersection([.command, .shift, .option, .control]).isEmpty {
            onJoin?()
            return
        }
        super.sendEvent(event)
    }
}

@MainActor
final class ScheduleController: NSObject {
    typealias OpenURL = (URL) -> Bool
    typealias CanOpenAppURL = (URL) -> Bool

    let model: ScheduleModel
    private(set) var panel: SchedulePanel?
    private let defaults: UserDefaults
    private var sizeAtDragStart: CGSize?
    private var observers: [NSObjectProtocol] = []
    private var clockLoop: Task<Void, Never>?
    private var safetyRefreshLoop: Task<Void, Never>?
    private var eventRefresh: Task<Void, Never>?
    private var glanceEnabled = false
    private let presentsWindow: Bool
    private let openURL: OpenURL
    private let canOpenAppURL: CanOpenAppURL
    private var openTarget: ScheduleOpenTarget = .mySchedule
    var onOpenSettings: (() -> Void)?
    var onGlanceChanged: (() -> Void)?

    var isOpen: Bool { model.isOpen }

    init(model: ScheduleModel, presentsWindow: Bool = true,
         canOpenAppURL: CanOpenAppURL? = nil, openURL: OpenURL? = nil,
         defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.model = model
        self.presentsWindow = presentsWindow
        self.canOpenAppURL = canOpenAppURL ?? { NSWorkspace.shared.urlForApplication(toOpen: $0) != nil }
        self.openURL = openURL ?? { NSWorkspace.shared.open($0) }
        super.init()
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.close() }
            })
        observers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.close() }
            })
        observers.append(NotificationCenter.default.addObserver(
            forName: .EKEventStoreChanged, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.calendarStoreDidChange() }
            })
    }

    deinit {
        clockLoop?.cancel()
        safetyRefreshLoop?.cancel()
        eventRefresh?.cancel()
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
    }

    func configure(_ config: LauncherConfig) {
        let changedInputs = model.selectedCalendarIDs != config.schedule.calendars || model.meetingHosts != config.schedule.meetingHosts
        model.configure(config)
        openTarget = config.schedule.openTarget
        let enabled = config.schedule.showInSelecta && config.schedule.calendars != []
        if enabled != glanceEnabled {
            glanceEnabled = enabled
            safetyRefreshLoop?.cancel()
            safetyRefreshLoop = enabled ? Task { [weak self] in
                while !Task.isCancelled {
                    await self?.refreshIfIdle()
                    do { try await Task.sleep(for: .seconds(15 * 60)) } catch { return }
                    if self == nil { return }
                }
            } : nil
        } else if enabled && changedInputs {
            refreshGlanceIfNeeded()
        }
        if !enabled && !isOpen {
            eventRefresh?.cancel()
            eventRefresh = nil
        }
        onGlanceChanged?()
    }

    func glance(at date: Date = Date()) -> ScheduleGlance? {
        glanceEnabled ? model.glance(at: date) : nil
    }

    func refreshGlanceIfNeeded() {
        guard glanceEnabled, eventRefresh == nil, model.isSnapshotStale || glance() == nil else { return }
        Task { await refreshIfIdle() }
    }

    @discardableResult
    func joinFromSelecta(_ shown: ScheduleGlance.Join, at date: Date = Date()) -> Bool {
        guard !model.isSnapshotStale, let current = glance(at: date)?.join(for: shown.eventID),
              current.url == shown.url, current.nativeAppURL == shown.nativeAppURL else { return false }
        return openMeetingURL(current.url, nativeAppURL: current.nativeAppURL)
    }

    private func openMeetingURL(_ url: URL, nativeAppURL: URL?) -> Bool {
        if let appURL = nativeAppURL, canOpenAppURL(appURL) {
            return openURL(appURL) || openURL(url)
        }
        return openURL(url)
    }

    private func refreshIfIdle() async {
        guard eventRefresh == nil, !model.isLoading else { return }
        await refreshSchedule()
    }

    private func refreshSchedule(at date: Date = Date(), calendar: Calendar = .autoupdatingCurrent) async {
        await model.refresh(at: date, calendar: calendar)
        onGlanceChanged?()
    }

    func advanceClock(to date: Date = Date(), calendar: Calendar = .autoupdatingCurrent) async {
        guard isOpen else { return }
        if eventRefresh == nil, model.needsNewScheduleWindow(at: date, calendar: calendar) {
            // A new local day or time zone moves the seven-day EventKit query window.
            await refreshSchedule(at: date, calendar: calendar)
        } else {
            model.updateNow(date)
        }
    }

    private func calendarStoreDidChange() {
        model.calendarStoreDidChange()
        guard isOpen || glanceEnabled else { return }
        eventRefresh?.cancel()
        eventRefresh = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
            guard let self else { return }
            self.eventRefresh = nil
            await self.refreshSchedule()
        }
    }

    func toggle() {
        if isOpen { close() } else { open() }
    }

    /// Opens a still-visible Selecta event in My Schedule or Calendar.
    func openFromSelecta(eventID: String, at date: Date = Date()) -> Bool {
        guard !model.isSnapshotStale, let glance = glance(at: date),
              let event = [glance.current, glance.next].compactMap({ $0 }).first(where: { $0.id == eventID }) else { return false }
        switch openTarget {
        case .mySchedule:
            model.updateNow(date)
            open(eventID: event.id)
            return true
        case .calendar:
            guard let url = event.calendarURL else { return false }
            return openURL(url)
        }
    }

    func open(eventID: String? = nil) {
        if isOpen {
            if let eventID { model.selectEvent(eventID) }
            return
        }
        model.setOpen(true)
        if let eventID { model.selectEvent(eventID) }
        Task { await refreshIfIdle() }
        clockLoop?.cancel()
        clockLoop = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(60)) } catch { return }
                guard let self, self.isOpen else { return }
                await self.advanceClock()
            }
        }
        guard presentsWindow else { return }
        let panel = self.panel ?? makePanel()
        place(panel, in: Screens.underPointer?.visibleFrame)
        panel.makeKeyAndOrderFront(nil)
        panel.orderFrontRegardless()
    }

    func close() {
        guard isOpen else { return }
        clockLoop?.cancel()
        clockLoop = nil
        model.setOpen(false)
        panel?.orderOut(nil)
    }

    func refresh() {
        eventRefresh?.cancel()
        eventRefresh = nil
        Task { await refreshSchedule() }
    }
    func requestAccess() {
        Task {
            await model.requestAccess()
            onGlanceChanged?()
        }
    }

    func join(rowID: String? = nil) {
        guard !model.isSnapshotStale else {
            model.showMessage("Calendar changed. Try again after it refreshes.")
            return
        }
        if let rowID { model.select(rowID) }
        guard let event = model.selectedEvent else { return }
        guard let meeting = event.meeting else {
            model.showMessage("No meeting link found in \(event.title).")
            return
        }
        guard openMeetingURL(meeting.url, nativeAppURL: meeting.nativeAppURL) else {
            model.showMessage("Could not open the \(meeting.platform.title) meeting.")
            return
        }
        close()
    }

    func openPrivacySettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") else { return }
        NSWorkspace.shared.open(url)
    }

    /// Size and place the panel: on open, on the screen under the pointer, and again on its own screen after
    /// ⌘+ / ⌘− / ⌘0, which change the text and widen the panel only below the minimum width for that text.
    func place(_ panel: SchedulePanel, in visible: NSRect?) {
        guard let visible else { return }
        let top = PanelPlacement.top(in: visible, anchor: .upper())
        let available = CGSize(width: visible.width - 40, height: top - visible.minY - 20)
        let scale = PanelTextScale.shared.value
        let size = SchedulePanelSize.size(stored: storedPanelSize, available: available, textScale: scale)
        panel.minSize = SchedulePanelSize.minimumSize(available: available, textScale: scale)
        model.maxCardWidth = size.width
        panel.setFrame(NSRect(x: visible.midX - size.width / 2, y: top - size.height, width: size.width, height: size.height),
                       display: false)
    }

    private static let panelSizeKey = "scheduleCardSize"

    /// The size dragged last, in points; one size for every screen.
    private var storedPanelSize: CGSize? {
        get {
            guard let pair = defaults.array(forKey: Self.panelSizeKey) as? [Double], pair.count == 2 else { return nil }
            return CGSize(width: pair[0], height: pair[1])
        }
        set {
            guard let newValue else { return defaults.removeObject(forKey: Self.panelSizeKey) }
            defaults.set([Double(newValue.width), Double(newValue.height)], forKey: Self.panelSizeKey)
        }
    }

    private func panelDidResize(_ panel: SchedulePanel, ended: Bool) {
        model.maxCardWidth = panel.frame.width
        guard ended else { return }
        defer { sizeAtDragStart = nil }
        guard let before = sizeAtDragStart else { return }
        storedPanelSize = SchedulePanelSize.stored(after: panel.frame.size, before: before, previous: storedPanelSize)
    }

    func makePanel() -> SchedulePanel {
        let panel = SchedulePanel()
        panel.onTextZoom = { [weak self, weak panel] steps in
            PanelTextScale.shared.zoom(steps)
            if let self, let panel { self.place(panel, in: panel.screen?.visibleFrame) }
        }
        for (name, ended) in [(NSWindow.didResizeNotification, false), (NSWindow.didEndLiveResizeNotification, true)] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: panel, queue: .main) {
                [weak self, weak panel] _ in
                MainActor.assumeIsolated {
                    guard let self, let panel, panel.inLiveResize || ended else { return }
                    self.panelDidResize(panel, ended: ended)
                }
            })
        }
        observers.append(NotificationCenter.default.addObserver(
            forName: NSWindow.willStartLiveResizeNotification, object: panel, queue: .main) { [weak self, weak panel] _ in
                MainActor.assumeIsolated { self?.sizeAtDragStart = panel?.frame.size }
            })
        panel.onDismiss = { [weak self] _ in self?.close() }
        panel.onMove = { [weak self] delta in self?.model.moveSelection(by: delta) }
        panel.onJoin = { [weak self] in self?.join() }
        panel.onRefresh = { [weak self] in self?.refresh() }
        panel.onOpenSettings = { [weak self] in self?.onOpenSettings?() }
        let view = ScheduleView(model: model,
                                onRefresh: { [weak self] in self?.refresh() },
                                onRequestAccess: { [weak self] in self?.requestAccess() },
                                onOpenPrivacy: { [weak self] in self?.openPrivacySettings() },
                                onSelect: { [weak self] id in self?.model.select(id) },
                                onJoin: { [weak self] id in self?.join(rowID: id) },
                                onOpenSettings: { [weak self] in self?.onOpenSettings?() })
        let hosting = NSHostingView(rootView: view)
        hosting.sizingOptions = []
        panel.contentView = hosting
        self.panel = panel
        return panel
    }

    func suspendKeys() { panel?.suspendDismissal() }
    func resumeKeys() { panel?.resumeDismissal() }
}
