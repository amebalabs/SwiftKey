import Foundation
import BobukCore

/// Names of keys that can appear in a binding sequence:
/// the named keys "space", "return", "f1"..."f20" (always lower case), or one printable
/// character such as "a", "B", "7", "!" or "§". Single characters keep their case: "a" and "A"
/// are different keys (A is typed with Shift).
public enum SequenceKey {
    /// macOS virtual key codes of F1...F20 → "f1"..."f20".
    /// F1=122 F2=120 F3=99 F4=118 F5=96 F6=97 F7=98 F8=100 F9=101 F10=109
    /// F11=103 F12=111 F13=105 F14=107 F15=113 F16=106 F17=64 F18=79 F19=80 F20=90
    public static let functionKeyCodes: [UInt16: String] = [
        122: "f1", 120: "f2", 99: "f3", 118: "f4", 96: "f5", 97: "f6", 98: "f7", 100: "f8",
        101: "f9", 109: "f10", 103: "f11", 111: "f12", 105: "f13", 107: "f14", 113: "f15",
        106: "f16", 64: "f17", 79: "f18", 80: "f19", 90: "f20",
    ]


    /// True for a named key in lower case, or one printable character other than whitespace.
    public static func isValid(_ name: String) -> Bool {
        if isNamed(name) { return true }
        return isCharacter(name)
    }

    private static func isNamed(_ name: String) -> Bool {
        name.count > 1 && BobukCore.SequenceKey.isValid(name)
    }

    private static func isCharacter(_ name: String) -> Bool {
        guard name.count == 1, let character = name.first else { return false }
        return !character.isWhitespace && !character.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
    }

    /// Validates a key from the config. A single character is kept as it is ("A" stays "A");
    /// a single space is the space key; a longer name is a named key in any case
    /// ("Space" → "space", "F5" → "f5"). Returns nil for anything else ("", "ab", "f0", "f25", "badkey").
    public static func normalize(_ raw: String) -> String? {
        if raw == " " { return "space" }
        if isCharacter(raw) { return raw }
        let lower = raw.lowercased()
        return isNamed(lower) ? lower : nil
    }

    /// Label for UI: "space" → "␣", "return" → "↩", "f1" → "F1", other characters as they are.
    public static func display(_ name: String) -> String {
        switch name {
        case "space": return "␣"
        case "return": return "↩"
        default: return isNamed(name) ? BobukCore.SequenceKey.display(name) : name
        }
    }

    /// Spoken/plain label: "space" → "Space", "return" → "Return", "f1" → "F1", others as they are.
    public static func spoken(_ name: String) -> String {
        switch name {
        case "space": return "Space"
        case "return": return "Return"
        default: return isNamed(name) ? BobukCore.SequenceKey.spoken(name) : name
        }
    }

    /// Key name for a key press.
    /// keyCode 49 → "space"; 36 or 76 → "return"; F-key codes → "fN" (ignores `latin`).
    /// Otherwise `latin` (the character of the ASCII-capable layout with Shift applied, supplied
    /// by the app) when it is one printable character; else nil.
    public static func name(keyCode: UInt16, latin: String?) -> String? {
        switch keyCode {
        case 49: return "space"
        case 36, 76: return "return"
        default: break
        }
        if let function = functionKeyCodes[keyCode] { return function }
        guard let latin, isCharacter(latin) else { return BobukCore.SequenceKey.name(keyCode: keyCode, latin: nil).flatMap { isNamed($0) ? $0 : nil } }
        return latin
    }
}

public typealias ModifierKey = BobukCore.ModifierKey
public typealias ModifierSet = BobukCore.ModifierSet
public typealias KeyCodes = BobukCore.KeyCodes
public typealias Hotkey = BobukCore.Hotkey
public typealias ModifierTapDetector = BobukCore.ModifierTapDetector
public typealias KeyboardLayoutSwap = BobukCore.KeyboardLayoutSwap
