import AppKit
import SwiftUI
import TBCore

/// A note's Markdown laid out: headings, lists, checklists, quotes, code, tables and rules, with
/// bold, italic, code and links inside the lines.
struct MarkdownView: View {
    let text: String
    /// Called with the line of a checklist item when it is ticked. Nil shows the boxes without making them buttons.
    var onToggle: ((Int) -> Void)? = nil
    var size: CGFloat = 13

    static func inline(_ s: String) -> AttributedString {
        (try? AttributedString(markdown: s, options: AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(s)
    }

    var body: some View {
        let blocks = Markdown.blocks(text)
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                view(block)
            }
        }
        .font(.system(size: size))
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func view(_ block: MarkdownBlock) -> some View {
        switch block {
        case .heading(let level, let t):
            Text(MarkdownView.inline(t))
                .font(.system(size: size + CGFloat(max(0, 4 - level)) * 2.5, weight: .bold))
                .padding(.top, level <= 2 ? 4 : 2)
        case .paragraph(let t):
            Text(MarkdownView.inline(t)).fixedSize(horizontal: false, vertical: true)
        case .bullet(let indent, let t):
            item(indent: indent) { Text("•").foregroundStyle(.secondary) } text: { Text(MarkdownView.inline(t)) }
        case .numbered(let indent, let marker, let t):
            item(indent: indent) { Text(marker).foregroundStyle(.secondary).monospacedDigit() } text: { Text(MarkdownView.inline(t)) }
        case .check(let indent, let done, let t, let line):
            item(indent: indent) {
                if let onToggle {
                    Button { onToggle(line) } label: { box(done) }.buttonStyle(.plain)
                } else {
                    box(done)
                }
            } text: {
                Text(MarkdownView.inline(t)).foregroundStyle(done ? .secondary : .primary).strikethrough(done, color: .secondary)
            }
        case .quote(let t):
            HStack(alignment: .top, spacing: 8) {
                RoundedRectangle(cornerRadius: 1.5).fill(Color.secondary.opacity(0.45)).frame(width: 3)
                Text(MarkdownView.inline(t)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .fixedSize(horizontal: false, vertical: true)
        case .code(let t):
            Text(t)
                .font(.system(size: size - 1, design: .monospaced))
                .textSelection(.enabled)
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.06)))
        case .rule:
            Divider().padding(.vertical, 2)
        case .table(let header, let rows):
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 4) {
                GridRow {
                    ForEach(Array(header.enumerated()), id: \.offset) { _, cell in Text(MarkdownView.inline(cell)).fontWeight(.semibold) }
                }
                Divider()
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    GridRow {
                        ForEach(Array(row.enumerated()), id: \.offset) { _, cell in Text(MarkdownView.inline(cell)) }
                    }
                }
            }
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 6).stroke(Color.primary.opacity(0.12)))
        }
    }

    private func box(_ done: Bool) -> some View {
        Image(systemName: done ? "checkmark.square.fill" : "square")
            .foregroundStyle(done ? Color.accentColor : Color.secondary)
    }

    private func item<Marker: View, Body: View>(indent: Int, @ViewBuilder marker: () -> Marker, @ViewBuilder text: () -> Body) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            marker().frame(minWidth: 14, alignment: .trailing)
            text().fixedSize(horizontal: false, vertical: true)
        }
        .padding(.leading, CGFloat(min(indent, 6)) * 16)
    }
}

// MARK: - Writing Markdown

/// Lets the buttons over a note's text box change the text at the cursor.
final class MarkdownEditorController: ObservableObject {
    weak var textView: NSTextView?

    private func replace(_ range: NSRange, with text: String, select: NSRange? = nil) {
        guard let tv = textView, tv.shouldChangeText(in: range, replacementString: text) else { return }
        tv.textStorage?.replaceCharacters(in: range, with: text)
        tv.didChangeText()
        if let select { tv.setSelectedRange(select) }
        tv.window?.makeFirstResponder(tv)
    }

    /// Puts a mark on both sides of the selection (bold, italic, code), or takes it off again.
    func wrap(_ mark: String) {
        guard let tv = textView else { return }
        let range = tv.selectedRange()
        let all = tv.string as NSString
        let picked = all.substring(with: range)
        let n = (mark as NSString).length
        if picked.hasPrefix(mark), picked.hasSuffix(mark), (picked as NSString).length >= 2 * n {
            let inner = (picked as NSString).substring(with: NSRange(location: n, length: (picked as NSString).length - 2 * n))
            replace(range, with: inner, select: NSRange(location: range.location, length: (inner as NSString).length))
        } else {
            replace(range, with: mark + picked + mark, select: NSRange(location: range.location + n, length: range.length))
        }
    }

    /// Starts each selected line with a marker ("- ", "# ", "- [ ] ", "> "), or takes the marker off.
    func prefixLines(_ prefix: String, numbered: Bool = false) {
        guard let tv = textView else { return }
        let all = tv.string as NSString
        let lines = all.lineRange(for: tv.selectedRange())
        var body = all.substring(with: lines)
        let endsWithNewline = body.hasSuffix("\n")
        if endsWithNewline { body.removeLast() }
        let parts = body.components(separatedBy: "\n")
        let allHave = !numbered && parts.allSatisfy { $0.hasPrefix(prefix) }
        var out: [String] = []
        for (i, line) in parts.enumerated() {
            if allHave {
                out.append(String(line.dropFirst(prefix.count)))
            } else {
                out.append((numbered ? "\(i + 1). " : prefix) + line)
            }
        }
        let text = out.joined(separator: "\n") + (endsWithNewline ? "\n" : "")
        replace(lines, with: text, select: NSRange(location: lines.location + (text as NSString).length - (endsWithNewline ? 1 : 0), length: 0))
    }

    func link() {
        guard let tv = textView else { return }
        let range = tv.selectedRange()
        let picked = (tv.string as NSString).substring(with: range)
        let label = picked.isEmpty ? "text" : picked
        let text = "[\(label)](https://)"
        replace(range, with: text, select: NSRange(location: range.location + (label as NSString).length + 3, length: 8))
    }
}

/// The text box a note is written in: plain text, with lists that continue on Return.
struct MarkdownEditor: NSViewRepresentable {
    @Binding var text: String
    let controller: MarkdownEditorController

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.borderType = .noBorder
        scroll.hasHorizontalScroller = false
        guard let tv = scroll.documentView as? NSTextView else { return scroll }
        tv.delegate = context.coordinator
        tv.isRichText = false
        tv.allowsUndo = true
        tv.font = .systemFont(ofSize: 13)
        tv.textContainerInset = NSSize(width: 8, height: 10)
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticTextReplacementEnabled = false
        tv.isAutomaticLinkDetectionEnabled = false
        tv.usesFindBar = true
        tv.string = text
        controller.textView = tv
        DispatchQueue.main.async { tv.window?.makeFirstResponder(tv) }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let tv = scroll.documentView as? NSTextView, tv.string != text else { return }
        tv.string = text
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: MarkdownEditor
        /// The note's own undo history, so typing isn't mixed into the file's.
        private let undo = UndoManager()

        init(_ parent: MarkdownEditor) { self.parent = parent }

        func undoManager(for view: NSTextView) -> UndoManager? { undo }

        func textDidChange(_ notification: Notification) {
            guard let tv = notification.object as? NSTextView else { return }
            parent.text = tv.string
        }

        /// Return on a list line starts the next item; on an empty item it ends the list.
        func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard selector == #selector(NSResponder.insertNewline(_:)) else { return false }
            let all = textView.string as NSString
            let cursor = textView.selectedRange()
            guard cursor.length == 0 else { return false }
            let lineRange = all.lineRange(for: NSRange(location: cursor.location, length: 0))
            let line = all.substring(with: NSRange(location: lineRange.location, length: cursor.location - lineRange.location))
            let indent = String(line.prefix { $0 == " " || $0 == "\t" })
            let body = String(line.dropFirst(indent.count))
            var marker: String?
            for m in ["- [ ] ", "- [x] ", "- [X] ", "- ", "* ", "+ ", "> "] where body.hasPrefix(m) {
                marker = m.hasPrefix("- [") ? "- [ ] " : m
                if body == m {
                    // An empty item: Return ends the list.
                    textView.insertText("", replacementRange: NSRange(location: lineRange.location, length: cursor.location - lineRange.location))
                    return true
                }
                break
            }
            if marker == nil {
                let digits = body.prefix { $0.isNumber }
                if !digits.isEmpty, body.dropFirst(digits.count).hasPrefix(". "), let n = Int(digits) {
                    if body == "\(digits). " {
                        textView.insertText("", replacementRange: NSRange(location: lineRange.location, length: cursor.location - lineRange.location))
                        return true
                    }
                    marker = "\(n + 1). "
                }
            }
            guard let marker else { return false }
            textView.insertText("\n" + indent + marker, replacementRange: cursor)
            return true
        }
    }
}
