import AppKit
import SwiftUI
import TBCore

/// What a note window was opened for: an existing note, or a new one on something.
struct NoteRequest {
    var noteID: String?
    var target: NoteTarget
    var place: String
    var label: String
}

extension AppModel {

    // MARK: Looking notes up

    /// The notes on one thing, oldest first. A line's notes belong to the screen they were left on.
    func notes(on target: NoteTarget, place: String? = nil) -> [Note] {
        (noteIndex[AppModel.noteKey(target)] ?? []).filter { Engagement.note($0, isOn: target, place: target.kind == .line ? place : nil) }
    }

    func noteMark(on target: NoteTarget, place: String? = nil) -> NoteMark? {
        let found = notes(on: target, place: place)
        if found.isEmpty { return nil }
        return found.contains { !$0.cleared } ? .open : .cleared
    }

    /// The right-click items for something notes can be left on: Add Note, and its notes to open.
    func noteMenuItems(on target: NoteTarget, place: String, label: String) -> [NSMenuItem] {
        guard engagement != nil else { return [] }
        var items: [NSMenuItem] = [ActionItem("Add Note…") { [weak self] in self?.showNewNote(on: target, place: place, label: label) }]
        let existing = notes(on: target, place: place)
        for n in existing.prefix(8) {
            items.append(ActionItem("\(n.cleared ? "Cleared Note" : "Open Note"): “\(Markdown.excerpt(n.text, limit: 44))”") { [weak self] in self?.showNote(n.id) })
        }
        let open = Set(existing.filter { !$0.cleared }.map(\.id))
        if !open.isEmpty {
            items.append(ActionItem(open.count == 1 ? "Clear Note" : "Clear \(open.count) Notes") { [weak self] in self?.setNotesCleared(open, true) })
        }
        return items
    }

    // MARK: Windows

    func showNewNote(on target: NoteTarget, place: String, label: String) {
        guard let e = engagement else { return }
        let current = e.label(for: target)
        let request = NoteRequest(noteID: nil, target: target, place: place, label: target.kind == .line || current.isEmpty ? label : current)
        openNoteWindow(request, key: "note:new:\(UUID().uuidString)")
    }

    func showNote(_ id: String) {
        guard let n = engagement?.note(id) else { return }
        openNoteWindow(NoteRequest(noteID: id, target: n.target, place: n.place, label: n.label), key: "note:\(id)")
    }

    private func openNoteWindow(_ request: NoteRequest, key: String) {
        let guardBox = CloseGuard()
        guardBox.what = "what you wrote in this note"
        Windows.shared.show(key, title: request.noteID == nil ? "New Note" : "Note", size: NSSize(width: 780, height: 500),
                            minSize: NSSize(width: 460, height: 300), frameName: "note", closeGuard: guardBox) {
            NoteEditorView(request: request, windowKey: key, closeGuard: guardBox)
        }
    }

    // MARK: Changing notes

    /// Saves what a note window holds: a new note, or an existing note's text and roll forward choice.
    @discardableResult
    func saveNote(_ request: NoteRequest, text: String, rollForward: Bool) -> String? {
        if let id = request.noteID {
            let ok = mutate("Edit Note") { e in
                try e.editNote(id, text: text)
                e.setNoteRollForward(rollForward, [id])
            }
            return ok ? id : nil
        }
        var made: String?
        let actor = self.actor
        let ok = mutate("Add Note") { e in
            made = try e.addNote(on: request.target, place: request.place, label: request.label, text: text, rollForward: rollForward, by: actor).id
        }
        return ok ? made : nil
    }

    func setNotesCleared(_ ids: Set<String>, _ cleared: Bool) {
        let actor = self.actor
        mutate(cleared ? (ids.count == 1 ? "Clear Note" : "Clear Notes") : (ids.count == 1 ? "Reopen Note" : "Reopen Notes")) {
            $0.setNoteCleared(cleared, ids, by: actor)
        }
    }

    func setNotesRollForward(_ ids: Set<String>, _ on: Bool) {
        mutate(on ? "Roll Notes Forward" : "Don't Roll Notes Forward") { $0.setNoteRollForward(on, ids) }
    }

    func deleteNotes(_ ids: Set<String>) {
        mutate(ids.count == 1 ? "Delete Note" : "Delete Notes") { $0.deleteNotes(ids) }
        for id in ids { Windows.shared.close("note:\(id)") }
    }

    // MARK: Where a note is

    /// What the note is on, as it is called now.
    func whereText(_ n: Note) -> String {
        guard let e = engagement else { return n.label }
        switch n.target.kind {
        case .general: return "General"
        case .line: return n.label.isEmpty ? "A report line" : n.label
        case .file:
            let name = (n.target.key as NSString).lastPathComponent
            if let tree = binder, tree.item(n.target.key) == nil { return "\(name) (no longer in the binder)" }
            return name
        case .account, .grouping, .entry, .entity:
            let now = e.label(for: n.target)
            return now.isEmpty ? "\(n.label.isEmpty ? n.target.key : n.label) (no longer in the file)" : now
        }
    }

    /// The screen a note's link leads to, in words.
    func placeText(_ n: Note) -> String {
        guard let e = engagement else { return "" }
        let place = n.place.isEmpty ? defaultPlace(n.target) : n.place
        let rest = place.split(separator: ":", maxSplits: 1).dropFirst().first.map(String.init) ?? ""
        switch place.split(separator: ":").first.map(String.init) ?? "" {
        case "consolidated": return "Consolidated"
        case "entity": return (e.entity(rest)?.name).map { "\($0) trial balance" } ?? "Trial balance"
        case "group": return "Grouping detail"
        case "activity": return "Account activity"
        case "report": return "Reports & Export"
        case "journal": return "Journal Entries"
        case "accounts": return "Accounts"
        case "groupings": return "Grouping List"
        case "binder": return "Binder"
        case "log": return "Change Log"
        default: return ""
        }
    }

    private func defaultPlace(_ t: NoteTarget) -> String {
        switch t.kind {
        case .account, .grouping: return t.entity.map { "entity:\($0)" } ?? "consolidated"
        case .entry: return "journal"
        case .file: return "binder"
        case .entity: return "entity:\(t.key)"
        case .line, .general: return ""
        }
    }

    static var mainWindow: NSWindow? {
        NSApp.windows.first { $0.identifier?.rawValue.hasPrefix("main") == true } ?? NSApp.windows.first { $0.canBecomeMain && $0.toolbar != nil }
    }

    /// Follows a note's link: shows the screen it was left on, with its line selected.
    func goTo(_ note: Note) {
        guard let e = engagement else { return }
        if note.target.kind == .general {
            status = "This note isn't attached to a line. It is about the file as a whole."
            return
        }
        if !e.noteTargetExists(note.target) {
            status = "“\(note.label)” is no longer in this file."
            return
        }
        let place = note.place.isEmpty ? defaultPlace(note.target) : note.place
        let parts = place.split(separator: ":", maxSplits: 1).map(String.init)
        let rest = parts.count > 1 ? parts[1] : ""
        var inMain = true
        switch parts.first ?? "" {
        case "consolidated": selection = .consolidated
        case "entity":
            guard e.entity(rest) != nil else {
                status = "That trial balance is no longer in this file."
                return
            }
            selection = .entity(rest)
        case "group":
            showGroupDetail(groupingID: rest, basis: .book)
            inMain = false
        case "activity":
            let ids = rest.split(separator: "\u{1F}", omittingEmptySubsequences: false).map(String.init)
            showActivity(accountID: ids.first ?? "", entityID: ids.count > 1 && !ids[1].isEmpty ? ids[1] : nil)
            inMain = false
        case "report":
            reportRequest = rest
            selection = .reports
        case "journal": selection = .journal
        case "accounts": selection = .accounts
        case "groupings": selection = .groupings
        case "binder": selection = .binder
        case "log": selection = .changeLog
        default:
            status = "This note doesn't say where it was left."
            return
        }
        focusToken += 1
        let token = focusToken
        gridFocus = GridFocus(place: place, target: note.target, token: token)
        if inMain { AppModel.mainWindow?.makeKeyAndOrderFront(nil) }
        // The request is for now: a screen opened later shouldn't jump to it.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
            if self?.gridFocus?.token == token { self?.gridFocus = nil }
        }
    }

    /// The focus a screen that isn't a grid should act on, if it is meant for it.
    func focus(for place: String) -> NoteTarget? {
        guard let f = gridFocus, f.place == place else { return nil }
        return f.target
    }

    // MARK: The notes as a table

    /// Every note as a report, for exporting and copying.
    func notesTable(_ notes: [Note]) -> ReportTable {
        var t = ReportTable(title: "Notes", subtitle: engagement?.name ?? "", sheetName: "Notes", flat: true, columns: [
            .text("Status", 70), .text("On", 110), .text("Where", 260), .text("Note", 480), .text("Written", 150), .text("By", 130),
            .text("Rolls forward", 90), .text("Cleared", 150), .text("Cleared by", 130),
        ])
        t.frozenColumns = 3
        for n in notes {
            t.rows.append(ReportRow(id: n.id, cells: [
                .text(n.cleared ? "Cleared" : "Open"), .text(n.target.kind.label), .text(whereText(n)), .text(Markdown.plain(n.text)),
                .text(Stamp.local(n.createdAt)), .text(n.author.name), .text(n.rollForward ? "Yes" : "No"),
                .text(n.cleared ? Stamp.local(n.clearedAt) : ""), .text(n.clearedBy?.name ?? ""),
            ]))
        }
        return t
    }
}

// MARK: - Menus and markers for screens that aren't grids

/// The note items of a right-click menu: Add Note, and the notes already there.
struct NoteMenu: View {
    let target: NoteTarget
    let place: String
    let label: String

    var body: some View {
        let model = AppModel.shared
        let existing = model.notes(on: target, place: place)
        Button("Add Note…") { model.showNewNote(on: target, place: place, label: label) }
        ForEach(existing.prefix(8)) { n in
            Button("\(n.cleared ? "Cleared Note" : "Open Note"): “\(Markdown.excerpt(n.text, limit: 44))”") { model.showNote(n.id) }
        }
        let open = Set(existing.filter { !$0.cleared }.map(\.id))
        if !open.isEmpty {
            Button(open.count == 1 ? "Clear Note" : "Clear \(open.count) Notes") { model.setNotesCleared(open, true) }
        }
    }
}

/// A small note symbol beside something that has notes: orange while any is open, grey when all
/// are cleared. Click it to open the note.
struct NoteBadge: View {
    // Not from the environment: a table's cells don't always have it.
    @ObservedObject private var model = AppModel.shared
    let target: NoteTarget
    var place: String? = nil

    var body: some View {
        let found = model.notes(on: target, place: place)
        if let first = found.first(where: { !$0.cleared }) ?? found.first {
            let open = found.filter { !$0.cleared }.count
            Button {
                model.showNote(first.id)
            } label: {
                Image(systemName: "note.text")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(open > 0 ? Color.orange : Color.secondary.opacity(0.7))
            }
            .buttonStyle(.plain)
            .help(found.count == 1 ? "Note: \(first.excerpt)" : "\(found.count) notes (\(open) open). \(first.excerpt)")
        }
    }
}
