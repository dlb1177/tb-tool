import XCTest
import TBCore
@testable import TBMCP

/// Notes: leaving, reading, clearing and deleting them, and what roll forward says about them.
final class NoteToolTests: ServerTestCase {

    func testAddReadClearAndDeleteNotes() throws {
        try sampleFile()
        XCTAssertEqual(try on("tb_notes"), "There are no notes in this file.")

        var text = try on("tb_add_note", ["on": "account", "target": "51200", "text": "Agree to the **county statement**.\n- [ ] Second half bill", "roll_forward": true])
        XCTAssertTrue(text.hasPrefix("Added a note ["), text)
        XCTAssertTrue(text.contains("on account 51200 Property Taxes, set to roll forward to next year."), text)
        var e = try engagement
        XCTAssertEqual(e.notes.count, 1)
        XCTAssertEqual(e.notes[0].target, .account("51200"))
        XCTAssertEqual(e.notes[0].author.name, "Claude (MCP) for Jordan Avery")
        XCTAssertTrue(e.notes[0].rollForward)
        XCTAssertEqual(e.auditLog.last?.action, "Add Note")
        XCTAssertTrue(e.auditLog.last?.details.first?.hasPrefix("Added a note on 51200 Property Taxes") ?? false, "\(e.auditLog.last?.details ?? [])")

        // On one trial balance's line, on the trial balance itself, and on the file as a whole.
        text = try on("tb_add_note", ["on": "account", "target": "23000", "trial_balance": "Ashford", "text": "Compare to the rent roll."])
        XCTAssertTrue(text.contains("on account Ashford · 23000"), text)
        try on("tb_add_note", ["on": "trial_balance", "target": "Ashford", "text": "Waiting on December bank statement."])
        try on("tb_add_note", ["on": "general", "text": "Extension filed."])
        e = try engagement
        XCTAssertEqual(e.notes.map(\.target), [.account("51200"), .account("23000", entity: "ashford"), .entity("ashford"), .general])

        XCTAssertTrue(try onRefused("tb_add_note", ["on": "account", "text": "x"]).contains("Say which account"))
        XCTAssertTrue(try onRefused("tb_add_note", ["on": "general", "text": "  "]).contains("Write something in the note first."))
        XCTAssertTrue(try onRefused("tb_add_note", ["on": "entry", "target": "AJE-9", "text": "x"]).contains("AJE-9"))
        XCTAssertTrue(try onRefused("tb_add_note", ["on": "trial_balance", "target": "Ashford", "trial_balance": "Ashford", "text": "x"]).contains("account or a grouping only"))

        // Reading: open by default, with filters.
        text = try on("tb_notes")
        XCTAssertTrue(text.hasPrefix("4 notes in the file: 4 open · 0 cleared · 1 set to roll forward."), text)
        XCTAssertTrue(text.contains("OPEN · on account 51200 Property Taxes · rolls forward"), text)
        XCTAssertTrue(text.contains("  | - [ ] Second half bill"), text)
        XCTAssertTrue(text.contains("OPEN · on the file as a whole"), text)
        text = try on("tb_notes", ["on": "account", "target": "23000"])
        XCTAssertTrue(text.contains("Compare to the rent roll.") && !text.contains("county statement"), text)
        text = try on("tb_notes", ["search": "december bank"])
        XCTAssertTrue(text.contains("on trial balance Ashford") && !text.contains("Extension filed"), text)
        XCTAssertTrue(try on("tb_notes", ["rolling_forward": true]).contains("county statement"))

        // Editing, clearing and reopening, each under the app's name in the change log.
        let id = String(e.notes[0].id.prefix(8))
        text = try on("tb_update_note", ["note": id, "text": "Agreed to the county statement.", "cleared": true, "roll_forward": false])
        XCTAssertEqual(text, "Note [\(id)]: its text was changed; it was cleared; it no longer rolls forward.")
        e = try engagement
        XCTAssertEqual(e.notes[0].text, "Agreed to the county statement.")
        XCTAssertTrue(e.notes[0].cleared)
        XCTAssertEqual(e.notes[0].clearedBy?.name, "Claude (MCP) for Jordan Avery")
        XCTAssertFalse(e.notes[0].rollForward)
        XCTAssertEqual(e.auditLog.suffix(3).map(\.action), ["Edit Note", "Clear Note", "Don't Roll Notes Forward"])
        XCTAssertTrue(try on("tb_update_note", ["note": id, "cleared": true]).hasPrefix("Nothing changed"))
        XCTAssertFalse(try on("tb_notes").contains("county statement"), "cleared notes are left out unless asked for")
        XCTAssertTrue(try on("tb_notes", ["status": "cleared"]).contains("CLEARED · on account 51200"))
        XCTAssertEqual(try on("tb_update_note", ["note": id, "cleared": false]), "Note [\(id)]: it was reopened.")
        XCTAssertTrue(try onRefused("tb_update_note", ["note": id]).contains("Give what to change"))
        XCTAssertTrue(try onRefused("tb_update_note", ["note": "nothere1", "cleared": true]).contains("No note with the id"))

        // The summary and the check both say what is open.
        XCTAssertTrue(try on("tb_summary").contains("Notes: 4 open, 0 cleared (tb_notes lists them)"))
        XCTAssertTrue(try on("tb_check").contains("4 open notes (tb_notes shows them in full):"))

        // Deleting.
        text = try on("tb_delete_notes", ["notes": [id, e.notes[3].id]])
        XCTAssertTrue(text.hasPrefix("Deleted 2 notes: [\(id)] “Agreed to the county statement.”"), text)
        e = try engagement
        XCTAssertEqual(e.notes.count, 2)
        XCTAssertEqual(e.auditLog.last?.action, "Delete Notes")
    }

    func testNotesOnEntriesAndBinderFilesFollowThem() throws {
        try sampleFile()
        try on("tb_post_entry", ["type": "adjusting", "trial_balance": "Ashford", "lines": [["account": "51200", "debit": 5], ["account": "23000", "credit": 5]]])
        let source = try note("tax bill.txt")
        try on("tb_binder_make_standard_folders")
        let folder = try XCTUnwrap(try server.binder(of: file).folders.first { $0.name.hasPrefix("2000") }?.path)
        try on("tb_binder_add_files", ["sources": [source.path], "folder": folder])
        var e = try engagement
        let filed = try XCTUnwrap(try server.binder(of: file).files.first { $0.name.contains("tax bill") })

        try on("tb_add_note", ["on": "entry", "target": "AJE-1", "text": "Per the county bill."])
        var text = try on("tb_add_note", ["on": "file", "target": filed.path, "text": "Second half still to come."])
        XCTAssertTrue(text.contains("on binder file \(filed.path)"), text)
        e = try engagement
        XCTAssertEqual(e.notes[0].target, .entry(e.journalEntries[0].id))
        XCTAssertEqual(e.notes[1].target, .file(filed.path))

        // Renaming the file through the server takes the note with it.
        try on("tb_binder_rename", ["path": filed.path, "name": "County tax bill"])
        e = try engagement
        let renamed = try XCTUnwrap(try server.binder(of: file).files.first { $0.name.contains("County tax bill") })
        XCTAssertEqual(e.notes[1].target, .file(renamed.path))
        text = try on("tb_notes", ["on": "file"])
        XCTAssertTrue(text.contains("on binder file \(renamed.path)") && !text.contains("no longer in the file"), text)

        // A deleted entry leaves its note behind, marked.
        try on("tb_delete_entries", ["entries": ["AJE-1"]])
        text = try on("tb_notes", ["on": "entry"])
        XCTAssertTrue(text.contains("no longer in the file"), text)
    }

    func testRollForwardSaysWhatHappensToNotes() throws {
        try sampleFile()
        try on("tb_add_note", ["on": "general", "text": "Carry this over.", "roll_forward": true])
        try on("tb_add_note", ["on": "general", "text": "This year only."])
        let e = try engagement
        try on("tb_update_note", ["note": e.notes[0].id, "cleared": true])
        let text = try on("tb_roll_forward", ["dry_run": true])
        XCTAssertTrue(text.contains("Notes: 1 roll forward (and arrive open, even if cleared this year), 1 stay behind."), text)
    }
}
