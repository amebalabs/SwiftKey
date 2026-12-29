import AppKit
import SwiftUI

/// The material, border and corner treatment of SwiftKey's original search and micro-app panels.
/// The NSPanel owns the outer shadow and the empty space around the content.
extension View {
    func swiftKeyPanel() -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return background(.thinMaterial, in: shape)
            .overlay(shape.strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5))
            .windowShadowFollowsSize()
    }
}

struct PanelSearchBar<Field: View>: View {
    var symbol: String = "magnifyingglass"
    var settings: (() -> Void)?
    @ViewBuilder let field: Field
    @Environment(\.panelTextScale) private var scale

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 17 * scale, weight: .medium))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            field
            if let settings { PanelSettingsButton(action: settings) }
        }
        .padding(.horizontal, 16)
        .frame(height: 52 * scale)
    }
}

struct PanelSettingsButton: View {
    let action: () -> Void

    var body: some View {
        Button("Settings…", systemImage: "gearshape", action: action)
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .focusable(false)
            .help("Settings (⌘,)")
    }
}

struct PanelResultRow<Content: View>: View {
    let selected: Bool
    var height: CGFloat = 40
    @ViewBuilder let content: Content
    @Environment(\.panelTextScale) private var scale
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiate
    @State private var hovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        content
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: height * scale, alignment: .leading)
            .background(selected ? Color.accentColor.opacity(0.20) : Color.primary.opacity(hovered ? 0.065 : 0), in: shape)
            .overlay { if selected && differentiate { shape.strokeBorder(Color.primary, lineWidth: 1) } }
            .contentShape(Rectangle())
            .onHover { hovered = $0 }
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Keep shortcut reminders compact and drop trailing hints first on narrow panels.
struct PanelCommands: View {
    let hints: [ShortcutHint]
    var settings: (() -> Void)?

    var body: some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 12) {
                ViewThatFits(in: .horizontal) {
                    ForEach((1...max(1, hints.count)).reversed(), id: \.self) { count in
                        HStack(spacing: 14) {
                            ForEach(hints.prefix(count)) { hint in
                                Text("\(hint.keys) \(hint.action)").fixedSize()
                            }
                        }
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
                Spacer(minLength: 0)
                if let settings { PanelSettingsButton(action: settings) }
            }
            .padding(.vertical, 8)
            .padding(.horizontal, 8)
        }
    }
}
