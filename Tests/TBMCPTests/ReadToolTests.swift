import XCTest
import TBCore
@testable import TBMCP

/// The tools that only read.
final class ReadToolTests: ServerTestCase {

    func testFindFilesListsEachFileWithWhatIsOpen() throws {
        var text = try call("tb_find_files", ["folder": client.path])
        XCTAssertTrue(text.hasPrefix("No trial balance files under"), text)
        XCTAssertTrue(text.contains("tb_create_file"))

        try sampleFile()
        text = try call("tb_find_files", ["folder": client.path])
        XCTAssertTrue(text.hasPrefix("1 trial balance file under"), text)
        XCTAssertTrue(text.contains("Summit Storage, LLC 2026 Trial Balance.json"))
        XCTAssertTrue(text.contains("client: Summit Storage, LLC · year ended 2026-12-31"))
        XCTAssertTrue(text.contains("trial balances (2): Ashford, Parent"))
        XCTAssertTrue(text.contains("accounts: 47 (0 ungrouped) · journal entries: 0"))
        XCTAssertTrue(text.contains("binder: 9 folders, 0 files (0 placeholders)"))
        XCTAssertTrue(text.contains("open: 2 trial balances with no activity number"))
        // The backups beside the file are not trial balances to work on.
        XCTAssertTrue(fm.fileExists(atPath: binder.appendingPathComponent("TB Backups").path))
        XCTAssertEqual(text.components(separatedBy: ".json").count - 1, 1)
        // Looking no deeper than the client's folder finds nothing.
        XCTAssertTrue(try call("tb_find_files", ["folder": client.path, "max_depth": 0]).hasPrefix("No trial balance files"))
        XCTAssertTrue(try refused("tb_find_files", ["folder": client.appendingPathComponent("2031").path]).contains("There is no folder"))
    }

    func testSummaryAndCheck() throws {
        try sampleFile()
        let summary = try on("tb_summary")
        XCTAssertTrue(summary.contains("Summit Storage, LLC — year ended 2026-12-31"))
        XCTAssertTrue(summary.contains("Client no. SS1 · Entity type Partnership (Form 1065) · Firm Example CPAs · Prepared by J. Avery"), summary)
        XCTAssertTrue(summary.contains("ashford\tAshford\t\tSummit_TB_Ashford_2026-12-31.csv\t35\t563050.45\t0.00\t34793.51\t34793.51"), summary)
        XCTAssertTrue(summary.contains("Journal entries: 0 (AJE 0, RJE 0, TJE 0, EJE 0)"))
        XCTAssertTrue(summary.contains("Chart of accounts: 47 accounts, 0 ungrouped"))

        var check = try on("tb_check")
        XCTAssertTrue(check.hasPrefix("Clean: no problems found."), check)
        XCTAssertTrue(check.contains("2 trial balances with no activity number: Ashford, Parent"))

        // Something loose in the binder, an unindexed file, and an ungrouped account all show.
        try Data("x".utf8).write(to: binder.appendingPathComponent("Loose letter.txt"))
        try Data("x".utf8).write(to: binder.appendingPathComponent("4000 Support/Bank statement.pdf"))
        try on("tb_add_account", ["number": "51999", "name": "Suspense"])
        check = try on("tb_check")
        XCTAssertTrue(check.contains("1 account isn't grouped: 51999 Suspense"), check)
        XCTAssertTrue(check.contains("Binder: 1 loose file beside the trial balance: Loose letter.txt"), check)
        XCTAssertTrue(check.contains("Binder: 1 item with no index: 4000 Support/Bank statement.pdf"), check)
    }

    func testAccountsFiltersAndPaging() throws {
        try sampleFile()
        var text = try on("tb_accounts", ["limit": 5])
        XCTAssertTrue(text.hasPrefix("47 accounts (of 47 in the chart; 0 ungrouped)"), text)
        XCTAssertTrue(text.contains("id\tnumber\tname\ttype\tgrouping id\tgrouping\tconsolidated book"))
        XCTAssertTrue(text.contains("10001\t10001\tAshford Checking (1042) - 2\tasset\tL01\tL01 · CASH\t12643.59"), text)
        XCTAssertTrue(text.contains("[Showing accounts 1–5 of 47. Call again with offset 5 for more.]"))
        text = try on("tb_accounts", ["limit": 5, "offset": 45])
        XCTAssertTrue(text.contains("[Showing accounts 46–47 of 47.]"), text)

        text = try on("tb_accounts", ["search": "partner contributions"])
        XCTAssertTrue(text.hasPrefix("3 accounts"), text)
        text = try on("tb_accounts", ["grouping": "802"])
        XCTAssertTrue(text.hasPrefix("4 accounts"), text)
        XCTAssertTrue(text.contains("40000\t40000\tRent/Lease Income\trevenue\t802\t802 · GROSS RENTS\t-76156.28"), text)
        text = try on("tb_accounts", ["trial_balance": "Parent"])
        XCTAssertTrue(text.hasPrefix("12 accounts"), text)

        try on("tb_add_account", ["name": "Suspense"])
        text = try on("tb_accounts", ["ungrouped": true])
        XCTAssertTrue(text.hasPrefix("1 account (of 48 in the chart; 1 ungrouped)"), text)
        XCTAssertTrue(text.contains("Suspense\t\tSuspense\t"), "an account with no number is known by its name: \(text)")
        XCTAssertTrue(text.contains("(ungrouped)"))
        XCTAssertTrue(try onRefused("tb_accounts", ["grouping": "ZZZ"]).contains("No grouping “ZZZ”"))
    }

    func testGroupingsOutline() throws {
        try sampleFile()
        let text = try on("tb_groupings", ["search": "815"])
        XCTAssertTrue(text.contains("id\tcode\tname\tsection\taccount type\tsubgroup of\taccounts"))
        XCTAssertTrue(text.contains("815\t815\tOTHER\t8825 Accounts\texpense\t\t0"), text)
        XCTAssertTrue(text.contains("815-MISC\t\t  MISCELLANEOUS\t8825 Accounts\texpense\t815\t"), text)
        XCTAssertFalse(text.contains("L01"))
        XCTAssertTrue(try on("tb_groupings", ["search": "no such line"]).contains("(no grouping matches)"))
    }

    func testTrialBalanceAndConsolidation() throws {
        try sampleFile()
        try on("tb_post_entry", ["type": "tax-only", "trial_balance": "Ashford", "description": "Tax depreciation",
                                 "lines": [["account": "51180", "debit": "1000"], ["account": "14299", "credit": "1000"]]])

        var text = try on("tb_trial_balance", ["trial_balance": "Ashford", "search": "accumulated depreciation"])
        XCTAssertTrue(text.contains("Account\tName\tGrp\tUnadjusted\tAJE\tAdjusted\tRJE\tFinal (Book)\tTJE\tTax Basis"), text)
        XCTAssertTrue(text.contains("14299\tAccumulated Depreciation\tL09B\t-24981.09\t0.00\t-24981.09\t0.00\t-24981.09\t-1000.00\t-25981.09"), text)

        text = try on("tb_trial_balance", ["trial_balance": "ashford", "basis": "tax", "limit": 3])
        XCTAssertTrue(text.contains("Account\tName\tGrp\tTax Basis\n"), text)
        XCTAssertTrue(text.contains("[Showing rows 1–3 of 35. Call again with offset 3 for more.]"), text)
        XCTAssertTrue(text.contains("\tTotal (zero when in balance)\t\t0.00"), "the totals are given even when the rows are cut: \(text)")
        XCTAssertTrue(text.contains("\tNet income (loss)\t\t33793.51"), text)

        text = try on("tb_trial_balance", ["trial_balance": "Ashford", "by_grouping": true, "basis": "book", "limit": 4])
        XCTAssertTrue(text.contains("Code\tGrouping\tFinal (Book)"), text)
        XCTAssertTrue(text.contains("802\tGROSS RENTS\t-84269.15"), text)

        // No trial balance named: the consolidation.
        text = try on("tb_trial_balance", ["search": "checking"])
        XCTAssertTrue(text.hasPrefix("Consolidating Trial Balance — Book Basis"), text)
        XCTAssertTrue(text.contains("Account\tName\tGrp\tAshford\tParent\tCombined\tEliminations\tConsolidated"), text)
        text = try on("tb_trial_balance", ["basis": "tax", "limit": 2])
        XCTAssertTrue(text.hasPrefix("Consolidating Trial Balance — Tax Basis"), text)
        text = try on("tb_trial_balance", ["trial_balance": "consolidated", "basis": "unadjusted", "limit": 2])
        XCTAssertTrue(text.hasPrefix("Combined Trial Balance — Unadjusted"), text)
        XCTAssertTrue(text.contains("Account\tName\tGrp\tAshford\tParent\tCombined\n"), text)
        // The Parent's only income is equity in earnings, which the sample puts in the memo line: not income.
        XCTAssertTrue(text.contains("\tNet income (loss)\t\t34793.51\t0.00\t34793.51"), text)

        XCTAssertTrue(try onRefused("tb_trial_balance", ["by_grouping": true]).contains("tb_grouping_report"))
        XCTAssertTrue(try onRefused("tb_trial_balance", ["trial_balance": "Dover"]).contains("This file has: Ashford, Parent"))
    }

    func testPriorYearColumns() throws {
        try sampleFile()
        try on("tb_import_trial_balance", ["source": try incoming("Summit_TB_Ashford_2026-12-31.csv").path, "trial_balance": "Ashford", "prior_year": 2025])
        let text = try on("tb_trial_balance", ["trial_balance": "Ashford", "basis": "book", "prior_years": 1, "search": "land"])
        XCTAssertTrue(text.contains("Final (Book)\tPP1 2025"), text)
        XCTAssertTrue(text.contains("14100\tLand - Ashford\tL11\t128000.00\t128000.00"), text)
    }

    func testGroupingReport() throws {
        try sampleFile()
        var text = try on("tb_grouping_report", ["limit": 5])
        XCTAssertTrue(text.hasPrefix("Grouping Summary — Tax Basis"), text)
        XCTAssertTrue(text.contains("802\tGROSS RENTS\t-84269.15\t0.00\t-84269.15\t0.00\t-84269.15"), text)
        XCTAssertFalse(text.contains("Rent/Lease Income"))
        text = try on("tb_grouping_report", ["detail": true, "basis": "book", "limit": 5])
        XCTAssertTrue(text.contains("Rent/Lease Income"), text)
        text = try on("tb_grouping_report", ["grouping": "GROSS RENTS"])
        XCTAssertTrue(text.contains("40000\tRent/Lease Income\t-76156.28"), text)
        XCTAssertTrue(text.contains("Total GROSS RENTS\t-84269.15"), text)
    }

    func testJournalEntriesActivityAndLog() throws {
        try sampleFile()
        XCTAssertEqual(try on("tb_journal_entries"), "This file has no journal entries.")
        try on("tb_post_entry", ["type": "adjusting", "trial_balance": "Ashford", "description": "Accrue property tax",
                                 "lines": [["account": "51200", "debit": "1500.00", "memo": "Q4 bill"], ["account": "23000", "credit": 1500]]])
        try on("tb_post_entry", ["type": "reclassifying", "trial_balance": "Ashford", "description": "Reclass supplies",
                                 "lines": [["account": "51160", "debit": "11.29"], ["account": "51180", "credit": "11.29"]]])

        var text = try on("tb_journal_entries")
        XCTAssertTrue(text.hasPrefix("2 journal entries."), text)
        XCTAssertTrue(text.contains("AJE-1\tadjusting\t2026-12-31\tAshford\tAccrue property tax\t1500.00\tnext year: not rolled forward"), text)
        XCTAssertTrue(text.contains("  Ashford\t51200 Property Taxes\t1500.00\t\tQ4 bill"), text)
        XCTAssertTrue(text.contains("  Ashford\t23000 Customer Deposits - Ashford\t\t1500.00\t"), text)
        text = try on("tb_journal_entries", ["kind": "reclassifying", "lines": false])
        XCTAssertTrue(text.contains("RJE-1") && !text.contains("AJE-1") && !text.contains("51160 Office Supplies"), text)
        text = try on("tb_journal_entries", ["entry": "aje-1"])
        XCTAssertTrue(text.contains("  id ") && text.contains("last changed"), text)
        XCTAssertEqual(try on("tb_journal_entries", ["search": "payroll"]), "No journal entry matches.")
        XCTAssertTrue(try on("tb_journal_entries", ["search": "supplies"]).contains("RJE-1"))
        XCTAssertTrue(try onRefused("tb_journal_entries", ["entry": "AJE-9"]).contains("This file has: AJE-1, RJE-1"))

        text = try on("tb_account_activity", ["account": "51200"])
        XCTAssertTrue(text.contains("Imported\tUnadjusted\t2026-12-31\tAshford\tSummit_TB_Ashford_2026-12-31.csv\t3837.52"), text)
        XCTAssertTrue(text.contains("AJE-1\tAdjusting\t2026-12-31\tAshford\tAccrue property tax — Q4 bill\t1500.00"), text)
        XCTAssertTrue(try onRefused("tb_account_activity", ["account": "99999"]).contains("No account “99999”"))

        text = try on("tb_change_log", ["last": 2])
        XCTAssertTrue(text.contains("showing the last 2"), text)
        XCTAssertTrue(text.contains("Post RJE-1 — Claude (MCP) for Jordan Avery, Test Mac"), text)
        XCTAssertTrue(text.contains("The log is unbroken."))
        text = try on("tb_change_log", ["search": "created"])
        XCTAssertTrue(text.contains("1. ") && text.contains("Created the file"), text)
    }

    func testBinderTreeAndSignOffs() throws {
        try sampleFile()
        XCTAssertEqual(try on("tb_sign_offs"), "No workpaper is signed off in this file.")
        try on("tb_binder_add_files", ["sources": [try note("Trial balance.txt").path, try note("General ledger.txt").path], "folder": "2000"])
        try Data("x".utf8).write(to: binder.appendingPathComponent("Loose letter.txt"))
        try Data("x".utf8).write(to: binder.appendingPathComponent("4000 Support/Bank statement.pdf"))
        try on("tb_binder_make_placeholder", ["folder": "4000", "document": "Mortgage statement.pdf"])
        try on("tb_sign_off", ["paths": ["2000.01"], "level": "prepared"])

        var text = try on("tb_binder_tree")
        XCTAssertTrue(text.contains("— 9 folders, 5 files, 1 placeholder"), text)
        XCTAssertTrue(text.contains("Alerts: 1 file loose beside the trial balance · 1 item with no index"), text)
        XCTAssertTrue(text.contains("2000 Client Financials/\t2000\tfolder\t\t"), text)
        XCTAssertTrue(text.contains("2000 Client Financials/2000.01 Trial balance.txt\t2000.01\tfile\tP\t"), text)
        XCTAssertTrue(text.contains("4000 Support/4000.01 (PLACEHOLDER) Mortgage statement.pdf.txt\t4000.01\tplaceholder\t\t"), text)
        XCTAssertTrue(text.contains("4000 Support/Bank statement.pdf\t\tfile\t\tno index"), text)
        XCTAssertTrue(text.contains("Loose letter.txt\t\tfile\t\tnot filed"), text)

        text = try on("tb_binder_tree", ["folder": "2000"])
        XCTAssertTrue(text.contains("2000.02 General ledger.txt") && !text.contains("4000 Support"), text)
        text = try on("tb_binder_tree", ["needs_attention": true])
        XCTAssertTrue(text.contains("Loose letter.txt") && text.contains("Bank statement.pdf") && !text.contains("General ledger"), text)
        text = try on("tb_binder_tree", ["search": "general ledger"])
        XCTAssertTrue(text.contains("2000.02 General ledger.txt") && !text.contains("Trial balance.txt"), text)

        // A workpaper changed after it was signed shows as changed since.
        try Data("changed".utf8).write(to: binder.appendingPathComponent("2000 Client Financials/2000.01 Trial balance.txt"))
        text = try on("tb_sign_offs")
        XCTAssertTrue(text.contains("2000 Client Financials/2000.01 Trial balance.txt\tClaude (MCP) for Jordan Avery, "), text)
        XCTAssertTrue(text.contains("(CHANGED SINCE)"), text)
        XCTAssertTrue(try on("tb_binder_tree", ["folder": "2000"]).contains("\tP*\t"))
        XCTAssertTrue(try on("tb_check").contains("Binder: 1 workpaper changed since sign-off"))
    }

    func testReadSpreadsheet() throws {
        try createFile()
        let workbook = try incoming("Ashford - QuickBooks style.xlsx")
        var text = try call("tb_read_spreadsheet", ["path": workbook.path])
        XCTAssertTrue(text.contains("2 tabs (“Trial Balance” 52×5, “Notes” 1×1)"), text)
        XCTAssertTrue(text.contains("## Trial Balance — 52 rows × 5 columns"), text)
        XCTAssertTrue(text.contains("1\tSummit Storage LLC - Ashford"), text)
        XCTAssertTrue(text.contains("## Notes — 1 row × 1 column"), text)

        text = try call("tb_read_spreadsheet", ["path": workbook.path, "sheet": "trial balance", "first_row": 5, "max_rows": 2])
        XCTAssertTrue(text.contains("5\t\tAccount\tBeginning Balance\tNet Change\tEnding Balance"), text)
        XCTAssertFalse(text.contains("## Notes"))
        XCTAssertTrue(text.contains("[Cut after row 6 of 52. Call again with sheet “Trial Balance” and first_row 7 for more.]"), text)
        text = try call("tb_read_spreadsheet", ["path": workbook.path, "sheet": "Trial Balance", "max_columns": 2, "max_rows": 6])
        XCTAssertTrue(text.contains("[Rows were cut at 2 columns; raise max_columns to see more.]"), text)
        XCTAssertTrue(try refused("tb_read_spreadsheet", ["path": workbook.path, "sheet": "Summary"]).contains("Its tabs: Trial Balance, Notes"))

        // By index inside the binder, and a delimited text file.
        try on("tb_binder_add_files", ["sources": [try incoming("Clayton - normal balances.txt").path], "folder": "2000"])
        text = try on("tb_read_spreadsheet", ["path": "2000.01", "max_rows": 2])
        XCTAssertTrue(text.contains("1\tGL Account\tAccount Description\tYTD Balance"), text)
        XCTAssertTrue(text.contains("2\t10003\tClayton Checking (5309) - 2\t10,770.09"), text)
        XCTAssertTrue(try refused("tb_read_spreadsheet", ["path": "2000.01"]).contains("give “file” as well"))
    }

    func testReadPDF() throws {
        try createFile()
        let pdf = binder.appendingPathComponent("4000 Support/4000.01 Bank statement.pdf")
        try makePDF(pdf, pages: ["Summit Storage LLC December statement", "Ending balance 12,643.59", "Page three of the statement"])
        var text = try on("tb_read_pdf", ["path": "4000.01"])
        XCTAssertTrue(text.hasPrefix("4000.01 Bank statement.pdf: 3 pages."), text)
        XCTAssertTrue(text.contains("## Page 1\nSummit Storage LLC December statement"), text)
        XCTAssertTrue(text.contains("## Page 3\nPage three of the statement"), text)

        text = try call("tb_read_pdf", ["path": pdf.path, "first_page": 2, "last_page": 2])
        XCTAssertTrue(text.contains("## Page 2\nEnding balance 12,643.59"), text)
        XCTAssertFalse(text.contains("## Page 1") || text.contains("## Page 3"), text)
        XCTAssertTrue(text.contains("[Pages 2–2 of 3. Call again with first_page 3 for more.]"), text)
        XCTAssertTrue(try refused("tb_read_pdf", ["path": pdf.path, "first_page": 7]).contains("there is no page 7"))

        let notPDF = try note("not a pdf.pdf", "plain text")
        XCTAssertTrue(try refused("tb_read_pdf", ["path": notPDF.path]).contains("can't be read as a PDF"))
    }

    func testImportPreviewChangesNothing() throws {
        try sampleFile()
        let before = try Data(contentsOf: file)
        var text = try on("tb_import_preview", ["source": try incoming("Summit_TB_Brighton_2026-12-31.csv").path, "limit": 3])
        XCTAssertTrue(text.contains("header row 1, A=Account # + Name, B=Debit, C=Credit"), text)
        XCTAssertTrue(text.contains("43 accounts: debits 1688011.72, credits 1688011.72 — in balance"), text)
        XCTAssertTrue(text.contains("It can be imported as read. Suggested trial balance name: “Brighton”."), text)
        XCTAssertTrue(text.contains("[Showing account rows 1–3 of 43."), text)

        // The Excel fixture, read from the tab that is a trial balance.
        text = try on("tb_import_preview", ["source": try incoming("Ashford - QuickBooks style.xlsx").path, "trial_balance": "Ashford"])
        XCTAssertTrue(text.contains("2 sheets (“Trial Balance” 52 rows, “Notes” 1 rows)"), text)
        XCTAssertTrue(text.contains("read: sheet “Trial Balance”"), text)
        XCTAssertTrue(text.contains("Against “Ashford” (35 balances now):"), text)

        // Cells handed over as text, naming an account differently from the chart.
        text = try on("tb_import_preview", ["text": "Account,Debit,Credit\n10001 Operating Account,100.00,\n32000 Member's Equity - Summit Storage LLC,,100.00\n", "source_name": "Typed"])
        XCTAssertTrue(text.hasPrefix("Typed: one sheet"), text)
        XCTAssertTrue(text.contains("1 account named differently here than in the chart"), text)
        XCTAssertTrue(text.contains("10001\tAshford Checking (1042) - 2\tOperating Account\t100.00\tAshford"), text)

        text = try on("tb_import_preview", ["text": "Notes\nnothing here but 1 remark\n"])
        XCTAssertTrue(text.contains("It CAN'T be imported as read:"), text)
        XCTAssertTrue(try onRefused("tb_import_preview", [:]).contains("Give “source”"))
        XCTAssertEqual(try Data(contentsOf: file), before, "a preview never writes")
    }
}
