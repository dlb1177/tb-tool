import Foundation
import TBCore

// Journal entries: posting, editing, ordering, and their references to binder files.

extension MCPServer {

    static let kindNames = JEType.allCases.map(\.rawValue)
    static let treatmentNames = RollForward.allCases.map(\.rawValue)
    static let treatmentHelp = "none: not rolled forward. amounts: carried into next year as it is. blank: carried without amounts, to be completed next year. reversal: carried with every debit and credit swapped, dated the first day of next year."

    static var lineSchema: [String: Any] {
        Schema.object([
            req("account", Schema.string("The account: number, name, or a fragment only one account has.")),
            opt("trial_balance", Schema.string("The trial balance this line posts to (name or id). Needed on each line of an eliminating entry, and of a reclassifying entry that spans trial balances; otherwise the entry's trial_balance is used.")),
            opt("debit", Schema.amount("The amount as a debit.")),
            opt("credit", Schema.amount("The amount as a credit.")),
            opt("amount", Schema.amount("In place of debit or credit: the signed amount, a debit positive and a credit negative.")),
            opt("memo", Schema.string("A note on the line.")),
        ])
    }

    static var referenceSchema: [String: Any] {
        Schema.object([
            req("path", Schema.string("The workpaper: its path inside the binder, its index (like “2000.02”), or an absolute path for a file kept elsewhere. Either way it is recorded relative to the trial balance file's folder (“../2025/…” for a file beside the binder), so the link survives the client's folder being moved.")),
            opt("sheet", Schema.string("For an Excel workbook (required for one): the tab the entry refers to.")),
            opt("cells", Schema.string("For an Excel workbook: the cells on that tab, like “B4” or “B4:D10”.")),
            opt("note", Schema.string("What the workpaper shows.")),
        ])
    }

    var journalTools: [Tool] {
        [
            Tool("tb_post_entry", "Post a Journal Entry", .write,
                 "Posts a journal entry. Kinds: adjusting (AJE: corrects the books, flows into adjusted, book and tax), reclassifying (RJE: moves amounts between accounts or trial balances, flows into book and tax), tax-only (TJE: book-to-tax differences, flows into tax only), eliminating (EJE: removes balances between the trial balances, applies in consolidation only). The engine's posting rules decide: debits must equal credits, at least two lines, every account in the chart, a real date, a number not already used, and adjusting and tax-only entries post to a single trial balance. An entry that breaks a rule is not posted, and the answer says which rules, word for word.",
                 [Common.file,
                  req("type", Schema.string("The kind of entry.", oneOf: MCPServer.kindNames)),
                  req("lines", Schema.array("The entry's lines, in order. Each has an account and a debit or a credit.", of: MCPServer.lineSchema, min: 1)),
                  opt("description", Schema.string("What the entry is for.")),
                  opt("trial_balance", Schema.string("The trial balance the entry posts to (name or id), for lines that don't name one.")),
                  opt("date", Schema.string("YYYY-MM-DD. Default: the year end.")),
                  opt("number", Schema.string("The entry's number. Default: the next for its kind (AJE-4).")),
                  opt("references", Schema.array("The binder workpapers that support the entry.", of: MCPServer.referenceSchema, min: 0)),
                  opt("next_year", Schema.string("What the next roll forward does with it. Default none. " + MCPServer.treatmentHelp, oneOf: MCPServer.treatmentNames))]) { try $0.postEntry($1) },

            Tool("tb_update_entry", "Edit a Journal Entry", .write,
                 "Changes a posted journal entry: its lines, description, date, number, kind, or what happens to it next year. Only what is given changes; lines, when given, replace all of the entry's lines. The posting rules apply to the result, and a change that breaks one is refused. Giving lines with amounts completes an entry that was rolled forward without amounts. References are changed with tb_edit_references.",
                 [Common.file,
                  req("entry", Schema.string("The entry: its number (“AJE-3”) or id.")),
                  opt("lines", Schema.array("The entry's lines, replacing the ones it has.", of: MCPServer.lineSchema, min: 1)),
                  opt("description", Schema.string("What the entry is for.")),
                  opt("trial_balance", Schema.string("With lines: the trial balance for lines that don't name one. Default: the one the entry posts to now.")),
                  opt("date", Schema.string("YYYY-MM-DD.")),
                  opt("number", Schema.string("A new number.")),
                  opt("type", Schema.string("A new kind. Unless a number is given too, the entry takes the next number of that kind.", oneOf: MCPServer.kindNames)),
                  opt("next_year", Schema.string(MCPServer.treatmentHelp, oneOf: MCPServer.treatmentNames))]) { try $0.updateEntry($1) },

            Tool("tb_duplicate_entry", "Duplicate a Journal Entry", .write,
                 "Posts a copy of a journal entry under the next number of its kind, with the same lines, references and next-year treatment. Change the copy afterwards with tb_update_entry.",
                 [Common.file,
                  req("entry", Schema.string("The entry to copy: its number or id.")),
                  opt("description", Schema.string("A description for the copy. Default: the original's.")),
                  opt("date", Schema.string("A date for the copy, YYYY-MM-DD. Default: the original's."))]) { try $0.duplicateEntry($1) },

            Tool("tb_delete_entries", "Delete Journal Entries", .destructive,
                 "Deletes journal entries. The other entries keep their numbers (tb_reorder_entries renumbers). The backup in TB Backups has them as they were.",
                 [Common.file,
                  req("entries", Schema.strings("The entries: numbers or ids."))]) { try $0.deleteEntries($1) },

            Tool("tb_set_next_year", "Set What Entries Do Next Year", .write,
                 "Marks what the next roll forward does with journal entries: " + MCPServer.treatmentHelp,
                 [Common.file,
                  req("treatment", Schema.string("The treatment to set.", oneOf: MCPServer.treatmentNames)),
                  opt("entries", Schema.strings("The entries: numbers or ids.")),
                  opt("kind", Schema.string("In place of entries: every entry of this kind.", oneOf: MCPServer.kindNames)),
                  opt("all", Schema.bool("In place of entries: every entry in the file."))]) { try $0.setNextYear($1) },

            Tool("tb_reorder_entries", "Reorder and Renumber Journal Entries", .write,
                 "Moves journal entries to a new place among the entries of their kind. Entries are listed in number order, so a new order is a renumbering: the kind's numbers are handed out again in the new order. When the numbers are an unbroken run there is one way to do that. When they have gaps there is a choice, and numbering must say which: “same” keeps the numbers in use, “from_one” closes the gaps. Use it with position and a target next to the entry to renumber after deleting.",
                 [Common.file,
                  req("move", Schema.strings("The entries to move: numbers or ids. All must be of the target's kind.")),
                  req("target", Schema.string("The entry they are put beside: its number or id.")),
                  opt("position", Schema.string("before (default) or after the target.", oneOf: ["before", "after"])),
                  opt("numbering", Schema.string("Only needed when the numbers have gaps or aren't one series: same or from_one.", oneOf: ["same", "from_one"]))]) { try $0.reorderEntries($1) },

            Tool("tb_edit_references", "Add, Remove or Relink Entry References", .write,
                 "Changes which binder workpapers a journal entry refers to: adds references (to a file, or for an Excel workbook to a tab and cells of it), removes them, or points references whose file has moved at where it is now. The files themselves are never touched. tb_check lists references whose file can't be found, with where it may have gone.",
                 [Common.file,
                  opt("entry", Schema.string("The entry: its number or id. Needed to add; to remove, leaving it out removes the reference from every entry.")),
                  opt("add", Schema.array("References to add to the entry.", of: MCPServer.referenceSchema, min: 1)),
                  opt("remove", Schema.strings("References to remove, by the path they are recorded with (or the file's index or name).")),
                  opt("relink", Schema.array("References to point at another file, in every entry that has them.", of: Schema.object([
                      req("from", Schema.string("The path the reference is recorded with now (as tb_journal_entries or tb_check shows it).")),
                      req("to", Schema.string("Where the file is: its path inside the binder, its index, or an absolute path.")),
                  ]), min: 1))]) { try $0.editReferences($1) },
        ]
    }

    // MARK: Building an entry

    /// The lines of an entry as a tool gave them. A trial balance or account that can't be
    /// found is passed through as written, so that the engine's own posting rule is what
    /// refuses it; `hints` say what would have been found.
    func lines(_ list: [Args], defaultEntity: String?, in e: Engagement) throws -> (lines: [JELine], hints: [String]) {
        var out: [JELine] = []
        var hints: [String] = []
        var fallback = ""
        if let text = defaultEntity {
            if let ent = try? entity(text, in: e) {
                fallback = ent.id
            } else {
                fallback = text
                hints.append("No trial balance named “\(text)”. This file has: \(e.entities.map(\.name).joined(separator: ", ")).")
            }
        } else if e.entities.count == 1 {
            fallback = e.entities[0].id
        }
        for (i, line) in list.enumerated() {
            var entityID = fallback
            if let text = line.text("trial_balance") {
                if let ent = try? entity(text, in: e) {
                    entityID = ent.id
                } else {
                    entityID = text
                    hints.append("Line \(i + 1): no trial balance named “\(text)”. This file has: \(e.entities.map(\.name).joined(separator: ", ")).")
                }
            } else if fallback.isEmpty, !hints.contains(where: { $0.hasPrefix("Say which trial balance") }) {
                hints.append("Say which trial balance: give trial_balance for the entry, or on each line. This file has: \(e.entities.map(\.name).joined(separator: ", ")).")
            }
            let text = line.string("account")
            var accountID = text
            if let acct = e.account(text) ?? e.resolveAccount(text) {
                accountID = acct.id
            } else if !text.isEmpty {
                hints.append("Line \(i + 1): “\(text)” isn't one account in the chart." + MCPServer.accountHint(text, in: e) + " tb_add_account adds a new one.")
            }
            let amount = try MCPServer.signedAmount(line, "Line \(i + 1)") ?? .zero
            out.append(JELine(entity: entityID, account: accountID, amount: amount, memo: line.text("memo") ?? ""))
        }
        return (out, hints)
    }

    /// Posts through the engine. A refusal comes back with the engine's rules word for word,
    /// then anything that would help put it right.
    func post(_ je: JournalEntry, into e: inout Engagement, hints: [String], verb: String = "posted") throws {
        do {
            try e.post(je)
        } catch {
            var text = "\(je.number.isEmpty ? "The entry" : je.number) was not \(verb). The posting rules it breaks:\n" + error.localizedDescription
            if !hints.isEmpty { text += "\n\n" + hints.joined(separator: "\n") }
            throw TBError(text)
        }
    }

    /// A reference as a tool gave it, checked the way the app's entry window checks one.
    func reference(_ r: Args, file url: URL) throws -> FileReference {
        let home = MCPServer.home(of: url)
        let target = try readable(r.string("path"), beside: url, "the workpaper")
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: target.path, isDirectory: &isDirectory), isDirectory.boolValue {
            throw TBError("“\(r.string("path"))” is a folder. A reference is to a file.")
        }
        var ref = FileReference(file: target, engagementFolder: home)
        ref.note = r.text("note") ?? ""
        ref.sheet = r.text("sheet") ?? ""
        let cells = r.text("cells") ?? ""
        guard ref.isWorkbook else {
            if !ref.sheet.isEmpty || !cells.isEmpty { throw TBError("“\(ref.fileName)” isn't an Excel workbook, so it has no tab or cells to refer to. Leave sheet and cells out.") }
            return ref
        }
        let tabs = WorkbookTabs.names(of: target)
        if ref.sheet.isEmpty {
            throw TBError("Choose the tab of “\(ref.fileName)” this entry refers to." + (tabs.map { " Its tabs: \($0.joined(separator: ", "))." } ?? ""))
        }
        if let tabs {
            guard let real = tabs.first(where: { $0.caseInsensitiveCompare(ref.sheet) == .orderedSame }) else {
                throw TBError("“\(ref.fileName)” has no tab named “\(ref.sheet)”. Its tabs: \(tabs.joined(separator: ", ")).")
            }
            ref.sheet = real
        }
        guard let tidy = WorkbookTabs.cells(cells) else {
            throw TBError("“\(cells)” isn't a cell reference. Type cells like B4 or B4:D10, or leave them out.")
        }
        ref.cells = tidy
        return ref
    }

    static func show(_ r: FileReference) -> String {
        "“\(r.path)”" + (r.location.isEmpty ? "" : " [\(r.location)]")
    }

    func entryReport(_ headline: String, _ id: String, _ outcome: Outcome, file url: URL) -> String {
        var notes: [String] = []
        if let je = outcome.after.entry(id) { notes.append(MCPServer.describe(je, in: outcome.after, folder: MCPServer.home(of: url))) }
        return MCPServer.report(headline, outcome, notes: notes)
    }

    // MARK: Posting and editing

    func postEntry(_ a: Args) throws -> String {
        let url = try fileURL(a)
        let before = try load(url)
        guard let type = JEType(rawValue: a.string("type")) else { throw TBError("type must be one of \(MCPServer.kindNames.joined(separator: ", ")).") }
        let built = try lines(a.objects("lines"), defaultEntity: a.text("trial_balance"), in: before)
        var je = JournalEntry(number: a.text("number") ?? before.nextEntryNumber(for: type), type: type, date: a.text("date") ?? before.periodEnd,
                              description: a.text("description") ?? "", lines: built.lines)
        for r in a.objects("references") {
            let ref = try reference(r, file: url)
            if !je.references.contains(where: { $0.path == ref.path && $0.sheet == ref.sheet && $0.cells == ref.cells }) { je.references.append(ref) }
        }
        je.rollForward = a.text("next_year").flatMap(RollForward.init(rawValue:)) ?? .none
        var after = before
        try post(je, into: &after, hints: built.hints)
        let outcome = try commit(url, before: before, after: after, action: "Post \(je.number)")
        return entryReport("Posted \(je.number).", je.id, outcome, file: url)
    }

    func updateEntry(_ a: Args) throws -> String {
        let url = try fileURL(a)
        let before = try load(url)
        let was = try entry(a.string("entry"), in: before)
        var je = was
        var hints: [String] = []
        var said: [String] = []
        if let type = a.text("type").flatMap(JEType.init(rawValue:)), type != je.type {
            je.type = type
            if a.text("number") == nil {
                je.number = before.nextEntryNumber(for: type, excluding: je.id)
                said.append("\(was.number) is now \(je.number), the next \(type.label.lowercased()) number.")
            }
        }
        if let v = a.text("number") { je.number = v }
        if let v = a.text("date") { je.date = v }
        if let v = a.raw("description") { je.description = v.stripped }
        if let v = a.text("next_year").flatMap(RollForward.init(rawValue:)) { je.rollForward = v }
        let newLines = a.objects("lines")
        if !newLines.isEmpty {
            // Lines that don't say where they post go where the entry posts now.
            let fallback = a.text("trial_balance") ?? (was.entityIDs.count == 1 ? was.entityIDs[0] : nil)
            let built = try lines(newLines, defaultEntity: fallback, in: before)
            je.lines = built.lines
            hints = built.hints
        } else if a.text("trial_balance") != nil {
            throw TBError("trial_balance goes with lines: give the entry's lines to move it to another trial balance.")
        }
        guard je != was else { return "Nothing changed: \(was.number) already was that way." }
        var after = before
        if was.pending && newLines.isEmpty {
            // Still waiting for its amounts: the other rules apply, and it stays waiting.
            let errors = before.validationErrors(for: je)
            guard errors.isEmpty else { throw TBError("\(was.number) was not changed. The posting rules it breaks:\n" + errors.joined(separator: "\n")) }
            je.modifiedAt = Timestamp.now()
            if let i = after.journalEntries.firstIndex(where: { $0.id == je.id }) { after.journalEntries[i] = je }
            said.append("It is still waiting for amounts: give its lines with amounts to complete it.")
        } else {
            try post(je, into: &after, hints: hints, verb: "changed")
            if was.pending { said.append("It was waiting for amounts and is now complete.") }
        }
        let outcome = try commit(url, before: before, after: after, action: "Edit \(je.number)")
        return entryReport((["Saved \(je.number)."] + said).joined(separator: " "), je.id, outcome, file: url)
    }

    func duplicateEntry(_ a: Args) throws -> String {
        let url = try fileURL(a)
        let before = try load(url)
        let source = try entry(a.string("entry"), in: before)
        guard !source.pending else {
            throw TBError("\(source.number) is waiting for amounts, so there is nothing to copy yet. Complete it with tb_update_entry, or post a new entry.")
        }
        var je = JournalEntry(number: before.nextEntryNumber(for: source.type), type: source.type, date: a.text("date") ?? source.date,
                              description: a.text("description") ?? source.description, lines: source.lines, references: source.references)
        je.rollForward = source.rollForward
        var after = before
        try post(je, into: &after, hints: [])
        let outcome = try commit(url, before: before, after: after, action: "Post \(je.number)", notes: ["A copy of \(source.number)"])
        return entryReport("Posted \(je.number), a copy of \(source.number).", je.id, outcome, file: url)
    }

    func deleteEntries(_ a: Args) throws -> String {
        let url = try fileURL(a)
        var gone: [JournalEntry] = []
        let outcome = try change(url, a.strings("entries").count == 1 ? "Delete Journal Entry" : "Delete Journal Entries") { e in
            for text in a.strings("entries") {
                let je = try self.entry(text, in: e)
                if !gone.contains(where: { $0.id == je.id }) { gone.append(je) }
            }
            guard !gone.isEmpty else { throw TBError("Name at least one entry.") }
            for je in gone { e.deleteEntry(je.id) }
        }
        return MCPServer.report("Deleted \(Text.plural(gone.count, "journal entry", "journal entries")): \(gone.map(\.number).joined(separator: ", ")).", outcome)
    }

    func setNextYear(_ a: Args) throws -> String {
        let url = try fileURL(a)
        guard let treatment = RollForward(rawValue: a.string("treatment")) else { throw TBError("treatment must be one of \(MCPServer.treatmentNames.joined(separator: ", ")).") }
        var numbers: [String] = []
        let outcome = try change(url, "Set Roll Forward") { e in
            var ids = Set<String>()
            for text in a.strings("entries") { ids.insert(try self.entry(text, in: e).id) }
            if let kind = a.text("kind").flatMap(JEType.init(rawValue:)) { ids.formUnion(e.journalEntries.filter { $0.type == kind }.map(\.id)) }
            if a.bool("all") { ids.formUnion(e.journalEntries.map(\.id)) }
            guard !ids.isEmpty else { throw TBError("Say which entries: give entries, a kind, or all true." + (e.journalEntries.isEmpty ? " (This file has no journal entries.)" : "")) }
            for i in e.journalEntries.indices where ids.contains(e.journalEntries[i].id) { e.journalEntries[i].rollForward = treatment }
            numbers = Reports(e).sortedEntries().filter { ids.contains($0.id) }.map(\.number)
        }
        return MCPServer.report("\(Text.plural(numbers.count, "entry", "entries")) set to “\(treatment.label.lowercased())”: \(numbers.prefix(40).joined(separator: ", "))\(numbers.count > 40 ? ", …" : "").", outcome)
    }

    func reorderEntries(_ a: Args) throws -> String {
        let url = try fileURL(a)
        let before = try load(url)
        let anchor = try entry(a.string("target"), in: before)
        let moving = try a.strings("move").map { try entry($0, in: before) }
        if let other = moving.first(where: { $0.type != anchor.type }) {
            throw TBError("An entry stays among the entries of its own kind: \(other.number) is \(other.type.label.lowercased()), \(anchor.number) is \(anchor.type.label.lowercased()).")
        }
        guard let plan = before.planReorder(moving: Set(moving.map(\.id)), target: anchor.id, after: a.text("position") == "after") else {
            return "Nothing changed: the entries are already in that order."
        }
        let kind = Reports.journalTitle(plan.type).title.lowercased()
        var numbers = plan.sameNumbers ?? plan.fromOne
        if plan.ambiguous {
            switch a.text("numbering") {
            case "from_one": numbers = plan.fromOne
            case "same":
                guard let same = plan.sameNumbers else {
                    throw TBError("These numbers aren't one series, so the same numbers can't be handed out again. Use numbering “from_one” to number them \(plan.fromOne.first ?? "") to \(plan.fromOne.last ?? "").")
                }
                numbers = same
            default:
                if let same = plan.sameNumbers {
                    throw TBError("Nothing was changed: the \(plan.order.count) \(kind) have gaps in their numbers (\(same.prefix(10).joined(separator: ", "))\(same.count > 10 ? "…" : "")), so say how to number them. numbering “same” keeps those numbers in the new order; “from_one” numbers them \(plan.fromOne.first ?? "") to \(plan.fromOne.last ?? "").")
                }
                throw TBError("Nothing was changed: the numbers of the \(plan.order.count) \(kind) aren't one series, so they would all be renumbered \(plan.fromOne.first ?? "") to \(plan.fromOne.last ?? ""). Say numbering “from_one” to go ahead.")
            }
        }
        let changed = zip(plan.order, numbers).compactMap { id, new -> String? in
            guard let was = before.entry(id)?.number, was != new else { return nil }
            return "\(was) → \(new)"
        }
        var after = before
        try after.applyReorder(plan, numbers: numbers)
        let outcome = try commit(url, before: before, after: after, action: "Reorder Journal Entries",
                                 notes: ["The \(kind) were put in a new order and renumbered: " + changed.joined(separator: ", ")], describe: false)
        let order = Reports(outcome.after).sortedEntries().filter { $0.type == plan.type }.map { "\($0.number) \($0.description)" }
        return MCPServer.report("Renumbered \(Text.plural(changed.count, "entry", "entries")). The \(kind) are now:\n" + order.map { "  " + $0 }.joined(separator: "\n"), outcome)
    }

    // MARK: References

    func editReferences(_ a: Args) throws -> String {
        let url = try fileURL(a)
        let before = try load(url)
        var after = before
        let adds = a.objects("add"), removes = a.strings("remove"), relinks = a.objects("relink")
        guard !adds.isEmpty || !removes.isEmpty || !relinks.isEmpty else { throw TBError("Give references to add, to remove, or to relink.") }
        let je = try a.text("entry").map { try entry($0, in: before) }
        var notes: [String] = []
        var touched = Set<String>()

        if !adds.isEmpty {
            guard let je, let i = after.journalEntries.firstIndex(where: { $0.id == je.id }) else { throw TBError("Say which entry the references are added to.") }
            for r in adds {
                let ref = try reference(r, file: url)
                if after.journalEntries[i].references.contains(where: { $0.path == ref.path && $0.sheet == ref.sheet && $0.cells == ref.cells }) {
                    notes.append("\(je.number) already refers to \(MCPServer.show(ref))")
                    continue
                }
                after.journalEntries[i].references.append(ref)
                touched.insert(je.id)
                notes.append("\(je.number) now refers to \(MCPServer.show(ref))" + (ref.note.isEmpty ? "" : " — \(ref.note)"))
            }
        }

        /// The path a reference is recorded with, from what a tool called it.
        func recorded(_ text: String, among entries: [JournalEntry]) throws -> String {
            let paths = entries.flatMap { $0.references.map(\.path) }
            if paths.contains(text) { return text }
            if let tree = try? binder(of: url), let found = try? item(text, in: tree, folder: false), paths.contains(found.path) { return found.path }
            let named = Set(paths.filter { ($0 as NSString).lastPathComponent.caseInsensitiveCompare((text as NSString).lastPathComponent) == .orderedSame })
            if named.count == 1 { return named.first! }
            let known = Set(paths).sorted()
            throw TBError("No reference recorded as “\(text)”\(je.map { " on \($0.number)" } ?? ""). " + (known.isEmpty ? "There are no references." : "References: \(known.prefix(20).joined(separator: "; "))\(known.count > 20 ? "; …" : "")."))
        }

        for text in removes {
            let scope = je.map { j in after.journalEntries.filter { $0.id == j.id } } ?? after.journalEntries
            let path = try recorded(text, among: scope)
            let holders = scope.filter { $0.references.contains { $0.path == path } }
            let n = after.removeLink(path, entryID: je?.id)
            holders.forEach { touched.insert($0.id) }
            notes.append("Removed \(Text.plural(n, "reference")) to “\(path)” from \(holders.map(\.number).joined(separator: ", "))")
        }

        for pair in relinks {
            let old = try recorded(pair.string("from"), among: after.journalEntries)
            let target = try readable(pair.string("to"), beside: url, "the file the reference should point at")
            let new = FileReference(file: target, engagementFolder: MCPServer.home(of: url)).path
            guard new != old else {
                notes.append("“\(old)” already points there")
                continue
            }
            let holders = after.journalEntries.filter { $0.references.contains { $0.path == old } }
            let n = after.relink(old, to: new)
            holders.forEach { touched.insert($0.id) }
            notes.append("Relinked “\(old)” to “\(new)”: \(Text.plural(n, "reference")) in \(holders.map(\.number).joined(separator: ", "))")
        }

        guard after != before else { return (["Nothing changed."] + notes).joined(separator: "\n") }
        let now = Timestamp.now()
        for i in after.journalEntries.indices where touched.contains(after.journalEntries[i].id) { after.journalEntries[i].modifiedAt = now }
        let action: String
        if adds.isEmpty && removes.isEmpty {
            action = relinks.count == 1 ? "Relink File" : "Relink Files"
        } else if adds.isEmpty && relinks.isEmpty {
            action = "Remove Link"
        } else {
            action = je.map { "Edit \($0.number)" } ?? "Edit References"
        }
        let outcome = try commit(url, before: before, after: after, action: action, notes: notes, describe: false)
        let broken = outcome.after.brokenLinks(folder: MCPServer.home(of: url)).count
        return MCPServer.report("References changed in \(Text.plural(touched.count, "entry", "entries")).", outcome,
                                notes: broken > 0 ? ["\(Text.plural(broken, "reference")) in the file still point\(broken == 1 ? "s" : "") at a file that can't be found (tb_check lists them)."] : [])
    }
}
