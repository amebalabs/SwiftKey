import BobukCore
import AppKit
import SwiftUI

extension View {
    /// For a card inside a larger see-through panel: macOS draws the window shadow from the card's pixels,
    /// so the shadow hugs the rounded card and never ends at the window edge. The shadow is cached, so it is
    /// redrawn whenever the card changes size.
    func windowShadowFollowsSize() -> some View {
        background { GeometryReader { proxy in WindowShadowInvalidator(size: proxy.size) } }
    }
}

private struct WindowShadowInvalidator: NSViewRepresentable {
    let size: CGSize

    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ view: NSView, context: Context) {
        // After this layout pass has drawn the new size.
        DispatchQueue.main.async { view.window?.invalidateShadow() }
    }
}
