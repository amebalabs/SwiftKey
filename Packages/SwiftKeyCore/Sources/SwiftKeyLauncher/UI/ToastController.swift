import AppKit
import SwiftUI

@MainActor
final class ToastController {
    private var panel: LauncherPanel?
    private var dismissal: Task<Void, Never>?
    var isVisible: Bool { panel?.isVisible == true }

    func show(_ message: String, duration: TimeInterval = 3) {
        hide()
        let window = panel ?? LauncherPanel(contentRect: .zero, kind: .hud)
        panel = window
        let view = NSHostingView(rootView:
            Text(message).font(.callout).multilineTextAlignment(.center)
                .frame(maxWidth: 400).padding(.horizontal, 16).padding(.vertical, 10)
                .background(.regularMaterial, in: Capsule()).padding(8)
                .accessibilityAddTraits(.updatesFrequently))
        window.contentView = view
        window.place(size: view.fittingSize, anchor: .top(inset: 80), margin: 0, display: true)
        window.orderFrontRegardless()
        dismissal = Task { [weak self] in
            try? await Task.sleep(for: .seconds(duration))
            if !Task.isCancelled { self?.hide() }
        }
    }

    func hide() {
        dismissal?.cancel()
        panel?.orderOut(nil)
    }
}
