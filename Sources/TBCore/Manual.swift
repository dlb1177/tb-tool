import Foundation

/// The manual (docs/MANUAL.md) read for showing inside the app: its blocks, its headings with the
/// anchors GitHub gives them (so the manual's own links work in both places), and plain text for
/// searching. It reads the Markdown the manual is written in: headings, paragraphs whose lines are
/// wrapped, bulleted and numbered lists (nested, with wrapped items), tables, fenced code, quotes,
/// rules and images.
public struct Manual: Sendable {
    public struct Heading: Equatable, Sendable, Identifiable {
        public var level: Int
        public var title: String
        public var slug: String
        public var id: String { slug }
    }

    public enum Alignment: Equatable, Sendable { case leading, center, trailing }

    public indirect enum Block: Equatable, Sendable {
        case heading(Heading)
        case paragraph(String)
        /// Each item is its own blocks: usually one paragraph, sometimes a paragraph and a list inside.
        case list(ordered: Bool, start: Int, items: [[Block]])
        case table(header: [String], alignments: [Alignment], rows: [[String]])
        case code(String)
        case quote([Block])
        case image(alt: String, path: String)
        case rule
    }

    public let blocks: [Block]
    public let headings: [Heading]
    /// For each block, the slug of the section (the nearest heading above it) it is in.
    public let sectionOf: [String]
    /// For each block, its words without the Markdown, lowercased, for searching.
    public let searchText: [String]

    public init(markdown: String) {
        var parser = Parser(lines: markdown.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n"))
        let blocks = parser.blocks(parser.lines)
        self.blocks = blocks
        self.headings = parser.headings
        var section = ""
        var sections: [String] = []
        var texts: [String] = []
        for block in blocks {
            if case .heading(let h) = block { section = h.slug }
            sections.append(section)
            texts.append(Manual.plain(block).lowercased())
        }
        sectionOf = sections
        searchText = texts
    }

    public func heading(_ slug: String) -> Heading? { headings.first { $0.slug == slug } }

    /// The block a heading starts at.
    public func index(of slug: String) -> Int? {
        blocks.firstIndex { if case .heading(let h) = $0 { return h.slug == slug }; return false }
    }

    /// The sections that mention every word of `query`, in the manual's order, with how many of
    /// their blocks do. A section's own title counts.
    public func search(_ query: String) -> [(heading: Heading, hits: Int)] {
        let words = query.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return [] }
        var hits: [String: Int] = [:]
        var order: [String] = []
        // A section matches when, taken together, its blocks hold every word.
        var sectionText: [String: String] = [:]
        for (i, text) in searchText.enumerated() {
            let slug = sectionOf[i]
            guard !slug.isEmpty else { continue }
            if sectionText[slug] == nil { order.append(slug) }
            sectionText[slug, default: ""] += " " + text
            if words.contains(where: { text.contains($0) }) { hits[slug, default: 0] += 1 }
        }
        return order.compactMap { slug in
            guard let text = sectionText[slug], words.allSatisfy({ text.contains($0) }), let h = heading(slug) else { return nil }
            return (h, hits[slug] ?? 0)
        }
    }

    /// The blocks that contain every word of `query`, in order.
    public func matches(_ query: String) -> [Int] {
        let words = query.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return [] }
        return searchText.indices.filter { i in words.contains { searchText[i].contains($0) } }
    }

    // MARK: Anchors

    /// The anchor GitHub gives a heading: lowercase, letters, digits, hyphens and underscores kept,
    /// each space a hyphen, everything else dropped. "15. Tools: Claude inside TB Tool" →
    /// "15-tools-claude-inside-tb-tool".
    public static func slug(_ title: String) -> String {
        var out = ""
        for ch in plainInline(title).lowercased() {
            if ch.isLetter || ch.isNumber || ch == "-" || ch == "_" {
                out.append(ch)
            } else if ch == " " {
                out.append("-")
            }
        }
        return out
    }

    // MARK: Plain text

    /// A line's words without its Markdown: `code`, **bold**, *italic*, [link](target) → link.
    public static func plainInline(_ s: String) -> String {
        var t = s
        // Links and images: keep the text.
        while let open = t.range(of: "]("), let start = t[..<open.lowerBound].lastIndex(of: "["),
              let close = t[open.upperBound...].firstIndex(of: ")") {
            var label = String(t[t.index(after: start)..<open.lowerBound])
            if start > t.startIndex, t[t.index(before: start)] == "!" { label = "" }
            let from = start > t.startIndex && t[t.index(before: start)] == "!" ? t.index(before: start) : start
            t.replaceSubrange(from...close, with: label)
        }
        for mark in ["**", "`"] { t = t.replacingOccurrences(of: mark, with: "") }
        // A single * or _ used for italics; a lone * in text ("*.xlsx") is rare in the manual.
        t = t.replacingOccurrences(of: "*", with: "")
        return t.replacingOccurrences(of: "\\|", with: "|")
    }

    static func plain(_ block: Block) -> String {
        switch block {
        case .heading(let h): return h.title
        case .paragraph(let t): return plainInline(t)
        case .list(_, _, let items): return items.flatMap { $0 }.map(plain).joined(separator: " ")
        case .table(let header, _, let rows): return (header + rows.flatMap { $0 }).map(plainInline).joined(separator: " ")
        case .code(let t): return t
        case .quote(let inner): return inner.map(plain).joined(separator: " ")
        case .image(let alt, _): return alt
        case .rule: return ""
        }
    }

    // MARK: Reading the Markdown

    private struct Parser {
        let lines: [String]
        var headings: [Heading] = []
        var used: [String: Int] = [:]

        init(lines: [String]) { self.lines = lines }

        static func indent(_ line: String) -> Int {
            line.prefix { $0 == " " || $0 == "\t" }.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
        }

        static func isBlank(_ line: String) -> Bool { line.allSatisfy(\.isWhitespace) }

        /// A list marker at the start of the line: (indent, ordered, number, where the item's text starts).
        static func marker(_ line: String) -> (indent: Int, ordered: Bool, number: Int, content: Int)? {
            let indent = Parser.indent(line)
            let rest = line.drop { $0 == " " || $0 == "\t" }
            if let first = rest.first, "-*+".contains(first), rest.dropFirst().first == " " {
                // "---" and "***" are rules, not lists.
                return (indent, false, 0, indent + 2)
            }
            let digits = rest.prefix { $0.isNumber }
            if !digits.isEmpty, digits.count <= 3, rest.dropFirst(digits.count).hasPrefix(". "), let n = Int(digits) {
                return (indent, true, n, indent + digits.count + 2)
            }
            return nil
        }

        static func heading(_ line: String) -> (Int, String)? {
            let hashes = line.prefix { $0 == "#" }
            guard (1...6).contains(hashes.count), line.dropFirst(hashes.count).first == " " else { return nil }
            return (hashes.count, line.dropFirst(hashes.count).trimmingCharacters(in: .whitespaces))
        }

        static func isRule(_ line: String) -> Bool {
            let t = line.trimmingCharacters(in: .whitespaces)
            return t.count >= 3 && (Set(t) == ["-"] || Set(t) == ["*"] || Set(t) == ["_"])
        }

        static func image(_ line: String) -> (String, String)? {
            let t = line.trimmingCharacters(in: .whitespaces)
            guard t.hasPrefix("!["), t.hasSuffix(")"), let mid = t.range(of: "](") else { return nil }
            let alt = String(t[t.index(t.startIndex, offsetBy: 2)..<mid.lowerBound])
            return (alt, String(t[mid.upperBound..<t.index(before: t.endIndex)]))
        }

        static func isTableSeparator(_ line: String) -> Bool {
            let t = line.trimmingCharacters(in: .whitespaces)
            guard t.contains("-"), t.contains("|") || t.hasPrefix(":") || t.hasPrefix("-") else { return false }
            return t.allSatisfy { "|:- ".contains($0) }
        }

        static func cells(_ line: String) -> [String] {
            var t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("|") { t.removeFirst() }
            if t.hasSuffix("|") && !t.hasSuffix("\\|") { t.removeLast() }
            var out: [String] = []
            var cell = ""
            var inCode = false
            var previous: Character = " "
            for ch in t {
                if ch == "`" { inCode.toggle() }
                if ch == "|" && !inCode && previous != "\\" {
                    out.append(cell.trimmingCharacters(in: .whitespaces))
                    cell = ""
                } else {
                    cell.append(ch)
                }
                previous = ch
            }
            out.append(cell.trimmingCharacters(in: .whitespaces))
            return out.map { $0.replacingOccurrences(of: "\\|", with: "|") }
        }

        /// Starts something other than a paragraph's next line.
        static func startsBlock(_ line: String) -> Bool {
            let t = line.trimmingCharacters(in: .whitespaces)
            return t.hasPrefix("```") || heading(t) != nil || t.hasPrefix(">") || t.hasPrefix("|") || isRule(t)
                || image(t) != nil || marker(line) != nil
        }

        mutating func blocks(_ lines: [String]) -> [Block] {
            var out: [Block] = []
            var i = 0
            while i < lines.count {
                let line = lines[i]
                let t = line.trimmingCharacters(in: .whitespaces)
                if Parser.isBlank(line) {
                    i += 1
                    continue
                }
                if t.hasPrefix("```") {
                    var code: [String] = []
                    i += 1
                    while i < lines.count, !lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                        code.append(lines[i])
                        i += 1
                    }
                    out.append(.code(code.joined(separator: "\n")))
                    i += 1
                    continue
                }
                if let (level, title) = Parser.heading(t) {
                    var slug = Manual.slug(title)
                    if let n = used[slug] {
                        used[slug] = n + 1
                        slug += "-\(n + 1)"
                    } else {
                        used[slug] = 0
                    }
                    let h = Heading(level: level, title: title, slug: slug)
                    headings.append(h)
                    out.append(.heading(h))
                    i += 1
                    continue
                }
                if Parser.isRule(t) {
                    out.append(.rule)
                    i += 1
                    continue
                }
                if let (alt, path) = Parser.image(t) {
                    out.append(.image(alt: alt, path: path))
                    i += 1
                    continue
                }
                if t.hasPrefix("|"), i + 1 < lines.count, Parser.isTableSeparator(lines[i + 1]) {
                    let header = Parser.cells(t)
                    let alignments: [Alignment] = Parser.cells(lines[i + 1]).map { spec in
                        spec.hasPrefix(":") && spec.hasSuffix(":") ? .center : (spec.hasSuffix(":") ? .trailing : .leading)
                    }
                    var rows: [[String]] = []
                    i += 2
                    while i < lines.count, lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("|") {
                        var row = Parser.cells(lines[i])
                        if row.count < header.count { row += Array(repeating: "", count: header.count - row.count) }
                        rows.append(Array(row.prefix(header.count)))
                        i += 1
                    }
                    out.append(.table(header: header, alignments: alignments, rows: rows))
                    continue
                }
                if t.hasPrefix(">") {
                    var inner: [String] = []
                    while i < lines.count {
                        let q = lines[i].trimmingCharacters(in: .whitespaces)
                        guard q.hasPrefix(">") else { break }
                        var body = q.dropFirst()
                        if body.first == " " { body = body.dropFirst() }
                        inner.append(String(body))
                        i += 1
                    }
                    out.append(.quote(blocks(inner)))
                    continue
                }
                if let first = Parser.marker(line) {
                    out.append(list(lines, &i, first))
                    continue
                }
                // A paragraph: its lines joined, up to a blank line or the start of something else.
                var text = [t]
                i += 1
                while i < lines.count, !Parser.isBlank(lines[i]), !Parser.startsBlock(lines[i]) {
                    text.append(lines[i].trimmingCharacters(in: .whitespaces))
                    i += 1
                }
                out.append(.paragraph(text.joined(separator: " ")))
            }
            return out
        }

        /// A list starting at line `i`, with its items' wrapped lines and anything nested in them.
        mutating func list(_ lines: [String], _ i: inout Int, _ first: (indent: Int, ordered: Bool, number: Int, content: Int)) -> Block {
            var items: [[Block]] = []
            while i < lines.count {
                guard let m = Parser.marker(lines[i]), m.ordered == first.ordered, abs(m.indent - first.indent) <= 1 else { break }
                let line = lines[i]
                var body = [String(line.dropFirst(min(m.content, line.count)))]
                i += 1
                while i < lines.count {
                    let next = lines[i]
                    if Parser.isBlank(next) {
                        // A blank line inside an item only when what follows is indented under it.
                        var j = i + 1
                        while j < lines.count, Parser.isBlank(lines[j]) { j += 1 }
                        if j < lines.count, Parser.indent(lines[j]) >= m.content {
                            body.append("")
                            i += 1
                            continue
                        }
                        break
                    }
                    let indent = Parser.indent(next)
                    if indent > m.indent {
                        // Under this item: a wrapped line, or a list or paragraph inside it.
                        body.append(String(next.dropFirst(min(indent, m.content))))
                        i += 1
                        continue
                    }
                    if Parser.marker(next) != nil || Parser.startsBlock(next) { break }
                    // A line not indented, straight after the item's text: still the item's text.
                    body.append(next)
                    i += 1
                }
                items.append(blocks(body))
                // Items separated by a blank line are still one list.
                var j = i
                while j < lines.count, Parser.isBlank(lines[j]) { j += 1 }
                if j > i, j < lines.count, let m2 = Parser.marker(lines[j]), m2.ordered == first.ordered, abs(m2.indent - first.indent) <= 1 {
                    i = j
                }
            }
            return .list(ordered: first.ordered, start: first.number, items: items)
        }
    }
}

/// Where each screen and window is explained in the manual: the anchor of its section.
public enum ManualTopic: String, CaseIterable, Sendable {
    case contents = "contents"
    case gettingStarted = "3-installing-and-opening"
    case help = "getting-help-in-the-app"
    case newFile = "a-new-file"
    case fileSettings = "changing-it-later"
    case appSettings = "settings-for-the-app-itself"
    case binderLayout = "the-binder-layout-for-new-files"
    case importing = "5-importing-trial-balances"
    case nameReview = "when-the-file-names-an-account-differently"
    case consolidated = "consolidated"
    case trialBalance = "one-trial-balance"
    case byGrouping = "one-trial-balance-by-grouping"
    case trialBalanceDetails = "a-trial-balances-name-and-activity-number"
    case activity = "account-activity"
    case balances = "changing-balances-by-hand"
    case grids = "7-working-in-a-grid"
    case zoom = "zooming-in-and-out"
    case journal = "8-journal-entries"
    case writingEntry = "writing-an-entry"
    case references = "references"
    case accounts = "9-accounts"
    case aiGrouping = "grouping-accounts-with-ai"
    case chartImport = "reusing-a-chart-between-files"
    case groupings = "10-groupings"
    case groupingList = "the-grouping-list"
    case groupingReports = "grouping-reports"
    case groupingImport = "moving-lists-between-files"
    case binder = "11-the-binder"
    case binderScreen = "the-binder-screen"
    case placeholders = "placeholders"
    case droppedOnFile = "a-file-dropped-on-another-file-a-new-version-or-its-index"
    case bringingIn = "bringing-files-in-from-finder"
    case dragging = "dragging-to-move-and-renumber"
    case setIndex = "setting-one-index"
    case signOffs = "signing-off-workpapers"
    case movingFolder = "moving-a-clients-folder-or-sending-it-to-another-mac"
    case notes = "12-notes"
    case leavingNote = "leaving-a-note"
    case notesScreen = "the-notes-screen"
    case priorYears = "13-prior-years-and-rolling-forward"
    case rollForward = "rolling-forward"
    case reports = "14-reports-and-exports"
    case exporting = "exporting"
    case tools = "15-tools-claude-inside-tb-tool"
    case tieOut = "tying-out-to-the-prior-year-return"
    case claude = "16-claude-working-on-the-whole-client"
    case saving = "17-saving-undo-backups-and-the-data-check"
    case changeLog = "the-change-log"
    case jsonFile = "18-the-json-file"
    case commandLine = "19-the-command-line"
    case shortcuts = "20-menus-and-shortcuts"
    case whereKept = "21-where-things-are-kept"
    case troubleshooting = "23-troubleshooting"
}
