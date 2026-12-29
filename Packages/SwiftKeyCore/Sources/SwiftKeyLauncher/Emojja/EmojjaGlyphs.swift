import BobukCore
// Which emoji and symbols this Mac's fonts draw. Emojja ships the newest Unicode list; an older
// macOS lacks the newest emoji, and Emojja hides them instead of showing empty boxes.
import CoreText
import Foundation
import SwiftKeyCore

enum EmojjaGlyphs {
    /// The catalog without what the system fonts cannot draw. About 50 ms for the whole list:
    /// call it off the main thread.
    static func supported(_ catalog: EmojjaCatalog) -> EmojjaCatalog {
        guard let font = CTFontCreateUIFontForLanguage(.system, 20, nil) else { return catalog }
        return catalog.filtered { renders($0, font: font) }
    }

    /// No part falls back to the LastResort font (an empty box), and a sequence draws as one
    /// picture: one glyph, or fewer glyphs than its visible parts. An unknown sequence (a newer
    /// family, an unknown flag) draws each part on its own. Couples draw as two glyphs here.
    static func renders(_ text: String, font: CTFont) -> Bool {
        let visible = text.unicodeScalars.filter { !isInvisible($0) }.count
        let string = NSAttributedString(string: text, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
        let line = CTLineCreateWithAttributedString(string)
        let glyphs = CTLineGetGlyphCount(line)
        guard glyphs > 0, visible <= 1 ? glyphs == 1 : glyphs < visible else { return false }
        for case let run as CTRun in CTLineGetGlyphRuns(line) as NSArray {
            let attributes = CTRunGetAttributes(run) as NSDictionary
            guard let value = attributes[kCTFontAttributeName], CFGetTypeID(value as CFTypeRef) == CTFontGetTypeID() else { continue }
            if CTFontCopyPostScriptName(value as! CTFont) as String == "LastResort" { return false }
        }
        return true
    }

    /// Zero-width joiner, variation selectors and tag characters (subdivision flags).
    private static func isInvisible(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x200D, 0xFE0E, 0xFE0F, 0xE0020...0xE007F: true
        default: false
        }
    }
}
