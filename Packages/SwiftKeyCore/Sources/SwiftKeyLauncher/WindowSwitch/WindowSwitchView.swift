import BobukCore
// The Switch Window card in the launcha style: a title, the search, the windows with their app
// icons, and the footer. Without Accessibility it explains why and offers SwiftKey's Accessibility window.
import AppKit
import SwiftUI
import SwiftKeyCore

struct WindowSwitchView: View {
    let state: WindowSwitchState
    let onChoose: (Int) -> Void
    let onDismiss: () -> Void
    let onRequestAccess: () -> Void
    var onOpenSettings: (() -> Void)? = nil

    var body: some View {
        ZStack(alignment: .top) {
            // A click beside the card closes the panel.
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture(perform: onDismiss)
            WindowSwitchCard(state: state, onDismiss: onDismiss, onChoose: onChoose, onRequestAccess: onRequestAccess, onOpenSettings: onOpenSettings)
                .padding(.top, 8)
        }
        .scaledPanelText()
    }
}

private struct WindowSwitchCard: View {
    @Bindable var state: WindowSwitchState
    let onDismiss: () -> Void
    let onChoose: (Int) -> Void
    let onRequestAccess: () -> Void
    let onOpenSettings: (() -> Void)?
    @Environment(\.panelTextScale) private var scale
    @State private var icons = LaunchaIconCache()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PanelSearchBar(symbol: state.showHeader ? "macwindow.on.rectangle" : "magnifyingglass", settings: onOpenSettings) {
                LaunchaSearchField(text: $state.query, placeholder: "Search open windows", focusToken: state.focusToken,
                                   onMove: { state.move(by: $0) },
                                   onSubmit: { if let index = state.selection { onChoose(index) } },
                                   onCancel: onDismiss, accessibilityLabel: "Search open windows",
                                   accessibilityHelp: "Use the arrow keys to choose a window. Press Return to switch.")
            }
            Divider()
            if state.needsAccess { accessNotice.padding(16) }
            else { results.padding(.horizontal, 20).padding(.bottom, 8) }
        }
        .frame(width: WindowSwitchController.cardWidth * scale)
        .swiftKeyPanel()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Switch Window")
    }

    private var accessNotice: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("SwiftKey needs Accessibility to list and switch windows", systemImage: "lock")
                .scaledFont(size: 13, weight: .medium)
                .fixedSize(horizontal: false, vertical: true)
            Text("Allow SwiftKey in Privacy & Security › Accessibility. The list appears here once access is on.")
                .scaledFont(size: 11.5)
                .foregroundStyle(Color.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("Allow Accessibility…", action: onRequestAccess)
                .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 14)
    }

    @ViewBuilder private var results: some View {
        if state.rows.isEmpty {
            Text(state.isLoading ? "Reading windows…"
                 : state.windows.isEmpty ? "No open windows." : "No window matches “\(state.query)”.")
                .scaledFont(size: 12)
                .foregroundStyle(Color.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 12)
                .accessibilityAddTraits(.updatesFrequently)
        } else {
            let query = FuzzyQuery(state.query)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(state.rows.enumerated()), id: \.element.id) { index, window in
                            WindowRow(window: window, query: query.isEmpty ? nil : query,
                                      selected: index == state.selection, icons: icons) { onChoose(index) }
                                .id(window.id)
                        }
                    }
                    .padding(.vertical, 4)
                }
                .scrollIndicators(.automatic)
                .frame(maxHeight: 400 * scale)
                .fixedSize(horizontal: false, vertical: true)
                .onChange(of: state.selection) { _, selection in
                    guard let selection, state.rows.indices.contains(selection) else { return }
                    proxy.scrollTo(state.rows[selection].id)
                }
            }
            .padding(.top, 8)
        }
    }
}

private struct WindowRow: View {
    let window: OpenWindow
    let query: FuzzyQuery?
    let selected: Bool
    let icons: LaunchaIconCache
    let action: () -> Void
    @Environment(\.panelTextScale) private var scale
    @State private var icon: NSImage?

    private var title: AttributedString {
        query.map { .highlighting(window.displayTitle, query: $0, color: .accentColor) } ?? AttributedString(window.displayTitle)
    }

    private var detail: String {
        window.isMinimized ? "\(window.appName) · minimized" : window.appName
    }

    var body: some View {
        Button(action: action) {
            PanelResultRow(selected: selected) {
                HStack(spacing: 10) {
                    Group {
                        if let icon {
                            Image(nsImage: icon).resizable().scaledToFit()
                        } else {
                            RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(0.06))
                        }
                    }
                    .frame(width: 24 * scale, height: 24 * scale)
                    .opacity(window.isMinimized || window.isOnOtherSpace ? 0.6 : 1)
                    .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(title).scaledFont(size: 13, weight: .medium)
                            .lineLimit(1).truncationMode(.middle)
                        Text(detail).scaledFont(size: 10.5).foregroundStyle(Color.secondary)
                            .lineLimit(1).truncationMode(.middle)
                    }
                    Spacer(minLength: 8)
                    if selected {
                        Image(systemName: "arrow.right").scaledFont(size: 10, weight: .semibold)
                            .foregroundStyle(Color.accentColor).accessibilityHidden(true)
                    }
                }
            }
        }
        .buttonStyle(.plain)
        .focusable(false)
        .help(window.isOnOtherSpace ? "Go to \(window.appName)" : "Switch to \(window.displayTitle)")
        .accessibilityLabel(window.isOnOtherSpace ? "\(window.appName), on another Space"
                            : "\(window.displayTitle), window of \(detail)")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityHint("Switches to the window")
        .task(id: window.pid) {
            guard let url = window.appURL else { return }
            icon = await icons.icon(for: url)
        }
    }
}
