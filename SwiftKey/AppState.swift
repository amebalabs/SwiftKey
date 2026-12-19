import SwiftUI

final class MenuState: ObservableObject {
    @Published var rootMenu: [MenuItem] = []
    @Published private(set) var menuStack: [[MenuItem]] = []
    @Published private(set) var breadcrumbs: [String] = []
    /// The keys of the entered groups, one per `menuStack` level.
    private(set) var keyPath: [String] = []
    @Published private(set) var selectedID: UUID?

    @Published private(set) var selectedEventID: String?

    // The optional calendar shares a single selection with the root menu.
    func moveSelection(by delta: Int, events: [String] = [], above: Bool = false, jump: Bool = false) {
        let items = visibleMenu
        let count = items.count + events.count
        guard count > 0 else { return }
        let eventStart = above ? 0 : items.count
        let itemStart = above ? events.count : 0
        let current = events.firstIndex(where: { $0 == selectedEventID }).map { eventStart + $0 }
            ?? items.firstIndex(where: { $0.id == selectedID }).map { itemStart + $0 }
        let next = jump ? (delta < 0 || items.isEmpty || events.isEmpty ? 0 : max(eventStart, itemStart))
            : ((current ?? (delta > 0 ? -1 : 0)) + count + delta) % count
        if events.indices.contains(next - eventStart) {
            selectedEventID = events[next - eventStart]
            selectedID = nil
            hint = nil
        } else {
            selectedEventID = nil
            let item = items[next - itemStart]
            selectedID = item.id
            hint = item.title + "  ↩"
        }
    }

    func clearEventSelection() { selectedEventID = nil }

    var selectedItem: MenuItem? { visibleMenu.first { $0.id == selectedID } }
    @Published var currentKey: String?
    @Published var lastExecutedAction: (() -> Void)? = nil
    @Published var lastActionTime: Date? = nil
    /// A short note shown in place of the breadcrumbs until the next key, such as
    /// "Press g to run Git Pull" after a deep link.
    @Published var hint: String?

    func reset() {
        selectedID = nil
        selectedEventID = nil
        menuStack = []
        breadcrumbs = []
        keyPath = []
        hint = nil
    }

    /// Enters a group: its key, the title shown in the breadcrumbs, and its items.
    func push(key: String, title: String, items: [MenuItem]) {
        selectedID = nil
        selectedEventID = nil
        keyPath.append(key)
        breadcrumbs.append(title)
        menuStack.append(items)
    }

    /// Leaves the current group. Does nothing at the top level.
    func pop() {
        selectedID = nil
        selectedEventID = nil
        guard !menuStack.isEmpty else { return }
        menuStack.removeLast()
        if !breadcrumbs.isEmpty { breadcrumbs.removeLast() }
        if !keyPath.isEmpty { keyPath.removeLast() }
    }

    // Returns the current menu (raw, including hidden items)
    var currentMenu: [MenuItem] {
        menuStack.last ?? rootMenu
    }

    // Returns menu items that should be visible in the UI
    var visibleMenu: [MenuItem] {
        let menu = currentMenu

        // Special case: if there's only one item in the menu and it's hidden,
        // we should still show it in overlay mode
        if menu.count == 1 && menu[0].hidden == true && !breadcrumbs.isEmpty {
            return menu
        }

        // Normal case: filter out hidden items
        return menu.filter { $0.hidden != true }
    }

    var isCurrentMenuSticky: Bool {
        guard let lastKey = currentKey else { return false }
        return currentMenu.first(where: { $0.key == lastKey })?.sticky ?? false
    }

    var breadcrumbText: String {
        breadcrumbs.isEmpty ? "Home" : "Home > " + breadcrumbs.joined(separator: " > ")
    }

    /// Checks if the current menu consists of a single dynamic menu item
    var hasSingleDynamicMenuItem: Bool {
        let menu = currentMenu
        return menu.count == 1 &&
            menu[0].action?.hasPrefix("dynamic://") == true &&
            menu[0].submenu == nil
    }

    /// Returns the single dynamic menu item if it exists
    var singleDynamicMenuItem: MenuItem? {
        guard hasSingleDynamicMenuItem else { return nil }
        return currentMenu.first
    }
}
