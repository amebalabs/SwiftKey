import BobukCore
// Switch Window: a launcha-style panel with every open window of other apps. It opens at once and
// fills as apps answer Accessibility; typing only filters. ↩ raises the window and closes the panel.
// Window titles stay in this panel's memory while it is open and are dropped when it closes.
import AppKit
import SwiftUI
import SwiftKeyCore
import BobukSystem

/// A `LauncherPanel` whose ↑↓ move the selection and ↩ switches, also while the search field has
/// focus. Esc, ⌘W and focus loss close it; ⌘+ / ⌘− / ⌘0 change the text size.
final class WindowSwitchPanel: LauncherPanel {
    var onMove: ((Int) -> Void)?
    var onSubmit: (() -> Void)?
    /// ⌘+ / ⌘− (1 or -1) and ⌘0 (0): the panel text scale.
    var onTextZoom: ((Int) -> Void)?
    /// ⌘,: open Settings.
    var onOpenSettings: (() -> Void)?

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 520, height: 560), kind: .launcher)
        onCommandKey = { [unowned self] event, command in
            guard SettingsOpener.isShortcut(latin: KeyEquivalent.latin(of: event), flags: event.modifierFlags) else { return false }
            if !event.isARepeat, !KeyEquivalent.isComposing(in: self) { self.onOpenSettings?() }
            return true
        }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if let steps = PanelTextScale.zoomSteps(event), let onTextZoom { onTextZoom(steps); return true }
        return super.performKeyEquivalent(with: event)
    }

    /// ↩ with no modifier, unless an input method composes (its ↩ confirms the text).
    static func isSubmit(keyCode: UInt16, flags: NSEvent.ModifierFlags, composing: Bool) -> Bool {
        !composing && VirtualKey.isReturn(keyCode) && flags.intersection([.command, .shift, .option, .control]).isEmpty
    }

    /// Esc closes the panel; the search field would only clear its text.
    static func isEscape(keyCode: UInt16, flags: NSEvent.ModifierFlags, composing: Bool) -> Bool {
        !composing && keyCode == VirtualKey.escape && flags.intersection([.command, .shift, .option, .control]).isEmpty
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown {
            let composing = KeyEquivalent.isComposing(in: self)
            if let onMove, let delta = LaunchaPanel.navigationDelta(keyCode: event.keyCode, flags: event.modifierFlags,
                                                                    composing: composing) {
                onMove(delta)
                return
            }
            if let onSubmit, Self.isSubmit(keyCode: event.keyCode, flags: event.modifierFlags, composing: composing) {
                if !event.isARepeat { onSubmit() }
                return
            }
            if Self.isEscape(keyCode: event.keyCode, flags: event.modifierFlags, composing: composing), dismissesOnEscape {
                dismiss(.escape)
                return
            }
        }
        super.sendEvent(event)
    }
}

/// What the Switch Window panel shows.
@MainActor
@Observable
final class WindowSwitchState {
    var query = "" {
        didSet { if query != oldValue { refilter(keepSelection: false) } }
    }
    /// Every window of the open list, in switching order. Empty while closed.
    private(set) var windows: [OpenWindow] = []
    /// The windows that match the query, best first.
    private(set) var rows: [OpenWindow] = []
    private(set) var selection: Int?
    /// SwiftKey has no Accessibility: the panel explains it instead of a list.
    var needsAccess = false
    /// Apps are still answering.
    var isLoading = false
    var isOpen = false
    var focusToken = 0
    var showHeader = true
    /// The person moved the selection: new rows keep it on the same window.
    @ObservationIgnored private var moved = false

    var selected: OpenWindow? { selection.flatMap { rows.indices.contains($0) ? rows[$0] : nil } }

    func setWindows(_ next: [OpenWindow]) {
        guard next != windows else { return }
        windows = next
        refilter(keepSelection: moved)
    }

    func move(by delta: Int) {
        guard !rows.isEmpty else { return }
        moved = true
        selection = PickerSelection.move(selection, by: delta, count: rows.count) ?? 0
    }

    func select(_ index: Int) {
        guard rows.indices.contains(index) else { return }
        moved = true
        selection = index
    }

    /// Empties the list: titles never outlive the open panel.
    func reset() {
        windows = []
        rows = []
        selection = nil
        moved = false
        query = ""
        isLoading = false
        needsAccess = false
    }

    private func refilter(keepSelection: Bool) {
        let previous = keepSelection ? selected?.id : nil
        if !keepSelection { moved = false }
        rows = WindowSwitch.filter(windows, query: query)
        if let previous, let index = rows.firstIndex(where: { $0.id == previous }) {
            selection = index
        } else {
            selection = WindowSwitch.initialSelection(query: query, count: rows.count)
        }
    }
}

/// Shows and hides the Switch Window panel, collects the windows while it is open and switches.
@MainActor
final class WindowSwitchController: NSObject {
    /// The card's width at the standard text size; `textScale` widens it.
    static let cardWidth: CGFloat = 480
    let state = WindowSwitchState()
    let access: AccessibilityAccess
    private let source: OpenWindowsSource
    private let presentsWindow: Bool
    private var panel: WindowSwitchPanel?
    private var collection: Task<Void, Never>?
    private var accessTimer: Timer?
    private var observers: [NSObjectProtocol] = []
    /// The button of the Accessibility explanation: shows SwiftKey's Accessibility window.
    var onRequestAccess: (() -> Void)?
    /// ⌘, or the gear in the panel.
    var onOpenSettings: (() -> Void)?

    var isOpen: Bool { state.isOpen }

    init(source: OpenWindowsSource, access: AccessibilityAccess, presentsWindow: Bool = true) {
        self.source = source
        self.access = access
        self.presentsWindow = presentsWindow
        super.init()
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.close() }
            })
        observers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.close() }
            })
    }

    func configure(_ config: LauncherConfig) {
        state.showHeader = config.showPanelHeader
    }

    func toggle() {
        if isOpen { close() } else { open() }
    }

    /// Opens at once; rows arrive as apps answer. Without Accessibility the panel explains it and
    /// never asks the source.
    func open() {
        guard !isOpen else { return }
        state.reset()
        state.isOpen = true
        if presentsWindow { show() }
        access.refresh()
        if access.isTrusted {
            load()
        } else {
            state.needsAccess = true
            startWatchingAccess()
        }
    }

    func close() {
        guard isOpen else { return }
        state.isOpen = false
        stopWatchingAccess()
        collection?.cancel()
        collection = nil
        state.reset()
        source.forget()
        if let panel {
            panel.dismissesOnResignKey = true
            panel.orderOut(nil)
        }
    }

    /// Reads Accessibility again; once it is on, the open panel loads the list. The panel polls
    /// while it waits; tests call this directly.
    func checkAccess() {
        guard isOpen, state.needsAccess else { return }
        access.refresh()
        guard access.isTrusted else { return }
        stopWatchingAccess()
        state.needsAccess = false
        load()
        if presentsWindow, let panel {
            panel.dismissesOnResignKey = true
            panel.makeKeyAndOrderFront(nil)
            state.focusToken += 1
        }
    }

    /// The button: SwiftKey's Accessibility window. The panel stays open behind it (its focus moves
    /// there) so the list loads in place once access is on.
    func requestAccess() {
        guard isOpen else { return }
        panel?.dismissesOnResignKey = false
        onRequestAccess?()
    }

    /// ↩ or a click: switch to the window and close. Tests await the returned task.
    @discardableResult
    func choose(_ index: Int? = nil) -> Task<Void, Never>? {
        guard isOpen else { return nil }
        if let index { state.select(index) }
        guard let window = state.selected else { return nil }
        // Resolve before close(): it forgets the elements the switch needs.
        let switchToWindow = source.switcher(for: window)
        close()
        return Task { await switchToWindow() }
    }

    private func load() {
        collection?.cancel()
        state.isLoading = true
        let stream = source.windows()
        collection = Task { [weak self] in
            for await windows in stream {
                guard let self, self.isOpen else { return }
                self.state.setWindows(windows)
            }
            self?.state.isLoading = false
        }
    }

    private func startWatchingAccess() {
        guard presentsWindow, accessTimer == nil else { return }
        accessTimer = Timer.scheduledTimer(withTimeInterval: AccessibilityWindowController.pollInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkAccess() }
        }
    }

    private func stopWatchingAccess() {
        accessTimer?.invalidate()
        accessTimer = nil
    }

    private func show() {
        let panel = LauncherPanel.onActiveSpace(self.panel, name: "switch window") ?? makePanel()
        place(panel, in: Screens.underPointer?.visibleFrame)
        panel.dismissesOnResignKey = true
        panel.makeKeyAndOrderFront(nil)
        panel.orderFrontRegardless()
        state.focusToken += 1
    }

    /// Size and place the panel for the text scale: on open, under the pointer, and again after ⌘+ / ⌘−.
    private func place(_ panel: WindowSwitchPanel, in visible: NSRect?) {
        guard let visible else { return }
        let top = PanelPlacement.top(in: visible, anchor: .upper())
        let scale = PanelTextScale.shared.value
        let height = max(240, min(600 * scale, top - visible.minY - 20))
        let width = min(Self.cardWidth * scale + 60, visible.width)
        panel.setFrame(NSRect(x: visible.midX - width / 2, y: top - height, width: width, height: height), display: false)
    }

    private func makePanel() -> WindowSwitchPanel {
        let panel = WindowSwitchPanel()
        // Focus loss, Esc and ⌘W close the open panel (not while a menu tracks over it).
        panel.onDismiss = { [weak self] _ in
            guard let self, self.isOpen else { return }
            self.close()
        }
        panel.onMove = { [weak self] delta in self?.state.move(by: delta) }
        panel.onSubmit = { [weak self] in self?.choose() }
        panel.onOpenSettings = { [weak self] in self?.onOpenSettings?() }
        panel.onTextZoom = { [weak self, weak panel] steps in
            PanelTextScale.shared.zoom(steps)
            if let self, let panel { self.place(panel, in: panel.screen?.visibleFrame) }
        }
        let view = WindowSwitchView(state: state,
                                    onChoose: { [weak self] index in self?.choose(index) },
                                    onDismiss: { [weak self] in self?.close() },
                                    onRequestAccess: { [weak self] in self?.requestAccess() },
                                    onOpenSettings: { [weak self] in self?.onOpenSettings?() })
        let hosting = NSHostingView(rootView: view)
        hosting.sizingOptions = []
        panel.contentView = hosting
        self.panel = panel
        return panel
    }

    /// While a menu tracks over the panel, losing key status keeps it open.
    func suspendKeys() { panel?.suspendDismissal() }

    /// The menu is gone: take keys again, or close if another window took focus meanwhile.
    func resumeKeys() { panel?.resumeDismissal() }
}
