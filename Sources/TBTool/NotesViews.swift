import AppKit
import SwiftUI
import TBCore

extension NoteTarget.Kind {
    var icon: String {
        switch self {
        case .account: return "number"
        case .grouping: return "rectangle.3.group"
        case .entry: return "list.bullet.rectangle"
        case .file: return "doc"
        case .entity: return "building.2"
        case .line: return "tablecells"
        case .general: return "note.text"
        }
    }
}

// MARK: - The note window

/// One note in a window of its own: where it is, when it was written, the text in Markdown beside
/// how it reads, and Clear, roll forward and Delete.
struct NoteEditorView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.closeWindow) private var closeWindow
    let windowKey: String
    let closeGuard: CloseGuard
    @State private var request: NoteRequest
    @State private var text = ""
    @State private var rollForward = false
    @State private var loaded = false
    @State private var confirmDelete = false
    @State private var opened = Timestamp.now()
    @AppStorage("note.mode") private var mode = "both"
    @StateObject private var editor = MarkdownEditorController()

    init(request: NoteRequest, windowKey: String, closeGuard: CloseGuard) {
        self.windowKey = windowKey
        self.closeGuard = closeGuard
        _request = State(initialValue: request)
    }

    private var note: Note? { request.noteID.flatMap { model.engagement?.note($0) } }

    private var dirty: Bool {
        if let note { return note.text != text || note.rollForward != rollForward }
        return !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            toolbar
            Divider()
            HStack(spacing: 0) {
                if mode != "read" {
                    MarkdownEditor(text: $text, controller: editor)
                        .frame(minWidth: 180)
                }
                if mode == "both" { Divider() }
                if mode != "write" {
                    ScrollView {
                        Group {
                            if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                Text("How the note reads shows here.").foregroundStyle(.tertiary).frame(maxWidth: .infinity, alignment: .leading)
                            } else {
                                MarkdownView(text: text, onToggle: { line in text = Markdown.togglingCheck(line: line, in: text) })
                                    .textSelection(.enabled)
                            }
                        }
                        .padding(14)
                    }
                    .frame(minWidth: 180)
                    .background(Color(nsColor: .textBackgroundColor).opacity(0.5))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            footer
        }
        .frame(minWidth: 460, minHeight: 300)
        .onAppear(perform: load)
        .onChange(of: text) { _, _ in closeGuard.isDirty = dirty }
        .onChange(of: rollForward) { _, _ in closeGuard.isDirty = dirty }
        .confirmationDialog("Delete this note?", isPresented: $confirmDelete) {
            Button("Delete", role: .destructive) {
                if let id = request.noteID { model.deleteNotes([id]) }
                closeWindow()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The note is removed from the file. You can undo this.")
        }
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        if let note {
            text = note.text
            rollForward = note.rollForward
        }
    }

    // MARK: Parts

    private var header: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: request.target.kind.icon)
                .font(.system(size: 18))
                .foregroundStyle(.secondary)
                .frame(width: 26)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(request.target.kind == .general ? "General note" : "Note on")
                        .foregroundStyle(.secondary)
                    if request.target.kind != .general {
                        Button {
                            model.goTo(note ?? Note(target: request.target, place: request.place, label: request.label, text: "", author: model.actor))
                        } label: {
                            Text(whereText).fontWeight(.semibold).lineLimit(1).truncationMode(.middle)
                        }
                        .buttonStyle(.link)
                        .help("Show where this note is")
                    }
                }
                Text(stamps)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .textSelection(.enabled)
            }
            Spacer(minLength: 8)
            if let note {
                Text(note.cleared ? "Cleared" : "Open")
                    .font(.system(size: 11, weight: .semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(note.cleared ? Color.green.opacity(0.18) : Color.orange.opacity(0.2)))
                    .foregroundStyle(note.cleared ? Color.green : Color.orange)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var whereText: String {
        if let note { return model.whereText(note) }
        return request.label.isEmpty ? request.target.kind.label : request.label
    }

    private var stamps: String {
        guard let note else { return "New note · \(Stamp.local(opened)) · \(model.actor.name)" }
        var parts = ["Written \(Stamp.local(note.createdAt)) by \(note.author.name.isEmpty ? note.author.account : note.author.name)"]
        if note.modifiedAt != note.createdAt { parts.append("edited \(Stamp.local(note.modifiedAt))") }
        if note.cleared {
            parts.append("cleared \(Stamp.local(note.clearedAt))" + (note.clearedBy.map { " by \($0.name.isEmpty ? $0.account : $0.name)" } ?? ""))
        }
        if let year = note.fromYear { parts.append("rolled forward from \(year)") }
        return parts.joined(separator: " · ")
    }

    private var toolbar: some View {
        HStack(spacing: 2) {
            Group {
                tool("bold", "Bold (⌘B)") { editor.wrap("**") }.keyboardShortcut("b")
                tool("italic", "Italic (⌘I)") { editor.wrap("*") }.keyboardShortcut("i")
                tool("strikethrough", "Strikethrough") { editor.wrap("~~") }
                tool("chevron.left.forwardslash.chevron.right", "Code") { editor.wrap("`") }
                Divider().frame(height: 16).padding(.horizontal, 4)
                tool("number", "Heading") { editor.prefixLines("## ") }
                tool("list.bullet", "Bulleted list") { editor.prefixLines("- ") }
                tool("list.number", "Numbered list") { editor.prefixLines("", numbered: true) }
                tool("checklist", "Checklist") { editor.prefixLines("- [ ] ") }
                tool("text.quote", "Quote") { editor.prefixLines("> ") }
                tool("link", "Link") { editor.link() }
            }
            .disabled(mode == "read")
            Spacer()
            Text("Markdown").font(.system(size: 11)).foregroundStyle(.tertiary)
            Picker("", selection: $mode) {
                Text("Write").tag("write")
                Text("Both").tag("both")
                Text("Read").tag("read")
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .help("Write the note, read it as it is laid out, or both side by side")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
    }

    private func tool(_ symbol: String, _ help: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).frame(width: 22, height: 20)
        }
        .buttonStyle(.borderless)
        .help(help)
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Toggle("Roll forward to next year", isOn: $rollForward)
                .toggleStyle(.checkbox)
                .help("When this file is rolled forward, take this note into next year's file. It arrives uncleared, even if it was cleared here.")
            Spacer()
            if let note {
                Button("Delete…") { confirmDelete = true }
                Button(note.cleared ? "Reopen" : "Clear") {
                    if dirty, model.saveNote(request, text: text, rollForward: rollForward) == nil { return }
                    model.setNotesCleared([note.id], !note.cleared)
                    closeGuard.isDirty = false
                    if !note.cleared { closeWindow() }
                }
                .help(note.cleared ? "Mark this note as open again" : "Mark this note as dealt with. It is kept, and can be reopened.")
            }
            Button(note == nil ? "Cancel" : "Close") { closeWindow() }
                .keyboardShortcut(.cancelAction)
            Button("Save") { save() }
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(!dirty || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .help("Save the note (⌘Return)")
        }
        .padding(12)
    }

    private func save() {
        guard let id = model.saveNote(request, text: text, rollForward: rollForward) else { return }
        closeGuard.isDirty = false
        if request.noteID == nil {
            request.noteID = id
            Windows.shared.setTitle(windowKey, "Note")
        }
        closeWindow()
    }
}

// MARK: - The Notes screen

/// How wide each column of the Notes screen is. Kept in the app's preferences.
struct NoteColumns: Codable, Equatable {
    var widths: [String: Double] = [:]

    static let all: [(id: String, title: String, width: Double, min: Double)] = [
        ("where", "Where", 250, 90), ("note", "Note", 460, 120), ("written", "Written", 150, 70), ("by", "By", 120, 60),
        ("roll", "Rolls forward", 96, 60), ("cleared", "Cleared", 170, 70),
    ]

    func width(_ id: String) -> CGFloat {
        CGFloat(widths[id] ?? NoteColumns.all.first { $0.id == id }?.width ?? 120)
    }

    static func load() -> NoteColumns {
        guard let data = UserDefaults.standard.data(forKey: "notes.columns"),
              let c = try? JSONDecoder().decode(NoteColumns.self, from: data) else { return NoteColumns() }
        return c
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) { UserDefaults.standard.set(data, forKey: "notes.columns") }
    }
}

/// Every note in the file in one place: search, filter, sort, clear, and follow each one back to
/// where it was left.
struct NotesView: View {
    @EnvironmentObject private var model: AppModel
    @State private var search = ""
    @State private var status = "open"
    @State private var kind = "all"
    @State private var entity = "all"
    @State private var rolling = false
    @State private var sortBy = "written"
    @State private var ascending = false
    @State private var selection = Set<String>()
    @State private var columns = NoteColumns.load()
    @State private var dragStart: CGFloat?
    @State private var confirmDelete = false
    @AppStorage("notes.wrap") private var wrap = true

    static let statusWidth: CGFloat = 34

    private func shown(_ e: Engagement) -> [Note] {
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        var list = e.notes.filter { n in
            if status == "open" && n.cleared { return false }
            if status == "cleared" && !n.cleared { return false }
            if kind != "all" && n.target.kind.rawValue != kind { return false }
            if entity != "all" && n.target.entity != entity && !(n.target.kind == .entity && n.target.key == entity) { return false }
            if rolling && !n.rollForward { return false }
            if q.isEmpty { return true }
            return Markdown.plain(n.text).lowercased().contains(q) || model.whereText(n).lowercased().contains(q)
                || n.author.name.lowercased().contains(q) || n.target.kind.label.lowercased().contains(q)
        }
        func key(_ n: Note) -> String {
            switch sortBy {
            case "where": return model.whereText(n).lowercased()
            case "note": return Markdown.plain(n.text).lowercased()
            case "by": return n.author.name.lowercased()
            case "roll": return n.rollForward ? "0" : "1"
            case "cleared": return n.clearedAt
            case "status": return n.cleared ? "1" : "0"
            default: return n.createdAt
            }
        }
        list.sort { a, b in
            let ka = key(a), kb = key(b)
            if ka == kb { return a.createdAt > b.createdAt }
            return ascending ? ka.localizedStandardCompare(kb) == .orderedAscending : ka.localizedStandardCompare(kb) == .orderedDescending
        }
        return list
    }

    var body: some View {
        if let e = model.engagement {
            let list = shown(e)
            let open = e.notes.filter { !$0.cleared }.count
            VStack(spacing: 0) {
                PageHeader(title: "Notes", subtitle: e.notes.isEmpty ? "Right-click any line, entry or binder file and choose Add Note"
                           : "\(open) open · \(e.notes.count - open) cleared · \(e.notes.filter(\.rollForward).count) set to roll forward") {
                    Menu("Export") {
                        ForEach(AppModel.ExportFormat.allCases, id: \.self) { format in
                            Button(format.label) { model.export(model.notesTable(list), as: format) }
                        }
                        Divider()
                        Button("Copy") { model.copyToClipboard(model.notesTable(list)) }
                    }
                    .fixedSize()
                    .disabled(list.isEmpty)
                    Button {
                        model.showNewNote(on: .general, place: "", label: "General")
                    } label: {
                        Label("New Note", systemImage: "square.and.pencil")
                    }
                    .help("Write a note about the file as a whole. To put a note on a line, right-click the line.")
                }
                Divider()
                filters(e, count: list.count)
                Divider()
                if e.notes.isEmpty {
                    EmptyState(title: "No notes yet",
                               message: "Right-click a line of a trial balance or report, a journal entry, an account, a grouping or a binder file and choose Add Note. Every note shows up here.",
                               button: "New General Note") { model.showNewNote(on: .general, place: "", label: "General") }
                } else if list.isEmpty {
                    EmptyState(title: "No notes match", message: status == "open" ? "Every note is cleared, or the search and filters leave none. Choose All to see cleared notes." : "Change the search or the filters to see more.")
                } else {
                    table(list)
                }
            }
            .confirmationDialog("Delete \(selection.count == 1 ? "this note" : "\(selection.count) notes")?", isPresented: $confirmDelete) {
                Button("Delete", role: .destructive) {
                    model.deleteNotes(selection)
                    selection = []
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("You can undo this.")
            }
        }
    }

    /// The filters on one line where they fit; on a narrow window (or zoomed in), on two.
    private func filters(_ e: Engagement, count: Int) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                filterSearch
                filterChoices(e)
                Spacer(minLength: 8)
                filterTotals(e, count: count)
            }
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 10) {
                    filterSearch
                    Spacer(minLength: 8)
                    filterTotals(e, count: count)
                }
                HStack(spacing: 10) {
                    filterChoices(e)
                    Spacer(minLength: 0)
                }
            }
        }
        .font(.system(size: 11.5))
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }

    private var filterSearch: some View {
        SearchBox(prompt: "Search notes — text, where, who…", text: $search)
            .frame(minWidth: 150, maxWidth: 280)
    }

    @ViewBuilder
    private func filterChoices(_ e: Engagement) -> some View {
        Picker("", selection: $status) {
            Text("Open").tag("open")
            Text("Cleared").tag("cleared")
            Text("All").tag("all")
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
        Picker("On", selection: $kind) {
            Text("Anything").tag("all")
            Divider()
            ForEach(NoteTarget.Kind.allCases, id: \.rawValue) { k in
                Text(k.plural).tag(k.rawValue)
            }
        }
        .fixedSize()
        if e.entities.count > 1 {
            Picker("Trial balance", selection: $entity) {
                Text("All").tag("all")
                Divider()
                ForEach(e.entities) { Text($0.name).tag($0.id) }
            }
            .fixedSize()
        }
        Toggle("Rolling forward", isOn: $rolling)
            .toggleStyle(.checkbox)
            .fixedSize()
            .help("Only the notes set to roll forward to next year")
    }

    @ViewBuilder
    private func filterTotals(_ e: Engagement, count: Int) -> some View {
        Text("\(count) of \(e.notes.count)").foregroundStyle(.secondary).monospacedDigit().fixedSize()
        Toggle("Wrap notes", isOn: $wrap)
            .toggleStyle(.switch)
            .controlSize(.small)
            .fixedSize()
            .help("Show each note in full, wrapped, or on one line")
    }

    // MARK: The table

    private func table(_ list: [Note]) -> some View {
        GeometryReader { geo in
            let fixed = NotesView.statusWidth + NoteColumns.all.reduce(CGFloat(0)) { $0 + columns.width($1.id) }
            // Room left over goes to the note itself.
            let spare = max(0, geo.size.width - fixed)
            ScrollView(.horizontal) {
                VStack(spacing: 0) {
                    headerRow(spare: spare)
                    Divider()
                    ScrollView(.vertical) {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(Array(list.enumerated()), id: \.element.id) { n, note in
                                NoteRowView(note: note, columns: columns, spare: spare, wrap: wrap, striped: n % 2 == 1,
                                            selected: selection.contains(note.id),
                                            select: { select(note.id, in: list) },
                                            menu: { AnyView(rowMenu(note)) })
                                Divider().opacity(0.5)
                            }
                        }
                    }
                }
                .frame(width: fixed + spare, height: geo.size.height, alignment: .top)
            }
        }
    }

    private func select(_ id: String, in list: [Note]) {
        let flags = NSEvent.modifierFlags
        if flags.contains(.command) {
            if selection.contains(id) { selection.remove(id) } else { selection.insert(id) }
        } else if flags.contains(.shift), let last = list.lastIndex(where: { selection.contains($0.id) }), let here = list.firstIndex(where: { $0.id == id }) {
            selection.formUnion(list[min(last, here)...max(last, here)].map(\.id))
        } else {
            selection = [id]
        }
    }

    @ViewBuilder
    private func rowMenu(_ note: Note) -> some View {
        let ids = selection.contains(note.id) ? selection : [note.id]
        let many = ids.count > 1
        Button("Open Note") { model.showNote(note.id) }
        Button("Show Where It Is") { model.goTo(note) }.disabled(note.target.kind == .general)
        Divider()
        Button(many ? "Clear \(ids.count) Notes" : "Clear") { model.setNotesCleared(ids, true) }
        Button(many ? "Reopen \(ids.count) Notes" : "Reopen") { model.setNotesCleared(ids, false) }
        Divider()
        Button("Roll Forward to Next Year") { model.setNotesRollForward(ids, true) }
        Button("Don't Roll Forward") { model.setNotesRollForward(ids, false) }
        Divider()
        Button(many ? "Delete \(ids.count) Notes…" : "Delete…", role: .destructive) {
            selection = ids
            confirmDelete = true
        }
    }

    private func headerRow(spare: CGFloat) -> some View {
        HStack(spacing: 0) {
            headerCell("status", "", width: NotesView.statusWidth, resizable: false)
            ForEach(NoteColumns.all, id: \.id) { c in
                headerCell(c.id, c.title, width: columns.width(c.id) + (c.id == "note" ? spare : 0), resizable: true, minWidth: c.min)
            }
        }
        .frame(height: 24)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func headerCell(_ id: String, _ title: String, width: CGFloat, resizable: Bool, minWidth: Double = 40) -> some View {
        HStack(spacing: 3) {
            Text(title).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary).lineLimit(1)
            if sortBy == id {
                Image(systemName: ascending ? "chevron.up" : "chevron.down").font(.system(size: 8, weight: .bold)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, 8)
        .frame(width: width, height: 24, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture {
            if sortBy == id { ascending.toggle() } else {
                sortBy = id
                ascending = id != "written" && id != "cleared"
            }
        }
        .help(id == "status" ? "Open or cleared. Click to sort." : "Click to sort by \(title.lowercased()); drag the edge to resize")
        .overlay(alignment: .trailing) {
            if resizable {
                Rectangle()
                    .fill(Color.primary.opacity(0.14))
                    .frame(width: 1)
                    .padding(.vertical, 4)
                    .frame(width: 9, alignment: .trailing)
                    .contentShape(Rectangle())
                    .onHover { inside in
                        if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
                    }
                    .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                        .onChanged { g in
                            if dragStart == nil { dragStart = columns.width(id) }
                            columns.widths[id] = max(minWidth, Double((dragStart ?? 0) + g.translation.width))
                        }
                        .onEnded { _ in
                            dragStart = nil
                            columns.save()
                        })
            }
        }
    }
}

/// One note in the Notes screen.
private struct NoteRowView: View {
    @EnvironmentObject private var model: AppModel
    let note: Note
    let columns: NoteColumns
    let spare: CGFloat
    let wrap: Bool
    let striped: Bool
    let selected: Bool
    let select: () -> Void
    let menu: () -> AnyView

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            Button {
                model.setNotesCleared([note.id], !note.cleared)
            } label: {
                Image(systemName: note.cleared ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 14))
                    .foregroundStyle(note.cleared ? Color.green : Color.secondary)
            }
            .buttonStyle(.plain)
            .help(note.cleared ? "Cleared. Click to reopen." : "Open. Click to clear.")
            .frame(width: NotesView.statusWidth, alignment: .center)

            cell("where") {
                VStack(alignment: .leading, spacing: 1) {
                    Button {
                        model.goTo(note)
                    } label: {
                        Label {
                            Text(model.whereText(note)).lineLimit(wrap ? 3 : 1).multilineTextAlignment(.leading)
                        } icon: {
                            Image(systemName: note.target.kind.icon).foregroundStyle(.secondary)
                        }
                    }
                    .buttonStyle(.link)
                    .disabled(note.target.kind == .general)
                    .help(note.target.kind == .general ? "A note about the file as a whole" : "Show where this note is")
                    let place = model.placeText(note)
                    if wrap, !place.isEmpty {
                        Text(place).font(.system(size: 10.5)).foregroundStyle(.tertiary).padding(.leading, 22)
                    }
                }
            }
            cell("note", extra: spare) {
                Group {
                    if wrap {
                        MarkdownView(text: note.text, size: 12.5)
                    } else {
                        Text(note.excerpt).lineLimit(1).truncationMode(.tail)
                    }
                }
                .opacity(note.cleared ? 0.6 : 1)
            }
            cell("written") {
                VStack(alignment: .leading, spacing: 1) {
                    Text(Stamp.local(note.createdAt)).lineLimit(1)
                    if wrap, note.modifiedAt != note.createdAt {
                        Text("edited \(Stamp.local(note.modifiedAt))").font(.system(size: 10.5)).foregroundStyle(.tertiary).lineLimit(1)
                    }
                    if wrap, let year = note.fromYear {
                        Text("from \(String(year))").font(.system(size: 10.5)).foregroundStyle(.tertiary)
                    }
                }
                .foregroundStyle(.secondary)
            }
            cell("by") {
                Text(note.author.name.isEmpty ? note.author.account : note.author.name).lineLimit(1).foregroundStyle(.secondary)
            }
            cell("roll") {
                Toggle("", isOn: Binding(get: { note.rollForward }, set: { model.setNotesRollForward([note.id], $0) }))
                    .toggleStyle(.checkbox)
                    .labelsHidden()
                    .help("Take this note into next year's file when rolling forward. It arrives uncleared.")
            }
            cell("cleared") {
                if note.cleared {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(Stamp.local(note.clearedAt)).lineLimit(1)
                        if wrap, let by = note.clearedBy {
                            Text(by.name.isEmpty ? by.account : by.name).font(.system(size: 10.5)).foregroundStyle(.tertiary).lineLimit(1)
                        }
                    }
                    .foregroundStyle(.secondary)
                }
            }
        }
        .font(.system(size: 12))
        .padding(.vertical, 6)
        .background(selected ? Color.accentColor.opacity(0.18) : (striped ? Color.primary.opacity(0.025) : Color.clear))
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { model.showNote(note.id) }
        .onTapGesture { select() }
        .contextMenu { menu() }
    }

    private func cell<Content: View>(_ id: String, extra: CGFloat = 0, @ViewBuilder _ content: () -> Content) -> some View {
        // A stack, so a cell with nothing in it (a note that isn't cleared) still takes its column's width.
        ZStack(alignment: .topLeading) {
            Color.clear.frame(height: 1)
            content()
        }
        .padding(.horizontal, 8)
        .frame(width: columns.width(id) + extra, alignment: .topLeading)
        .clipped()
    }
}
