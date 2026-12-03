import Foundation
import TBCore

// Finding trial balance files and reading what is in them. Nothing here changes anything.

/// Parameters most tools share.
enum Common {
    static let file = req("file", Schema.string("Absolute path of the trial balance JSON file (tb_find_files lists them)."))
    static let offset = opt("offset", Schema.integer("How many rows to skip, to read on after a cut. Default 0.", min: 0))

    static func limit(_ standard: Int, _ noun: String = "rows") -> Param {
        opt("limit", Schema.integer("The most \(noun) to return. Default \(standard).", min: 1, max: 2000))
    }

    static let dryRun = opt("dry_run", Schema.bool("True to see what would happen without changing anything. Default false."))
}

extension MCPServer {

    var readTools: [Tool] {
        [
            Tool("tb_find_files", "Find Trial Balance Files", .read,
                 "Finds the TB Tool trial balance files under a folder: usually a client's folder, which holds one folder per year, each year's folder being that year's binder with one trial balance JSON file at its top. For each file: its path, client name, year end, trial balances, counts of accounts and journal entries, and what is open (data check problems, ungrouped accounts, binder alerts). Start here; every other tool takes a file's path from this list.",
                 [req("folder", Schema.string("Absolute path of the folder to look in (a client's folder, or one year's binder).")),
                  opt("max_depth", Schema.integer("How many levels of folders below it to look in. Default 3.", min: 0, max: 8))]) { try $0.findFiles($1) },

            Tool("tb_summary", "File Summary", .read,
                 "One trial balance file at a glance: client and binder details, year end, prior years held, each trial balance (id, name, activity number, source, whether it balances, net income), journal entry counts by kind, the consolidated check, and how much is open.",
                 [Common.file]) { try $0.summary($1) },

            Tool("tb_check", "Data Check", .read,
                 "The data check the app shows, plus everything else that is open: integrity problems in the file (out-of-balance trial balances, entries that break a posting rule, duplicate ids or codes), accounts with no grouping, entries waiting for amounts, trial balances with no activity number, journal entry references whose file can't be found (with where it may have gone), a change log that was altered, and binder alerts (loose files, items with no index, an index used twice, workpapers changed or missing since sign-off), and the open notes. Run it after every set of changes.",
                 [Common.file]) { try $0.check($1) },

            Tool("tb_accounts", "Chart of Accounts", .read,
                 "The shared chart of accounts as a table: account id (the number, or the name when it has no number), number, name, type, grouping id, grouping (code and name), and the consolidated book balance. Every trial balance in the file uses this one chart. Filter to the ungrouped accounts, by text, by grouping, or to one trial balance.",
                 [Common.file,
                  opt("ungrouped", Schema.bool("True for only the accounts with no grouping yet. Default false.")),
                  opt("search", Schema.string("Words that must all appear in the account's number or name.")),
                  opt("grouping", Schema.string("Only accounts in this grouping (id, code or name), its subgroups included.")),
                  opt("trial_balance", Schema.string("Only accounts this trial balance (name or id) uses.")),
                  Common.limit(400, "accounts"), Common.offset]) { try $0.accounts($1) },

            Tool("tb_groupings", "Grouping List", .read,
                 "The file's grouping list as an outline: section, each grouping, and its subgroups indented under it. A grouping is a tax line (a line of Form 8825, Schedule K, page 1 or Schedule L); its account type is the type every account put in it takes. Columns: id (use this to assign), code, name, section, account type, the grouping it is a subgroup of, and how many accounts are in it.",
                 [Common.file,
                  opt("search", Schema.string("Words that must all appear in the id, code, name or section."))]) { try $0.groupings($1) },

            Tool("tb_trial_balance", "Trial Balance or Consolidation", .read,
                 "One trial balance, or the consolidation of all of them, as a table of accounts. Amounts are signed: debits positive, credits negative; the Total row is zero when in balance. One trial balance shows Unadjusted, AJE, Adjusted, RJE, Final (Book), TJE and Tax Basis side by side unless a basis is asked for. The consolidation has a column per trial balance, then Combined, Eliminations and Consolidated, on the book basis unless told otherwise (eliminations apply to book and tax only). Prior years (PP1, PP2…) can follow, with the change from PP1.",
                 [Common.file,
                  opt("trial_balance", Schema.string("The trial balance's name or id. Leave out (or say “consolidated”) for the consolidation.")),
                  opt("basis", Schema.string("unadjusted = as imported; adjusted = plus adjusting entries; book = plus reclassifying entries; tax = plus tax-only entries.", oneOf: ["unadjusted", "adjusted", "book", "tax"])),
                  opt("by_grouping", Schema.bool("One trial balance only: lay its accounts out under their groupings and subgroups, with totals. Default false.")),
                  opt("prior_years", Schema.integer("How many prior-year columns to add. Default 0.", min: 0, max: 10)),
                  opt("hide_zero", Schema.bool("Leave out accounts that are zero in every column shown. Default true.")),
                  opt("search", Schema.string("Only account rows containing all of these words (number, name, grouping code or an amount). Section and subtotal rows drop out and one total of the rows shown is added.")),
                  Common.limit(400), Common.offset]) { try $0.trialBalance($1) },

            Tool("tb_grouping_report", "Grouping Summary or Detail", .read,
                 "The consolidation rolled up to the grouping list (the tax lines): each grouping's total with its subgroups beneath it, section by section; with detail, the accounts inside each as well; or, for one grouping, just its accounts. Ungrouped accounts are always listed one by one at the end. Same columns as the consolidation.",
                 [Common.file,
                  opt("detail", Schema.bool("True to list the accounts under every grouping. Default false (totals only).")),
                  opt("grouping", Schema.string("One grouping or subgroup (id, code or name): only the accounts inside it.")),
                  opt("basis", Schema.string("Default tax, the basis the groupings are reported on.", oneOf: ["book", "tax"])),
                  opt("prior_years", Schema.integer("How many prior-year columns to add. Default 0.", min: 0, max: 10)),
                  opt("hide_zero", Schema.bool("Leave out rows that are zero in every column. Default true.")),
                  Common.limit(400), Common.offset]) { try $0.groupingReport($1) },

            Tool("tb_journal_entries", "Journal Entries", .read,
                 "The journal entries in full: number, kind, date, trial balances, description, total, what happens to it next year, and under each its lines (trial balance, account, debit, credit, memo) and its references to binder files (with tab and cells, and whether the file is there). All of them, one by number, or filtered by kind, trial balance or text. An entry marked “needs amounts” was rolled forward without amounts and posts nothing until it is completed.",
                 [Common.file,
                  opt("entry", Schema.string("One entry, by number (“AJE-3”) or id: also shows its id and when it was made and last changed.")),
                  opt("kind", Schema.string("Only entries of this kind.", oneOf: ["adjusting", "reclassifying", "tax-only", "eliminating"])),
                  opt("trial_balance", Schema.string("Only entries with a line on this trial balance (name or id).")),
                  opt("search", Schema.string("Words that must all appear in the entry's number, description, memos, account names or references.")),
                  opt("lines", Schema.bool("False to list the entries without their lines and references. Default true.")),
                  Common.limit(100, "entries"), Common.offset]) { try $0.journalEntries($1) },

            Tool("tb_account_activity", "Account Activity", .read,
                 "Everything that makes up one account's balance: the unadjusted amount in each trial balance and every journal line on the account, with the book and tax totals. For one trial balance, eliminating entries are left out (they exist only in consolidation).",
                 [Common.file,
                  req("account", Schema.string("The account: its number, its name, or a fragment only one account has.")),
                  opt("trial_balance", Schema.string("One trial balance (name or id). Leave out for all of them."))]) { try $0.accountActivity($1) },

            Tool("tb_change_log", "Change Log", .read,
                 "The file's change log, most recent last: when, what was done, by whom and on which Mac, and what it changed. Every change made through these tools adds a line (the name starts “Claude (MCP)”). Also says whether the log is unbroken: each line is sealed to the one before, so a line edited or removed outside TB Tool shows.",
                 [Common.file,
                  opt("last", Schema.integer("How many of the most recent lines to return. Default 20.", min: 1, max: 1000)),
                  opt("search", Schema.string("Only lines containing all of these words (action, details or name)."))]) { try $0.changeLog($1) },

            Tool("tb_sign_offs", "Workpaper Sign-offs", .read,
                 "Every workpaper marked as prepared, reviewed or second reviewed: who marked it and when, and whether the file is still the one that was signed (a file changed since shows as CHANGED SINCE, one that can't be found as FILE MISSING).",
                 [Common.file]) { try $0.signOffs($1) },

            Tool("tb_binder_tree", "Binder Contents", .read,
                 "The binder (the folder the trial balance file is in) as a list: every folder and file with its path inside the binder, its index, whether it is a placeholder, and its sign-off marks (P, R, 2R; “*” after a mark means the file changed since). Flags: “no index”, “not filed” (loose beside the trial balance), “index used twice”. The alerts are summed up first. Use the paths or indexes from here in the binder tools and in journal entry references.",
                 [Common.file,
                  opt("folder", Schema.string("Only this folder (path inside the binder, or its number) and what is inside it.")),
                  opt("search", Schema.string("Only items whose path contains all of these words.")),
                  opt("needs_attention", Schema.bool("True for only the items an alert is about. Default false.")),
                  Common.limit(500, "items"), Common.offset]) { try $0.binderTree($1) },

            Tool("tb_read_spreadsheet", "Read a Spreadsheet or CSV", .read,
                 "Reads an Excel workbook (.xlsx, .xlsm) or a delimited text file (CSV, tab, semicolon or pipe) as compact text: each tab's name and size, then its rows as “row number, cells”, tab-separated, with blank rows left out. Values only, not formulas or formatting. All tabs, or one. Older .xls, Numbers and PDF files can't be read here.",
                 [req("path", Schema.string("The file: an absolute path, or (with “file”) its path or index inside that file's binder, like “2000.02”.")),
                  opt("file", Schema.string("The trial balance JSON file whose binder “path” is in.")),
                  opt("sheet", Schema.string("One tab by name. Leave out for every tab.")),
                  opt("first_row", Schema.integer("The first row to return, as numbered in the sheet. Default 1.", min: 1)),
                  opt("max_rows", Schema.integer("The most rows per tab. Default 300 for one tab, 60 per tab for all.", min: 1, max: 5000)),
                  opt("max_columns", Schema.integer("The most columns per row. Default 40.", min: 1, max: 500))]) { try $0.readSpreadsheet($1) },

            Tool("tb_read_pdf", "Read a PDF's Text", .read,
                 "The text of a PDF, page by page, for a range of pages. A scanned PDF with no text layer returns none (it would need OCR, which this server doesn't do).",
                 [req("path", Schema.string("The PDF: an absolute path, or (with “file”) its path or index inside that file's binder.")),
                  opt("file", Schema.string("The trial balance JSON file whose binder “path” is in.")),
                  opt("first_page", Schema.integer("The first page to read. Default 1.", min: 1)),
                  opt("last_page", Schema.integer("The last page to read. Default: 10 pages from the first.", min: 1)),
                  opt("max_chars", Schema.integer("The most characters to return. Default 40000.", min: 500, max: 80000))]) { try $0.readPDF($1) },

            Tool("tb_import_preview", "Preview an Import", .read,
                 "Shows how a trial balance source would be read before anything is imported: the tabs, the tab and header row chosen, what each column was taken as, the sign convention, how many accounts and rows, total debits and credits and whether they agree, what was skipped (total lines, headings, amounts with no account), any problem that would stop the import, the first accounts as read, and accounts the source names differently from the chart. Nothing is changed.",
                 [Common.file] + MCPServer.sourceParameters + [
                     opt("trial_balance", Schema.string("An existing trial balance (name or id) the source would be added to: also shows how many of its accounts are new to it.")),
                     Common.limit(40, "account rows"),
                 ]) { try $0.importPreview($1) },
        ]
    }

    /// How a trial balance source is named, for the preview and the import.
    static var sourceParameters: [Param] {
        [
            opt("source", Schema.string("The source file (.xlsx, .xlsm, .csv or delimited .txt): an absolute path, or its path or index inside the file's binder, like “2000.01”.")),
            opt("text", Schema.string("In place of a source file: the cells themselves as delimited text (CSV or tab-separated), one row per line, with account and amount columns. For figures read out of a PDF or typed in a chat.")),
            opt("source_name", Schema.string("With “text”: what to record as where the balances came from. Default “Pasted cells”.")),
            opt("sheet", Schema.string("The tab to read. Default: the one that reads best as a trial balance.")),
            opt("keep_names_whole", Schema.bool("True to leave account names exactly as written, without splitting a leading number off as the account number. Default false.")),
        ]
    }

    // MARK: Finding files

    func findFiles(_ a: Args) throws -> String {
        let folder = try absolute(a.string("folder"), "the folder")
        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        guard fm.fileExists(atPath: folder.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw TBError("There is no folder at \(folder.path).")
        }
        let depth = a.int("max_depth", default: 3)
        var found: [URL] = []
        var seen = 0
        var cut = false
        func walk(_ dir: URL, _ level: Int) {
            let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey]
            guard let entries = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]) else { return }
            for url in entries.sorted(by: { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }) {
                seen += 1
                if seen > 20_000 || found.count >= 200 {
                    cut = true
                    return
                }
                let values = try? url.resourceValues(forKeys: Set(keys))
                if values?.isSymbolicLink == true || values?.isPackage == true { continue }
                if values?.isDirectory == true {
                    if url.lastPathComponent != "TB Backups", level < depth { walk(url, level + 1) }
                } else if Store.looksLikeTrialBalance(url) {
                    found.append(url)
                }
            }
        }
        walk(folder, 0)
        guard !found.isEmpty else {
            return "No trial balance files under \(folder.path) (looked \(depth) level\(depth == 1 ? "" : "s") down). A year is started with tb_create_file, or from last year's file with tb_roll_forward."
        }
        var out = ["\(Text.plural(found.count, "trial balance file")) under \(folder.path):"]
        for url in found {
            out.append("")
            out.append(url.path)
            do {
                let e = try Store.load(url)
                var head = "  client: \(e.name) · year ended \(e.periodEnd.isEmpty ? "(not set)" : e.periodEnd)"
                if !e.rolledForwardFrom.isEmpty { head += " · rolled forward from \(e.rolledForwardFrom)" }
                out.append(head)
                let names = e.entities.map { $0.activityNumber.isEmpty ? $0.name : "\($0.name) [activity \($0.activityNumber)]" }
                out.append("  trial balances (\(e.entities.count)): \(names.isEmpty ? "none yet" : names.joined(separator: ", "))")
                let waiting = e.journalEntries.filter(\.pending).count
                out.append("  accounts: \(e.accounts.count) (\(e.ungroupedAccounts.count) ungrouped) · journal entries: \(e.journalEntries.count)"
                           + (waiting > 0 ? " (\(waiting) waiting for amounts)" : "")
                           + (e.priorYears.isEmpty ? "" : " · prior years: \(e.priorYears.map(String.init).joined(separator: ", "))"))
                var open: [String] = []
                let issues = e.issues().count
                if issues > 0 { open.append(Text.plural(issues, "data check problem")) }
                let noActivity = e.entities.filter { $0.activityNumber.stripped.isEmpty }.count
                if noActivity > 0 { open.append("\(Text.plural(noActivity, "trial balance")) with no activity number") }
                let dir = url.deletingLastPathComponent().standardizedFileURL
                if BinderScanner.isLikelyBinder(dir) {
                    let tree = BinderScanner.scan(dir)
                    if !tree.unfiled.isEmpty { open.append("\(Text.plural(tree.unfiled.count, "loose file")) in the binder") }
                    if !tree.unindexed.isEmpty { open.append("\(Text.plural(tree.unindexed.count, "binder item")) with no index") }
                    if !tree.duplicateIndexes.isEmpty { open.append("\(Text.plural(tree.duplicateIndexes.count, "index", "indexes")) used twice") }
                    out.append("  binder: \(Text.plural(tree.folders.count, "folder")), \(Text.plural(tree.files.count, "file")) (\(tree.files.filter(\.isPlaceholder).count) placeholders)")
                }
                out.append("  open: " + (open.isEmpty ? "nothing" : open.joined(separator: "; ")))
            } catch {
                out.append("  can't be read: \(error.localizedDescription)")
            }
        }
        if cut { out.append("\n[The search was stopped early: there is a great deal under this folder. Point at one client's folder.]") }
        return out.joined(separator: "\n")
    }

    // MARK: Summary and data check

    func summary(_ a: Args) throws -> String {
        let url = try fileURL(a)
        let e = try load(url)
        let ledger = Ledger(e)
        var out = ["\(e.name) — year ended \(e.periodEnd.isEmpty ? "(not set)" : e.periodEnd)", "File: \(url.path)"]
        let b = e.binder
        let details = [("Client no.", b.clientNumber), ("Engagement", b.engagement), ("Entity type", b.entityType), ("Tax ID", b.taxID),
                       ("Firm", b.firm), ("Prepared by", b.preparedBy), ("Reviewed by", b.reviewedBy)].filter { !$0.1.isEmpty }
        if !details.isEmpty { out.append("Binder details: " + details.map { "\($0.0) \($0.1)" }.joined(separator: " · ")) }
        out.append("Grouping list: \(e.groupingListName.isEmpty ? "(unnamed)" : e.groupingListName), \(Text.plural(e.groupings.count, "grouping"))")
        if !e.rolledForwardFrom.isEmpty { out.append("Rolled forward from: \(e.rolledForwardFrom)") }
        if !e.priorYears.isEmpty { out.append("Prior years held: \(e.priorYears.map { e.priorLabel($0) }.joined(separator: ", "))") }
        out.append("")
        out.append("Trial balances (\(e.entities.count)):")
        out.append(Text.row(["id", "name", "activity", "source", "accounts", "total debits", "out of balance (book)", "net income (book)", "net income (tax)"]))
        for ent in e.entities {
            out.append(Text.row([ent.id, ent.name, ent.activityNumber, ent.source + (ent.editedAt.isEmpty ? "" : " (edited by hand)"),
                                 String(ent.balances.count), ent.balances.map(\.amount.debit).sum().plain,
                                 ledger.imbalance(.book, entity: ent.id).plain, ledger.netIncome(.book, entity: ent.id).plain,
                                 ledger.netIncome(.tax, entity: ent.id).plain]))
        }
        if e.entities.isEmpty { out.append("(none yet: import one with tb_import_trial_balance)") }
        out.append("")
        let kinds = JEType.allCases.map { type in "\(type.prefix) \(e.journalEntries.filter { $0.type == type }.count)" }.joined(separator: ", ")
        let waiting = e.journalEntries.filter(\.pending).count
        out.append("Journal entries: \(e.journalEntries.count) (\(kinds))" + (waiting > 0 ? "; \(waiting) waiting for amounts" : ""))
        out.append("Eliminations net to \(ledger.eliminationsTotal().plain)")
        out.append("Consolidated: out of balance \(ledger.consolidatedTotal(.book).plain) · net income (book) \(ledger.consolidatedNetIncome(.book).plain) · net income (tax) \(ledger.consolidatedNetIncome(.tax).plain)")
        out.append("Chart of accounts: \(Text.plural(e.accounts.count, "account")), \(e.ungroupedAccounts.count) ungrouped")
        let found = dataCheck(url, e)
        out.append("Data check: " + (found.problems.isEmpty ? "clean" : Text.plural(found.problems.count, "problem"))
                   + (found.toDo.isEmpty ? "" : ", \(Text.plural(found.toDo.count, "thing")) to do") + " (tb_check lists them)")
        let openNotes = e.notes.filter { !$0.cleared }.count
        out.append("Notes: \(openNotes) open, \(e.notes.count - openNotes) cleared" + (openNotes > 0 ? " (tb_notes lists them)" : ""))
        out.append("Workpaper sign-offs: \(e.signOffs.count) · change log: \(Text.plural(e.auditLog.count, "line"))")
        return out.joined(separator: "\n")
    }

    /// What is wrong with a file, and what is merely unfinished.
    func dataCheck(_ url: URL, _ e: Engagement) -> (problems: [String], toDo: [String]) {
        var problems = e.issues()
        var toDo: [String] = []
        let folder = url.deletingLastPathComponent().standardizedFileURL
        if let broken = e.auditLogBreak {
            problems.append("Change log: line \(broken + 1) doesn't follow from the line before it — the log was changed outside TB Tool.")
        }
        let links = LinkFinder.withCandidates(e.brokenLinks(folder: folder), folder: folder)
        for l in links {
            problems.append("\(l.entryNumber): the referenced file “\(l.reference.path)” can't be found"
                            + (l.candidates.isEmpty ? "." : l.candidates.count == 1 ? "; a file of that name is at “\(l.candidates[0])” (tb_edit_references can relink it)."
                                : "; files of that name are at \(l.candidates.prefix(4).map { "“\($0)”" }.joined(separator: ", "))."))
        }
        let ungrouped = e.ungroupedAccounts
        if !ungrouped.isEmpty {
            toDo.append("\(ungrouped.count) account\(ungrouped.count == 1 ? " isn't" : "s aren't") grouped: \(ungrouped.prefix(8).map(\.display).joined(separator: ", "))\(ungrouped.count > 8 ? ", …" : "")")
        }
        let waiting = e.journalEntries.filter(\.pending)
        if !waiting.isEmpty { toDo.append("\(Text.plural(waiting.count, "journal entry", "journal entries")) waiting for amounts: \(waiting.map(\.number).joined(separator: ", "))") }
        let noActivity = e.entities.filter { $0.activityNumber.stripped.isEmpty }
        if !noActivity.isEmpty { toDo.append("\(Text.plural(noActivity.count, "trial balance")) with no activity number: \(noActivity.map(\.name).joined(separator: ", "))") }
        if BinderScanner.isLikelyBinder(folder) {
            let tree = BinderScanner.scan(folder)
            if !tree.unfiled.isEmpty { toDo.append("Binder: \(Text.plural(tree.unfiled.count, "loose file")) beside the trial balance: \(tree.unfiled.prefix(5).map(\.name).joined(separator: ", "))\(tree.unfiled.count > 5 ? ", …" : "")") }
            if !tree.unindexed.isEmpty { toDo.append("Binder: \(Text.plural(tree.unindexed.count, "item")) with no index: \(tree.unindexed.prefix(5).map(\.path).joined(separator: ", "))\(tree.unindexed.count > 5 ? ", …" : "")") }
            for d in tree.duplicateIndexes { problems.append("Binder: index \(d.index) is used by \(d.items.count) items: \(d.items.map(\.path).joined(separator: "; "))") }
        }
        let states = signOffStates(e, folder: folder)
        let changed = Set(states.filter { $0.state == .changed }.map(\.signOff.path)).sorted()
        let missing = Set(states.filter { $0.state == .missing }.map(\.signOff.path)).sorted()
        if !changed.isEmpty { problems.append("Binder: \(Text.plural(changed.count, "workpaper")) changed since sign-off: \(changed.prefix(6).joined(separator: "; "))\(changed.count > 6 ? "; …" : "")") }
        if !missing.isEmpty { problems.append("Binder: \(Text.plural(missing.count, "signed-off workpaper")) can't be found: \(missing.prefix(6).joined(separator: "; "))\(missing.count > 6 ? "; …" : "")") }
        return (problems, toDo)
    }

    func check(_ a: Args) throws -> String {
        let url = try fileURL(a)
        let e = try load(url)
        let found = dataCheck(url, e)
        var out: [String] = []
        if found.problems.isEmpty {
            out.append("Clean: no problems found.")
        } else {
            out.append("\(Text.plural(found.problems.count, "problem")):")
            out += found.problems.map { "- " + $0 }
        }
        if !found.toDo.isEmpty {
            out.append("")
            out.append("Still to do:")
            out += found.toDo.map { "- " + $0 }
        }
        let openNotes = e.notes.filter { !$0.cleared }
        if !openNotes.isEmpty {
            out.append("")
            out.append("\(Text.plural(openNotes.count, "open note")) (tb_notes shows them in full):")
            out += openNotes.prefix(20).map { "- [\($0.id.prefix(8))] \($0.label.isEmpty ? e.label(for: $0.target) : $0.label): \($0.excerpt)" }
            if openNotes.count > 20 { out.append("- … and \(openNotes.count - 20) more") }
        }
        return out.joined(separator: "\n")
    }

    enum SignOffState { case signed, changed, missing }

    /// Each sign-off against the file as it is now: the fingerprint taken when it was signed
    /// either still matches, or doesn't, or the file is gone.
    func signOffStates(_ e: Engagement, folder: URL) -> [(signOff: SignOff, state: SignOffState)] {
        var hashes: [String: String?] = [:]
        return e.signOffs.map { s in
            let hash: String?
            if let known = hashes[s.path] {
                hash = known
            } else {
                hash = FileFingerprint.sha256(of: folder.appendingPathComponent(s.path))
                hashes[s.path] = hash
            }
            guard let hash else { return (s, .missing) }
            return (s, !s.fileHash.isEmpty && hash != s.fileHash ? .changed : .signed)
        }
    }

    // MARK: Chart and groupings

    func accounts(_ a: Args) throws -> String {
        let url = try fileURL(a)
        let e = try load(url)
        let ledger = Ledger(e)
        var list = a.text("search").map { e.searchAccounts($0, limit: Int.max) } ?? e.sortedAccounts
        if a.bool("ungrouped") { list = list.filter { e.grouping($0.grouping) == nil } }
        if let text = a.text("grouping") {
            let g = try grouping(text, in: e)
            let inside = Set([g.id] + e.subgroups(of: g.id).map(\.id))
            list = list.filter { $0.grouping.map(inside.contains) ?? false }
        }
        if let text = a.text("trial_balance") {
            let active = ledger.activeAccounts(in: try entity(text, in: e).id)
            list = list.filter { active.contains($0.id) }
        }
        let window = Text.page(list, limit: a.int("limit", default: 400), offset: a.int("offset", default: 0), noun: "accounts")
        var out = ["\(Text.plural(list.count, "account")) (of \(e.accounts.count) in the chart; \(e.ungroupedAccounts.count) ungrouped). Consolidated book balance: debits positive."]
        out.append(Text.row(["id", "number", "name", "type", "grouping id", "grouping", "consolidated book"]))
        for acct in window.items {
            let g = e.grouping(acct.grouping)
            out.append(Text.row([acct.id, acct.number, acct.name, acct.type.rawValue, g?.id ?? "", g == nil ? "(ungrouped)" : e.groupingLabel(g!.id),
                                 ledger.consolidated(.book, account: acct.id).plain]))
        }
        if !window.note.isEmpty { out.append(window.note) }
        return out.joined(separator: "\n")
    }

    func groupings(_ a: Args) throws -> String {
        let url = try fileURL(a)
        let e = try load(url)
        var counts: [String: Int] = [:]
        for acct in e.accounts { if let g = acct.grouping { counts[g, default: 0] += 1 } }
        let terms = (a.text("search") ?? "").lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        var out = ["Grouping list: \(e.groupingListName.isEmpty ? "(unnamed)" : e.groupingListName) — \(Text.plural(e.groupings.count, "grouping")) in \(Text.plural(e.groupingSections.count, "section")). A subgroup with no code reports under its grouping's code and takes its grouping's account type."]
        out.append(Text.row(["id", "code", "name", "section", "account type", "subgroup of", "accounts"]))
        var shown = 0
        for (g, depth) in e.groupingOutline {
            let hay = "\(g.id) \(g.code) \(g.name) \(g.section)".lowercased()
            guard terms.allSatisfy({ hay.contains($0) }) else { continue }
            shown += 1
            out.append(Text.row([g.id, g.code, (depth > 0 ? "  " : "") + g.name, g.section, e.groupingType(g.id)?.rawValue ?? "any", g.parent ?? "", String(counts[g.id] ?? 0)]))
        }
        if shown == 0 { out.append("(no grouping matches)") }
        for (code, sharing) in e.sharedGroupingCodes {
            out.append("Note: code \(code) is used by \(sharing.count) groupings (\(sharing.map(\.id).joined(separator: ", "))). tb_combine_shared_codes puts them under one grouping.")
        }
        return out.joined(separator: "\n")
    }

    // MARK: Balances

    func trialBalance(_ a: Args) throws -> String {
        let url = try fileURL(a)
        let e = try load(url)
        let reports = Reports(e)
        let prior = a.int("prior_years", default: 0)
        let hideZero = a.bool("hide_zero", default: true)
        let basis = a.text("basis")
        let byGrouping = a.bool("by_grouping")
        var table: ReportTable
        if let which = a.text("trial_balance"), which.lowercased() != "consolidated", which.lowercased() != "consolidation" {
            let ent = try entity(which, in: e)
            let priorBasis: Basis = basis == "tax" ? .tax : .book
            table = byGrouping ? reports.entityByGrouping(entityID: ent.id, hideZero: hideZero, prior: prior, priorBasis: priorBasis)
                               : reports.entityTrialBalance(entityID: ent.id, hideZero: hideZero, prior: prior, priorBasis: priorBasis)
            if let basis, let column = ["unadjusted": 0, "adjusted": 2, "book": 4, "tax": 6][basis] {
                // Keep the one column asked for, and the prior years that follow the seven.
                let texts = byGrouping ? 2 : 3
                let keep = Array(0..<texts) + [texts + column] + Array((texts + EntityColumn.allCases.count)..<table.columns.count)
                table = MCPServer.keeping(keep, of: table, hideZero: hideZero)
            }
        } else {
            guard !byGrouping else { throw TBError("by_grouping is for one trial balance. For the consolidation by grouping, use tb_grouping_report.") }
            switch basis ?? "book" {
            case "tax": table = reports.consolidating(basis: .tax, hideZero: hideZero, prior: prior)
            case "unadjusted": table = MCPServer.combined(.unadjusted, e, hideZero: hideZero)
            case "adjusted": table = MCPServer.combined(.adjusted, e, hideZero: hideZero)
            default: table = reports.consolidating(basis: .book, hideZero: hideZero, prior: prior)
            }
        }
        if let search = a.text("search") { table = table.filtered(search) }
        return Text.table(table, limit: a.int("limit", default: 400), offset: a.int("offset", default: 0))
    }

    /// A report cut down to some of its columns. Account rows left with nothing but zeros go, when zeros are hidden.
    static func keeping(_ columns: [Int], of table: ReportTable, hideZero: Bool) -> ReportTable {
        var t = table
        t.columns = columns.map { table.columns[$0] }
        t.rows = table.rows.compactMap { row in
            var r = row
            r.cells = columns.map { $0 < row.cells.count ? row.cells[$0] : .empty }
            if hideZero, row.style == .normal, row.accountID != nil {
                let amounts = r.cells.compactMap { cell -> Money? in if case .money(let m) = cell { return m }; return nil }
                if !amounts.isEmpty, amounts.allSatisfy(\.isZero) { return nil }
            }
            return r
        }
        return t
    }

    /// The trial balances side by side with their sum, on a basis that comes before the
    /// eliminations (unadjusted or adjusted).
    static func combined(_ column: EntityColumn, _ e: Engagement, hideZero: Bool) -> ReportTable {
        let ledger = Ledger(e)
        var t = ReportTable(title: "Combined Trial Balance — \(column.title)", subtitle: e.periodEnd.isEmpty ? e.name : "\(e.name) — as of \(e.periodEnd)",
                            sheetName: "Combined", columns: [.text("Account", 76), .text("Name", 260), .text("Grp", 60)] + e.entities.map { .money($0.name) } + [.money("Combined")])
        var total = [Money](repeating: .zero, count: e.entities.count + 1)
        var income = total
        for acct in e.sortedAccounts where ledger.activeAccounts.contains(acct.id) {
            var v = e.entities.map { ledger.value(column, entity: $0.id, account: acct.id) }
            v.append(v.sum())
            for i in v.indices {
                total[i] += v[i]
                if acct.type.isIncomeStatement { income[i] -= v[i] }
            }
            if hideZero && v.allSatisfy(\.isZero) { continue }
            var row = ReportRow(id: "a:\(acct.id)", cells: [.text(acct.number), .text(acct.name), .text(e.groupingCode(acct.grouping))] + v.map { .money($0) })
            row.accountID = acct.id
            row.accountType = acct.type
            t.rows.append(row)
        }
        var totalRow = ReportRow(id: "total", cells: [.empty, .text("Total (zero when in balance)"), .empty] + total.map { .money($0) })
        totalRow.style = .total
        var incomeRow = ReportRow(id: "income", cells: [.empty, .text("Net income (loss)"), .empty] + income.map { .money($0) })
        incomeRow.style = .subtotal
        t.rows += [totalRow, incomeRow]
        return t
    }

    func groupingReport(_ a: Args) throws -> String {
        let url = try fileURL(a)
        let e = try load(url)
        let reports = Reports(e)
        let basis: Basis = a.text("basis") == "book" ? .book : .tax
        let prior = a.int("prior_years", default: 0)
        let hideZero = a.bool("hide_zero", default: true)
        let table: ReportTable
        if let text = a.text("grouping") {
            table = reports.groupingAccounts(groupingID: try grouping(text, in: e).id, basis: basis, prior: prior, hideZero: hideZero)
        } else {
            table = reports.groupingSummary(basis: basis, detail: a.bool("detail"), prior: prior, hideZero: hideZero)
        }
        return Text.table(table, limit: a.int("limit", default: 400), offset: a.int("offset", default: 0))
    }

    func accountActivity(_ a: Args) throws -> String {
        let url = try fileURL(a)
        let e = try load(url)
        let acct = try account(a.string("account"), in: e)
        let ent = try a.text("trial_balance").map { try entity($0, in: e) }
        return Text.table(Reports(e).accountActivity(accountID: acct.id, entityID: ent?.id), limit: 2000, offset: 0)
    }

    // MARK: Journal entries

    func journalEntries(_ a: Args) throws -> String {
        let url = try fileURL(a)
        let e = try load(url)
        let folder = url.deletingLastPathComponent()
        var list = Reports(e).sortedEntries()
        let single = try a.text("entry").map { try entry($0, in: e) }
        if let single { list = [single] }
        if let kind = a.text("kind").flatMap(JEType.init(rawValue:)) { list = list.filter { $0.type == kind } }
        if let text = a.text("trial_balance") {
            let id = try entity(text, in: e).id
            list = list.filter { $0.lines.contains { $0.entity == id } }
        }
        let terms = (a.text("search") ?? "").lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        if !terms.isEmpty {
            list = list.filter { je in
                let hay = ([je.number, je.description] + je.lines.flatMap { [$0.memo, $0.account, e.account($0.account)?.name ?? ""] } + je.references.flatMap { [$0.path, $0.note] })
                    .joined(separator: " ").lowercased()
                return terms.allSatisfy { hay.contains($0) }
            }
        }
        guard !list.isEmpty else { return e.journalEntries.isEmpty ? "This file has no journal entries." : "No journal entry matches." }
        let window = Text.page(list, limit: a.int("limit", default: 100), offset: a.int("offset", default: 0), noun: "entries")
        let showLines = a.bool("lines", default: true)
        var out = ["\(Text.plural(list.count, "journal entry", "journal entries")). Each: number, kind, date, trial balances, description, total debits, next year"
                   + (showLines ? "; then its lines (trial balance, account, debit, credit, memo) and references." : ".")]
        for je in window.items {
            out.append(MCPServer.describe(je, in: e, folder: folder, lines: showLines, full: single != nil))
        }
        if !window.note.isEmpty { out.append(window.note) }
        return out.joined(separator: "\n")
    }

    /// One journal entry as text: a heading line, then (indented) its lines and its references.
    static func describe(_ je: JournalEntry, in e: Engagement, folder: URL?, lines: Bool = true, full: Bool = false) -> String {
        let names = je.entityIDs.map { e.entity($0)?.name ?? $0 }.joined(separator: ", ")
        var out = [Text.row([je.number, je.type.rawValue, je.date, names, je.description.isEmpty ? "(no description)" : je.description,
                             je.pending ? "needs amounts" : je.totalDebits.plain,
                             "next year: " + (je.rollForward == .none ? "not rolled forward" : je.rollForward.short.lowercased())])]
        if full { out.append("  id \(je.id) · made \(je.createdAt) · last changed \(je.modifiedAt)") }
        guard lines else { return out[0] }
        for l in je.lines {
            let acct = e.account(l.account)
            out.append("  " + Text.row([e.entity(l.entity)?.name ?? l.entity, acct?.display ?? l.account,
                                        l.amount.cents > 0 ? l.amount.debit.plain : "", l.amount.cents < 0 ? l.amount.credit.plain : "", l.memo]))
        }
        for r in je.references {
            let there = folder == nil || FileManager.default.fileExists(atPath: r.url(engagementFolder: folder).path)
            out.append("  ref: \(r.path)" + (r.location.isEmpty ? "" : " [\(r.location)]") + (r.note.isEmpty ? "" : " — \(r.note)") + (there ? "" : " (FILE NOT FOUND)"))
        }
        return out.joined(separator: "\n")
    }

    // MARK: The paper trail

    func changeLog(_ a: Args) throws -> String {
        let url = try fileURL(a)
        let e = try load(url)
        let terms = (a.text("search") ?? "").lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        var lines = Array(e.auditLog.enumerated())
        if !terms.isEmpty {
            lines = lines.filter { _, entry in
                let hay = ([entry.action, entry.actor.name] + entry.details).joined(separator: " ").lowercased()
                return terms.allSatisfy { hay.contains($0) }
            }
        }
        let last = a.int("last", default: 20)
        let shown = lines.suffix(last)
        var out = ["Change log: \(Text.plural(e.auditLog.count, "line"))" + (shown.count < e.auditLog.count ? ", showing \(terms.isEmpty ? "the last " : "")\(shown.count)" : "") + ". Times are UTC."]
        for (i, entry) in shown {
            out.append("\(i + 1). \(entry.at)  \(entry.action) — \(entry.actor.display)" + (entry.actor.computer.isEmpty ? "" : ", \(entry.actor.computer)"))
            out += entry.details.map { "     " + $0 }
        }
        if let broken = e.auditLogBreak {
            out.append("WARNING: line \(broken + 1) doesn't follow from the line before it: the log was changed outside TB Tool.")
        } else {
            out.append(e.auditLog.isEmpty ? "The log is empty." : "The log is unbroken.")
        }
        return out.joined(separator: "\n")
    }

    func signOffs(_ a: Args) throws -> String {
        let url = try fileURL(a)
        let e = try load(url)
        guard !e.signOffs.isEmpty else { return "No workpaper is signed off in this file." }
        let states = signOffStates(e, folder: url.deletingLastPathComponent())
        var paths: [String] = []
        for s in e.signOffs where !paths.contains(s.path) { paths.append(s.path) }
        var out = ["\(Text.plural(paths.count, "workpaper")) signed off. Times are UTC.",
                   Text.row(["path", "prepared", "reviewed", "second reviewed"])]
        for path in paths {
            var cells = [path]
            for level in SignOffLevel.allCases {
                if let found = states.first(where: { $0.signOff.path == path && $0.signOff.level == level }) {
                    let flag = found.state == .changed ? " (CHANGED SINCE)" : found.state == .missing ? " (FILE MISSING)" : ""
                    cells.append("\(found.signOff.actor.display), \(found.signOff.at)\(flag)")
                } else {
                    cells.append("")
                }
            }
            out.append(Text.row(cells))
        }
        return out.joined(separator: "\n")
    }

    // MARK: The binder

    func binderTree(_ a: Args) throws -> String {
        let url = try fileURL(a)
        let e = try load(url)
        let tree = try binder(of: url)
        let states = signOffStates(e, folder: tree.root)
        let shared = Set(tree.duplicateIndexes.flatMap { $0.items.map(\.path) })
        let loose = Set(tree.unfiled.map(\.path)), bare = Set(tree.unindexed.map(\.path))
        let troubled = Set(states.filter { $0.state != .signed }.map(\.signOff.path))

        var out = ["Binder: \(tree.root.path) — \(Text.plural(tree.folders.count, "folder")), \(Text.plural(tree.files.count, "file")), \(Text.plural(tree.files.filter(\.isPlaceholder).count, "placeholder"))"]
        var alerts: [String] = []
        if !loose.isEmpty { alerts.append("\(Text.plural(loose.count, "file")) loose beside the trial balance") }
        if !bare.isEmpty { alerts.append("\(Text.plural(bare.count, "item")) with no index") }
        if !tree.duplicateIndexes.isEmpty { alerts.append("index used twice: \(tree.duplicateIndexes.map(\.index).joined(separator: ", "))") }
        let changed = Set(states.filter { $0.state == .changed }.map(\.signOff.path)).count
        let missing = Set(states.filter { $0.state == .missing }.map(\.signOff.path))
        if changed > 0 { alerts.append("\(Text.plural(changed, "workpaper")) changed since sign-off") }
        if !missing.isEmpty { alerts.append("signed-off but not found: \(missing.sorted().joined(separator: "; "))") }
        out.append("Alerts: " + (alerts.isEmpty ? "none" : alerts.joined(separator: " · ")))
        if tree.isEmpty {
            out.append("The binder has no folders or files yet. tb_binder_make_standard_folders lays the standard folders out.")
            return out.joined(separator: "\n")
        }

        var items = tree.all
        if let text = a.text("folder") {
            let root = try folderPath(text, in: tree)
            items = items.filter { $0.path == root || $0.path.hasPrefix(root + "/") }
        }
        let terms = (a.text("search") ?? "").lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        if !terms.isEmpty { items = items.filter { item in terms.allSatisfy { item.path.lowercased().contains($0) } } }
        if a.bool("needs_attention") { items = items.filter { loose.contains($0.path) || bare.contains($0.path) || shared.contains($0.path) || troubled.contains($0.path) } }

        let window = Text.page(items, limit: a.int("limit", default: 500), offset: a.int("offset", default: 0), noun: "items")
        out.append(Text.row(["path", "index", "kind", "sign-offs", "flags"]))
        for item in window.items {
            var marks: [String] = []
            for level in SignOffLevel.allCases {
                if let found = states.first(where: { $0.signOff.path == item.path && $0.signOff.level == level }) {
                    marks.append(level.short + (found.state == .changed ? "*" : ""))
                }
            }
            var flags: [String] = []
            if loose.contains(item.path) { flags.append("not filed") } else if bare.contains(item.path) { flags.append("no index") }
            if shared.contains(item.path) { flags.append("index used twice") }
            if !item.tags.isEmpty { flags.append("tags: \(item.tags.joined(separator: ", "))") }
            out.append(Text.row([item.path + (item.isFolder ? "/" : ""), item.index?.text ?? "", item.isFolder ? "folder" : (item.isPlaceholder ? "placeholder" : "file"),
                                 marks.joined(separator: " "), flags.joined(separator: "; ")]))
        }
        if window.items.isEmpty { out.append("(nothing matches)") }
        if !window.note.isEmpty { out.append(window.note) }
        return out.joined(separator: "\n")
    }

    // MARK: Reading documents

    func readSpreadsheet(_ a: Args) throws -> String {
        let file = try a.text("file").map { _ in try fileURL(a) }
        let url = try readable(a.string("path"), beside: file, "the spreadsheet")
        let sheets = try SourceReader.read(url: url)
        var wanted = sheets
        if let name = a.text("sheet") {
            wanted = sheets.filter { $0.name.caseInsensitiveCompare(name) == .orderedSame }
            guard !wanted.isEmpty else {
                throw TBError("\(url.lastPathComponent) has no tab named “\(name)”. Its tabs: \(sheets.map(\.name).joined(separator: ", ")).")
            }
        }
        let first = a.int("first_row", default: 1)
        let maxRows = a.int("max_rows", default: wanted.count == 1 ? 300 : 60)
        let maxColumns = a.int("max_columns", default: 40)
        var out = ["\(url.lastPathComponent): \(Text.plural(sheets.count, "tab")) (\(sheets.map { "“\($0.name)” \($0.rows.count)×\($0.columnCount)" }.joined(separator: ", "))). Rows below are: row number, then the cells, tab-separated; blank rows are left out."]
        for sheet in wanted {
            out.append("")
            out.append("## \(sheet.name) — \(Text.plural(sheet.rows.count, "row")) × \(Text.plural(sheet.columnCount, "column"))")
            var shown = 0
            var index = first - 1
            var widthCut = false
            while index < sheet.rows.count, shown < maxRows {
                var cells = sheet.rows[index].map(\.stripped)
                while cells.last?.isEmpty == true { cells.removeLast() }
                if cells.count > maxColumns {
                    cells = Array(cells.prefix(maxColumns))
                    widthCut = true
                }
                if !cells.isEmpty {
                    out.append(Text.row([String(index + 1)] + cells))
                    shown += 1
                }
                index += 1
            }
            let left = sheet.rows[min(index, sheet.rows.count)...].contains { $0.contains { !$0.stripped.isEmpty } }
            if left { out.append("[Cut after row \(index) of \(sheet.rows.count). Call again with sheet “\(sheet.name)” and first_row \(index + 1) for more.]") }
            if widthCut { out.append("[Rows were cut at \(maxColumns) columns; raise max_columns to see more.]") }
            if shown == 0 && !left { out.append("(empty)") }
        }
        return out.joined(separator: "\n")
    }

    func readPDF(_ a: Args) throws -> String {
        let file = try a.text("file").map { _ in try fileURL(a) }
        let url = try readable(a.string("path"), beside: file, "the PDF")
        let first = a.int("first_page", default: 1)
        let pdf = try PDFText.read(url, first: first, last: a.int("last_page") ?? first + 9, maxChars: a.int("max_chars", default: 40_000))
        var out = ["\(url.lastPathComponent): \(Text.plural(pdf.pageCount, "page"))."]
        for (number, text) in pdf.pages {
            out.append("")
            out.append("## Page \(number)")
            out.append(text.isEmpty ? "(no text on this page: it may be a scanned image)" : text)
        }
        if let note = pdf.note { out.append("\n[\(note)]") }
        return out.joined(separator: "\n")
    }

    // MARK: Import preview

    struct ImportSource {
        var name: String
        var sheets: [RawSheet]
    }

    /// The cells a trial balance is to be read from: a file, or text handed over in the call.
    func importSource(_ a: Args, beside file: URL) throws -> ImportSource {
        if let text = a.raw("text"), !text.stripped.isEmpty {
            guard a.text("source") == nil else { throw TBError("Give “source” (a file) or “text” (the cells), not both.") }
            guard text.contains(where: \.isNumber) else { throw TBError("“text” has no figures in it. Give the cells as rows of account and amount, comma- or tab-separated.") }
            return ImportSource(name: a.text("source_name") ?? "Pasted cells", sheets: [RawSheet(name: "Pasted", rows: SourceReader.parseDelimited(text))])
        }
        guard let source = a.text("source") else { throw TBError("Give “source” (the file to import) or “text” (the cells themselves).") }
        let url = try readable(source, beside: file, "the source file")
        return ImportSource(name: url.lastPathComponent, sheets: try SourceReader.read(url: url))
    }

    /// The tab and layout a source is read with, exactly as an import would choose them.
    func reading(_ source: ImportSource, sheet: String?, keepNamesWhole: Bool, in e: Engagement) throws -> (index: Int, mapping: ImportMapping, preview: ImportPreview) {
        var indices = Array(source.sheets.indices)
        if let sheet {
            indices = indices.filter { source.sheets[$0].name.caseInsensitiveCompare(sheet) == .orderedSame }
            guard !indices.isEmpty else {
                throw TBError("\(source.name) has no sheet named “\(sheet)”. Sheets: \(source.sheets.map(\.name).joined(separator: ", ")).")
            }
        }
        var (index, mapping) = TBImporter.bestGuess(sheets: source.sheets, among: indices, profiles: options.importProfiles(), knownTypes: e.accountTypes)
        if keepNamesWhole { mapping.splitNumbers = false }
        return (index, mapping, TBImporter.evaluate(source.sheets[index], mapping, sourceName: source.name, knownTypes: e.accountTypes))
    }

    static func columnLetter(_ i: Int) -> String {
        var n = i + 1, s = ""
        while n > 0 {
            s = String(UnicodeScalar(UInt8(65 + (n - 1) % 26))) + s
            n = (n - 1) / 26
        }
        return s
    }

    /// How a source was read, in the words tbcli uses.
    static func readingNotes(_ source: ImportSource, _ index: Int, _ m: ImportMapping, _ p: ImportPreview) -> [String] {
        let columns = m.roles.enumerated().filter { $0.element != .ignore }.map { "\(columnLetter($0.offset))=\($0.element.label)" }.joined(separator: ", ")
        return [
            "read: sheet “\(source.sheets[index].name)”, header \(m.headerRow.map { "row \($0 + 1)" } ?? "none"), \(columns.isEmpty ? "no columns recognised" : columns)"
                + (m.usesBalance ? ", \(m.sign.label.lowercased())" : "") + (m.fromSavedLayout ? " (saved layout)" : "") + (m.splitNumbers ? "" : ", names kept whole"),
            "skipped: \(p.count(.total)) total lines, \(p.count(.heading)) headings, \(p.count(.noAccount)) unlabeled amounts",
        ]
    }

    func importPreview(_ a: Args) throws -> String {
        let url = try fileURL(a)
        let e = try load(url)
        let source = try importSource(a, beside: url)
        let read = try reading(source, sheet: a.text("sheet"), keepNamesWhole: a.bool("keep_names_whole"), in: e)
        let p = read.preview, tb = read.preview.tb
        var out = ["\(source.name): \(source.sheets.count == 1 ? "one sheet" : "\(source.sheets.count) sheets (\(source.sheets.map { "“\($0.name)” \($0.rows.count) rows" }.joined(separator: ", ")))")"]
        out += MCPServer.readingNotes(source, read.index, read.mapping, p)
        out.append("\(tb.accountCount) accounts\(tb.rows.count != tb.accountCount ? " from \(tb.rows.count) rows" : ""): debits \(tb.totalDebits.plain), credits \(tb.totalCredits.plain)"
                   + (tb.total.isZero ? " — in balance" : " — OUT OF BALANCE by \(tb.total.plain)"))
        var stops = p.problems
        stops += p.rows.filter { $0.kind == .badAmount }.prefix(5).map { "row \($0.index + 1): \($0.note)" }
        if tb.rows.isEmpty && stops.isEmpty { stops.append("no account rows found") }
        if stops.isEmpty {
            out.append("It can be imported as read. Suggested trial balance name: “\(TBImporter.suggestedEntityName(fileName: source.name))”.")
        } else {
            out.append("It CAN'T be imported as read:")
            out += stops.map { "- " + $0 }
            out.append("Read the file with tb_read_spreadsheet, and either choose another sheet or hand the account and amount columns over as “text”.")
        }
        out += tb.warnings.map { "warning: \($0)" }
        if let text = a.text("trial_balance") {
            let ent = try entity(text, in: e)
            let met = e.appendPreview(tb, into: ent.id)
            out.append("Against “\(ent.name)” (\(ent.balances.count) balances now): \(met.new) of the source's accounts are new to it, \(met.already) it already has. mode “replace” swaps its balances for the source's; “add” adds the amounts together; “add_replace” takes the source's amount for accounts both have.")
        }
        let conflicts = e.accountNameConflicts(in: tb)
        if !conflicts.isEmpty {
            out.append("")
            out.append("\(Text.plural(conflicts.count, "account")) named differently here than in the chart (the chart's name is kept unless the import says otherwise):")
            out.append(Text.row(["account", "chart name", "source name", "amount", "used by"]))
            out += conflicts.prefix(40).map { Text.row([$0.number, $0.chartName, $0.fileName, $0.amount.plain, $0.usedBy.joined(separator: ", ")]) }
            if conflicts.count > 40 { out.append("[…and \(conflicts.count - 40) more]") }
        }
        let rows = p.rows.filter { $0.kind == .account && $0.included }
        if !rows.isEmpty {
            let fresh = rows.filter { e.account($0.number.isEmpty ? $0.name : $0.number) == nil }.count
            let window = Text.page(rows, limit: a.int("limit", default: 40), offset: 0, noun: "account rows")
            out.append("")
            out.append("Account rows as read (\(fresh) not yet in the chart):")
            out.append(Text.row(["row", "number", "name", "amount", "type"]))
            out += window.items.map { Text.row([String($0.index + 1), $0.number, $0.name, $0.amount.plain, ($0.type ?? AccountType.infer(number: $0.number, name: $0.name)).rawValue]) }
            if !window.note.isEmpty { out.append(window.note) }
        }
        return out.joined(separator: "\n")
    }
}
