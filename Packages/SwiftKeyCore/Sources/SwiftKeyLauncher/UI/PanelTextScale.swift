import AppKit
import Observation
import SwiftUI
import BobukCore
import BobukSystem

/// `textScale` from launcher.json: the text size of Search, Clipboard History and My Schedule.
/// Their root views set it as `panelTextScale`, and their widths follow it.
@MainActor @Observable final class PanelTextScale {
    static let shared = PanelTextScale()
    var value: CGFloat = 1
}

extension View {
    /// The panel text scale of launcher.json, on a panel's root view.
    func scaledPanelText() -> some View { modifier(PanelScaleModifier()) }
}

private struct PanelScaleModifier: ViewModifier {
    func body(content: Content) -> some View {
        content.environment(\.panelTextScale, PanelTextScale.shared.value)
    }
}

extension PanelTextScale {
    /// Saves a scale changed by ⌘+ / ⌘− / ⌘0 to launcher.json.
    static var save: ((Double) -> Void)?

    /// ⌘+ (also ⌘=), ⌘− and ⌘0 on any keyboard layout and the keypad: 1, -1, or 0 for 100%;
    /// nil for any other key.
    static func zoomSteps(_ event: NSEvent) -> Int? {
        guard event.type == .keyDown else { return nil }
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        guard flags == .command || flags == [.command, .shift] else { return nil }
        switch event.keyCode {
        case 69: return 1 // keypad +
        case 78: return -1 // keypad −
        case 82: return 0 // keypad 0
        default: break
        }
        switch KeyTranslator.latin(event.keyCode) {
        case "=", "+": return 1
        case "-": return -1
        case "0": return 0
        default: return nil
        }
    }

    /// One step larger or smaller, or 100% for 0; at once, and saved.
    func zoom(_ steps: Int) {
        let next = steps == 0 ? ChatTextScale.standard : ChatTextScale.stepped(Double(value), by: steps)
        guard CGFloat(next) != value else { return }
        value = CGFloat(next)
        Self.save?(next)
    }
}
