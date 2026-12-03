import Foundation
import TBCore

// Notes: what is left on accounts, groupings, journal entries, binder files and trial balances,
// or on the file as a whole.

extension MCPServer {

    static let noteKinds = ["general", "account", "grouping", "entry", "file", "trial_balance"]

    var noteTools: [Tool] {
        [
            Tool("tb_notes", "Notes", .read,
                 "The notes in the file: open points, review comments and reminders left on an account, a grouping, a journal entry, a binder file, a trial balance, a line of a report, or on the file as a whole. For each: its id, what it is on, who wrote it and when, whether it is open or cleared (dealt with), whether it rolls forward to next year, and its text (Markdown). A note marked “no longer in the file” is on something that has since been deleted. Read the open notes before starting work on a file: they are what the preparer or reviewer wanted dealt with.",
                 [Common.file,
                  opt("status", Schema.string("open (default), cleared, or all.", oneOf: ["open", "cleared", "all"])),
                  opt("on", Schema.string("Only notes on this kind of thing.", oneOf: MCPServer.noteKinds + ["line"])),
                  opt("target", Schema.string("With on: only notes on this one account (number or name), grouping (code), entry (number), binder file (path or index) or trial balance (name).")),
                  opt("rolling_forward", Schema.bool("True for only the notes set to roll forward to next year.")),
                  opt("search", Schema.string("Only notes containing all of these words (text, what it is on, or who wrote it).")),
                  Common.limit(100, "notes"), Common.offset]) { try $0.notes($1) },

            Tool("tb_add_note", "Add a Note", .write,
                 "Leaves a note in the file, stamped with the time and “Claude (MCP)”. Use notes for what the user should see when they open the file: a question for the client, why an entry was posted, what could not be tied out, what is still to come. The text is Markdown (headings, lists, “- [ ]” checklists, bold, quotes). A note on an account or grouping shows on that line in every trial balance and report, unless trial_balance is given, in which case it belongs to that trial balance's line.",
                 [Common.file,
                  req("on", Schema.string("What the note is on. general: the file as a whole.", oneOf: MCPServer.noteKinds)),
                  req("text", Schema.string("The note, in Markdown.")),
                  opt("target", Schema.string("Which one (not for general): the account (number or name), grouping (code), journal entry (number, like “AJE-3”), binder file (path inside the binder, or index like “2000.02”) or trial balance (name).")),
                  opt("trial_balance", Schema.string("For an account or grouping: the one trial balance whose line the note is on. Left out, the note is on that account or grouping everywhere.")),
                  opt("roll_forward", Schema.bool("True for the note to come into next year's file at the next roll forward (where it arrives open). Default false."))]) { try $0.addNote($1) },

            Tool("tb_update_note", "Edit, Clear or Reopen a Note", .write,
                 "Changes a note: its text, whether it is cleared (dealt with; a cleared note is kept and can be reopened), and whether it rolls forward to next year. Only what is given changes. Clear a note only when what it asks for has been done, and say what was done in your answer to the user.",
                 [Common.file,
                  req("note", Schema.string("The note's id from tb_notes (the first eight characters are enough).")),
                  opt("text", Schema.string("New text, in Markdown, replacing what is there.")),
                  opt("cleared", Schema.bool("True to clear the note, false to reopen it.")),
                  opt("roll_forward", Schema.bool("Whether the note comes into next year's file at the next roll forward."))]) { try $0.updateNote($1) },

            Tool("tb_delete_notes", "Delete Notes", .destructive,
                 "Removes notes from the file for good (the change log keeps a line saying what each said). To mark a note as dealt with, clear it with tb_update_note instead: delete only notes left by mistake.",
                 [Common.file,
                  req("notes", Schema.strings("The ids of the notes to delete, from tb_notes."))]) { try $0.deleteNotes($1) },
        ]
    }

    // MARK: Reading

    func notes(_ a: Args) throws -> String {
        let url = try fileURL(a)
        let e = try load(url)
        guard !e.notes.isEmpty else { return "There are no notes in this file." }
        let status = a.text("status") ?? "open"
        var wanted: NoteTarget.Kind?
        if let on = a.text("on") { wanted = on == "trial_balance" ? .entity : NoteTarget.Kind(rawValue: on) }
        var one: NoteTarget?
        if let target = a.text("target") {
            guard let kind = wanted, kind != .general, kind != .line else {
                throw TBError("Give on (account, grouping, entry, file or trial_balance) along with target.")
            }
            one = try noteTarget(kind: kind, target, trialBalance: nil, url: url, in: e)
        }
        let words = (a.text("search") ?? "").lowercased().split(separator: " ").map(String.init)
        let files = Set(((try? binder(of: url))?.files ?? []).map(\.path))
        var found = e.notes.filter { n in
            if status == "open", n.cleared { return false }
            if status == "cleared", !n.cleared { return false }
            if let wanted, n.target.kind != wanted { return false }
            if let one, !(n.target.kind == one.kind && n.target.key == one.key) { return false }
            if a.has("rolling_forward"), n.rollForward != a.bool("rolling_forward") { return false }
            if !words.isEmpty {
                let hay = "\(n.text) \(n.label) \(e.label(for: n.target)) \(n.author.display)".lowercased()
                if !words.allSatisfy(hay.contains) { return false }
            }
            return true
        }
        found.sort { $0.createdAt > $1.createdAt }
        let open = e.notes.filter { !$0.cleared }.count
        var out = ["\(Text.plural(e.notes.count, "note")) in the file: \(open) open · \(e.notes.count - open) cleared · \(e.notes.filter(\.rollForward).count) set to roll forward."]
        guard !found.isEmpty else { return out[0] + " None fit what was asked for." }
        let page = Text.page(found, limit: a.int("limit", default: 100), offset: a.int("offset", default: 0), noun: "notes")
        for n in page.items {
            out.append("")
            var head = "[\(n.id.prefix(8))] \(n.cleared ? "CLEARED" : "OPEN") · on \(describe(n, in: e, files: files))"
            if n.rollForward { head += " · rolls forward" }
            if let year = n.fromYear { head += " · from \(year)" }
            out.append(head)
            var by = "  written \(n.createdAt) by \(n.author.display)"
            if n.modifiedAt != n.createdAt, !n.modifiedAt.isEmpty { by += " · edited \(n.modifiedAt)" }
            if n.cleared { by += " · cleared \(n.clearedAt)\(n.clearedBy.map { " by \($0.display)" } ?? "")" }
            out.append(by)
            out.append(n.text.split(separator: "\n", omittingEmptySubsequences: false).map { "  | " + $0 }.joined(separator: "\n"))
        }
        if !page.note.isEmpty { out.append(""); out.append(page.note) }
        return Text.bounded(out.joined(separator: "\n"))
    }

    /// What a note is on, in words, and whether that is still in the file.
    private func describe(_ n: Note, in e: Engagement, files: Set<String>) -> String {
        let t = n.target
        let gone: Bool
        switch t.kind {
        case .file: gone = !files.contains(t.key)
        case .line, .general: gone = false
        default: gone = !e.noteTargetExists(t)
        }
        let what: String
        switch t.kind {
        case .general: what = "the file as a whole"
        case .account: what = "account \(e.label(for: t))"
        case .grouping: what = "grouping \(e.label(for: t))"
        case .entry: what = "journal entry \(e.label(for: t))"
        case .file: what = "binder file \(t.key)"
        case .entity: what = "trial balance \(e.label(for: t))"
        case .line: what = "a report line: \(n.label.isEmpty ? t.key : n.label)"
        }
        return what + (gone ? " — no longer in the file" : "")
    }

    // MARK: Writing

    /// The thing a note is to be on, from what the caller typed.
    private func noteTarget(kind: NoteTarget.Kind, _ raw: String, trialBalance: String?, url: URL, in e: Engagement) throws -> NoteTarget {
        let entityID = try trialBalance.map { try entity($0, in: e).id }
        switch kind {
        case .account: return .account(try account(raw, in: e).id, entity: entityID)
        case .grouping: return .grouping(try grouping(raw, in: e).id, entity: entityID)
        case .entry: return .entry(try entry(raw, in: e).id)
        case .file: return .file(try item(raw, in: try binder(of: url), folder: false).path)
        case .entity: return .entity(try entity(raw, in: e).id)
        case .general: return .general
        case .line: throw TBError("A note on a report line is left in the app, on the line itself. Leave this one on the account, grouping or trial balance instead.")
        }
    }

    private func note(_ raw: String, in e: Engagement) throws -> Note {
        let typed = raw.stripped.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if let exact = e.note(typed) { return exact }
        let close = typed.count >= 6 ? e.notes.filter { $0.id.hasPrefix(typed) } : []
        guard close.count == 1 else {
            throw TBError(close.isEmpty ? "No note with the id “\(raw)”. tb_notes (with status all) lists them."
                                        : "\(close.count) notes have ids beginning “\(raw)”. Give more of the id.")
        }
        return close[0]
    }

    func addNote(_ a: Args) throws -> String {
        let url = try fileURL(a)
        let on = a.string("on")
        let kind: NoteTarget.Kind = on == "trial_balance" ? .entity : (NoteTarget.Kind(rawValue: on) ?? .general)
        var made: Note?
        let outcome = try change(url, "Add Note") { e in
            let target: NoteTarget
            if kind == .general {
                if a.text("target") != nil { throw TBError("A general note is on the file as a whole: leave target out, or say what the note is on.") }
                target = .general
            } else {
                guard let raw = a.text("target") else { throw TBError("Say which \(on.replacingOccurrences(of: "_", with: " ")) the note is on, in target.") }
                if a.text("trial_balance") != nil, kind != .account, kind != .grouping {
                    throw TBError("trial_balance goes with a note on an account or a grouping only.")
                }
                target = try self.noteTarget(kind: kind, raw, trialBalance: a.text("trial_balance"), url: url, in: e)
            }
            made = try e.addNote(on: target, text: a.raw("text") ?? "", rollForward: a.bool("roll_forward"), by: self.options.actor)
        }
        guard let n = made else { return outcome.summary }
        let files = Set(((try? binder(of: url))?.files ?? []).map(\.path))
        return "Added a note [\(n.id.prefix(8))] on \(describe(n, in: outcome.after, files: files))\(n.rollForward ? ", set to roll forward to next year" : "")."
    }

    func updateNote(_ a: Args) throws -> String {
        let url = try fileURL(a)
        guard a.has("text") || a.has("cleared") || a.has("roll_forward") else {
            throw TBError("Give what to change: text, cleared, or roll_forward.")
        }
        let before = try load(url)
        let n = try note(a.string("note"), in: before)
        var did: [String] = []
        var after = before
        if a.has("text"), let text = a.raw("text"), text != n.text {
            try after.editNote(n.id, text: text)
            did.append("its text was changed")
        }
        // Each kind of change is its own line of the change log, under the name the app gives it.
        var outcome = try commit(url, before: before, after: after, action: "Edit Note")
        if a.has("cleared"), a.bool("cleared") != n.cleared {
            let cleared = a.bool("cleared")
            outcome = try change(url, cleared ? "Clear Note" : "Reopen Note") { $0.setNoteCleared(cleared, [n.id], by: self.options.actor) }
            did.append(cleared ? "it was cleared" : "it was reopened")
        }
        if a.has("roll_forward"), a.bool("roll_forward") != n.rollForward {
            let on = a.bool("roll_forward")
            outcome = try change(url, on ? "Roll Notes Forward" : "Don't Roll Notes Forward") { $0.setNoteRollForward(on, [n.id]) }
            did.append(on ? "it now rolls forward to next year" : "it no longer rolls forward")
        }
        _ = outcome
        guard !did.isEmpty else { return "Nothing changed: the note already was that way." }
        return "Note [\(n.id.prefix(8))]: " + did.joined(separator: "; ") + "."
    }

    func deleteNotes(_ a: Args) throws -> String {
        let url = try fileURL(a)
        let e = try load(url)
        let doomed = try a.strings("notes").map { try note($0, in: e) }
        let ids = Set(doomed.map(\.id))
        try change(url, ids.count == 1 ? "Delete Note" : "Delete Notes") { $0.deleteNotes(ids) }
        return "Deleted \(Text.plural(ids.count, "note")): " + doomed.map { "[\($0.id.prefix(8))] “\($0.excerpt)”" }.joined(separator: "; ")
    }
}
