import Foundation
import TBCore

// Where the server may work, and how it writes. Every tool that changes a trial balance file
// goes through `change` (or `commit`), so the rules are kept in one place: load the JSON, change
// it through the engine, add a line to the change log, back the file up once, save.

extension MCPServer {

    // MARK: Paths

    /// An absolute path as a tool was given it. "~" is the home folder. A path that climbs with
    /// ".." is refused outright, and so is one outside the folders the server was started with.
    func absolute(_ raw: String, _ what: String) throws -> URL {
        var path = raw.stripped
        guard !path.isEmpty else { throw TBError("Give \(what) as an absolute path.") }
        if path == "~" || path.hasPrefix("~/") { path = NSHomeDirectory() + path.dropFirst(1) }
        guard path.hasPrefix("/") else {
            throw TBError("“\(raw)” is not an absolute path. Give \(what) as a full path starting with “/” (or “~/”).")
        }
        guard !path.split(separator: "/").contains("..") else {
            throw TBError("“\(raw)” has “..” in it. Give \(what) as a plain absolute path, with no “..”.")
        }
        let url = URL(fileURLWithPath: path).standardizedFileURL
        try checkRoots(url, raw)
        return url
    }

    private func checkRoots(_ url: URL, _ shown: String) throws {
        guard !options.roots.isEmpty else { return }
        guard options.roots.contains(where: { MCPServer.isInside(url, $0) }) else {
            throw TBError("“\(shown)” is outside the folders this server was started for (\(options.roots.map(\.path).joined(separator: ", "))).")
        }
    }

    /// The real location of a path that may not exist yet: its nearest existing folder with
    /// every symbolic link followed, then the rest of the path as written.
    static func canonical(_ url: URL) -> String {
        var existing = url.standardizedFileURL
        var rest: [String] = []
        while existing.path != "/", !FileManager.default.fileExists(atPath: existing.path) {
            rest.insert(existing.lastPathComponent, at: 0)
            existing = existing.deletingLastPathComponent()
        }
        var resolved = existing.path
        if let real = realpath(existing.path, nil) {
            resolved = String(cString: real)
            free(real)
        }
        return rest.reduce(resolved) { ($0 as NSString).appendingPathComponent($1) }
    }

    static func isInside(_ url: URL, _ folder: URL) -> Bool {
        let a = canonical(url), b = canonical(folder)
        return a == b || a.hasPrefix(b.hasSuffix("/") ? b : b + "/")
    }

    /// The trial balance file a tool was pointed at.
    func fileURL(_ args: Args) throws -> URL {
        let url = try absolute(args.string("file"), "the trial balance file")
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
            throw TBError("There is no file at \(url.path). Use tb_find_files on the client's folder to see the trial balance files there.")
        }
        guard !isDirectory.boolValue else {
            throw TBError("\(url.path) is a folder. Give the trial balance JSON file inside it; tb_find_files lists them.")
        }
        return url
    }

    /// A path inside a binder, as a tool was given it: relative, with "/" between parts, and
    /// nothing that could lead out of the binder.
    static func binderPath(_ raw: String) throws -> String {
        var text = raw.stripped
        while text.hasSuffix("/") { text.removeLast() }
        guard !text.hasPrefix("/"), !text.hasPrefix("~") else {
            throw TBError("“\(raw)” is an absolute path. Give the item's path inside the binder, like “2000 Client Financials/2000.01 Trial Balance.xlsx”, or its index.")
        }
        let parts = text.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard !parts.contains(".."), !parts.contains("."), !parts.contains("") || text.isEmpty else {
            throw TBError("“\(raw)” is not a path inside the binder. Paths with “..” are not accepted.")
        }
        return text
    }

    // MARK: Reading and writing a file

    func load(_ url: URL) throws -> Engagement {
        guard Store.looksLikeTrialBalance(url) else {
            throw TBError("\(url.lastPathComponent) isn't a TB Tool trial balance file (it has no \"fileType\": \"trial-balance\"). Use tb_find_files to see the ones in a folder.")
        }
        return try Store.load(url)
    }

    /// What a change did, for the tool's answer.
    struct Outcome {
        var before: Engagement
        var after: Engagement
        /// The lines written to the change log. Empty when nothing changed and nothing was logged.
        var details: [String]
        var changed: Bool

        /// The change-log lines as an indented list, or a sentence saying nothing changed.
        var summary: String {
            guard changed else { return "Nothing changed: the file already was that way." }
            return details.isEmpty ? "" : details.map { "  " + $0 }.joined(separator: "\n")
        }
    }

    /// Loads a file, changes it through the engine, logs the change and saves. `notes` go ahead
    /// of what the engine finds changed; with `describe` false they are all the log says (as the
    /// app does where the plain difference would mislead). If the body throws, nothing is written.
    @discardableResult
    func change(_ url: URL, _ action: String, notes: [String] = [], describe: Bool = true,
                _ body: (inout Engagement) throws -> Void) throws -> Outcome {
        let before = try load(url)
        var after = before
        try body(&after)
        return try commit(url, before: before, after: after, action: action, notes: notes, describe: describe)
    }

    /// Writes `after` in place of `before`. A change that changes nothing in the file is still
    /// logged when it has notes: that is how work done in the binder folder is recorded.
    @discardableResult
    func commit(_ url: URL, before: Engagement, after: Engagement, action: String, notes: [String] = [], describe: Bool = true) throws -> Outcome {
        guard after != before || !notes.isEmpty else { return Outcome(before: before, after: before, details: [], changed: false) }
        var state = after
        // The log only ever grows from what is on disk.
        state.auditLog = before.auditLog
        let details = notes + (describe ? state.changes(since: before) : [])
        state.log(action, details: details, by: options.actor)
        try backupOnce(url)
        try Store.save(state, to: url)
        return Outcome(before: before, after: state, details: details, changed: true)
    }

    /// Before the first write to a file since the server started, the file as it stands is
    /// copied into "TB Backups" beside it, named as the app names its backups. Nothing there is
    /// ever removed by the server (the app keeps the 20 most recent when it next backs up).
    func backupOnce(_ url: URL) throws {
        let key = MCPServer.canonical(url)
        let fm = FileManager.default
        guard !backedUp.contains(key), fm.fileExists(atPath: url.path) else { return }
        let dir = url.deletingLastPathComponent().appendingPathComponent("TB Backups", isDirectory: true)
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            let target = dir.appendingPathComponent("\(url.deletingPathExtension().lastPathComponent) \(MCPServer.stamp()).json")
            if !fm.fileExists(atPath: target.path) { try fm.copyItem(at: url, to: target) }
        } catch {
            throw TBError("Couldn't back \(url.lastPathComponent) up to TB Backups, so nothing was changed: \(error.localizedDescription)")
        }
        backedUp.insert(key)
    }

    /// The date and time as the app writes them into a backup's name.
    static func stamp() -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HHmmss"
        return f.string(from: Date())
    }

    /// Moves an item to the Trash (or the folder standing in for it) and says where it went.
    /// Nothing is ever deleted outright.
    @discardableResult
    func trash(_ url: URL) throws -> URL? {
        if let folder = options.trashFolder {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let to = folder.appendingPathComponent("\(UUID().uuidString.prefix(6)) \(url.lastPathComponent)")
            try FileManager.default.moveItem(at: url, to: to)
            return to
        }
        var result: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &result)
        return result as URL?
    }

    /// A path with the home folder written as "~", as the app writes paths into the change log.
    static func tilde(_ url: URL) -> String {
        let home = NSHomeDirectory()
        return url.path.hasPrefix(home + "/") ? "~" + url.path.dropFirst(home.count) : url.path
    }

    // MARK: Finding what a tool names

    /// A trial balance by its name or id.
    func entity(_ text: String, in e: Engagement) throws -> Entity {
        let t = text.stripped
        if let ent = e.entity(t) { return ent }
        if let ent = e.entities.first(where: { $0.name.caseInsensitiveCompare(t) == .orderedSame }) { return ent }
        if let ent = e.entities.first(where: { $0.id.caseInsensitiveCompare(t) == .orderedSame }) { return ent }
        throw TBError("No trial balance named “\(text)”. " + (e.entities.isEmpty ? "This file has none yet." : "This file has: \(e.entities.map(\.name).joined(separator: ", "))."))
    }

    /// An account by its number, its name, its "number name" label, or a fragment only one account has.
    func account(_ text: String, in e: Engagement) throws -> Account {
        if let a = e.account(text.stripped) ?? e.resolveAccount(text) { return a }
        throw TBError("No account “\(text)” in the chart of accounts." + MCPServer.accountHint(text, in: e))
    }

    static func accountHint(_ text: String, in e: Engagement) -> String {
        let near = e.searchAccounts(text, limit: 6)
        return near.isEmpty ? " Use tb_accounts with search to find it." : " Close: \(near.map(\.display).joined(separator: "; "))."
    }

    /// A grouping or subgroup by its id, its code, "code name", or its name when only one has it.
    func grouping(_ text: String, in e: Engagement) throws -> Grouping {
        if let g = e.resolveGrouping(text) { return g }
        let t = text.stripped.lowercased()
        let near = e.groupings.filter { "\($0.id) \($0.code) \($0.name)".lowercased().contains(t) }.prefix(6).map { "\($0.id) (\(e.groupingLabel($0.id)))" }
        throw TBError("No grouping “\(text)” in the grouping list (or more than one has that name or code: use the id)."
                      + (near.isEmpty ? " tb_groupings lists them." : " Close: \(near.joined(separator: "; "))."))
    }

    /// A journal entry by its number ("AJE-3") or its id.
    func entry(_ text: String, in e: Engagement) throws -> JournalEntry {
        let t = text.stripped
        if let je = e.journalEntries.first(where: { $0.number.caseInsensitiveCompare(t) == .orderedSame }) ?? e.entry(t) { return je }
        let numbers = Reports(e).sortedEntries().map(\.number)
        throw TBError("No journal entry “\(text)”. " + (numbers.isEmpty ? "This file has none." : "This file has: \(numbers.prefix(40).joined(separator: ", "))\(numbers.count > 40 ? ", …" : "")."))
    }

    // MARK: The binder

    /// The binder a trial balance file sits in, read fresh from disk.
    func binder(of url: URL) throws -> BinderTree {
        let folder = url.deletingLastPathComponent().standardizedFileURL
        guard BinderScanner.isLikelyBinder(folder) else {
            throw TBError("\(url.lastPathComponent) is in \(folder.path), a general folder and not a client's binder, so it has no binder. Keep each year's trial balance in its own folder (client ▸ year).")
        }
        let tree = BinderScanner.scan(folder)
        if tree.truncated { throw TBError("\(folder.path) holds too many items to be read as a binder.") }
        return tree
    }

    /// An item of the binder by its path inside the binder, or by its index ("2000.02" for a
    /// file, "2000" for a folder).
    func item(_ raw: String, in tree: BinderTree, folder wantFolder: Bool? = nil) throws -> BinderItem {
        let path = try MCPServer.binderPath(raw)
        var found = tree.item(path)
        if found == nil {
            // By index: a file's has a point in it, a folder's has not.
            let asFile = BinderIndex(typed: path, isFolder: false), asFolder = BinderIndex(typed: path, isFolder: true)
            if let index = asFile ?? asFolder {
                let holders = tree.all.filter { $0.isFolder == (asFile == nil) && $0.index?.prefix == index.prefix && $0.index?.suffix == index.suffix }
                if holders.count > 1 {
                    throw TBError("Index \(index.text) is used by \(holders.count) items: \(holders.map(\.path).joined(separator: "; ")). Give the path.")
                }
                found = holders.first
            }
        }
        guard let item = found else {
            let name = (path as NSString).lastPathComponent.lowercased()
            let near = tree.all.filter { $0.name.lowercased() == name || (!name.isEmpty && $0.title.lowercased().contains(name)) }.prefix(5).map(\.path)
            throw TBError("Nothing in the binder at “\(raw)”." + (near.isEmpty ? " tb_binder_tree lists what is there." : " Did you mean: \(near.joined(separator: "; "))?"))
        }
        if let wantFolder, item.isFolder != wantFolder {
            throw TBError("“\(item.path)” is a \(item.isFolder ? "folder" : "file"), and a \(wantFolder ? "folder" : "file") is needed here.")
        }
        return item
    }

    /// A binder folder by path or number. The empty string is the top of the binder.
    func folderPath(_ raw: String, in tree: BinderTree) throws -> String {
        raw.stripped.isEmpty ? "" : try item(raw, in: tree, folder: true).path
    }

    /// A file a tool is to read: an absolute path, or (given a trial balance file) a path or
    /// index inside that file's binder.
    func readable(_ raw: String, beside file: URL?, _ what: String) throws -> URL {
        let text = raw.stripped
        if text.hasPrefix("/") || text.hasPrefix("~") {
            let url = try absolute(text, what)
            guard FileManager.default.fileExists(atPath: url.path) else { throw TBError("There is no file at \(url.path).") }
            return url
        }
        guard let file else {
            throw TBError("“\(raw)” is not an absolute path. Give \(what) as a full path, or give “file” as well and a path (or index) inside its binder.")
        }
        let tree = try binder(of: file)
        return tree.url(try item(text, in: tree, folder: false))
    }
}
