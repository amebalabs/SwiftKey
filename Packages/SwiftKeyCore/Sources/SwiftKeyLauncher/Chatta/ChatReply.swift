import AppKit
import SwiftUI

/// Both providers use the same selectable transcript. Keep the original Markdown for copying.
struct ChatReply: View {
    let markdown: String
    let status: String?
    var pasteboard: NSPasteboard = .general
    var regenerate: (() -> Void)?
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            let blocks = ChatMarkdownBlock.parse(markdown)
            ForEach(blocks.indices, id: \.self) { index in
                block(blocks[index])
            }
            .textSelection(.enabled)
            HStack(spacing: 12) {
                if let status {
                    ProgressView().controlSize(.small)
                    Text(status).font(.caption).foregroundStyle(.secondary)
                }
                if !markdown.isEmpty {
                    Button(copied ? "Copied" : "Copy Markdown", systemImage: copied ? "checkmark" : "doc.on.doc") {
                        copied = copy(.copyMarkdown)
                    }
                    .help("Copy Markdown")
                    .labelStyle(.iconOnly)
                }
                if let regenerate {
                    Button("Regenerate", systemImage: "arrow.clockwise", action: regenerate)
                        .labelStyle(.iconOnly).help("Regenerate")
                }
            }
            .buttonStyle(.borderless)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contextMenu {
            Button("Copy Markdown") { copied = copy(.copyMarkdown) }.disabled(markdown.isEmpty)
            if let regenerate { Button("Regenerate", action: regenerate) }
        }
        .simultaneousGesture(TapGesture(count: 2).onEnded { copied = copy(.doubleClick) })
        .task(id: copied) {
            guard copied else { return }
            try? await Task.sleep(for: .seconds(1.5))
            if !Task.isCancelled { copied = false }
        }
    }

    func copy(_ trigger: ChatReplyCopyTrigger) -> Bool {
        guard !markdown.isEmpty else { return false }
        PlainPasteboard.copy(markdown, to: pasteboard)
        return true
    }

    private func styled(_ text: String) -> Text { Text(ChatMarkdownView.inlineMarkdown(text)) }

    @ViewBuilder private func block(_ value: ChatMarkdownBlock) -> some View {
        switch value {
        case .heading(let level, let text): styled(text).font(level == 1 ? .title2 : .headline)
        case .paragraph(let text): styled(text)
        case .bullet(let text): HStack(alignment: .firstTextBaseline) { Text("•"); styled(text) }
        case .ordered(let number, let text): HStack(alignment: .firstTextBaseline) { Text(number); styled(text) }
        case .quote(let text): styled(text).italic().foregroundStyle(.secondary).padding(.leading, 12)
        case .rule: Divider()
        case .code(let language, let code):
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(language ?? "Code").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Copy Code") { PlainPasteboard.copy(code, to: pasteboard) }.controlSize(.small)
                }
                ScrollView(.horizontal) { Text(code).monospaced().fixedSize() }
            }
            .padding(10).background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
        case .table(let headers, let rows):
            ScrollView(.horizontal) {
                Grid(alignment: .leading, horizontalSpacing: 18) {
                    GridRow { ForEach(headers.indices, id: \.self) { styled(headers[$0]).bold() } }
                    Divider()
                    ForEach(rows.indices, id: \.self) { row in
                        GridRow { ForEach(rows[row].indices, id: \.self) { styled(rows[row][$0]) } }
                    }
                }.padding(.vertical, 4)
            }
        }
    }
}

struct ChatMessageField: View {
    @Binding var draft: String
    let recipient: String
    let scale: CGFloat
    let focused: FocusState<Bool>.Binding

    var body: some View {
        TextEditor(text: $draft)
            .focused(focused)
            .frame(height: 62 * scale)
            .scrollContentBackground(.hidden)
            .overlay(alignment: .topLeading) {
                if draft.isEmpty {
                    Text("Message \(recipient)…")
                        .foregroundStyle(.tertiary).padding(.leading, 5)
                        .allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            .font(.system(size: 13 * scale))
            .accessibilityLabel("Message")
            .padding(6)
            .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.separator))
    }
}

struct ChatUserMessage: View {
    let text: String

    var body: some View {
        Text(text).textSelection(.enabled)
            .padding(10).background(.quaternary, in: RoundedRectangle(cornerRadius: 10))
            .frame(maxWidth: .infinity, alignment: .trailing)
            .accessibilityLabel("You, \(text)")
    }
}
