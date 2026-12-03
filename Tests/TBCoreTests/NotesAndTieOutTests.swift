import XCTest
@testable import TBCore

/// Version 2: notes, frozen columns in exports, and tying the books to last year's return.
/// Nothing here touches the network.
final class NotesAndTieOutTests: XCTestCase {

    let jordan = Actor(name: "Jordan Avery", account: "javery", computer: "Front Desk Mac", device: "TEST-DEVICE")
    let riley = Actor(name: "Riley Chen", account: "rchen", computer: "Review Mac", device: "TEST-DEVICE-2")

    /// One trial balance for 2026 with 2025 closing balances behind it.
    func books() throws -> Engagement {
        var e = Engagement(name: "Summit Storage", periodEnd: "2026-12-31")
        let csv = """
        Account,Debit,Credit
        1000 Cash,64000,
        1500 Buildings,400000,
        1590 Accumulated Depreciation,,70000
        2000 Mortgage Payable,,240000
        3000 Partners' Capital,,140000
        4000 Rental Income,,95000
        6100 Insurance,11000,
        6400 Depreciation Expense,70000,
        """
        let sheet = RawSheet(name: "s", rows: TBImporter.parseCSV(csv))
        let id = try e.addEntity(named: "Ashford")
        _ = try e.importTrialBalance(TBImporter.evaluate(sheet, TBImporter.guess(sheet), sourceName: "Ashford").tb, into: id)
        var prior = PriorPeriod(year: 2025)
        prior.balances = [("1000", 50_000), ("1500", 400_000), ("1590", -60_000), ("2000", -250_000), ("3000", -120_000),
                          ("4000", -90_000), ("6100", 10_000), ("6400", 60_000)].map { PriorBalance(account: $0.0, book: Money(cents: Int64($0.1) * 100)) }
        e.entities[0].priorPeriods = [prior]
        return e
    }

    // MARK: Notes

    func testNotesAreAddedEditedClearedAndReopened() throws {
        var e = try books()
        let entity = e.entities[0].id
        let note = try e.addNote(on: .account("1000", entity: entity), place: "entity:\(entity)", text: "Agree to the **bank rec**", by: jordan, at: "2027-01-05T10:00:00Z")
        XCTAssertEqual(note.label, "Ashford · 1000 Cash")
        XCTAssertFalse(note.rollForward)
        XCTAssertThrowsError(try e.addNote(on: .general, text: "  \n", by: jordan))

        // A note left in one trial balance shows on the account there and where they are added together.
        XCTAssertEqual(e.notes(on: .account("1000", entity: entity)).count, 1)
        XCTAssertEqual(e.notes(on: .account("1000")).count, 1)
        XCTAssertEqual(e.notes(on: .account("1000", entity: "elsewhere")).count, 0)
        XCTAssertEqual(e.notes(on: .account("1500")).count, 0)

        try e.editNote(note.id, text: "Agree to the bank rec, then tick", at: "2027-01-06T09:00:00Z")
        XCTAssertEqual(e.note(note.id)?.modifiedAt, "2027-01-06T09:00:00Z")
        XCTAssertEqual(e.note(note.id)?.createdAt, "2027-01-05T10:00:00Z")
        XCTAssertThrowsError(try e.editNote(note.id, text: ""))

        e.setNoteCleared(true, [note.id], by: riley, at: "2027-01-07T08:00:00Z")
        XCTAssertEqual(e.note(note.id)?.cleared, true)
        XCTAssertEqual(e.note(note.id)?.clearedBy, riley)
        XCTAssertEqual(e.note(note.id)?.clearedAt, "2027-01-07T08:00:00Z")
        e.setNoteCleared(false, [note.id], by: riley)
        XCTAssertEqual(e.note(note.id)?.cleared, false)
        XCTAssertNil(e.note(note.id)?.clearedBy)

        // A line's notes belong to the screen they were left on.
        try e.addNote(on: .line("total-assets"), place: "report:taxBasis", label: "Total assets", text: "Ties to Schedule L", by: jordan)
        XCTAssertEqual(e.notes(on: .line("total-assets"), place: "report:taxBasis").count, 1)
        XCTAssertEqual(e.notes(on: .line("total-assets"), place: "consolidated").count, 0)

        e.deleteNotes([note.id])
        XCTAssertNil(e.note(note.id))
        XCTAssertEqual(e.notes.count, 1)
    }

    func testNotesSurviveTheFileAndFollowWhatTheyAreOn() throws {
        var e = try books()
        let entity = e.entities[0].id
        let onAccount = try e.addNote(on: .account("1590", entity: entity), place: "entity:\(entity)", text: "Roll the schedule", rollForward: true, by: jordan)
        let onFile = try e.addNote(on: .file("2000 Workpapers/2000.01 Depreciation.xlsx"), place: "binder", text: "Client to send", by: jordan)
        let general = try e.addNote(on: .general, text: "# Open items\n- [ ] Engagement letter", by: jordan)
        e.setNoteCleared(true, [onFile.id], by: riley, at: "2027-02-01T12:00:00Z")

        // Written to the file and read back the same; schema 6.
        let data = Store.encode(e)
        let text = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(text.contains("\"schemaVersion\": 6"))
        XCTAssertTrue(text.contains("\"notes\": ["))
        let back = try Store.decode(data)
        XCTAssertEqual(back.notes, e.notes)
        XCTAssertEqual(Store.encode(back), data)
        // A file from before notes opens with none.
        let older = text.replacingOccurrences(of: "\"schemaVersion\": 6", with: "\"schemaVersion\": 5")
        XCTAssertNoThrow(try Store.decode(Data(older.utf8)))

        // Renumbering an account takes its notes with it.
        let new = try e.changeAccount("1590", number: "1595", name: "Accumulated Depreciation")
        XCTAssertEqual(e.note(onAccount.id)?.target.key, new)
        XCTAssertTrue(e.noteTargetExists(e.note(onAccount.id)!.target))

        // Renaming a file, or the folder it is in, takes its notes along.
        _ = e.relink(after: [BinderRename(from: "2000 Workpapers/2000.01 Depreciation.xlsx", to: "2000 Workpapers/2000.02 Depreciation.xlsx")])
        XCTAssertEqual(e.note(onFile.id)?.target.key, "2000 Workpapers/2000.02 Depreciation.xlsx")
        _ = e.relink(after: [BinderRename(from: "2000 Workpapers", to: "2000 Fixed Assets", isFolder: true)])
        XCTAssertEqual(e.note(onFile.id)?.target.key, "2000 Fixed Assets/2000.02 Depreciation.xlsx")
        XCTAssertEqual(e.note(general.id)?.target, .general)
    }

    func testTheChangeLogSaysWhatHappenedToNotes() throws {
        let before = try books()
        var e = before
        let note = try e.addNote(on: .account("1000"), place: "consolidated", text: "Agree to the bank rec", by: jordan)
        XCTAssertEqual(e.changes(since: before), ["Added a note on 1000 Cash: “Agree to the bank rec”"])
        var cleared = e
        cleared.setNoteCleared(true, [note.id], by: riley)
        cleared.setNoteRollForward(true, [note.id])
        XCTAssertEqual(cleared.changes(since: e), ["Cleared the note on 1000 Cash: “Agree to the bank rec”",
                                                   "The note on 1000 Cash “Agree to the bank rec” rolls forward to next year"])
        var gone = cleared
        gone.deleteNotes([note.id])
        XCTAssertEqual(gone.changes(since: cleared), ["Deleted the note on 1000 Cash: “Agree to the bank rec”"])
    }

    func testOnlyNotesMarkedToRollForwardDoAndTheyArriveUncleared() throws {
        var e = try books()
        var je = JournalEntry(number: "AJE-1", type: .adjusting, date: "2026-12-31", description: "Record depreciation", lines: [
            JELine(entity: e.entities[0].id, account: "6400", amount: Money(cents: 100_00)),
            JELine(entity: e.entities[0].id, account: "1590", amount: Money(cents: -100_00)),
        ])
        je.rollForward = .withoutAmounts
        try e.post(je)
        var stays = JournalEntry(number: "AJE-2", type: .adjusting, date: "2026-12-31", description: "One-off", lines: je.lines)
        stays.rollForward = .none
        try e.post(stays)

        let rolls = try e.addNote(on: .account("1590"), place: "consolidated", text: "Update the schedule every year", rollForward: true, by: jordan)
        let onRolled = try e.addNote(on: .entry(je.id), place: "journal", text: "Get the new amount from the client", rollForward: true, by: jordan)
        let onLeft = try e.addNote(on: .entry(stays.id), place: "journal", text: "Ask whether this recurs", rollForward: true, by: jordan)
        try e.addNote(on: .general, text: "Only for this year", by: jordan)
        e.setNoteCleared(true, [rolls.id, onRolled.id], by: riley)

        let summary = try e.rollForwardSummary()
        XCTAssertEqual(summary.notesRolled, 3)
        XCTAssertEqual(summary.notesLeft, 1)

        let next = try e.rolledForward()
        XCTAssertEqual(next.notes.count, 3)
        XCTAssertTrue(next.notes.allSatisfy { !$0.cleared && $0.clearedBy == nil && $0.clearedAt.isEmpty })
        XCTAssertTrue(next.notes.allSatisfy { $0.fromYear == 2026 && $0.rollForward })
        XCTAssertTrue(Set(next.notes.map(\.id)).isDisjoint(with: Set(e.notes.map(\.id))))
        // The note on an entry follows the entry's copy; the one on an entry left behind becomes general.
        let followed = try XCTUnwrap(next.notes.first { $0.text.hasPrefix("Get the new amount") })
        XCTAssertEqual(followed.target.kind, .entry)
        XCTAssertNotNil(next.entry(followed.target.key))
        XCTAssertNotEqual(followed.target.key, je.id)
        let orphan = try XCTUnwrap(next.notes.first { $0.text.hasPrefix("Ask whether") })
        XCTAssertEqual(orphan.target, .general)
        XCTAssertEqual(orphan.label, "AJE-2 · One-off")
        // This year's file is untouched: its notes are still cleared.
        XCTAssertEqual(e.note(rolls.id)?.cleared, true)
        XCTAssertEqual(e.note(onLeft.id)?.rollForward, true)
    }

    func testMarkdownIsReadIntoBlocks() {
        let text = """
        # Heading
        A paragraph with **bold**
        that runs on.

        - one
          - nested
        1. first
        - [ ] to do
        - [x] done
        > quoted
        ---
        | Account | Amount |
        |---|---|
        | 1000 | 50 |
        ```
        code here
        ```
        """
        let blocks = Markdown.blocks(text)
        XCTAssertEqual(blocks.first, .heading(level: 1, text: "Heading"))
        XCTAssertTrue(blocks.contains(.bullet(indent: 0, text: "one")))
        XCTAssertTrue(blocks.contains { if case .bullet(let indent, "nested") = $0 { return indent > 0 }; return false })
        XCTAssertTrue(blocks.contains { if case .numbered(_, _, "first") = $0 { return true }; return false })
        XCTAssertTrue(blocks.contains { if case .check(_, false, "to do", _) = $0 { return true }; return false })
        XCTAssertTrue(blocks.contains { if case .check(_, true, "done", _) = $0 { return true }; return false })
        XCTAssertTrue(blocks.contains(.quote("quoted")))
        XCTAssertTrue(blocks.contains(.rule))
        XCTAssertTrue(blocks.contains(.table(header: ["Account", "Amount"], rows: [["1000", "50"]])))
        XCTAssertTrue(blocks.contains(.code("code here")))

        // Ticking a checklist item rewrites that line only.
        let line = blocks.compactMap { block -> Int? in if case .check(_, false, _, let line) = block { return line }; return nil }.first!
        let ticked = Markdown.togglingCheck(line: line, in: text)
        XCTAssertTrue(ticked.contains("- [x] to do"))
        XCTAssertEqual(ticked.components(separatedBy: "\n").count, text.components(separatedBy: "\n").count)
        XCTAssertEqual(Markdown.togglingCheck(line: line, in: ticked), text)

        XCTAssertEqual(Markdown.excerpt("# Open items\n- [ ] Engagement letter"), "Open items ☐ Engagement letter")
        XCTAssertFalse(Markdown.plain("Agree to the **bank rec**").contains("*"))
        XCTAssertLessThanOrEqual(Markdown.excerpt(String(repeating: "word ", count: 100), limit: 40).count, 41)
    }

    // MARK: Frozen columns

    func testReportsKeepTheirLeadingColumnsInViewInExcel() throws {
        let e = try books()
        let table = Reports(e).entityTrialBalance(entityID: e.entities[0].id, hideZero: false)
        XCTAssertEqual(table.frozenCount, 2)   // account number and name
        let workbook = Exporter.xlsx([table])
        func has(_ s: String) -> Bool { workbook.range(of: Data(s.utf8)) != nil }
        XCTAssertTrue(has(#"<pane xSplit="2""#))
        XCTAssertTrue(has(#"state="frozen""#))
        XCTAssertTrue(has(#"activePane="bottomRight""#))

        var none = table
        none.frozenColumns = 0
        XCTAssertNil(Exporter.xlsx([none]).range(of: Data("xSplit".utf8)))
        var all = table
        all.frozenColumns = 99
        XCTAssertEqual(all.frozenCount, table.columns.count - 1)
        // The workbook still opens.
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("tb-frozen-\(UUID().uuidString).xlsx")
        try workbook.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertFalse(try SourceReader.read(url: url).isEmpty)
    }

    // MARK: Tying out to the prior-year return

    let pdf = Data("%PDF-1.4 a made-up return".utf8)

    func testTheRequestCarriesTheReturnAndTheBooks() throws {
        let e = try books()
        let attachments = [
            ReturnTieOut.Attachment(role: .generalLedger, name: "GL 2026.xlsx", content: .text("<sheet name=\"GL\">\n1000 Cash\topening\t50000\n</sheet>")),
            ReturnTieOut.Attachment(role: .priorReturn, name: "2025 Form 1065.pdf", content: .pdf(pdf, pages: 42)),
        ]
        XCTAssertNil(ReturnTieOut.problem(with: attachments))
        let body = ReturnTieOut.requestBody(for: e, entity: nil, attachments: attachments)
        let json = try XCTUnwrap(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertEqual(json["model"] as? String, "claude-opus-5-5")
        XCTAssertEqual(json["stream"] as? Bool, true)
        XCTAssertEqual((json["thinking"] as? [String: Any])?["type"] as? String, "adaptive")
        XCTAssertEqual(json["fallbacks"] as? String, "default")
        let format = (json["output_config"] as? [String: Any])?["format"] as? [String: Any]
        XCTAssertEqual(format?["type"] as? String, "json_schema")
        // Every object in the schema is closed and names all its properties as required.
        func check(_ any: Any) {
            guard let o = any as? [String: Any] else { return }
            if o["type"] as? String == "object" {
                XCTAssertEqual(o["additionalProperties"] as? Bool, false)
                XCTAssertEqual(Set(o["required"] as? [String] ?? []), Set((o["properties"] as? [String: Any] ?? [:]).keys))
                for value in (o["properties"] as? [String: Any] ?? [:]).values { check(value) }
            }
            if let items = o["items"] { check(items) }
        }
        check(format?["schema"] as Any)

        let content = try XCTUnwrap(((json["messages"] as? [[String: Any]])?.first)?["content"] as? [[String: Any]])
        XCTAssertEqual(content.map { $0["type"] as? String }, ["text", "document", "text"])
        XCTAssertEqual(content[0]["text"] as? String, "The next document is the prior-year tax return: 2025 Form 1065.pdf")
        let source = try XCTUnwrap(content[1]["source"] as? [String: Any])
        XCTAssertEqual(source["type"] as? String, "base64")
        XCTAssertEqual(source["media_type"] as? String, "application/pdf")
        XCTAssertEqual(source["data"] as? String, pdf.base64EncodedString())
        let text = try XCTUnwrap(content[2]["text"] as? String)
        XCTAssertTrue(text.contains("<current_year_general_ledger name=\"GL 2026.xlsx\">"))
        XCTAssertTrue(text.contains("The prior-year return should be for the year ended: 2025-12-31"))
        XCTAssertTrue(text.contains("account id\tnumber\tname\ttype\tgrouping\tprior-year closing (book) · Ashford\tcurrent-year unadjusted · Ashford\tcurrent-year final book · Ashford\n"), text)
        XCTAssertTrue(text.contains("1590\t1590\tAccumulated Depreciation\tAsset\t\t-60000.00\t-70000.00\t-70000.00\n"), text)
        XCTAssertTrue(text.contains("<journal_entries_already_posted_this_year>\n(none)\n"))
    }

    func testFilesThatAreTooMuchAreRefusedBeforeAnythingIsSent() {
        XCTAssertEqual(ReturnTieOut.problem(with: []), "Choose the prior-year tax return, as a PDF.")
        let long = [ReturnTieOut.Attachment(role: .priorReturn, name: "r.pdf", content: .pdf(pdf, pages: 500)),
                    ReturnTieOut.Attachment(role: .other, name: "o.pdf", content: .pdf(pdf, pages: 101))]
        XCTAssertTrue(ReturnTieOut.problem(with: long)?.contains("601 pages") ?? false)
        let heavy = [ReturnTieOut.Attachment(role: .priorReturn, name: "r.pdf", content: .pdf(Data(count: ReturnTieOut.maxPDFBytes + 1), pages: 10))]
        XCTAssertTrue(ReturnTieOut.problem(with: heavy)?.contains("MB") ?? false)
        let wordy = [ReturnTieOut.Attachment(role: .priorReturn, name: "r.pdf", content: .pdf(pdf, pages: 10)),
                     ReturnTieOut.Attachment(role: .generalLedger, name: "gl.csv", content: .text(String(repeating: "x", count: 3 * AIGrouping.inputLimit)))]
        XCTAssertTrue(ReturnTieOut.problem(with: wordy)?.contains("tokens") ?? false)
    }

    /// What Claude might send back: the return shows 12,000 more accumulated depreciation than
    /// the books, and capital lower by the same amount.
    func reply(source: String = "workpaper_file_prior_year") -> String {
        """
        {"return": {"form": "1065", "taxpayer": "Summit Storage, LLC", "year_end": "2025-12-31", "problem": ""},
         "books_source": "\(source)",
         "rows": [
          {"line": "1", "label": "Cash", "section": "assets", "return_amount": 50000, "books_known": true, "books_amount": 49000, "accounts": ["1000", "9999"], "closes_prior_income": false, "comment": ""},
          {"line": "10a", "label": "Buildings and other depreciable assets", "section": "assets", "return_amount": 400000, "books_known": true, "books_amount": 400000, "accounts": ["1500"], "closes_prior_income": false, "comment": ""},
          {"line": "10b", "label": "Less accumulated depreciation", "section": "assets", "return_amount": -72000, "books_known": true, "books_amount": -60000, "accounts": ["1590"], "closes_prior_income": false, "comment": "The return has 12,000 more depreciation than the books."},
          {"line": "19", "label": "Mortgages, notes, bonds payable in 1 year or more", "section": "liabilities", "return_amount": -250000, "books_known": true, "books_amount": -250000, "accounts": [], "closes_prior_income": false, "comment": ""},
          {"line": "21", "label": "Partners' capital accounts", "section": "capital", "return_amount": -128000, "books_known": true, "books_amount": -140000, "accounts": ["3000"], "closes_prior_income": true, "comment": "Lower than the books by the depreciation."}
         ],
         "entries": [
          {"description": "Record 2025 depreciation per the return", "confidence": "high", "reason": "Form 4562 shows 72,000 accumulated; the books have 60,000.", "trial_balance": "Ashford",
           "lines": [{"account": "3000", "debit": 12000, "credit": 0, "memo": ""}, {"account": "1590", "debit": 0, "credit": 12000, "memo": "Per Form 4562"}]},
          {"description": "Out of balance", "confidence": "medium", "reason": "", "trial_balance": "ashford",
           "lines": [{"account": "3000", "debit": 5, "credit": 0, "memo": ""}, {"account": "1590", "debit": 0, "credit": 4, "memo": ""}]},
          {"description": "Unknown account", "confidence": "low", "reason": "", "trial_balance": "ashford",
           "lines": [{"account": "7777", "debit": 5, "credit": 0, "memo": ""}, {"account": "1590", "debit": 0, "credit": 5, "memo": ""}]}
         ],
         "summary": "Capital differs by 12,000, which is depreciation the books did not record."}
        """
    }

    func testTheReplyIsCheckedAgainstTheFile() throws {
        let e = try books()
        let r = try ReturnTieOut.result(from: reply(), for: e, entity: nil)
        XCTAssertEqual(r.form, "1065")
        XCTAssertEqual(r.booksSource, .workpaperFile)
        XCTAssertEqual(r.yearEnd, "2025-12-31")

        // The books' side is the file's own figures, whatever the reply said, and last year's
        // income (20,000) is closed to the capital line.
        let cash = try XCTUnwrap(r.rows.first { $0.line == "1" })
        XCTAssertEqual(cash.accounts, ["1000"])
        XCTAssertEqual(cash.perBooks, Money(cents: 50_000_00))
        let capital = try XCTUnwrap(r.rows.first { $0.line == "21" })
        XCTAssertEqual(capital.perBooks, Money(cents: -140_000_00))
        XCTAssertEqual(capital.difference, Money(cents: 12_000_00))
        // The mortgage was put on no line, so it gets one: nothing is lost, and the books still balance.
        let unplaced = try XCTUnwrap(r.rows.first { $0.id == "unplaced-liabilities" })
        XCTAssertEqual(unplaced.accounts, ["2000"])
        XCTAssertEqual(unplaced.perBooks, Money(cents: -250_000_00))
        XCTAssertEqual(r.rows.compactMap(\.perBooks).sum(), .zero)
        XCTAssertTrue(r.warnings.contains { $0.contains("9999") })
        XCTAssertTrue(r.warnings.contains { $0.contains("Claude's figure for the books differed") })
        XCTAssertFalse(r.warnings.contains { $0.contains("don't balance") })

        // Entries are held to the posting rules.
        XCTAssertEqual(r.entries.count, 3)
        XCTAssertTrue(r.entries[0].canPost)
        XCTAssertEqual(r.entries[0].entity, e.entities[0].id)
        XCTAssertEqual(r.entries[0].confidence, "high")
        XCTAssertTrue(r.entries[1].problems.contains { $0.hasPrefix("Out of balance") })
        XCTAssertTrue(r.entries[2].problems.contains { $0.contains("7777") })
        XCTAssertEqual(r.entries[2].confidence, "medium")

        // With the entry, depreciation and capital both tie.
        let depreciation = try XCTUnwrap(r.rows.first { $0.line == "10b" })
        XCTAssertEqual(depreciation.difference, Money(cents: -12_000_00))
        XCTAssertEqual(ReturnTieOut.remaining(depreciation, after: [r.entries[0]]), .zero)
        XCTAssertEqual(ReturnTieOut.remaining(capital, after: [r.entries[0]]), .zero)
        XCTAssertEqual(ReturnTieOut.capital(r, after: []).remaining, Money(cents: 12_000_00))
        XCTAssertTrue(ReturnTieOut.ties(ReturnTieOut.capital(r, after: [r.entries[0]]).remaining))

        // The table reads liabilities and capital as positive figures.
        let table = ReturnTieOut.table(r, accepted: [r.entries[0]], for: e)
        XCTAssertEqual(table.frozenCount, 2)
        let row = try XCTUnwrap(table.rows.first { $0.id == capital.id })
        XCTAssertEqual(row.cells[2], .money(Money(cents: 128_000_00)))
        XCTAssertEqual(row.cells[3], .money(Money(cents: 140_000_00)))
        XCTAssertEqual(row.cells[4], .money(Money(cents: -12_000_00)))
        XCTAssertEqual(row.cells[5], .money(Money(cents: -12_000_00)))
        XCTAssertEqual(row.cells[6], .money(.zero))
        XCTAssertEqual(ReturnTieOut.entriesTable(r, accepted: [r.entries[0].id], for: e).rows.count, 3 + 6)
        let note = ReturnTieOut.noteText(r, accepted: [r.entries[0]], for: e)
        XCTAssertTrue(note.contains("**Capital per return:** 128,000.00 · **per books:** 140,000.00 · **unexplained:** 0.00"), note)
        XCTAssertTrue(note.contains("| 19 | Mortgages"))
        XCTAssertFalse(note.contains("| 10b |"))
    }

    func testFiguresClaudeReadFromOtherFilesAreKeptAsGiven() throws {
        let e = try books()
        let r = try ReturnTieOut.result(from: reply(source: "current_year_opening_balances"), for: e, entity: e.entities[0].id)
        XCTAssertEqual(r.booksSource, .currentYearOpening)
        XCTAssertEqual(r.rows.first { $0.line == "1" }?.perBooks, Money(cents: 49_000_00))
        XCTAssertNil(r.rows.first { $0.id.hasPrefix("unplaced") })
        XCTAssertThrowsError(try ReturnTieOut.result(from: "not json", for: e, entity: nil))

        var wrongYear = try books()
        wrongYear.periodEnd = "2027-12-31"
        XCTAssertTrue(try ReturnTieOut.result(from: reply(), for: wrongYear, entity: nil).warnings.contains { $0.contains("Check that it is the right return") })
    }

    func testChosenEntriesPostAsAdjustingEntries() throws {
        var e = try books()
        let r = try ReturnTieOut.result(from: reply(), for: e, entity: nil)
        let numbers = try ReturnTieOut.post(r.entries, to: &e, reference: FileReference(path: "1000 Returns/2025 Form 1065.pdf", note: "Prior-year return"))
        XCTAssertEqual(numbers, ["AJE-1"])   // the two that break the rules are left out
        let entry = try XCTUnwrap(e.journalEntries.first)
        XCTAssertEqual(entry.type, .adjusting)
        XCTAssertEqual(entry.date, "2026-12-31")
        XCTAssertEqual(entry.description, "Record 2025 depreciation per the return")
        XCTAssertEqual(entry.references.map(\.path), ["1000 Returns/2025 Form 1065.pdf"])
        XCTAssertEqual(Ledger(e).value(.book, entity: e.entities[0].id, account: "1590"), Money(cents: -82_000_00))
        XCTAssertEqual(e.issues(), [])
    }
}

/// Connecting the MCP server to Claude, in a made-up home folder.
final class ClaudeSetupTests: XCTestCase {
    private var home: URL!
    private let server = ClaudeSetup.Server(command: "/Applications/TB Tool.app/Contents/MacOS/tbmcp", root: "/Users/jordan/Clients")

    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("tb-claude-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: home)
    }

    private func config() throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: ClaudeSetup.desktopConfig(home: home))) as? [String: Any])
    }

    func testConnectingClaudeDesktopKeepsEverythingElseInItsSettings() throws {
        XCTAssertEqual(ClaudeSetup.desktopState(home: home, server: server), .notInstalled)
        XCTAssertThrowsError(try ClaudeSetup.connectDesktop(home: home, server: server)) {
            XCTAssertTrue($0.localizedDescription.contains("Open the Claude app once"))
        }
        try FileManager.default.createDirectory(at: ClaudeSetup.desktopFolder(home: home), withIntermediateDirectories: true)
        XCTAssertEqual(ClaudeSetup.desktopState(home: home, server: server), .notConnected)

        // No settings file yet: one is made.
        XCTAssertNil(try ClaudeSetup.connectDesktop(home: home, server: server))
        XCTAssertEqual(ClaudeSetup.desktopState(home: home, server: server), .connected)
        var entry = try XCTUnwrap((try config()["mcpServers"] as? [String: Any])?["tb-tool"] as? [String: Any])
        XCTAssertEqual(entry["command"] as? String, "/Applications/TB Tool.app/Contents/MacOS/tbmcp")
        XCTAssertEqual(entry["args"] as? [String], ["--root", "/Users/jordan/Clients"])

        // Other servers and other settings stay; the file as it was is kept beside it.
        let existing = #"{"globalShortcut": "Cmd+Shift+C", "mcpServers": {"files": {"command": "npx", "args": ["-y", "files"], "env": {"A": "1"}}}}"#
        try Data(existing.utf8).write(to: ClaudeSetup.desktopConfig(home: home))
        let backup = try XCTUnwrap(try ClaudeSetup.connectDesktop(home: home, server: ClaudeSetup.Server(command: "/elsewhere/tbmcp")))
        XCTAssertEqual(try String(contentsOf: backup, encoding: .utf8), existing)
        let after = try config()
        XCTAssertEqual(after["globalShortcut"] as? String, "Cmd+Shift+C")
        let servers = try XCTUnwrap(after["mcpServers"] as? [String: Any])
        XCTAssertEqual((servers["files"] as? [String: Any])?["args"] as? [String], ["-y", "files"])
        XCTAssertEqual(((servers["files"] as? [String: Any])?["env"] as? [String: String])?["A"], "1")
        entry = try XCTUnwrap(servers["tb-tool"] as? [String: Any])
        XCTAssertNil(entry["args"], "no folder chosen, no arguments")
        XCTAssertEqual(ClaudeSetup.desktopState(home: home, server: server), .different(command: "/elsewhere/tbmcp", arguments: []))

        XCTAssertTrue(try ClaudeSetup.disconnectDesktop(home: home))
        XCTAssertFalse(try ClaudeSetup.disconnectDesktop(home: home))
        XCTAssertEqual(ClaudeSetup.desktopState(home: home, server: server), .notConnected)
        XCTAssertNotNil((try config()["mcpServers"] as? [String: Any])?["files"])

        // A settings file that isn't JSON is never overwritten.
        try Data("{ not json".utf8).write(to: ClaudeSetup.desktopConfig(home: home))
        XCTAssertEqual(ClaudeSetup.desktopState(home: home, server: server), .unreadable)
        XCTAssertThrowsError(try ClaudeSetup.connectDesktop(home: home, server: server))
        XCTAssertEqual(try String(contentsOf: ClaudeSetup.desktopConfig(home: home), encoding: .utf8), "{ not json")
    }

    func testClaudeCodeCommandAndSkill() throws {
        XCTAssertEqual(ClaudeSetup.codeCommand(server: server),
                       #"claude mcp add --transport stdio --scope user tb-tool -- "/Applications/TB Tool.app/Contents/MacOS/tbmcp" --root "/Users/jordan/Clients""#)
        XCTAssertEqual(ClaudeSetup.codeCommand(server: ClaudeSetup.Server(command: "/a b/tbmcp")),
                       #"claude mcp add --transport stdio --scope user tb-tool -- "/a b/tbmcp""#)
        XCTAssertTrue(ClaudeSetup.projectJSON(server: server).contains(#""command" : "/Applications/TB Tool.app/Contents/MacOS/tbmcp""#))

        let source = home.appendingPathComponent("SKILL.md")
        try Data("---\nname: tb-tool\n---\nOne\n".utf8).write(to: source)
        XCTAssertEqual(ClaudeSetup.skillState(home: home, source: source), .notInstalled)
        try ClaudeSetup.installSkill(home: home, source: source)
        XCTAssertEqual(ClaudeSetup.skillFile(home: home).path, home.path + "/.claude/skills/tb-tool/SKILL.md")
        XCTAssertEqual(ClaudeSetup.skillState(home: home, source: source), .installed)
        try Data("---\nname: tb-tool\n---\nTwo\n".utf8).write(to: source)
        XCTAssertEqual(ClaudeSetup.skillState(home: home, source: source), .outOfDate)
        try ClaudeSetup.installSkill(home: home, source: source)
        XCTAssertEqual(ClaudeSetup.skillState(home: home, source: source), .installed)
    }
}
