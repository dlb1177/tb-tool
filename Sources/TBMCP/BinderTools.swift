import Foundation
import TBCore

// The binder: the folder a trial balance file is in. Filing, numbering, placeholders, new
// versions, the Trash, and sign-offs. Whatever is renamed or moved here, journal entry
// references and sign-offs follow it, as they do in the app.

extension MCPServer {

    static let binderItem = "its path inside the binder (as tb_binder_tree lists it) or its index"

    var binderTools: [Tool] {
        [
            Tool("tb_binder_add_files", "Add Files to the Binder", .write,
                 "Brings files from elsewhere on the Mac into a binder folder, copied (the default) or moved, and gives them index numbers. With index “next” they take the folder's next free numbers in the order given; with an index like “2000.03” they are numbered from there and files already at those numbers move up to make room; with “none” they keep their names. An index already in an incoming file's name is replaced. Nothing is ever overwritten. To put a document in a placeholder's place, or a new version in an old one's, use tb_binder_replace_file.",
                 [Common.file,
                  req("sources", Schema.strings("Absolute paths of the files to add, in the order they should be numbered.")),
                  req("folder", Schema.string("The binder folder they go in: its path inside the binder, or its number (“2000”).")),
                  opt("index", Schema.string("next (default), none, or the index the first file takes, like “2000.03”.")),
                  opt("mode", Schema.string("copy (default) leaves the originals where they are; move takes them out of where they were.", oneOf: ["copy", "move"])),
                  Common.dryRun]) { try $0.binderAddFiles($1) },

            Tool("tb_binder_make_folder", "Make a Binder Folder", .write,
                 "Makes a folder at the top of the binder or inside another folder. The number comes first in a folder's name, and the files inside take it as the start of their index. No two folders share a number.",
                 [Common.file,
                  req("name", Schema.string("The folder's name, without its number (“Correspondence”).")),
                  opt("parent", Schema.string("The folder to make it in (path or number). Leave out for the top of the binder.")),
                  opt("number", Schema.string("auto (default): the next number in sequence (the next thousand at the top, ten past the last inside a folder). none: no number. Or the number itself, like “5040”."))]) { try $0.binderMakeFolder($1) },

            Tool("tb_binder_make_placeholder", "Make a Placeholder", .write,
                 "Makes a placeholder in a binder folder: an empty stand-in that holds a document's place and index until the document arrives (a bank statement not received yet). It is named “<index> (PLACEHOLDER) <document>.txt”. When the document arrives, tb_binder_replace_file puts it in the placeholder's place.",
                 [Common.file,
                  req("folder", Schema.string("The binder folder it goes in (path or number).")),
                  req("document", Schema.string("The name of the document it stands for, with its extension (“Bank statement - December.pdf”).")),
                  opt("index", Schema.string("next (default), none, or an index like “4000.05” (files at and after that number move up to make room)."))]) { try $0.binderMakePlaceholder($1) },

            Tool("tb_binder_rename", "Rename a Binder Item", .write,
                 "Renames a file or folder in the binder. Only the name itself changes: the index stays in front and a file's extension stays behind, so a file can't lose its number or its type by being renamed. (Change the index with tb_binder_set_index.)",
                 [Common.file,
                  req("path", Schema.string("The item: \(MCPServer.binderItem).")),
                  req("name", Schema.string("The new name, without index or extension."))]) { try $0.binderRename($1) },

            Tool("tb_binder_move", "Move Items in the Binder", .write,
                 "Moves files to another place in the binder and renumbers to suit. into: file them in a folder, each taking that folder's next index (a folder can be moved into another folder, or to the top with an empty “to”, keeping its name). before / after: put one file just above or below another file; it takes the number at that spot, and the files there move up by one (within one folder's run of numbers the files simply change places). take_index: one file takes another file's index and place, and that file is left with no index. Use dry_run to see the renames first.",
                 [Common.file,
                  req("paths", Schema.strings("The items to move: each by \(MCPServer.binderItem). before, after and take_index move one file.")),
                  req("to", Schema.string("Where: a folder (for into) or a file (for before, after, take_index), by path or index. Empty with into means the top of the binder, for a folder.")),
                  opt("position", Schema.string("into (default), before, after or take_index.", oneOf: ["into", "before", "after", "take_index"])),
                  Common.dryRun]) { try $0.binderMove($1) },

            Tool("tb_binder_set_index", "Set or Remove an Index", .write,
                 "Gives a binder item an index number, or takes its index away. A file's index is the folder's number, a point, and a number (“2000.03”); a folder's is digits alone (“2000”). When another item already has the number, conflict says what happens: insert (default) moves that item, and any that follow it without a gap, up by one; replace leaves that item with no index. Renumbering a folder renumbers the files inside that carry its number.",
                 [Common.file,
                  req("path", Schema.string("The item: \(MCPServer.binderItem).")),
                  req("index", Schema.string("The index to give it; “next” for the next free number of its folder; or “none” to remove its index.")),
                  opt("conflict", Schema.string("insert (default) or replace.", oneOf: ["insert", "replace"])),
                  Common.dryRun]) { try $0.binderSetIndex($1) },

            Tool("tb_binder_renumber", "Index Unindexed Files or Close Gaps", .write,
                 "Renumbers in bulk. index_unindexed gives every file that has no index the next free number of the folder it is in, in one folder (and the folders inside it) or the whole binder; loose files beside the trial balance and files in a folder with no number are left. close_gaps renumbers a folder's indexed files 01, 02, 03… in their present order.",
                 [Common.file,
                  req("action", Schema.string("index_unindexed or close_gaps.", oneOf: ["index_unindexed", "close_gaps"])),
                  opt("folder", Schema.string("The folder (path or number). Required for close_gaps; for index_unindexed, leave out for the whole binder.")),
                  Common.dryRun]) { try $0.binderRenumber($1) },

            Tool("tb_binder_replace_file", "Replace a Placeholder or File with a New Document", .destructive,
                 "Puts a document in the place of something already in the binder. If the target is a placeholder, the document takes the placeholder's index (keeping its own name), the placeholder goes to the Trash, and journal entries that referred to the placeholder refer to the document. If the target is a document, the new file becomes its new version: it takes the old file's name and index (the extension follows the new file if it is of another type), the old version goes to the Trash, references keep pointing at it, and its sign-off marks stay but show as changed since.",
                 [Common.file,
                  req("target", Schema.string("The placeholder or file being replaced: \(MCPServer.binderItem).")),
                  req("source", Schema.string("The new document: an absolute path, or a file already in the binder by path or index.")),
                  opt("mode", Schema.string("For a source outside the binder: copy (default) or move it in.", oneOf: ["copy", "move"]))]) { try $0.binderReplaceFile($1) },

            Tool("tb_binder_to_placeholder", "Turn a File into a Placeholder", .destructive,
                 "Turns a document into a placeholder for itself: the file goes to the Trash and an empty placeholder with the same index and name takes its place. Journal entries that referred to the file refer to the placeholder, and its sign-off marks come off. For a document that turned out to be the wrong one, or last year's copy.",
                 [Common.file,
                  req("path", Schema.string("The file: \(MCPServer.binderItem)."))]) { try $0.binderToPlaceholder($1) },

            Tool("tb_binder_trash", "Move Binder Items to the Trash", .destructive,
                 "Moves files and folders out of the binder to the Mac's Trash, from where they can be put back. Nothing is ever deleted outright. A folder takes what is inside it along. Sign-off marks on what goes come off, and journal entry references to it will show as missing (the answer says which entries).",
                 [Common.file,
                  req("paths", Schema.strings("The items: each by \(MCPServer.binderItem)."))]) { try $0.binderTrash($1) },

            Tool("tb_binder_make_standard_folders", "Make the Standard Binder Folders", .write,
                 "Lays the standard binder folders out (the layout set in the app for the file's entity type): in the file's own binder, or in another folder that is to be put in order as a binder. Folders already there are left alone and nothing else is touched.",
                 [opt("file", Schema.string("The trial balance JSON file whose binder gets the folders (and whose entity type picks the layout).")),
                  opt("folder", Schema.string("In place of file: absolute path of a folder to make them in.")),
                  opt("entity_type", Schema.string("With folder: the entity type whose layout to use. Default: the general layout.")),
                  Common.dryRun]) { try $0.binderStandardFolders($1) },

            Tool("tb_sign_off", "Mark or Clear a Sign-off", .write,
                 "Marks binder workpapers as prepared, reviewed or second reviewed, or takes a mark off. A mark records who made it (here: Claude, for the person at this Mac), when, and a fingerprint of the file, so a workpaper changed afterwards shows as “changed since”; marking it again renews the mark. Placeholders and folders can't be marked. The change log keeps the record of every mark made or removed. Mark work only as the user directs: a sign-off says a person stands behind the workpaper.",
                 [Common.file,
                  req("paths", Schema.strings("The workpapers: each by \(MCPServer.binderItem).")),
                  req("level", Schema.string("The mark.", oneOf: ["prepared", "reviewed", "second_reviewed"])),
                  opt("action", Schema.string("mark (default) or clear.", oneOf: ["mark", "clear"]))]) { try $0.signOff($1) },
        ]
    }

    // MARK: Carrying renames out

    static func lines(_ renames: [BinderRename]) -> [String] {
        renames.map { "“\($0.from)” → “\($0.to)”" }
    }

    /// Renames on disk, then the file: references and sign-offs follow, and the change is logged.
    /// If the file can't be saved, the renames are taken back.
    @discardableResult
    func applyRenames(_ renames: [BinderRename], file url: URL, action: String, notes: [String] = []) throws -> Outcome {
        let home = MCPServer.home(of: url)
        let before = try load(url)
        try backupOnce(url)
        try BinderFileOps.apply(renames, root: home)
        var after = before
        after.relink(after: renames)
        do {
            return try commit(url, before: before, after: after, action: action, notes: notes + renames.map { "Renamed “\($0.from)” to “\($0.to)”" })
        } catch {
            try? BinderFileOps.apply(renames.map { BinderRename(from: $0.to, to: $0.from, isFolder: $0.isFolder) }, root: home)
            throw error
        }
    }

    /// The answer for a set of renames: what would happen (dry run), or what did.
    func renameAnswer(_ renames: [BinderRename], _ a: Args, file url: URL, action: String, nothing: String) throws -> String {
        guard !renames.isEmpty else { return "Nothing to do: \(nothing)" }
        if a.bool("dry_run") {
            return (["DRY RUN: nothing was changed. \(action) would rename \(Text.plural(renames.count, "item")):"] + MCPServer.lines(renames).map { "  " + $0 }).joined(separator: "\n")
        }
        let outcome = try applyRenames(renames, file: url, action: action)
        return MCPServer.report("\(action): \(Text.plural(renames.count, "item")) renamed.", outcome)
    }

    /// An index as a tool gave it for a file in `folderPath`: "next", "none", or a number.
    func fileIndex(_ text: String?, in folderPath: String, tree: BinderTree) throws -> (index: BinderIndex?, note: String) {
        let t = (text ?? "next").lowercased()
        if t == "none" || t.isEmpty { return (nil, "") }
        if t == "next" {
            guard let next = BinderIndexer.nextFileIndex(in: folderPath, tree: tree) else {
                return (nil, folderPath.isEmpty ? "At the top of the binder files have no index." : "“\(folderPath)” has no number, so files in it have no index to take.")
            }
            return (next, "")
        }
        guard let index = BinderIndex(typed: t, isFolder: false) else { throw TBError("“\(text ?? "")” isn't a file's index. A file's index is number.number, like 4000.05 (or say next, or none).") }
        if let own = tree.item(folderPath)?.index, own.prefix != index.prefix {
            throw TBError("Index \(index.text) doesn't belong in “\(folderPath)”: files there are numbered \(own.prefix).01, \(own.prefix).02…")
        }
        return (index, "")
    }

    /// A file named by a tool: an absolute path outside the binder, or an item inside it.
    enum Arrival {
        case inside(BinderItem)
        case outside(URL)

        var name: String {
            switch self {
            case .inside(let item): return item.name
            case .outside(let url): return url.lastPathComponent
            }
        }
    }

    func arrival(_ raw: String, in tree: BinderTree, _ what: String) throws -> Arrival {
        let text = raw.stripped
        guard text.hasPrefix("/") || text.hasPrefix("~") else { return .inside(try item(text, in: tree, folder: false)) }
        let url = try absolute(text, what)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else { throw TBError("There is no file at \(url.path).") }
        guard !isDirectory.boolValue else { throw TBError("\(url.path) is a folder; \(what) is a file.") }
        if MCPServer.isInside(url, tree.root) {
            let root = MCPServer.canonical(tree.root), full = MCPServer.canonical(url)
            let relative = String(full.dropFirst(root.count + 1))
            if let found = tree.item(relative), !found.isFolder { return .inside(found) }
            throw TBError("\(url.path) is inside the binder folder but isn't one of its workpapers (it may be a backup or the trial balance file itself).")
        }
        return .outside(url)
    }

    // MARK: Adding

    func binderAddFiles(_ a: Args) throws -> String {
        let url = try fileURL(a)
        let tree = try binder(of: url)
        let home = tree.root
        let fm = FileManager.default
        let folderPath = try self.folderPath(a.string("folder"), in: tree)
        let copy = (a.text("mode") ?? "copy") == "copy"
        let dir = folderPath.isEmpty ? home : home.appendingPathComponent(folderPath, isDirectory: true)

        var files: [URL] = [], folders: [URL] = []
        for raw in a.strings("sources") {
            let source = try absolute(raw, "each source")
            var isDirectory: ObjCBool = false
            guard fm.fileExists(atPath: source.path, isDirectory: &isDirectory) else { throw TBError("There is no file at \(source.path). Nothing was added.") }
            if MCPServer.isInside(source, home) {
                throw TBError("\(source.path) is already in this binder. Move it within the binder with tb_binder_move. Nothing was added.")
            }
            if isDirectory.boolValue && MCPServer.isInside(home, source) { throw TBError("\(source.path) contains the binder itself. Nothing was added.") }
            guard !(files + folders).contains(source) else { continue }
            if isDirectory.boolValue { folders.append(source) } else { files.append(source) }
        }
        guard !files.isEmpty || !folders.isEmpty else { throw TBError("Name at least one file to add.") }

        let start = try fileIndex(a.text("index"), in: folderPath, tree: tree)
        let plan = BinderIndexer.place(files.map(\.lastPathComponent), at: start.index, in: tree)
        let targets = zip(files, plan.names).map { ($0, dir.appendingPathComponent($1)) } + folders.map { ($0, dir.appendingPathComponent($0.lastPathComponent)) }
        func relative(_ u: URL) -> String { folderPath.isEmpty ? u.lastPathComponent : folderPath + "/" + u.lastPathComponent }
        let vacated = Set(plan.renames.map(\.from))
        var names = Set<String>()
        for (_, to) in targets {
            let taken = fm.fileExists(atPath: to.path) && !vacated.contains(relative(to))
            if taken || !names.insert(to.lastPathComponent.lowercased()).inserted {
                throw TBError("There is already an item named “\(to.lastPathComponent)” in \(folderPath.isEmpty ? "the binder" : "“\(folderPath)”"). Nothing was added.")
            }
        }
        let verb = copy ? "Copied" : "Moved"
        var said = targets.map { from, to in "\(copy ? "copy" : "move") \(from.path) → “\(relative(to))”" }
        said += MCPServer.lines(plan.renames).map { "rename " + $0 }
        if !start.note.isEmpty { said.append(start.note + " They keep their names.") }
        if a.bool("dry_run") { return (["DRY RUN: nothing was changed. It would:"] + said.map { "  " + $0 }).joined(separator: "\n") }

        let before = try load(url)
        try backupOnce(url)
        try BinderFileOps.apply(plan.renames, root: home)
        var done: [(URL, URL)] = []
        func takeBack() {
            for (from, to) in done.reversed() {
                if copy { _ = try? trash(to) } else { try? fm.moveItem(at: to, to: from) }
            }
            try? BinderFileOps.apply(plan.renames.map { BinderRename(from: $0.to, to: $0.from, isFolder: $0.isFolder) }, root: home)
        }
        do {
            for (from, to) in targets {
                if copy { try fm.copyItem(at: from, to: to) } else { try fm.moveItem(at: from, to: to) }
                done.append((from, to))
            }
        } catch {
            takeBack()
            throw TBError("Couldn't \(copy ? "copy" : "move") the files in, so nothing was added: \(error.localizedDescription)")
        }
        var after = before
        after.relink(after: plan.renames)
        let notes = targets.map { from, to in "\(verb) “\(MCPServer.tilde(from))” into the binder as “\(relative(to))”" }
            + plan.renames.map { "Renamed “\($0.from)” to “\($0.to)”" }
        do {
            let outcome = try commit(url, before: before, after: after, action: "Add to Binder", notes: notes)
            return MCPServer.report("Added \(Text.plural(targets.count, "item")) to \(folderPath.isEmpty ? "the top of the binder" : "“\(folderPath)”"): \(targets.map { relative($0.1) }.joined(separator: "; ")).", outcome,
                                    notes: start.note.isEmpty ? [] : [start.note + " They kept their names."])
        } catch {
            takeBack()
            throw error
        }
    }

    func binderMakeFolder(_ a: Args) throws -> String {
        let url = try fileURL(a)
        let tree = try binder(of: url)
        let before = try load(url)
        let parentPath = try folderPath(a.text("parent") ?? "", in: tree)
        let name = try MCPServer.plainName(a.string("name"), "a folder's name")
        var full = name
        let typed = (a.text("number") ?? "auto").lowercased()
        var note = ""
        if typed == "auto" {
            if let index = BinderIndexer.newFolderIndex(in: parentPath, tree: tree) {
                full = index.text + " " + name
            } else {
                note = "It has no number: the folder it is in has none to build on."
            }
        } else if typed != "none" {
            guard let index = BinderIndex(typed: typed, isFolder: true) else { throw TBError("A folder's number is digits only, like 5040 (or say auto, or none).") }
            if let other = BinderIndexer.holder(of: index, isFolder: true, in: tree) {
                throw TBError("\(index.text) is already the number of “\(other.title)”. No two folders share a number.")
            }
            full = index.text + " " + name
        }
        let relative = parentPath.isEmpty ? full : parentPath + "/" + full
        let target = tree.root.appendingPathComponent(relative, isDirectory: true)
        guard !FileManager.default.fileExists(atPath: target.path) else { throw TBError("There is already an item named “\(full)” there.") }
        try backupOnce(url)
        do {
            try FileManager.default.createDirectory(at: target, withIntermediateDirectories: false)
        } catch {
            throw TBError("The folder wasn't made: \(error.localizedDescription)")
        }
        let outcome = try commit(url, before: before, after: before, action: "New Folder", notes: ["Made “\(relative)”"])
        return MCPServer.report("Made the folder “\(relative)”.", outcome, notes: note.isEmpty ? [] : [note])
    }

    static func today() -> String { Timestamp.dayString(Date()) }

    func binderMakePlaceholder(_ a: Args) throws -> String {
        let url = try fileURL(a)
        let tree = try binder(of: url)
        let before = try load(url)
        let folderPath = try self.folderPath(a.string("folder"), in: tree)
        guard !folderPath.isEmpty else { throw TBError("A placeholder goes in one of the binder's folders. Say which with folder.") }
        let document = try MCPServer.plainName(a.string("document"), "a document's name")
        let start = try fileIndex(a.text("index"), in: folderPath, tree: tree)
        let plan = BinderIndexer.place([BinderPlaceholder.name(for: document)], at: start.index, in: tree)
        let relative = folderPath + "/" + plan.names[0]
        let target = tree.root.appendingPathComponent(relative)
        guard !FileManager.default.fileExists(atPath: target.path) || plan.renames.contains(where: { $0.from == relative }) else {
            throw TBError("There is already an item named “\(plan.names[0])” there.")
        }
        try backupOnce(url)
        try BinderFileOps.apply(plan.renames, root: tree.root)
        do {
            try Data("Placeholder made in TB Tool on \(MCPServer.today()). The document has not arrived yet.\n".utf8).write(to: target, options: .atomic)
        } catch {
            try? BinderFileOps.apply(plan.renames.map { BinderRename(from: $0.to, to: $0.from, isFolder: $0.isFolder) }, root: tree.root)
            throw TBError("The placeholder wasn't made: \(error.localizedDescription)")
        }
        var after = before
        after.relink(after: plan.renames)
        let outcome = try commit(url, before: before, after: after, action: "New Placeholder",
                                 notes: ["Made “\(relative)”"] + plan.renames.map { "Renamed “\($0.from)” to “\($0.to)”" })
        return MCPServer.report("Made a placeholder for “\(document)”: “\(relative)”.", outcome, notes: start.note.isEmpty ? [] : [start.note])
    }

    // MARK: Renaming, moving, numbering

    func binderRename(_ a: Args) throws -> String {
        let url = try fileURL(a)
        let tree = try binder(of: url)
        let found = try item(a.string("path"), in: tree)
        let typed = a.string("name")
        let renames = BinderIndexer.retitle(found.path, to: typed, in: tree)
        guard let rename = renames.first else {
            let parts = BinderIndexer.nameParts(of: found)
            if typed == parts.stem || typed + parts.ext == found.displayTitle || typed == found.displayTitle { return "Nothing changed: “\(found.path)” already has that name." }
            throw TBError("That name can't be used: a name can't be empty, start with a full stop, or have “/” or “:” in it.")
        }
        let outcome = try applyRenames(renames, file: url, action: "Rename")
        return MCPServer.report("Renamed: it is now “\(rename.to)”.", outcome)
    }

    func binderMove(_ a: Args) throws -> String {
        let url = try fileURL(a)
        let tree = try binder(of: url)
        let position = a.text("position") ?? "into"
        var items: [BinderItem] = []
        for text in a.strings("paths") {
            let found = try item(text, in: tree)
            if !items.contains(where: { $0.path == found.path }) { items.append(found) }
        }
        guard !items.isEmpty else { throw TBError("Name at least one item to move.") }
        var renames: [BinderRename] = []
        var nothing = "everything is already there."

        if position == "into" {
            let folder = try folderPath(a.raw("to") ?? "", in: tree)
            let files = items.filter { !$0.isFolder }, folders = items.filter(\.isFolder)
            if !files.isEmpty {
                guard !folder.isEmpty else { throw TBError("Files are filed in one of the binder's folders, not at its top. Say which folder with “to”.") }
                renames += BinderIndexer.file(Set(files.map(\.path)), into: folder, in: tree)
            }
            for f in folders {
                guard folder != f.path, !folder.hasPrefix(f.path + "/") else { throw TBError("“\(f.path)” can't be moved into itself.") }
                guard f.parentPath != folder else { continue }
                let to = folder.isEmpty ? f.name : folder + "/" + f.name
                guard !FileManager.default.fileExists(atPath: tree.root.appendingPathComponent(to).path) else {
                    throw TBError("There is already an item named “\(f.name)” in \(folder.isEmpty ? "the top of the binder" : "“\(folder)”").")
                }
                renames.append(BinderRename(from: f.path, to: to, isFolder: true))
            }
        } else {
            guard items.count == 1, !items[0].isFolder else { throw TBError("\(position) moves one file at a time. (Folders, and several files at once, are moved with position “into”.)") }
            let target = try item(a.string("to"), in: tree, folder: false)
            guard target.path != items[0].path else { throw TBError("That is the same file.") }
            let drop: BinderDrop = position == "before" ? .before(target.path) : (position == "after" ? .after(target.path) : .onto(target.path))
            if position == "take_index", target.isPlaceholder {
                throw TBError("“\(target.path)” is a placeholder. To put the document in its place (and send the placeholder to the Trash), use tb_binder_replace_file.")
            }
            renames = BinderIndexer.move(items[0].path, drop, in: tree)
            nothing = "“\(items[0].path)” is already at that spot, or “\(target.path)” has no index to sit beside."
        }
        return try renameAnswer(renames, a, file: url, action: "Move in Binder", nothing: nothing)
    }

    func binderSetIndex(_ a: Args) throws -> String {
        let url = try fileURL(a)
        let tree = try binder(of: url)
        let found = try item(a.string("path"), in: tree)
        let typed = a.string("index").lowercased()
        if typed == "none" || typed.isEmpty {
            return try renameAnswer(BinderIndexer.removeIndex(from: found.path, in: tree), a, file: url, action: "Remove Index", nothing: "“\(found.path)” has no index.")
        }
        let index: BinderIndex
        if typed == "next" {
            if let has = found.index { return "Nothing to do: “\(found.path)” already has the index \(has.text). Give the index you want, or tb_binder_renumber to close gaps." }
            let next = found.isFolder ? BinderIndexer.suggestedFolderIndex(for: found.path, tree: tree) : BinderIndexer.nextFileIndex(in: found.parentPath, tree: tree)
            guard let next else {
                throw TBError(found.isFolder ? "There is no number to build on beside “\(found.path)”. Give the number itself." : "“\(found.path)” is in a folder with no number (or loose at the top of the binder), so there is no next index. File it in a numbered folder with tb_binder_move, or give the index itself.")
            }
            index = next
        } else {
            guard let given = BinderIndex(typed: typed, isFolder: found.isFolder) else {
                throw TBError(found.isFolder ? "A folder's number is digits only, like 5040." : "A file's index is number.number, like 4000.05.")
            }
            index = given
        }
        let conflict: BinderIndexConflict = a.text("conflict") == "replace" ? .replace : .insert
        let renames = BinderIndexer.setIndex(index, on: found.path, in: tree, conflict: conflict)
        return try renameAnswer(renames, a, file: url, action: "Set Index", nothing: "“\(found.path)” already has the index \(index.text).")
    }

    func binderRenumber(_ a: Args) throws -> String {
        let url = try fileURL(a)
        let tree = try binder(of: url)
        let folder = try folderPath(a.text("folder") ?? "", in: tree)
        if a.string("action") == "close_gaps" {
            guard !folder.isEmpty else { throw TBError("close_gaps works on one folder: say which with folder.") }
            guard tree.item(folder)?.index != nil else { throw TBError("“\(folder)” has no number, so its files have no numbering to close up.") }
            return try renameAnswer(BinderIndexer.closeGaps(in: folder, tree: tree), a, file: url, action: "Close Gaps", nothing: "the files in “\(folder)” are already numbered without gaps.")
        }
        let renames = BinderIndexer.indexUnindexed(under: folder, in: tree)
        var nothing = "no file \(folder.isEmpty ? "in the binder's numbered folders" : "under “\(folder)”") is without an index."
        if renames.isEmpty, !tree.unfiled.isEmpty, folder.isEmpty { nothing += " (\(Text.plural(tree.unfiled.count, "loose file")) beside the trial balance must be filed in a folder first: tb_binder_move.)" }
        return try renameAnswer(renames, a, file: url, action: "Index Files", nothing: nothing)
    }

    // MARK: Replacing

    func binderReplaceFile(_ a: Args) throws -> String {
        let url = try fileURL(a)
        let tree = try binder(of: url)
        let target = try item(a.string("target"), in: tree, folder: false)
        let source = try arrival(a.string("source"), in: tree, "the new document")
        if case .inside(let s) = source {
            guard s.path != target.path else { throw TBError("That is the same file.") }
            guard !s.isPlaceholder else { throw TBError("“\(s.path)” is itself a placeholder, not a document.") }
        }
        let copy = (a.text("mode") ?? "copy") == "copy"
        return target.isPlaceholder ? try arrive(source, at: target, copy: copy, file: url, tree: tree)
                                    : try replaceVersion(source, of: target, copy: copy, file: url, tree: tree)
    }

    /// A document arrives for a placeholder: it takes the placeholder's index and place, the
    /// placeholder goes to the Trash, and references to the placeholder become references to it.
    private func arrive(_ source: Arrival, at placeholder: BinderItem, copy: Bool, file url: URL, tree: BinderTree) throws -> String {
        let fm = FileManager.default
        let home = tree.root
        let folder = placeholder.parentPath
        let title = BinderIndex.parse(source.name, isFolder: false).title
        let name = placeholder.index.map { $0.text + " " + title } ?? title
        let own = folder.isEmpty ? name : folder + "/" + name
        let ownURL = home.appendingPathComponent(own)
        var sourcePath: String?
        if case .inside(let s) = source { sourcePath = s.path }
        if sourcePath != own, fm.fileExists(atPath: ownURL.path) { throw TBError("There is already an item named “\(name)” there. Nothing was changed.") }

        let before = try load(url)
        try backupOnce(url)
        var notes: [String] = []
        var renames: [BinderRename] = []
        switch source {
        case .inside(let s):
            if s.path != own {
                renames = [BinderRename(from: s.path, to: own)]
                try BinderFileOps.apply(renames, root: home)
                notes.append("Renamed “\(s.path)” to “\(own)”")
            }
        case .outside(let from):
            do {
                if copy { try fm.copyItem(at: from, to: ownURL) } else { try fm.moveItem(at: from, to: ownURL) }
            } catch {
                throw TBError("Couldn't \(copy ? "copy" : "move") the document in, so nothing was changed: \(error.localizedDescription)")
            }
            notes.append("\(copy ? "Copied" : "Moved") “\(MCPServer.tilde(from))” into the binder as “\(own)”")
        }
        var said: [String] = []
        do {
            try trash(home.appendingPathComponent(placeholder.path))
            notes.append("“\(placeholder.path)” moved to the Trash — “\(own)” took its place")
        } catch {
            said.append("The placeholder is still in the binder (it couldn't be moved to the Trash: \(error.localizedDescription)).")
        }
        var after = before
        after.relink(after: renames)
        let relinked = after.relink(placeholder.path, to: own)
        let outcome = try commit(url, before: before, after: after, action: "Replace Placeholder", notes: notes)
        if relinked > 0 { said.append("\(Text.plural(relinked, "journal entry reference")) now point\(relinked == 1 ? "s" : "") at the document.") }
        return MCPServer.report("“\(own)” took the placeholder's place.", outcome, notes: said)
    }

    /// A new version of a document: it takes the old one's name and index, and the old one
    /// goes to the Trash.
    private func replaceVersion(_ source: Arrival, of target: BinderItem, copy: Bool, file url: URL, tree: BinderTree) throws -> String {
        let fm = FileManager.default
        let home = tree.root
        let folder = target.parentPath
        let oldURL = home.appendingPathComponent(target.path)
        var inside: String?
        let newURL: URL
        switch source {
        case .inside(let s):
            inside = s.path
            newURL = home.appendingPathComponent(s.path)
        case .outside(let from): newURL = from
        }
        let copying = inside == nil && copy
        // The old file's name, index and all. Only a new file of another type changes the extension.
        let newExt = (source.name as NSString).pathExtension, oldExt = (target.name as NSString).pathExtension
        var name = target.name
        if !newExt.isEmpty, newExt.lowercased() != oldExt.lowercased() {
            name = (oldExt.isEmpty ? target.name : (target.name as NSString).deletingPathExtension) + "." + newExt
        }
        let finalPath = folder.isEmpty ? name : folder + "/" + name
        let finalURL = home.appendingPathComponent(finalPath)
        guard fm.fileExists(atPath: newURL.path) else { throw TBError("“\(source.name)” isn't there any more.") }
        if finalPath != target.path, fm.fileExists(atPath: finalURL.path) { throw TBError("There is already an item named “\(name)” there. Nothing was changed.") }

        let before = try load(url)
        try backupOnce(url)
        let trashed = try trash(oldURL)
        do {
            if copying { try fm.copyItem(at: newURL, to: finalURL) } else { try fm.moveItem(at: newURL, to: finalURL) }
        } catch {
            // Nothing took the old version's place: put it back.
            if let trashed { try? fm.moveItem(at: trashed, to: oldURL) }
            throw TBError("The file wasn't replaced: \(error.localizedDescription) If the document is open in another app, close it there and try again.")
        }
        var after = before
        if let inside {
            // Marks made on the new version come with it, except where the document already carries that mark.
            after.signOffs.removeAll { s in s.path == inside && before.signOff(s.level, for: target.path) != nil }
            after.relink(after: [BinderRename(from: inside, to: finalPath)])
        }
        if finalPath != target.path { after.relink(after: [BinderRename(from: target.path, to: finalPath)]) }
        let outcome = try commit(url, before: before, after: after, action: "Replace with New Version", notes: [
            "“\(target.path)” replaced by “\(inside ?? MCPServer.tilde(newURL))”" + (finalPath != target.path ? ", now “\(finalPath)”" : ""),
            "The earlier version went to the Trash",
        ])
        var said: [String] = []
        let marks = outcome.after.signOffs(for: finalPath)
        if !marks.isEmpty { said.append("Its sign-off marks (\(marks.map(\.level.label).joined(separator: ", "))) stay but now show as changed since: it is not the file that was signed. Mark it again with tb_sign_off once it has been looked at.") }
        return MCPServer.report("“\(finalPath)” is now the new version; the earlier one is in the Trash.", outcome, notes: said)
    }

    func binderToPlaceholder(_ a: Args) throws -> String {
        let url = try fileURL(a)
        let tree = try binder(of: url)
        let found = try item(a.string("path"), in: tree, folder: false)
        guard !found.isPlaceholder else { return "Nothing to do: “\(found.path)” is already a placeholder." }
        let before = try load(url)
        let name = BinderPlaceholder.name(for: found.name)
        let to = found.parentPath.isEmpty ? name : found.parentPath + "/" + name
        let fileURL = tree.root.appendingPathComponent(found.path), placeholderURL = tree.root.appendingPathComponent(to)
        guard !FileManager.default.fileExists(atPath: placeholderURL.path) else { throw TBError("There is already an item named “\(name)” there.") }
        try backupOnce(url)
        let trashed = try trash(fileURL)
        do {
            try Data("Placeholder made in TB Tool on \(MCPServer.today()), in place of “\(found.name)”, which went to the Trash.\n".utf8).write(to: placeholderURL, options: .atomic)
        } catch {
            if let trashed { try? FileManager.default.moveItem(at: trashed, to: fileURL) }
            throw TBError("It wasn't turned into a placeholder: \(error.localizedDescription)")
        }
        var after = before
        after.relink(after: [BinderRename(from: found.path, to: to)])
        after.signOffs.removeAll { $0.path == to }
        let outcome = try commit(url, before: before, after: after, action: "Turn into Placeholder",
                                 notes: ["“\(found.path)” moved to the Trash", "Made “\(to)” in its place"])
        return MCPServer.report("“\(found.displayTitle)” is now a placeholder (“\(to)”); the file is in the Trash.", outcome)
    }

    func binderTrash(_ a: Args) throws -> String {
        let url = try fileURL(a)
        let tree = try binder(of: url)
        let before = try load(url)
        var named: [BinderItem] = []
        for text in a.strings("paths") {
            let found = try item(text, in: tree)
            if !named.contains(where: { $0.path == found.path }) { named.append(found) }
        }
        // A folder takes what is inside it along.
        let items = named.filter { item in !named.contains { item.path.hasPrefix($0.path + "/") } }
        guard !items.isEmpty else { throw TBError("Name at least one item.") }
        let inside = items.filter(\.isFolder).reduce(0) { n, f in n + tree.all.filter { $0.path.hasPrefix(f.path + "/") && !$0.isFolder }.count }
        try backupOnce(url)
        var moved: [String] = [], failed: [String] = []
        for item in items {
            do {
                try trash(tree.root.appendingPathComponent(item.path))
                moved.append(item.path)
            } catch {
                failed.append("\(item.path): \(error.localizedDescription)")
            }
        }
        guard !moved.isEmpty else { throw TBError("Nothing could be moved to the Trash:\n" + failed.joined(separator: "\n")) }
        func gone(_ path: String) -> Bool { moved.contains { path == $0 || path.hasPrefix($0 + "/") } }
        var after = before
        // Marks on files that are gone come off; the log keeps the record of them.
        after.signOffs.removeAll { gone($0.path) }
        let outcome = try commit(url, before: before, after: after, action: "Move to Trash", notes: moved.map { "“\($0)” moved to the Trash" })
        var said: [String] = []
        if inside > 0 { said.append("\(Text.plural(inside, "file")) inside the folder\(items.filter(\.isFolder).count == 1 ? "" : "s") went too.") }
        let referenced = before.journalEntries.filter { $0.references.contains { gone($0.path) } }.map(\.number)
        if !referenced.isEmpty { said.append("\(referenced.joined(separator: ", ")) refer\(referenced.count == 1 ? "s" : "") to what was removed; the reference now shows as missing (tb_edit_references can remove or relink it).") }
        if !failed.isEmpty { said.append("Couldn't be moved to the Trash: " + failed.joined(separator: "; ")) }
        said.append("They can be put back from the Trash.")
        return MCPServer.report("Moved \(Text.plural(moved.count, "item")) to the Trash: \(moved.joined(separator: "; ")).", outcome, notes: said)
    }

    func binderStandardFolders(_ a: Args) throws -> String {
        let fm = FileManager.default
        var fileURL: URL?
        var e: Engagement?
        let target: URL
        if a.text("file") != nil {
            guard a.text("folder") == nil else { throw TBError("Give file (to make the folders in its binder) or folder (to make them somewhere else), not both.") }
            let url = try self.fileURL(a)
            e = try load(url)
            fileURL = url
            target = MCPServer.home(of: url)
            guard BinderScanner.isLikelyBinder(target) else { throw TBError("\(target.path) is a general folder, not a client's binder, so the folders weren't made there.") }
        } else if let raw = a.text("folder") {
            target = try absolute(raw, "the folder")
            var isDirectory: ObjCBool = false
            guard fm.fileExists(atPath: target.path, isDirectory: &isDirectory), isDirectory.boolValue else { throw TBError("There is no folder at \(target.path).") }
            guard BinderScanner.isLikelyBinder(target) else { throw TBError("\(target.path) is a general folder, not a client's binder, so the folders weren't made there.") }
        } else {
            throw TBError("Give file (to make the folders in its binder) or folder (to make them somewhere else).")
        }
        let type = try e?.binder.entityType ?? MCPServer.entityType(a.text("entity_type") ?? "")
        let layout = options.binderLayouts().layout(forEntityType: type)
        let missing = layout.paths.filter { !fm.fileExists(atPath: target.appendingPathComponent($0).path) }
        guard !missing.isEmpty else { return "Nothing to make: every folder of the standard layout is already in “\(target.lastPathComponent)”." }
        if a.bool("dry_run") {
            return (["DRY RUN: nothing was changed. It would make \(Text.plural(missing.count, "folder")) in \(target.path):"] + missing.map { "  " + $0 }).joined(separator: "\n")
        }
        if let fileURL { try backupOnce(fileURL) }
        let made = try layout.create(in: target)
        var out = ["Made \(Text.plural(made, "folder")) in \(target.path):"] + missing.map { "  " + $0 }
        if let fileURL, let e {
            try commit(fileURL, before: e, after: e, action: "Add Standard Folders", notes: missing.map { "Made “\($0)”" })
        } else {
            out.append("(No trial balance file was named, so nothing was logged.)")
        }
        return out.joined(separator: "\n")
    }

    // MARK: Sign-offs

    func signOff(_ a: Args) throws -> String {
        let url = try fileURL(a)
        let before = try load(url)
        let home = MCPServer.home(of: url)
        guard let level = SignOffLevel(rawValue: a.string("level").replacingOccurrences(of: "_", with: "-")) else {
            throw TBError("level must be prepared, reviewed or second_reviewed.")
        }
        let clearing = a.text("action") == "clear"
        var after = before
        var said: [String] = []
        var count = 0
        if clearing {
            for text in a.strings("paths") {
                // A mark may outlive its file, so a path as the mark records it is accepted too.
                var path = text
                if before.signOff(level, for: text) == nil, let tree = try? binder(of: url), let found = try? item(text, in: tree) { path = found.path }
                guard before.signOff(level, for: path) != nil else {
                    said.append("“\(path)” isn't marked \(level.label.lowercased()).")
                    continue
                }
                after.clearSignOff(level, for: path)
                count += 1
            }
            let outcome = try commit(url, before: before, after: after, action: "Remove \(level.label) Mark")
            return MCPServer.report("Took the “\(level.label)” mark off \(Text.plural(count, "workpaper")).", outcome, notes: said)
        }
        let tree = try binder(of: url)
        for text in a.strings("paths") {
            let found = try item(text, in: tree)
            guard !found.isFolder else { throw TBError("“\(found.path)” is a folder. Marks go on workpapers; name the files.") }
            guard !found.isPlaceholder else { throw TBError("“\(found.path)” is a placeholder: there is no document to mark yet.") }
            guard let hash = FileFingerprint.sha256(of: home.appendingPathComponent(found.path)) else {
                throw TBError("“\(found.path)” can't be read, so it wasn't marked.")
            }
            if let existing = before.signOff(level, for: found.path), existing.fileHash == hash {
                said.append("“\(found.path)” is already marked \(level.label.lowercased()) by \(existing.actor.display) and hasn't changed since.")
                continue
            }
            after.setSignOff(level, for: found.path, by: options.actor, fileHash: hash)
            count += 1
        }
        let outcome = try commit(url, before: before, after: after, action: "Mark as \(level.label)")
        return MCPServer.report("Marked \(Text.plural(count, "workpaper")) as \(level.label.lowercased()).", outcome, notes: said)
    }
}
