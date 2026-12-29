import BobukCore
// The Emojja grid: an AppKit collection view, which keeps only the cells on screen and reuses
// them while scrolling. A SwiftUI stack keeps every row it ever made: after a scroll through all
// groups that was about 80 MB of views that stayed for as long as SwiftKey ran.
import AppKit
import SwiftUI
import SwiftKeyCore

struct EmojjaGridColors: Equatable {
    var ink: NSColor
    var muted: NSColor
    var selection: NSColor
    var accent: NSColor
}

struct EmojjaGridView: NSViewRepresentable {
    let sections: [EmojjaSection]
    /// Changes whenever `sections` do, so the grid reloads only then.
    let revision: Int
    let tone: EmojjaSkinTone
    let selected: EmojjaGrid.Position?
    /// Show the selected item's group title at the top instead of scrolling only as far as needed.
    let revealsTitle: Bool
    let groupJumpRevision: Int
    let colors: EmojjaGridColors
    let onChoose: (EmojjaGrid.Position) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView { makeScrollView(coordinator: context.coordinator) }

    func makeScrollView(coordinator: Coordinator) -> NSScrollView {
        let layout = NSCollectionViewFlowLayout()
        layout.itemSize = EmojjaLayout.cell
        layout.minimumInteritemSpacing = EmojjaLayout.spacing
        layout.minimumLineSpacing = EmojjaLayout.spacing
        layout.headerReferenceSize = NSSize(width: EmojjaLayout.contentWidth, height: EmojjaHeaderView.height)
        layout.sectionInset = NSEdgeInsets(top: 0, left: EmojjaLayout.padding, bottom: 0, right: EmojjaLayout.padding)

        let collection = EmojjaCollectionView()
        collection.collectionViewLayout = layout
        collection.isSelectable = false
        collection.backgroundColors = [.clear]
        collection.dataSource = coordinator
        collection.register(EmojjaCellItem.self, forItemWithIdentifier: EmojjaCellItem.identifier)
        collection.register(EmojjaHeaderView.self, forSupplementaryViewOfKind: NSCollectionView.elementKindSectionHeader,
                            withIdentifier: EmojjaHeaderView.identifier)

        let scroll = OverlayScrollView()
        scroll.documentView = collection
        scroll.drawsBackground = false
        // Always an overlay scroller, in the gutter beside the grid: a legacy one would take the last column's room.
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.hasHorizontalScroller = false
        scroll.verticalScrollElasticity = .allowed
        coordinator.collection = collection
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) { update(scroll, coordinator: context.coordinator) }

    func update(_ scroll: NSScrollView, coordinator: Coordinator) {
        coordinator.onChoose = onChoose
        let groupJump = coordinator.groupJumpRevision != groupJumpRevision
        coordinator.groupJumpRevision = groupJumpRevision
        let reload = coordinator.revision != revision || coordinator.tone != tone || coordinator.colors != colors
        let previous = coordinator.selected
        coordinator.sections = sections
        coordinator.revision = revision
        coordinator.tone = tone
        coordinator.colors = colors
        coordinator.selected = selected
        guard let collection = coordinator.collection else { return }
        if reload {
            collection.reloadData()
        } else if previous != selected {
            coordinator.refresh([previous, selected].compactMap { $0 })
        }
        guard let selected, reload || previous != selected || groupJump else { return }
        coordinator.reveal(selected, title: revealsTitle, in: scroll)
    }

    @MainActor
    final class Coordinator: NSObject, NSCollectionViewDataSource {
        weak var collection: NSCollectionView?
        var sections: [EmojjaSection] = []
        var revision = -1
        var groupJumpRevision = 0
        var tone: EmojjaSkinTone = .none
        var selected: EmojjaGrid.Position?
        var colors = EmojjaGridColors(ink: .labelColor, muted: .secondaryLabelColor, selection: .selectedContentBackgroundColor, accent: .controlAccentColor)
        var onChoose: (EmojjaGrid.Position) -> Void = { _ in }

        func numberOfSections(in collectionView: NSCollectionView) -> Int { sections.count }

        func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int {
            sections[section].items.count
        }

        func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
            let item = collectionView.makeItem(withIdentifier: EmojjaCellItem.identifier, for: indexPath)
            configure(item, at: indexPath)
            return item
        }

        func collectionView(_ collectionView: NSCollectionView, viewForSupplementaryElementOfKind kind: NSCollectionView.SupplementaryElementKind,
                            at indexPath: IndexPath) -> NSView {
            let view = collectionView.makeSupplementaryView(ofKind: kind, withIdentifier: EmojjaHeaderView.identifier, for: indexPath)
            if let header = view as? EmojjaHeaderView {
                header.configure(title: sections[indexPath.section].title, color: colors.muted)
            }
            return view
        }

        private func configure(_ item: NSCollectionViewItem, at indexPath: IndexPath) {
            guard let cell = item as? EmojjaCellItem else { return }
            let position = EmojjaGrid.Position(section: indexPath.section, index: indexPath.item)
            let emoji = sections[indexPath.section].items[indexPath.item]
            cell.cell.configure(text: emoji.character(tone: tone), name: emoji.name, selected: position == selected, colors: colors)
            cell.cell.onClick = { [weak self] in self?.onChoose(position) }
        }

        /// Redraws the cells of `positions` that are on screen.
        func refresh(_ positions: [EmojjaGrid.Position]) {
            guard let collection else { return }
            for position in positions {
                let indexPath = IndexPath(item: position.index, section: position.section)
                if let item = collection.item(at: indexPath) { configure(item, at: indexPath) }
            }
        }

        /// `title`: the group's title goes to the top (a jump to a group); otherwise the grid scrolls
        /// only as far as needed, also when an arrow crosses into the next group.
        func reveal(_ position: EmojjaGrid.Position, title: Bool, in scroll: NSScrollView) {
            guard let collection, sections.indices.contains(position.section) else { return }
            collection.layoutSubtreeIfNeeded()
            let indexPath = IndexPath(item: position.index, section: position.section)
            if title,
               let header = collection.collectionViewLayout?.layoutAttributesForSupplementaryView(
                   ofKind: NSCollectionView.elementKindSectionHeader, at: IndexPath(item: 0, section: position.section)) {
                let maxY = max(0, collection.frame.height - scroll.contentView.bounds.height)
                scroll.contentView.scroll(to: NSPoint(x: 0, y: min(header.frame.minY, maxY)))
                scroll.reflectScrolledClipView(scroll.contentView)
            } else {
                collection.scrollToItems(at: [indexPath], scrollPosition: .nearestHorizontalEdge)
            }
        }
    }
}

/// Never takes the keyboard: typing stays in the search field.
/// Keeps an overlay scroller even when System Settings asks for scroll bars always shown.
private final class OverlayScrollView: NSScrollView {
    override var scrollerStyle: NSScroller.Style {
        get { .overlay }
        set { super.scrollerStyle = .overlay }
    }
}

private final class EmojjaCollectionView: NSCollectionView {
    override var acceptsFirstResponder: Bool { false }
}

final class EmojjaCellItem: NSCollectionViewItem {
    static let identifier = NSUserInterfaceItemIdentifier("EmojjaCell")
    let cell = EmojjaCellView()

    override func loadView() { view = cell }
}

/// One emoji: its character centred, a rounded highlight when selected.
final class EmojjaCellView: NSView {
    private var text = ""
    private var selected = false
    private var colors: EmojjaGridColors?
    var onClick: (() -> Void)?

    override var isFlipped: Bool { true }

    func configure(text: String, name: String, selected: Bool, colors: EmojjaGridColors) {
        guard text != self.text || selected != self.selected || colors != self.colors else { return }
        self.text = text
        self.selected = selected
        self.colors = colors
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(name)
        setAccessibilitySelected(selected)
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let colors else { return }
        if selected {
            let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.75, dy: 0.75), xRadius: 7, yRadius: 7)
            colors.selection.setFill()
            path.fill()
            colors.accent.setStroke()
            path.lineWidth = 1.5
            path.stroke()
        }
        let string = NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 26), .foregroundColor: colors.ink])
        let size = string.size()
        string.draw(at: NSPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2))
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {}

    override func mouseUp(with event: NSEvent) {
        guard bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        onClick?()
    }

    override func accessibilityPerformPress() -> Bool {
        onClick?()
        return onClick != nil
    }
}

/// A group's title above its emoji, in the style of `MonoLabel`.
final class EmojjaHeaderView: NSView, NSCollectionViewElement {
    static let identifier = NSUserInterfaceItemIdentifier("EmojjaHeader")
    static let height: CGFloat = 26
    private let label = NSTextField(labelWithString: "")

    override init(frame: NSRect) {
        super.init(frame: frame)
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: EmojjaLayout.padding + 2),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -5),
        ])
        setAccessibilityRole(.staticText)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func configure(title: String, color: NSColor) {
        label.attributedStringValue = NSAttributedString(string: title.uppercased(), attributes: [
            .font: NSFont.monospacedSystemFont(ofSize: 9.5, weight: .regular),
            .kern: 1.5,
            .foregroundColor: color,
        ])
        setAccessibilityLabel(title)
    }
}
