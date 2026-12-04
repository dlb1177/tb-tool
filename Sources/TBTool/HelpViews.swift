import AppKit
import SwiftUI
import TBCore

// MARK: - The manual, found and opened

/// The manual inside the app: Help ▸ TB Tool Help, the ? on each screen and window, and the
/// Help menu's search all open it here, at the section that explains what is in front of you.
final class HelpCenter: ObservableObject {
    static let shared = HelpCenter()

    /// The section to show, set by whoever opened the window; the window follows it.
    @Published var request: (slug: String, token: Int)?
    private var token = 0

    private(set) lazy var manual: Manual? = {
        guard let url = HelpCenter.manualFile, let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        return Manual(markdown: text)
    }()

    /// docs/MANUAL.md as the app carries it (Resources/manual), or beside a development build.
    static var manualFile: URL? {
        var places: [URL] = []
        if let resources = Bundle.main.resourceURL { places.append(resources.appendingPathComponent("manual/MANUAL.md")) }
        if let program = Bundle.main.executableURL?.deletingLastPathComponent() {
            places.append(program.appendingPathComponent("../../docs/MANUAL.md").standardizedFileURL)
            places.append(program.appendingPathComponent("../../../docs/MANUAL.md").standardizedFileURL)
        }
        return places.first { FileManager.default.fileExists(atPath: $0.path) }
    }

    var imagesFolder: URL? { HelpCenter.manualFile?.deletingLastPathComponent().appendingPathComponent("images") }

    /// The pages of the manual are on GitHub too; links to other files in the repository go there.
    static let repository = URL(string: "https://github.com/dlb1177/tb-tool/blob/main/")!

    func open(_ topic: ManualTopic) { open(slug: topic.rawValue) }

    func open(slug: String? = nil) {
        token += 1
        request = (slug ?? ManualTopic.contents.rawValue, token)
        Windows.shared.show("help", title: "TB Tool Help", size: NSSize(width: 1060, height: 760), minSize: NSSize(width: 640, height: 400)) {
            HelpView()
        }
    }

    /// The section that explains a window, by the key the window was opened with.
    static func topic(forWindow key: String) -> ManualTopic? {
        let name = key.split(separator: ":").first.map(String.init) ?? key
        switch name {
        case "app-settings": return .appSettings
        case "ai-grouping": return .aiGrouping
        case "tie-out": return .tieOut
        case "binder-move": return .dragging
        case "binder-placeholder": return .placeholders
        case "binder-onfile": return .droppedOnFile
        case "binder-add": return .bringingIn
        case "binder-index": return .setIndex
        case "entity-details": return .trialBalanceDetails
        case "links": return .references
        case "chart-import": return .chartImport
        case "grouping-import": return .groupingImport
        case "setup": return .newFile
        case "settings": return .fileSettings
        case "rollforward": return .rollForward
        case "import": return .importing
        case "balances": return .balances
        case "entry": return .writingEntry
        case "activity": return .activity
        case "group-detail": return .groupingReports
        case "edit-account", "new-account": return .accounts
        case "grouping", "standard-grouping": return .groupingList
        case "note": return .leavingNote
        case "filters-demo": return .grids
        default: return nil
        }
    }

    static func topic(for selection: SidebarItem?) -> ManualTopic {
        switch selection ?? .consolidated {
        case .consolidated: return .consolidated
        case .entity: return .trialBalance
        case .journal: return .journal
        case .accounts: return .accounts
        case .groupings: return .groupingList
        case .reports: return .reports
        case .binder: return .binderScreen
        case .notes: return .notesScreen
        case .tools: return .tools
        case .changeLog: return .changeLog
        }
    }
}

// MARK: - The ? button

private struct HelpTopicKey: EnvironmentKey {
    static let defaultValue: ManualTopic? = nil
}

extension EnvironmentValues {
    /// The manual's section for the screen a view is on; the screen's header shows a ? for it.
    var helpTopic: ManualTopic? {
        get { self[HelpTopicKey.self] }
        set { self[HelpTopicKey.self] = newValue }
    }
}

/// The Mac's round ? button, opening the manual at a section.
struct HelpButton: NSViewRepresentable {
    let topic: ManualTopic

    func makeNSView(context: Context) -> NSButton { HelpButton.button(topic) }

    func updateNSView(_ button: NSButton, context: Context) {
        (button.target as? HelpButton.Target)?.topic = topic
    }

    final class Target: NSObject {
        var topic: ManualTopic
        init(_ topic: ManualTopic) { self.topic = topic }
        @objc func show(_ sender: Any?) { HelpCenter.shared.open(topic) }
    }

    private static var targets: [ObjectIdentifier: Target] = [:]

    static func button(_ topic: ManualTopic) -> NSButton {
        let button = NSButton(title: "", target: nil, action: nil)
        button.bezelStyle = .helpButton
        let target = Target(topic)
        button.target = target
        button.action = #selector(Target.show(_:))
        // The button holds its target weakly; keep it for as long as the button lives.
        objc_setAssociatedObject(button, &HelpButton.key, target, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        button.toolTip = "Help: what this is and how to use it (opens the manual)"
        button.setAccessibilityLabel("Help")
        return button
    }

    private static var key = 0
}

extension Windows {
    /// Puts the ? for a window's section of the manual at the right of its title bar.
    static func addHelp(to window: NSWindow, key: String) {
        guard let topic = HelpCenter.topic(forWindow: key) else { return }
        let button = HelpButton.button(topic)
        button.translatesAutoresizingMaskIntoConstraints = false
        let holder = NSView(frame: NSRect(x: 0, y: 0, width: 34, height: 28))
        holder.addSubview(button)
        NSLayoutConstraint.activate([
            button.centerYAnchor.constraint(equalTo: holder.centerYAnchor),
            button.trailingAnchor.constraint(equalTo: holder.trailingAnchor, constant: -8),
        ])
        let accessory = NSTitlebarAccessoryViewController()
        accessory.view = holder
        accessory.layoutAttribute = .trailing
        window.addTitlebarAccessoryViewController(accessory)
    }
}

// MARK: - The Help window

struct HelpView: View {
    @ObservedObject private var help = HelpCenter.shared
    @State private var page = 0
    @State private var query = ""
    @State private var scrollTo: Int?
    @State private var back: [String] = []
    @State private var ahead: [String] = []
    @State private var current = ManualTopic.contents.rawValue
    @FocusState private var searching: Bool

    var body: some View {
        if let manual = help.manual {
            HSplitView {
                sidebar(manual)
                    .frame(minWidth: 200, idealWidth: 250, maxWidth: 380)
                content(manual)
                    .frame(minWidth: 320, maxWidth: .infinity, maxHeight: .infinity)
            }
            .onAppear { follow(manual) }
            .onChange(of: help.request?.token) { _, _ in follow(manual) }
        } else {
            VStack(spacing: 10) {
                Image(systemName: "book.closed").font(.system(size: 34)).foregroundStyle(.secondary)
                Text("The manual wasn't found in this copy of TB Tool.").font(.headline)
                Text("It is also on GitHub, in docs/MANUAL.md.").foregroundStyle(.secondary)
                Link("Open the manual on GitHub", destination: HelpCenter.repository.appendingPathComponent("docs/MANUAL.md"))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: Pages

    /// The manual's chapters: what comes before chapter 1 (its title and contents), then each "##" section.
    private func pages(_ manual: Manual) -> [Range<Int>] {
        var starts = [0]
        for (i, block) in manual.blocks.enumerated() {
            if case .heading(let h) = block, h.level == 2, i > 0, h.slug != ManualTopic.contents.rawValue { starts.append(i) }
        }
        starts.append(manual.blocks.count)
        return zip(starts, starts.dropFirst()).map { $0..<$1 }.filter { !$0.isEmpty }
    }

    private func pageTitle(_ manual: Manual, _ range: Range<Int>) -> String {
        if case .heading(let h) = manual.blocks[range.lowerBound], h.level == 2 { return h.title }
        return "Contents"
    }

    private func go(_ slug: String, _ manual: Manual, remember: Bool = true) {
        guard let index = manual.index(of: slug) else { return }
        if remember, slug != current {
            back.append(current)
            ahead = []
        }
        current = slug
        page = pages(manual).firstIndex { $0.contains(index) } ?? 0
        // A chapter's own heading shows the chapter from its top.
        scrollTo = index
    }

    private func follow(_ manual: Manual) {
        guard let request = help.request else { return }
        go(request.slug, manual)
    }

    // MARK: Sidebar

    private func sidebar(_ manual: Manual) -> some View {
        let all = pages(manual)
        let found = query.trimmingCharacters(in: .whitespaces).isEmpty ? [] : manual.search(query)
        return VStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search the manual", text: $query)
                    .textFieldStyle(.plain)
                    .focused($searching)
                    .onSubmit { if let first = found.first { go(first.heading.slug, manual) } }
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                        .buttonStyle(.plain)
                        .help("Clear the search")
                }
            }
            .padding(7)
            .background(RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(0.06)))
            .padding(10)
            Divider()
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    if query.trimmingCharacters(in: .whitespaces).isEmpty {
                        ForEach(Array(all.enumerated()), id: \.offset) { n, range in
                            row(pageTitle(manual, range), selected: n == page, bold: true) {
                                if case .heading(let h) = manual.blocks[range.lowerBound] { go(h.slug, manual) } else { go(ManualTopic.contents.rawValue, manual) }
                            }
                            // The chapter you are in opens out to its sections.
                            if n == page {
                                ForEach(manual.headings.filter { h in h.level == 3 && (manual.index(of: h.slug).map(range.contains) ?? false) }) { h in
                                    row(h.title, selected: h.slug == current, bold: false, indent: 14) { go(h.slug, manual) }
                                }
                            }
                        }
                    } else if found.isEmpty {
                        Text("Nothing in the manual mentions “\(query.trimmingCharacters(in: .whitespaces))”.")
                            .foregroundStyle(.secondary)
                            .padding(12)
                    } else {
                        Text("\(found.count) section\(found.count == 1 ? "" : "s")")
                            .font(.caption).foregroundStyle(.secondary)
                            .padding(.horizontal, 12).padding(.vertical, 4)
                        ForEach(found, id: \.heading.slug) { hit in
                            row(hit.heading.title, selected: hit.heading.slug == current, bold: hit.heading.level <= 2,
                                detail: chapterName(manual, hit.heading.slug)) { go(hit.heading.slug, manual) }
                        }
                    }
                }
                .padding(.vertical, 6)
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func chapterName(_ manual: Manual, _ slug: String) -> String? {
        guard let h = manual.heading(slug), h.level > 2, let index = manual.index(of: slug),
              let range = pages(manual).first(where: { $0.contains(index) }) else { return nil }
        return pageTitle(manual, range)
    }

    private func row(_ title: String, selected: Bool, bold: Bool, indent: CGFloat = 0, detail: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 1) {
                Text(Manual.plainInline(title))
                    .fontWeight(bold ? .semibold : .regular)
                    .lineLimit(2)
                if let detail {
                    Text(Manual.plainInline(detail)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 12 + indent)
            .padding(.trailing, 8)
            .padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 5).fill(selected ? Color.accentColor.opacity(0.18) : .clear).padding(.horizontal, 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: Content

    private func content(_ manual: Manual) -> some View {
        let all = pages(manual)
        let range = all.indices.contains(page) ? all[page] : 0..<0
        return VStack(spacing: 0) {
            HStack(spacing: 8) {
                Button {
                    guard let last = back.popLast() else { return }
                    ahead.append(current)
                    go(last, manual, remember: false)
                } label: { Image(systemName: "chevron.left") }
                    .disabled(back.isEmpty)
                    .help("Back")
                Button {
                    guard let next = ahead.popLast() else { return }
                    back.append(current)
                    go(next, manual, remember: false)
                } label: { Image(systemName: "chevron.right") }
                    .disabled(ahead.isEmpty)
                    .help("Forward")
                Text(pageTitle(manual, range).replacingOccurrences(of: "**", with: ""))
                    .font(.headline)
                    .lineLimit(1)
                Spacer()
                if !query.trimmingCharacters(in: .whitespaces).isEmpty {
                    let here = manual.matches(query).filter(range.contains).count
                    Text(here == 0 ? "Not on this page" : "\(here) on this page, highlighted")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Link(destination: HelpCenter.repository.appendingPathComponent("docs/MANUAL.md")) {
                    Label("On GitHub", systemImage: "arrow.up.right.square")
                }
                .help("The same manual on GitHub, in your browser")
            }
            .buttonStyle(.borderless)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(Array(range), id: \.self) { i in
                            ManualBlockView(block: manual.blocks[i], query: query, images: help.imagesFolder)
                                .id(i)
                        }
                        pageFooter(manual, all)
                    }
                    .frame(maxWidth: 860, alignment: .leading)
                    .padding(.horizontal, 28)
                    .padding(.vertical, 20)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                }
                .onChange(of: scrollTo) { _, target in
                    guard let target else { return }
                    // After the page has been laid out.
                    DispatchQueue.main.async {
                        // The contents, and a chapter's own heading, show the page from its top.
                        let top = target == manual.index(of: ManualTopic.contents.rawValue) || target == range.first
                        proxy.scrollTo(top ? range.first : target, anchor: .top)
                        scrollTo = nil
                    }
                }
            }
            .environment(\.openURL, OpenURLAction { url in
                let text = url.absoluteString
                if text.hasPrefix("#") {
                    go(String(text.dropFirst()), manual)
                    return .handled
                }
                if url.scheme == nil, let target = URL(string: text, relativeTo: HelpCenter.repository.appendingPathComponent("docs/")) {
                    return .systemAction(target.absoluteURL)
                }
                return .systemAction
            })
        }
        .background(Color(nsColor: .textBackgroundColor))
    }

    private func pageFooter(_ manual: Manual, _ all: [Range<Int>]) -> some View {
        HStack {
            if page > 0 {
                Button {
                    let r = all[page - 1]
                    if case .heading(let h) = manual.blocks[r.lowerBound] { go(h.slug, manual) } else { go(ManualTopic.contents.rawValue, manual) }
                } label: { Label(pageTitle(manual, all[page - 1]), systemImage: "arrow.left") }
            }
            Spacer()
            if page + 1 < all.count {
                Button {
                    if case .heading(let h) = manual.blocks[all[page + 1].lowerBound] { go(h.slug, manual) }
                } label: { Label(pageTitle(manual, all[page + 1]), systemImage: "arrow.right").labelStyle(TrailingIcon()) }
            }
        }
        .buttonStyle(.link)
        .padding(.top, 24)
    }
}

private struct TrailingIcon: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) { configuration.title; configuration.icon }
    }
}

// MARK: - One block of the manual

struct ManualBlockView: View {
    let block: Manual.Block
    var query = ""
    var images: URL?

    var body: some View { view(block) }

    /// A line's Markdown (bold, italic, code, links) with what is searched for marked.
    static func inline(_ text: String, query: String) -> AttributedString {
        var s = (try? AttributedString(markdown: text, options: AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(text)
        for word in query.lowercased().split(whereSeparator: \.isWhitespace) where word.count >= 2 {
            var from = s.startIndex
            while from < s.endIndex, let r = s[from...].range(of: String(word), options: .caseInsensitive) {
                s[r].backgroundColor = Color.yellow.opacity(0.55)
                from = r.upperBound
            }
        }
        return s
    }

    private func text(_ t: String) -> Text { Text(ManualBlockView.inline(t, query: query)) }

    @ViewBuilder
    private func view(_ block: Manual.Block) -> some View {
        switch block {
        case .heading(let h):
            let size: CGFloat = h.level == 1 ? 26 : h.level == 2 ? 21 : h.level == 3 ? 16 : 14
            VStack(alignment: .leading, spacing: 6) {
                text(h.title).font(.system(size: size, weight: .bold))
                if h.level <= 2 { Divider() }
            }
            .padding(.top, h.level <= 2 ? 6 : 8)
        case .paragraph(let t):
            text(t).fixedSize(horizontal: false, vertical: true).lineSpacing(2)
        case .list(let ordered, let start, let items):
            VStack(alignment: .leading, spacing: 5) {
                ForEach(Array(items.enumerated()), id: \.offset) { n, item in
                    HStack(alignment: .firstTextBaseline, spacing: 7) {
                        Text(ordered ? "\(start + n)." : "•")
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                            .frame(minWidth: ordered ? 20 : 10, alignment: .trailing)
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(Array(item.enumerated()), id: \.offset) { _, inner in
                                ManualBlockView(block: inner, query: query, images: images)
                            }
                        }
                    }
                }
            }
        case .table(let header, let alignments, let rows):
            Grid(alignment: .topLeading, horizontalSpacing: 16, verticalSpacing: 6) {
                GridRow {
                    ForEach(Array(header.enumerated()), id: \.offset) { c, cell in
                        text(cell).fontWeight(.semibold).fixedSize(horizontal: false, vertical: true)
                            .gridColumnAlignment(alignment(alignments, c))
                    }
                }
                Divider()
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    GridRow {
                        ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                            text(cell).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 7).stroke(Color.primary.opacity(0.13)))
        case .code(let t):
            Text(t)
                .font(.system(size: 12, design: .monospaced))
                .fixedSize(horizontal: false, vertical: true)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(0.06)))
        case .quote(let inner):
            HStack(alignment: .top, spacing: 10) {
                RoundedRectangle(cornerRadius: 1.5).fill(Color.secondary.opacity(0.45)).frame(width: 3)
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(inner.enumerated()), id: \.offset) { _, b in ManualBlockView(block: b, query: query, images: images) }
                }
                .foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
        case .image(let alt, let path):
            if let images, let picture = NSImage(contentsOf: images.deletingLastPathComponent().appendingPathComponent(path)) {
                let width = (picture.representations.first.map { CGFloat($0.pixelsWide) } ?? picture.size.width) / 2
                VStack(alignment: .leading, spacing: 4) {
                    Image(nsImage: picture)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .frame(maxWidth: max(width, 200))
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.primary.opacity(0.12)))
                    if !alt.isEmpty { text(alt).font(.caption).foregroundStyle(.secondary) }
                }
                .padding(.vertical, 4)
            } else {
                Label(alt.isEmpty ? path : alt, systemImage: "photo").foregroundStyle(.secondary)
            }
        case .rule:
            Divider().padding(.vertical, 4)
        }
    }

    private func alignment(_ all: [Manual.Alignment], _ column: Int) -> HorizontalAlignment {
        switch column < all.count ? all[column] : .leading {
        case .leading: return .leading
        case .center: return .center
        case .trailing: return .trailing
        }
    }
}

// MARK: - The Help menu's search field

/// Typing in the Help menu's search field lists the manual's sections that mention it, beside
/// the menu commands macOS finds itself. Choosing one opens the manual there.
final class ManualSearch: NSObject, NSUserInterfaceItemSearching {
    static let shared = ManualSearch()

    static func install() { NSApp.registerUserInterfaceItemSearchHandler(shared) }

    func searchForItems(withSearch searchString: String, resultLimit: Int, matchedItemHandler handleMatchedItems: @escaping ([Any]) -> Void) {
        guard let manual = HelpCenter.shared.manual else { return handleMatchedItems([]) }
        // Sections whose title has the words come first, then those that mention them most.
        let words = searchString.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        func score(_ hit: (heading: Manual.Heading, hits: Int)) -> Int {
            let title = Manual.plainInline(hit.heading.title).lowercased()
            let inTitle = words.filter { title.contains($0) }.count
            return (inTitle == words.count ? 10_000 : inTitle * 1_000) + hit.hits
        }
        let found = manual.search(searchString).sorted { score($0) > score($1) }.prefix(max(resultLimit, 1))
        handleMatchedItems(found.map { $0.heading.slug })
    }

    func localizedTitles(forItem item: Any) -> [String] {
        guard let slug = item as? String, let h = HelpCenter.shared.manual?.heading(slug) else { return [] }
        return [Manual.plainInline(h.title)]
    }

    func performAction(forItem item: Any) {
        guard let slug = item as? String else { return }
        HelpCenter.shared.open(slug: slug)
    }

    func showAllHelpTopics(forSearch searchString: String) {
        HelpCenter.shared.open()
    }
}
