import Foundation
import TBCore

// Bringing trial balances in, and keeping them: import, add, rename, remove, balances by hand.

extension MCPServer {

    var trialBalanceTools: [Tool] {
        [
            Tool("tb_import_trial_balance", "Import a Trial Balance", .destructive,
                 "Imports a client's trial balance from a spreadsheet, CSV or delimited text file (or from cells given as text) into the file: as a new trial balance, or into one that is there. Into an existing one it replaces its unadjusted balances (the default), or adds to them. With prior_year it loads a prior year's closing balances instead. The layout is read automatically, exactly as tb_import_preview shows; a source that can't be read with confidence is refused and nothing changes. Accounts new to the chart are added (ungrouped); journal entries are never touched. When the source names an account differently from the chart, the chart's name is kept unless told otherwise.",
                 [Common.file] + MCPServer.sourceParameters + [
                     opt("trial_balance", Schema.string("An existing trial balance (name or id) to import into.")),
                     opt("new_trial_balance", Schema.string("The name for a new trial balance. With neither this nor trial_balance, a new one is named from the source file.")),
                     opt("mode", Schema.string("For an existing trial balance. replace (default): the source's balances take the place of everything it had. add: the source's accounts join it, and an account both have gets the two amounts added. add_replace: as add, but an account both have takes the source's amount.", oneOf: ["replace", "add", "add_replace"])),
                     opt("prior_year", Schema.integer("Import as this prior year's closing balances (e.g. 2025) and leave this year's alone.", min: 1900, max: 2200)),
                     opt("name_conflicts", Schema.string("What to do with every account the source names differently from the chart, unless resolutions says otherwise. keep_chart_names (default) or use_file_names (the chart takes the source's names, for every trial balance).", oneOf: ["keep_chart_names", "use_file_names"])),
                     opt("resolutions", Schema.array("Decisions for particular accounts the source names differently (tb_import_preview lists them).", of: Schema.object([
                         req("account", Schema.string("The account number the conflict is about.")),
                         req("choice", Schema.string("keep_chart_name: same account, the chart's name stands. use_file_name: same account, the chart takes the source's name. separate_account: not the same account, so bring it in under another number.", oneOf: ["keep_chart_name", "use_file_name", "separate_account"])),
                         opt("new_number", Schema.string("With separate_account: the number for the new account. Default: the next free number after the original.")),
                         opt("keep_grouping", Schema.bool("Keep the account's grouping (for a separate account: start it with the original's). Default true; false leaves it ungrouped to be looked at again.")),
                     ]), min: 0)),
                 ]) { try $0.importTrialBalance($1) },

            Tool("tb_add_trial_balance", "Add a Blank Trial Balance", .write,
                 "Adds a trial balance with no balances yet, to be filled by hand with tb_set_balances. (To bring balances in from a file, use tb_import_trial_balance, which makes the trial balance as well.)",
                 [Common.file,
                  req("name", Schema.string("The trial balance's name: usually the property or entity.")),
                  opt("activity_number", Schema.string("The activity number it is imported under in the tax software."))]) { try $0.addTrialBalance($1) },

            Tool("tb_update_trial_balance", "Rename a Trial Balance or Set Its Activity Number", .write,
                 "Renames a trial balance, or sets the activity number it is imported under in the tax software (empty clears it). No two trial balances share a name or an activity number.",
                 [Common.file,
                  req("trial_balance", Schema.string("The trial balance's name or id.")),
                  opt("name", Schema.string("Its new name.")),
                  opt("activity_number", Schema.string("Its activity number. Empty clears it."))]) { try $0.updateTrialBalance($1) },

            Tool("tb_delete_trial_balance", "Remove a Trial Balance", .destructive,
                 "Removes a trial balance from the file, with its balances, its prior years, and the journal entries posted only to it. Refused while an eliminating entry still uses it. The accounts stay in the chart. The backup in TB Backups has it as it was.",
                 [Common.file,
                  req("trial_balance", Schema.string("The trial balance's name or id."))]) { try $0.deleteTrialBalance($1) },

            Tool("tb_set_balances", "Set Balances by Hand", .destructive,
                 "Sets unadjusted balances in one trial balance by hand: this year's, or with prior_year a prior year's closing balances. Only the accounts listed change, unless replace_all is true. Every account must already be in the chart (tb_add_account adds one). An amount of 0 clears a balance. Journal entries are untouched. Says afterwards whether the trial balance is in balance.",
                 [Common.file,
                  req("trial_balance", Schema.string("The trial balance's name or id.")),
                  req("balances", Schema.array("The balances to set.", of: Schema.object([
                      req("account", Schema.string("The account: number, name, or a fragment only one account has.")),
                      opt("amount", Schema.amount("The balance, signed: a debit positive, a credit negative.")),
                      opt("debit", Schema.amount("The balance as a debit, in place of amount.")),
                      opt("credit", Schema.amount("The balance as a credit, in place of amount.")),
                  ]), min: 1)),
                  opt("prior_year", Schema.integer("Set this prior year's closing balances (e.g. 2025) and leave this year's alone.", min: 1900, max: 2200)),
                  opt("replace_all", Schema.bool("True if the list is the whole trial balance: accounts not listed are cleared. Default false."))]) { try $0.setBalances($1) },

            Tool("tb_remove_prior_year", "Remove a Prior Year", .destructive,
                 "Removes a prior year's balances from one trial balance, or from all of them.",
                 [Common.file,
                  req("year", Schema.integer("The prior year to remove, e.g. 2024.", min: 1900, max: 2200)),
                  opt("trial_balance", Schema.string("One trial balance (name or id). Leave out for every trial balance."))]) { try $0.removePriorYear($1) },
        ]
    }

    // MARK: Amounts

    /// An amount given as `amount` (signed), `debit` or `credit`. Nil when none of them is there.
    static func signedAmount(_ a: Args, _ what: String) throws -> Money? {
        let amount = try a.money("amount", what), debit = try a.money("debit", what), credit = try a.money("credit", what)
        if let amount {
            guard debit == nil, credit == nil else { throw TBError("\(what): give amount, or debit or credit, not both.") }
            return amount
        }
        guard debit != nil || credit != nil else { return nil }
        let d = debit ?? .zero, c = credit ?? .zero
        if !d.isZero && !c.isZero { throw TBError("\(what): enter a debit or a credit, not both.") }
        return d - c
    }

    // MARK: Import

    func importTrialBalance(_ a: Args) throws -> String {
        let url = try fileURL(a)
        let before = try load(url)
        let source = try importSource(a, beside: url)
        let read = try reading(source, sheet: a.text("sheet"), keepNamesWhole: a.bool("keep_names_whole"), in: before)
        let preview = read.preview, tb = read.preview.tb
        // Never import something half-understood.
        let hint = " Nothing was imported. tb_import_preview shows how the source reads; tb_read_spreadsheet shows what is in it."
        if let problem = preview.problems.first { throw TBError("\(source.name): \(problem)" + hint) }
        if let bad = preview.rows.first(where: { $0.kind == .badAmount }) { throw TBError("\(source.name), row \(bad.index + 1): \(bad.note)" + hint) }
        guard preview.includedCount > 0 else { throw TBError("\(source.name): no account rows found." + hint) }

        var e = before
        let priorYear = a.int("prior_year")
        let modeText = a.text("mode") ?? "replace"
        let existing = try a.text("trial_balance").map { try entity($0, in: e) }
        if existing != nil, a.text("new_trial_balance") != nil { throw TBError("Give trial_balance (an existing one) or new_trial_balance (a new one's name), not both.") }
        if existing == nil, modeText != "replace" { throw TBError("mode “\(modeText)” adds to an existing trial balance: say which with trial_balance.") }
        let mode: ImportMode = modeText == "add" ? .append(.add) : (modeText == "add_replace" ? .append(.replace) : .replace)
        let adding = existing != nil && priorYear == nil && mode != .replace

        let newName = a.text("new_trial_balance") ?? TBImporter.suggestedEntityName(fileName: source.name)
        let id: String
        if let existing {
            id = existing.id
        } else {
            if a.text("new_trial_balance") == nil, e.entities.contains(where: { $0.name.caseInsensitiveCompare(newName) == .orderedSame }) {
                throw TBError("There is already a trial balance named “\(newName)”. To import into it, give trial_balance “\(newName)” (and a mode); for another one, give new_trial_balance.")
            }
            id = try e.addEntity(named: newName)
        }
        let met = adding ? e.appendPreview(tb, into: id) : nil

        // Accounts the source names differently from the chart.
        let conflicts = e.accountNameConflicts(in: tb)
        var decisions: [String: AccountNameResolution] = [:]
        var decided: [String] = []
        if a.text("name_conflicts") == "use_file_names" {
            for c in conflicts { decisions[c.accountID] = AccountNameResolution(.useFileName) }
        }
        for r in a.objects("resolutions") {
            let text = r.string("account")
            guard let c = conflicts.first(where: { $0.accountID == text || $0.number == text })
                ?? conflicts.first(where: { $0.accountID.caseInsensitiveCompare(text) == .orderedSame }) else {
                throw TBError("resolutions: “\(text)” isn't an account the source names differently. Those are: \(conflicts.isEmpty ? "none" : conflicts.map(\.number).joined(separator: ", ")).")
            }
            let keep = r.bool("keep_grouping", default: true)
            switch r.string("choice") {
            case "use_file_name": decisions[c.accountID] = AccountNameResolution(.useFileName, keepGrouping: keep)
            case "separate_account":
                let number = r.text("new_number") ?? e.suggestedSeparateNumber(for: c.number)
                decisions[c.accountID] = AccountNameResolution(.separateAccount(number: number), keepGrouping: keep)
            default: decisions[c.accountID] = AccountNameResolution(.keepChartName, keepGrouping: keep)
            }
        }
        for c in conflicts {
            switch decisions[c.accountID]?.choice {
            case .useFileName: decided.append("renamed \(c.number): “\(c.chartName)” → “\(c.fileName)”")
            case .separateAccount(let number): decided.append("\(c.number) “\(c.fileName)” brought in as a separate account, \(number.isEmpty ? "by name" : number)")
            default: decided.append("kept the chart's name for \(c.number): “\(c.chartName)” (the source calls it “\(c.fileName)”)")
            }
        }

        let warnings: [String]
        if let priorYear {
            warnings = try e.importPriorPeriod(tb, into: id, year: priorYear, resolving: decisions)
        } else {
            warnings = try e.importTrialBalance(tb, into: id, resolving: decisions, mode: existing == nil ? .replace : mode)
        }
        let name = e.entity(id)?.name ?? newName
        let action = priorYear.map { "Import \($0) Balances" } ?? (existing == nil ? "Import \(name)" : (adding ? "Add to Trial Balance" : "Replace Trial Balance"))
        let outcome = try commit(url, before: before, after: e, action: action)

        var headline = priorYear.map { "Imported “\(name)” \(e.priorLabel($0)) closing balances" } ?? (existing == nil ? "Imported “\(name)” as a new trial balance" : (adding ? "Added to “\(name)”" : "Replaced the balances of “\(name)”"))
        headline += ": \(tb.accountCount) accounts\(tb.rows.count != tb.accountCount ? " from \(tb.rows.count) rows" : ""), debits \(tb.totalDebits.plain), credits \(tb.totalCredits.plain)"
        headline += tb.total.isZero ? " (in balance)." : " — the source is OUT OF BALANCE by \(tb.total.plain)."
        var notes = MCPServer.readingNotes(source, read.index, read.mapping, preview)
        if let met {
            notes.append("\(met.new) new to the trial balance" + (met.already > 0 ? ", \(met.already) it already had (\(mode == .append(.add) ? "amounts added" : "amounts replaced"))" : ""))
        }
        notes += decided.prefix(30)
        if decided.count > 30 { notes.append("…and \(decided.count - 30) more name differences") }
        notes += warnings.prefix(30).map { "warning: \($0)" }
        if priorYear == nil {
            let ledger = Ledger(outcome.after)
            let off = ledger.total(.unadjusted, entity: id)
            notes.append("“\(name)” now: \(outcome.after.entity(id)?.balances.count ?? 0) balances, unadjusted " + (off.isZero ? "in balance" : "OUT OF BALANCE by \(off.plain)") + ". Ungrouped accounts in the chart: \(outcome.after.ungroupedAccounts.count).")
        }
        return MCPServer.report(headline, outcome, notes: notes)
    }

    // MARK: Trial balances

    func addTrialBalance(_ a: Args) throws -> String {
        let url = try fileURL(a)
        var id = ""
        let outcome = try change(url, "New Trial Balance") { e in
            id = try e.addEntity(named: a.string("name"))
            if let number = a.text("activity_number") { try e.setActivityNumber(number, for: id) }
        }
        return MCPServer.report("Added the trial balance “\(outcome.after.entity(id)?.name ?? a.string("name"))” (id \(id)). It has no balances yet.", outcome)
    }

    func updateTrialBalance(_ a: Args) throws -> String {
        let url = try fileURL(a)
        guard a.has("name") || a.has("activity_number") else { throw TBError("Give a new name, an activity_number, or both.") }
        var id = ""
        let outcome = try change(url, "Edit Trial Balance") { e in
            id = try self.entity(a.string("trial_balance"), in: e).id
            if let name = a.raw("name") { try e.renameEntity(id, to: name) }
            if let number = a.raw("activity_number") { try e.setActivityNumber(number, for: id) }
        }
        let ent = outcome.after.entity(id)
        return MCPServer.report("“\(ent?.name ?? id)”: activity number \(ent?.activityNumber.isEmpty == false ? ent!.activityNumber : "(none)").", outcome)
    }

    func deleteTrialBalance(_ a: Args) throws -> String {
        let url = try fileURL(a)
        var name = "", gone: [String] = []
        let outcome = try change(url, "Delete Trial Balance") { e in
            let ent = try self.entity(a.string("trial_balance"), in: e)
            name = ent.name
            gone = e.entries(touching: ent.id).map(\.number)
            try e.deleteEntity(ent.id)
        }
        return MCPServer.report("Removed the trial balance “\(name)”" + (gone.isEmpty ? "." : ", and with it \(Text.plural(gone.count, "journal entry", "journal entries")): \(gone.joined(separator: ", "))."), outcome)
    }

    func setBalances(_ a: Args) throws -> String {
        let url = try fileURL(a)
        let priorYear = a.int("prior_year")
        var id = "", name = ""
        let outcome = try change(url, "Edit Balances") { e in
            let ent = try self.entity(a.string("trial_balance"), in: e)
            id = ent.id
            name = ent.name
            var given: [(String, Money)] = []
            for (i, line) in a.objects("balances").enumerated() {
                let acct = try self.account(line.string("account"), in: e)
                guard let amount = try MCPServer.signedAmount(line, "balances[\(i)] (\(acct.display))") else {
                    throw TBError("balances[\(i)] (\(acct.display)): give an amount, a debit or a credit.")
                }
                guard !given.contains(where: { $0.0 == acct.id }) else { throw TBError("Account \(acct.display) is listed twice.") }
                given.append((acct.id, amount))
            }
            var balances = a.bool("replace_all") ? [] : e.editableBalances(entity: id, priorYear: priorYear)
            for (account, amount) in given {
                if let i = balances.firstIndex(where: { $0.account == account }) {
                    balances[i].amount = amount
                } else {
                    balances.append(Balance(account: account, amount: amount))
                }
            }
            try e.setBalances(balances, for: id, priorYear: priorYear)
        }
        let after = outcome.after
        var notes: [String] = []
        if let priorYear {
            let total = after.editableBalances(entity: id, priorYear: priorYear).map(\.amount).sum()
            notes.append("\(after.priorLabel(priorYear)) closing balances now " + (total.isZero ? "net to zero." : "are OUT OF BALANCE by \(total.plain)."))
        } else {
            let total = after.entity(id)?.unadjustedTotal ?? .zero
            notes.append("Unadjusted balances now " + (total.isZero ? "net to zero: in balance." : "are OUT OF BALANCE by \(total.plain)."))
        }
        return MCPServer.report("Set \(Text.plural(a.objects("balances").count, "balance")) in “\(name)”\(priorYear.map { " for \($0)" } ?? "").", outcome, notes: notes)
    }

    func removePriorYear(_ a: Args) throws -> String {
        let url = try fileURL(a)
        let year = a.int("year", default: 0)
        var who = "every trial balance"
        let outcome = try change(url, "Remove Prior Year") { e in
            let ent = try a.text("trial_balance").map { try self.entity($0, in: e) }
            if let ent { who = "“\(ent.name)”" }
            let has = e.entities.contains { x in (ent == nil || x.id == ent!.id) && x.priorPeriods.contains { $0.year == year } }
            guard has else {
                let years = Set(e.entities.filter { ent == nil || $0.id == ent!.id }.flatMap { $0.priorPeriods.map(\.year) }).sorted(by: >)
                throw TBError("No balances are stored for \(year)\(ent.map { " in “\($0.name)”" } ?? ""). Stored: \(years.isEmpty ? "no prior years" : years.map(String.init).joined(separator: ", ")).")
            }
            e.deletePriorPeriod(year, entity: ent?.id)
        }
        return MCPServer.report("Removed the \(year) balances from \(who).", outcome)
    }
}
