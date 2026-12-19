import AppKit
import SwiftKeyCore
import SwiftKeyLauncher
import SwiftUI

/// Shared by the Settings scene, menu bar shortcuts and the launcher panels.
@MainActor @Observable
final class SettingsDestination {
    struct Location: Equatable {
        let page: SettingsPage
        var section: String?
    }

    private let defaults: UserDefaults
    private static let lastPageKey = "SettingsLastPage"
    private(set) var current: Location
    private var previous: [Location] = []
    private var next: [Location] = []
    private(set) var request = 0
    var query = ""
    var canGoBack: Bool { !previous.isEmpty }
    var canGoForward: Bool { !next.isEmpty }

    init(defaults: UserDefaults = AppPaths.defaults) {
        self.defaults = defaults
        let value = defaults.string(forKey: Self.lastPageKey)
        let saved = value == "bindings" ? .editor : value.flatMap(SettingsPage.init(rawValue:))
        current = Location(page: saved ?? .general)
    }

    func select(_ page: SettingsPage, section: String? = nil) {
        let location = Location(page: page, section: section)
        if current != location {
            previous.append(current)
            next.removeAll()
        }
        show(location)
    }

    func back() {
        guard let location = previous.popLast() else { return }
        next.append(current)
        show(location)
    }

    func forward() {
        guard let location = next.popLast() else { return }
        previous.append(current)
        show(location)
    }

    private func show(_ location: Location) {
        query = ""
        current = location
        defaults.set(location.page.rawValue, forKey: Self.lastPageKey)
        request += 1
    }
}

struct SettingsView: View {
    @Bindable var destination: SettingsDestination
    @EnvironmentObject private var configManager: ConfigManager
    @EnvironmentObject private var approvalGate: ApprovalGate
    @FocusState private var searching: Bool
    @State private var columns = NavigationSplitViewVisibility.all

    private var page: SettingsPage { destination.current.page }
    private var results: [SettingsSearchItem] { SettingsCatalog.search(destination.query) }
    private var filtering: Bool { !destination.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        NavigationSplitView(columnVisibility: $columns) {
            ScrollViewReader { proxy in
                sidebar
                    .task(id: filtering ? nil : page) {
                        guard !filtering else { return }
                        await Task.yield()
                        if !Task.isCancelled { proxy.scrollTo(page.id) }
                    }
            }
            .searchable(text: $destination.query, placement: .sidebar, prompt: "Search settings")
            .searchFocused($searching)
            .onSubmit(of: .search) {
                if filtering, let result = results.first { open(result) }
            }
            .frame(minWidth: 208, idealWidth: 224)
            .navigationSplitViewColumnWidth(min: 208, ideal: 224, max: 275)
        } detail: {
            SettingsDetail(destination: destination, configManager: configManager, approvalGate: approvalGate)
                .background(Color(nsColor: .windowBackgroundColor))
                .navigationTitle(page.title)
                .toolbar {
                    ToolbarItemGroup(placement: .navigation) {
                        Button("Back", systemImage: "chevron.left", action: destination.back)
                            .keyboardShortcut("[", modifiers: .command)
                            .disabled(!destination.canGoBack)
                            .help("Back (⌘[)")
                        Button("Forward", systemImage: "chevron.right", action: destination.forward)
                            .keyboardShortcut("]", modifiers: .command)
                            .disabled(!destination.canGoForward)
                            .help("Forward (⌘])")
                    }
                }
        }
        .navigationSplitViewStyle(.balanced)
        .frame(minWidth: 910, idealWidth: 1000, minHeight: 590, idealHeight: 700)
        .background {
            Button("Find a Setting") {
                columns = .all
                Task { @MainActor in
                    await Task.yield()
                    searching = true
                }
            }
            .keyboardShortcut("f", modifiers: .command)
            .hidden()
        }
        .background(UnifiedToolbarWindow())
        .onChange(of: destination.request) { searching = false }
        .onDisappear { destination.query = "" }
    }

    private func open(_ result: SettingsSearchItem) {
        destination.select(result.page, section: result.id)
    }

    private var sidebar: some View {
        List(selection: Binding<String?>(
            get: { filtering ? nil : page.id },
            set: { id in
                guard let id else { return }
                if filtering, let result = results.first(where: { $0.id == id }) {
                    open(result)
                } else if let page = SettingsPage(rawValue: id) {
                    destination.select(page)
                }
            }
        )) {
            if filtering {
                ForEach(results) { result in
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(result.title).lineLimit(2)
                            Text(result.page.title).font(.caption).foregroundStyle(.secondary)
                        }
                    } icon: { SettingsIcon(page: result.page) }
                    .padding(.vertical, 3)
                    .tag(result.id)
                }
            } else {
                ForEach(SettingsPage.Group.allCases, id: \.self) { group in
                    // Sidebar section headings scroll with their rows, so a small window never
                    // pins a heading over the selection when following a search result.
                    Section(group.rawValue) {
                        ForEach(group.pages) { item in
                            Label {
                                Text(item.title)
                            } icon: { SettingsIcon(page: item) }
                            .tag(item.id)
                            .id(item.id)
                        }
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .accessibilityLabel("Settings")
        .overlay {
            if filtering && results.isEmpty {
                ContentUnavailableView("No Settings Found", systemImage: "magnifyingglass")
            }
        }
    }
}

/// The Settings scene gives its window the preference toolbar style, which stacks the title
/// above the toolbar items. A unified toolbar keeps the title, navigation buttons and the
/// sidebar toggle on one row beside the window controls, as System Settings does.
private struct UnifiedToolbarWindow: NSViewRepresentable {
    func makeNSView(context: Context) -> HostView { HostView() }
    func updateNSView(_ view: HostView, context: Context) { view.applyStyle() }

    final class HostView: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            applyStyle()
        }

        func applyStyle() {
            guard let window, window.toolbarStyle != .unified else { return }
            window.toolbarStyle = .unified
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

private struct SettingsIcon: View {
    let page: SettingsPage

    private var color: Color {
        switch page {
        case .general, .advanced: .gray
        case .appearance, .microApps: .purple
        case .search, .editor, .about: .blue
        case .chatta: .green
        case .quicklinks, .windows: .indigo
        case .clipbawd, .emojja: .orange
        case .snippets: .teal
        case .schedule: .red
        }
    }

    var body: some View {
        Image(systemName: page.symbol)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 20, height: 20)
            .background(color.gradient, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            .accessibilityHidden(true)
    }
}

private struct SettingsDetail: View {
    let destination: SettingsDestination
    // Keep the editor's draft and undo history alive as other pages come and go.
    @StateObject private var editor: ConfigEditorViewModel

    init(destination: SettingsDestination, configManager: ConfigManager, approvalGate: ApprovalGate) {
        self.destination = destination
        _editor = StateObject(wrappedValue: ConfigEditorViewModel(configManager: configManager, approvalGate: approvalGate))
    }

    var body: some View {
        let location = destination.current
        VStack(spacing: 0) {
            LauncherSettingsNotices()
            ScrollViewReader { proxy in
                detail(location)
                    .id(location.page)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .task(id: destination.request) {
                        guard let section = location.section else { return }
                        // Allow the grouped form and any expanded disclosure to complete layout.
                        await Task.yield()
                        if !Task.isCancelled { proxy.scrollTo(section, anchor: .top) }
                    }
            }
        }
    }

    @ViewBuilder private func detail(_ location: SettingsDestination.Location) -> some View {
        switch location.page {
        case .general: GeneralSettingsView()
        case .appearance: AppearanceSettingsView()
        case .search: LaunchaSettingsView()
        case .editor: ConfigEditorSettingsView(viewModel: editor)
        case .snippets: SnippetsSettingsView()
        case .about: AboutSettingsView()
        default: LauncherPreferences(.pane(location.page, target: location.section))
        }
    }
}
