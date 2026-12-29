import BobukCore
import AppKit
import SwiftUI
import SwiftKeyCore
import BobukSystem

struct HoverRowStyle: ButtonStyle {
    var cornerRadius: CGFloat = 6

    func makeBody(configuration: Configuration) -> some View {
        HoverRow(configuration: configuration, cornerRadius: cornerRadius)
    }

    private struct HoverRow: View {
        let configuration: Configuration
        let cornerRadius: CGFloat
        @State private var hovering = false

        var body: some View {
            configuration.label
                .background(RoundedRectangle(cornerRadius: cornerRadius)
                    .fill(Color.primary.opacity(configuration.isPressed ? 0.14 : hovering ? 0.06 : 0)))
                .onHover { hovering = $0 }
        }
    }
}

/// The icon of a micro-app: its emoji or letter, its SF Symbol, or the terminal symbol when it
/// has none or macOS does not know the symbol name. The caller gives the colour of a symbol or a letter.
struct MicroIconView: View {
    let icon: MicroIcon?
    /// At the standard text size; the panel text scale enlarges it.
    var size: CGFloat = 16
    @Environment(\.panelTextScale) private var scale

    var body: some View {
        Group {
            switch icon {
            case .glyph(let text)?:
                Text(text).scaledFont(size: size * 0.85).lineLimit(1).minimumScaleFactor(0.5)
            case .symbol(let name)? where NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil:
                Image(systemName: name).resizable().scaledToFit()
            default:
                Image(systemName: MicroIcon.defaultSymbol).resizable().scaledToFit()
            }
        }
        .frame(width: size * scale, height: size * scale)
        .accessibilityHidden(true)
    }
}

@MainActor
enum AppIcons {
    private static var cache: [String: NSImage] = [:]
    private static var missing: Set<String> = []

    static func icon(_ bundleID: String) -> NSImage? {
        if let cached = cache[bundleID] { return cached }
        guard !missing.contains(bundleID) else { return nil }
        guard let url = ActionRunner.appURL(bundleID) else {
            missing.insert(bundleID)
            return nil
        }
        let image = NSWorkspace.shared.icon(forFile: url.path)
        cache[bundleID] = image
        return image
    }
}

extension TingPanel {
    var symbol: String {
        switch self {
        case .launcha: "magnifyingglass"
        case .clipbawd: "list.clipboard"
        case .schedule: "calendar"
        case .chatta: "sparkles"
        case .emojja: "face.smiling"
        case .windows: "macwindow.on.rectangle"
        }
    }
}
