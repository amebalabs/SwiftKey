import BobukCore
import AppKit
import CoreText
import XCTest
import SwiftKeyCore
@testable import SwiftKeyLauncher

@MainActor
private final class SuspendedEmojjaKeyboard: MicroAppKeyboardSending {
    private let pasteboard: NSPasteboard
    let keepingOpenStarted = XCTestExpectation(description: "keep-open paste suspended")
    let closingFinished = XCTestExpectation(description: "closing paste restored the clipboard")
    let closingOverlapped = XCTestExpectation(description: "closing paste started before keep-open paste settled")
    private var resumeKeepOpen: CheckedContinuation<Void, Never>?

    init(pasteboard: NSPasteboard) {
        self.pasteboard = pasteboard
        closingOverlapped.isInverted = true
    }

    func pasteKeepingPanel(_ text: String, in target: MicroAppTarget?) async throws {
        let saved = MicroAppPasteboardSnapshot(pasteboard)
        let change = write(text)
        await withCheckedContinuation { continuation in
            resumeKeepOpen = continuation
            keepingOpenStarted.fulfill()
        }
        if pasteboard.changeCount == change { saved.restore(to: pasteboard) }
    }

    func send(_ action: MicroAppKeyboardAction, to target: MicroAppTarget?) async throws {
        guard case .paste(let text, keepOnClipboard: false) = action else {
            XCTFail("Expected a paste that restores the clipboard")
            return
        }
        if resumeKeepOpen != nil { closingOverlapped.fulfill() }
        let saved = MicroAppPasteboardSnapshot(pasteboard)
        _ = write(text)
        saved.restore(to: pasteboard)
        closingFinished.fulfill()
    }

    func finishKeepOpenPaste() {
        let continuation = resumeKeepOpen
        resumeKeepOpen = nil
        continuation?.resume()
    }

    private func write(_ text: String) -> Int {
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        return pasteboard.changeCount
    }
}

@MainActor
final class EmojjaServiceTests: XCTestCase {
    private var pasteboard: NSPasteboard!

    override func setUp() async throws {
        pasteboard = NSPasteboard(name: NSPasteboard.Name("com.ameba.SwiftKey.tests." + UUID().uuidString))
    }

    override func tearDown() async throws {
        pasteboard.releaseGlobally()
    }

    func testGlyphCheckRejectsEmptyBoxesAndUnknownSequences() throws {
        let font = try XCTUnwrap(CTFontCreateUIFontForLanguage(.system, 20, nil))
        for text in ["😀", "👋🏽", "❤️", "#️⃣", "🇺🇦", "👩‍❤️‍👨", "⌘", "→", "₿"] {
            XCTAssertTrue(EmojjaGlyphs.renders(text, font: font), text)
        }
        // An unknown flag and a made-up sequence draw each part on its own.
        for text in ["🇽🇽", "😀\u{200D}🍕"] {
            XCTAssertFalse(EmojjaGlyphs.renders(text, font: font), text)
        }
        let supported = EmojjaGlyphs.supported(.shared)
        XCTAssertNotNil(supported.item("😀"))
        XCTAssertEqual(supported.item("👋")?.tones.count, 5)
    }

    func testOnlyGroupJumpsRevealTheGroupTitle() {
        let state = EmojjaState(catalog: EmojjaCatalog(data: """
        |One
        a|a||
        b|b||
        |Two
        c|c||
        """))
        XCTAssertTrue(state.revealsTitle)
        state.move(.right)
        XCTAssertFalse(state.revealsTitle)
        // An arrow into the next group keeps the scrolling.
        state.move(.right)
        XCTAssertEqual(state.position, EmojjaGrid.Position(section: 1, index: 0))
        XCTAssertFalse(state.revealsTitle)
        state.move(.previousSection)
        XCTAssertTrue(state.revealsTitle)
        state.move(.down)
        XCTAssertFalse(state.revealsTitle)
        state.jump(to: "Two")
        XCTAssertTrue(state.revealsTitle)
        state.move(.up)
        state.query = "b"
        XCTAssertTrue(state.revealsTitle)
    }

    func testClickingCurrentGroupRevealsItsTitleAfterScrollingAway() {
        _ = NSApplication.shared
        let filler = (0..<80).map { "\(UnicodeScalar(0x2500 + $0)!)|symbol \($0)||" }.joined(separator: "\n")
        let state = EmojjaState(catalog: EmojjaCatalog(data: "|One\na|a||\n|Two\n" + filler))
        let colors = EmojjaGridColors(ink: .labelColor, muted: .secondaryLabelColor,
                                     selection: .selectedContentBackgroundColor, accent: .controlAccentColor)
        func gridView() -> EmojjaGridView {
            EmojjaGridView(sections: state.sections, revision: state.revision, tone: state.tone,
                           selected: state.position, revealsTitle: state.revealsTitle,
                           groupJumpRevision: state.groupJumpRevision, colors: colors, onChoose: { _ in })
        }
        let coordinator = gridView().makeCoordinator()
        let scroll = gridView().makeScrollView(coordinator: coordinator)
        scroll.frame.size = NSSize(width: EmojjaLayout.contentWidth, height: 120)
        gridView().update(scroll, coordinator: coordinator)
        scroll.layoutSubtreeIfNeeded()
        let selected = state.position
        XCTAssertEqual(state.currentTitle, "One")
        let groupTop = scroll.contentView.bounds.minY

        scroll.contentView.scroll(to: NSPoint(x: 0, y: 120))
        scroll.reflectScrolledClipView(scroll.contentView)
        let scrolledY = scroll.contentView.bounds.minY
        XCTAssertGreaterThan(scrolledY, groupTop)
        gridView().update(scroll, coordinator: coordinator)
        XCTAssertEqual(scroll.contentView.bounds.minY, scrolledY)

        state.jump(to: "One")
        XCTAssertEqual(state.position, selected)
        gridView().update(scroll, coordinator: coordinator)
        XCTAssertEqual(scroll.contentView.bounds.minY, groupTop, accuracy: 0.5)
    }

    func testOptionReturnPastesAndKeepsOpen() {
        XCTAssertTrue(EmojjaPanel.isPasteKeepOpen(keyCode: VirtualKey.returnKey, flags: [.option], composing: false))
        XCTAssertTrue(EmojjaPanel.isPasteKeepOpen(keyCode: VirtualKey.keypadEnter, flags: [.option], composing: false))
        XCTAssertFalse(EmojjaPanel.isPasteKeepOpen(keyCode: VirtualKey.returnKey, flags: [], composing: false))
        XCTAssertFalse(EmojjaPanel.isPasteKeepOpen(keyCode: VirtualKey.returnKey, flags: [.option, .command], composing: false))
        XCTAssertFalse(EmojjaPanel.isPasteKeepOpen(keyCode: VirtualKey.returnKey, flags: [.option], composing: true))
    }

    func testClosingPasteWaitsForKeepOpenPasteToRestoreClipboard() async {
        pasteboard.setString("original", forType: .string)
        let keyboard = SuspendedEmojjaKeyboard(pasteboard: pasteboard)
        let catalog = EmojjaCatalog(data: "|Test\n😀|grin||\n🔥|fire||")
        let controller = EmojjaController(presentsWindow: false, keyboard: keyboard, pasteboard: pasteboard, catalog: catalog)
        controller.open()
        controller.pasteKeepingOpen()
        await fulfillment(of: [keyboard.keepingOpenStarted], timeout: 2)
        XCTAssertTrue(controller.isOpen)
        XCTAssertEqual(pasteboard.string(forType: .string), "😀")

        controller.state.query = "fire"
        controller.choose(controller.state.position, paste: true)
        XCTAssertFalse(controller.isOpen)
        await fulfillment(of: [keyboard.closingOverlapped], timeout: 0.1)
        keyboard.finishKeepOpenPaste()
        await fulfillment(of: [keyboard.closingFinished], timeout: 2)
        XCTAssertEqual(pasteboard.string(forType: .string), "original")
    }

    func testArrowsMoveThroughTheGrid() {
        XCTAssertEqual(EmojjaPanel.move(keyCode: VirtualKey.left, flags: [], composing: false), .left)
        XCTAssertEqual(EmojjaPanel.move(keyCode: VirtualKey.down, flags: [], composing: false), .down)
        XCTAssertEqual(EmojjaPanel.move(keyCode: VirtualKey.down, flags: [.command], composing: false), .nextSection)
        XCTAssertEqual(EmojjaPanel.move(keyCode: VirtualKey.up, flags: [.command, .numericPad], composing: false), .previousSection)
        XCTAssertNil(EmojjaPanel.move(keyCode: VirtualKey.left, flags: [.option], composing: false))
        XCTAssertNil(EmojjaPanel.move(keyCode: VirtualKey.left, flags: [], composing: true))
        XCTAssertEqual(EmojjaPanel.move(keyCode: VirtualKey.right, flags: [.command], composing: false), .nextSection)
        XCTAssertEqual(EmojjaPanel.move(keyCode: VirtualKey.left, flags: [.command], composing: false), .previousSection)
        XCTAssertNil(EmojjaPanel.move(keyCode: VirtualKey.left, flags: [.command, .shift], composing: false))
    }

    func testListLoadsOnFirstOpen() {
        let controller = EmojjaController(presentsWindow: false, pasteboard: pasteboard)
        XCTAssertTrue(controller.state.sections.isEmpty)
        controller.open()
        XCTAssertEqual(controller.state.sections.first?.title, "Smileys & Emotion")
        XCTAssertEqual(controller.state.selected?.character, "😀")
    }

    func testCopyUsesSkinToneAndRecordsRecentlyUsed() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ting-emojja-" + UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("emojja-recent.json")
        let controller = EmojjaController(presentsWindow: false, recentsURL: url, pasteboard: pasteboard)
        var config = LauncherConfig()
        config.emojja.skinTone = .medium
        controller.configure(config)
        var toasts: [String] = []
        controller.onToast = { toasts.append($0) }

        controller.open()
        controller.state.query = "waving hand"
        XCTAssertEqual(controller.state.selected?.character, "👋")
        controller.choose(paste: false)
        XCTAssertFalse(controller.isOpen)
        XCTAssertEqual(pasteboard.string(forType: .string), "👋🏽")
        XCTAssertEqual(toasts, ["Copied 👋🏽"])

        // Recently used come first, without the tone; ⇧⌘⌫ forgets one.
        controller.open()
        XCTAssertEqual(controller.state.sections.first?.title, EmojjaSection.recentTitle)
        XCTAssertEqual(controller.state.selected?.character, "👋")
        controller.forgetSelected()
        XCTAssertEqual(controller.state.sections.first?.title, "Smileys & Emotion")
        controller.close()

        // The list is saved and read back by the next start.
        controller.open()
        controller.state.query = "fire"
        controller.choose(paste: false)
        await controller.pendingSave?.value
        XCTAssertEqual(try JSONDecoder().decode(RecentList.self, from: Data(contentsOf: url)).entries, ["🔥"])
        let next = EmojjaController(presentsWindow: false, recentsURL: url, pasteboard: pasteboard)
        XCTAssertEqual(next.state.recent, ["🔥"])
    }

    func testLaunchaListsEmojjaAndOpensIt() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ting-launcha-emojja-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }

        final class DummyOpener: LaunchaOpening {
            func openApp(at url: URL, name: String) async -> LaunchOutcome { .opened }
            func openFile(_ url: URL, name: String) async -> LaunchOutcome { .opened }
            func reveal(_ url: URL) -> LaunchOutcome { .revealed }
        }
        let model = LaunchaModel(
            opener: DummyOpener(),
            historyStore: LaunchaHistoryStore(url: dir.appendingPathComponent("history.json")),
            consent: LaunchaConsentStore(url: dir.appendingPathComponent("consent.json")),
            usageStore: LaunchaHistoryStore(url: dir.appendingPathComponent("usage.json")),
            lowkeySites: { [] },
            runningAppIDs: { LaunchaRunningApps() },
            makeServices: { _ in
                LaunchaModel.Services(index: LaunchaAppIndex(roots: []), spotlight: LaunchaSpotlight())
            }
        )
        var opened = false
        model.emojjaEnabled = true
        model.onOpenEmojja = { opened = true }
        model.open()
        model.query = "emoji"
        XCTAssertEqual(model.rows.first?.name, "Emoji & Symbols")
        model.query = "emojja"
        XCTAssertEqual(model.rows.first?.name, "Emoji & Symbols")
        _ = await model.activateSelection()
        XCTAssertTrue(opened)
    }

    func testOpeningAnotherLauncherClosesEmojja() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ting-emojja-model-" + UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        let model = AppModel(presentsWindows: false, store: ConfigStore(url: dir.appendingPathComponent("config.json")))
        model.update { $0.clipbawd.enabled = true }
        model.openEmojja()
        XCTAssertTrue(model.emojja.isOpen)
        model.openClipbawd()
        XCTAssertFalse(model.emojja.isOpen)
    }
}

@MainActor
final class EmojjaLayoutTests: XCTestCase {
    func testGridAndGroupBarFitInsideTheCard() {
        let columns = CGFloat(EmojjaState.columns)
        XCTAssertLessThanOrEqual(EmojjaLayout.cell.width * columns + EmojjaLayout.spacing * (columns - 1), EmojjaLayout.contentWidth)
        XCTAssertGreaterThanOrEqual(EmojjaLayout.cell.width, 44)
        // Every group plus Recently used.
        let groups = EmojjaCatalog.shared.groups.count + 1
        let width = EmojjaLayout.groupWidth(count: groups)
        XCTAssertLessThanOrEqual(width * CGFloat(groups) + EmojjaLayout.spacing * CGFloat(groups - 1), EmojjaLayout.contentWidth)
        XCTAssertGreaterThanOrEqual(width, 24)
    }
}
