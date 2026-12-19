import BobukCore
// The clipbawd window: a non-activating panel like launcha, so the app in front keeps its
// place and ↩ pastes into it. Search on top, the history on the left, the preview on the right.
import AppKit
import ImageIO
import SwiftUI
import SwiftKeyCore
import BobukSystem

/// A `LauncherPanel` like launcha's, with ⌘↩ copying and ⇧⌘⌫ removing the selected item; ⌘⌫ still
/// erases the search text, as in launcha.
final class ClipbawdPanel: LauncherPanel {
    /// ⌘+ / ⌘− (1 or -1) and ⌘0 (0): the panel text scale.
    var onTextZoom: ((Int) -> Void)?

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if let steps = PanelTextScale.zoomSteps(event), let onTextZoom { onTextZoom(steps); return true }
        return super.performKeyEquivalent(with: event)
    }

    static let width: CGFloat = 800

    var onMove: ((Int) -> Void)?
    /// ⌘↩: copy without pasting.
    var onCopy: (() -> Void)?
    /// ⇧⌘⌫: remove the selected item.
    var onDelete: (() -> Void)?
    /// ⌘,: open Settings.
    var onOpenSettings: (() -> Void)?

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: Self.width, height: 600), kind: .launcher)
        onCommandKey = { [unowned self] event, command in self.handleCommand(event, command) }
    }

    /// ⇧↩: paste the selected item the other way: as plain text, or whole when ↩ pastes plain text.
    var onPasteAlternate: (() -> Void)?

    /// ⇧↩ with no other modifier, and no input method composing (its ↩ confirms the text).
    static func isPasteAlternate(keyCode: UInt16, flags: NSEvent.ModifierFlags, composing: Bool) -> Bool {
        !composing && VirtualKey.isReturn(keyCode) && flags.intersection([.command, .shift, .option, .control]) == [.shift]
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, let onPasteAlternate,
           Self.isPasteAlternate(keyCode: event.keyCode, flags: event.modifierFlags,
                                 composing: KeyEquivalent.isComposing(in: self)) {
            onPasteAlternate()
            return
        }
        if event.type == .keyDown, let onMove,
           let delta = LaunchaPanel.navigationDelta(keyCode: event.keyCode, flags: event.modifierFlags,
                                                   composing: KeyEquivalent.isComposing(in: self)) {
            onMove(delta)
            return
        }
        super.sendEvent(event)
    }

    /// clipbawd's own ⌘ shortcuts, on top of LauncherPanel's edit routing.
    enum Command: Equatable {
        /// ⌘↩: copy without pasting.
        case copy
        /// ⇧⌘⌫: remove the selected item.
        case delete
        /// ⌘,: open Settings.
        case settings
    }

    /// nil leaves the key to LauncherPanel (text commands, ⌘⌫ in the field, ⌘W, swallowing the rest).
    static func command(_ command: EditCommand, keyCode: UInt16, latin: String?, flags: NSEvent.ModifierFlags) -> Command? {
        if command == .commandReturn { return .copy }
        if flags.intersection([.command, .shift, .option, .control]) == [.command, .shift],
           keyCode == VirtualKey.delete { return .delete }
        if SettingsOpener.isShortcut(latin: latin, flags: flags) { return .settings }
        return nil
    }

    private func handleCommand(_ event: NSEvent, _ command: EditCommand) -> Bool {
        guard let shortcut = Self.command(command, keyCode: event.keyCode, latin: KeyEquivalent.latin(of: event), flags: event.modifierFlags) else { return false }
        // While an input method composes, the key is swallowed and does nothing.
        guard !KeyEquivalent.isComposing(in: self) else { return true }
        switch shortcut {
        case .copy: onCopy?()
        case .delete: onDelete?()
        case .settings:
            if !event.isARepeat { onOpenSettings?() }
        }
        return true
    }
}

/// What the clipbawd window shows: the search, the selection and the presentation settings.
@MainActor
@Observable
final class ClipbawdState {
    let history: ClipbawdHistory
    var query = ""
    var selectedID: Int?
    var showHeader = true
    var isRecording = true
    /// `clipbawd.pastePlainText`: ↩ pastes plain text and ⇧↩ pastes the item whole.
    var pastePlainText = false
    /// The real keys that open clipbawd, for the footer.
    var shortcut = ""
    var listHeight: CGFloat = 380
    /// The panel's width less its margins: a large `textScale` widens the card only this far.
    var maxCardWidth: CGFloat = .infinity
    /// Bumped on every open to move focus into the search field.
    var focusToken = 0
    var isOpen = false
    @ObservationIgnored let images = ClipImageCache()

    init(history: ClipbawdHistory) { self.history = history }

    /// The matching items, newest first.
    var results: [ClipEntry] { history.history.search(query) }

    /// The selected item; the first result when the selection is gone.
    var selected: ClipEntry? {
        let results = results
        return results.first { $0.id == selectedID } ?? results.first
    }

    func select(_ id: Int) { selectedID = id }

    func move(by delta: Int) {
        let results = results
        guard !results.isEmpty else { return }
        let current = results.firstIndex { $0.id == selected?.id } ?? 0
        if let next = PickerSelection.move(current, by: delta, count: results.count) {
            selectedID = results[next].id
        }
    }

    /// Removes the selected item and selects the one after it.
    func removeSelected() {
        let results = results
        guard let selected, let index = results.firstIndex(where: { $0.id == selected.id }) else { return }
        let next = results.indices.contains(index + 1) ? results[index + 1] : index > 0 ? results[index - 1] : nil
        history.remove(id: selected.id)
        selectedID = next?.id
    }
}

/// Shows and hides the clipbawd panel, and pastes or copies the chosen item.
@MainActor
final class ClipbawdController: NSObject {
    let state: ClipbawdState
    private var panel: ClipbawdPanel?
    private var observers: [NSObjectProtocol] = []
    private let presentsWindow: Bool
    private let keyboard: MicroAppKeyboard
    /// The app that was in front at open: ↩ pastes into it.
    private(set) var target: MicroAppTarget?

    var onWillOpen: (() -> Void)?
    /// A paste failed; the error says why (Accessibility, secure input, the app is gone).
    var onPasteError: ((Error) -> Void)?
    var onToast: ((String) -> Void)?
    /// "Never Keep from <app>" was chosen.
    var onExclude: ((ClipSource) -> Void)?
    /// ⌘, in the panel.
    var onOpenSettings: (() -> Void)?

    var isOpen: Bool { state.isOpen }

    init(history: ClipbawdHistory, presentsWindow: Bool = true, keyboard: MicroAppKeyboard? = nil) {
        state = ClipbawdState(history: history)
        self.presentsWindow = presentsWindow
        self.keyboard = keyboard ?? MicroAppKeyboard()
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
        state.isRecording = config.clipbawd.enabled
        state.pastePlainText = config.clipbawd.pastePlainText
        state.shortcut = config.clipbawd.activeHotkey.flatMap { $0.isValid ? $0.display : nil } ?? ""
        if !config.clipbawd.enabled { close() }
    }

    func toggle() {
        if isOpen { close() } else { open() }
    }

    func open() {
        guard !isOpen else { return }
        target = MicroAppTarget.frontmost()
        state.query = ""
        state.selectedID = nil
        state.isOpen = true
        onWillOpen?()
        guard presentsWindow else { return }
        let panel = LauncherPanel.onActiveSpace(self.panel, name: "clipbawd") ?? makePanel()
        place(panel, in: Screens.underPointer?.visibleFrame)
        state.focusToken += 1
        panel.makeKeyAndOrderFront(nil)
        panel.orderFrontRegardless()
        TingLog.windows.notice("clipbawd shown on \(TingLog.describe(panel.screen), privacy: .public), key \(panel.isKeyWindow, privacy: .public), on active space \(panel.isOnActiveSpace, privacy: .public)")
    }

    func close() {
        guard isOpen else { return }
        state.isOpen = false
        TingLog.windows.notice("clipbawd hidden")
        panel?.orderOut(nil)
    }

    /// After sleep, an unlock or a change of screens: close and drop the panel; the next
    /// `open()` makes a new one for the screens and Spaces as they are now.
    func recover() {
        close()
        guard let panel else { return }
        // Ordered out and released, not `close()`d: a closed NSPanel may be released twice.
        panel.onDismiss = nil
        panel.orderOut(nil)
        self.panel = nil
    }

    /// ↩ pastes into the app that was in front; ⌘↩ (`paste` false) only copies; ⇧↩ (`alternate`)
    /// pastes the other way. Plain text has no fonts, colors or links; `clipbawd.pastePlainText`
    /// makes it the way of ↩ and ⌘↩. Items without text paste as usual.
    func choose(id: Int? = nil, paste: Bool, alternate: Bool = false) {
        guard isOpen, let entry = id.flatMap(state.history.history.entry(id:)) ?? state.selected else { return }
        let plainText = alternate ? !state.pastePlainText : state.pastePlainText
        guard state.history.copy(id: entry.id, plainText: plainText) else { return }
        let target = self.target
        close()
        guard paste else {
            onToast?("Copied \(entry.title.count > 40 ? String(entry.title.prefix(40)) + "…" : entry.title)")
            return
        }
        Task { [keyboard, weak self] in
            do { try await keyboard.pressPaste(in: target) }
            catch { self?.onPasteError?(error) }
        }
    }

    func removeSelected() {
        guard isOpen else { return }
        state.removeSelected()
    }

    func exclude(_ source: ClipSource) {
        onExclude?(source)
        state.focusToken += 1
    }

    /// Size and place the panel for the panel text scale: on open, on the screen under the pointer,
    /// and again on its own screen after ⌘+ / ⌘− / ⌘0.
    private func place(_ panel: ClipbawdPanel, in visible: NSRect?) {
        guard let visible else { return }
        let top = PanelPlacement.top(in: visible, anchor: .upper())
        let scale = PanelTextScale.shared.value
        let height = max(320, min(640 * scale, top - visible.minY - 20))
        let width = min(ClipbawdPanel.width * scale, visible.width - 40)
        state.maxCardWidth = width - 40
        panel.setFrame(NSRect(x: visible.midX - width / 2, y: top - height, width: width, height: height), display: false)
        // Header, input and footer take about 190 points.
        state.listHeight = max(200, min(420 * scale, height - 200 * scale))
    }

    private func makePanel() -> ClipbawdPanel {
        let panel = ClipbawdPanel()
        panel.onTextZoom = { [weak self, weak panel] steps in
            PanelTextScale.shared.zoom(steps)
            if let self, let panel { self.place(panel, in: panel.screen?.visibleFrame) }
        }
        // Focus loss, Esc and ⌘W close the open panel (not while a menu tracks over it).
        panel.onDismiss = { [weak self] _ in
            guard let self, self.isOpen else { return }
            self.close()
        }
        panel.onMove = { [weak self] delta in self?.state.move(by: delta) }
        panel.onCopy = { [weak self] in self?.choose(paste: false) }
        panel.onPasteAlternate = { [weak self] in self?.choose(paste: true, alternate: true) }
        panel.onDelete = { [weak self] in self?.removeSelected() }
        panel.onOpenSettings = { [weak self] in self?.onOpenSettings?() }
        let view = ClipbawdView(state: state,
                                  onChoose: { [weak self] id, paste in self?.choose(id: id, paste: paste) },
                                  onDismiss: { [weak self] in self?.close() },
                                  onExclude: { [weak self] source in self?.exclude(source) },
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

/// Small pictures of copied images and favicons, made off the main thread from the image header
/// and a downsampled decode, never from the full image.
@MainActor
final class ClipImageCache {
    private let cache = NSCache<NSString, NSImage>()
    private let fileIcons = NSCache<NSString, NSImage>()

    init() {
        cache.countLimit = 300
        fileIcons.countLimit = 256
    }

    func fileIcon(for path: String) -> NSImage {
        let key = path as NSString
        if let icon = fileIcons.object(forKey: key) { return icon }
        let icon = NSWorkspace.shared.icon(forFile: path)
        fileIcons.setObject(icon, forKey: key)
        return icon
    }

    func image(_ data: Data, key: String, maxPixels: Int) async -> NSImage? {
        let cacheKey = "\(key)@\(maxPixels)" as NSString
        if let image = cache.object(forKey: cacheKey) { return image }
        let cgImage = await Task.detached(priority: .userInitiated) { Self.thumbnail(data, maxPixels: maxPixels) }.value
        guard let cgImage else { return nil }
        let image = Self.displayImage(cgImage)
        cache.setObject(image, forKey: cacheKey)
        return image
    }

    func filePreview(_ files: [ClipFile], maxPixels: Int) async -> NSImage? {
        guard files.count == 1, let file = files.first, !file.isDirectory else { return nil }
        let url = URL(fileURLWithPath: file.path)
        guard ["png", "jpg", "jpeg"].contains(url.pathExtension.lowercased()) else { return nil }
        let cgImage = await Task.detached(priority: .userInitiated) { () -> CGImage? in
            guard (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
                  let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
            return Self.thumbnail(source, maxPixels: maxPixels)
        }.value
        return cgImage.map(Self.displayImage)
    }

    private static func displayImage(_ cgImage: CGImage) -> NSImage {
        NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
    }

    nonisolated static func thumbnail(_ data: Data, maxPixels: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return thumbnail(source, maxPixels: maxPixels)
    }

    private nonisolated static func thumbnail(_ source: CGImageSource, maxPixels: Int) -> CGImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}
