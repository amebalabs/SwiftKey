import BobukCore
import Foundation

/// Console output as a terminal shows it (`output.terminal: true`): lines of styled runs and a cursor. Output is fed in pieces
/// as it comes (a piece may end inside an escape code or a UTF-8 character), and each piece costs only
/// its own length, so a step can redraw for as long as it runs.
///
/// Understood: SGR styles (`ESC[…m`), `\n`, `\r`, backspace, cursor moves (`ESC[nA` up, `B` down,
/// `C` right, `D` left, `E` next line, `F` previous line, `G` column, `H` or `f` row and column, rows
/// counted from the start of the output), erase in line (`ESC[nK`) and erase in display (`ESC[nJ`).
/// Every other escape sequence and control character is dropped. Two rules differ from a terminal, so
/// that the output reads well as text: after `\r` the next text replaces its whole line, and a clear
/// screen (`ESC[2J`, `ESC[3J`) also moves to the start.
public struct ConsoleScreen: Sendable {
    private struct Line: Sendable {
        var runs: [ConsoleRun] = []
        /// Unicode scalars on the line.
        var count = 0
        /// UTF-8 bytes on the line.
        var bytes = 0
        /// The style of the line break after the line, as it was written.
        var breakStyle = ConsoleStyle.plain
    }

    private enum State: Sendable {
        case ground
        /// After ESC.
        case escape
        /// After ESC and intermediate bytes, before the final byte.
        case escapeIntermediate
        case csi(parameters: String.UnicodeScalarView, intermediate: Bool)
        /// Inside an OSC, DCS, SOS, PM or APC string, dropped up to BEL, ST or `ESC \`.
        case controlString(afterEscape: Bool)
    }

    /// A cursor move goes no further right than this, or than the end of its line.
    private static let maxColumn = 1024
    private static let escape: Unicode.Scalar = "\u{1B}"
    /// `ESC ]` (OSC), `ESC P` (DCS), `ESC X` (SOS), `ESC ^` (PM), `ESC _` (APC): each starts a control string.
    private static let escStringIntroducers: Set<UInt32> = [0x5D, 0x50, 0x58, 0x5E, 0x5F]
    /// The one-character C1 forms of the same: DCS, SOS, OSC, PM, APC.
    private static let c1StringIntroducers: Set<UInt32> = [0x90, 0x98, 0x9D, 0x9E, 0x9F]

    private let limit: Int
    private var lines = [Line()]
    /// UTF-8 bytes of all lines and the line breaks between them.
    private var total = 0
    private var row = 0
    private var column = 0
    private var style = ConsoleStyle.plain
    private var state = State.ground
    /// After `\r`, the next text replaces the line; `\r\n` stays a line break.
    private var returned = false
    /// Printable text not yet written, so a run of text is written at once.
    private var pending = String.UnicodeScalarView()
    private var pendingCount = 0
    /// The start of a UTF-8 character that the last piece of bytes split.
    private var utf8Tail: [UInt8] = []
    /// Lines were dropped from the start, or text from the end, to stay within the limit.
    public private(set) var isCut = false

    /// `limit` is the most bytes of text kept: past it the oldest lines are dropped.
    public init(limit: Int = .max) {
        self.limit = limit
    }

    public mutating func feed(_ data: Data) {
        var bytes = utf8Tail + data
        let tail = MicroAppRunRules.incompleteUTF8Tail(bytes)
        utf8Tail = Array(bytes.suffix(tail))
        bytes.removeLast(tail)
        feed(String(decoding: bytes, as: UTF8.self))
    }

    public mutating func feed(_ text: String) {
        for scalar in text.unicodeScalars { consume(scalar) }
        flush()
    }

    /// The text as styled runs; adjacent runs of one style are merged, empty runs left out.
    public var runs: [ConsoleRun] {
        var result: [ConsoleRun] = []
        func add(_ run: ConsoleRun) {
            if let last = result.last, last.style == run.style {
                result[result.count - 1].text += run.text
            } else {
                result.append(run)
            }
        }
        for (k, line) in lines.enumerated() {
            line.runs.forEach(add)
            if k < lines.count - 1 { add(ConsoleRun("\n", line.breakStyle)) }
        }
        return result
    }

    /// The runs written back as text with SGR codes: `ConsoleText.parse` gives the same runs.
    public var text: String {
        var out = ""
        var current = ConsoleStyle.plain
        for run in runs {
            if run.style != current {
                out += Self.sgr(run.style)
                current = run.style
            }
            out += run.text
        }
        return out
    }

    // MARK: Input

    private mutating func consume(_ scalar: Unicode.Scalar) {
        switch state {
        case .ground:
            ground(scalar)
        case .escape:
            if scalar == "[" {
                state = .csi(parameters: String.UnicodeScalarView(), intermediate: false)
            } else if Self.escStringIntroducers.contains(scalar.value) {
                state = .controlString(afterEscape: false)
            } else if (0x20...0x2F).contains(scalar.value) {
                state = .escapeIntermediate
            } else {
                // The final byte, such as `ESC 7`: dropped with the sequence.
                state = .ground
            }
        case .escapeIntermediate:
            if !(0x20...0x2F).contains(scalar.value) { state = .ground }
        case .csi(var parameters, let intermediate):
            if !intermediate, (0x30...0x3F).contains(scalar.value) {
                parameters.append(scalar)
                state = .csi(parameters: parameters, intermediate: false)
            } else if (0x20...0x2F).contains(scalar.value) {
                state = .csi(parameters: parameters, intermediate: true)
            } else if (0x40...0x7E).contains(scalar.value) {
                state = .ground
                control(scalar, String(parameters))
            } else {
                // Not a CSI byte: the sequence ends and the character counts on its own.
                state = .ground
                ground(scalar)
            }
        case .controlString(let afterEscape):
            if afterEscape, scalar == "\\" {
                state = .ground
            } else if scalar == "\u{07}" || scalar.value == 0x9C {
                state = .ground
            } else {
                state = .controlString(afterEscape: scalar == Self.escape)
            }
        }
    }

    private mutating func ground(_ scalar: Unicode.Scalar) {
        let value = scalar.value
        let isControl = value < 0x20 || value == 0x7F || (0x80...0x9F).contains(value)
        if !isControl || scalar == "\t" {
            pending.append(scalar)
            pendingCount += 1
            return
        }
        flush()
        switch scalar {
        case Self.escape:
            state = .escape
        case "\u{9B}":
            state = .csi(parameters: String.UnicodeScalarView(), intermediate: false)
        case "\n":
            returned = false
            lines[row].breakStyle = style
            row += 1
            if row == lines.count {
                lines.append(Line())
                total += 1
                if total > limit { trim(keeping: limit) }
            }
            column = 0
        case "\r":
            returned = true
            column = 0
        case "\u{08}":
            column = max(0, column - 1)
        default:
            // Other control characters (bell) are dropped; C1 strings are dropped up to their end.
            if Self.c1StringIntroducers.contains(value) { state = .controlString(afterEscape: false) }
        }
    }

    /// A CSI sequence with final byte `final`.
    private mutating func control(_ final: Unicode.Scalar, _ parameters: String) {
        if final == "m" {
            ConsoleText.applySGR(parameters, to: &style)
            return
        }
        // A private sequence (`ESC[?25l`) changes nothing shown here.
        if let first = parameters.unicodeScalars.first, (0x3C...0x3F).contains(first.value) { return }
        let numbers = parameters.split(separator: ";", omittingEmptySubsequences: false).map { Int($0) }
        let first = numbers.first ?? nil
        let count = max(1, first ?? 1)
        switch final {
        case "A": row = max(0, row - count)
        case "B": row = min(lines.count - 1, row + count)
        case "C": moveColumn(to: column + count)
        case "D": moveColumn(to: column - count)
        case "E": row = min(lines.count - 1, row + count); column = 0
        case "F": row = max(0, row - count); column = 0
        case "G": moveColumn(to: count - 1)
        case "H", "f":
            row = min(lines.count - 1, count - 1)
            column = 0
            moveColumn(to: max(1, (numbers.count > 1 ? numbers[1] : nil) ?? 1) - 1)
        case "K":
            switch first ?? 0 {
            case 0: replace(row: row, from: column, to: .max, with: nil)
            case 1: blank(row: row, through: column)
            case 2: replace(row: row, from: 0, to: .max, with: nil)
            default: return
            }
        case "J":
            switch first ?? 0 {
            case 0:
                replace(row: row, from: column, to: .max, with: nil)
                total -= lines[(row + 1)...].reduce(0) { $0 + $1.bytes + 1 }
                lines.removeSubrange((row + 1)...)
            case 1:
                for r in 0..<row {
                    total -= lines[r].bytes
                    lines[r] = Line(breakStyle: lines[r].breakStyle)
                }
                blank(row: row, through: column)
            case 2, 3:
                // Also moves to the start, unlike a terminal: the text after it replaces all output.
                lines = [Line()]
                total = 0
                row = 0
                column = 0
            default: return
            }
        default:
            return
        }
        returned = false
    }

    private mutating func moveColumn(to target: Int) {
        column = max(0, min(target, max(Self.maxColumn, lines[row].count)))
    }

    /// Writes the pending text at the cursor, over what is there.
    private mutating func flush() {
        guard !pending.isEmpty else { return }
        let run = ConsoleRun(String(pending), style)
        let count = pendingCount
        let bytes = run.text.utf8.count
        pending = String.UnicodeScalarView()
        pendingCount = 0
        if returned {
            returned = false
            replace(row: row, from: 0, to: .max, with: nil)
        }
        if total + bytes > limit { trim(keeping: limit - bytes) }
        guard total + bytes <= limit else { isCut = true; return }
        replace(row: row, from: column, to: column + count, with: (run, count))
        column += count
    }

    /// Replaces the scalars `start..<end` of line `row` with `run`; a `start` past the end pads with spaces.
    private mutating func replace(row r: Int, from start: Int, to end: Int, with run: (ConsoleRun, Int)?) {
        var line = lines[r]
        let before = line.bytes
        if start > line.count {
            guard run != nil else { return }
            Self.append((ConsoleRun(String(repeating: " ", count: start - line.count)), start - line.count), to: &line)
        }
        if start == line.count {
            if let run { Self.append(run, to: &line) }
        } else {
            var result = Line(breakStyle: line.breakStyle)
            Self.slice(line.runs, 0, start).forEach { Self.append($0, to: &result) }
            if let run { Self.append(run, to: &result) }
            Self.slice(line.runs, min(end, line.count), line.count).forEach { Self.append($0, to: &result) }
            line = result
        }
        total += line.bytes - before
        lines[r] = line
    }

    /// Erase to the start of the line: the scalars up to and with the cursor become spaces.
    private mutating func blank(row r: Int, through end: Int) {
        let count = min(end + 1, lines[r].count)
        guard count > 0 else { return }
        replace(row: r, from: 0, to: count, with: (ConsoleRun(String(repeating: " ", count: count)), count))
    }

    /// Drops the oldest lines above the cursor until at most `room` bytes are left, with some spare
    /// so that it does not run on every write.
    private mutating func trim(keeping room: Int) {
        let target = max(0, room - room / 4)
        var drop = 0
        var dropped = 0
        while drop < row, total - dropped > target {
            dropped += lines[drop].bytes + 1
            drop += 1
        }
        guard drop > 0 else { return }
        lines.removeFirst(drop)
        total -= dropped
        row -= drop
        isCut = true
    }

    private static func append(_ piece: (ConsoleRun, Int), to line: inout Line) {
        let (run, count) = piece
        guard count > 0 else { return }
        if let last = line.runs.last, last.style == run.style {
            line.runs[line.runs.count - 1].text += run.text
        } else {
            line.runs.append(run)
        }
        line.count += count
        line.bytes += run.text.utf8.count
    }

    /// The scalars `from..<to` of `runs`, with their counts.
    private static func slice(_ runs: [ConsoleRun], _ from: Int, _ to: Int) -> [(ConsoleRun, Int)] {
        var result: [(ConsoleRun, Int)] = []
        var offset = 0
        for run in runs where offset < to {
            let scalars = run.text.unicodeScalars
            let count = scalars.count
            let a = max(from, offset)
            let b = min(to, offset + count)
            if a < b {
                let start = scalars.index(scalars.startIndex, offsetBy: a - offset)
                let end = scalars.index(start, offsetBy: b - a)
                result.append((ConsoleRun(String(scalars[start..<end]), run.style), b - a))
            }
            offset += count
        }
        return result
    }

    private static func sgr(_ style: ConsoleStyle) -> String {
        var codes = ["0"]
        if style.bold { codes.append("1") }
        if style.dim { codes.append("2") }
        if style.italic { codes.append("3") }
        if style.underline { codes.append("4") }
        if style.inverse { codes.append("7") }
        if style.strikethrough { codes.append("9") }
        if let color = style.foreground { codes.append(code(color, base: 30, bright: 90, extended: 38)) }
        if let color = style.background { codes.append(code(color, base: 40, bright: 100, extended: 48)) }
        return "\u{1B}[" + codes.joined(separator: ";") + "m"
    }

    private static func code(_ color: ConsoleColor, base: Int, bright: Int, extended: Int) -> String {
        switch color {
        case .basic(let n): return String(n < 8 ? base + n : bright + n - 8)
        case .palette(let n): return "\(extended);5;\(n)"
        case .rgb(let r, let g, let b): return "\(extended);2;\(r);\(g);\(b)"
        }
    }
}
