import BobukCore
// The result text is drawn by `MicroAppOutputRenderer` in the style of `output.as`.
import AppKit
import SwiftUI
import SwiftKeyCore

struct MicroAppFlowView: View {
    let session: MicroAppFlowSession
    let onApprove: () -> Void
    var onSubmitAnswer: () -> Void = {}
    var onSubmitForm: () -> Void = {}
    /// ⌘↩ in a choose list whose selected option has `copy` text.
    var onCopyChoice: () -> Void = {}
    let onCopyAll: () -> Void
    let onDismiss: () -> Void
    /// A click on a link of the output; the controller decides whether the link warning shows first.
    var onLink: (URL) -> Void = { _ in }
    var onConfirmLink: () -> Void = {}
    var onCancelLink: () -> Void = {}

    var body: some View {
        ZStack(alignment: .top) {
            // A click beside the card works like Esc.
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture(perform: onDismiss)
            switch session.state {
            case .closed:
                EmptyView()
            case .approval(let app, let file):
                Card(title: app.shownName, showHeader: session.showHeader, footer: ["⌘↩ approve and run", "esc cancel"],
                     footerActions: ["⌘↩ approve and run": onApprove, "esc cancel": onDismiss]) {
                    ApprovalBody(app: app, file: file, onApprove: onApprove)
                }
                .padding(.top, 8)
            case .form:
                if let model = session.form {
                Card(title: model.app.shownName, showHeader: session.showHeader, footer: formFooter(model.form),
                     footerActions: ["↩ run": onSubmitForm, "tab next": { model.focusNext(1) },
                                     "⌘O options": { model.toggleOptional() }, "esc cancel": onDismiss]) {
                    MicroAppFormBody(model: model, maxHeight: session.formMaxHeight)
                }
                .padding(.top, 8)
                }
            case .interaction(let app):
                if let model = session.interaction {
                    let cardWidth = model.isPreview || model.showsDetails
                        ? session.effectiveCardWidth : CGFloat(MicroAppPanelLayout.defaultCardWidth)
                    let continueHint = model.isChoice || !model.multiline ? "↩ continue" : "⌘↩ continue"
                    let copyHint = model.isChoice && model.selectedChoice?.copy != nil ? ["⌘↩ copy"] : []
                    Card(title: app.shownName, showHeader: session.showHeader, width: cardWidth,
                         footer: [continueHint] + copyHint + ["esc cancel"],
                         footerActions: [continueHint: onSubmitAnswer, "⌘↩ copy": onCopyChoice, "esc cancel": onDismiss]) {
                        MicroAppInteractionBody(model: model, textSize: session.resultTextSize, cardWidth: cardWidth,
                                                onSubmit: onSubmitAnswer)
                    }
                    .padding(.top, 8)
                }
            case .working(let app):
                let step = session.progress.flatMap { $0.count > 1 ? $0.label : nil }
                Card(title: app.shownName, showHeader: session.showHeader, width: session.effectiveCardWidth,
                     footer: session.pendingLink == nil ? ["esc stop"] : linkWarningFooter, isWorking: true, badge: step,
                     footerActions: session.pendingLink == nil ? ["esc stop": onDismiss] : linkActions) {
                    VStack(alignment: .leading, spacing: 8) {
                        if let url = session.pendingLink {
                            LinkWarning(url: url, onOpen: onConfirmLink, onCancel: onCancelLink)
                        }
                        if let live = session.progress?.liveOutput, !live.isEmpty {
                            LiveOutput(text: live, style: app.output.style, cardWidth: session.effectiveCardWidth,
                                       textSize: session.resultTextSize, onLink: onLink)
                        }
                    }
                }
                .padding(.top, 8)
            case .result(let content):
                Card(title: content.title, showHeader: session.showHeader, width: session.effectiveCardWidth,
                     footer: session.pendingLink == nil ? ["↩ copy all and close", "⌘C copy", "esc close"] : linkWarningFooter,
                     footerActions: session.pendingLink == nil
                        ? ["↩ copy all and close": onCopyAll, "⌘C copy": copySelection, "esc close": onDismiss] : linkActions) {
                    VStack(alignment: .leading, spacing: 8) {
                        if let url = session.pendingLink {
                            LinkWarning(url: url, onOpen: onConfirmLink, onCancel: onCancelLink)
                        }
                        ResultBody(content: content, cardWidth: session.effectiveCardWidth,
                                   textSize: session.resultTextSize, onLink: onLink)
                    }
                }
                .padding(.top, 8)
            }
        }
    }
}

private let linkWarningFooter = ["↩ open link", "esc cancel"]

private extension MicroAppFlowView {
    var linkActions: [String: () -> Void] { ["↩ open link": onConfirmLink, "esc cancel": onCancelLink] }
}

/// ⌘C: copies the text selected in the output, the same as the key.
private func copySelection() {
    NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: nil)
}

/// Shown on the first click on a link of the output, above the text, until the user opens or cancels.
private struct LinkWarning: View {
    let url: URL
    let onOpen: () -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color.accentColor)
                    .accessibilityHidden(true)
                Text("Open this link?").font(.system(size: 13, weight: .semibold))
            }
            Text(url.isFileURL
                 ? "Links come from the micro-app's output, which can carry text from the web or an AI. SwiftKey shows this file in Finder and never opens it."
                 : "Links come from the micro-app's output, which can carry text from the web or an AI, and may lead to a harmful site. Check where it goes before you open it.")
                .font(.system(size: 12)).foregroundStyle(Color.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Text(url.isFileURL ? url.path : url.absoluteString)
                .font(.system(size: 12, design: .monospaced))
                .lineLimit(3).truncationMode(.middle)
                .textSelection(.enabled)
            HStack {
                Text("SwiftKey asks only once.").font(.system(size: 11)).foregroundStyle(Color.secondary)
                Spacer()
                Button("Cancel", action: onCancel).controlSize(.small)
                Button("Open Link", action: onOpen).controlSize(.small)
            }
        }
        .padding(10)
        .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.accentColor.opacity(0.5), lineWidth: 0.75))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("link warning")
    }
}

private func formFooter(_ form: MicroAppForm) -> [String] {
    if form.isSingleChoiceList { return ["↩ run", "esc cancel"] }
    var footer = ["↩ run"]
    if form.visibleIndexes.count > 1 || form.hasOptionalToggle { footer.append("tab next") }
    if form.hasOptionalToggle { footer.append("⌘O options") }
    footer.append("esc cancel")
    return footer
}

private struct Card<Content: View>: View {
    let title: String
    let showHeader: Bool
    var width: CGFloat = CGFloat(MicroAppPanelLayout.defaultCardWidth)
    let footer: [String]
    /// A spinner after the title while the micro-app runs.
    var isWorking = false
    /// Shown at the right of the title, such as the step of a run.
    var badge: String?
    /// Footer hints that also work with a click, keyed by their text.
    var footerActions: [String: () -> Void] = [:]
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                if showHeader {
                    Image(systemName: "puzzlepiece.extension").foregroundStyle(.secondary).accessibilityHidden(true)
                }
                Text(title).font(.headline).lineLimit(1)
                if isWorking {
                    ProgressView().controlSize(.small).scaleEffect(14 / 16).frame(width: 14, height: 14)
                        .accessibilityLabel("running")
                }
                Spacer()
                if let badge {
                    Text(badge).font(.caption).foregroundStyle(.secondary)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            content.padding(.top, 12)
            Divider().padding(.top, 10)
            HStack(spacing: 14) {
                ForEach(footer, id: \.self) { hint in
                    if let action = footerActions[hint] {
                        FooterHintButton(text: hint, action: action)
                    } else {
                        FooterHintLabel(text: hint).accessibilityHidden(true)
                    }
                }
                Spacer()
            }
            .foregroundStyle(Color.secondary)
            .padding(.top, 10)
        }
        .foregroundStyle(Color.primary)
        .padding(.horizontal, 20)
        .padding(.top, 18)
        .padding(.bottom, 16)
        .frame(width: width)
        .swiftKeyPanel()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("micro-app \(title)")
    }
}

/// A footer hint as in the main menu's footer: the key (the text before the first space) in ink, the action muted.
private struct FooterHintLabel: View {
    let text: String
    var highlighted = false

    var body: some View {
        Text(text).font(.caption).foregroundStyle(highlighted ? Color.primary : .secondary)
    }
}

/// A footer hint that works like its key on a click, with the hover plate of the launcha gear.
private struct FooterHintButton: View {
    let text: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            FooterHintLabel(text: text, highlighted: hovering)
                .padding(.horizontal, 5)
                .padding(.top, 3)
                .padding(.bottom, 5)
                .background(Color.primary.opacity(hovering ? 0.1 : 0), in: RoundedRectangle(cornerRadius: 5))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // With macOS keyboard navigation on, AppKit would focus a hint and ring it; the panel handles keys itself.
        .focusable(false)
        .padding(.horizontal, -5)
        .padding(.top, -3)
        .padding(.bottom, -5)
        .onHover { hovering = $0 }
        .accessibilityLabel(text)
    }
}

private struct ApprovalBody: View {
    let app: MicroApp
    let file: String
    let onApprove: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Run this micro-app?").font(.system(size: 15, weight: .semibold))
            Text("This file is new or changed. SwiftKey runs its command with your full rights. Approve it only if you trust every line.")
                .font(.system(size: 12)).foregroundStyle(Color.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 4) {
                GridRow {
                    Text("name").font(.caption).foregroundStyle(Color.secondary)
                    Text(app.shownName).font(.system(size: 12, weight: .medium))
                }
                GridRow {
                    Text("file").font(.caption).foregroundStyle(Color.secondary)
                    Text(file).font(.system(size: 12, design: .monospaced)).textSelection(.enabled)
                }
                if !app.tools.isEmpty {
                    GridRow {
                        Text("tools").font(.caption).foregroundStyle(Color.secondary)
                        Text(app.tools.joined(separator: ", ")).font(.system(size: 12, design: .monospaced))
                    }
                }
                if !app.requiredContext.isEmpty {
                    GridRow {
                        Text("reads").font(.caption).foregroundStyle(Color.secondary)
                        Text(app.requiredContext.map(\.summary).joined(separator: ", ")).font(.system(size: 12))
                    }
                }
                if app.readsClipboardHistory {
                    GridRow {
                        Text("reads").font(.caption).foregroundStyle(Color.secondary)
                        Text("Clipboard history. Steps may send it to other services.").font(.system(size: 12))
                    }
                }
                if app.sendsInput {
                    GridRow {
                        Text("sends").font(.caption).foregroundStyle(Color.secondary)
                        Text("key presses and text to the app in front").font(.system(size: 12))
                    }
                }
            }
            Text(app.command == nil ? "file" : "command").font(.caption).foregroundStyle(Color.secondary).padding(.top, 4)
            SelectableText(text: app.approvalText, monospaced: true, takesFocus: false)
                .frame(height: commandHeight)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 6))
            HStack {
                Spacer()
                Button("Approve and Run", action: onApprove)
                    .keyboardShortcut(.return, modifiers: .command)
                    .controlSize(.small)
            }
        }
    }

    /// Grows with the command, then scrolls.
    private var commandHeight: CGFloat {
        let lines = app.approvalText.split(separator: "\n", omittingEmptySubsequences: false).count
        return min(300, max(44, CGFloat(lines) * 16 + 16))
    }
}

private struct ResultBody: View {
    let content: MicroAppPanelContent
    let cardWidth: CGFloat
    let textSize: CGFloat
    let onLink: (URL) -> Void

    private var textWidth: CGFloat {
        CGFloat(MicroAppPanelLayout.textWidth(cardWidth: Double(cardWidth)))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if content.isError || !content.notes.isEmpty {
                HStack(spacing: 8) {
                    if content.isError {
                        Image(systemName: "xmark.octagon.fill").foregroundStyle(Color.red)
                            .accessibilityLabel("Error")
                    }
                    ForEach(content.notes, id: \.self) { note in
                        Text(note).font(.caption).foregroundStyle(Color.accentColor)
                    }
                    Spacer()
                }
            }
            if !content.text.isEmpty {
                let rendered = MicroAppOutputRenderer.render(content, bodySize: textSize)
                SelectableText(text: rendered, plainText: content.plainText, takesFocus: true,
                               textWidth: textWidth, onLink: onLink)
                    .frame(height: height(rendered))
                    .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 6))
            }
        }
    }

    /// Grows with the text, then scrolls.
    private func height(_ rendered: NSAttributedString) -> CGFloat {
        let measured: CGFloat
        if rendered.length <= 20_000 {
            measured = ceil(rendered.boundingRect(with: NSSize(width: textWidth, height: .greatestFiniteMagnitude),
                                                  options: [.usesLineFragmentOrigin, .usesFontLeading]).height)
        } else {
            measured = CGFloat(content.text.split(separator: "\n", omittingEmptySubsequences: false).count) * ceil(textSize * 1.35)
        }
        return min(440, max(44, measured + 20))
    }
}

/// The output of the last step while it comes, kept scrolled to its end.
private struct LiveOutput: View {
    let text: String
    let style: MicroApp.OutputStyle
    let cardWidth: CGFloat
    let textSize: CGFloat
    let onLink: (URL) -> Void

    private var textWidth: CGFloat {
        CGFloat(MicroAppPanelLayout.textWidth(cardWidth: Double(cardWidth)))
    }

    var body: some View {
        let rendered = MicroAppOutputRenderer.render(text, style: style, bodySize: textSize)
        SelectableText(text: rendered, plainText: style == .console ? ConsoleText.plain(text) : text,
                       takesFocus: false, followsEnd: true,
                       textWidth: textWidth, onLink: onLink)
            .frame(height: height(rendered))
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 6))
            .accessibilityLabel("output so far")
    }

    /// Grows with the text up to the height of the result panel, then scrolls.
    private func height(_ rendered: NSAttributedString) -> CGFloat {
        let measured: CGFloat
        if rendered.length <= 20_000 {
            measured = ceil(rendered.boundingRect(with: NSSize(width: textWidth, height: .greatestFiniteMagnitude),
                                                  options: [.usesLineFragmentOrigin, .usesFontLeading]).height)
        } else {
            measured = 440
        }
        return min(440, max(44, measured + 20))
    }
}

/// Read-only, selectable, scrolling text: ⌘C copies the selection as plain text (the whole plain
/// text when nothing is selected), ⌘A selects all.
struct SelectableText: NSViewRepresentable {
    let text: NSAttributedString
    let plainText: String
    /// The text view becomes the first responder, so ⌘C and the arrow keys reach it at once.
    let takesFocus: Bool
    /// A new text scrolls to the end, not to the beginning: for output that grows.
    var followsEnd = false
    /// Width used before the scroll view lays out.
    var textWidth: CGFloat = SelectableText.defaultTextWidth
    /// A click on a link; `nil` leaves links dead.
    var onLink: ((URL) -> Void)?
    /// Space beside the text on each side; the scroller sits in it.
    var horizontalInset: CGFloat = 6

    /// The width the text gets inside the default card: the card minus its padding, the inset and the line padding.
    static let defaultTextWidth: CGFloat = CGFloat(MicroAppPanelLayout.textWidth(cardWidth: MicroAppPanelLayout.defaultCardWidth))

    init(text: NSAttributedString, plainText: String, takesFocus: Bool, followsEnd: Bool = false,
         textWidth: CGFloat = SelectableText.defaultTextWidth, onLink: ((URL) -> Void)? = nil,
         horizontalInset: CGFloat = 6) {
        self.text = text
        self.plainText = plainText
        self.takesFocus = takesFocus
        self.followsEnd = followsEnd
        self.textWidth = textWidth
        self.onLink = onLink
        self.horizontalInset = horizontalInset
    }

    init(text: String, monospaced: Bool, takesFocus: Bool) {
        self.init(text: MicroAppOutputRenderer.render(text, style: monospaced ? .code : .text), plainText: text,
                  takesFocus: takesFocus)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        let view = PlainCopyTextView(frame: NSRect(x: 0, y: 0, width: textWidth, height: 0))
        view.minSize = .zero
        view.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        view.isVerticallyResizable = true
        view.isHorizontallyResizable = false
        view.autoresizingMask = [.width]
        view.textContainer?.widthTracksTextView = true
        view.isEditable = false
        view.isSelectable = true
        view.isRichText = true
        view.drawsBackground = false
        view.textContainerInset = NSSize(width: horizontalInset, height: 8)
        view.isAutomaticLinkDetectionEnabled = false
        // Links keep the colours and underlines the renderer gave them (no blue on every file of a list).
        view.linkTextAttributes = [.cursor: NSCursor.pointingHand]
        scroll.documentView = view
        update(scroll)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        update(scroll)
    }

    private func update(_ scroll: NSScrollView) {
        guard let view = scroll.documentView as? PlainCopyTextView else { return }
        view.plainText = plainText
        view.onLink = onLink
        if let storage = view.textStorage, view.shownText?.isEqual(to: text) != true {
            let selection = view.selectedRange()
            let kept = Self.replaceChanged(storage, shown: view.shownText, with: text)
            view.shownText = text
            if selection.length > 0 {
                // A selection outside the change stays, so live text that no longer changes can be copied.
                if NSMaxRange(selection) <= kept.start {
                    view.setSelectedRange(selection)
                } else if selection.location >= kept.endInShown {
                    view.setSelectedRange(NSRange(location: selection.location - kept.endInShown + kept.endInText,
                                                  length: selection.length))
                }
            } else if followsEnd {
                view.scrollToEndOfDocument(nil)
            } else {
                view.scrollToBeginningOfDocument(nil)
            }
        }
        if takesFocus {
            DispatchQueue.main.async {
                if let window = view.window, window.firstResponder !== view { window.makeFirstResponder(view) }
            }
        }
    }
}

extension SelectableText {
    /// Replaces only the part of `storage` that differs from `text`, so that a selection outside it
    /// stays. `shown` is the text the storage got last: the storage itself can differ from it, as it
    /// gives characters that its font lacks another font. Returns the length of the start that was
    /// kept and where the kept end starts, in `shown` and in `text`.
    @discardableResult
    static func replaceChanged(_ storage: NSTextStorage, shown: NSAttributedString?,
                               with text: NSAttributedString) -> (start: Int, endInShown: Int, endInText: Int) {
        guard let shown, shown.string == storage.string else {
            storage.setAttributedString(text)
            return (0, Int.max, Int.max)
        }
        let old = shown.string as NSString
        let new = text.string as NSString
        let shorter = min(old.length, new.length)
        var prefix = 0
        while prefix < shorter, old.character(at: prefix) == new.character(at: prefix) { prefix += 1 }
        var suffix = 0
        while suffix < shorter - prefix,
              old.character(at: old.length - 1 - suffix) == new.character(at: new.length - 1 - suffix) { suffix += 1 }
        /// The length from `shownStart` and `textStart`, up to `length`, over which the styles are alike.
        func alike(_ shownStart: Int, _ textStart: Int, length: Int) -> Int {
            var k = 0
            while k < length {
                var shownRun = NSRange(), textRun = NSRange()
                guard sameStyle(shown.attributes(at: shownStart + k, effectiveRange: &shownRun),
                                text.attributes(at: textStart + k, effectiveRange: &textRun)) else { return k }
                k = min(NSMaxRange(shownRun) - shownStart, NSMaxRange(textRun) - textStart)
            }
            return length
        }
        // The kept start ends where the style does; the kept end is kept only whole.
        prefix = alike(0, 0, length: prefix)
        if suffix > 0, alike(old.length - suffix, new.length - suffix, length: suffix) < suffix { suffix = 0 }
        storage.replaceCharacters(in: NSRange(location: prefix, length: old.length - prefix - suffix),
                                  with: text.attributedSubstring(from: NSRange(location: prefix, length: new.length - prefix - suffix)))
        return (prefix, old.length - suffix, new.length - suffix)
    }

    /// Two sets of attributes alike. Colours count by their value now: each rendering makes new
    /// dynamic colours, which are never equal as objects.
    private static func sameStyle(_ a: [NSAttributedString.Key: Any], _ b: [NSAttributedString.Key: Any]) -> Bool {
        guard a.count == b.count else { return false }
        for (key, value) in a {
            guard let other = b[key] else { return false }
            if let color = value as? NSColor, let otherColor = other as? NSColor {
                guard color.usingColorSpace(.sRGB) == otherColor.usingColorSpace(.sRGB) else { return false }
            } else if !(value as AnyObject).isEqual(other) {
                return false
            }
        }
        return true
    }
}

/// Copies plain text only, never the styling: the selection as shown, or `plainText` without a selection.
private final class PlainCopyTextView: NSTextView {
    var plainText = ""
    /// The text last given, before the storage fixed its fonts.
    var shownText: NSAttributedString?
    var onLink: ((URL) -> Void)?

    override func copy(_ sender: Any?) {
        let range = selectedRange()
        let text = range.length == 0 ? plainText : (string as NSString).substring(with: range)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    /// A markdown link goes to the flow controller, which shows the link warning or follows it.
    override func clicked(onLink link: Any, at charIndex: Int) {
        guard let url = link as? URL else { return }
        onLink?(url)
    }
}
