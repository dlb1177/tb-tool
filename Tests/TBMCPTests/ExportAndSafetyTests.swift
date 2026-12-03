import XCTest
import TBCore
@testable import TBMCP

/// Exports, and the limits on where the server reads and writes.
final class ExportAndSafetyTests: ServerTestCase {

    var out: URL { root.appendingPathComponent("Exports", isDirectory: true) }

    func export(_ what: String, _ name: String, _ more: [String: Any] = [:], file: StaticString = #filePath, line: UInt = #line) throws -> (text: String, data: Data) {
        let target = out.appendingPathComponent(name)
        let text = try on("tb_export", more.merging(["what": what, "path": target.path]) { a, _ in a }, file: file, line: line)
        return (text, try Data(contentsOf: target))
    }

    /// The records of a report exported as JSON.
    func records(_ data: Data) throws -> [[String: Any]]? {
        let object = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertNotNil(object["report"] as? String)
        return object["rows"] as? [[String: Any]]
    }

    // MARK: Exports

    func testEveryReportExportsInEveryFormat() throws {
        try fullFile()
        try on("tb_post_entry", ["type": "adjusting", "trial_balance": "Ashford", "description": "Accrue property tax",
                                 "lines": [["account": "51200", "debit": 1500], ["account": "23000", "credit": 1500]]])
        try on("tb_binder_add_files", ["sources": [try note("Bank.txt").path], "folder": "2000"])
        try on("tb_sign_off", ["paths": ["2000.01"], "level": "prepared"])
        let unchanged = try Data(contentsOf: file)

        let needs: [String: [String: Any]] = [
            "trial_balance": ["trial_balance": "Ashford"], "trial_balance_by_grouping": ["trial_balance": "Ashford"],
            "grouping_accounts": ["grouping": "802"], "account_activity": ["account": "51200"],
        ]
        for what in MCPServer.exportKinds where what != "workbook" {
            for ext in ["xlsx", "csv", "json"] {
                let made = try export(what, "\(what).\(ext)", needs[what] ?? [:])
                XCTAssertTrue(made.text.hasPrefix("Wrote “"), made.text)
                XCTAssertFalse(made.data.isEmpty, "\(what).\(ext)")
                switch ext {
                case "xlsx": XCTAssertEqual(Array(made.data.prefix(2)), Array("PK".utf8), "\(what).xlsx is a zip")
                case "json": XCTAssertNotNil(try records(made.data), "\(what).json holds the report's records")
                default:
                    let text = String(decoding: made.data, as: UTF8.self)
                    XCTAssertTrue(what == "data" || text.contains("Summit Storage, LLC"), "\(what).csv carries the heading: \(text.prefix(200))")
                }
            }
        }
        XCTAssertEqual(try Data(contentsOf: file), unchanged, "an export changes nothing in the trial balance file")

        // What is in them.
        let journal = String(decoding: try Data(contentsOf: out.appendingPathComponent("journal_lines.csv")), as: UTF8.self)
        XCTAssertTrue(journal.contains("AJE-1,Adjusting,2026-12-31,Accrue property tax,Ashford,51200,Property Taxes,1500.00,,"), String(journal.prefix(900)))
        let chart = try XCTUnwrap(try records(try Data(contentsOf: out.appendingPathComponent("chart_of_accounts.json"))))
        XCTAssertEqual(chart.count, try engagement.accounts.count)
        let activity = String(decoding: try Data(contentsOf: out.appendingPathComponent("account_activity.csv")), as: UTF8.self)
        XCTAssertTrue(activity.contains("Accrue property tax"), activity)
        let log = String(decoding: try Data(contentsOf: out.appendingPathComponent("change_log.csv")), as: UTF8.self)
        XCTAssertTrue(log.contains("Claude (MCP) for Jordan Avery") && log.contains("Post AJE-1"), "the log says who: " + String(log.suffix(700)))
        XCTAssertTrue(String(decoding: try Data(contentsOf: out.appendingPathComponent("sign_offs.csv")), as: UTF8.self).contains("2000.01,Bank.txt,2000 Client Financials,Claude (MCP) for Jordan Avery,"))

        // The workbook: every report as a sheet, Excel only.
        let workbook = try export("workbook", "Summit Storage 2026.xlsx")
        XCTAssertTrue(workbook.text.hasPrefix("Wrote the workbook to"), workbook.text)
        XCTAssertTrue(workbook.text.contains("sheets (") && workbook.text.contains("Ashford"), workbook.text)
        XCTAssertEqual(Array(workbook.data.prefix(2)), Array("PK".utf8))
        let sheets = try XCTUnwrap(WorkbookTabs.names(of: out.appendingPathComponent("Summit Storage 2026.xlsx")))
        XCTAssertGreaterThan(sheets.count, 8, "it opens as a workbook: \(sheets)")
        XCTAssertTrue(try onRefused("tb_export", ["what": "workbook", "path": out.appendingPathComponent("wb.csv").path]).contains("should end .xlsx"))
    }

    func testExportOptionsAndRefusals() throws {
        try sampleFile()
        // One kind of entry; one trial balance.
        try on("tb_post_entry", ["type": "adjusting", "trial_balance": "Ashford", "lines": [["account": "51200", "debit": 10], ["account": "23000", "credit": 10]]])
        try on("tb_post_entry", ["type": "tax-only", "trial_balance": "Parent", "lines": [["account": "49600", "debit": 20], ["account": "33000", "credit": 20]]])
        var made = try export("journal_lines", "tje.csv", ["kind": "tax-only"])
        var text = String(decoding: made.data, as: UTF8.self)
        XCTAssertTrue(text.contains("TJE-1") && !text.contains("AJE-1"), text)
        made = try export("journal_lines", "ashford.csv", ["trial_balance": "Ashford"])
        text = String(decoding: made.data, as: UTF8.self)
        XCTAssertTrue(text.contains("AJE-1") && !text.contains("TJE-1"), text)

        // Zero rows are left out unless asked for.
        try on("tb_add_account", ["number": "51999", "name": "Suspense"])
        try on("tb_post_entry", ["type": "adjusting", "trial_balance": "Ashford", "lines": [["account": "51999", "debit": 10], ["account": "23000", "credit": 10]]])
        try on("tb_post_entry", ["type": "adjusting", "trial_balance": "Ashford", "lines": [["account": "51999", "credit": 10], ["account": "23000", "debit": 10]]])
        let hidden = try XCTUnwrap(try records(try export("consolidation", "a.json").data))
        let shown = try XCTUnwrap(try records(try export("consolidation", "b.json", ["hide_zero": false]).data))
        XCTAssertEqual(shown.count, hidden.count + 1, "the account whose entries net to nothing")

        // What a report needs, and what can't be written.
        XCTAssertTrue(try onRefused("tb_export", ["what": "trial_balance", "path": out.appendingPathComponent("x.csv").path]).contains("say which with trial_balance. This file has: Ashford, Parent."))
        XCTAssertTrue(try onRefused("tb_export", ["what": "grouping_accounts", "path": out.appendingPathComponent("x.csv").path]).contains("say which with grouping"))
        XCTAssertTrue(try onRefused("tb_export", ["what": "account_activity", "path": out.appendingPathComponent("x.csv").path]).contains("say which with account"))
        XCTAssertTrue(try onRefused("tb_export", ["what": "account_activity", "account": "99999", "path": out.appendingPathComponent("x.csv").path]).contains("No account “99999”"))
        XCTAssertFalse(fm.fileExists(atPath: out.appendingPathComponent("x.csv").path))
        text = try onRefused("tb_export", ["what": "consolidation", "path": out.appendingPathComponent("report.pdf").path])
        XCTAssertTrue(text.contains("should end .xlsx or .csv or .json"), text)
        XCTAssertTrue(try onRefused("tb_export", ["what": "everything", "path": out.appendingPathComponent("x.csv").path]).contains("what"), "the schema names the reports")

        // Nothing is written over unless told to, and never a trial balance file.
        XCTAssertTrue(try onRefused("tb_export", ["what": "consolidation", "path": out.appendingPathComponent("a.json").path]).contains("already a file at"))
        try on("tb_export", ["what": "consolidation", "path": out.appendingPathComponent("a.json").path, "overwrite": true])
        let before = try Data(contentsOf: file)
        XCTAssertTrue(try onRefused("tb_export", ["what": "data", "path": file.path, "overwrite": true]).contains("never writes over one"))
        XCTAssertEqual(try Data(contentsOf: file), before)
        XCTAssertTrue(try onRefused("tb_export", ["what": "data", "path": "Exports/data.csv"]).contains("not an absolute path"))
        XCTAssertTrue(try onRefused("tb_export", ["what": "data", "path": out.path + "/../../escaped.csv"]).contains("has “..” in it"))
    }

    // MARK: Where the server may work

    func testPathsThatClimbOrLeaveTheRootsAreRefused() throws {
        try sampleFile()
        let before = try Data(contentsOf: file)
        let climbing = binder.path + "/../2026/" + file.lastPathComponent
        XCTAssertTrue(fm.fileExists(atPath: climbing), "the path is real; it is refused for how it is written")
        XCTAssertTrue(try refused("tb_summary", ["file": climbing]).contains("has “..” in it"))
        XCTAssertTrue(try refused("tb_add_account", ["file": climbing, "number": "51999", "name": "Suspense"]).contains("has “..” in it"))
        XCTAssertTrue(try refused("tb_summary", ["file": "2026/" + file.lastPathComponent]).contains("not an absolute path"))
        XCTAssertTrue(try refused("tb_summary", ["file": ""]).contains("absolute path"))
        XCTAssertTrue(try refused("tb_summary", ["file": binder.path]).contains("is a folder"))
        XCTAssertTrue(try refused("tb_summary", ["file": binder.appendingPathComponent("Nope.json").path]).contains("There is no file at"))

        // Outside the folders the server was started for: nothing is read, written or listed.
        let outside = fm.temporaryDirectory.appendingPathComponent("tbmcp-outside-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: outside, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: outside) }
        let stray = outside.appendingPathComponent("Stray.txt")
        try Data("stray\n".utf8).write(to: stray)
        for (tool, arguments) in [
            ("tb_find_files", ["folder": outside.path]),
            ("tb_summary", ["file": stray.path]),
            ("tb_create_file", ["folder": outside.appendingPathComponent("2026").path, "client_name": "Summit Storage, LLC", "period_end": "2026-12-31"]),
            ("tb_import_trial_balance", ["file": file.path, "source": stray.path, "new_trial_balance": "Stray"]),
            ("tb_binder_add_files", ["file": file.path, "sources": [stray.path], "folder": "2000"]),
            ("tb_binder_replace_file", ["file": file.path, "target": "2000", "source": stray.path]),
            ("tb_export", ["file": file.path, "what": "data", "path": outside.appendingPathComponent("data.csv").path]),
            ("tb_export_chart", ["file": file.path, "path": outside.appendingPathComponent("chart.csv").path]),
            ("tb_read_spreadsheet", ["path": stray.path]),
            ("tb_read_pdf", ["path": stray.path]),
            ("tb_roll_forward", ["file": file.path, "destination_folder": outside.appendingPathComponent("2027").path]),
            ("tb_binder_make_standard_folders", ["folder": outside.path]),
        ] as [(String, [String: Any])] {
            let text = try refused(tool, arguments)
            XCTAssertTrue(text.contains("outside the folders this server was started for") || text.contains("Nothing in the binder at") || text.contains("is a folder"), "\(tool): \(text)")
        }
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: outside.path), ["Stray.txt"], "nothing was made outside")
        XCTAssertEqual(try Data(contentsOf: file), before)

        // A symbolic link out of the root is followed before it is judged.
        let link = root.appendingPathComponent("Shortcut")
        try fm.createSymbolicLink(at: link, withDestinationURL: outside)
        XCTAssertTrue(try refused("tb_read_spreadsheet", ["path": link.appendingPathComponent("Stray.txt").path]).contains("outside the folders"))
        XCTAssertTrue(try onRefused("tb_export", ["what": "data", "path": link.appendingPathComponent("data.csv").path]).contains("outside the folders"))
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: outside.path), ["Stray.txt"])
    }

    func testBinderPathsCannotLeaveTheBinder() throws {
        try sampleFile()
        try on("tb_binder_add_files", ["sources": [try note("Bank.txt").path], "folder": "2000"])
        let other = client.appendingPathComponent("2025", isDirectory: true)
        try fm.createDirectory(at: other, withIntermediateDirectories: true)
        try Data("last year\n".utf8).write(to: other.appendingPathComponent("Old.txt"))
        let before = try Data(contentsOf: file)

        for (tool, arguments) in [
            ("tb_binder_trash", ["paths": ["../2025/Old.txt"]]),
            ("tb_binder_trash", ["paths": ["2000 Client Financials/../../2025"]]),
            ("tb_binder_trash", ["paths": [other.appendingPathComponent("Old.txt").path]]),
            ("tb_binder_rename", ["path": "../2025/Old.txt", "name": "New"]),
            ("tb_binder_move", ["paths": ["2000.01"], "to": "../2025"]),
            ("tb_binder_move", ["paths": ["../2025/Old.txt"], "to": "2000"]),
            ("tb_binder_set_index", ["path": "./2000 Client Financials/2000.01 Bank.txt", "index": "none"]),
            ("tb_binder_to_placeholder", ["path": "../2025/Old.txt"]),
            ("tb_binder_make_placeholder", ["folder": "../2025", "document": "Statement.pdf"]),
            ("tb_binder_make_folder", ["name": "Escaped", "parent": "../2025"]),
            ("tb_binder_make_folder", ["name": "../Escaped"]),
            ("tb_binder_make_placeholder", ["folder": "2000", "document": "../Escaped.pdf"]),
            ("tb_binder_rename", ["path": "2000.01", "name": "../Escaped"]),
            ("tb_sign_off", ["paths": ["../2025/Old.txt"], "level": "prepared"]),
            ("tb_edit_references", ["add": [["path": "../2025/Old.txt"]]]),
            ("tb_read_spreadsheet", ["path": "../2025/Old.txt"]),
        ] as [(String, [String: Any])] {
            let text = try onRefused(tool, arguments)
            XCTAssertFalse(text.isEmpty, tool)
        }
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: other.path), ["Old.txt"], "last year's folder is as it was")
        XCTAssertFalse(fm.fileExists(atPath: client.appendingPathComponent("Escaped").path))
        XCTAssertFalse(fm.fileExists(atPath: client.appendingPathComponent("Escaped.pdf").path))
        XCTAssertTrue(exists("2000 Client Financials/2000.01 Bank.txt"))
        XCTAssertFalse(fm.fileExists(atPath: trashFolder.path), "nothing went to the Trash")
        XCTAssertEqual(try Data(contentsOf: file), before)
        XCTAssertTrue(try onRefused("tb_binder_trash", ["paths": ["../2025/Old.txt"]]).contains("Paths with “..” are not accepted"))
        XCTAssertTrue(try onRefused("tb_binder_trash", ["paths": [other.appendingPathComponent("Old.txt").path]]).contains("is an absolute path"))
    }

    func testAFileThatIsNotATrialBalanceIsLeftAlone() throws {
        try sampleFile()
        let other = binder.appendingPathComponent("notes.json")
        try Data(#"{"hello": "world"}"#.utf8).write(to: other)
        XCTAssertTrue(try refused("tb_summary", ["file": other.path]).contains("isn't a TB Tool trial balance file"))
        XCTAssertTrue(try refused("tb_add_account", ["file": other.path, "number": "1", "name": "Cash"]).contains("isn't a TB Tool trial balance file"))
        XCTAssertEqual(try String(contentsOf: other, encoding: .utf8), #"{"hello": "world"}"#)
        XCTAssertFalse(try call("tb_find_files", ["folder": client.path]).contains("notes.json"))
    }

    func testEveryWriteGoesThroughTheLogAndTheLogStaysWhole() throws {
        try sampleFile()
        try on("tb_binder_add_files", ["sources": [try note("Bank.txt").path, try note("Ledger.txt").path], "folder": "2000"])
        try on("tb_post_entry", ["type": "adjusting", "trial_balance": "Ashford", "lines": [["account": "51200", "debit": 10], ["account": "23000", "credit": 10]], "references": [["path": "2000.01"]]])
        try on("tb_update_account", ["account": "51200", "name": "Real Estate Taxes"])
        try on("tb_sign_off", ["paths": ["2000.01"], "level": "prepared"])
        try on("tb_binder_rename", ["path": "2000.01", "name": "Bank statement"])
        try on("tb_binder_trash", ["paths": ["2000.02"]])
        try on("tb_update_settings", ["prepared_by": "J. Avery", "firm": "Example CPAs and Advisors"])

        let e = try engagement
        XCTAssertNil(e.auditLogBreak, "each line follows from the one before")
        XCTAssertTrue(e.auditLog.allSatisfy { $0.actor == ServerTestCase.actor }, "every line says it was Claude, for whom")
        XCTAssertTrue(e.auditLog.allSatisfy { $0.actor.name.hasPrefix("Claude (MCP) for ") })
        XCTAssertEqual(e.auditLog.suffix(7).map(\.action), ["Add to Binder", "Post AJE-1", "Edit Account", "Mark as Prepared", "Rename", "Move to Trash", "Edit Settings"])
        XCTAssertTrue(e.auditLog.suffix(7).allSatisfy { !$0.details.isEmpty }, "and what changed")
        XCTAssertTrue(e.issues().isEmpty)

        // One backup for the session, of the file as it was before the first write.
        let backups = try fm.contentsOfDirectory(atPath: binder.appendingPathComponent("TB Backups").path)
        XCTAssertEqual(backups.count, 1)
        XCTAssertTrue(backups[0].hasPrefix("Summit Storage, LLC 2026 Trial Balance 2026-") || backups[0].hasPrefix("Summit Storage, LLC 2026 Trial Balance 20"), backups[0])
        // A read tool never writes: no log line, no backup, the same bytes.
        let before = try Data(contentsOf: file)
        for tool in ["tb_summary", "tb_check", "tb_accounts", "tb_groupings", "tb_trial_balance", "tb_grouping_report", "tb_journal_entries", "tb_change_log", "tb_sign_offs", "tb_binder_tree"] {
            try on(tool)
        }
        XCTAssertEqual(try Data(contentsOf: file), before)
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: binder.appendingPathComponent("TB Backups").path).count, 1)
    }

    func testEveryToolIsReachableAndAnswersBadArgumentsWithAnErrorResult() throws {
        // Called with nothing at all, each tool says what it needs rather than failing the request.
        for name in server.toolNames {
            let answer = try request("tools/call", ["name": name, "arguments": [String: Any]()])
            let result = try XCTUnwrap(answer["result"] as? [String: Any], "\(name) should answer with a result, not a protocol error")
            XCTAssertEqual(result["isError"] as? Bool, true, name)
            let content = try XCTUnwrap(result["content"] as? [[String: Any]])
            XCTAssertFalse((content.first?["text"] as? String ?? "").isEmpty, name)
        }
    }
}
