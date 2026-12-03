import XCTest
import TBCore
@testable import TBMCP

/// The binder: filing, numbering, placeholders, new versions, the Trash, and sign-offs.
final class BinderToolTests: ServerTestCase {

    /// The names in a binder folder, in order.
    func names(_ folder: String) throws -> [String] {
        try fm.contentsOfDirectory(atPath: binder.appendingPathComponent(folder).path).filter { !$0.hasPrefix(".") }.sorted()
    }

    /// What the stand-in Trash holds, without the tag in front of each name.
    func trashed() -> [String] {
        ((try? fm.contentsOfDirectory(atPath: trashFolder.path)) ?? []).map { String($0.dropFirst(7)) }.sorted()
    }

    /// Three workpapers filed in 2000 Client Financials: 2000.01 Bank.txt, 2000.02 Ledger.txt, 2000.03 Tax bill.txt.
    func fileThree() throws {
        try on("tb_binder_add_files", ["sources": [try note("Bank.txt", "bank\n").path, try note("Ledger.txt", "ledger\n").path, try note("Tax bill.txt", "tax\n").path], "folder": "2000"])
    }

    let support = "2000 Client Financials"

    // MARK: Adding

    func testAddFilesCopiesAndNumbers() throws {
        try sampleFile()
        let bank = try note("Bank.txt"), ledger = try note("3000.07 Ledger.txt")
        var text = try on("tb_binder_add_files", ["sources": [bank.path, ledger.path], "folder": "2000", "dry_run": true])
        XCTAssertTrue(text.hasPrefix("DRY RUN: nothing was changed."), text)
        XCTAssertEqual(try names(support), [])

        text = try on("tb_binder_add_files", ["sources": [bank.path, ledger.path], "folder": "2000"])
        XCTAssertTrue(text.hasPrefix("Added 2 items to “2000 Client Financials”: 2000 Client Financials/2000.01 Bank.txt; 2000 Client Financials/2000.02 Ledger.txt."), text)
        XCTAssertEqual(try names(support), ["2000.01 Bank.txt", "2000.02 Ledger.txt"], "an index already in a name is replaced")
        XCTAssertTrue(fm.fileExists(atPath: bank.path), "a copy leaves the original")
        var e = try engagement
        XCTAssertEqual(e.auditLog.last?.action, "Add to Binder")
        XCTAssertEqual(e.auditLog.last?.details.count, 2)
        XCTAssertTrue(e.auditLog.last?.details[0].hasSuffix("into the binder as “2000 Client Financials/2000.01 Bank.txt”") ?? false)

        // At a number already in use, the files there move up; a reference follows its file.
        try on("tb_post_entry", ["type": "adjusting", "trial_balance": "Ashford", "lines": [["account": "51200", "debit": 5], ["account": "23000", "credit": 5]], "references": [["path": "2000.02"]]])
        let bill = try note("Tax bill.txt")
        text = try on("tb_binder_add_files", ["sources": [bill.path], "folder": support, "index": "2000.02", "mode": "move"])
        XCTAssertEqual(try names(support), ["2000.01 Bank.txt", "2000.02 Tax bill.txt", "2000.03 Ledger.txt"])
        XCTAssertFalse(fm.fileExists(atPath: bill.path), "a move takes the original")
        e = try engagement
        XCTAssertEqual(e.journalEntries[0].references[0].path, "2000 Client Financials/2000.03 Ledger.txt")
        XCTAssertTrue(e.brokenLinks(folder: binder).isEmpty)

        // With no index a file keeps its name.
        try on("tb_binder_add_files", ["sources": [try note("Read me.txt").path], "folder": "4000", "index": "none"])
        XCTAssertEqual(try names("4000 Support"), ["Read me.txt"])

        // Refusals: nothing is overwritten, the folder must be there, the index must be the folder's own.
        XCTAssertTrue(try onRefused("tb_binder_add_files", ["sources": [try note("Read me.txt").path], "folder": "4000", "index": "none"]).contains("already an item named “Read me.txt”"))
        XCTAssertTrue(try onRefused("tb_binder_add_files", ["sources": [bank.path], "folder": "9000"]).contains("Nothing in the binder at “9000”"))
        XCTAssertTrue(try onRefused("tb_binder_add_files", ["sources": [bank.path], "folder": "4000", "index": "2000.09"]).contains("doesn't belong in"))
        XCTAssertTrue(try onRefused("tb_binder_add_files", ["sources": [root.appendingPathComponent("Incoming/Nope.txt").path], "folder": "4000"]).contains("There is no file at"))
        XCTAssertTrue(try onRefused("tb_binder_add_files", ["sources": [binder.appendingPathComponent("2000 Client Financials/2000.01 Bank.txt").path], "folder": "4000"]).contains("already in this binder"))
        XCTAssertEqual(try names("4000 Support"), ["Read me.txt"])
    }

    func testFoldersAndPlaceholders() throws {
        try sampleFile()
        var text = try on("tb_binder_make_folder", ["name": "Correspondence"])
        XCTAssertTrue(text.hasPrefix("Made the folder “6000 Correspondence”."), text)
        text = try on("tb_binder_make_folder", ["name": "Leases", "parent": "5000"])
        XCTAssertTrue(text.hasPrefix("Made the folder “5000 Permanent Files/5040 Leases”."), text)
        try on("tb_binder_make_folder", ["name": "Scans", "parent": "4000", "number": "none"])
        try on("tb_binder_make_folder", ["name": "Fixed Assets", "number": "3100"])
        XCTAssertTrue(exists("6000 Correspondence") && exists("5000 Permanent Files/5040 Leases") && exists("4000 Support/Scans") && exists("3100 Fixed Assets"))
        XCTAssertEqual(try engagement.auditLog.last?.action, "New Folder")
        XCTAssertEqual(try engagement.auditLog.last?.details, ["Made “3100 Fixed Assets”"])
        XCTAssertTrue(try onRefused("tb_binder_make_folder", ["name": "Again", "number": "3100"]).contains("3100 is already the number of"))
        XCTAssertTrue(try onRefused("tb_binder_make_folder", ["name": "Bad/Name"]).contains("/"))
        XCTAssertTrue(try onRefused("tb_binder_make_folder", ["name": "Bad", "number": "12.5"]).contains("digits only"))

        text = try on("tb_binder_make_placeholder", ["folder": "4000", "document": "Bank statement - December.pdf"])
        XCTAssertTrue(text.hasPrefix("Made a placeholder for “Bank statement - December.pdf”: “4000 Support/4000.01 (PLACEHOLDER) Bank statement - December.pdf.txt”."), text)
        try on("tb_binder_make_placeholder", ["folder": "4000 Support", "document": "Loan statement.pdf", "index": "4000.01"])
        XCTAssertEqual(try names("4000 Support"), ["4000.01 (PLACEHOLDER) Loan statement.pdf.txt", "4000.02 (PLACEHOLDER) Bank statement - December.pdf.txt", "Scans"])
        XCTAssertEqual(try engagement.auditLog.last?.action, "New Placeholder")
        XCTAssertTrue(try on("tb_binder_tree", ["folder": "4000"]).contains("placeholder"))
        XCTAssertTrue(try onRefused("tb_sign_off", ["paths": ["4000.01"], "level": "prepared"]).contains("is a placeholder"))
        XCTAssertTrue(try onRefused("tb_binder_make_placeholder", ["folder": "", "document": "Loose.pdf"]).contains("goes in one of the binder's folders"))
    }

    // MARK: Renaming, moving, numbering

    func testRenameKeepsIndexAndExtensionAndEverythingFollows() throws {
        try sampleFile()
        try fileThree()
        try on("tb_post_entry", ["type": "adjusting", "trial_balance": "Ashford", "lines": [["account": "51200", "debit": 5], ["account": "23000", "credit": 5]], "references": [["path": "2000.03", "note": "County bill"]]])
        try on("tb_sign_off", ["paths": ["2000.03"], "level": "prepared"])

        var text = try on("tb_binder_rename", ["path": "2000.03", "name": "Property tax bill"])
        XCTAssertTrue(text.hasPrefix("Renamed: it is now “2000 Client Financials/2000.03 Property tax bill.txt”."), text)
        XCTAssertEqual(try names(support), ["2000.01 Bank.txt", "2000.02 Ledger.txt", "2000.03 Property tax bill.txt"])
        var e = try engagement
        XCTAssertEqual(e.journalEntries[0].references[0].path, "2000 Client Financials/2000.03 Property tax bill.txt")
        XCTAssertEqual(e.journalEntries[0].references[0].note, "County bill")
        XCTAssertEqual(e.signOffs.map(\.path), ["2000 Client Financials/2000.03 Property tax bill.txt"])
        XCTAssertEqual(e.auditLog.last?.action, "Rename")
        XCTAssertEqual(e.auditLog.last?.details.first, "Renamed “2000 Client Financials/2000.03 Tax bill.txt” to “2000 Client Financials/2000.03 Property tax bill.txt”")
        XCTAssertFalse(try on("tb_sign_offs").contains("(CHANGED SINCE)"), "a rename is not a change to the file")
        XCTAssertTrue(try on("tb_check").hasPrefix("Clean"))
        XCTAssertTrue(try on("tb_binder_rename", ["path": "2000.03", "name": "Property tax bill"]).hasPrefix("Nothing changed"))
        XCTAssertTrue(try onRefused("tb_binder_rename", ["path": "2000.03", "name": "a/b"]).contains("can't be used"))

        // A folder: its number stays, and what is inside follows.
        text = try on("tb_binder_rename", ["path": "2000", "name": "From the Client"])
        XCTAssertTrue(exists("2000 From the Client/2000.03 Property tax bill.txt"), text)
        e = try engagement
        XCTAssertEqual(e.journalEntries[0].references[0].path, "2000 From the Client/2000.03 Property tax bill.txt")
        XCTAssertEqual(e.signOffs.map(\.path), ["2000 From the Client/2000.03 Property tax bill.txt"])
        XCTAssertTrue(e.brokenLinks(folder: binder).isEmpty)
    }

    func testMoveIntoBeforeAfterAndTakeIndex() throws {
        try sampleFile()
        try fileThree()
        try on("tb_post_entry", ["type": "adjusting", "trial_balance": "Ashford", "lines": [["account": "51200", "debit": 5], ["account": "23000", "credit": 5]], "references": [["path": "2000.03"]]])

        // Into another folder: the next index there.
        var text = try on("tb_binder_move", ["paths": ["2000.03"], "to": "4000", "dry_run": true])
        XCTAssertTrue(text.hasPrefix("DRY RUN: nothing was changed. Move in Binder would rename 1 item:\n  “2000 Client Financials/2000.03 Tax bill.txt” → “4000 Support/4000.01 Tax bill.txt”"), text)
        XCTAssertTrue(exists("2000 Client Financials/2000.03 Tax bill.txt"))
        text = try on("tb_binder_move", ["paths": ["2000.03"], "to": "4000"])
        XCTAssertTrue(text.hasPrefix("Move in Binder: 1 item renamed."), text)
        XCTAssertTrue(exists("4000 Support/4000.01 Tax bill.txt"))
        var e = try engagement
        XCTAssertEqual(e.journalEntries[0].references[0].path, "4000 Support/4000.01 Tax bill.txt")
        XCTAssertEqual(e.auditLog.last?.action, "Move in Binder")
        XCTAssertTrue(try on("tb_binder_move", ["paths": ["4000.01"], "to": "4000"]).hasPrefix("Nothing to do"))

        // Before and after, within a folder: the files change places.
        try on("tb_binder_move", ["paths": ["2000.02"], "to": "2000.01", "position": "before"])
        XCTAssertEqual(try names(support), ["2000.01 Ledger.txt", "2000.02 Bank.txt"])
        try on("tb_binder_move", ["paths": ["2000.01"], "to": "2000.02", "position": "after"])
        XCTAssertEqual(try names(support), ["2000.01 Bank.txt", "2000.02 Ledger.txt"])

        // From another folder to a spot: it takes the number there and the rest move up.
        try on("tb_binder_move", ["paths": ["4000.01"], "to": "2000.01", "position": "before"])
        XCTAssertEqual(try names(support), ["2000.01 Tax bill.txt", "2000.02 Bank.txt", "2000.03 Ledger.txt"])
        e = try engagement
        XCTAssertEqual(e.journalEntries[0].references[0].path, "2000 Client Financials/2000.01 Tax bill.txt")

        // Taking another file's index leaves that file with none.
        try on("tb_binder_move", ["paths": ["2000.03"], "to": "2000.01", "position": "take_index"])
        XCTAssertEqual(try names(support), ["2000.01 Ledger.txt", "2000.02 Bank.txt", "Tax bill.txt"])
        e = try engagement
        XCTAssertEqual(e.journalEntries[0].references[0].path, "2000 Client Financials/Tax bill.txt")
        XCTAssertTrue(e.brokenLinks(folder: binder).isEmpty)

        // A folder into a folder keeps its name; into itself is refused.
        try on("tb_binder_move", ["paths": ["3050"], "to": "3000"])
        XCTAssertTrue(exists("3000 Standard Workpapers/3050 Additional Workpapers"))
        try on("tb_binder_move", ["paths": ["3050"], "to": ""])
        XCTAssertTrue(exists("3050 Additional Workpapers"))
        XCTAssertTrue(try onRefused("tb_binder_move", ["paths": ["5000"], "to": "5010"]).contains("can't be moved into itself"))
        XCTAssertTrue(try onRefused("tb_binder_move", ["paths": ["2000.01", "2000.02"], "to": "2000.01", "position": "before"]).contains("moves one file at a time"))
        XCTAssertTrue(try onRefused("tb_binder_move", ["paths": ["2000.01"], "to": ""]).contains("not at its top"))
    }

    func testSetIndexAndRenumber() throws {
        try sampleFile()
        try fileThree()
        // Insert: the holder and what follows move up. Replace: the holder is left with no index.
        var text = try on("tb_binder_set_index", ["path": "2000.03", "index": "2000.01", "dry_run": true])
        XCTAssertTrue(text.hasPrefix("DRY RUN: nothing was changed. Set Index would rename 3 items:"), text)
        try on("tb_binder_set_index", ["path": "2000.03", "index": "2000.01"])
        XCTAssertEqual(try names(support), ["2000.01 Tax bill.txt", "2000.02 Bank.txt", "2000.03 Ledger.txt"])
        XCTAssertEqual(try engagement.auditLog.last?.action, "Set Index")
        try on("tb_binder_set_index", ["path": "2000.03", "index": "2000.02", "conflict": "replace"])
        XCTAssertEqual(try names(support), ["2000.01 Tax bill.txt", "2000.02 Ledger.txt", "Bank.txt"])

        try on("tb_binder_set_index", ["path": "2000 Client Financials/Bank.txt", "index": "2000.07"])
        try on("tb_binder_set_index", ["path": "2000.01", "index": "none"])
        XCTAssertEqual(try names(support), ["2000.02 Ledger.txt", "2000.07 Bank.txt", "Tax bill.txt"])
        XCTAssertEqual(try engagement.auditLog.last?.action, "Remove Index")
        XCTAssertTrue(try on("tb_binder_set_index", ["path": "2000 Client Financials/Tax bill.txt", "index": "none"]).hasPrefix("Nothing to do"))
        XCTAssertTrue(try on("tb_check").contains("1 item with no index: 2000 Client Financials/Tax bill.txt"))

        text = try on("tb_binder_set_index", ["path": "2000 Client Financials/Tax bill.txt", "index": "next"])
        XCTAssertEqual(try names(support), ["2000.02 Ledger.txt", "2000.07 Bank.txt", "2000.08 Tax bill.txt"])
        XCTAssertTrue(try on("tb_binder_set_index", ["path": "2000.08", "index": "next"]).hasPrefix("Nothing to do"))
        XCTAssertTrue(try onRefused("tb_binder_set_index", ["path": "2000.08", "index": "eight"]).contains("number.number"))

        // Close the gaps, in the order the files are in.
        text = try on("tb_binder_renumber", ["action": "close_gaps", "folder": "2000"])
        XCTAssertTrue(text.hasPrefix("Close Gaps: 3 items renamed."), text)
        XCTAssertEqual(try names(support), ["2000.01 Ledger.txt", "2000.02 Bank.txt", "2000.03 Tax bill.txt"])
        XCTAssertTrue(try on("tb_binder_renumber", ["action": "close_gaps", "folder": "2000"]).hasPrefix("Nothing to do"))
        XCTAssertTrue(try onRefused("tb_binder_renumber", ["action": "close_gaps"]).contains("say which with folder"))

        // Files with no index, anywhere in the binder's numbered folders.
        try on("tb_binder_add_files", ["sources": [try note("Read me.txt").path, try note("Scan.txt").path], "folder": "4000", "index": "none"])
        try on("tb_binder_set_index", ["path": "2000.03", "index": "none"])
        text = try on("tb_binder_renumber", ["action": "index_unindexed", "dry_run": true])
        XCTAssertTrue(text.contains("would rename 3 items"), text)
        try on("tb_binder_renumber", ["action": "index_unindexed"])
        XCTAssertEqual(try names(support), ["2000.01 Ledger.txt", "2000.02 Bank.txt", "2000.03 Tax bill.txt"])
        XCTAssertEqual(try names("4000 Support"), ["4000.01 Read me.txt", "4000.02 Scan.txt"])
        XCTAssertEqual(try engagement.auditLog.last?.action, "Index Files")

        // A folder's number, and the files that carry it.
        try on("tb_binder_set_index", ["path": "4000", "index": "4500"])
        XCTAssertEqual(try names("4500 Support"), ["4500.01 Read me.txt", "4500.02 Scan.txt"])
    }

    // MARK: Replacing, placeholders, the Trash

    func testADocumentArrivesForAPlaceholder() throws {
        try sampleFile()
        try on("tb_binder_make_placeholder", ["folder": "4000", "document": "Bank statement.pdf"])
        let placeholder = "4000 Support/4000.01 (PLACEHOLDER) Bank statement.pdf.txt"
        try on("tb_post_entry", ["type": "adjusting", "trial_balance": "Ashford", "lines": [["account": "51200", "debit": 5], ["account": "23000", "credit": 5]], "references": [["path": "4000.01", "note": "To come"]]])
        XCTAssertEqual(try engagement.journalEntries[0].references[0].path, placeholder)

        let statement = try note("December statement.txt", "the statement\n")
        let text = try on("tb_binder_replace_file", ["target": "4000.01", "source": statement.path])
        XCTAssertTrue(text.hasPrefix("“4000 Support/4000.01 December statement.txt” took the placeholder's place."), text)
        XCTAssertTrue(text.contains("1 journal entry reference now points at the document."), text)
        XCTAssertEqual(try names("4000 Support"), ["4000.01 December statement.txt"])
        XCTAssertEqual(trashed(), ["4000.01 (PLACEHOLDER) Bank statement.pdf.txt"], "the placeholder is in the Trash, not deleted")
        XCTAssertTrue(fm.fileExists(atPath: statement.path))
        let e = try engagement
        XCTAssertEqual(e.journalEntries[0].references[0].path, "4000 Support/4000.01 December statement.txt")
        XCTAssertEqual(e.journalEntries[0].references[0].note, "To come")
        XCTAssertEqual(e.auditLog.last?.action, "Replace Placeholder")
        XCTAssertTrue(e.brokenLinks(folder: binder).isEmpty)
    }

    func testAFileAlreadyInTheBinderTakesAPlaceholdersPlace() throws {
        try sampleFile()
        try on("tb_binder_make_placeholder", ["folder": "4000", "document": "Bank statement.pdf"])
        try fileThree()
        try on("tb_binder_replace_file", ["target": "4000.01", "source": "2000.01"])
        XCTAssertEqual(try names("4000 Support"), ["4000.01 Bank.txt"])
        XCTAssertEqual(try names(support), ["2000.02 Ledger.txt", "2000.03 Tax bill.txt"])
        XCTAssertTrue(try onRefused("tb_binder_replace_file", ["target": "4000.01", "source": "4000.01"]).contains("the same file"))
    }

    func testANewVersionKeepsNameIndexReferencesAndShowsAsChanged() throws {
        try sampleFile()
        try fileThree()
        try on("tb_post_entry", ["type": "adjusting", "trial_balance": "Ashford", "lines": [["account": "51200", "debit": 5], ["account": "23000", "credit": 5]], "references": [["path": "2000.03"]]])
        try on("tb_sign_off", ["paths": ["2000.03"], "level": "prepared"])
        try on("tb_sign_off", ["paths": ["2000.03"], "level": "reviewed"])

        let revised = try note("Tax bill - revised.txt", "tax, revised\n")
        var text = try on("tb_binder_replace_file", ["target": "2000.03", "source": revised.path, "mode": "move"])
        XCTAssertTrue(text.hasPrefix("“2000 Client Financials/2000.03 Tax bill.txt” is now the new version; the earlier one is in the Trash."), text)
        XCTAssertTrue(text.contains("Its sign-off marks (Prepared, Reviewed) stay but now show as changed since"), text)
        XCTAssertEqual(try names(support), ["2000.01 Bank.txt", "2000.02 Ledger.txt", "2000.03 Tax bill.txt"])
        XCTAssertEqual(try String(contentsOf: binder.appendingPathComponent("2000 Client Financials/2000.03 Tax bill.txt"), encoding: .utf8), "tax, revised\n")
        XCTAssertEqual(trashed(), ["2000.03 Tax bill.txt"])
        XCTAssertFalse(fm.fileExists(atPath: revised.path))
        var e = try engagement
        XCTAssertEqual(e.journalEntries[0].references[0].path, "2000 Client Financials/2000.03 Tax bill.txt")
        XCTAssertEqual(e.signOffs.count, 2)
        XCTAssertEqual(e.auditLog.last?.action, "Replace with New Version")
        XCTAssertTrue(try on("tb_sign_offs").contains("(CHANGED SINCE)"))
        XCTAssertTrue(try on("tb_check").contains("1 workpaper changed since sign-off"))

        // Marking it again renews the mark.
        text = try on("tb_sign_off", ["paths": ["2000.03"], "level": "prepared"])
        XCTAssertTrue(text.hasPrefix("Marked 1 workpaper as prepared."), text)
        try on("tb_sign_off", ["paths": ["2000.03"], "level": "reviewed"])
        XCTAssertTrue(try on("tb_check").hasPrefix("Clean"))

        // A new version of another type: the name and index stay, the extension follows the new file.
        try on("tb_binder_replace_file", ["target": "2000.03", "source": try incoming("Clayton - normal balances.txt", as: "Tax bill scan.csv").path])
        XCTAssertEqual(try names(support), ["2000.01 Bank.txt", "2000.02 Ledger.txt", "2000.03 Tax bill.csv"])
        e = try engagement
        XCTAssertEqual(e.journalEntries[0].references[0].path, "2000 Client Financials/2000.03 Tax bill.csv")
        XCTAssertEqual(Set(e.signOffs.map(\.path)), ["2000 Client Financials/2000.03 Tax bill.csv"])
    }

    func testTurnIntoPlaceholderAndTrash() throws {
        try sampleFile()
        try fileThree()
        try on("tb_post_entry", ["type": "adjusting", "trial_balance": "Ashford", "lines": [["account": "51200", "debit": 5], ["account": "23000", "credit": 5]],
                                 "references": [["path": "2000.01"], ["path": "2000.02"]]])
        try on("tb_sign_off", ["paths": ["2000.01", "2000.02"], "level": "prepared"])

        var text = try on("tb_binder_to_placeholder", ["path": "2000.01"])
        XCTAssertTrue(text.hasPrefix("“Bank.txt” is now a placeholder (“2000 Client Financials/2000.01 (PLACEHOLDER) Bank.txt.txt”); the file is in the Trash."), text)
        XCTAssertEqual(try names(support), ["2000.01 (PLACEHOLDER) Bank.txt.txt", "2000.02 Ledger.txt", "2000.03 Tax bill.txt"])
        XCTAssertEqual(trashed(), ["2000.01 Bank.txt"])
        var e = try engagement
        XCTAssertEqual(e.journalEntries[0].references[0].path, "2000 Client Financials/2000.01 (PLACEHOLDER) Bank.txt.txt")
        XCTAssertEqual(e.signOffs.map(\.path), ["2000 Client Financials/2000.02 Ledger.txt"], "a placeholder carries no marks")
        XCTAssertEqual(e.auditLog.last?.action, "Turn into Placeholder")
        XCTAssertTrue(try on("tb_binder_to_placeholder", ["path": "2000.01"]).hasPrefix("Nothing to do"))

        text = try on("tb_binder_trash", ["paths": ["2000.02"]])
        XCTAssertTrue(text.hasPrefix("Moved 1 item to the Trash: 2000 Client Financials/2000.02 Ledger.txt."), text)
        XCTAssertTrue(text.contains("AJE-1 refers to what was removed"), text)
        XCTAssertEqual(trashed(), ["2000.01 Bank.txt", "2000.02 Ledger.txt"])
        e = try engagement
        XCTAssertTrue(e.signOffs.isEmpty, "marks on what is gone come off")
        XCTAssertEqual(e.journalEntries[0].references.count, 2, "references are left for the user to remove or relink")
        XCTAssertEqual(e.auditLog.last?.action, "Move to Trash")
        XCTAssertTrue(try on("tb_check").contains("AJE-1: the referenced file “2000 Client Financials/2000.02 Ledger.txt” can't be found"))

        // A folder takes what is inside it along.
        text = try on("tb_binder_trash", ["paths": ["2000", "2000.03"]])
        XCTAssertTrue(text.contains("2 files inside the folder went too."), text)
        XCTAssertFalse(exists("2000 Client Financials"))
        XCTAssertTrue(trashed().contains("2000 Client Financials"))
        XCTAssertTrue(try onRefused("tb_binder_trash", ["paths": ["2000"]]).contains("Nothing in the binder at"))
        // The trial balance file and its backups are not binder items, so they can't be trashed.
        XCTAssertTrue(try onRefused("tb_binder_trash", ["paths": [file.lastPathComponent]]).contains("Nothing in the binder at"))
        XCTAssertTrue(try onRefused("tb_binder_trash", ["paths": ["TB Backups"]]).contains("Nothing in the binder at"))
        XCTAssertTrue(fm.fileExists(atPath: file.path))
    }

    func testStandardFolders() throws {
        try sampleFile()
        XCTAssertTrue(try on("tb_binder_make_standard_folders").hasPrefix("Nothing to make"))
        try on("tb_binder_trash", ["paths": ["3050", "5020"]])
        var text = try on("tb_binder_make_standard_folders", ["dry_run": true])
        XCTAssertTrue(text.hasPrefix("DRY RUN: nothing was changed. It would make 2 folders"), text)
        XCTAssertFalse(exists("3050 Additional Workpapers"))
        text = try on("tb_binder_make_standard_folders")
        XCTAssertTrue(text.hasPrefix("Made 2 folders"), text)
        XCTAssertTrue(exists("3050 Additional Workpapers") && exists("5000 Permanent Files/5020 Entity Formation Documents"))
        XCTAssertEqual(try engagement.auditLog.last?.action, "Add Standard Folders")

        // A folder with no trial balance file yet.
        let next = client.appendingPathComponent("2027", isDirectory: true)
        try fm.createDirectory(at: next, withIntermediateDirectories: true)
        text = try call("tb_binder_make_standard_folders", ["folder": next.path])
        XCTAssertTrue(text.hasPrefix("Made 9 folders"), text)
        XCTAssertTrue(fm.fileExists(atPath: next.appendingPathComponent("5000 Permanent Files/5010 PY Tax Returns").path))
        XCTAssertTrue(try refused("tb_binder_make_standard_folders").contains("Give file"))
        XCTAssertTrue(try refused("tb_binder_make_standard_folders", ["file": file.path, "folder": next.path]).contains("not both"))
    }

    // MARK: Sign-offs

    func testSignOffMarksAndClears() throws {
        try sampleFile()
        try fileThree()
        var text = try on("tb_sign_off", ["paths": ["2000.01", "2000 Client Financials/2000.02 Ledger.txt"], "level": "prepared"])
        XCTAssertTrue(text.hasPrefix("Marked 2 workpapers as prepared."), text)
        var e = try engagement
        XCTAssertEqual(e.signOffs.map(\.path).sorted(), ["2000 Client Financials/2000.01 Bank.txt", "2000 Client Financials/2000.02 Ledger.txt"])
        XCTAssertTrue(e.signOffs.allSatisfy { $0.level == .prepared && $0.actor == ServerTestCase.actor && !$0.fileHash.isEmpty })
        XCTAssertEqual(e.auditLog.last?.action, "Mark as Prepared")
        XCTAssertEqual(e.auditLog.last?.actor, ServerTestCase.actor)

        // Already marked and unchanged: said, and nothing is written.
        let before = try Data(contentsOf: file)
        text = try on("tb_sign_off", ["paths": ["2000.01"], "level": "prepared"])
        XCTAssertTrue(text.contains("is already marked prepared by Claude (MCP) for Jordan Avery and hasn't changed since."), text)
        XCTAssertEqual(try Data(contentsOf: file), before)

        try on("tb_sign_off", ["paths": ["2000.01"], "level": "second_reviewed"])
        e = try engagement
        XCTAssertNotNil(e.signOff(.secondReviewed, for: "2000 Client Financials/2000.01 Bank.txt"))
        XCTAssertEqual(e.auditLog.last?.action, "Mark as Second Reviewed")

        // The file changes behind the mark: the mark shows as changed, and marking again renews it.
        try Data("bank, edited\n".utf8).write(to: binder.appendingPathComponent("2000 Client Financials/2000.01 Bank.txt"))
        XCTAssertTrue(try on("tb_sign_offs").contains("(CHANGED SINCE)"))
        text = try on("tb_sign_off", ["paths": ["2000.01"], "level": "prepared"])
        XCTAssertTrue(text.hasPrefix("Marked 1 workpaper as prepared."), text)

        text = try on("tb_sign_off", ["paths": ["2000.01", "2000.03"], "level": "prepared", "action": "clear"])
        XCTAssertTrue(text.hasPrefix("Took the “Prepared” mark off 1 workpaper."), text)
        XCTAssertTrue(text.contains("“2000 Client Financials/2000.03 Tax bill.txt” isn't marked prepared."), text)
        e = try engagement
        XCTAssertNil(e.signOff(.prepared, for: "2000 Client Financials/2000.01 Bank.txt"))
        XCTAssertNotNil(e.signOff(.secondReviewed, for: "2000 Client Financials/2000.01 Bank.txt"), "the other marks stay")
        XCTAssertEqual(e.auditLog.last?.action, "Remove Prepared Mark")

        XCTAssertTrue(try onRefused("tb_sign_off", ["paths": ["2000"], "level": "prepared"]).contains("is a folder"))
        XCTAssertTrue(try onRefused("tb_sign_off", ["paths": ["2000.09"], "level": "prepared"]).contains("Nothing in the binder at"))
        XCTAssertTrue(e.auditLogBreak == nil)
    }
}
