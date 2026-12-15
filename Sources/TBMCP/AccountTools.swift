import Foundation
import TBCore

// The shared chart of accounts and the grouping list.

extension MCPServer {

    static let accountTypeNames = AccountType.allCases.map(\.rawValue)

    var accountTools: [Tool] {
        [
            Tool("tb_add_account", "Add an Account", .write,
                 "Adds an account to the shared chart, so every trial balance can use it. Its type (asset, liability, equity, revenue, expense) is its grouping's; with no grouping it is guessed from the number or name until one is assigned. The memo side of a book-to-tax (M-1) entry goes in the memo grouping (MEM), numbered M-1.01, M-1.02 and so on unless the file's other memo accounts are numbered another way.",
                 [Common.file,
                  req("name", Schema.string("The account's name.")),
                  opt("number", Schema.string("The account's number. May be left out for an account known by name alone.")),
                  opt("grouping", Schema.string("The grouping to put it in (id, code or name)."))]) { try $0.addAccount($1) },

            Tool("tb_update_account", "Renumber or Rename an Account", .write,
                 "Changes an account's number, its name, or both. Balances and journal lines know an account by its number, so when the number changes every one of them, in every trial balance and prior year, moves with it. The grouping stays. Refused if another account already has the new number.",
                 [Common.file,
                  req("account", Schema.string("The account: number, name, or a fragment only one account has.")),
                  opt("number", Schema.string("Its new number. Empty takes the number away (the account is then known by its name).")),
                  opt("name", Schema.string("Its new name."))]) { try $0.updateAccount($1) },

            Tool("tb_delete_accounts", "Delete Accounts", .destructive,
                 "Deletes accounts from the chart. An account with a balance (this year or a prior year) or a journal line is in use: without force nothing is deleted and what uses each one is listed. With force, those balances and journal lines go with the account, an entry left with no lines is removed, and what is left out of balance is reported. The backup in TB Backups has everything as it was.",
                 [Common.file,
                  req("accounts", Schema.strings("The accounts: numbers or names.")),
                  opt("force", Schema.bool("Delete accounts that are in use, with their balances and journal lines. Default false."))]) { try $0.deleteAccounts($1) },

            Tool("tb_set_groupings", "Assign Groupings to Accounts", .write,
                 "Puts accounts into groupings (tax lines), many at once: each assignment names one grouping and the accounts that go in it. A null grouping takes accounts out of their grouping. An account takes its grouping's account type. Either every assignment is made or, if any account or grouping can't be found, none is. tb_accounts with ungrouped lists what is left; tb_groupings lists the groupings.",
                 [Common.file,
                  req("assignments", Schema.array("The assignments.", of: Schema.object([
                      req("grouping", Schema.nullable(Schema.string("The grouping or subgroup: its id (surest), code, or name. null to un-group."))),
                      req("accounts", Schema.strings("The accounts: numbers or names.")),
                  ]), min: 1))]) { try $0.setGroupings($1) },

            Tool("tb_add_grouping", "Add a Grouping or Subgroup", .write,
                 "Adds a grouping to the file's grouping list or, with parent, a subgroup under one. A grouping needs a code no other has, a name, a section and an account type. A subgroup takes its grouping's section and type, and may leave the code out to report under its grouping's code. Subgroups go one level deep.",
                 [Common.file,
                  req("name", Schema.string("The grouping's name (the tax line's description).")),
                  opt("code", Schema.string("Its code, like “L01” or “8825-09”. Required for a grouping; optional for a subgroup.")),
                  opt("section", Schema.string("The section it is listed under (tb_groupings shows the sections in use). A new name makes a new section.")),
                  opt("type", Schema.string("The account type every account in it takes. Required for a grouping.", oneOf: MCPServer.accountTypeNames)),
                  opt("parent", Schema.string("To add a subgroup: the grouping it goes under (id, code or name)."))]) { try $0.addGrouping($1) },

            Tool("tb_update_grouping", "Change a Grouping", .write,
                 "Changes a grouping's code, name, section or account type, or moves it: giving parent makes it a subgroup of that grouping, a null parent makes a subgroup a grouping of its own. Only what is given changes. The accounts in it follow a change of type.",
                 [Common.file,
                  req("grouping", Schema.string("The grouping or subgroup: id, code or name.")),
                  opt("code", Schema.string("Its new code. A subgroup's may be empty.")),
                  opt("name", Schema.string("Its new name.")),
                  opt("section", Schema.string("Its new section (a grouping only: a subgroup is in its grouping's section).")),
                  opt("type", Schema.nullable(Schema.string("Its account type (a grouping only). null for any type.", oneOf: MCPServer.accountTypeNames))),
                  opt("parent", Schema.nullable(Schema.string("The grouping to put it under as a subgroup, or null to make it a grouping of its own.")))]) { try $0.updateGrouping($1) },

            Tool("tb_delete_grouping", "Delete a Grouping", .destructive,
                 "Deletes a grouping or subgroup from the list. Accounts in a deleted subgroup move up to its grouping. Deleting a grouping deletes its subgroups too and leaves every account that was in them ungrouped.",
                 [Common.file,
                  req("grouping", Schema.string("The grouping or subgroup: id, code or name."))]) { try $0.deleteGrouping($1) },

            Tool("tb_combine_shared_codes", "Combine Groupings That Share a Code", .write,
                 "Where several groupings carry the same code (an older list did this for lines that report together), puts them under one grouping as its subgroups, so the code is used once. tb_groupings says when there are any.",
                 [Common.file]) { try $0.combineSharedCodes($1) },

            Tool("tb_import_chart", "Import a Chart of Accounts", .write,
                 "Applies a chart of accounts from another file to this one: matches its accounts to this chart by number (or name) and takes their groupings and types. The source is a chart exported by TB Tool (.json or .csv), a spreadsheet with account and grouping columns, or another trial balance file. A two-column CSV of account and grouping is enough to map groupings in bulk. Use dry_run to see what would change.",
                 [Common.file,
                  req("source", Schema.string("The chart to import: an absolute path, or its path or index inside the binder.")),
                  opt("apply_groupings", Schema.bool("Take the source's groupings. Default true.")),
                  opt("overwrite_groupings", Schema.bool("Replace a grouping an account already has. Default false: only ungrouped accounts are grouped.")),
                  opt("apply_types", Schema.bool("Take the source's account types. Default true.")),
                  opt("add_missing", Schema.bool("Add the source's accounts that this chart doesn't have. Default false.")),
                  Common.dryRun]) { try $0.importChart($1) },

            Tool("tb_export_chart", "Export the Chart of Accounts", .write,
                 "Writes the chart of accounts, with each account's type and grouping, to a .json or .csv file that tb_import_chart (or the app) can read into another trial balance file.",
                 [Common.file,
                  req("path", Schema.string("Absolute path of the file to write, ending .json or .csv.")),
                  opt("overwrite", Schema.bool("Replace a file already at that path. Default false."))]) { try $0.exportChart($1) },

            Tool("tb_import_grouping_list", "Import a Grouping List", .destructive,
                 "Brings a grouping list into the file from another file (a list exported by TB Tool as .json or .csv, a spreadsheet, or another trial balance file) or from a standard list kept on this Mac. replace: the list becomes the imported one; accounts stay grouped where a grouping of theirs is in the new list, and the rest become ungrouped. merge: imported groupings are added and ones already here take the imported code, name and section. Use dry_run to see what would change.",
                 [Common.file,
                  opt("source", Schema.string("The list to import: an absolute path, or its path or index inside the binder.")),
                  opt("standard_list", Schema.string("In place of source: the name of a standard list kept on this Mac (“standard” for the built-in one).")),
                  opt("mode", Schema.string("replace (default) or merge.", oneOf: ["replace", "merge"])),
                  Common.dryRun]) { try $0.importGroupingList($1) },

            Tool("tb_export_grouping_list", "Export the Grouping List", .write,
                 "Writes the file's grouping list to a .json or .csv file that tb_import_grouping_list (or the app) can read into another trial balance file.",
                 [Common.file,
                  req("path", Schema.string("Absolute path of the file to write, ending .json or .csv.")),
                  opt("overwrite", Schema.bool("Replace a file already at that path. Default false."))]) { try $0.exportGroupingList($1) },
        ]
    }

    // MARK: Accounts

    func addAccount(_ a: Args) throws -> String {
        let url = try fileURL(a)
        var made: Account?
        let outcome = try change(url, "Add Account") { e in
            let g = try a.text("grouping").map { try self.grouping($0, in: e) }
            let acct = try e.addAccount(number: a.text("number") ?? "", name: a.string("name"), type: nil)
            if let g { e.setGrouping(g.id, forAccounts: [acct.id]) }
            made = e.account(acct.id)
        }
        guard let made else { return MCPServer.report("", outcome) }
        return MCPServer.report("Added account \(made.display) (id \(made.id), \(made.type.rawValue), \(made.grouping == nil ? "ungrouped" : "in \(outcome.after.groupingLabel(made.grouping))")).", outcome)
    }

    func updateAccount(_ a: Args) throws -> String {
        let url = try fileURL(a)
        guard a.has("number") || a.has("name") else { throw TBError("Give a new number, a new name, or both.") }
        let before = try load(url)
        let was = try account(a.string("account"), in: before)
        let number = (a.raw("number") ?? was.number).stripped, name = (a.raw("name") ?? was.name).stripped
        var notes: [String] = []
        if number != was.number {
            notes.append("Account number \(was.number.isEmpty ? "(none)" : was.number) → \(number.isEmpty ? "(none)" : number) (“\(name)”); its balances and journal lines moved with it")
        }
        if name != was.name { notes.append("Account \(number.isEmpty ? name : number) renamed: “\(was.name)” → “\(name)”") }
        guard !notes.isEmpty else { return "Nothing changed: the account already has that number and name." }
        var after = before
        let id = try after.changeAccount(was.id, number: number, name: name)
        let outcome = try commit(url, before: before, after: after, action: "Edit Account", notes: notes, describe: false)
        return MCPServer.report("The account is now \(outcome.after.account(id)?.display ?? id) (id \(id)).", outcome)
    }

    func deleteAccounts(_ a: Args) throws -> String {
        let url = try fileURL(a)
        let before = try load(url)
        var accounts: [Account] = []
        for text in a.strings("accounts") {
            let acct = try account(text, in: before)
            if !accounts.contains(where: { $0.id == acct.id }) { accounts.append(acct) }
        }
        guard !accounts.isEmpty else { throw TBError("Name at least one account.") }
        let force = a.bool("force")
        let used = accounts.compactMap { acct -> (Account, [String])? in
            let uses = before.accountUses(acct.id)
            return uses.isEmpty ? nil : (acct, uses)
        }
        if !used.isEmpty && !force {
            var lines = ["Nothing was deleted: \(used.count) of the \(Text.plural(accounts.count, "account")) \(used.count == 1 ? "is" : "are") in use."]
            for (acct, uses) in used.prefix(12) {
                lines.append("\(acct.display):")
                lines += uses.prefix(8).map { "  " + $0 }
                if uses.count > 8 { lines.append("  …and \(uses.count - 8) more") }
            }
            if used.count > 12 { lines.append("…and \(used.count - 12) more accounts in use") }
            lines.append("To delete them along with those balances and journal lines, call again with force true. To delete only the ones not in use, leave these out.")
            throw TBError(lines.joined(separator: "\n"))
        }
        var after = before
        var left: [String] = []
        for acct in accounts { left += try after.deleteAccount(acct.id, force: force) }
        let outcome = try commit(url, before: before, after: after, action: accounts.count == 1 ? "Delete Account" : "Delete Accounts")
        let off = left.filter { $0.contains("out of balance") || $0.contains("was removed") }
        var notes: [String] = []
        if !left.isEmpty {
            notes.append(off.isEmpty ? "Everything still balances:" : "Now out of balance (these stay in tb_check until put right):")
            notes += (off.isEmpty ? left : off).prefix(30).map { "  " + $0 }
        }
        return MCPServer.report("Deleted \(Text.plural(accounts.count, "account")): \(accounts.map(\.display).joined(separator: "; ")).", outcome, notes: notes)
    }

    func setGroupings(_ a: Args) throws -> String {
        let url = try fileURL(a)
        let before = try load(url)
        // Everything is found first, so a name that can't be found changes nothing.
        var plan: [(Grouping?, [String])] = []
        var problems: [String] = []
        var seen: [String: String] = [:]
        for (i, assignment) in a.objects("assignments").enumerated() {
            var g: Grouping?
            if !assignment.isNull("grouping") {
                do { g = try grouping(assignment.string("grouping"), in: before) } catch { problems.append("assignments[\(i)]: \(error.localizedDescription)") }
            }
            var ids: [String] = []
            for text in assignment.strings("accounts") {
                guard let acct = before.account(text) ?? before.resolveAccount(text) else {
                    problems.append("assignments[\(i)]: no account “\(text)”." + MCPServer.accountHint(text, in: before))
                    continue
                }
                let label = g?.id ?? "(none)"
                if let other = seen[acct.id], other != label {
                    problems.append("assignments[\(i)]: account \(acct.display) is given two groupings (\(other) and \(label)).")
                }
                seen[acct.id] = label
                ids.append(acct.id)
            }
            plan.append((g, ids))
        }
        guard problems.isEmpty else {
            throw TBError("Nothing was changed:\n" + problems.prefix(25).joined(separator: "\n") + (problems.count > 25 ? "\n…and \(problems.count - 25) more" : ""))
        }
        var after = before
        var retyped = 0
        for (g, ids) in plan { retyped += after.setGrouping(g?.id, forAccounts: Set(ids)) }
        let clearing = plan.allSatisfy { $0.0 == nil }
        let outcome = try commit(url, before: before, after: after, action: clearing ? "Clear Grouping" : "Set Grouping")
        let moved = after.accounts.filter { acct in before.account(acct.id)?.grouping != acct.grouping }.count
        var notes = ["\(Text.plural(moved, "account")) changed grouping" + (retyped > 0 ? "; \(retyped) changed account type to match" : "") + "."]
        notes.append("Ungrouped accounts left: \(after.ungroupedAccounts.count).")
        return MCPServer.report(clearing ? "Took \(Text.plural(seen.count, "account")) out of their groupings." : "Grouped \(Text.plural(seen.count, "account")).", outcome, notes: notes)
    }

    // MARK: Groupings

    static func accountType(_ a: Args, _ key: String) -> AccountType? {
        a.text(key).flatMap(AccountType.init(rawValue:))
    }

    func addGrouping(_ a: Args) throws -> String {
        let url = try fileURL(a)
        var made: Grouping?
        let isSubgroup = a.text("parent") != nil
        let outcome = try change(url, isSubgroup ? "Add Subgroup" : "Add Grouping") { e in
            let parent = try a.text("parent").map { try self.grouping($0, in: e) }
            let type = MCPServer.accountType(a, "type")
            if parent == nil {
                guard type != nil else { throw TBError("A grouping needs an account type: asset, liability, equity, revenue or expense. (A subgroup takes its grouping's.)") }
                guard a.text("section") != nil else { throw TBError("A grouping needs a section. In use: \(e.groupingSections.joined(separator: "; ")).") }
            }
            made = try e.addGrouping(code: a.text("code") ?? "", name: a.string("name"), section: a.text("section") ?? "", parent: parent?.id, type: type)
        }
        guard let made else { return MCPServer.report("", outcome) }
        return MCPServer.report("Added the \(made.parent == nil ? "grouping" : "subgroup") \(outcome.after.groupingLabel(made.id)) (id \(made.id), section “\(made.section)”).", outcome)
    }

    func updateGrouping(_ a: Args) throws -> String {
        let url = try fileURL(a)
        var id = ""
        let outcome = try change(url, "Edit Grouping") { e in
            let g = try self.grouping(a.string("grouping"), in: e)
            id = g.id
            var parent = g.parent
            if a.has("parent") { parent = a.isNull("parent") ? nil : try self.grouping(a.string("parent"), in: e).id }
            var type = g.type
            if a.has("type") { type = a.isNull("type") ? nil : MCPServer.accountType(a, "type") }
            try e.updateGrouping(g.id, code: a.raw("code") ?? g.code, name: a.raw("name") ?? g.name, section: a.raw("section") ?? g.section,
                                 parent: parent, type: type)
        }
        return MCPServer.report("The grouping is now \(outcome.after.groupingLabel(id)) (id \(id)).", outcome)
    }

    func deleteGrouping(_ a: Args) throws -> String {
        let url = try fileURL(a)
        var label = "", note = ""
        let outcome = try change(url, "Delete Grouping") { e in
            let g = try self.grouping(a.string("grouping"), in: e)
            label = e.groupingLabel(g.id)
            let inside = Set([g.id] + e.subgroups(of: g.id).map(\.id))
            let count = e.accounts.filter { $0.grouping.map(inside.contains) ?? false }.count
            if let parent = e.parentGrouping(of: g) {
                note = "\(Text.plural(count, "account")) moved up to \(e.groupingLabel(parent.id))."
            } else {
                let subs = e.subgroups(of: g.id).count
                note = (subs > 0 ? "\(Text.plural(subs, "subgroup")) went with it. " : "") + "\(Text.plural(count, "account")) \(count == 1 ? "is" : "are") now ungrouped."
            }
            e.deleteGrouping(g.id)
        }
        return MCPServer.report("Deleted the grouping \(label).", outcome, notes: [note])
    }

    func combineSharedCodes(_ a: Args) throws -> String {
        let url = try fileURL(a)
        var codes = 0, moved = 0
        let outcome = try change(url, "Combine Shared Codes") {
            codes = $0.sharedGroupingCodes.count
            moved = $0.mergeSharedGroupingCodes()
        }
        return MCPServer.report("Combined \(Text.plural(codes, "shared code")): \(Text.plural(moved, "grouping")) that shared \(codes == 1 ? "it" : "them") \(moved == 1 ? "is now a subgroup" : "are now subgroups") of one grouping with that code. Accounts keep their assignments.", outcome)
    }

    // MARK: Chart and list in and out

    /// Where an export is written: the path the caller gave, with one of the endings allowed.
    /// A trial balance file is never written over, and nothing else is unless asked.
    func exportTarget(_ a: Args, allowed: [String]) throws -> URL {
        let url = try absolute(a.string("path"), "the file to write")
        let ext = url.pathExtension.lowercased()
        guard allowed.contains(ext) else {
            throw TBError("“\(url.lastPathComponent)” should end \(allowed.map { "." + $0 }.joined(separator: " or ")).")
        }
        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        if fm.fileExists(atPath: url.path, isDirectory: &isDirectory) {
            if isDirectory.boolValue { throw TBError("\(url.path) is a folder. Give the file's full path.") }
            if Store.looksLikeTrialBalance(url) { throw TBError("\(url.path) is a trial balance file. An export never writes over one; give another path.") }
            guard a.bool("overwrite") else { throw TBError("There is already a file at \(url.path). Give another path, or overwrite true to replace it.") }
        }
        do {
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        } catch {
            throw TBError("Couldn't make the folder \(url.deletingLastPathComponent().path): \(error.localizedDescription)")
        }
        return url
    }

    static func write(_ data: Data, to url: URL) throws {
        do {
            try data.write(to: url, options: .atomic)
        } catch {
            throw TBError("Couldn't write \(url.path): \(error.localizedDescription)")
        }
    }

    func importChart(_ a: Args) throws -> String {
        let url = try fileURL(a)
        let before = try load(url)
        let source = try readable(a.string("source"), beside: url, "the chart to import")
        guard MCPServer.canonical(source) != MCPServer.canonical(url) else { throw TBError("That is this file's own chart.") }
        let chart = try ChartTransfer.read(url: source)
        var o = ChartImportOptions()
        o.applyGroupings = a.bool("apply_groupings", default: true)
        o.overwriteGroupings = a.bool("overwrite_groupings")
        o.applyTypes = a.bool("apply_types", default: true)
        o.addMissing = a.bool("add_missing")
        let plan = before.planChartImport(chart, options: o)
        var notes = ["Matched \(plan.matched) of \(chart.accounts.count) accounts in \(source.lastPathComponent): \(plan.groupingChanges) groupings set, \(plan.typeChanges) types changed, \(plan.added.count) accounts added, \(plan.newGroupings.count) new groupings."]
        if !plan.keptExisting.isEmpty { notes.append("Kept \(plan.keptExisting.count) existing groupings (overwrite_groupings true replaces them): \(plan.keptExisting.prefix(10).joined(separator: ", "))\(plan.keptExisting.count > 10 ? ", …" : "")") }
        if !plan.unmatched.isEmpty { notes.append("\(plan.unmatched.count) source accounts aren't in this chart (add_missing true adds them): \(plan.unmatched.prefix(10).joined(separator: ", "))\(plan.unmatched.count > 10 ? ", …" : "")") }
        notes += plan.unresolved.prefix(20).map { "unresolved grouping: \($0)" }
        if a.bool("dry_run") {
            let changes = plan.changes.prefix(60).map { c -> String in
                var parts: [String] = []
                if c.oldGrouping != c.newGrouping { parts.append("grouping \(c.oldGrouping.map { before.groupingLabel($0) } ?? "(none)") → \(c.newGrouping ?? "(none)")") }
                if c.oldType != c.newType { parts.append("type \(c.oldType.rawValue) → \(c.newType.rawValue)") }
                return "  \(c.display): \(parts.joined(separator: "; "))"
            }
            return (["DRY RUN: nothing was changed."] + notes + changes + (plan.changes.count > 60 ? ["  …and \(plan.changes.count - 60) more"] : [])).joined(separator: "\n")
        }
        var after = before
        after.applyChartImport(plan)
        let outcome = try commit(url, before: before, after: after, action: "Import Chart of Accounts")
        return MCPServer.report("Imported the chart from \(source.lastPathComponent).", outcome, notes: notes + ["Ungrouped accounts left: \(after.ungroupedAccounts.count)."])
    }

    func exportChart(_ a: Args) throws -> String {
        let url = try fileURL(a)
        let e = try load(url)
        let target = try exportTarget(a, allowed: ["json", "csv"])
        let chart = ChartTransfer.chart(of: e)
        try MCPServer.write(target.pathExtension.lowercased() == "json" ? ChartTransfer.json(chart) : Data(ChartTransfer.csv(chart).utf8), to: target)
        return "Wrote \(Text.plural(chart.accounts.count, "account")) to \(target.path)."
    }

    func importGroupingList(_ a: Args) throws -> String {
        let url = try fileURL(a)
        let before = try load(url)
        let list: GroupingList
        if let name = a.text("standard_list") {
            guard a.text("source") == nil else { throw TBError("Give source (a file) or standard_list (a list kept on this Mac), not both.") }
            let lists = options.groupingLists()
            if name.lowercased() == "standard", let first = lists.first {
                list = first
            } else if let found = lists.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
                list = found
            } else {
                throw TBError("No standard grouping list named “\(name)” on this Mac. There \(lists.count == 1 ? "is" : "are"): \(lists.map(\.name).joined(separator: "; ")).")
            }
        } else if let source = a.text("source") {
            let from = try readable(source, beside: url, "the grouping list to import")
            guard MCPServer.canonical(from) != MCPServer.canonical(url) else { throw TBError("That is this file's own grouping list.") }
            list = try GroupingTransfer.read(url: from)
        } else {
            throw TBError("Give source (a file) or standard_list (the name of a list kept on this Mac).")
        }
        let mode: GroupingImportMode = a.text("mode") == "merge" ? .merge : .replace
        let plan = before.planGroupingImport(list, mode: mode)
        var notes = ["“\(list.name)” (\(Text.plural(list.groupings.count, "grouping"))), \(mode.rawValue): \(plan.added.count) added, \(plan.updated.count) updated, \(plan.removed.count) removed, \(plan.remapped.count) accounts' groupings carried to the new list."]
        if !plan.ungrouped.isEmpty {
            notes.append("\(Text.plural(plan.ungrouped.count, "account")) would be left ungrouped: \(plan.ungrouped.prefix(12).map(\.display).joined(separator: "; "))\(plan.ungrouped.count > 12 ? "; …" : "")")
        }
        if a.bool("dry_run") { return (["DRY RUN: nothing was changed."] + notes).joined(separator: "\n") }
        var after = before
        after.applyGroupingImport(plan, name: mode == .replace ? list.name : nil)
        let outcome = try commit(url, before: before, after: after, action: "Import Grouping List")
        return MCPServer.report("Imported the grouping list “\(list.name)”.", outcome, notes: notes + ["Ungrouped accounts now: \(after.ungroupedAccounts.count)."])
    }

    func exportGroupingList(_ a: Args) throws -> String {
        let url = try fileURL(a)
        let e = try load(url)
        let target = try exportTarget(a, allowed: ["json", "csv"])
        let list = GroupingTransfer.list(of: e)
        try MCPServer.write(target.pathExtension.lowercased() == "json" ? GroupingTransfer.json(list) : Data(GroupingTransfer.csv(list).utf8), to: target)
        return "Wrote \(Text.plural(list.groupings.count, "grouping")) to \(target.path)."
    }
}
