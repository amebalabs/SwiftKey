import BobukCore
import AppKit
import SwiftUI
import SwiftKeyCore

struct ClipbawdView: View {
    let state: ClipbawdState
    let onChoose: (_ id: Int?, _ paste: Bool) -> Void
    let onDismiss: () -> Void
    let onExclude: (ClipSource) -> Void
    var onOpenSettings: (() -> Void)? = nil

    var body: some View {
        ZStack(alignment: .top) {
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture(perform: onDismiss)
            ClipbawdCard(state: state, onChoose: onChoose, onDismiss: onDismiss,
                         onExclude: onExclude, onOpenSettings: onOpenSettings)
                .padding(.top, 8)
        }
        .scaledPanelText()
    }
}

private struct ClipbawdCard: View {
    @Bindable var state: ClipbawdState
    let onChoose: (_ id: Int?, _ paste: Bool) -> Void
    let onDismiss: () -> Void
    let onExclude: (ClipSource) -> Void
    let onOpenSettings: (() -> Void)?
    @Environment(\.panelTextScale) private var scale

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PanelSearchBar(symbol: state.showHeader ? "list.clipboard" : "magnifyingglass", settings: onOpenSettings) {
                searchBox
            }
            Divider()
            content.padding(.horizontal, 12).padding(.vertical, 8)
            PanelCommands(hints: [.init("↩", state.pastePlainText ? "Paste Plain Text" : "Paste"),
                                  .init("⇧↩", state.pastePlainText ? "Paste Original" : "Paste Plain Text"),
                                  .init("⌘↩", "Copy"), .init("⇧⌘⌫", "Remove")])
                .padding(.horizontal, 8)
        }
        .frame(width: min((ClipbawdPanel.width - 40) * scale, state.maxCardWidth))
        .swiftKeyPanel()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Clipboard History")
    }

    private var searchBox: some View {
        LaunchaSearchField(text: $state.query, placeholder: "Search the clipboard history",
                           focusToken: state.focusToken,
                           onMove: { state.move(by: $0) },
                           onSubmit: { onChoose(nil, true) },
                           onCancel: onDismiss,
                           accessibilityLabel: "Search the clipboard history",
                           accessibilityHelp: state.pastePlainText
                               ? "Up and down arrows choose an item. Return pastes it as plain text. Shift-Return pastes it with formatting. Command-Return copies it as plain text. Shift-Command-Delete removes it. Escape closes Clipboard History."
                               : "Up and down arrows choose an item. Return pastes it. Shift-Return pastes it as plain text. Command-Return copies it. Shift-Command-Delete removes it. Escape closes Clipboard History.")
    }

    @ViewBuilder private var content: some View {
        let results = state.results
        if results.isEmpty {
            Text(emptyMessage)
                .scaledFont(size: 12)
                .foregroundStyle(Color.secondary)
                .frame(maxWidth: .infinity, minHeight: 80, alignment: .center)
                .accessibilityAddTraits(.updatesFrequently)
        } else {
            let selected = results.first { $0.id == state.selectedID } ?? results.first
            HStack(alignment: .top, spacing: 14) {
                // The list's scroller sits in the gap before the divider, not over it.
                ClipList(results: results, selectedID: selected?.id, images: state.images, height: state.listHeight,
                         trailingGutter: 14, onSelect: { state.select($0) }, onChoose: { onChoose($0, true) })
                    .frame(width: 300 * scale)
                Rectangle().fill(Color(nsColor: .separatorColor).opacity(0.5)).frame(width: 0.75)
                if let selected {
                    ClipPreview(entry: selected, images: state.images, onExclude: onExclude)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                        .id(selected.id)
                }
            }
            .frame(height: state.listHeight)
        }
    }

    private var emptyMessage: String {
        if !state.isRecording { return "Recording is off. Turn it on in Settings › Clipboard History." }
        if !state.query.isEmpty { return "Nothing copied in this session matches." }
        return "Nothing copied yet in this session."
    }
}

// MARK: - List

private struct ClipList: View {
    let results: [ClipEntry]
    let selectedID: Int?
    let images: ClipImageCache
    let height: CGFloat
    /// How far the scroll view reaches past the column's trailing edge; its scroller sits there.
    let trailingGutter: CGFloat
    let onSelect: (Int) -> Void
    let onChoose: (Int) -> Void

    static let rowHeight = CGFloat(40)
    /// The rows reach this far past the column on each side, as they always have.
    private static let rowOverhang: CGFloat = 8
    /// The scroll view reaches the card's left edge.
    private static let leadingGutter: CGFloat = 20
    @Environment(\.panelTextScale) private var scale

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                LazyVStack(spacing: 0) {
                    ForEach(results) { entry in
                        ClipRow(entry: entry, selected: entry.id == selectedID, images: images) {
                            onSelect(entry.id)
                        }
                        .simultaneousGesture(TapGesture(count: 2).onEnded { onChoose(entry.id) })
                        .id(entry.id)
                    }
                }
                // Rows keep their place; the scroller sits in the gutter.
                .padding(.leading, Self.leadingGutter - Self.rowOverhang)
                .padding(.trailing, max(0, trailingGutter - Self.rowOverhang))
            }
            .scrollIndicators(CGFloat(results.count) * Self.rowHeight * scale > height ? .automatic : .never)
            .padding(.leading, -Self.leadingGutter)
            .padding(.trailing, -trailingGutter)
            .onChange(of: selectedID) {
                if let selectedID { proxy.scrollTo(selectedID) }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Clipboard history")
    }
}

private struct ClipRow: View {
    let entry: ClipEntry
    let selected: Bool
    let images: ClipImageCache
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            PanelResultRow(selected: selected) {
            HStack(spacing: 10) {
                ClipIcon(entry: entry, images: images, size: 24)
                VStack(alignment: .leading, spacing: 1) {
                    Text(entry.title.isEmpty ? " " : entry.title)
                        .scaledFont(size: 12.5, weight: .medium)
                        .lineLimit(1).truncationMode(.tail)
                    Text(ClipFormat.subtitle(entry))
                        .scaledFont(size: 10.5)
                        .foregroundStyle(Color.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                if entry.copyCount > 1 {
                    Text("×\(entry.copyCount)")
                        .scaledFont(size: 10, weight: .semibold, design: .monospaced)
                        .foregroundStyle(Color.accentColor)
                }
            }
            }

        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(ClipFormat.kindName(entry.content)): \(entry.title)")
        .accessibilityValue(ClipFormat.subtitle(entry))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityHint("Selects for preview. Return or double-click pastes into the app in front.")
    }
}

/// The icon of an item: a thumbnail, a Finder icon, a favicon, a color swatch or a symbol.
private struct ClipIcon: View {
    let entry: ClipEntry
    let images: ClipImageCache
    /// At the standard text size.
    let size: CGFloat
    @State private var image: NSImage?
    @Environment(\.panelTextScale) private var scale

    var body: some View {
        let size = size * scale
        return Group {
            switch entry.content {
            case .color(let hex):
                RoundedRectangle(cornerRadius: 5)
                    .fill(ClipFormat.color(hex) ?? .clear)
                    .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Color(nsColor: .separatorColor), lineWidth: 0.5))
            case .files(let files):
                Image(nsImage: images.fileIcon(for: files.first?.path ?? "/")).resizable().scaledToFit()
            default:
                if let image {
                    Image(nsImage: image).resizable().scaledToFill()
                        .frame(width: size, height: size)
                        .clipShape(RoundedRectangle(cornerRadius: 5))
                } else {
                    Image(systemName: ClipFormat.symbol(entry.content))
                        .scaledFont(size: size * 0.5, weight: .medium)
                        .foregroundStyle(Color.primary.opacity(0.75))
                        .frame(width: size, height: size)
                        .background(RoundedRectangle(cornerRadius: 5).fill(Color.primary.opacity(0.06)))
                }
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
        .task(id: entry.id * 31 + (entry.link?.icon?.count ?? 0)) {
            if let (data, key) = ClipFormat.iconData(entry) {
                image = await images.image(data, key: key, maxPixels: Int(size * 2))
            }
        }
    }
}

// MARK: - Preview

private struct ClipPreview: View {
    let entry: ClipEntry
    let images: ClipImageCache
    let onExclude: (ClipSource) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ClipContentPreview(entry: entry, images: images)
                .frame(maxWidth: .infinity, minHeight: 80, maxHeight: .infinity, alignment: .topLeading)
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 4) {
                ForEach(Array(ClipFormat.rows(entry).enumerated()), id: \.offset) { _, row in
                    GridRow {
                        Text(row.label).foregroundStyle(Color.secondary)
                        Text(row.value).lineLimit(2).truncationMode(.middle).textSelection(.enabled)
                    }
                }
            }
            .scaledFont(size: 11)
            .accessibilityElement(children: .combine)
            if let source = entry.source, source.bundleID != nil {
                Button {
                    onExclude(source)
                } label: {
                    Label("Never Keep from \(source.name)", systemImage: "hand.raised")
                }
                .buttonStyle(.bordered)
                .help("Removes the items of \(source.name) and never records it again. Undo in Settings › Clipboard History.")
            }
        }
    }
}

private struct ClipContentPreview: View {
    let entry: ClipEntry
    let images: ClipImageCache
    @State private var image: NSImage?

    var body: some View {
        Group {
            switch entry.content {
            case .text(let text, _):
                ScrollView(.vertical) {
                    Text(ClipMarkdown.highlight(String(text.prefix(20_000)) + (text.count > 20_000 ? "\n…" : "")))
                        .scaledFont(size: 12, design: .monospaced)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            case .link(let url):
                VStack(alignment: .leading, spacing: 8) {
                    if let title = entry.link?.title {
                        Text(title).scaledFont(size: 14, weight: .semibold).lineLimit(3)
                    }
                    Text(url).scaledFont(size: 12, design: .monospaced).foregroundStyle(Color.accentColor)
                        .lineLimit(4).truncationMode(.middle).textSelection(.enabled)
                    if let image { picture(image) }
                    if case .failed(let reason) = entry.link?.state {
                        Label(reason, systemImage: "exclamationmark.triangle").scaledFont(size: 11).foregroundStyle(Color.secondary)
                    } else if entry.link?.state == .loading {
                        ProgressView().controlSize(.small)
                    }
                }
            case .image, .video:
                if let image { picture(image) } else { Color.clear }
            case .files(let files):
                if let image {
                    picture(image)
                } else {
                    VStack(alignment: .leading, spacing: 6) {
                        Image(nsImage: images.fileIcon(for: files.first?.path ?? "/"))
                            .resizable().frame(width: 64, height: 64)
                        ScrollView(.vertical) {
                            VStack(alignment: .leading, spacing: 2) {
                                ForEach(Array(files.enumerated()), id: \.offset) { _, file in
                                    Text(file.name).scaledFont(size: 12).lineLimit(1).truncationMode(.middle)
                                }
                            }
                        }
                    }
                }
            case .color(let hex):
                RoundedRectangle(cornerRadius: 8)
                    .fill(ClipFormat.color(hex) ?? .clear)
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color(nsColor: .separatorColor), lineWidth: 0.5))
                    .frame(maxWidth: .infinity, maxHeight: 120)
            }
        }
        .task(id: entry.id * 31 + (entry.link?.imageData?.count ?? 0)) {
            let preview: NSImage?
            if case .files(let files) = entry.content {
                preview = await images.filePreview(files, maxPixels: 1024)
            } else if let (data, key) = ClipFormat.pictureData(entry) {
                preview = await images.image(data, key: key, maxPixels: 1024)
            } else {
                preview = nil
            }
            if !Task.isCancelled { image = preview }
        }
    }

    private func picture(_ image: NSImage) -> some View {
        Image(nsImage: image).resizable().scaledToFit()
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .accessibilityLabel("Image preview")
    }
}

// MARK: - Formatting

@MainActor
enum ClipFormat {
    private static let relative: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "en_US")
        formatter.unitsStyle = .short
        return formatter
    }()

    private static let time: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US")
        formatter.dateStyle = .none
        formatter.timeStyle = .medium
        return formatter
    }()

    static func ago(_ date: Date, now: Date = Date()) -> String {
        now.timeIntervalSince(date) < 5 ? "just now" : relative.localizedString(for: date, relativeTo: now)
    }

    static func subtitle(_ entry: ClipEntry) -> String {
        [entry.source?.name, ago(entry.lastCopied)].compactMap { $0 }.joined(separator: "  ·  ")
    }

    static func rows(_ entry: ClipEntry) -> [(label: String, value: String)] {
        var rows = ClipDetails.rows(for: entry)
        rows.append(("Source", entry.source?.name ?? "Unknown"))
        if entry.copyCount > 1 {
            rows.append(("Copied", "\(entry.copyCount) times"))
            rows.append(("First", "\(time.string(from: entry.firstCopied)), \(ago(entry.firstCopied))"))
            rows.append(("Last", "\(time.string(from: entry.lastCopied)), \(ago(entry.lastCopied))"))
        } else {
            rows.append(("Copied", "\(time.string(from: entry.lastCopied)), \(ago(entry.lastCopied))"))
        }
        return rows
    }

    static func kindName(_ content: ClipContent) -> String {
        switch content {
        case .text(_, let rich): rich ? "Rich text" : "Text"
        case .link: "Link"
        case .image: "Image"
        case .video: "Video"
        case .files(let files): files.count == 1 ? "File" : "Files"
        case .color: "Color"
        }
    }

    static func symbol(_ content: ClipContent) -> String {
        switch content {
        case .text(_, let rich): rich ? "doc.richtext" : "text.alignleft"
        case .link: "link"
        case .image: "photo"
        case .video: "video"
        case .files: "doc"
        case .color: "paintpalette"
        }
    }

    /// The small icon: an image's own picture or a link's favicon.
    static func iconData(_ entry: ClipEntry) -> (Data, String)? {
        switch entry.content {
        case .image: imageData(entry).map { ($0, "image-\(entry.id)") }
        case .video(let info): info.thumbnail.map { ($0, "video-\(entry.id)") }
        case .link: entry.link?.icon.map { ($0, "favicon-\(entry.id)") }
        default: nil
        }
    }

    /// The large picture of the preview: an image, or the image a link points to.
    static func pictureData(_ entry: ClipEntry) -> (Data, String)? {
        switch entry.content {
        case .image: imageData(entry).map { ($0, "image-\(entry.id)") }
        case .video(let info): info.thumbnail.map { ($0, "video-\(entry.id)") }
        case .link: entry.link?.imageData.map { ($0, "link-\(entry.id)") }
        default: nil
        }
    }

    private static func imageData(_ entry: ClipEntry) -> Data? {
        let types = [ClipboardTypes.png, ClipboardTypes.jpeg, ClipboardTypes.tiff]
        return types.lazy.compactMap { type in entry.representations.first { $0.type == type }?.data }.first
    }

    /// `#RGB`, `#RRGGBB` or `#RRGGBBAA`.
    static func color(_ hex: String) -> Color? {
        var digits = String(hex.dropFirst())
        if digits.count == 3 { digits = digits.map { "\($0)\($0)" }.joined() }
        if digits.count == 6 { digits += "FF" }
        guard digits.count == 8, let value = UInt32(digits, radix: 16) else { return nil }
        return Color(.sRGB, red: Double((value >> 24) & 0xFF) / 255, green: Double((value >> 16) & 0xFF) / 255,
                     blue: Double((value >> 8) & 0xFF) / 255, opacity: Double(value & 0xFF) / 255)
    }
}
