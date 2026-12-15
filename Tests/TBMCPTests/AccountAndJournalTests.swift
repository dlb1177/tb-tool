import XCTest
import TBCore
@testable import TBMCP

/// The chart of accounts, the grouping list, and journal entries.
final class AccountAndJournalTests: ServerTestCase {

    // MARK: Accounts

    func testAddRenumberAndRenameAnAccount() throws {
        try sampleFile()
        var text = try on("tb_add_account", ["number": "51999", "name": "Suspense", "grouping": "815-MISC"])
        XCTAssertTrue(text.hasPrefix("Added account 51999 Suspense (id 51999, expense, in "), text)
        var e = try engagement
        XCTAssertEqual(e.account("51999")?.grouping, "815-MISC")
        XCTAssertEqual(e.auditLog.last?.action, "Add Account")
        XCTAssertTrue(try onRefused("tb_add_account", ["number": "51999", "name": "Again"]).contains("already in the chart"))

        // Renumbering moves the balances and journal lines with the account.
        try on("tb_post_entry", ["type": "adjusting", "trial_balance": "Ashford", "lines": [["account": "51200", "debit": 5], ["account": "23000", "credit": 5]]])
        text = try on("tb_update_account", ["account": "51200", "number": "51205", "name": "Real Estate Taxes"])
        XCTAssertTrue(text.contains("The account is now 51205 Real Estate Taxes (id 51205)."), text)
        e = try engagement
        XCTAssertNil(e.account("51200"))
        XCTAssertEqual(e.account("51205")?.grouping, "811", "the grouping stays")
        XCTAssertEqual(e.entity("ashford")?.balances.first { $0.account == "51205" }?.amount.plain, "3837.52")
        XCTAssertEqual(e.journalEntries[0].lines[0].account, "51205")
        XCTAssertEqual(e.auditLog.last?.action, "Edit Account")
        XCTAssertEqual(e.auditLog.last?.details, [
            "Account number 51200 → 51205 (“Real Estate Taxes”); its balances and journal lines moved with it",
            "Account 51205 renamed: “Property Taxes” → “Real Estate Taxes”",
        ])
        XCTAssertTrue(try onRefused("tb_update_account", ["account": "51205", "number": "10001"]).contains("already an account in the chart"))
        XCTAssertTrue(try on("tb_update_account", ["account": "51205", "name": "Real Estate Taxes"]).hasPrefix("Nothing changed"))
        XCTAssertTrue(try onRefused("tb_update_account", ["account": "51205"]).contains("Give a new number"))
    }

    /// The way the instructions say to post a book-to-tax difference: only tax income moves.
    func testAMemoAccountMadeHereKeepsTheEntryInTaxIncome() throws {
        try sampleFile()
        let text = try on("tb_add_account", ["number": "M-1.01", "name": "Guaranteed Payment M-1", "grouping": "MEM"])
        XCTAssertTrue(text.hasPrefix("Added account M-1.01 Guaranteed Payment M-1 (id M-1.01, asset, in "), text)
        let before = Ledger(try engagement)
        try on("tb_post_entry", ["type": "tax-only", "trial_balance": "Ashford", "description": "Guaranteed Payment M-1",
                                 "lines": [["account": "M-1.01", "debit": 40], ["account": "40000", "credit": 40]]])
        let after = Ledger(try engagement)
        XCTAssertEqual(after.netIncome(.book, entity: "ashford"), before.netIncome(.book, entity: "ashford"))
        XCTAssertEqual(after.netIncome(.tax, entity: "ashford"), before.netIncome(.tax, entity: "ashford") + Money(cents: 40_00))
        XCTAssertTrue(try on("tb_accounts", ["grouping": "MEM"]).contains("M-1.01"))
    }

    func testDeleteAccountsNeedsForceWhenInUse() throws {
        try sampleFile()
        try on("tb_add_account", ["number": "51999", "name": "Suspense"])
        let before = try Data(contentsOf: file)
        var text = try onRefused("tb_delete_accounts", ["accounts": ["51999", "51250"]])
        XCTAssertTrue(text.hasPrefix("Nothing was deleted: 1 of the 2 accounts is in use."), text)
        XCTAssertTrue(text.contains("51250 Travel:\n  Ashford: 2026 unadjusted balance of 16.08"), text)
        XCTAssertTrue(text.contains("force true"), text)
        XCTAssertEqual(try Data(contentsOf: file), before)

        text = try on("tb_delete_accounts", ["accounts": ["51999"]])
        XCTAssertTrue(text.hasPrefix("Deleted 1 account: 51999 Suspense."), text)
        XCTAssertEqual(try engagement.auditLog.last?.action, "Delete Account")

        text = try on("tb_delete_accounts", ["accounts": ["51250", "51260"], "force": true])
        XCTAssertTrue(text.contains("Now out of balance"), text)
        XCTAssertTrue(text.contains("Ashford: the 2026 unadjusted trial balance is now out of balance by"), text)
        let e = try engagement
        XCTAssertNil(e.account("51250"))
        XCTAssertNil(e.account("51260"))
        XCTAssertEqual(e.auditLog.last?.action, "Delete Accounts")
        XCTAssertTrue(try on("tb_check").contains("problem"), "what was left out of balance stays in the data check")
    }

    func testSetGroupingsIsAllOrNothing() throws {
        try createFile()
        try importFixture("Summit_TB_Ashford_2026-12-31.csv", as: "Ashford")
        XCTAssertEqual(try engagement.ungroupedAccounts.count, 35)

        var before = try Data(contentsOf: file)
        var text = try onRefused("tb_set_groupings", ["assignments": [
            ["grouping": "L01", "accounts": ["10001"]],
            ["grouping": "802", "accounts": ["40000", "99999"]],
            ["grouping": "NOPE", "accounts": ["42000"]],
        ]])
        XCTAssertTrue(text.hasPrefix("Nothing was changed:"), text)
        XCTAssertTrue(text.contains("assignments[1]: no account “99999”."), text)
        XCTAssertTrue(text.contains("assignments[2]: No grouping “NOPE”"), text)
        XCTAssertEqual(try Data(contentsOf: file), before, "one bad name and nothing is assigned")

        text = try on("tb_set_groupings", ["assignments": [
            ["grouping": "L01", "accounts": ["10001"]],
            ["grouping": "802", "accounts": ["40000", "42000", "Late Fee / Admin Fee", "49000"]],
            ["grouping": "LAWN CARE", "accounts": ["51225"]],
        ]])
        XCTAssertTrue(text.hasPrefix("Grouped 6 accounts."), text)
        XCTAssertTrue(text.contains("Ungrouped accounts left: 29."), text)
        var e = try engagement
        XCTAssertEqual(e.account("46000")?.grouping, "802")
        XCTAssertEqual(e.account("51225")?.grouping, "815-LAWN", "a subgroup is found by its name")
        XCTAssertEqual(e.account("40000")?.type, .revenue)
        XCTAssertEqual(e.auditLog.last?.action, "Set Grouping")

        before = try Data(contentsOf: file)
        text = try onRefused("tb_set_groupings", ["assignments": [["grouping": "802", "accounts": ["10001"]], ["grouping": "L01", "accounts": ["10001"]]]])
        XCTAssertTrue(text.contains("is given two groupings"), text)
        XCTAssertEqual(try Data(contentsOf: file), before)

        text = try on("tb_set_groupings", ["assignments": [["grouping": NSNull(), "accounts": ["10001", "40000"]]]])
        XCTAssertTrue(text.hasPrefix("Took 2 accounts out of their groupings."), text)
        e = try engagement
        XCTAssertNil(e.account("10001")?.grouping)
        XCTAssertEqual(e.auditLog.last?.action, "Clear Grouping")
    }

    // MARK: Groupings

    func testAddChangeAndDeleteGroupings() throws {
        try sampleFile()
        var text = try on("tb_add_grouping", ["name": "Solar credits", "code": "K15X", "section": "Sch. K Accounts", "type": "revenue"])
        XCTAssertTrue(text.hasPrefix("Added the grouping "), text)
        XCTAssertEqual(try engagement.grouping("K15X")?.type, .revenue)
        XCTAssertEqual(try engagement.auditLog.last?.action, "Add Grouping")
        XCTAssertTrue(try onRefused("tb_add_grouping", ["name": "No type", "code": "K16X", "section": "Sch. K Accounts"]).contains("needs an account type"))
        XCTAssertTrue(try onRefused("tb_add_grouping", ["name": "No section", "code": "K16X", "type": "revenue"]).contains("needs a section"))
        XCTAssertTrue(try onRefused("tb_add_grouping", ["name": "Taken", "code": "802", "section": "8825 Accounts", "type": "revenue"]).contains("802"))

        text = try on("tb_add_grouping", ["name": "Snow removal", "parent": "815"])
        XCTAssertTrue(text.hasPrefix("Added the subgroup "), text)
        var e = try engagement
        let sub = try XCTUnwrap(e.groupings.first { $0.name == "Snow removal" })
        XCTAssertEqual(sub.parent, "815")
        XCTAssertEqual(sub.section, "8825 Accounts")
        XCTAssertEqual(e.auditLog.last?.action, "Add Subgroup")

        try on("tb_set_groupings", ["assignments": [["grouping": sub.id, "accounts": ["51225"]]]])
        text = try on("tb_update_grouping", ["grouping": sub.id, "name": "Snow and ice", "code": "815S"])
        e = try engagement
        XCTAssertEqual(e.grouping(sub.id)?.name, "Snow and ice")
        XCTAssertEqual(e.grouping(sub.id)?.code, "815S")
        XCTAssertEqual(e.grouping(sub.id)?.parent, "815", "what wasn't given stays")
        XCTAssertEqual(e.auditLog.last?.action, "Edit Grouping")

        // A null parent makes it a grouping of its own; a change of type carries to its accounts.
        try on("tb_update_grouping", ["grouping": sub.id, "parent": NSNull(), "type": "asset"])
        e = try engagement
        XCTAssertNil(e.grouping(sub.id)?.parent)
        XCTAssertEqual(e.account("51225")?.type, .asset)
        try on("tb_update_grouping", ["grouping": sub.id, "parent": "815"])
        XCTAssertEqual(try engagement.account("51225")?.type, .expense, "a subgroup takes its grouping's type")
        XCTAssertTrue(try onRefused("tb_update_grouping", ["grouping": sub.id, "parent": "815-MISC"]).contains("itself a subgroup"))

        // Deleting a subgroup moves its accounts up; deleting a grouping un-groups them.
        text = try on("tb_delete_grouping", ["grouping": sub.id])
        XCTAssertTrue(text.contains("1 account moved up to"), text)
        XCTAssertEqual(try engagement.account("51225")?.grouping, "815")
        text = try on("tb_delete_grouping", ["grouping": "802"])
        XCTAssertTrue(text.contains("4 accounts are now ungrouped."), text)
        e = try engagement
        XCTAssertNil(e.grouping("802"))
        XCTAssertNil(e.account("40000")?.grouping)
        XCTAssertEqual(e.auditLog.last?.action, "Delete Grouping")
        XCTAssertTrue(try onRefused("tb_delete_grouping", ["grouping": "802"]).contains("No grouping “802”"))
        XCTAssertTrue(try on("tb_combine_shared_codes").hasPrefix("Nothing changed"), "the standard list shares no codes")
    }

    func testCombineSharedCodes() throws {
        try sampleFile()
        // A file from before codes had to be unique: two groupings on one tax line.
        var old = try engagement
        old.groupings.append(Grouping(id: "802-B", code: "802", name: "Ancillary income", section: "8825 Accounts", type: .revenue))
        let i = try XCTUnwrap(old.accounts.firstIndex { $0.id == "46000" })
        old.accounts[i].grouping = "802-B"
        try Store.save(old, to: file)
        XCTAssertEqual(try engagement.sharedGroupingCodes.map(\.code), ["802"])
        XCTAssertTrue(try on("tb_check").contains("802"), "the data check says so")

        let text = try on("tb_combine_shared_codes")
        XCTAssertTrue(text.hasPrefix("Combined 1 shared code"), text)
        let e = try engagement
        XCTAssertTrue(e.sharedGroupingCodes.isEmpty)
        XCTAssertTrue(e.issues().isEmpty, "\(e.issues())")
        XCTAssertNotNil(e.account("46000")?.grouping, "accounts stay grouped")
        XCTAssertEqual(e.auditLog.last?.action, "Combine Shared Codes")
        XCTAssertFalse(e.auditLog.last?.details.isEmpty ?? true)
        XCTAssertTrue(try on("tb_combine_shared_codes").hasPrefix("Nothing changed"))
    }

    func testChartAndGroupingListGoOutAndComeBackIn() throws {
        try sampleFile()
        let out = root.appendingPathComponent("Exports", isDirectory: true)
        var text = try on("tb_export_chart", ["path": out.appendingPathComponent("chart.json").path])
        XCTAssertTrue(text.hasPrefix("Wrote 47 accounts to"), text)
        try on("tb_export_chart", ["path": out.appendingPathComponent("chart.csv").path])
        text = try on("tb_export_grouping_list", ["path": out.appendingPathComponent("list.json").path])
        XCTAssertTrue(text.hasPrefix("Wrote \(GroupingList.standard.groupings.count) groupings to"), text)
        try on("tb_export_grouping_list", ["path": out.appendingPathComponent("list.csv").path])
        XCTAssertEqual(try ChartTransfer.read(url: out.appendingPathComponent("chart.csv")).accounts.count, 47)
        XCTAssertEqual(try GroupingTransfer.read(url: out.appendingPathComponent("list.csv")).groupings.count, GroupingList.standard.groupings.count)

        // Exports never write over something unless told to, and never over a trial balance file.
        XCTAssertTrue(try onRefused("tb_export_chart", ["path": out.appendingPathComponent("chart.json").path]).contains("already a file at"))
        try on("tb_export_chart", ["path": out.appendingPathComponent("chart.json").path, "overwrite": true])
        XCTAssertTrue(try onRefused("tb_export_chart", ["path": file.path, "overwrite": true]).contains("never writes over one"))
        XCTAssertTrue(try onRefused("tb_export_chart", ["path": out.appendingPathComponent("chart.xlsx").path]).contains("should end .json or .csv"))

        // A second client's file takes the chart's groupings, and then the list.
        let other = client.appendingPathComponent("Other/2026")
        try call("tb_create_file", ["folder": other.path, "client_name": "Summit Storage II, LLC", "period_end": "2026-12-31", "make_binder_folders": false])
        let otherFile = other.appendingPathComponent("Summit Storage II, LLC 2026 Trial Balance.json")
        try call("tb_import_trial_balance", ["file": otherFile.path, "source": try incoming("Summit_TB_Ashford_2026-12-31.csv").path])
        text = try call("tb_import_chart", ["file": otherFile.path, "source": out.appendingPathComponent("chart.json").path, "dry_run": true])
        XCTAssertTrue(text.hasPrefix("DRY RUN: nothing was changed.\nMatched 35 of 47 accounts in chart.json: 35 groupings set"), text)
        XCTAssertTrue(text.contains("12 source accounts aren't in this chart"), text)
        XCTAssertEqual(try Store.load(otherFile).ungroupedAccounts.count, 35)
        text = try call("tb_import_chart", ["file": otherFile.path, "source": out.appendingPathComponent("chart.json").path, "add_missing": true])
        XCTAssertTrue(text.contains("12 accounts added"), text)
        var e = try Store.load(otherFile)
        XCTAssertEqual(e.accounts.count, 47)
        XCTAssertTrue(e.ungroupedAccounts.isEmpty)
        XCTAssertEqual(e.auditLog.last?.action, "Import Chart of Accounts")

        // The grouping list: a dry run, then a replace with a shorter list leaves accounts ungrouped.
        var short = GroupingList(name: "Short List", groupings: GroupingList.standard.groupings.filter { $0.section != "8825 Accounts" })
        short.entityTypes = []
        let shortURL = out.appendingPathComponent("short.json")
        try GroupingTransfer.json(short).write(to: shortURL)
        text = try call("tb_import_grouping_list", ["file": otherFile.path, "source": shortURL.path, "dry_run": true])
        XCTAssertTrue(text.hasPrefix("DRY RUN: nothing was changed."), text)
        XCTAssertTrue(text.contains("would be left ungrouped"), text)
        XCTAssertEqual(try Store.load(otherFile), e)
        text = try call("tb_import_grouping_list", ["file": otherFile.path, "source": shortURL.path])
        e = try Store.load(otherFile)
        XCTAssertEqual(e.groupingListName, "Short List")
        XCTAssertNil(e.grouping("802"))
        XCTAssertFalse(e.ungroupedAccounts.isEmpty)
        XCTAssertEqual(e.auditLog.last?.action, "Import Grouping List")

        // Back to the standard list kept on the Mac (here: the built-in one).
        text = try call("tb_import_grouping_list", ["file": otherFile.path, "standard_list": "standard", "mode": "merge"])
        XCTAssertNotNil(try Store.load(otherFile).grouping("802"))
        XCTAssertTrue(try refused("tb_import_grouping_list", ["file": otherFile.path]).contains("Give source"))
        XCTAssertTrue(try refused("tb_import_grouping_list", ["file": otherFile.path, "standard_list": "Nope"]).contains("No standard grouping list"))
    }

    // MARK: Journal entries

    func testPostAllFourKinds() throws {
        try fullFile()
        var text = try on("tb_post_entry", ["type": "adjusting", "trial_balance": "Ashford", "description": "Accrue property tax", "date": "2026-12-15",
                                            "lines": [["account": "51200", "debit": "1,500.00", "memo": "Q4 bill"], ["account": "Customer Deposits - Ashford", "credit": 1500]]])
        XCTAssertTrue(text.hasPrefix("Posted AJE-1."), text)
        // A reclassifying entry may span trial balances, a trial balance on each line.
        text = try on("tb_post_entry", ["type": "reclassifying", "description": "Allocate management fee", "lines": [
            ["trial_balance": "Ashford", "account": "51155", "debit": 300], ["trial_balance": "Brighton", "account": "51155", "amount": "-300.00"],
        ]])
        XCTAssertTrue(text.hasPrefix("Posted RJE-1."), text)
        text = try on("tb_post_entry", ["type": "tax-only", "trial_balance": "Clayton", "description": "Tax depreciation", "number": "TJE-7", "next_year": "blank",
                                        "lines": [["account": "51180", "amount": 1000], ["account": "14299", "amount": -1000]]])
        XCTAssertTrue(text.hasPrefix("Posted TJE-7."), text)
        text = try on("tb_post_entry", ["type": "eliminating", "description": "Eliminate investment in subsidiaries", "lines": [
            ["trial_balance": "Ashford", "account": "32000", "debit": 181441.23, "memo": "Subsidiary equity"],
            ["trial_balance": "Brighton", "account": "32000", "debit": 1079935.33],
            ["trial_balance": "Clayton", "account": "32000", "debit": 177824.67],
            ["trial_balance": "West Clayton", "account": "32000", "debit": 120555.49],
            ["trial_balance": "Parent", "account": "49600", "debit": 56864.14],
            ["trial_balance": "Parent", "account": "16100", "credit": 216234.74],
            ["trial_balance": "Parent", "account": "16200", "credit": 628885.54],
            ["trial_balance": "Parent", "account": "16300", "credit": 235583.83],
            ["trial_balance": "Parent", "account": "16400", "credit": 535916.75],
        ]])
        XCTAssertTrue(text.hasPrefix("Posted EJE-1."), text)

        let e = try engagement
        XCTAssertEqual(Reports(e).sortedEntries().map(\.number), ["AJE-1", "RJE-1", "TJE-7", "EJE-1"])
        let aje = try XCTUnwrap(e.journalEntries.first { $0.number == "AJE-1" })
        XCTAssertEqual(aje.date, "2026-12-15")
        XCTAssertEqual(aje.lines.map { "\($0.entity) \($0.account) \($0.amount.plain) \($0.memo)" }, ["ashford 51200 1500.00 Q4 bill", "ashford 23000 -1500.00 "])
        XCTAssertEqual(e.journalEntries.first { $0.number == "RJE-1" }?.lines.map(\.entity), ["ashford", "brighton"])
        XCTAssertEqual(e.journalEntries.first { $0.number == "TJE-7" }?.rollForward, .withoutAmounts)
        XCTAssertEqual(e.journalEntries.first { $0.number == "EJE-1" }?.date, "2026-12-31", "the year end unless a date is given")
        XCTAssertEqual(e.auditLog.suffix(4).map(\.action), ["Post AJE-1", "Post RJE-1", "Post TJE-7", "Post EJE-1"])
        XCTAssertTrue(e.issues().isEmpty)

        let ledger = Ledger(e)
        XCTAssertEqual(ledger.value(.adjusted, entity: "ashford", account: "51200").plain, "5337.52")
        XCTAssertEqual(ledger.value(.tax, entity: "clayton", account: "51180").cents - ledger.value(.book, entity: "clayton", account: "51180").cents, 100_000)
        XCTAssertTrue(ledger.eliminationsTotal().isZero)
        XCTAssertTrue(ledger.consolidatedTotal(.book).isZero)
        XCTAssertTrue(try on("tb_summary").contains("Journal entries: 4 (AJE 1, RJE 1, TJE 1, EJE 1)"))
    }

    func testARefusedEntryReportsThePostingRulesWordForWord() throws {
        try sampleFile()
        let before = try Data(contentsOf: file)
        // The engine's own words, for the same entry.
        var bad = JournalEntry(number: "AJE-1", type: .adjusting, date: "2026-12-31", lines: [
            JELine(entity: "ashford", account: "51200", amount: Money(cents: 150_000)),
            JELine(entity: "ashford", account: "99999", amount: Money(cents: -140_000)),
            JELine(entity: "parent", account: "33000", amount: Money(cents: -100)),
        ])
        bad.pending = false
        let rules = try engagement.validationErrors(for: bad)
        XCTAssertEqual(rules.count, 3)

        let text = try onRefused("tb_post_entry", ["type": "adjusting", "trial_balance": "Ashford", "lines": [
            ["account": "51200", "debit": "1500.00"], ["account": "99999", "credit": "1400"], ["account": "33000", "trial_balance": "Parent", "credit": "1"],
        ]])
        XCTAssertTrue(text.hasPrefix("AJE-1 was not posted. The posting rules it breaks:\n" + rules.joined(separator: "\n")), text)
        XCTAssertTrue(text.contains("Line 2: account “99999” isn't in the chart of accounts."), text)
        XCTAssertTrue(text.contains("Out of balance by 99.00: debits 1,500.00, credits 1,401.00."), text)
        XCTAssertTrue(text.contains("An adjusting entry must post to a single trial balance. Only reclassifying and eliminating entries can span trial balances."), text)
        XCTAssertTrue(text.contains("tb_add_account"), "and what would help")
        XCTAssertEqual(try Data(contentsOf: file), before, "nothing is written when an entry is refused")

        // Other rules: a real date, two lines, a number not in use, a trial balance, an amount.
        XCTAssertTrue(try onRefused("tb_post_entry", ["type": "adjusting", "trial_balance": "Ashford", "date": "2026-13-01",
                                                      "lines": [["account": "51200", "debit": 1], ["account": "23000", "credit": 1]]]).contains("The date must be a real date in YYYY-MM-DD form."))
        XCTAssertTrue(try onRefused("tb_post_entry", ["type": "adjusting", "trial_balance": "Ashford", "lines": [["account": "51200", "debit": 0]]])
            .contains("An entry needs at least two lines."))
        XCTAssertTrue(try onRefused("tb_post_entry", ["type": "adjusting", "lines": [["account": "51200", "debit": 1], ["account": "23000", "credit": 1]]])
            .contains("Line 1: choose a trial balance."))
        var text2 = try onRefused("tb_post_entry", ["type": "adjusting", "trial_balance": "Dover", "lines": [["account": "51200", "debit": 1], ["account": "23000"]]])
        XCTAssertTrue(text2.contains("Line 2: enter a debit or a credit."), text2)
        XCTAssertTrue(text2.contains("No trial balance named “Dover”. This file has: Ashford, Parent."), text2)
        text2 = try onRefused("tb_post_entry", ["type": "adjusting", "trial_balance": "Ashford", "lines": [["account": "51200", "debit": 1, "credit": 1], ["account": "23000", "credit": 1]]])
        XCTAssertTrue(text2.contains("Line 1: enter a debit or a credit, not both."), text2)
        text2 = try onRefused("tb_post_entry", ["type": "adjusting", "trial_balance": "Ashford", "lines": [["account": "51200", "debit": "0.125"], ["account": "23000", "credit": 1]]])
        XCTAssertTrue(text2.contains("more than two decimals"), text2)

        try on("tb_post_entry", ["type": "adjusting", "trial_balance": "Ashford", "lines": [["account": "51200", "debit": 1], ["account": "23000", "credit": 1]]])
        XCTAssertTrue(try onRefused("tb_post_entry", ["type": "adjusting", "trial_balance": "Ashford", "number": "aje-1",
                                                      "lines": [["account": "51200", "debit": 1], ["account": "23000", "credit": 1]]]).contains("Entry number aje-1 is already used."))
        XCTAssertEqual(try engagement.journalEntries.count, 1)
    }

    func testEditDuplicateAndDeleteEntries() throws {
        try sampleFile()
        try on("tb_post_entry", ["type": "adjusting", "trial_balance": "Ashford", "description": "Accrue property tax",
                                 "lines": [["account": "51200", "debit": 1500], ["account": "23000", "credit": 1500]]])
        let id = try XCTUnwrap(try engagement.journalEntries.first).id

        var text = try on("tb_update_entry", ["entry": "AJE-1", "description": "Accrue Q4 property tax", "date": "2026-12-30", "next_year": "amounts"])
        XCTAssertTrue(text.hasPrefix("Saved AJE-1."), text)
        var je = try XCTUnwrap(try engagement.entry(id))
        XCTAssertEqual(je.description, "Accrue Q4 property tax")
        XCTAssertEqual(je.date, "2026-12-30")
        XCTAssertEqual(je.rollForward, .withAmounts)
        XCTAssertEqual(je.lines.count, 2, "lines not given are not touched")
        XCTAssertEqual(try engagement.auditLog.last?.action, "Edit AJE-1")

        // New lines replace the old ones, on the trial balance the entry already posts to.
        try on("tb_update_entry", ["entry": id, "lines": [["account": "51200", "debit": 1800], ["account": "23000", "credit": 1000], ["account": "51240", "credit": 800]]])
        je = try XCTUnwrap(try engagement.entry(id))
        XCTAssertEqual(je.lines.map { "\($0.entity) \($0.account) \($0.amount.plain)" }, ["ashford 51200 1800.00", "ashford 23000 -1000.00", "ashford 51240 -800.00"])

        // A change that breaks a rule is refused and nothing is saved.
        let before = try Data(contentsOf: file)
        text = try onRefused("tb_update_entry", ["entry": "AJE-1", "lines": [["account": "51200", "debit": 1800], ["account": "23000", "credit": 1000]]])
        XCTAssertTrue(text.hasPrefix("AJE-1 was not changed. The posting rules it breaks:\nOut of balance by 800.00"), text)
        XCTAssertEqual(try Data(contentsOf: file), before)
        XCTAssertTrue(try on("tb_update_entry", ["entry": "AJE-1", "date": "2026-12-30"]).hasPrefix("Nothing changed"))

        // A new kind takes the next number of that kind.
        text = try on("tb_update_entry", ["entry": "AJE-1", "type": "reclassifying"])
        XCTAssertTrue(text.contains("AJE-1 is now RJE-1, the next reclassifying number."), text)
        XCTAssertEqual(try engagement.entry(id)?.type, .reclassifying)

        text = try on("tb_duplicate_entry", ["entry": "RJE-1", "description": "Second copy"])
        XCTAssertTrue(text.hasPrefix("Posted RJE-2, a copy of RJE-1."), text)
        var e = try engagement
        let copy = try XCTUnwrap(e.journalEntries.first { $0.number == "RJE-2" })
        XCTAssertEqual(copy.lines, je.lines)
        XCTAssertEqual(copy.description, "Second copy")
        XCTAssertEqual(copy.rollForward, .withAmounts)
        XCTAssertNotEqual(copy.id, id)

        text = try on("tb_delete_entries", ["entries": ["RJE-1", "rje-2"]])
        XCTAssertTrue(text.hasPrefix("Deleted 2 journal entries: RJE-1, RJE-2."), text)
        e = try engagement
        XCTAssertTrue(e.journalEntries.isEmpty)
        XCTAssertEqual(e.auditLog.last?.action, "Delete Journal Entries")
        XCTAssertTrue(try onRefused("tb_delete_entries", ["entries": ["RJE-1"]]).contains("No journal entry “RJE-1”"))
    }

    func testNextYearTreatmentAndReordering() throws {
        try sampleFile()
        for description in ["First", "Second", "Third", "Fourth"] {
            try on("tb_post_entry", ["type": "adjusting", "trial_balance": "Ashford", "description": description,
                                     "lines": [["account": "51200", "debit": 10], ["account": "23000", "credit": 10]]])
        }
        try on("tb_post_entry", ["type": "tax-only", "trial_balance": "Ashford", "description": "Tax", "lines": [["account": "51200", "debit": 10], ["account": "23000", "credit": 10]]])

        var text = try on("tb_set_next_year", ["treatment": "reversal", "entries": ["AJE-1", "AJE-3"]])
        XCTAssertTrue(text.hasPrefix("2 entries set to “roll forward as reversal”: AJE-1, AJE-3."), text)
        try on("tb_set_next_year", ["treatment": "amounts", "kind": "tax-only"])
        var e = try engagement
        XCTAssertEqual(Reports(e).sortedEntries().map(\.rollForward), [.reversal, .none, .reversal, .none, .withAmounts])
        XCTAssertEqual(e.auditLog.last?.action, "Set Roll Forward")
        try on("tb_set_next_year", ["treatment": "none", "all": true])
        XCTAssertTrue(try engagement.journalEntries.allSatisfy { $0.rollForward == .none })
        XCTAssertTrue(try onRefused("tb_set_next_year", ["treatment": "blank"]).contains("Say which entries"))

        // An unbroken run: one way to renumber, and it is done.
        text = try on("tb_reorder_entries", ["move": ["AJE-4"], "target": "AJE-1"])
        XCTAssertTrue(text.hasPrefix("Renumbered 4 entries."), text)
        e = try engagement
        XCTAssertEqual(Reports(e).sortedEntries().filter { $0.type == .adjusting }.map(\.description), ["Fourth", "First", "Second", "Third"])
        XCTAssertEqual(e.auditLog.last?.action, "Reorder Journal Entries")
        XCTAssertEqual(e.auditLog.last?.details.count, 1)
        XCTAssertTrue(e.auditLog.last?.details[0].contains("AJE-4 → AJE-1, AJE-1 → AJE-2") ?? false, e.auditLog.last?.details[0] ?? "")
        XCTAssertTrue(try on("tb_reorder_entries", ["move": ["AJE-1"], "target": "AJE-2"]).hasPrefix("Nothing changed"))
        XCTAssertTrue(try onRefused("tb_reorder_entries", ["move": ["TJE-1"], "target": "AJE-2"]).contains("An entry stays among the entries of its own kind"))

        // With a gap in the numbers there is a choice, and it has to be made.
        try on("tb_delete_entries", ["entries": ["AJE-2"]])
        let before = try Data(contentsOf: file)
        text = try onRefused("tb_reorder_entries", ["move": ["AJE-4"], "target": "AJE-1", "position": "after"])
        XCTAssertTrue(text.contains("have gaps in their numbers (AJE-1, AJE-3, AJE-4)"), text)
        XCTAssertTrue(text.contains("numbering “same”") && text.contains("“from_one” numbers them AJE-1 to AJE-3"), text)
        XCTAssertEqual(try Data(contentsOf: file), before)
        try on("tb_reorder_entries", ["move": ["AJE-4"], "target": "AJE-1", "position": "after", "numbering": "same"])
        e = try engagement
        XCTAssertEqual(Reports(e).sortedEntries().filter { $0.type == .adjusting }.map { "\($0.number) \($0.description)" }, ["AJE-1 Fourth", "AJE-3 Third", "AJE-4 Second"])
        try on("tb_reorder_entries", ["move": ["AJE-4"], "target": "AJE-1", "numbering": "from_one"])
        e = try engagement
        XCTAssertEqual(Reports(e).sortedEntries().filter { $0.type == .adjusting }.map { "\($0.number) \($0.description)" }, ["AJE-1 Second", "AJE-2 Fourth", "AJE-3 Third"])
    }

    func testAnEntryRolledForwardWithoutAmountsIsCompleted() throws {
        try sampleFile()
        try on("tb_post_entry", ["type": "tax-only", "trial_balance": "Ashford", "description": "Tax depreciation", "next_year": "blank",
                                 "lines": [["account": "51180", "debit": 1000], ["account": "14299", "credit": 1000]]])
        try on("tb_roll_forward", ["roll_binder": false])
        let next = client.appendingPathComponent("2027/Summit Storage, LLC 2027 Trial Balance.json")
        XCTAssertTrue(try call("tb_journal_entries", ["file": next.path]).contains("needs amounts"))
        XCTAssertTrue(try call("tb_check", ["file": next.path]).contains("1 journal entry waiting for amounts: TJE-1"))
        XCTAssertTrue(try refused("tb_duplicate_entry", ["file": next.path, "entry": "TJE-1"]).contains("waiting for amounts"))

        // Its description can change while it waits; amounts complete it.
        var text = try call("tb_update_entry", ["file": next.path, "entry": "TJE-1", "description": "Tax depreciation 2027"])
        XCTAssertTrue(text.contains("still waiting for amounts"), text)
        XCTAssertTrue(try XCTUnwrap(try Store.load(next).journalEntries.first).pending)
        text = try call("tb_update_entry", ["file": next.path, "entry": "TJE-1", "lines": [["account": "51180", "debit": 1200], ["account": "14299", "credit": 1200]]])
        XCTAssertTrue(text.contains("now complete"), text)
        let je = try XCTUnwrap(try Store.load(next).journalEntries.first)
        XCTAssertFalse(je.pending)
        XCTAssertEqual(je.lines.map(\.amount.plain), ["1200.00", "-1200.00"])
        XCTAssertEqual(je.description, "Tax depreciation 2027")
    }

    // MARK: References

    func testReferencesToBinderFiles() throws {
        try sampleFile()
        try on("tb_binder_add_files", ["sources": [try incoming("Ashford - QuickBooks style.xlsx").path, try note("Tax bill.txt").path, try note("Statement.txt").path], "folder": "2000"])
        // Posted with a reference by index.
        var text = try on("tb_post_entry", ["type": "adjusting", "trial_balance": "Ashford", "description": "Accrue property tax",
                                            "lines": [["account": "51200", "debit": 1500], ["account": "23000", "credit": 1500]],
                                            "references": [["path": "2000.02", "note": "County bill"]]])
        XCTAssertTrue(text.contains("  ref: 2000 Client Financials/2000.02 Tax bill.txt — County bill"), text)

        // A workbook needs its tab; the tab's name and the cells are tidied.
        text = try onRefused("tb_edit_references", ["entry": "AJE-1", "add": [["path": "2000.01"]]])
        XCTAssertTrue(text.contains("Choose the tab of “2000.01 Ashford - QuickBooks style.xlsx” this entry refers to. Its tabs: Trial Balance, Notes."), text)
        XCTAssertTrue(try onRefused("tb_edit_references", ["entry": "AJE-1", "add": [["path": "2000.01", "sheet": "Summary"]]]).contains("has no tab named “Summary”"))
        XCTAssertTrue(try onRefused("tb_edit_references", ["entry": "AJE-1", "add": [["path": "2000.01", "sheet": "Notes", "cells": "over there"]]]).contains("isn't a cell reference"))
        XCTAssertTrue(try onRefused("tb_edit_references", ["entry": "AJE-1", "add": [["path": "2000.02", "sheet": "Notes"]]]).contains("isn't an Excel workbook"))
        XCTAssertTrue(try onRefused("tb_edit_references", ["entry": "AJE-1", "add": [["path": "2000.09"]]]).contains("Nothing in the binder at"))
        XCTAssertTrue(try onRefused("tb_edit_references", ["add": [["path": "2000.02"]]]).contains("Say which entry"))

        text = try on("tb_edit_references", ["entry": "AJE-1", "add": [["path": "2000 Client Financials/2000.01 Ashford - QuickBooks style.xlsx", "sheet": "trial balance", "cells": "$b$4 : d10"]]])
        XCTAssertTrue(text.contains("['Trial Balance'!B4:D10]"), text)
        var je = try XCTUnwrap(try engagement.journalEntries.first)
        XCTAssertEqual(je.references.map(\.path), ["2000 Client Financials/2000.02 Tax bill.txt", "2000 Client Financials/2000.01 Ashford - QuickBooks style.xlsx"])
        XCTAssertEqual(je.references[1].sheet, "Trial Balance")
        XCTAssertEqual(je.references[1].cells, "B4:D10")
        XCTAssertEqual(try engagement.auditLog.last?.action, "Edit AJE-1")
        XCTAssertTrue(try on("tb_edit_references", ["entry": "AJE-1", "add": [["path": "2000.02"]]]).contains("already refers to"))

        // The file is moved behind the server's back: the check finds it, and relink repairs it.
        try fm.moveItem(at: binder.appendingPathComponent("2000 Client Financials/2000.02 Tax bill.txt"), to: binder.appendingPathComponent("4000 Support/2000.02 Tax bill.txt"))
        text = try on("tb_check")
        XCTAssertTrue(text.contains("AJE-1: the referenced file “2000 Client Financials/2000.02 Tax bill.txt” can't be found; a file of that name is at"), text)
        XCTAssertTrue(try on("tb_journal_entries", ["entry": "AJE-1"]).contains("(FILE NOT FOUND)"))
        text = try on("tb_edit_references", ["relink": [["from": "2000 Client Financials/2000.02 Tax bill.txt", "to": "4000 Support/2000.02 Tax bill.txt"]]])
        XCTAssertTrue(text.contains("Relinked “2000 Client Financials/2000.02 Tax bill.txt” to “4000 Support/2000.02 Tax bill.txt”: 1 reference in AJE-1"), text)
        je = try XCTUnwrap(try engagement.journalEntries.first)
        XCTAssertEqual(je.references[0].path, "4000 Support/2000.02 Tax bill.txt")
        XCTAssertEqual(je.references[0].note, "County bill")
        XCTAssertEqual(try engagement.auditLog.last?.action, "Relink File")
        XCTAssertTrue(try on("tb_check").hasPrefix("Clean"))

        text = try on("tb_edit_references", ["entry": "AJE-1", "remove": ["4000 Support/2000.02 Tax bill.txt"]])
        XCTAssertTrue(text.contains("Removed 1 reference to “4000 Support/2000.02 Tax bill.txt” from AJE-1"), text)
        XCTAssertEqual(try engagement.journalEntries.first?.references.count, 1)
        XCTAssertEqual(try engagement.auditLog.last?.action, "Remove Link")
        XCTAssertTrue(fm.fileExists(atPath: binder.appendingPathComponent("4000 Support/2000.02 Tax bill.txt").path), "the file itself is never touched")
        XCTAssertTrue(try onRefused("tb_edit_references", ["entry": "AJE-1", "remove": ["4000 Support/2000.02 Tax bill.txt"]]).contains("No reference recorded as"))
        XCTAssertTrue(try onRefused("tb_edit_references", ["entry": "AJE-1"]).contains("Give references to add"))
    }
}
