import Foundation
import TBCore

// Starting a file, changing its details, and rolling a year forward.

extension MCPServer {

    /// The binder details a file carries, as tool parameters. `client_name` and `period_end` are
    /// added by the tools themselves, since one requires them and the other doesn't.
    static var detailParameters: [Param] {
        [
            opt("entity_type", Schema.string("The kind of entity, which picks the standard binder folders and grouping list: one of \(Binder.entityTypes.map { "“\($0)”" }.joined(separator: ", ")). A distinct part of the name is enough (“Partnership”). Empty clears it.")),
            opt("client_number", Schema.string("The firm's number for the client.")),
            opt("engagement", Schema.string("What the engagement is, as it should head the reports (“2026 Form 1065”).")),
            opt("tax_id", Schema.string("The client's EIN or other tax id.")),
            opt("firm", Schema.string("The firm's name.")),
            opt("prepared_by", Schema.string("Who prepares the work.")),
            opt("reviewed_by", Schema.string("Who reviews it.")),
        ]
    }

    var setupTools: [Tool] {
        [
            Tool("tb_create_file", "Create a Trial Balance File", .write,
                 "Starts a new trial balance file in a folder: the year's folder inside the client's folder, which becomes that year's binder. The file starts with no trial balances, the standard grouping list for the entity type, and (unless told not to) the standard binder folders beside it. To start the next year of a client that already has a file, use tb_roll_forward instead.",
                 [req("folder", Schema.string("Absolute path of the year's folder, e.g. “…/Summit Storage, LLC/2026”. It is made if it isn't there.")),
                  req("client_name", Schema.string("The client's name, as it should head every report.")),
                  req("period_end", Schema.string("The year end, as YYYY-MM-DD (e.g. 2026-12-31)."))]
                 + MCPServer.detailParameters + [
                     opt("file_name", Schema.string("The file's name. Default “<client name> <year> Trial Balance.json”.")),
                     opt("grouping_list", Schema.string("The name of a standard grouping list kept on this Mac to start from. Default: the one set for the entity type, or the built-in list.")),
                     opt("make_binder_folders", Schema.bool("Lay the standard binder folders out beside the file. Default true. Skipped when the folder already has folders in it.")),
                 ]) { try $0.createFile($1) },

            Tool("tb_update_settings", "Change a File's Details", .write,
                 "Changes the details of a trial balance file: the client's name, the year end, and the binder details that head every report. Only what is given changes. Changing the year end moves no balances: to start the next year, use tb_roll_forward.",
                 [Common.file,
                  opt("client_name", Schema.string("The client's name.")),
                  opt("period_end", Schema.string("The year end, as YYYY-MM-DD."))]
                 + MCPServer.detailParameters + [
                     opt("grouping_list_name", Schema.string("What the file's grouping list is called.")),
                 ]) { try $0.updateSettings($1) },

            Tool("tb_roll_forward", "Roll Forward to Next Year", .write,
                 "Makes next year's trial balance file from this one, and next year's binder from this binder. This year's file and binder are not changed. In the new file this year's final balances become prior year PP1; the chart, groupings and details carry over; each journal entry carries over as it is marked (with amounts, without amounts, as a reversal, or not at all: set that first with tb_set_next_year); sign-offs and the change log start fresh. In the new binder every folder is made, and each file is copied, left as a placeholder (an empty stand-in that keeps the index and name until this year's document arrives), or left behind. Use dry_run first to see what would happen.",
                 [Common.file, Common.dryRun,
                  opt("destination_folder", Schema.string("Absolute path of next year's folder. Default: beside this year's, named for the new year (“…/2026” → “…/2027”). It must be inside the client's folder.")),
                  opt("file_name", Schema.string("The new file's name. Default: this file's name with the year moved on.")),
                  opt("opening", Schema.string("empty (default): the new year starts with no balances, to be imported. carry_balance_sheet: balance sheet accounts open at this year's final book balance and income and expenses are closed into close_into.", oneOf: ["empty", "carry_balance_sheet"])),
                  opt("close_into", Schema.string("With carry_balance_sheet: the equity account (number or name) income and expenses close into.")),
                  opt("keep_prior_years", Schema.integer("How many prior years the new file keeps, counting the year being closed. Default 5.", min: 1, max: 20)),
                  opt("keep_links", Schema.bool("Carry the workpaper references of entries that roll forward. Default false, since they point at this year's files.")),
                  opt("roll_binder", Schema.bool("Roll the binder's folders and files too. Default true.")),
                  opt("binder_default", Schema.string("What each binder file does unless binder_choices says otherwise. Default copy (a placeholder that was never replaced stays a placeholder).", oneOf: ["copy", "placeholder", "skip"])),
                  opt("binder_choices", Schema.array("Choices for particular items. A choice on a folder applies to every file inside it; skipping a folder leaves the folder behind as well.", of: Schema.object([
                      req("path", Schema.string("The item's path inside the binder, or its index.")),
                      req("choice", Schema.string("copy the file, leave a placeholder for it, or skip it.", oneOf: ["copy", "placeholder", "skip"])),
                  ]), min: 0)),
                 ]) { try $0.rollForward($1) },
        ]
    }

    // MARK: Shared

    /// The folder a trial balance file is in: its binder.
    static func home(of url: URL) -> URL { url.deletingLastPathComponent().standardizedFileURL }

    /// What a change did, as the answer to a tool call: a headline, anything worth adding, and
    /// the lines that went into the change log.
    static func report(_ headline: String, _ outcome: Outcome, notes: [String] = []) -> String {
        guard outcome.changed else {
            return (["Nothing changed: the file already was that way."] + notes).joined(separator: "\n")
        }
        var out = [headline] + notes
        if !outcome.details.isEmpty {
            out.append("Change log:")
            out += outcome.details.prefix(40).map { "  " + $0 }
            if outcome.details.count > 40 { out.append("  …and \(outcome.details.count - 40) more lines (tb_change_log shows them all)") }
        }
        return out.joined(separator: "\n")
    }

    /// A name for a file or folder that is one name and nothing else.
    static func plainName(_ raw: String, _ what: String) throws -> String {
        let name = raw.stripped
        guard !name.isEmpty, !name.contains("/"), !name.contains(":"), !name.hasPrefix("."), name != ".." else {
            throw TBError("“\(raw)” can't be \(what): a name can't be empty, start with a full stop, or have “/” or “:” in it.")
        }
        return name
    }

    static func entityType(_ raw: String) throws -> String {
        let text = raw.stripped
        if text.isEmpty { return "" }
        if let exact = Binder.entityTypes.first(where: { $0.caseInsensitiveCompare(text) == .orderedSame }) { return exact }
        let near = Binder.entityTypes.filter { $0.lowercased().contains(text.lowercased()) }
        guard near.count == 1 else {
            throw TBError("“\(raw)” isn't an entity type. Use one of: \(Binder.entityTypes.joined(separator: "; ")).")
        }
        return near[0]
    }

    /// Applies the binder details a tool was given. Only keys that are present change.
    static func applyDetails(_ a: Args, to binder: inout Binder) throws {
        if let v = a.raw("entity_type") { binder.entityType = try entityType(v) }
        if let v = a.raw("client_number") { binder.clientNumber = v.stripped }
        if let v = a.raw("engagement") { binder.engagement = v.stripped }
        if let v = a.raw("tax_id") { binder.taxID = v.stripped }
        if let v = a.raw("firm") { binder.firm = v.stripped }
        if let v = a.raw("prepared_by") { binder.preparedBy = v.stripped }
        if let v = a.raw("reviewed_by") { binder.reviewedBy = v.stripped }
    }

    static func periodEnd(_ raw: String) throws -> String {
        let day = raw.stripped
        guard Timestamp.isValidDay(day) else { throw TBError("“\(raw)” isn't a date. Give the year end as YYYY-MM-DD, like 2026-12-31.") }
        return day
    }

    // MARK: A new file

    func createFile(_ a: Args) throws -> String {
        let dir = try absolute(a.string("folder"), "the folder")
        let fm = FileManager.default
        let name = a.string("client_name")
        guard !name.isEmpty else { throw TBError("Give the client's name.") }
        var binder = Binder()
        try MCPServer.applyDetails(a, to: &binder)

        let lists = options.groupingLists()
        var list = lists.first { l in l.entityTypes.contains { $0.caseInsensitiveCompare(binder.entityType) == .orderedSame } } ?? lists.first ?? .standard
        if let wanted = a.text("grouping_list") {
            guard let found = lists.first(where: { $0.name.caseInsensitiveCompare(wanted) == .orderedSame }) else {
                throw TBError("No standard grouping list named “\(wanted)” on this Mac. There \(lists.count == 1 ? "is" : "are"): \(lists.map(\.name).joined(separator: "; ")).")
            }
            list = found
        }

        var e = Engagement(name: name, periodEnd: try MCPServer.periodEnd(a.string("period_end")), groupings: list.groupings)
        e.binder = binder
        e.groupingListName = list.name

        let year = e.currentYear.map { " \($0)" } ?? ""
        var fileName = try MCPServer.plainName(a.text("file_name") ?? "\(name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-"))\(year) Trial Balance.json", "the file's name")
        if (fileName as NSString).pathExtension.lowercased() != "json" { fileName += ".json" }
        let url = dir.appendingPathComponent(fileName)
        var isDirectory: ObjCBool = false
        if fm.fileExists(atPath: dir.path, isDirectory: &isDirectory), !isDirectory.boolValue {
            throw TBError("\(dir.path) is a file, not a folder.")
        }
        guard !fm.fileExists(atPath: url.path) else {
            throw TBError("\(fileName) is already in \(dir.path). Nothing was changed. Open it with tb_summary, or give another file_name.")
        }
        let others = ((try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []).filter { Store.looksLikeTrialBalance($0) }

        var notes = [fileName]
        var said: [String] = []
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        } catch {
            throw TBError("Couldn't make the folder \(dir.path): \(error.localizedDescription)")
        }
        if a.bool("make_binder_folders", default: true) {
            if !BinderScanner.isLikelyBinder(dir) {
                said.append("The binder folders weren't made: \(dir.lastPathComponent) is a general folder, not a client's binder.")
            } else if !BinderScanner.scan(dir).folders.isEmpty {
                said.append("The binder folders weren't made: \(dir.lastPathComponent) already has folders in it. tb_binder_make_standard_folders adds the ones that are missing.")
            } else {
                let made = try options.binderLayouts().layout(forEntityType: binder.entityType).create(in: dir)
                notes.append("Binder folders made from the standard layout: \(made)")
                said.append("Made \(Text.plural(made, "binder folder")) from the standard layout.")
            }
        }
        e.log("Created the file", details: notes, by: options.actor)
        try Store.save(e, to: url)
        if !others.isEmpty {
            said.append("Note: this folder already holds \(others.map(\.lastPathComponent).joined(separator: ", ")). A binder normally has one trial balance file.")
        }
        return (["Created \(url.path)",
                 "Client: \(e.name) · year ended \(e.periodEnd) · grouping list: \(list.name) (\(Text.plural(list.groupings.count, "grouping")))"]
                + said + ["Next: import each trial balance with tb_import_trial_balance."]).joined(separator: "\n")
    }

    func updateSettings(_ a: Args) throws -> String {
        let url = try fileURL(a)
        let outcome = try change(url, "Edit Settings") { e in
            if let v = a.raw("client_name") {
                guard !v.stripped.isEmpty else { throw TBError("The client's name can't be empty.") }
                e.name = v.stripped
            }
            if let v = a.raw("period_end") { e.periodEnd = try MCPServer.periodEnd(v) }
            if let v = a.raw("grouping_list_name") { e.groupingListName = v.stripped }
            try MCPServer.applyDetails(a, to: &e.binder)
        }
        var notes: [String] = []
        if outcome.changed, outcome.before.periodEnd != outcome.after.periodEnd {
            notes.append("The year end changed. No balances moved; prior-year columns now count back from \(outcome.after.currentYear.map(String.init) ?? "the new year").")
        }
        return MCPServer.report("Saved the details of \(url.lastPathComponent).", outcome, notes: notes)
    }

    // MARK: Roll forward

    func rollForward(_ a: Args) throws -> String {
        let url = try fileURL(a)
        let e = try load(url)
        let fm = FileManager.default
        let home = MCPServer.home(of: url)
        let client = home.deletingLastPathComponent()
        let summary = try e.rollForwardSummary()

        var o = RollForwardOptions()
        o.sourceName = url.lastPathComponent
        o.actor = options.actor
        o.keepPriorYears = a.int("keep_prior_years", default: 5)
        o.keepLinks = a.bool("keep_links")
        if a.text("opening") == "carry_balance_sheet" {
            guard let text = a.text("close_into") else {
                throw TBError("carry_balance_sheet needs close_into: the equity account income and expenses close into.")
            }
            o.opening = .carryBalanceSheet(closeInto: try account(text, in: e).id)
        } else if a.text("close_into") != nil {
            throw TBError("close_into goes with opening “carry_balance_sheet”.")
        }
        var next = try e.rolledForward(o)

        // Where it goes: always inside the client's folder.
        let destination = try a.text("destination_folder").map { try absolute($0, "the destination folder") }
            ?? BinderRoller.defaultDestination(for: home, fromYear: summary.fromYear, toYear: summary.toYear)
        guard MCPServer.isInside(destination, client) else {
            throw TBError("\(destination.path) is outside the client's folder (\(client.path)). Next year's binder goes inside it, beside this year's.")
        }
        var fileName = try MCPServer.plainName(a.text("file_name") ?? Engagement.rolledFileName(url.lastPathComponent, from: summary.fromYear, to: summary.toYear), "the file's name")
        if (fileName as NSString).pathExtension.lowercased() != "json" { fileName += ".json" }
        let target = destination.appendingPathComponent(fileName)
        guard target.standardizedFileURL != url.standardizedFileURL else {
            throw TBError("Choose a different name: that is the \(summary.fromYear) file being rolled forward.")
        }
        guard !fm.fileExists(atPath: target.path) else {
            throw TBError("\(fileName) is already in \(destination.path). Choose another folder or file name, or move that file first. Nothing was changed.")
        }

        // The binder.
        let sameFolder = MCPServer.canonical(destination) == MCPServer.canonical(home)
        var rollBinder = a.bool("roll_binder", default: true)
        var binderNote = ""
        if rollBinder && sameFolder {
            if a.has("roll_binder") { throw TBError("The binder can't be rolled into its own folder. Give a destination_folder for next year, or roll_binder false.") }
            rollBinder = false
            binderNote = "The binder was not rolled: the new file goes in this year's folder."
        } else if rollBinder && !BinderScanner.isLikelyBinder(home) {
            rollBinder = false
            binderNote = "The binder was not rolled: \(home.path) is a general folder, not a binder."
        }
        var tree: BinderTree?
        var choices: [String: BinderRollChoice] = [:]
        if rollBinder {
            let scanned = try binder(of: url)
            tree = scanned
            choices = BinderRoller.defaultChoices(scanned)
            if let standard = a.text("binder_default").flatMap(BinderRollChoice.init(rawValue:)), standard != .copy {
                for file in scanned.files { choices[file.path] = standard }
            }
            for c in a.objects("binder_choices") {
                let found = try item(c.string("path"), in: scanned)
                guard let choice = BinderRollChoice(rawValue: c.string("choice")) else { continue }
                if found.isFolder {
                    if choice == .skip {
                        choices[found.path] = .skip
                    } else {
                        choices[found.path] = .copy
                        for inside in scanned.all where inside.path.hasPrefix(found.path + "/") { choices[inside.path] = inside.isFolder ? .copy : choice }
                    }
                } else {
                    choices[found.path] = choice
                }
            }
        }

        var out = ["Roll forward \(summary.fromYear) → \(summary.toYear): year end \(summary.newPeriodEnd)."]
        out.append("New file: \(target.path)")
        switch o.opening {
        case .empty: out.append("Opening balances: none (import the \(summary.toYear) trial balances). \(summary.fromYear) final balances become PP1.")
        case .carryBalanceSheet(let id): out.append("Opening balances: balance sheet carried forward, income and expenses closed into \(e.account(id)?.display ?? id). \(summary.fromYear) final balances become PP1.")
        }
        out.append("Journal entries: \(summary.entryCounts).")
        func numbers(_ label: String, _ list: [JournalEntry]) {
            if !list.isEmpty { out.append("  \(label): \(list.map(\.number).joined(separator: ", "))") }
        }
        numbers("with amounts", summary.withAmounts)
        numbers("without amounts (to be completed)", summary.withoutAmounts)
        numbers("as a reversal", summary.reversed)
        numbers("left behind", summary.notRolled)
        if summary.notesRolled + summary.notesLeft > 0 {
            out.append("Notes: \(summary.notesRolled) roll forward (and arrive open, even if cleared this year), \(summary.notesLeft) stay behind. tb_update_note sets which.")
        }
        if let tree {
            let files = tree.files
            func count(_ c: BinderRollChoice) -> Int { files.filter { BinderRoller.effective($0.path, choices) == c }.count }
            let folders = tree.folders.filter { BinderRoller.effective($0.path, choices) != .skip && choices[$0.path] != .skip }.count
            out.append("Binder → \(destination.path): \(Text.plural(folders, "folder")); files: \(count(.copy)) copied, \(count(.placeholder)) left as placeholders, \(count(.skip)) left behind.")
        } else if !binderNote.isEmpty {
            out.append(binderNote)
        }

        if a.bool("dry_run") {
            out.insert("DRY RUN: nothing was changed.", at: 0)
            return out.joined(separator: "\n")
        }

        do {
            try fm.createDirectory(at: destination, withIntermediateDirectories: true)
        } catch {
            throw TBError("Couldn't make the folder \(destination.path): \(error.localizedDescription)")
        }
        // The binder first: if a folder can't be made, nothing has been written yet.
        if let tree {
            let r = try BinderRoller.roll(tree, to: destination, choices: choices)
            // Links that roll forward follow a document that became a placeholder.
            next.relink(after: r.renamed)
            next.log("Binder rolled forward", details: [
                "\(Text.plural(r.folders, "folder")) created, \(Text.plural(r.copied, "file")) copied, \(Text.plural(r.placeholders, "placeholder")) left",
            ] + (r.alreadyThere.isEmpty ? [] : ["\(r.alreadyThere.count) already there and left alone"]), by: options.actor)
            out.append("Done: \(Text.plural(r.folders, "folder")) created, \(Text.plural(r.copied, "file")) copied without tags, \(Text.plural(r.placeholders, "placeholder")) left."
                       + (r.alreadyThere.isEmpty ? "" : " \(r.alreadyThere.count) already there and left alone."))
        }
        // Carried links that don't find their file in the new folder keep opening last year's.
        next.carryReferences(from: url.deletingLastPathComponent(), to: destination)
        try Store.save(next, to: target)
        out.append("Saved \(fileName). \(url.lastPathComponent) is as it was.")
        return out.joined(separator: "\n")
    }
}
