import Foundation
import TBCore

// Writing reports out for other programs.

extension MCPServer {

    static let exportKinds = ["workbook", "consolidation", "trial_balance", "trial_balance_by_grouping", "grouping_summary", "grouping_detail",
                              "grouping_accounts", "journal", "journal_lines", "account_activity", "chart_of_accounts", "data", "change_log", "sign_offs"]

    var exportTools: [Tool] {
        [
            Tool("tb_export", "Export a Report or the Workbook", .write,
                 "Writes a report to a file at a path you give. The ending of the path picks the format: .xlsx (formatted, with the binder heading), .csv (with the heading lines above the columns) or .json (the report's title and heading, and “rows”: one record per row keyed by column title, subtotals and totals left out). Amounts are plain numbers: balances signed with debits positive, journal reports in debit and credit columns. What can be exported: workbook (every report as a sheet in one Excel workbook: .xlsx only), consolidation, trial_balance (one trial balance, all seven columns), trial_balance_by_grouping, grouping_summary, grouping_detail, grouping_accounts (one grouping's accounts), journal (the entries as they print), journal_lines (one row per line, for sorting and filtering), account_activity, chart_of_accounts, data (every balance of every account, trial balance and basis in long format, for pivot tables), change_log, sign_offs. PDF export is not available here: it is done in the TB Tool app (File ▸ Export).",
                 [Common.file,
                  req("what", Schema.string("The report.", oneOf: MCPServer.exportKinds)),
                  req("path", Schema.string("Absolute path of the file to write, ending .xlsx, .csv or .json.")),
                  opt("trial_balance", Schema.string("For trial_balance and trial_balance_by_grouping (required), and to limit journal_lines or account_activity to one: the trial balance's name or id.")),
                  opt("basis", Schema.string("For consolidation (default book), the grouping reports (default tax), and the prior-year columns of a trial balance.", oneOf: ["book", "tax"])),
                  opt("grouping", Schema.string("For grouping_accounts: the grouping (id, code or name).")),
                  opt("account", Schema.string("For account_activity: the account (number or name).")),
                  opt("kind", Schema.string("For journal and journal_lines: only entries of this kind.", oneOf: MCPServer.kindNames)),
                  opt("prior_years", Schema.integer("How many prior-year columns to include. Default 1.", min: 0, max: 10)),
                  opt("hide_zero", Schema.bool("Leave out rows that are zero in every column. Default true.")),
                  opt("overwrite", Schema.bool("Replace a file already at that path. Default false."))]) { try $0.export($1) },
        ]
    }

    func export(_ a: Args) throws -> String {
        let url = try fileURL(a)
        let e = try load(url)
        let reports = Reports(e)
        let what = a.string("what")
        let prior = a.int("prior_years", default: 1)
        let hideZero = a.bool("hide_zero", default: true)
        let basisText = a.text("basis")
        func basis(_ standard: Basis) -> Basis { basisText.flatMap(Basis.init(rawValue:)) ?? standard }
        func oneEntity() throws -> Entity {
            guard let text = a.text("trial_balance") else {
                throw TBError("“\(what)” is for one trial balance: say which with trial_balance. This file has: \(e.entities.map(\.name).joined(separator: ", ")).")
            }
            return try entity(text, in: e)
        }
        let kinds: Set<JEType>? = a.text("kind").flatMap(JEType.init(rawValue:)).map { [$0] }

        var tables: [ReportTable]
        switch what {
        case "workbook": tables = reports.workbook(prior: prior, hideZero: hideZero)
        case "consolidation": tables = [reports.consolidating(basis: basis(.book), hideZero: hideZero, prior: prior)]
        case "trial_balance": tables = [reports.entityTrialBalance(entityID: try oneEntity().id, hideZero: hideZero, prior: prior, priorBasis: basis(.book))]
        case "trial_balance_by_grouping": tables = [reports.entityByGrouping(entityID: try oneEntity().id, hideZero: hideZero, prior: prior, priorBasis: basis(.book))]
        case "grouping_summary": tables = [reports.groupingSummary(basis: basis(.tax), detail: false, prior: prior, hideZero: hideZero)]
        case "grouping_detail": tables = [reports.groupingSummary(basis: basis(.tax), detail: true, prior: prior, hideZero: hideZero)]
        case "grouping_accounts":
            guard let text = a.text("grouping") else { throw TBError("grouping_accounts is for one grouping: say which with grouping.") }
            tables = [reports.groupingAccounts(groupingID: try grouping(text, in: e).id, basis: basis(.tax), prior: prior, hideZero: hideZero)]
        case "journal": tables = [reports.journalReport(types: kinds)]
        case "journal_lines": tables = [reports.journalEntries(types: kinds, entityID: try a.text("trial_balance").map { try entity($0, in: e).id })]
        case "account_activity":
            guard let text = a.text("account") else { throw TBError("account_activity is for one account: say which with account.") }
            tables = [reports.accountActivity(accountID: try account(text, in: e).id, entityID: try a.text("trial_balance").map { try entity($0, in: e).id })]
        case "chart_of_accounts": tables = [reports.chartOfAccounts()]
        case "data": tables = [reports.tidy(hideZero: hideZero)]
        case "change_log": tables = [reports.changeLog()]
        case "sign_offs": tables = [reports.signOffs()]
        default: throw TBError("“\(what)” isn't something that can be exported. Choose one of: \(MCPServer.exportKinds.joined(separator: ", ")).")
        }

        let target = try exportTarget(a, allowed: what == "workbook" ? ["xlsx"] : ["xlsx", "csv", "json"])
        let data: Data
        switch target.pathExtension.lowercased() {
        case "xlsx": data = Exporter.xlsx(tables)
        case "csv": data = Data(Exporter.csv(tables[0], heading: true).utf8)
        default: data = Data(Exporter.jsonRecords(tables[0]).utf8)
        }
        try MCPServer.write(data, to: target)
        let rows = tables.map { $0.rows.filter { $0.style != .blank }.count }.reduce(0, +)
        if tables.count > 1 {
            return "Wrote the workbook to \(target.path): \(tables.count) sheets (\(tables.map(\.sheetName).joined(separator: ", ")))."
        }
        return "Wrote “\(tables[0].title)” to \(target.path): \(Text.plural(rows, "row")), \(data.count) bytes."
    }
}
