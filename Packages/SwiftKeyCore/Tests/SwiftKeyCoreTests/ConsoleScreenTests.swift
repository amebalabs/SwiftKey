import Foundation
import Testing
@testable import SwiftKeyCore

@Suite struct ConsoleScreenTests {
    static func runs(_ text: String) -> [ConsoleRun] {
        var screen = ConsoleScreen()
        screen.feed(text)
        return screen.runs
    }

    @Test(arguments: [
        // Cursor up, then the text writes over the line it reaches.
        ("a\nb\nc\n\u{1B}[2Ax\u{1B}[K\n", "a\nx\nc\n"),
        ("hello\u{1B}[5Dab", "abllo"),
        ("abcdef\u{1B}[3GX", "abXdef"),
        ("row1\nrow2\n\u{1B}[1;1Hnew\u{1B}[K", "new\nrow2\n"),
        ("one\ntwo\u{1B}[Fx", "xne\ntwo"),
        ("one\ntwo\u{1B}[A\u{1B}[Ex", "one\nxwo"),
        ("ab\u{1B}[3Cc", "ab   c"),
        // Erase to the end, to the start (spaces) and the whole line, which keeps the column.
        ("hello\u{1B}[3D\u{1B}[K", "he"),
        ("hello\u{1B}[3D\u{1B}[1K", "   lo"),
        ("hello\u{1B}[3D\u{1B}[2Kx", "  x"),
        // Erase below and above.
        ("a\nb\nc\u{1B}[2A\u{1B}[J", "a"),
        ("a\nb\nc\u{1B}[1J", "\n\n "),
        // A redraw of two rows with cursor up and erase line.
        ("Down 1\nUp 1\n\u{1B}[2A\u{1B}[KDown 2\n\u{1B}[KUp 2\n", "Down 2\nUp 2\n"),
        // Backspace moves left: a spinner stays one character.
        ("|\u{08}/\u{08}-\u{08}\\", "\\"),
        ("ab\u{08}c", "ac"),
        // Moves stop at the first and the last line.
        ("x\u{1B}[5Ay\u{1B}[9Bz", "xyz"),
        // A move does not reach far past the end of a line.
        ("\u{1B}[999999Cx", String(repeating: " ", count: 1024) + "x"),
        // A private sequence (hide the cursor) is not a cursor move.
        ("ab\u{1B}[?25lc", "abc"),
    ])
    func cursorAndEraseCodes(text: String, plain: String) {
        #expect(Self.runs(text).map(\.text).joined() == plain)
    }

    @Test func overwriteKeepsTheStylesAround() {
        #expect(Self.runs("\u{1B}[31mred\u{1B}[0m plain\u{1B}[4D\u{1B}[32mXY") == [
            ConsoleRun("red", ConsoleStyle(foreground: .basic(1))),
            ConsoleRun(" p"),
            ConsoleRun("XY", ConsoleStyle(foreground: .basic(2))),
            ConsoleRun("in"),
        ])
    }

    static let sample = "\u{1B}[1;36mHead\u{1B}[0m\n\u{1B}]0;title\u{07}10%\r\u{1B}[38;5;200m50%\u{1B}[0m\n"
        + "\u{1B}[48;2;1;2;3mbg\u{1B}[0m ключ ✓\n\u{1B}[2A\u{1B}[Kredrawn\u{1B}P\u{1B}x\u{1B}\\ end\u{9B}31mC1\n"
        + "\u{1B}[H\u{1B}[2J\u{1B}[2;3;4;7;9;95;104mframe\u{1B}(B\n\u{1B}[0m\tdone\u{1B}"

    @Test func feedingInPiecesShowsWhatFeedingAtOnceShows() {
        let whole = Self.runs(Self.sample)
        let scalars = Array(Self.sample.unicodeScalars)
        for cut in 0...scalars.count {
            var screen = ConsoleScreen()
            screen.feed(String(String.UnicodeScalarView(scalars[..<cut])))
            screen.feed(String(String.UnicodeScalarView(scalars[cut...])))
            #expect(screen.runs == whole, "cut at \(cut)")
        }
    }

    @Test func bytesSplitInsideACharacterAreJoined() {
        let bytes = Array("ключ ✓\n".utf8)
        for cut in 0...bytes.count {
            var screen = ConsoleScreen()
            screen.feed(Data(bytes[..<cut]))
            screen.feed(Data(bytes[cut...]))
            #expect(ConsoleText.plain(screen.text) == "ключ ✓\n", "cut at \(cut)")
        }
    }

    @Test func textParsesToTheSameRuns() {
        var screen = ConsoleScreen()
        screen.feed(Self.sample + "\n\u{1B}[1;2;3;4;7;9;38;2;9;8;7;48;5;17mall\u{1B}[0;91;41mbright")
        #expect(ConsoleText.parse(screen.text) == screen.runs)
        #expect(screen.runs.count > 3)
    }

    @Test func theOldestLinesGoPastTheLimit() {
        var screen = ConsoleScreen(limit: 10)
        screen.feed("1234\n5678\nabcd\n")
        #expect(!ConsoleText.plain(screen.text).contains("1234"))
        #expect(ConsoleText.plain(screen.text).hasSuffix("abcd\n"))
        #expect(screen.isCut)

        var redraw = ConsoleScreen(limit: 20)
        for i in 0..<1000 { redraw.feed("\u{1B}[H\u{1B}[2Jframe \(i)\n") }
        #expect(redraw.text == "frame 999\n")
        #expect(!redraw.isCut)
    }
}
