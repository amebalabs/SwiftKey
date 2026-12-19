import BobukCore
import Foundation
import Testing
@testable import SwiftKeyCore

@Suite struct EmojjaTests {
    private let catalog = EmojjaCatalog.shared

    @Test func shippedListHasEmojiGroupsThenSymbolGroups() {
        #expect(catalog.groups.map(\.title) == [
            "Smileys & Emotion", "People & Body", "Animals & Nature", "Food & Drink", "Travel & Places",
            "Activities", "Objects", "Symbols", "Flags",
            "Keys", "Arrows", "Math", "Currency", "Punctuation", "Shapes", "Other",
        ])
        #expect(catalog.items.count > 2000)
        #expect(catalog.items.allSatisfy { !$0.name.isEmpty && ($0.tones.isEmpty || $0.tones.count == 5) })
        #expect(Set(catalog.items.map(\.character)).count == catalog.items.count)
        #expect(catalog.items.first?.character == "😀")
        #expect(catalog.item("⌘")?.name == "command")
        // Tone variants are never items of their own.
        #expect(catalog.item("👋🏽") == nil)
    }

    @Test func skinToneVariant() throws {
        let wave = try #require(catalog.item("👋"))
        #expect(wave.character(tone: .none) == "👋")
        #expect(wave.character(tone: .light) == "👋🏻")
        #expect(wave.character(tone: .medium) == "👋🏽")
        #expect(wave.character(tone: .dark) == "👋🏿")
        #expect(EmojjaSkinTone.allCases.map(\.sample) == EmojjaSkinTone.allCases.map(wave.character(tone:)))
        let grin = try #require(catalog.item("😀"))
        #expect(grin.character(tone: .dark) == "😀")
    }

    @Test func parsesGroupsAndSkipsMalformedLines() {
        let parsed = EmojjaCatalog(data: """
        |One
        a|first|x y|
        broken line
        b|second||b1 b2 b3 b4 b5
        |Empty
        |Two
        #️⃣|keycap: #||
        """)
        #expect(parsed.groups.map(\.title) == ["One", "Two"])
        #expect(parsed.groups[0].items.map(\.character) == ["a", "b"])
        #expect(parsed.item("b")?.tones.count == 5)
        #expect(parsed.item("#️⃣")?.group == "Two")
    }

    @Test func searchRanksNameThenKeywordsThenGroup() {
        #expect(catalog.search("cat").first?.character == "🐈")
        #expect(catalog.search("red heart").first?.name == "red heart")
        // Keywords: "cmd" is only a keyword of ⌘.
        #expect(catalog.search("cmd").first?.character == "⌘")
        // The group name finds the whole group after name and keyword matches.
        #expect(catalog.search("food & drink").contains { $0.character == "🍇" })
        // Wrong keyboard layout.
        #expect(catalog.search("сфе").first?.character == "🐈")
    }

    @Test func searchTypoOnlyWhenNothingMatchesAsTyped() {
        #expect(catalog.search("hapy").isEmpty == false)
        #expect(catalog.search("grinning").allSatisfy { $0.name.contains("grinning") || $0.keywords.contains("grinning") })
    }

    @Test func searchByCharacter() {
        #expect(catalog.search("→").map(\.character) == ["→"])
        #expect(catalog.search("👋🏽").map(\.character) == ["👋"])
    }

    @Test func recentFirstAmongEqualMatches() {
        let small = EmojjaCatalog(data: """
        |Fruit
        a|apple red||
        b|apple green||
        c|green apple||
        """)
        #expect(small.search("apple").map(\.character) == ["a", "b", "c"])
        #expect(small.search("apple", recent: ["b"]).map(\.character) == ["b", "a", "c"])
        // A better match still wins over a recent one.
        #expect(small.search("apple", recent: ["c"]).map(\.character) == ["a", "b", "c"])
    }

    @Test func sectionsWithoutQueryStartWithRecentlyUsed() {
        let recent = ["🔥", "not an emoji", "⌘"] + catalog.items.prefix(30).map(\.character)
        let sections = catalog.sections(query: "  ", recent: recent)
        #expect(sections.first?.title == EmojjaSection.recentTitle)
        #expect(sections.first?.items.count == EmojjaCatalog.recentLimit)
        #expect(sections.first?.items.prefix(2).map(\.character) == ["🔥", "⌘"])
        #expect(sections.dropFirst().map(\.title) == catalog.groups.map(\.title))
        #expect(catalog.sections(query: "", recent: []).first?.title == "Smileys & Emotion")
    }

    @Test func sectionsWithQuery() {
        #expect(catalog.sections(query: "cat", recent: []).map(\.title) == [EmojjaSection.resultsTitle])
        #expect(catalog.sections(query: "zzzzqqqq", recent: []).isEmpty)
    }

    @Test func gridMoves() {
        // Sections of 12, 0 (skipped) and 3 items in rows of 5.
        let grid = EmojjaGrid(counts: [12, 0, 3], columns: 5)
        typealias P = EmojjaGrid.Position
        #expect(grid.first == P(section: 0, index: 0))
        #expect(grid.move(P(section: 0, index: 0), .left) == P(section: 0, index: 0))
        #expect(grid.move(P(section: 0, index: 11), .right) == P(section: 2, index: 0))
        #expect(grid.move(P(section: 2, index: 0), .left) == P(section: 0, index: 11))
        #expect(grid.move(P(section: 0, index: 3), .down) == P(section: 0, index: 8))
        // Row 2 of section 0 has only 2 items: down from column 3 goes to its last item.
        #expect(grid.move(P(section: 0, index: 8), .down) == P(section: 0, index: 11))
        #expect(grid.move(P(section: 0, index: 11), .down) == P(section: 2, index: 1))
        #expect(grid.move(P(section: 0, index: 14 - 5), .down) == P(section: 0, index: 11))
        #expect(grid.move(P(section: 2, index: 2), .up) == P(section: 0, index: 11))
        #expect(grid.move(P(section: 2, index: 0), .up) == P(section: 0, index: 10))
        #expect(grid.move(P(section: 2, index: 2), .down) == P(section: 2, index: 2))
        #expect(grid.move(P(section: 0, index: 7), .nextSection) == P(section: 2, index: 0))
        #expect(grid.move(P(section: 2, index: 1), .previousSection) == P(section: 0, index: 0))
        #expect(grid.move(P(section: 0, index: 7), .previousSection) == P(section: 0, index: 0))
        #expect(grid.move(P(section: 2, index: 1), .nextSection) == P(section: 2, index: 1))
        #expect(EmojjaGrid(counts: [0], columns: 5).first == nil)
    }

    @Test func settingsDecodeEncode() throws {
        let empty = try LauncherConfigCodec.decode(Data("{}".utf8))
        #expect(empty.emojja == EmojjaSettings())
        #expect(empty.emojja.hotkey == nil)
        #expect(empty.emojja.skinTone == .none)

        let custom = try LauncherConfigCodec.decode(Data("""
        {"emojja": {"hotkey": "ctrl+option+e", "skinTone": "medium-dark"},
         "items": [{"key": "e", "label": "Emoji", "open": "emojja"}]}
        """.utf8))
        #expect(custom.emojja.hotkey == Hotkey(string: "ctrl+option+e"))
        #expect(custom.emojja.skinTone == .mediumDark)
        #expect(custom.items.first?.action == .open(.emojja))
        #expect(try LauncherConfigCodec.decode(LauncherConfigCodec.encode(custom)) == custom)

        let unknown = try LauncherConfigCodec.decode(Data(#"{"emojja": {"skinTone": "purple"}}"#.utf8))
        #expect(unknown.emojja.skinTone == .none)
    }

    @Test func hotkeyConflictsWithAnotherLauncher() throws {
        var config = LauncherConfig()
        config.leader = Hotkey(string: "f13")
        config.emojja.hotkey = Hotkey(string: "f13")
        #expect(LauncherConfigValidator.validate(config).contains { $0.kind == .emojjaHotkeyConflict })
        config.emojja.hotkey = Hotkey(string: "ctrl+option+e")
        #expect(HotkeyAssignments(config).launchers[.emojja] == Hotkey(string: "ctrl+option+e"))
        #expect(AppShortcutRules.reservedProblem(for: Hotkey(string: "ctrl+option+e")!, in: config) == .emojja)
    }
}

@Suite struct EmojjaFilterTests {
    @Test func filteredDropsWhatDoesNotRenderAndPartialTones() {
        let catalog = EmojjaCatalog(data: """
        |One
        a|first||
        b|second||b1 b2 b3 b4 b5
        c|third||c1 c2 c3 c4 c5
        |Two
        x|gone||
        """)
        let missing: Set<String> = ["a", "x", "c3"]
        let kept = catalog.filtered { !missing.contains($0) }
        #expect(kept.groups.map(\.title) == ["One"])
        #expect(kept.items.map(\.character) == ["b", "c"])
        #expect(kept.item("b")?.tones.count == 5)
        #expect(kept.item("c")?.tones.isEmpty == true)
        #expect(kept.item("c")?.character(tone: .medium) == "c")
        #expect(kept.search("third").map(\.character) == ["c"])
    }
}
