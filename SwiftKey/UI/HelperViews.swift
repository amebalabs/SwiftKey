import SwiftUI

/// A view that displays a favicon within a styled background
struct StyledFaviconView: View {
    let image: Image
    let size: CGFloat
    
    var body: some View {
        ZStack {
            // Background oval shape
            RoundedRectangle(cornerRadius: size / 4)
                .fill(Color(.windowBackgroundColor).opacity(0.7))
                .frame(width: size, height: size)
                .shadow(color: Color.black.opacity(0.2), radius: 2, x: 0, y: 1)
            
            // Favicon image
            image
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: size * 0.75, height: size * 0.75)
        }
    }
}

struct ToggleView: View {
    let label: String
    let secondLabel: String
    @Binding var state: Bool
    let width: CGFloat

    var mainLabel: String {
        guard !label.isEmpty else { return "" }
        return "\(label):"
    }

    var body: some View {
        HStack {
            HStack {
                Spacer()
                Text(mainLabel)
            }.frame(width: width)
            Toggle("", isOn: $state)
            Text(secondLabel)
            Spacer()
        }
    }
}

struct BlinkingIndicator: View {
    @State private var opacity: Double = 1.0

    var body: some View {
        Circle()
            .frame(width: 8, height: 8)
            .foregroundColor(.white)
            .opacity(opacity)
            .onAppear {
                withAnimation(Animation.easeInOut(duration: 0.5).repeatForever(autoreverses: true)) {
                    opacity = 0
                }
            }
    }
}

struct OptionKeyModifier: ViewModifier {
    @Binding var isOptionKeyPressed: Bool
    @State private var monitor: Any?

    func body(content: Content) -> some View {
        content
            .onAppear {
                guard monitor == nil else { return }
                monitor = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged]) { event in
                    isOptionKeyPressed = event.modifierFlags.contains(.option)
                    return event
                }
            }
            .onDisappear {
                if let monitor { NSEvent.removeMonitor(monitor) }
                monitor = nil
            }
    }
}

extension View {
    func detectOptionKey(isPressed: Binding<Bool>) -> some View {
        modifier(OptionKeyModifier(isOptionKeyPressed: isPressed))
    }
}

/// The character of the active non-Latin keyboard layout for a menu key, shown small next to it,
/// so a person typing in Russian sees that "w" is the key labelled "ц". Shows nothing when the
/// active layout is the Latin one.
struct KeyHintView: View {
    let key: String
    var size: CGFloat = 10

    var body: some View {
        if let hint = KeyTranslator.localHint(forLatin: key) {
            Text(hint)
                .font(.system(size: size, weight: .regular))
                .opacity(0.6)
                .accessibilityLabel("\(hint) in the current keyboard layout")
        }
    }
}
