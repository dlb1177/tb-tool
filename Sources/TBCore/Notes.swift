import Foundation

/// What a note is attached to.
public struct NoteTarget: Equatable, Hashable, Sendable {
    public enum Kind: String, CaseIterable, Sendable {
        case account, grouping, entry, file, entity
        /// Any other line of a table: a total, a section heading, a line of the change log.
        case line
        /// Not attached to anything: a note about the file as a whole.
        case general

        public var label: String {
            switch self {
            case .account: return "Account"
            case .grouping: return "Grouping"
            case .entry: return "Journal entry"
            case .file: return "Binder file"
            case .entity: return "Trial balance"
            case .line: return "Report line"
            case .general: return "General"
            }
        }

        public var plural: String {
            switch self {
            case .account: return "Accounts"
            case .grouping: return "Groupings"
            case .entry: return "Journal entries"
            case .file: return "Binder files"
            case .entity: return "Trial balances"
            case .line: return "Report lines"
            case .general: return "General"
            }
        }
    }

    public var kind: Kind
    /// The account's id, the grouping's id, the entry's id, the file's path in the binder, the
    /// trial balance's id, or for a line the row's id in its table. Empty for a general note.
    public var key: String
    /// The trial balance the note belongs to, when it was left on a line of one. Nil for a note
    /// left where every trial balance is added together.
    public var entity: String?

    public init(kind: Kind, key: String, entity: String? = nil) {
        self.kind = kind
        self.key = key
        self.entity = entity
    }

    public static let general = NoteTarget(kind: .general, key: "")
    public static func account(_ id: String, entity: String? = nil) -> NoteTarget { NoteTarget(kind: .account, key: id, entity: entity) }
    public static func grouping(_ id: String, entity: String? = nil) -> NoteTarget { NoteTarget(kind: .grouping, key: id, entity: entity) }
    public static func entry(_ id: String) -> NoteTarget { NoteTarget(kind: .entry, key: id) }
    public static func file(_ path: String) -> NoteTarget { NoteTarget(kind: .file, key: path) }
    public static func entity(_ id: String) -> NoteTarget { NoteTarget(kind: .entity, key: id) }
    public static func line(_ rowID: String, entity: String? = nil) -> NoteTarget { NoteTarget(kind: .line, key: rowID, entity: entity) }
}

/// A note left on something in the file. The text is Markdown.
public struct Note: Equatable, Identifiable, Sendable {
    public var id: String
    public var target: NoteTarget
    /// The screen the note was left on ("consolidated", "entity:ashford", "report:taxBasis",
    /// "binder", "journal"…), so its link can go back there.
    public var place: String
    /// What the line said when the note was left ("1000 Cash – Operating"). Shown when the thing
    /// itself is no longer in the file.
    public var label: String
    public var text: String
    public var createdAt: String
    public var modifiedAt: String
    public var author: Actor
    /// Cleared: dealt with. A cleared note is kept, and can be reopened.
    public var cleared = false
    public var clearedAt = ""
    public var clearedBy: Actor?
    /// Whether the next roll forward takes this note into the new year (where it arrives uncleared).
    public var rollForward = false
    /// Set on a note that came in with a roll forward: the year it was written in.
    public var fromYear: Int?

    public init(id: String = UUID().uuidString.lowercased(), target: NoteTarget, place: String = "", label: String = "",
                text: String, author: Actor, at: String = Timestamp.now()) {
        self.id = id
        self.target = target
        self.place = place
        self.label = label
        self.text = text
        self.author = author
        self.createdAt = at
        self.modifiedAt = at
    }

    /// The first line of the note as plain text, for lists and the change log.
    public var excerpt: String { Markdown.excerpt(text) }
}

extension Engagement {

    public func note(_ id: String) -> Note? { notes.first { $0.id == id } }

    /// The notes on one thing. A note on an account or grouping left in one trial balance shows
    /// on that account's line there and wherever trial balances are added together; a note left
    /// on the consolidated line shows in every trial balance.
    public func notes(on target: NoteTarget, place: String? = nil) -> [Note] {
        notes.filter { Engagement.note($0, isOn: target, place: place) }
    }

    public static func note(_ n: Note, isOn target: NoteTarget, place: String? = nil) -> Bool {
        guard n.target.kind == target.kind, n.target.key == target.key else { return false }
        switch target.kind {
        case .account, .grouping:
            return n.target.entity == nil || target.entity == nil || n.target.entity == target.entity
        case .line:
            return place == nil || n.place == place
        case .entry, .file, .entity, .general:
            return true
        }
    }

    /// Adds a note. Empty text is refused.
    @discardableResult
    public mutating func addNote(on target: NoteTarget, place: String = "", label: String = "", text: String,
                                 rollForward: Bool = false, by actor: Actor, at: String = Timestamp.now()) throws -> Note {
        guard !text.trimmed.isEmpty else { throw TBError("Write something in the note first.") }
        var n = Note(target: target, place: place, label: label.isEmpty ? self.label(for: target) : label, text: text, author: actor, at: at)
        n.rollForward = rollForward
        notes.append(n)
        return n
    }

    /// Changes a note's text.
    public mutating func editNote(_ id: String, text: String, at: String = Timestamp.now()) throws {
        guard let i = notes.firstIndex(where: { $0.id == id }) else { throw TBError("That note is no longer in the file.") }
        guard !text.trimmed.isEmpty else { throw TBError("Write something in the note, or delete it.") }
        guard notes[i].text != text else { return }
        notes[i].text = text
        notes[i].modifiedAt = at
    }

    /// Clears a note (it has been dealt with), or reopens it.
    public mutating func setNoteCleared(_ cleared: Bool, _ ids: Set<String>, by actor: Actor, at: String = Timestamp.now()) {
        for i in notes.indices where ids.contains(notes[i].id) && notes[i].cleared != cleared {
            notes[i].cleared = cleared
            notes[i].clearedAt = cleared ? at : ""
            notes[i].clearedBy = cleared ? actor : nil
        }
    }

    public mutating func setNoteRollForward(_ on: Bool, _ ids: Set<String>) {
        for i in notes.indices where ids.contains(notes[i].id) { notes[i].rollForward = on }
    }

    public mutating func deleteNotes(_ ids: Set<String>) {
        notes.removeAll { ids.contains($0.id) }
    }

    /// Whether the thing a note is on is still in the file. (A binder file can't be checked here:
    /// the app looks in the folder.)
    public func noteTargetExists(_ t: NoteTarget) -> Bool {
        switch t.kind {
        case .account: return account(t.key) != nil && (t.entity.map { entity($0) != nil } ?? true)
        case .grouping: return grouping(t.key) != nil && (t.entity.map { entity($0) != nil } ?? true)
        case .entry: return entry(t.key) != nil
        case .entity: return entity(t.key) != nil
        case .file, .line, .general: return true
        }
    }

    /// What a note's target is called now: "Ashford · 1000 Cash – Operating", "AJE-01 · Record
    /// depreciation", a file's name. Empty when the thing is no longer in the file.
    public func label(for t: NoteTarget) -> String {
        let prefix = t.entity.flatMap { entity($0)?.name }.map { $0 + " · " } ?? ""
        switch t.kind {
        case .account: return account(t.key).map { prefix + $0.display } ?? ""
        case .grouping: return grouping(t.key).map { prefix + $0.display } ?? ""
        case .entry: return entry(t.key).map { $0.description.isEmpty ? $0.number : "\($0.number) · \($0.description)" } ?? ""
        case .entity: return entity(t.key)?.name ?? ""
        case .file: return (t.key as NSString).lastPathComponent
        case .line: return ""
        case .general: return "General"
        }
    }

    /// Moves notes on an account to the account's new id.
    mutating func moveNotes(fromAccount old: String, to new: String) {
        for i in notes.indices where notes[i].target.kind == .account && notes[i].target.key == old { notes[i].target.key = new }
    }

    /// Notes on files follow the files when they are renamed or moved in the binder.
    mutating func moveNotes(after renames: [BinderRename]) {
        let files = Dictionary(renames.filter { !$0.isFolder }.map { ($0.from, $0.to) }, uniquingKeysWith: { a, _ in a })
        let folders = renames.filter(\.isFolder)
        for i in notes.indices where notes[i].target.kind == .file {
            let path = notes[i].target.key
            if let to = files[path] {
                notes[i].target.key = to
            } else if let f = folders.first(where: { path == $0.from }) {
                notes[i].target.key = f.to
            } else if let f = folders.first(where: { path.hasPrefix($0.from + "/") }) {
                notes[i].target.key = f.to + path.dropFirst(f.from.count)
            }
        }
    }

    /// The notes next year's file starts with: the ones marked to roll forward, uncleared, with
    /// notes on journal entries moved to the entries' copies. A note on an entry that doesn't
    /// roll forward comes along as a general note that still says which entry it was about.
    func notesRolledForward(fromYear: Int, entryIDs: [String: String]) -> [Note] {
        notes.filter(\.rollForward).map { old in
            var n = old
            n.id = UUID().uuidString.lowercased()
            n.cleared = false
            n.clearedAt = ""
            n.clearedBy = nil
            n.fromYear = old.fromYear ?? fromYear
            let current = label(for: old.target)
            if !current.isEmpty { n.label = current }
            if old.target.kind == .entry {
                if let new = entryIDs[old.target.key] {
                    n.target.key = new
                } else {
                    n.target = .general
                    n.place = ""
                }
            }
            return n
        }
    }

    /// Plain lines saying what happened to the notes between an earlier state and this one.
    func noteChanges(since old: Engagement) -> [String] {
        guard notes != old.notes else { return [] }
        var out: [String] = []
        let was = Dictionary(old.notes.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let now = Set(notes.map(\.id))
        func on(_ n: Note, _ e: Engagement) -> String {
            let current = e.label(for: n.target)
            let name = current.isEmpty ? n.label : current
            return name.isEmpty || n.target.kind == .general ? "" : " on \(name)"
        }
        for n in notes {
            guard let o = was[n.id] else {
                out.append("Added a note\(on(n, self)): “\(n.excerpt)”")
                continue
            }
            if o.text != n.text { out.append("Edited the note\(on(n, self)): “\(n.excerpt)”") }
            if o.cleared != n.cleared { out.append("\(n.cleared ? "Cleared" : "Reopened") the note\(on(n, self)): “\(n.excerpt)”") }
            if o.rollForward != n.rollForward {
                out.append("The note\(on(n, self)) “\(n.excerpt)” \(n.rollForward ? "rolls forward to next year" : "no longer rolls forward")")
            }
        }
        for o in old.notes where !now.contains(o.id) { out.append("Deleted the note\(on(o, old)): “\(o.excerpt)”") }
        return out
    }
}

// MARK: - JSON

extension Store {

    static func json(_ n: Note) -> JSONValue {
        var fields = [
            JSONField("id", .string(n.id)),
            JSONField("on", .string(n.target.kind.rawValue)),
        ]
        if n.target.kind != .general { fields.append(JSONField("key", .string(n.target.key))) }
        if let entity = n.target.entity { fields.append(JSONField("entity", .string(entity))) }
        fields += [
            JSONField("place", .string(n.place)),
            JSONField("label", .string(n.label)),
            JSONField("text", .string(n.text)),
            JSONField("createdAt", .string(n.createdAt)),
            JSONField("modifiedAt", .string(n.modifiedAt)),
            JSONField("by", json(n.author)),
            JSONField("cleared", .bool(n.cleared)),
        ]
        if n.cleared {
            fields.append(JSONField("clearedAt", .string(n.clearedAt)))
            if let by = n.clearedBy { fields.append(JSONField("clearedBy", json(by))) }
        }
        fields.append(JSONField("rollForward", .bool(n.rollForward)))
        if let year = n.fromYear { fields.append(JSONField("fromYear", .int(year))) }
        return .object(fields)
    }

    static func decodeNote(_ any: Any, path: String) throws -> Note {
        let o = try JSONObject(any, path)
        let kindText = o.optString("on", default: "general")
        guard let kind = NoteTarget.Kind(rawValue: kindText) else {
            throw TBError("\(path): a note can't be on “\(kindText)”. Use account, grouping, entry, file, entity, line or general.")
        }
        let key = o.optString("key")
        guard kind == .general || !key.isEmpty else { throw TBError("\(path): a note on \(kind.label.lowercased()) needs a “key” saying which one.") }
        let created = o.optString("createdAt", default: Timestamp.now())
        var n = Note(target: NoteTarget(kind: kind, key: kind == .general ? "" : key, entity: o.optStringOrNil("entity")),
                     place: o.optString("place"), label: o.optString("label"), text: o.optString("text"),
                     author: try actor(o.dict["by"], "\(path).by"), at: created)
        if let id = o.optStringOrNil("id") { n.id = id }
        n.modifiedAt = o.optStringOrNil("modifiedAt") ?? created
        n.cleared = (o.dict["cleared"] as? Bool) ?? false
        if n.cleared {
            n.clearedAt = o.optString("clearedAt")
            if let by = o.dict["clearedBy"] { n.clearedBy = try actor(by, "\(path).clearedBy") }
        }
        n.rollForward = (o.dict["rollForward"] as? Bool) ?? false
        n.fromYear = o.int("fromYear")
        return n
    }
}

// MARK: - Markdown

/// One block of a note's Markdown, ready to lay out.
public enum MarkdownBlock: Equatable, Sendable {
    case heading(level: Int, text: String)
    case paragraph(String)
    case bullet(indent: Int, text: String)
    case numbered(indent: Int, marker: String, text: String)
    /// A checklist item. `line` is its line in the note's text, so ticking it can rewrite that line.
    case check(indent: Int, done: Bool, text: String, line: Int)
    case quote(String)
    case code(String)
    case rule
    case table(header: [String], rows: [[String]])
}

/// The Markdown a note is written in: headings, lists, checklists, quotes, code, tables and rules
/// as blocks; bold, italic, code, strikethrough and links inside a line.
public enum Markdown {

    public static func blocks(_ text: String) -> [MarkdownBlock] {
        var out: [MarkdownBlock] = []
        var paragraph: [String] = []
        var quote: [String] = []
        func flush() {
            if !paragraph.isEmpty { out.append(.paragraph(paragraph.joined(separator: "\n"))) }
            if !quote.isEmpty { out.append(.quote(quote.joined(separator: "\n"))) }
            paragraph = []
            quote = []
        }
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var i = 0
        while i < lines.count {
            let raw = lines[i]
            let line = raw.trimmingCharacters(in: .whitespaces)
            let indent = raw.prefix { $0 == " " || $0 == "\t" }.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) } / 2
            if line.hasPrefix("```") {
                flush()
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
            if line.isEmpty {
                flush()
            } else if let h = heading(line) {
                flush()
                out.append(.heading(level: h.0, text: h.1))
            } else if isRule(line) {
                flush()
                out.append(.rule)
            } else if line.hasPrefix(">") {
                if !paragraph.isEmpty { flush() }
                quote.append(String(line.dropFirst()).trimmingCharacters(in: .whitespaces))
            } else if let item = listItem(line) {
                flush()
                if let done = item.done {
                    out.append(.check(indent: indent, done: done, text: item.text, line: i))
                } else if let marker = item.marker {
                    out.append(.numbered(indent: indent, marker: marker, text: item.text))
                } else {
                    out.append(.bullet(indent: indent, text: item.text))
                }
            } else if line.hasPrefix("|"), i + 1 < lines.count, isTableRule(lines[i + 1]) {
                flush()
                let header = cells(line)
                var rows: [[String]] = []
                i += 2
                while i < lines.count, lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("|") {
                    var row = cells(lines[i])
                    while row.count < header.count { row.append("") }
                    rows.append(Array(row.prefix(header.count)))
                    i += 1
                }
                out.append(.table(header: header, rows: rows))
                continue
            } else {
                if !quote.isEmpty { flush() }
                paragraph.append(line)
            }
            i += 1
        }
        flush()
        return out
    }

    private static func heading(_ line: String) -> (Int, String)? {
        let hashes = line.prefix { $0 == "#" }.count
        guard hashes >= 1, hashes <= 6, line.dropFirst(hashes).first == " " else { return nil }
        return (hashes, line.dropFirst(hashes).trimmingCharacters(in: .whitespaces))
    }

    private static func isRule(_ line: String) -> Bool {
        let compact = line.filter { $0 != " " }
        return compact.count >= 3 && (compact.allSatisfy { $0 == "-" } || compact.allSatisfy { $0 == "*" } || compact.allSatisfy { $0 == "_" })
    }

    private static func isTableRule(_ line: String) -> Bool {
        let t = line.trimmingCharacters(in: .whitespaces)
        return t.hasPrefix("|") && t.contains("-") && t.allSatisfy { "|-: ".contains($0) }
    }

    private static func cells(_ line: String) -> [String] {
        var t = line.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("|") { t.removeFirst() }
        if t.hasSuffix("|") { t.removeLast() }
        return t.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
    }

    private static func listItem(_ line: String) -> (marker: String?, done: Bool?, text: String)? {
        for bullet in ["- ", "* ", "+ ", "• "] where line.hasPrefix(bullet) {
            let rest = String(line.dropFirst(bullet.count)).trimmingCharacters(in: .whitespaces)
            for (box, done) in [("[ ]", false), ("[x]", true), ("[X]", true)] where rest.hasPrefix(box) {
                return (nil, done, String(rest.dropFirst(3)).trimmingCharacters(in: .whitespaces))
            }
            return (nil, nil, rest)
        }
        let digits = line.prefix { $0.isNumber }
        if !digits.isEmpty, digits.count <= 4 {
            let after = line.dropFirst(digits.count)
            if (after.hasPrefix(". ") || after.hasPrefix(") ")) {
                return (String(digits) + ".", nil, after.dropFirst(2).trimmingCharacters(in: .whitespaces))
            }
        }
        return nil
    }

    /// Ticks or unticks the checklist item on a line of the text.
    public static func togglingCheck(line index: Int, in text: String) -> String {
        var lines = text.components(separatedBy: "\n")
        guard index >= 0, index < lines.count else { return text }
        let line = lines[index]
        if let r = line.range(of: "[ ]") {
            lines[index] = line.replacingCharacters(in: r, with: "[x]")
        } else if let r = line.range(of: "[x]", options: .caseInsensitive) {
            lines[index] = line.replacingCharacters(in: r, with: "[ ]")
        }
        return lines.joined(separator: "\n")
    }

    /// The text without its Markdown marks, on one line: for lists, searching and the change log.
    public static func plain(_ text: String) -> String {
        var parts: [String] = []
        for block in blocks(text) {
            switch block {
            case .heading(_, let t), .paragraph(let t), .quote(let t), .bullet(_, let t), .numbered(_, _, let t): parts.append(inline(t))
            case .check(_, let done, let t, _): parts.append((done ? "☑ " : "☐ ") + inline(t))
            case .code(let t): parts.append(t)
            case .rule: break
            case .table(let header, let rows): parts.append(([header] + rows).map { $0.map(inline).joined(separator: " | ") }.joined(separator: "; "))
            }
        }
        return parts.joined(separator: " ").components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// The first line or so of a note as plain text.
    public static func excerpt(_ text: String, limit: Int = 90) -> String {
        let p = plain(text)
        return p.count <= limit ? p : String(p.prefix(limit - 1)).trimmingCharacters(in: .whitespaces) + "…"
    }

    /// A line without bold, italic, code and strikethrough marks, and with links as their text.
    static func inline(_ s: String) -> String {
        var t = s
        t = t.replacingOccurrences(of: #"!?\[([^\]]*)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
        for mark in ["**", "__", "~~", "`"] { t = t.replacingOccurrences(of: mark, with: "") }
        t = t.replacingOccurrences(of: #"(?<![\w*])[*_](\S(?:.*?\S)?)[*_](?![\w*])"#, with: "$1", options: .regularExpression)
        return t
    }
}
