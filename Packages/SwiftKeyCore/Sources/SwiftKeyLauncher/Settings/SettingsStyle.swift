import AppKit
import BobukCore
import SwiftUI

/// Preferences typography is deliberately quieter than launcher chrome, but not tiny or pale.
struct SettingsSectionTitle: View {
    let title: String
    init(_ title: String) { self.title = title }

    var body: some View {
        Text(title)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.primary)
            .textCase(nil)
            .accessibilityAddTraits(.isHeader)
    }
}

/// Keep the consequence or purpose with its switch, not in a separate pale form row.
struct SettingsToggle: View {
    let title: String
    let detail: String
    @Binding var isOn: Bool

    init(_ title: String, detail: String, isOn: Binding<Bool>) {
        self.title = title
        self.detail = detail
        _isOn = isOn
    }

    var body: some View {
        Toggle(isOn: $isOn) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 13))
                Text(detail)
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 3)
        }
        .accessibilityLabel(title)
        .accessibilityHint(detail)
    }
}

/// A number with its unit, then the stepper arrows, so values line up at the trailing edge
/// as they do in System Settings.
struct SettingsStepper<Value: Strideable>: View {
    let title: String
    @Binding var value: Value
    let range: ClosedRange<Value>
    let step: Value.Stride
    let display: String

    init(_ title: String, value: Binding<Value>, in range: ClosedRange<Value>, step: Value.Stride,
         display: String) {
        self.title = title
        _value = value
        self.range = range
        self.step = step
        self.display = display
    }

    var body: some View {
        HStack(spacing: 6) {
            Text(display).monospacedDigit().foregroundStyle(.secondary)
            Stepper(title, value: $value, in: range, step: step)
                .labelsHidden()
                .accessibilityValue(display)
        }
    }
}

extension View {
    func toolSettingsForm() -> some View {
        formStyle(.grouped)
    }
}

/// How much room a shortcut recorder takes: a form row, a table cell, or a setup screen.
public enum ShortcutFieldSize: Sendable {
    case regular, small, large

    var fontSize: CGFloat { switch self { case .regular: 13; case .small: 11; case .large: 20 } }
    var height: CGFloat { switch self { case .regular: 24; case .small: 20; case .large: 56 } }
    var padding: CGFloat { switch self { case .regular: 8; case .small: 6; case .large: 16 } }
    var radius: CGFloat { switch self { case .regular: 6; case .small: 5; case .large: 10 } }
}

public extension View {
    /// The look every shortcut recorder shares: a text-field-like box in the system font,
    /// outlined in the accent colour while it listens for keys.
    func shortcutFieldChrome(recording: Bool, size: ShortcutFieldSize = .regular) -> some View {
        modifier(ShortcutFieldChrome(recording: recording, size: size))
    }
}

private struct ShortcutFieldChrome: ViewModifier {
    let recording: Bool
    let size: ShortcutFieldSize
    @Environment(\.isEnabled) private var isEnabled

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: size.radius, style: .continuous)
        content
            .font(.system(size: size.fontSize, weight: size == .large ? .medium : .regular))
            .lineLimit(1)
            .padding(.horizontal, size.padding)
            .frame(height: size.height)
            .contentShape(shape)
            .background(Color(nsColor: .controlBackgroundColor).opacity(isEnabled ? 1 : 0.5), in: shape)
            .overlay(shape.strokeBorder(recording ? Color.accentColor : Color(nsColor: .separatorColor),
                                        lineWidth: recording ? 2 : 1))
            .opacity(isEnabled ? 1 : 0.6)
    }
}
