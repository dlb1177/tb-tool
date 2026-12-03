import Foundation

// Tying the books to last year's tax return, with Claude reading the return.
//
// The ending balance sheet on a return (Schedule L, end of tax year) should be where this year's
// books begin. The app sends the prior-year return as a PDF with the file's accounts and
// balances, and optionally a general ledger, trial balances that carry beginning balances, and
// other files from the binder. What comes back is Schedule L line by line beside the books,
// journal entries Claude is confident would tie retained earnings (or partners' capital), and a
// comment on every line that still differs. A person reviews all of it before anything posts.
//
// This file builds the request, reads the reply and does the arithmetic. It makes no network
// call itself.

public enum ReturnTieOut {

    /// What a file was chosen as.
    public enum Role: String, CaseIterable, Sendable {
        case priorReturn, generalLedger, priorTrialBalance, currentTrialBalance, other

        public var label: String {
            switch self {
            case .priorReturn: return "Prior-year tax return"
            case .generalLedger: return "Current-year general ledger"
            case .priorTrialBalance: return "Prior-year trial balance"
            case .currentTrialBalance: return "Current-year trial balance with beginning balances"
            case .other: return "Other context"
            }
        }

        var tag: String {
            switch self {
            case .priorReturn: return "prior_year_tax_return"
            case .generalLedger: return "current_year_general_ledger"
            case .priorTrialBalance: return "prior_year_trial_balance"
            case .currentTrialBalance: return "current_year_trial_balance_with_beginning_balances"
            case .other: return "other_context"
            }
        }
    }

    /// One file that goes with the request: a PDF as it is, or a workbook as plain text.
    public struct Attachment: Equatable, Sendable {
        public enum Content: Equatable, Sendable {
            case pdf(Data, pages: Int)
            case text(String)
        }

        public var role: Role
        public var name: String
        public var content: Content

        public init(role: Role, name: String, content: Content) {
            self.role = role
            self.name = name
            self.content = content
        }

        /// About how many tokens the file takes up in the request.
        public var estimatedTokens: Int {
            switch content {
            case .pdf(_, let pages): return pages * ReturnTieOut.tokensPerPage
            case .text(let text): return AIGrouping.estimatedTokens(text)
            }
        }

        public var pdfBytes: Int {
            if case .pdf(let data, _) = content { return data.count }
            return 0
        }

        public var pdfPages: Int {
            if case .pdf(_, let pages) = content { return pages }
            return 0
        }
    }

    /// The most PDF pages one request may carry, over all its files.
    public static let maxPages = 600
    /// The most PDF data one request may carry. The API takes 32 MB in all, and a PDF grows by a
    /// third on the way; this leaves room for the rest.
    public static let maxPDFBytes = 22_000_000
    /// A page of a PDF is read both as text and as a picture: about this many tokens.
    public static let tokensPerPage = 2_500

    /// Why these files can't be sent as they are, or nil when they can.
    public static func problem(with attachments: [Attachment], otherTokens: Int = 0) -> String? {
        guard attachments.contains(where: { $0.role == .priorReturn && $0.pdfPages > 0 }) else {
            return "Choose the prior-year tax return, as a PDF."
        }
        let pages = attachments.map(\.pdfPages).reduce(0, +)
        if pages > maxPages {
            return "The PDFs come to \(pages.formatted()) pages, and one request can carry \(maxPages). Send fewer pages of the return (the federal return through Schedule M-2 and its statements is what matters), or leave out another PDF. Nothing was sent."
        }
        let bytes = attachments.map(\.pdfBytes).reduce(0, +)
        if bytes > maxPDFBytes {
            return "The PDFs come to \(megabytes(bytes)), and one request can carry about \(megabytes(maxPDFBytes)). Send fewer pages of the return, or leave out another PDF. Nothing was sent."
        }
        let tokens = attachments.map(\.estimatedTokens).reduce(0, +) + otherTokens
        if tokens > AIGrouping.inputLimit {
            return "That is about \(tokens.formatted()) tokens, more than one request can carry (\(AIGrouping.inputLimit.formatted())). Send fewer pages of the return or leave out some of the larger files. Nothing was sent."
        }
        return nil
    }

    public static func megabytes(_ bytes: Int) -> String {
        let mb = Double(bytes) / 1_000_000
        return mb < 10 ? String(format: "%.1f MB", mb) : "\(Int(mb.rounded())) MB"
    }

    // MARK: The books in the file

    /// The year before the file's current year, when the trial balances in scope have closing
    /// balances stored for it (rolled forward or imported).
    public static func priorYear(in e: Engagement, entity: String?) -> Int? {
        guard let current = e.currentYear else { return nil }
        let entities = e.entities.filter { entity == nil || $0.id == entity }
        let has = entities.contains { $0.priorPeriods.contains { $0.year == current - 1 && $0.balances.contains { !$0.isZero } } }
        return has ? current - 1 : nil
    }

    /// The trial balances a run covers.
    public static func entities(in e: Engagement, entity: String?) -> [Entity] {
        e.entities.filter { entity == nil || $0.id == entity }
    }

    /// An account's closing book balance last year, as the file has it, for the scope: one trial
    /// balance, or all of them with last year's eliminations.
    public static func fileBeginning(_ ledger: Ledger, year: Int, entity: String?, account: String) -> Money {
        if let entity { return ledger.prior(.book, year: year, entity: entity, account: account) }
        return ledger.priorConsolidated(.book, year: year, account: account)
    }

    /// Last year's net income per the file's stored balances (income positive): what closed into equity.
    public static func filePriorIncome(_ ledger: Ledger, year: Int, entity: String?) -> Money {
        -ledger.engagement.accounts.filter { $0.type.isIncomeStatement }
            .map { fileBeginning(ledger, year: year, entity: entity, account: $0.id) }.sum()
    }

    private static func clean(_ s: String) -> String { s.replacingOccurrences(of: "\t", with: " ").replacingOccurrences(of: "\n", with: " ") }

    /// The file's side of the comparison, as text: the accounts with last year's closing balances
    /// (where the file has them) and this year's, and the entries already posted this year.
    public static func books(for e: Engagement, entity: String?) -> String {
        let ledger = Ledger(e)
        let scope = entities(in: e, entity: entity)
        let prior = priorYear(in: e, entity: entity)
        var out = "Client: \(clean(e.name))\nCurrent year end: \(e.periodEnd)\n"
        if let end = Timestamp.day(e.periodEnd, addingYears: -1) { out += "The prior-year return should be for the year ended: \(end)\n" }
        if !e.binder.entityType.isEmpty { out += "Entity type: \(clean(e.binder.entityType))\n" }
        if entity == nil && scope.count > 1 {
            out += "Scope: all \(scope.count) trial balances together. They make up the one set of books the return was filed on.\n"
        } else {
            out += "Scope: the trial balance “\(clean(scope.first?.name ?? ""))”.\n"
        }
        out += "\n<trial_balances>\nid\tname\tprior-year closing balances stored in the workpaper file\n"
        for ent in scope {
            let has = prior.map { y in ent.priorPeriods.contains { $0.year == y && $0.balances.contains { !$0.isZero } } } ?? false
            out += [ent.id, clean(ent.name), has ? "yes" : "no"].joined(separator: "\t") + "\n"
        }
        out += "</trial_balances>\n\n"

        out += "<accounts>\naccount id\tnumber\tname\ttype\tgrouping"
        for ent in scope {
            let n = clean(ent.name)
            if prior != nil { out += "\tprior-year closing (book) · \(n)" }
            out += "\tcurrent-year unadjusted · \(n)\tcurrent-year final book · \(n)"
        }
        let elims = entity == nil && prior != nil && e.accounts.contains { !ledger.priorEliminations(year: prior!, account: $0.id).isZero }
        if elims { out += "\tprior-year eliminations" }
        out += "\n"
        for a in e.sortedAccounts {
            var cells = [a.id, a.number, a.name, a.type.label, a.grouping.map { e.groupingLabel($0) } ?? ""].map(clean)
            var any = false
            for ent in scope {
                if let prior {
                    let p = ledger.prior(.book, year: prior, entity: ent.id, account: a.id)
                    any = any || !p.isZero
                    cells.append(p.plain)
                }
                let u = ledger.value(.unadjusted, entity: ent.id, account: a.id), b = ledger.value(.book, entity: ent.id, account: a.id)
                any = any || !u.isZero || !b.isZero
                cells += [u.plain, b.plain]
            }
            if elims {
                let x = ledger.priorEliminations(year: prior!, account: a.id)
                any = any || !x.isZero
                cells.append(x.plain)
            }
            // Equity accounts are always listed: an entry may need one that has no balance yet.
            if any || a.type == .equity { out += cells.joined(separator: "\t") + "\n" }
        }
        out += "</accounts>\n"
        out += "Every balance is debit positive, credit negative. Prior-year revenue and expense balances are before closing: last year's net income is not yet in the equity accounts' prior-year closing balances.\n\n"

        let ids = Set(scope.map(\.id))
        let posted = Reports(ledger: ledger).sortedEntries().filter { je in !je.pending && je.lines.contains { ids.contains($0.entity) } }
        out += "<journal_entries_already_posted_this_year>\n"
        if posted.isEmpty { out += "(none)\n" }
        for je in posted {
            out += "\(je.number) (\(je.type.label.lowercased())) \(clean(je.description))\n"
            for l in je.lines {
                out += "\t\(clean(e.entity(l.entity)?.name ?? l.entity))\t\(clean(l.account))\t\(l.amount.plain)\n"
            }
        }
        out += "</journal_entries_already_posted_this_year>\n"
        return out
    }

    // MARK: What is sent

    public static let system = """
    You are helping a CPA start this year's tax workpapers for a client. The first job of the \
    year is to tie the books to last year's tax return: the end-of-year column of Schedule L on \
    the prior-year return should equal the balances this year's books open with, and above all \
    the capital lines should (retained earnings on a corporate return, partners' capital on a \
    partnership return). Where they differ, the usual cause is that the client's books never \
    recorded what the preparer adjusted last year, or that something was posted straight to \
    equity since. You are given the prior-year return as a PDF and the accounts and balances \
    from the CPA's workpaper file, and perhaps a general ledger, trial balances and other files.

    What to produce:
    1. Read the return. Take Schedule L's end-of-year amounts, and read Schedules M-1 and M-2 \
    (or K-1 capital account analysis) and the supporting statements: they explain the capital lines.
    2. Work out what the books open the year with, account by account. Prefer, in this order: \
    the beginning-of-year column of a current-year trial balance file, or the opening balances \
    in the general ledger (these are the client's books as they actually opened the year); then \
    a prior-year trial balance file's closing balances; then the prior-year closing balances \
    stored in the workpaper file. If none of those exist, only capital can be compared: take \
    opening equity from the current-year equity accounts, backing out this year's activity \
    where it sits in its own accounts. Say which you used in books_source.
    3. Put every balance sheet account on the Schedule L line it belongs to, and give one row \
    per Schedule L line that has an amount on the return or in the books. Keep the parts of a \
    line as separate rows (10a buildings and other depreciable assets, 10b accumulated \
    depreciation). Use the account's grouping in the workpaper file as a strong hint. Each \
    account id appears on one row only.
    4. Propose journal entries only where you can see what happened with high or medium \
    confidence: the difference on an asset or liability line is matched by an opposite \
    difference in capital and the return or the files show why (an adjusting entry last year \
    the client did not book, depreciation recorded on the return and not in the books, an \
    amount posted to retained earnings this year that belongs elsewhere). Each entry is dated \
    this year and is posted to this year's books, so it corrects both the account and equity. \
    Do not propose an entry for a difference you cannot explain, for rounding (the return is in \
    whole dollars), or for something an entry already posted this year takes care of. An entry \
    that only plugs retained earnings to make it agree is never acceptable.
    5. On every row that differs after your entries, say in the comment what the difference \
    might be and what to look at. Do not leave a differing row without a comment.

    Rules for the figures:
    - Every amount is in dollars, debit positive and credit negative: assets are positive, \
    accumulated depreciation and allowances negative, liabilities and capital negative, a \
    deficit in capital positive. Use this for the return's amounts as well as the books'.
    - Use account ids and trial balance ids exactly as given. Never invent an account: if the \
    entry needs an account the chart does not have, do not propose it, and say so in the row's comment.
    - Each entry balances (debits equal credits) and posts to one trial balance.
    - Last year's net income closes to one row: retained earnings (unappropriated), or \
    partners' capital. Set closes_prior_income on that row and no other. When the books' \
    figures come from prior-year closing balances before closing, include last year's net \
    income in that row's books_amount.
    - If the PDF is not a return with a Schedule L, or is for a different taxpayer or year than \
    expected, say so in return.problem and give no rows or entries you are not sure of.
    - Keep reasons and comments short enough to read at a glance: a sentence or two.
    """

    static var schema: JSONValue {
        func prop(_ type: String, _ description: String = "", _ extra: [JSONField] = []) -> JSONValue {
            .object([JSONField("type", .string(type))] + (description.isEmpty ? [] : [JSONField("description", .string(description))]) + extra)
        }
        func object(_ fields: [(String, JSONValue)]) -> JSONValue {
            .object([
                JSONField("type", .string("object")),
                JSONField("properties", .object(fields.map { JSONField($0.0, $0.1) })),
                JSONField("required", .array(fields.map { .string($0.0) })),
                JSONField("additionalProperties", .bool(false)),
            ])
        }
        func array(_ items: JSONValue, _ description: String = "") -> JSONValue {
            .object([JSONField("type", .string("array"))] + (description.isEmpty ? [] : [JSONField("description", .string(description))]) + [JSONField("items", items)])
        }
        func choice(_ values: [String], _ description: String = "") -> JSONValue {
            prop("string", description, [JSONField("enum", .array(values.map { .string($0) }))])
        }
        let row = object([
            ("line", prop("string", "The Schedule L line as printed: 1, 2a, 2b, 10a, 10b, 21…")),
            ("label", prop("string", "The line's description: Cash, Buildings and other depreciable assets…")),
            ("section", choice(["assets", "liabilities", "capital"])),
            ("return_amount", prop("number", "End of tax year, per the return. Debit positive, credit negative.")),
            ("books_known", prop("boolean", "False when nothing you were given shows what the books opened the year with on this line.")),
            ("books_amount", prop("number", "What the books open the year with on this line. Debit positive, credit negative. 0 when books_known is false.")),
            ("accounts", array(prop("string"), "The ids of the accounts that make up this line.")),
            ("closes_prior_income", prop("boolean", "True on the one capital row that last year's net income closes to.")),
            ("comment", prop("string", "Empty when the line ties. Otherwise what the difference is or might be.")),
        ])
        let entryLine = object([
            ("account", prop("string", "An account id, exactly as given.")),
            ("debit", prop("number", "0 when the line is a credit.")),
            ("credit", prop("number", "0 when the line is a debit.")),
            ("memo", prop("string")),
        ])
        let entry = object([
            ("description", prop("string", "The entry's description as it should read in the journal.")),
            ("confidence", choice(["high", "medium"])),
            ("reason", prop("string", "What in the return or the files shows this is what happened.")),
            ("trial_balance", prop("string", "The id of the trial balance the entry posts to.")),
            ("lines", array(entryLine)),
        ])
        return object([
            ("return", object([
                ("form", prop("string", "1065, 1120-S, 1120… Empty if the PDF is not a return.")),
                ("taxpayer", prop("string")),
                ("year_end", prop("string", "The tax year's last day, YYYY-MM-DD. Empty if not found.")),
                ("problem", prop("string", "Empty unless the PDF is not usable: no Schedule L, the wrong taxpayer, the wrong year.")),
            ])),
            ("books_source", choice(["current_year_opening_balances", "prior_year_trial_balance_file", "workpaper_file_prior_year", "current_year_equity_only", "none"])),
            ("rows", array(row)),
            ("entries", array(entry)),
            ("summary", prop("string", "Two or three sentences: whether capital ties, what the entries do, what is left.")),
        ])
    }

    /// The text that goes with the files: the books, and the question.
    public static func question(for e: Engagement, entity: String?, attachments: [Attachment]) -> String {
        var out = ""
        for a in attachments {
            if case .text(let text) = a.content {
                out += "<\(a.role.tag) name=\"\(clean(a.name))\">\n\(text)\n</\(a.role.tag)>\n\n"
            }
        }
        out += "<workpaper_file>\n\(books(for: e, entity: entity))</workpaper_file>\n\n"
        out += "Tie the books' beginning balances to the end-of-year Schedule L on the prior-year return, propose the entries you are confident of, and comment on what is left."
        return out
    }

    /// The body of the request. A PDF goes as a document, each one named just before it; the
    /// workbooks and the file's own figures go as text after them.
    public static func requestBody(for e: Engagement, entity: String?, attachments: [Attachment]) -> Data {
        var content: [JSONValue] = []
        var pdfs: [Data] = []
        // The return first, then the other PDFs.
        let ordered = attachments.filter { $0.role == .priorReturn } + attachments.filter { $0.role != .priorReturn }
        for a in ordered {
            guard case .pdf(let data, _) = a.content else { continue }
            content.append(.object([JSONField("type", .string("text")), JSONField("text", .string("The next document is the \(a.role.label.lowercased()): \(clean(a.name))"))]))
            content.append(.object([
                JSONField("type", .string("document")),
                JSONField("source", .object([
                    JSONField("type", .string("base64")),
                    JSONField("media_type", .string("application/pdf")),
                    JSONField("data", .string(placeholder(pdfs.count))),
                ])),
            ]))
            pdfs.append(data)
        }
        content.append(.object([JSONField("type", .string("text")), JSONField("text", .string(question(for: e, entity: entity, attachments: attachments)))]))
        let body = JSONValue.object([
            JSONField("model", .string(AIGrouping.model)),
            JSONField("max_tokens", .int(64_000)),
            JSONField("stream", .bool(true)),
            JSONField("thinking", .object([JSONField("type", .string("adaptive"))])),
            JSONField("output_config", .object([
                JSONField("effort", .string("high")),
                JSONField("format", .object([JSONField("type", .string("json_schema")), JSONField("schema", schema)])),
            ])),
            JSONField("fallbacks", .string("default")),
            JSONField("system", .string(system)),
            JSONField("messages", .array([.object([JSONField("role", .string("user")), JSONField("content", .array(content))])])),
        ])
        // The PDFs are put in afterwards, so megabytes of base64 aren't walked as text.
        var out = Data()
        var rest = Substring(body.render())
        for (n, pdf) in pdfs.enumerated() {
            guard let at = rest.range(of: placeholder(n)) else { continue }
            out.append(Data(rest[..<at.lowerBound].utf8))
            out.append(pdf.base64EncodedData())
            rest = rest[at.upperBound...]
        }
        out.append(Data(rest.utf8))
        return out
    }

    private static func placeholder(_ n: Int) -> String { "@@TB-TOOL-PDF-\(n)@@" }

    // MARK: What comes back

    public enum Section: String, Sendable {
        case assets, liabilities, capital
        public var label: String {
            switch self {
            case .assets: return "Assets"
            case .liabilities: return "Liabilities"
            case .capital: return "Capital"
            }
        }
    }

    public enum BooksSource: String, Sendable {
        case currentYearOpening = "current_year_opening_balances"
        case priorTrialBalanceFile = "prior_year_trial_balance_file"
        case workpaperFile = "workpaper_file_prior_year"
        case equityOnly = "current_year_equity_only"
        case none

        public var label: String {
            switch self {
            case .currentYearOpening: return "the client's opening balances this year, as Claude read them from the files you chose"
            case .priorTrialBalanceFile: return "the prior-year trial balance file, as Claude read it"
            case .workpaperFile: return "the prior-year closing balances in this file"
            case .equityOnly: return "this year's equity accounts only (nothing shows the other opening balances)"
            case .none: return "nothing: no beginning balances were found"
            }
        }
    }

    /// One Schedule L line beside the books. Amounts are debit positive.
    public struct Row: Equatable, Identifiable, Sendable {
        public var id: String
        public var line: String
        public var label: String
        public var section: Section
        public var perReturn: Money
        /// Nil when nothing shows what the books opened with on this line.
        public var perBooks: Money?
        public var accounts: [String]
        public var closesPriorIncome: Bool
        public var comment: String

        public var difference: Money? { perBooks.map { perReturn - $0 } }
    }

    public struct Proposed: Equatable, Identifiable, Sendable {
        public var id: String
        public var description: String
        public var confidence: String
        public var reason: String
        public var entity: String
        public var lines: [JELine]
        /// Why the entry can't be posted as it came back (out of balance, an unknown account). Empty when it can.
        public var problems: [String]

        public var canPost: Bool { problems.isEmpty }
        public var total: Money { lines.map(\.amount.debit).sum() }
    }

    public struct Result: Equatable, Sendable {
        public var form = ""
        public var taxpayer = ""
        public var yearEnd = ""
        public var problem = ""
        public var booksSource = BooksSource.none
        public var rows: [Row] = []
        public var entries: [Proposed] = []
        public var summary = ""
        /// Things the reviewer should know that the app found itself.
        public var warnings: [String] = []

        public init() {}
    }

    /// Differences this small are the return's rounding to whole dollars.
    public static let rounding = Money(cents: 100)

    /// Reads the model's answer. Accounts and trial balances that aren't in the file are dropped
    /// (and said so); entries are checked against the posting rules; and where the books' side
    /// is the file's own prior-year balances, the app works the figures out itself.
    public static func result(from text: String, for e: Engagement, entity: String?) throws -> Result {
        guard let root = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any] else {
            throw TBError("The reply couldn't be read. Nothing was changed.")
        }
        func money(_ v: Any?) -> Money { Money(double: (v as? NSNumber)?.doubleValue ?? 0) }
        func string(_ v: Any?) -> String { (v as? String ?? "").trimmed }

        var out = Result()
        let ret = root["return"] as? [String: Any] ?? [:]
        out.form = string(ret["form"])
        out.taxpayer = string(ret["taxpayer"])
        out.yearEnd = string(ret["year_end"])
        out.problem = string(ret["problem"])
        out.summary = string(root["summary"])
        out.booksSource = BooksSource(rawValue: string(root["books_source"])) ?? .none

        let known = Set(e.accounts.map(\.id))
        var placed = Set<String>()
        var unknown = Set<String>()
        for (n, item) in (root["rows"] as? [[String: Any]] ?? []).enumerated() {
            var accounts: [String] = []
            for raw in item["accounts"] as? [String] ?? [] {
                let id = known.contains(raw) ? raw : (e.resolveAccount(raw)?.id ?? "")
                if id.isEmpty { unknown.insert(raw) } else if placed.insert(id).inserted { accounts.append(id) }
            }
            let has = item["books_known"] as? Bool ?? true
            out.rows.append(Row(id: "row\(n)", line: string(item["line"]), label: string(item["label"]),
                                section: Section(rawValue: string(item["section"])) ?? .assets,
                                perReturn: money(item["return_amount"]), perBooks: has ? money(item["books_amount"]) : nil,
                                accounts: accounts, closesPriorIncome: item["closes_prior_income"] as? Bool ?? false,
                                comment: string(item["comment"])))
        }
        if !unknown.isEmpty {
            out.warnings.append("Claude named \(unknown.count) account\(unknown.count == 1 ? "" : "s") that \(unknown.count == 1 ? "isn't" : "aren't") in this file's chart (\(unknown.sorted().prefix(5).joined(separator: ", "))); \(unknown.count == 1 ? "it was" : "they were") left out.")
        }
        // Last year's income closes to one row only.
        var closing = false
        for i in out.rows.indices where out.rows[i].closesPriorIncome {
            if closing || out.rows[i].section != .capital { out.rows[i].closesPriorIncome = false }
            closing = closing || out.rows[i].closesPriorIncome
        }

        useFileBalances(&out, e, entity: entity)

        let scope = entities(in: e, entity: entity)
        for (n, item) in (root["entries"] as? [[String: Any]] ?? []).enumerated() {
            var problems: [String] = []
            let named = string(item["trial_balance"])
            var target = scope.first { $0.id == named }?.id ?? scope.first { $0.name.caseInsensitiveCompare(named) == .orderedSame }?.id
            if target == nil, scope.count == 1 { target = scope[0].id }
            if target == nil { problems.append("It names a trial balance that isn't part of this run.") }
            var lines: [JELine] = []
            for l in item["lines"] as? [[String: Any]] ?? [] {
                let raw = string(l["account"])
                let account = known.contains(raw) ? raw : (e.resolveAccount(raw)?.id ?? raw)
                let amount = money(l["debit"]) - money(l["credit"])
                if amount.isZero { continue }
                lines.append(JELine(entity: target ?? "", account: account, amount: amount, memo: string(l["memo"])))
            }
            var entry = JournalEntry(number: "PROPOSED-\(n + 1)", type: .adjusting, date: e.periodEnd, description: string(item["description"]), lines: lines)
            entry.pending = false
            // The number and the trial balance are settled when it is posted; the other rules apply now.
            problems += e.validationErrors(for: entry).filter { !$0.contains("choose a trial balance") && !$0.hasPrefix("Entry number") && !$0.hasPrefix("The date") }
            let confidence = string(item["confidence"]) == "high" ? "high" : "medium"
            out.entries.append(Proposed(id: "entry\(n)", description: entry.description, confidence: confidence, reason: string(item["reason"]),
                                        entity: target ?? "", lines: lines, problems: problems))
        }

        // What the app can check for itself.
        if let expected = Timestamp.day(e.periodEnd, addingYears: -1), !out.yearEnd.isEmpty, out.yearEnd != expected {
            out.warnings.append("The return is for the year ended \(Timestamp.longDay(out.yearEnd) ?? out.yearEnd), and this file's prior year ended \(Timestamp.longDay(expected) ?? expected). Check that it is the right return.")
        }
        let returnTotal = out.rows.map(\.perReturn).sum()
        if !out.rows.isEmpty, abs(returnTotal.cents) > rounding.cents * 2 {
            out.warnings.append("The Schedule L amounts Claude read don't balance: assets differ from liabilities and capital by \(Money(cents: abs(returnTotal.cents)).grouped). Check the figures against the return before relying on them.")
        }
        if out.rows.allSatisfy({ $0.perBooks != nil }) && !out.rows.isEmpty {
            let booksTotal = out.rows.compactMap(\.perBooks).sum()
            if abs(booksTotal.cents) > rounding.cents * 2 {
                out.warnings.append("The books' side doesn't balance: it is off by \(Money(cents: abs(booksTotal.cents)).grouped). An account may be missing from the rows.")
            }
        }
        return out
    }

    /// When the books' side is the prior-year balances the file itself holds, the figures are
    /// taken from the file, not from the reply: each row is the sum of its accounts, the row
    /// that last year's income closes to takes that income, and balance sheet accounts Claude
    /// put on no row get a row of their own, so nothing is lost.
    static func useFileBalances(_ out: inout Result, _ e: Engagement, entity: String?) {
        guard out.booksSource == .workpaperFile, let year = priorYear(in: e, entity: entity) else { return }
        let ledger = Ledger(e)
        var corrected = 0
        for i in out.rows.indices {
            var sum = out.rows[i].accounts.map { fileBeginning(ledger, year: year, entity: entity, account: $0) }.sum()
            if out.rows[i].closesPriorIncome { sum -= filePriorIncome(ledger, year: year, entity: entity) }
            if let said = out.rows[i].perBooks, abs(said.cents - sum.cents) > rounding.cents { corrected += 1 }
            out.rows[i].perBooks = sum
        }
        if corrected > 0 {
            out.warnings.append("On \(corrected) line\(corrected == 1 ? "" : "s") Claude's figure for the books differed from this file's balances for the accounts it listed. The file's figures are shown.")
        }
        if !out.rows.contains(where: \.closesPriorIncome), !filePriorIncome(ledger, year: year, entity: entity).isZero {
            out.warnings.append("Claude didn't say which capital line last year's net income closes to, so the books' capital leaves it out.")
        }
        let placed = Set(out.rows.flatMap(\.accounts))
        for section in [Section.assets, .liabilities, .capital] {
            let type: AccountType = section == .assets ? .asset : section == .liabilities ? .liability : .equity
            let left = e.sortedAccounts.filter { $0.type == type && !placed.contains($0.id) && !fileBeginning(ledger, year: year, entity: entity, account: $0.id).isZero }
            guard !left.isEmpty else { continue }
            out.rows.append(Row(id: "unplaced-\(section.rawValue)", line: "", label: "\(section.label) not placed on a line",
                                section: section, perReturn: .zero,
                                perBooks: left.map { fileBeginning(ledger, year: year, entity: entity, account: $0.id) }.sum(),
                                accounts: left.map(\.id), closesPriorIncome: false,
                                comment: "Claude put \(left.count == 1 ? "this account" : "these accounts") on no Schedule L line."))
        }
    }

    // MARK: The arithmetic a reviewer sees

    /// What the chosen entries do to a row: the sum of their lines on the row's accounts.
    public static func effect(of entries: [Proposed], on row: Row) -> Money {
        let accounts = Set(row.accounts)
        return entries.flatMap(\.lines).filter { accounts.contains($0.account) }.map(\.amount).sum()
    }

    /// What is left on a row once the chosen entries are posted. Nil when the books' side isn't known.
    public static func remaining(_ row: Row, after entries: [Proposed]) -> Money? {
        row.difference.map { $0 - effect(of: entries, on: row) }
    }

    public static func ties(_ amount: Money?) -> Bool { amount.map { abs($0.cents) <= rounding.cents } ?? false }

    /// The capital rows together: what the return shows, the books, and what is left.
    public static func capital(_ result: Result, after entries: [Proposed]) -> (perReturn: Money, perBooks: Money?, remaining: Money?) {
        let rows = result.rows.filter { $0.section == .capital }
        let known = !rows.isEmpty && rows.allSatisfy { $0.perBooks != nil }
        let books = known ? rows.compactMap(\.perBooks).sum() : nil
        return (rows.map(\.perReturn).sum(), books, known ? rows.compactMap { remaining($0, after: entries) }.sum() : nil)
    }

    /// The comparison as a report: Schedule L line by line, in the sign each section is read in
    /// (liabilities and capital as positive figures), with what the chosen entries explain and
    /// what is still unexplained.
    public static func table(_ result: Result, accepted: [Proposed], for e: Engagement) -> ReportTable {
        var t = ReportTable(title: "Prior-Year Return Tie-Out", subtitle: e.name, sheetName: "Return Tie-Out", columns: [
            .text("Line", 54), .text("Schedule L", 250), .money("Per return"), .money("Per books"), .money("Difference"),
            .money("Proposed entries"), .money("Unexplained"), .text("Accounts", 240), .text("Comment", 460),
        ])
        t.frozenColumns = 2
        var heading: [String] = []
        if !result.form.isEmpty || !result.taxpayer.isEmpty {
            heading.append("Return: " + [result.form.isEmpty ? "" : "Form \(result.form)", result.taxpayer, Timestamp.longDay(result.yearEnd).map { "year ended \($0)" } ?? ""].filter { !$0.isEmpty }.joined(separator: ", "))
        }
        heading.append("Books: \(result.booksSource.label)")
        t.heading = heading
        func cell(_ m: Money?, _ flip: Bool) -> ReportCell { m.map { .money(flip ? -$0 : $0) } ?? .empty }
        func block(_ title: String, _ sections: [Section], flip: Bool) {
            let rows = result.rows.filter { sections.contains($0.section) }
            guard !rows.isEmpty else { return }
            var head = ReportRow(id: "head-\(title)", cells: [.empty, .text(title)])
            head.style = .section
            t.rows.append(head)
            for r in rows {
                let left = remaining(r, after: accepted)
                let names = r.accounts.map { e.account($0)?.display ?? $0 }.joined(separator: "; ")
                var comment = r.comment
                if ties(left) && !ties(r.difference) && comment.isEmpty { comment = "Tied by the proposed entries." }
                t.rows.append(ReportRow(id: r.id, cells: [
                    .text(r.line), .text(r.label), .money(flip ? -r.perReturn : r.perReturn), cell(r.perBooks, flip), cell(r.difference, flip),
                    r.perBooks == nil ? .empty : cell(effect(of: accepted, on: r), flip), cell(left, flip), .text(names), .text(comment),
                ]))
            }
            let known = rows.allSatisfy { $0.perBooks != nil }
            var total = ReportRow(id: "total-\(title)", cells: [
                .empty, .text("Total \(title.lowercased())"), .money(flip ? -rows.map(\.perReturn).sum() : rows.map(\.perReturn).sum()),
                known ? cell(rows.compactMap(\.perBooks).sum(), flip) : .empty,
                known ? cell(rows.compactMap(\.difference).sum(), flip) : .empty,
                known ? cell(rows.map { effect(of: accepted, on: $0) }.sum(), flip) : .empty,
                known ? cell(rows.compactMap { remaining($0, after: accepted) }.sum(), flip) : .empty, .empty, .empty,
            ])
            total.style = .subtotal
            t.rows.append(total)
        }
        block("Assets", [.assets], flip: false)
        block("Liabilities and capital", [.liabilities, .capital], flip: true)
        return t
    }

    /// The proposed entries as a report, for the Excel file.
    public static func entriesTable(_ result: Result, accepted: Set<String>, for e: Engagement) -> ReportTable {
        var t = ReportTable(title: "Proposed Entries", subtitle: e.name, sheetName: "Proposed Entries", columns: [
            .text("Entry", 60), .text("Account", 280), .money("Debit"), .money("Credit"), .text("Trial balance", 160),
            .text("Confidence", 80), .text("Chosen", 60), .text("Why", 480),
        ])
        t.frozenColumns = 2
        for (n, p) in result.entries.enumerated() {
            var head = ReportRow(id: "\(p.id)-head", cells: [.text("\(n + 1)"), .text(p.description), .empty, .empty, .text(e.entity(p.entity)?.name ?? ""),
                                                             .text(p.confidence.capitalized), .text(accepted.contains(p.id) ? "Yes" : "No"), .text(p.reason + (p.problems.isEmpty ? "" : " Can't be posted: " + p.problems.joined(separator: " ")))])
            head.style = .heading
            t.rows.append(head)
            for (i, l) in p.lines.enumerated() {
                t.rows.append(ReportRow(id: "\(p.id)-\(i)", cells: [
                    .empty, .text(e.account(l.account)?.display ?? l.account), l.amount.cents > 0 ? .money(l.amount) : .empty,
                    l.amount.cents < 0 ? .money(-l.amount) : .empty, .empty, .empty, .empty, .text(l.memo),
                ]))
            }
        }
        return t
    }

    /// The tie-out as a note: a Markdown table of the lines that differ, the entries, and the summary.
    public static func noteText(_ result: Result, accepted: [Proposed], posted: [String] = [], for e: Engagement) -> String {
        func show(_ m: Money?, _ section: Section) -> String { m.map { (section == .assets ? $0 : -$0).formatted } ?? "—" }
        var out = "## Prior-year return tie-out\n\n"
        let what = [result.form.isEmpty ? "" : "Form \(result.form)", result.taxpayer, Timestamp.longDay(result.yearEnd).map { "year ended \($0)" } ?? ""].filter { !$0.isEmpty }.joined(separator: ", ")
        if !what.isEmpty { out += "**Return:** \(what)  \n" }
        out += "**Books:** \(result.booksSource.label)\n\n"
        if !result.summary.isEmpty { out += result.summary + "\n\n" }
        let cap = capital(result, after: accepted)
        out += "**Capital per return:** \((-cap.perReturn).formatted)"
        if let books = cap.perBooks { out += " · **per books:** \((-books).formatted)" }
        if let left = cap.remaining { out += " · **unexplained:** \((-left).formatted)" }
        out += "\n\n"
        let open = result.rows.filter { !ties(remaining($0, after: accepted)) }
        if open.isEmpty {
            out += "Every Schedule L line ties to the books.\n"
        } else {
            out += "| Line | Schedule L | Per return | Per books | Unexplained | Comment |\n|---|---|---|---|---|---|\n"
            for r in open {
                let cells = [r.line, r.label, show(r.perReturn, r.section), show(r.perBooks, r.section), show(remaining(r, after: accepted), r.section), r.comment]
                out += "| " + cells.map { $0.replacingOccurrences(of: "|", with: "/").replacingOccurrences(of: "\n", with: " ") }.joined(separator: " | ") + " |\n"
            }
        }
        if !posted.isEmpty { out += "\nPosted: \(posted.joined(separator: ", ")).\n" }
        return out
    }

    /// Posts the chosen entries as adjusting entries dated the year end, numbered after the
    /// entries the file already has. `reference` is linked to each one (the return, when it is
    /// in the binder). Returns the numbers they were given.
    @discardableResult
    public static func post(_ entries: [Proposed], to e: inout Engagement, reference: FileReference? = nil) throws -> [String] {
        var numbers: [String] = []
        for p in entries where p.canPost {
            let number = e.nextEntryNumber(for: .adjusting)
            let entry = JournalEntry(number: number, type: .adjusting, date: e.periodEnd, description: p.description,
                                     lines: p.lines, references: reference.map { [$0] } ?? [])
            try e.post(entry)
            numbers.append(number)
        }
        return numbers
    }
}
