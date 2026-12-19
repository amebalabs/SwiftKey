import BobukCore
// The Emojja window: a non-activating panel like clipbawd's, so the app in front keeps its place
// and ↩ pastes the chosen emoji or symbol into it. Search on top, the grid below.
import AppKit
import SwiftUI
import SwiftKeyCore
import BobukSystem

/// A `LauncherPanel` whose arrows move through the grid: ←→↑↓ by one, ⌘← ⌘→ and ⌘↑ ⌘↓ by group.
/// ⌘↩ copies and ⇧⌘⌫ forgets a recently used item.
final class EmojjaPanel: LauncherPanel {
    static let width: CGFloat = 580
    static let height: CGFloat = 620

    var onMove: ((EmojjaGrid.Move) -> Void)?
    /// ⌘↩: copy without pasting.
    var onCopy: (() -> Void)?
    /// ⌥↩: paste and keep the panel open.
    var onPasteKeepOpen: (() -> Void)?
    /// ⇧⌘⌫: forget the selected item as recently used.
    var onForget: (() -> Void)?
    /// ⌘,: open Settings.
    var onOpenSettings: (() -> Void)?

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: Self.width, height: Self.height), kind: .launcher)
        onCommandKey = { [unowned self] event, command in self.handleCommand(event, command) }
    }

    /// The grid move of an arrow key; nil for any other key and while an input method composes.
    static func move(keyCode: UInt16, flags: NSEvent.ModifierFlags, composing: Bool) -> EmojjaGrid.Move? {
        guard !composing else { return nil }
        switch flags.intersection([.command, .shift, .option, .control]) {
        case []:
            switch keyCode {
            case VirtualKey.left: return .left
            case VirtualKey.right: return .right
            case VirtualKey.up: return .up
            case VirtualKey.down: return .down
            default: return nil
            }
        case [.command]:
            switch keyCode {
            case VirtualKey.left, VirtualKey.up: return .previousSection
            case VirtualKey.right, VirtualKey.down: return .nextSection
            default: return nil
            }
        default:
            return nil
        }
    }

    /// ⌥↩ with no other modifier, and no input method composing (its ↩ confirms the text).
    static func isPasteKeepOpen(keyCode: UInt16, flags: NSEvent.ModifierFlags, composing: Bool) -> Bool {
        !composing && VirtualKey.isReturn(keyCode) && flags.intersection([.command, .shift, .option, .control]) == [.option]
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, let onPasteKeepOpen,
           Self.isPasteKeepOpen(keyCode: event.keyCode, flags: event.modifierFlags, composing: KeyEquivalent.isComposing(in: self)) {
            if !event.isARepeat { onPasteKeepOpen() }
            return
        }
        if event.type == .keyDown, let onMove,
           let move = Self.move(keyCode: event.keyCode, flags: event.modifierFlags,
                                composing: KeyEquivalent.isComposing(in: self)) {
            onMove(move)
            return
        }
        super.sendEvent(event)
    }

    /// Emojja's own ⌘ shortcuts, on top of LauncherPanel's edit routing.
    enum Command: Equatable {
        case copy, forget, settings
    }

    /// nil leaves the key to LauncherPanel (text commands, ⌘⌫ in the field, ⌘W, swallowing the rest).
    static func command(_ command: EditCommand, keyCode: UInt16, latin: String?, flags: NSEvent.ModifierFlags) -> Command? {
        if command == .commandReturn { return .copy }
        if flags.intersection([.command, .shift, .option, .control]) == [.command, .shift],
           keyCode == VirtualKey.delete { return .forget }
        if SettingsOpener.isShortcut(latin: latin, flags: flags) { return .settings }
        return nil
    }

    private func handleCommand(_ event: NSEvent, _ command: EditCommand) -> Bool {
        guard let shortcut = Self.command(command, keyCode: event.keyCode, latin: KeyEquivalent.latin(of: event),
                                          flags: event.modifierFlags) else { return false }
        // While an input method composes, the key is swallowed and does nothing.
        guard !KeyEquivalent.isComposing(in: self) else { return true }
        switch shortcut {
        case .copy: onCopy?()
        case .forget: onForget?()
        case .settings:
            if !event.isARepeat { onOpenSettings?() }
        }
        return true
    }
}

/// What the Emojja window shows: the search, its sections and the selection.
@MainActor
@Observable
final class EmojjaState {
    static let columns = 10

    /// Empty until the first open, then the shipped list until the check of this Mac's fonts
    /// replaces it (`EmojjaGlyphs`).
    var catalog: EmojjaCatalog {
        didSet { refresh(keepSelection: true) }
    }
    var query = "" {
        didSet { if query != oldValue { refresh() } }
    }
    /// Recently used characters, newest first, without skin tones.
    var recent: [String] = [] {
        didSet { if recent != oldValue { refresh(keepSelection: true) } }
    }
    var tone: EmojjaSkinTone = .none
    var showHeader = true
    /// Bumped on every open to move focus into the search field.
    var focusToken = 0
    var isOpen = false
    private(set) var sections: [EmojjaSection] = []
    /// Bumped whenever `sections` change.
    private(set) var revision = 0
    var position: EmojjaGrid.Position?
    /// The last selection change was a jump to a group (⌘ arrows, the group bar, a new search or an
    /// open): the grid shows the group's title at the top. Any other move scrolls only as far as needed.
    private(set) var revealsTitle = true
    /// Bumped on every group bar jump, even when its first item is already selected.
    private(set) var groupJumpRevision = 0

    init(catalog: EmojjaCatalog = .empty) {
        self.catalog = catalog
        refresh()
    }

    var grid: EmojjaGrid { EmojjaGrid(counts: sections.map(\.items.count), columns: Self.columns) }

    var selected: EmojjaItem? { position.flatMap(item(at:)) }

    func item(at position: EmojjaGrid.Position) -> EmojjaItem? {
        guard sections.indices.contains(position.section) else { return nil }
        let items = sections[position.section].items
        return items.indices.contains(position.index) ? items[position.index] : nil
    }

    func move(_ move: EmojjaGrid.Move) {
        guard let position else {
            select(grid.first, revealingTitle: true)
            return
        }
        select(grid.move(position, move), revealingTitle: move == .nextSection || move == .previousSection)
    }

    func select(_ position: EmojjaGrid.Position?, revealingTitle: Bool) {
        revealsTitle = revealingTitle
        self.position = position
    }

    /// The first item of the section with `title`, showing every section first.
    func jump(to title: String) {
        query = ""
        guard let section = sections.firstIndex(where: { $0.title == title }) else { return }
        select(EmojjaGrid.Position(section: section, index: 0), revealingTitle: true)
        groupJumpRevision += 1
    }

    /// The current section's title, for the group bar.
    var currentTitle: String? {
        position.flatMap { sections.indices.contains($0.section) ? sections[$0.section].title : nil }
    }

    /// `keepSelection` keeps the selected item when it is still in the same section.
    func refresh(keepSelection: Bool = false) {
        let previous = keepSelection ? position.flatMap { at in item(at: at).map { ($0, sections[at.section].title) } } : nil
        sections = catalog.sections(query: query, recent: recent)
        revision += 1
        if let (item, title) = previous, let section = sections.firstIndex(where: { $0.title == title }),
           let index = sections[section].items.firstIndex(of: item) {
            select(EmojjaGrid.Position(section: section, index: index), revealingTitle: false)
        } else {
            select(grid.first, revealingTitle: true)
        }
    }
}

/// Shows and hides the Emojja panel, pastes or copies the chosen item and keeps the recently used.
@MainActor
final class EmojjaController: NSObject {
    let state: EmojjaState
    private var panel: EmojjaPanel?
    private var observers: [NSObjectProtocol] = []
    private let presentsWindow: Bool
    private let keyboard: MicroAppKeyboardSending
    private let pasteboard: NSPasteboard
    /// nil keeps the recently used in memory only (tests).
    private let store: JSONFileStore<RecentList>?
    // A fast pick, forget, pick sequence must reach disk in that same order.
    private(set) var pendingSave: Task<Void, Never>?
    private var recentList: RecentList
    /// Gives the list on the first open; nil once it is loaded.
    private var catalogLoader: (() -> EmojjaCatalog)?
    /// The app that was in front at open: ↩ pastes into it.
    private(set) var target: MicroAppTarget?

    /// A paste failed; the item is on the clipboard and the error says why.
    var onPasteError: ((Error) -> Void)?
    var onToast: ((String) -> Void)?
    /// ⌘, or the gear in the panel.
    var onOpenSettings: (() -> Void)?

    var isOpen: Bool { state.isOpen }

    init(presentsWindow: Bool = true, recentsURL: URL? = nil, keyboard: MicroAppKeyboardSending? = nil,
         pasteboard: NSPasteboard = .general, catalog: EmojjaCatalog? = nil) {
        state = EmojjaState()
        catalogLoader = { catalog ?? .shared }
        self.presentsWindow = presentsWindow
        self.keyboard = keyboard ?? MicroAppKeyboard(pasteboard: pasteboard)
        self.pasteboard = pasteboard
        let store = recentsURL.map { JSONFileStore<RecentList>(url: $0, policy: .backUp) { RecentList(limit: EmojjaCatalog.recentLimit) } }
        self.store = store
        recentList = store?.load().value ?? RecentList(limit: EmojjaCatalog.recentLimit)
        recentList.limit = EmojjaCatalog.recentLimit
        super.init()
        state.recent = recentList.entries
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
        state.tone = config.emojja.skinTone
    }

    func toggle() {
        if isOpen { close() } else { open() }
    }

    func open() {
        guard !isOpen else { return }
        loadCatalog()
        target = MicroAppTarget.frontmost()
        state.query = ""
        state.select(state.grid.first, revealingTitle: true)
        state.isOpen = true
        guard presentsWindow else { return }
        let panel = LauncherPanel.onActiveSpace(self.panel, name: "emojja") ?? makePanel()
        if let visible = Screens.underPointer?.visibleFrame {
            let top = PanelPlacement.top(in: visible, anchor: .upper())
            let height = min(EmojjaPanel.height, top - visible.minY - 20)
            let width = min(EmojjaPanel.width, visible.width - 40)
            panel.setFrame(NSRect(x: visible.midX - width / 2, y: top - height, width: width, height: height), display: false)
        }
        state.focusToken += 1
        panel.makeKeyAndOrderFront(nil)
        panel.orderFrontRegardless()
    }

    /// The list is parsed on the first open, not at launch, as most launches never open Emojja:
    /// about 10 ms here, then the glyph check runs off the main thread (about 50 ms).
    private func loadCatalog() {
        guard let load = catalogLoader else { return }
        catalogLoader = nil
        let catalog = load()
        state.catalog = catalog
        guard presentsWindow else { return }
        Task { [state] in
            let supported = await Task.detached(priority: .userInitiated) { EmojjaGlyphs.supported(catalog) }.value
            state.catalog = supported
        }
    }

    func close() {
        guard isOpen else { return }
        state.isOpen = false
        panel?.orderOut(nil)
    }

    /// ↩ or a click pastes into the app that was in front, and puts the clipboard back after;
    /// ⌘↩ (`paste` false) only copies. Both count the item as recently used.
    func choose(_ position: EmojjaGrid.Position? = nil, paste: Bool) {
        guard isOpen, let item = position.flatMap(state.item(at:)) ?? state.selected else { return }
        let text = item.character(tone: state.tone)
        record(item.character)
        let target = self.target
        close()
        guard paste else {
            copy(text)
            onToast?("Copied \(text)")
            return
        }
        enqueuePaste(text, to: target, keepingOpen: false)
    }

    /// ⌥↩: pastes the selected item and stays open with the same search and selection.
    func pasteKeepingOpen() {
        guard isOpen, let item = state.selected else { return }
        let text = item.character(tone: state.tone)
        record(item.character)
        enqueuePaste(text, to: target, keepingOpen: true)
    }

    /// Wait for the previous paste to settle before taking another clipboard snapshot.
    private func enqueuePaste(_ text: String, to target: MicroAppTarget?, keepingOpen: Bool) {
        let previous = pasting
        pasting = Task { [keyboard, weak self] in
            await previous?.value
            do {
                if keepingOpen {
                    try await keyboard.pasteKeepingPanel(text, in: target)
                } else {
                    try await keyboard.send(.paste(text, keepOnClipboard: false), to: target)
                }
            } catch {
                if keepingOpen { self?.close() }
                self?.copy(text)
                self?.onPasteError?(error)
            }
        }
    }

    private var pasting: Task<Void, Never>?

    /// ⇧⌘⌫: the selected item is no longer recently used.
    func forgetSelected() {
        guard isOpen, let item = state.selected, recentList.contains(item.character) else { return }
        recentList.remove(item.character)
        save()
    }

    private func record(_ character: String) {
        recentList.record(character)
        save()
    }

    private func save() {
        state.recent = recentList.entries
        guard let store else { return }
        let list = recentList
        let previous = pendingSave
        pendingSave = Task.detached(priority: .utility) {
            await previous?.value
            do { try store.save(list) }
            catch { BobukLog.logger("emojja").error("Cannot save recently used: \(error.localizedDescription, privacy: .public)") }
        }
    }

    private func copy(_ text: String) {
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    private func makePanel() -> EmojjaPanel {
        let panel = EmojjaPanel()
        // Focus loss, Esc and ⌘W close the open panel (not while a menu tracks over it).
        panel.onDismiss = { [weak self] _ in
            guard let self, self.isOpen else { return }
            self.close()
        }
        panel.onMove = { [weak self] move in self?.state.move(move) }
        panel.onCopy = { [weak self] in self?.choose(paste: false) }
        panel.onPasteKeepOpen = { [weak self] in self?.pasteKeepingOpen() }
        panel.onForget = { [weak self] in self?.forgetSelected() }
        panel.onOpenSettings = { [weak self] in self?.onOpenSettings?() }
        let view = EmojjaView(state: state,
                              onChoose: { [weak self] position in self?.choose(position, paste: true) },
                              onDismiss: { [weak self] in self?.close() },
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
