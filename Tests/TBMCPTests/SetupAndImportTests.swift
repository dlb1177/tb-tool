import XCTest
import TBCore
@testable import TBMCP

/// Starting a file, rolling it forward, and bringing trial balances in.
final class SetupAndImportTests: ServerTestCase {

    // MARK: A new file

    func testCreateFileMakesTheFileTheFoldersAndTheFirstLogLine() throws {
        try createFile()
        let e = try engagement
        XCTAssertEqual(e.name, "Summit Storage, LLC")
        XCTAssertEqual(e.periodEnd, "2026-12-31")
        XCTAssertEqual(e.binder.entityType, "Partnership (Form 1065)")
        XCTAssertEqual(e.binder.clientNumber, "SS1")
        XCTAssertEqual(e.groupingListName, GroupingList.standardName)
        XCTAssertEqual(e.groupings.count, GroupingList.standard.groupings.count)
        XCTAssertTrue(e.entities.isEmpty)
        XCTAssertTrue(exists("2000 Client Financials"))
        XCTAssertTrue(exists("5000 Permanent Files/5010 PY Tax Returns"))

        XCTAssertEqual(e.auditLog.count, 1)
        XCTAssertEqual(e.auditLog[0].action, "Created the file")
        XCTAssertEqual(e.auditLog[0].actor, ServerTestCase.actor)
        XCTAssertTrue(e.auditLog[0].actor.name.hasPrefix("Claude (MCP) for "))
        XCTAssertEqual(e.auditLog[0].details, ["Summit Storage, LLC 2026 Trial Balance.json", "Binder folders made from the standard layout: 9"])
        XCTAssertNil(e.auditLogBreak)

        // It never writes over a file that is there.
        let again = try refused("tb_create_file", ["folder": binder.path, "client_name": "Summit Storage, LLC", "period_end": "2026-12-31"])
        XCTAssertTrue(again.contains("is already in"), again)
        XCTAssertTrue(try refused("tb_create_file", ["folder": binder.path, "client_name": "X", "period_end": "12/31/2026"]).contains("YYYY-MM-DD"))
        XCTAssertTrue(try refused("tb_create_file", ["folder": binder.path, "client_name": "X", "period_end": "2026-12-31", "entity_type": "Cooperative"]).contains("isn't an entity type"))
        XCTAssertTrue(try refused("tb_create_file", ["folder": binder.path, "client_name": "X", "period_end": "2026-12-31", "grouping_list": "No Such List"]).contains("No standard grouping list"))
    }

    func testCreateFileCanSkipTheFoldersAndTakeAName() throws {
        let year = client.appendingPathComponent("2025")
        let text = try call("tb_create_file", ["folder": year.path, "client_name": "Summit Storage, LLC", "period_end": "2025-12-31",
                                               "file_name": "Summit 2025", "make_binder_folders": false])
        XCTAssertTrue(text.contains("Summit 2025.json"), text)
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: year.path), ["Summit 2025.json"])
        XCTAssertEqual(try Store.load(year.appendingPathComponent("Summit 2025.json")).auditLog[0].details, ["Summit 2025.json"])
    }

    func testUpdateSettingsChangesOnlyWhatIsGiven() throws {
        try createFile()
        let text = try on("tb_update_settings", ["engagement": "2026 Form 1065", "tax_id": "00-0000000", "reviewed_by": "R. Lee", "firm": ""])
        XCTAssertTrue(text.contains("Binder details changed"), text)
        var e = try engagement
        XCTAssertEqual(e.binder.engagement, "2026 Form 1065")
        XCTAssertEqual(e.binder.taxID, "00-0000000")
        XCTAssertEqual(e.binder.reviewedBy, "R. Lee")
        XCTAssertEqual(e.binder.firm, "")
        XCTAssertEqual(e.binder.preparedBy, "J. Avery", "left alone")
        XCTAssertEqual(e.name, "Summit Storage, LLC")
        XCTAssertEqual(e.auditLog.last?.action, "Edit Settings")

        try on("tb_update_settings", ["client_name": "Summit Storage Holdings, LLC", "period_end": "2026-06-30"])
        e = try engagement
        XCTAssertEqual(e.name, "Summit Storage Holdings, LLC")
        XCTAssertEqual(e.periodEnd, "2026-06-30")
        XCTAssertEqual(e.auditLog.last?.details, ["Client name: “Summit Storage, LLC” → “Summit Storage Holdings, LLC”", "Year end: 2026-12-31 → 2026-06-30"])

        XCTAssertTrue(try on("tb_update_settings", ["tax_id": "00-0000000"]).hasPrefix("Nothing changed"))
        XCTAssertEqual(try engagement.auditLog.count, e.auditLog.count, "a change that changes nothing isn't logged")
        XCTAssertTrue(try onRefused("tb_update_settings", ["client_name": " "]).contains("can't be empty"))
        XCTAssertTrue(try onRefused("tb_update_settings", ["period_end": "2026-02-30"]).contains("isn't a date"))
    }

    // MARK: Backups and the change log

    func testTheFileIsBackedUpOnceBeforeTheFirstWriteOfASession() throws {
        try createFile()
        let backups = binder.appendingPathComponent("TB Backups")
        XCTAssertFalse(fm.fileExists(atPath: backups.path), "a new file has nothing to back up")
        let original = try Data(contentsOf: file)

        try on("tb_add_trial_balance", ["name": "Ashford"])
        var copies = try fm.contentsOfDirectory(atPath: backups.path)
        XCTAssertEqual(copies.count, 1)
        XCTAssertNotNil(copies[0].range(of: #"^Summit Storage, LLC 2026 Trial Balance \d{4}-\d{2}-\d{2} \d{6}\.json$"#, options: .regularExpression), copies[0])
        XCTAssertEqual(try Data(contentsOf: backups.appendingPathComponent(copies[0])), original, "the backup is the file as it was before the change")

        try on("tb_add_trial_balance", ["name": "Parent"])
        try on("tb_update_trial_balance", ["trial_balance": "Parent", "activity_number": "5"])
        copies = try fm.contentsOfDirectory(atPath: backups.path)
        XCTAssertEqual(copies.count, 1, "once per session, not once per write")

        // Reading never backs up or writes.
        let other = MCPServer(options: options())
        _ = try other.callTool("tb_summary", ["file": file.path])
        _ = try other.callTool("tb_check", ["file": file.path])
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: backups.path).count, 1)
        // The backups are not part of the binder.
        XCTAssertFalse(try on("tb_binder_tree").contains("TB Backups"))
    }

    func testEveryWriteAddsAChangeLogLineSayingItWasClaude() throws {
        try createFile()
        try on("tb_add_trial_balance", ["name": "Ashford", "activity_number": "1"])
        let e = try engagement
        XCTAssertEqual(e.auditLog.map(\.action), ["Created the file", "New Trial Balance"])
        let line = try XCTUnwrap(e.auditLog.last)
        XCTAssertEqual(line.actor.name, "Claude (MCP) for Jordan Avery")
        XCTAssertEqual(line.actor.account, "javery")
        XCTAssertEqual(line.actor.computer, "Test Mac")
        XCTAssertEqual(line.details, ["Added trial balance “Ashford”"])
        XCTAssertNil(e.auditLogBreak, "the log's seal still holds")
    }

    // MARK: Importing

    func testImportANewTrialBalance() throws {
        try createFile()
        let text = try on("tb_import_trial_balance", ["source": try incoming("Summit_TB_Ashford_2026-12-31.csv").path])
        XCTAssertTrue(text.hasPrefix("Imported “Ashford” as a new trial balance: 35 accounts, debits 563050.45, credits 563050.45 (in balance)."), text)
        XCTAssertTrue(text.contains("read: sheet “Summit_TB_Ashford_2026-12-31.csv”, header row 1, A=Account # + Name, B=Debit, C=Credit"), text)
        XCTAssertTrue(text.contains("skipped: 1 total lines"), text)
        XCTAssertTrue(text.contains("Ungrouped accounts in the chart: 35."), text)
        let e = try engagement
        XCTAssertEqual(e.entities.map(\.name), ["Ashford"])
        XCTAssertEqual(e.entities[0].balances.count, 35)
        XCTAssertTrue(e.entities[0].unadjustedTotal.isZero)
        XCTAssertEqual(e.account("10001")?.name, "Ashford Checking (1042) - 2")
        XCTAssertEqual(e.auditLog.last?.action, "Import Ashford")

        // The same name again is not silently replaced.
        let again = try onRefused("tb_import_trial_balance", ["source": try incoming("Summit_TB_Ashford_2026-12-31.csv").path])
        XCTAssertTrue(again.contains("There is already a trial balance named “Ashford”"), again)
        XCTAssertEqual(try engagement, e)
    }

    func testImportFromExcelATextFileAndCellsAsText() throws {
        try createFile()
        var text = try on("tb_import_trial_balance", ["source": try incoming("Ashford - QuickBooks style.xlsx").path, "new_trial_balance": "Ashford"])
        XCTAssertTrue(text.contains("read: sheet “Trial Balance”"), text)
        text = try on("tb_import_trial_balance", ["source": try incoming("Clayton - normal balances.txt").path, "new_trial_balance": "Clayton"])
        XCTAssertTrue(text.contains("(in balance)"), text)
        text = try on("tb_import_trial_balance", [
            "text": "Account\tDebit\tCredit\n10900 Petty Cash\t250.00\t\n32000 Member's Equity - Summit Storage LLC\t\t250.00\n",
            "source_name": "Client email of January 12", "new_trial_balance": "Dover",
        ])
        XCTAssertTrue(text.hasPrefix("Imported “Dover” as a new trial balance: 2 accounts, debits 250.00, credits 250.00"), text)
        let e = try engagement
        XCTAssertEqual(e.entities.map(\.name), ["Ashford", "Clayton", "Dover"])
        XCTAssertEqual(e.entity("dover")?.source, "Client email of January 12")
        XCTAssertTrue(e.entities.allSatisfy { $0.unadjustedTotal.isZero })

        // A file in the binder can be named by its index.
        try on("tb_binder_add_files", ["sources": [try incoming("Summit_TB_Parent_2026-12-31.csv").path], "folder": "2000"])
        try on("tb_import_trial_balance", ["source": "2000.01", "new_trial_balance": "Parent"])
        XCTAssertEqual(try engagement.entity("parent")?.balances.count, 12)
    }

    func testImportModesReplaceAddAndAddReplace() throws {
        try sampleFile()
        let extra = "Account,Debit,Credit\n10001 Ashford Checking (1042) - 2,100.00,\n10900 Petty Cash,50.00,\n32000 Member's Equity - Summit Storage LLC,,150.00\n"

        var text = try on("tb_import_trial_balance", ["text": extra, "trial_balance": "Ashford", "mode": "add"])
        XCTAssertTrue(text.hasPrefix("Added to “Ashford”: 3 accounts"), text)
        XCTAssertTrue(text.contains("1 new to the trial balance, 2 it already had (amounts added)"), text)
        var ashford = try XCTUnwrap(try engagement.entity("ashford"))
        XCTAssertEqual(ashford.balances.first { $0.account == "10001" }?.amount.plain, "12743.59")
        XCTAssertEqual(ashford.balances.first { $0.account == "10900" }?.amount.plain, "50.00")
        XCTAssertEqual(ashford.balances.count, 36)
        XCTAssertEqual(try engagement.auditLog.last?.action, "Add to Trial Balance")

        text = try on("tb_import_trial_balance", ["text": extra, "trial_balance": "Ashford", "mode": "add_replace"])
        XCTAssertTrue(text.contains("(amounts replaced)"), text)
        ashford = try XCTUnwrap(try engagement.entity("ashford"))
        XCTAssertEqual(ashford.balances.first { $0.account == "10001" }?.amount.plain, "100.00")

        text = try on("tb_import_trial_balance", ["source": try incoming("Summit_TB_Ashford_2026-12-31.csv").path, "trial_balance": "Ashford"])
        XCTAssertTrue(text.hasPrefix("Replaced the balances of “Ashford”"), text)
        ashford = try XCTUnwrap(try engagement.entity("ashford"))
        XCTAssertEqual(ashford.balances.count, 35)
        XCTAssertEqual(ashford.balances.first { $0.account == "10001" }?.amount.plain, "12643.59")
        XCTAssertEqual(try engagement.auditLog.last?.action, "Replace Trial Balance")

        XCTAssertTrue(try onRefused("tb_import_trial_balance", ["text": extra, "mode": "add"]).contains("say which with trial_balance"))
        XCTAssertTrue(try onRefused("tb_import_trial_balance", ["text": extra, "trial_balance": "Ashford", "new_trial_balance": "Other"]).contains("not both"))
    }

    func testImportPriorYearAndRemoveIt() throws {
        try sampleFile()
        let text = try on("tb_import_trial_balance", ["source": try incoming("Summit_TB_Ashford_2026-12-31.csv").path, "trial_balance": "Ashford", "prior_year": 2025])
        XCTAssertTrue(text.hasPrefix("Imported “Ashford” PP1 2025 closing balances"), text)
        var e = try engagement
        XCTAssertEqual(e.priorYears, [2025])
        XCTAssertEqual(e.entity("ashford")?.balances.count, 35, "this year's balances are left alone")
        XCTAssertEqual(e.auditLog.last?.action, "Import 2025 Balances")
        XCTAssertTrue(try onRefused("tb_import_trial_balance", ["source": try incoming("Summit_TB_Ashford_2026-12-31.csv").path, "trial_balance": "Ashford", "prior_year": 2026])
            .contains("2026 isn't a prior year"))

        XCTAssertTrue(try onRefused("tb_remove_prior_year", ["year": 2024]).contains("No balances are stored for 2024"))
        XCTAssertTrue(try on("tb_remove_prior_year", ["year": 2025, "trial_balance": "Ashford"]).hasPrefix("Removed the 2025 balances from “Ashford”."))
        e = try engagement
        XCTAssertEqual(e.priorYears, [])
        XCTAssertEqual(e.auditLog.last?.action, "Remove Prior Year")
    }

    func testImportResolvesAccountNameConflicts() throws {
        try sampleFile()
        let source = "Account,Debit,Credit\n10001 Operating Account,100.00,\n14100 Land Parcel B,40.00,\n32000 Member's Equity - Summit Storage LLC,,140.00\n"

        // By default the chart's name stands, and the answer says so.
        var text = try on("tb_import_trial_balance", ["text": source, "new_trial_balance": "Dover"])
        XCTAssertTrue(text.contains("kept the chart's name for 10001: “Ashford Checking (1042) - 2” (the source calls it “Operating Account”)"), text)
        XCTAssertEqual(try engagement.account("10001")?.name, "Ashford Checking (1042) - 2")

        // One account takes the file's name; the other is a different account altogether.
        text = try on("tb_import_trial_balance", ["text": source, "new_trial_balance": "Easton", "resolutions": [
            ["account": "10001", "choice": "use_file_name"],
            ["account": "14100", "choice": "separate_account", "new_number": "14110", "keep_grouping": false],
        ]])
        XCTAssertTrue(text.contains("renamed 10001: “Ashford Checking (1042) - 2” → “Operating Account”"), text)
        XCTAssertTrue(text.contains("14100 “Land Parcel B” brought in as a separate account, 14110"), text)
        var e = try engagement
        XCTAssertEqual(e.account("10001")?.name, "Operating Account")
        XCTAssertEqual(e.account("14100")?.name, "Land - Ashford")
        XCTAssertEqual(e.account("14110")?.name, "Land Parcel B")
        XCTAssertNil(e.account("14110")?.grouping)
        XCTAssertEqual(e.entity("easton")?.balances.map(\.account), ["10001", "14110", "32000"])

        // Every conflict at once.
        text = try on("tb_import_trial_balance", ["text": "Account,Debit,Credit\n14100 Land,40.00,\n32000 Equity,,40.00\n", "new_trial_balance": "Fenton", "name_conflicts": "use_file_names"])
        e = try engagement
        XCTAssertEqual(e.account("14100")?.name, "Land")
        XCTAssertEqual(e.account("32000")?.name, "Equity")

        XCTAssertTrue(try onRefused("tb_import_trial_balance", ["text": source, "new_trial_balance": "Gorham", "resolutions": [["account": "51000", "choice": "use_file_name"]]])
            .contains("isn't an account the source names differently"))
    }

    func testKeepNamesWholeAndSourcesThatCannotBeRead() throws {
        try createFile()
        try on("tb_import_trial_balance", ["source": try incoming("Summit_TB_Parent_2026-12-31.csv").path, "new_trial_balance": "Parent", "keep_names_whole": true])
        let e = try engagement
        XCTAssertNil(e.account("16100"))
        XCTAssertNotNil(e.account("16100 Investment in Subsidiary - Ashford"), "the name is the account, number and all")

        let before = try Data(contentsOf: file)
        var text = try onRefused("tb_import_trial_balance", ["text": "Notes\nnothing here but 1 remark\n", "new_trial_balance": "Empty"])
        XCTAssertTrue(text.contains("Nothing was imported"), text)
        text = try onRefused("tb_import_trial_balance", ["source": try incoming("Ashford - QuickBooks style.xlsx").path, "sheet": "Summary"])
        XCTAssertTrue(text.contains("has no sheet named “Summary”. Sheets: Trial Balance, Notes."), text)
        text = try onRefused("tb_import_trial_balance", ["source": root.appendingPathComponent("Incoming/nothing.csv").path])
        XCTAssertTrue(text.contains("There is no file at"), text)
        XCTAssertTrue(try onRefused("tb_import_trial_balance", [:]).contains("Give “source”"))
        XCTAssertEqual(try Data(contentsOf: file), before, "a refused import changes nothing")
    }

    // MARK: Trial balances and balances by hand

    func testAddRenameAndRemoveATrialBalance() throws {
        try sampleFile()
        var text = try on("tb_add_trial_balance", ["name": "Dover", "activity_number": "4"])
        XCTAssertTrue(text.contains("(id dover)"), text)
        XCTAssertTrue(try onRefused("tb_add_trial_balance", ["name": "dover"]).contains("already a trial balance named"))

        text = try on("tb_update_trial_balance", ["trial_balance": "Dover", "name": "Dover Road", "activity_number": "7"])
        XCTAssertTrue(text.contains("“Dover Road”: activity number 7."), text)
        var e = try engagement
        XCTAssertEqual(e.entity("dover")?.name, "Dover Road")
        XCTAssertEqual(e.entity("dover")?.activityNumber, "7")
        XCTAssertEqual(e.auditLog.last?.action, "Edit Trial Balance")
        XCTAssertTrue(try onRefused("tb_update_trial_balance", ["trial_balance": "Ashford", "activity_number": "7"]).contains("Activity 7 is already “Dover Road”"))
        XCTAssertTrue(try onRefused("tb_update_trial_balance", ["trial_balance": "Ashford"]).contains("Give a new name"))
        try on("tb_update_trial_balance", ["trial_balance": "dover", "activity_number": ""])
        XCTAssertEqual(try engagement.entity("dover")?.activityNumber, "")

        // Its own entries go with it; an elimination that uses it stands in the way.
        try on("tb_post_entry", ["type": "adjusting", "trial_balance": "Ashford", "lines": [["account": "51200", "debit": 5], ["account": "23000", "credit": 5]]])
        try on("tb_post_entry", ["type": "eliminating", "lines": [["trial_balance": "Ashford", "account": "32000", "debit": 5], ["trial_balance": "Parent", "account": "16100", "credit": 5]]])
        XCTAssertTrue(try onRefused("tb_delete_trial_balance", ["trial_balance": "Ashford"]).contains("is used by eliminating entry EJE-1"))
        try on("tb_delete_entries", ["entries": ["EJE-1"]])
        text = try on("tb_delete_trial_balance", ["trial_balance": "Ashford"])
        XCTAssertTrue(text.hasPrefix("Removed the trial balance “Ashford”, and with it 1 journal entry: AJE-1."), text)
        e = try engagement
        XCTAssertEqual(e.entities.map(\.name), ["Parent", "Dover Road"])
        XCTAssertTrue(e.journalEntries.isEmpty)
        XCTAssertNotNil(e.account("10001"), "the accounts stay in the chart")
    }

    func testSetBalancesByHand() throws {
        try sampleFile()
        try on("tb_add_trial_balance", ["name": "Dover"])
        var text = try on("tb_set_balances", ["trial_balance": "Dover", "balances": [
            ["account": "10001", "debit": "1,250.00"], ["account": "32000", "credit": 1000], ["account": "Rent/Lease Income", "amount": "-250"],
        ]])
        XCTAssertTrue(text.contains("Set 3 balances in “Dover”."), text)
        XCTAssertTrue(text.contains("net to zero: in balance"), text)
        var dover = try XCTUnwrap(try engagement.entity("dover"))
        XCTAssertEqual(dover.balances.map { "\($0.account) \($0.amount.plain)" }, ["10001 1250.00", "32000 -1000.00", "40000 -250.00"])
        XCTAssertEqual(try engagement.auditLog.last?.action, "Edit Balances")

        // Only the accounts listed change; the answer says when it no longer balances.
        text = try on("tb_set_balances", ["trial_balance": "Dover", "balances": [["account": "10001", "amount": 1300]]])
        XCTAssertTrue(text.contains("OUT OF BALANCE by 50.00"), text)
        dover = try XCTUnwrap(try engagement.entity("dover"))
        XCTAssertEqual(dover.balances.count, 3)

        text = try on("tb_set_balances", ["trial_balance": "Dover", "replace_all": true, "balances": [["account": "10001", "debit": 10], ["account": "32000", "credit": 10]]])
        dover = try XCTUnwrap(try engagement.entity("dover"))
        XCTAssertEqual(dover.balances.filter { !$0.amount.isZero }.map(\.account), ["10001", "32000"])

        // A prior year, by hand.
        text = try on("tb_set_balances", ["trial_balance": "Dover", "prior_year": 2025, "balances": [["account": "10001", "debit": 75], ["account": "32000", "credit": 75]]])
        XCTAssertTrue(text.contains("PP1 2025 closing balances now net to zero."), text)
        XCTAssertEqual(try engagement.editableBalances(entity: "dover", priorYear: 2025).count, 2)

        // What it refuses: unknown accounts, both sides at once, fractions of a cent, nothing at all.
        let before = try Data(contentsOf: file)
        XCTAssertTrue(try onRefused("tb_set_balances", ["trial_balance": "Dover", "balances": [["account": "99999", "amount": 1]]]).contains("No account “99999”"))
        XCTAssertTrue(try onRefused("tb_set_balances", ["trial_balance": "Dover", "balances": [["account": "10001", "debit": 1, "credit": 2]]]).contains("a debit or a credit, not both"))
        XCTAssertTrue(try onRefused("tb_set_balances", ["trial_balance": "Dover", "balances": [["account": "10001", "amount": "1.005"]]]).contains("more than two decimals"))
        XCTAssertTrue(try onRefused("tb_set_balances", ["trial_balance": "Dover", "balances": [["account": "10001", "amount": "lots"]]]).contains("is not an amount"))
        XCTAssertTrue(try onRefused("tb_set_balances", ["trial_balance": "Dover", "balances": [["account": "10001"]]]).contains("give an amount, a debit or a credit"))
        XCTAssertTrue(try onRefused("tb_set_balances", ["trial_balance": "Dover", "balances": [["account": "10001", "amount": 1], ["account": "10001", "amount": 2]]]).contains("listed twice"))
        XCTAssertEqual(try Data(contentsOf: file), before)
    }

    // MARK: Roll forward

    /// A year's work: a file, entries marked each way, and a binder with a document, a
    /// document to leave a placeholder for, one to leave behind, and a reference.
    func yearOfWork() throws {
        try sampleFile()
        try on("tb_binder_add_files", ["sources": [try note("Trial balance.txt").path, try note("Bank statement.txt").path, try note("Scratch.txt").path], "folder": "2000"])
        try on("tb_post_entry", ["type": "adjusting", "trial_balance": "Ashford", "description": "Accrue property tax", "next_year": "reversal",
                                 "lines": [["account": "51200", "debit": 1500], ["account": "23000", "credit": 1500]],
                                 "references": [["path": "2000.02", "note": "Statement"]]])
        try on("tb_post_entry", ["type": "tax-only", "trial_balance": "Ashford", "description": "Tax depreciation", "next_year": "blank",
                                 "lines": [["account": "51180", "debit": 1000], ["account": "14299", "credit": 1000]]])
        try on("tb_post_entry", ["type": "reclassifying", "trial_balance": "Ashford", "description": "One-off reclass",
                                 "lines": [["account": "51160", "debit": 11.29], ["account": "51180", "credit": 11.29]]])
        try on("tb_sign_off", ["paths": ["2000.01"], "level": "prepared"])
    }

    func testRollForwardDryRunChangesNothing() throws {
        try yearOfWork()
        let before = try Data(contentsOf: file)
        let text = try on("tb_roll_forward", ["dry_run": true, "binder_choices": [["path": "2000.02", "choice": "placeholder"], ["path": "2000.03", "choice": "skip"]]])
        XCTAssertTrue(text.hasPrefix("DRY RUN: nothing was changed.\nRoll forward 2026 → 2027: year end 2027-12-31."), text)
        XCTAssertTrue(text.contains("/2027/Summit Storage, LLC 2027 Trial Balance.json"), text)
        XCTAssertTrue(text.contains("Journal entries: 1 without amounts · 1 as a reversal · 1 left behind."), text)
        XCTAssertTrue(text.contains("as a reversal: AJE-1") && text.contains("without amounts (to be completed): TJE-1") && text.contains("left behind: RJE-1"), text)
        XCTAssertTrue(text.contains("9 folders; files: 1 copied, 1 left as placeholders, 1 left behind."), text)
        XCTAssertFalse(fm.fileExists(atPath: client.appendingPathComponent("2027").path))
        XCTAssertEqual(try Data(contentsOf: file), before)
    }

    func testRollForwardMakesNextYearsFileAndBinder() throws {
        try yearOfWork()
        let before = try Data(contentsOf: file)
        let text = try on("tb_roll_forward", ["binder_choices": [["path": "2000.02", "choice": "placeholder"], ["path": "2000 Client Financials/2000.03 Scratch.txt", "choice": "skip"]],
                                              "keep_links": true])
        XCTAssertTrue(text.contains("Done: 9 folders created, 1 file copied without tags, 1 placeholder left."), text)
        XCTAssertEqual(try Data(contentsOf: file), before, "this year's file is not changed")

        let next = client.appendingPathComponent("2027")
        let nextFile = next.appendingPathComponent("Summit Storage, LLC 2027 Trial Balance.json")
        let e = try Store.load(nextFile)
        XCTAssertEqual(e.periodEnd, "2027-12-31")
        XCTAssertEqual(e.rolledForwardFrom, "Summit Storage, LLC 2026 Trial Balance.json")
        XCTAssertEqual(e.priorYears, [2026])
        XCTAssertTrue(e.entities.allSatisfy(\.balances.isEmpty), "the new year starts empty unless told to carry the balance sheet")
        XCTAssertEqual(e.journalEntries.map(\.number).sorted(), ["AJE-1", "TJE-1"])
        let reversal = try XCTUnwrap(e.journalEntries.first { $0.number == "AJE-1" })
        XCTAssertEqual(reversal.date, "2027-01-01")
        XCTAssertEqual(reversal.lines.map(\.amount.plain), ["-1500.00", "1500.00"])
        XCTAssertTrue(try XCTUnwrap(e.journalEntries.first { $0.number == "TJE-1" }).pending)
        XCTAssertTrue(e.signOffs.isEmpty)
        XCTAssertEqual(e.auditLog.map(\.action), ["Rolled forward from 2026", "Binder rolled forward"])
        XCTAssertTrue(e.auditLog.allSatisfy { $0.actor == ServerTestCase.actor })

        // The binder: one copied, one a placeholder (and the reference follows it), one left behind.
        let folder = next.appendingPathComponent("2000 Client Financials")
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: folder.path).sorted(), ["2000.01 Trial balance.txt", "2000.02 (PLACEHOLDER) Bank statement.txt.txt"])
        XCTAssertEqual(reversal.references.map(\.path), ["2000 Client Financials/2000.02 (PLACEHOLDER) Bank statement.txt.txt"])
        XCTAssertTrue(fm.fileExists(atPath: next.appendingPathComponent("5000 Permanent Files/5010 PY Tax Returns").path))
        XCTAssertTrue(exists("2000 Client Financials/2000.03 Scratch.txt"), "nothing leaves this year's binder")

        // The new year is found, and it won't be rolled over the top of.
        XCTAssertTrue(try call("tb_find_files", ["folder": client.path]).hasPrefix("2 trial balance files"))
        XCTAssertTrue(try call("tb_summary", ["file": nextFile.path]).contains("Rolled forward from: Summit Storage, LLC 2026 Trial Balance.json"))
        XCTAssertTrue(try onRefused("tb_roll_forward").contains("is already in"))
    }

    func testRollForwardCarryingTheBalanceSheetAndItsLimits() throws {
        try yearOfWork()
        XCTAssertTrue(try onRefused("tb_roll_forward", ["opening": "carry_balance_sheet"]).contains("needs close_into"))
        XCTAssertTrue(try onRefused("tb_roll_forward", ["opening": "carry_balance_sheet", "close_into": "40000"]).contains("Choose the equity account"))
        // Next year's binder goes inside the client's folder, nowhere else.
        let elsewhere = root.appendingPathComponent("Somewhere else/2027")
        XCTAssertTrue(try onRefused("tb_roll_forward", ["destination_folder": elsewhere.path]).contains("outside the client's folder"))
        XCTAssertTrue(try onRefused("tb_roll_forward", ["destination_folder": binder.path, "roll_binder": true]).contains("can't be rolled into its own folder"))
        XCTAssertFalse(fm.fileExists(atPath: elsewhere.path))

        let text = try on("tb_roll_forward", ["opening": "carry_balance_sheet", "close_into": "32000", "roll_binder": false,
                                              "destination_folder": client.appendingPathComponent("FY2027").path, "file_name": "Summit 2027", "keep_prior_years": 1])
        XCTAssertTrue(text.contains("income and expenses closed into 32000 Member's Equity - Summit Storage LLC"), text)
        let dir = client.appendingPathComponent("FY2027")
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: dir.path), ["Summit 2027.json"], "no binder was asked for")
        let e = try Store.load(dir.appendingPathComponent("Summit 2027.json"))
        let ashford = try XCTUnwrap(e.entity("ashford"))
        XCTAssertTrue(ashford.unadjustedTotal.isZero)
        XCTAssertNil(ashford.balances.first { $0.account == "40000" }, "income starts at zero")
        XCTAssertNotNil(ashford.balances.first { $0.account == "14100" })
        XCTAssertTrue(e.journalEntries.allSatisfy(\.references.isEmpty), "links stay behind unless asked for")
    }
}
