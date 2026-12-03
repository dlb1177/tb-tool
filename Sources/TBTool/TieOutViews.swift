import AppKit
import PDFKit
import SwiftUI
import TBCore
import UniformTypeIdentifiers

// Tying the books to last year's tax return with Claude Opus 5.5. The prior-year return (a PDF)
// is required; a general ledger, trial balances that carry beginning balances and other binder
// files are optional. They go to Anthropic's API under the user's own key, with this file's
// accounts and balances, only when Send is pressed. Nothing posts until it has been reviewed.

/// A file chosen for the tie-out, read off the main thread so its size shows before anything is sent.
struct TieOutFile: Identifiable, Equatable {
    var url: URL
    /// Its path in the binder, when it came from there.
    var binderPath: String?
    var isPDF: Bool
    var pages: Int?
    var bytes = 0
    var text: String?
    var tokens: Int?
    var problem: String?

    var id: String { url.path }
    var name: String { url.lastPathComponent }
    var isRead: Bool { problem != nil || tokens != nil }
}

/// One run of the tie-out window: what was chosen, how far it has got, what came back.
final class TieOutRun: ObservableObject {
    enum Stage: Equatable { case choose, working, review }

    @Published var stage = Stage.choose
    @Published var files: [ReturnTieOut.Role: [TieOutFile]] = [:]
    /// The pages of the return to send: "" for all of them, or "1-40", "1-12, 30-45".
    @Published var pageRange = ""
    /// The trial balance the return belongs to; nil for all of them together.
    @Published var scope: String?
    @Published var hasKey = AIKey.isSet
    @Published var progress = ""
    @Published var failure: String?
    @Published var result = ReturnTieOut.Result()
    @Published var accepted = Set<String>()
    @Published var servedBy = AIGrouping.model
    /// The numbers of the entries this run has posted, and whether its note was kept.
    @Published var posted: [String] = []
    @Published var noteKept = false
    private var task: Task<Void, Never>?
    /// The run in the open window, for the pictures in the manual.
    static weak var current: TieOutRun?

    static let sheetKinds: Set<String> = ["xlsx", "xlsm", "csv", "tsv", "txt"]

    init() { TieOutRun.current = self }

    /// The binder files that can be chosen for a role: PDFs only for the return, PDFs and
    /// spreadsheets for the rest.
    static func candidates(_ tree: BinderTree?, for role: ReturnTieOut.Role) -> [BinderItem] {
        guard let tree else { return [] }
        return tree.files.filter { item in
            let ext = (item.name as NSString).pathExtension.lowercased()
            guard !item.name.hasPrefix("~$"), !item.isPlaceholder else { return false }
            return ext == "pdf" || (role != .priorReturn && sheetKinds.contains(ext))
        }
    }

    /// Whether a name looks like what a role wants, to list the likely files first.
    static func looksLike(_ name: String, _ role: ReturnTieOut.Role) -> Bool {
        let n = name.lowercased()
        func any(_ words: [String]) -> Bool { words.contains { n.contains($0) } }
        switch role {
        case .priorReturn: return any(["tax return", "1065", "1120", "return"]) && !any(["k-1", "k1", "extension", "8879", "organizer"])
        case .generalLedger: return any(["general ledger", " gl", "gl ", "ledger"])
        case .priorTrialBalance, .currentTrialBalance: return any(["trial balance", " tb", "tb "])
        case .other: return false
        }
    }

    func chosen(_ role: ReturnTieOut.Role) -> [TieOutFile] { files[role] ?? [] }

    var all: [TieOutFile] { ReturnTieOut.Role.allCases.flatMap { chosen($0) } }

    /// Chooses a file for a role. Every role but "other" holds one file; choosing again replaces it.
    func choose(_ url: URL, as role: ReturnTieOut.Role, binderPath: String? = nil) {
        let isPDF = url.pathExtension.lowercased() == "pdf"
        if role == .priorReturn && !isPDF {
            failure = "The prior-year return has to be a PDF."
            return
        }
        failure = nil
        let file = TieOutFile(url: url, binderPath: binderPath, isPDF: isPDF)
        if role == .other {
            guard !chosen(.other).contains(where: { $0.id == file.id }) else { return }
            files[.other, default: []].append(file)
        } else {
            files[role] = [file]
            if role == .priorReturn { pageRange = "" }
        }
        read(file, role)
    }

    func remove(_ file: TieOutFile, from role: ReturnTieOut.Role) {
        files[role]?.removeAll { $0.id == file.id }
    }

    private func read(_ file: TieOutFile, _ role: ReturnTieOut.Role) {
        let url = file.url, isPDF = file.isPDF
        Task.detached(priority: .userInitiated) {
            var done = file
            if isPDF {
                if let doc = PDFDocument(url: url) {
                    if doc.isLocked || doc.isEncrypted && !doc.allowsCopying {
                        done.problem = "It is password-protected. Save an unprotected copy and choose that."
                    } else if doc.pageCount == 0 {
                        done.problem = "It has no pages."
                    } else {
                        done.pages = doc.pageCount
                        done.bytes = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                        done.tokens = doc.pageCount * ReturnTieOut.tokensPerPage
                    }
                } else {
                    done.problem = "It couldn't be opened as a PDF."
                }
            } else {
                do {
                    let text = AIGrouping.lightweight(AIGrouping.ContextFile(name: url.lastPathComponent, sheets: try SourceReader.read(url: url)))
                    done.text = text
                    done.tokens = AIGrouping.estimatedTokens(text)
                } catch {
                    done.problem = error.localizedDescription
                }
            }
            let finished = done
            await MainActor.run {
                guard let i = self.files[role]?.firstIndex(where: { $0.id == finished.id }) else { return }
                self.files[role]?[i] = finished
            }
        }
    }

    var stillReading: Bool { all.contains { !$0.isRead } }

    /// The pages a range like "1-12, 30" names, in order, or nil when it can't be read.
    static func pages(_ text: String, of count: Int) -> [Int]? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { return Array(1...max(count, 1)) }
        var out: [Int] = []
        for part in trimmed.split(whereSeparator: { $0 == "," || $0 == ";" }) {
            let ends = part.split(whereSeparator: { $0 == "-" || $0 == "–" }).map { Int($0.trimmingCharacters(in: .whitespaces)) }
            guard !ends.isEmpty, ends.count <= 2, let first = ends[0], let last = ends.count == 2 ? ends[1] : first,
                  first >= 1, last >= first, last <= count else { return nil }
            out += Array(first...last)
        }
        var seen = Set<Int>()
        return out.isEmpty ? nil : out.filter { seen.insert($0).inserted }
    }

    /// How many pages of the return go: all of them unless a range is typed.
    var returnPages: Int? {
        guard let file = chosen(.priorReturn).first, let count = file.pages else { return nil }
        return TieOutRun.pages(pageRange, of: count)?.count
    }

    /// About how many tokens the request will carry.
    func estimate(_ e: Engagement) -> Int {
        var total = AIGrouping.estimatedTokens(ReturnTieOut.system + ReturnTieOut.books(for: e, entity: scope))
        for role in ReturnTieOut.Role.allCases {
            for file in chosen(role) {
                if role == .priorReturn, let pages = returnPages {
                    total += pages * ReturnTieOut.tokensPerPage
                } else {
                    total += file.tokens ?? 0
                }
            }
        }
        return total
    }

    /// Reads the chosen files into what the request carries. The return is cut down to the pages asked for.
    private func attachments() throws -> [ReturnTieOut.Attachment] {
        var out: [ReturnTieOut.Attachment] = []
        for role in ReturnTieOut.Role.allCases {
            for file in chosen(role) {
                if let problem = file.problem { throw TBError("\(file.name) can't be sent: \(problem)") }
                if file.isPDF {
                    guard let count = file.pages else { throw TBError("\(file.name) is still being read.") }
                    var data: Data
                    var pages = count
                    if role == .priorReturn, !pageRange.trimmingCharacters(in: .whitespaces).isEmpty {
                        guard let wanted = TieOutRun.pages(pageRange, of: count) else {
                            throw TBError("The pages to send (“\(pageRange)”) aren't pages of the return, which has \(count). Type a range like 1-40, or leave it empty for every page.")
                        }
                        guard let doc = PDFDocument(url: file.url), let cut = TieOutRun.cut(doc, to: wanted) else {
                            throw TBError("Those pages of \(file.name) couldn't be read.")
                        }
                        data = cut
                        pages = wanted.count
                    } else {
                        do { data = try Data(contentsOf: file.url) } catch { throw TBError("\(file.name) couldn't be read: \(error.localizedDescription)") }
                    }
                    out.append(ReturnTieOut.Attachment(role: role, name: file.name, content: .pdf(data, pages: pages)))
                } else {
                    out.append(ReturnTieOut.Attachment(role: role, name: file.name, content: .text(file.text ?? "")))
                }
            }
        }
        return out
    }

    static func cut(_ doc: PDFDocument, to pages: [Int]) -> Data? {
        let out = PDFDocument()
        for n in pages {
            guard let page = doc.page(at: n - 1)?.copy() as? PDFPage else { return nil }
            out.insert(page, at: out.pageCount)
        }
        return out.dataRepresentation()
    }

    func start(_ model: AppModel) {
        guard let e = model.engagement, let key = AIKey.load() else { return }
        let sent: [ReturnTieOut.Attachment]
        do {
            sent = try attachments()
        } catch {
            failure = error.localizedDescription
            return
        }
        let text = ReturnTieOut.system + ReturnTieOut.books(for: e, entity: scope)
        if let problem = ReturnTieOut.problem(with: sent, otherTokens: AIGrouping.estimatedTokens(text)) {
            failure = problem
            return
        }
        let entity = scope
        failure = nil
        result = ReturnTieOut.Result()
        posted = []
        noteKept = false
        stage = .working
        progress = "Sending the return to Claude Opus 5.5…"
        let pages = sent.first { $0.role == .priorReturn }?.pdfPages ?? 0
        let scopeName = entity.flatMap { e.entity($0)?.name } ?? (e.entities.count == 1 ? e.entities[0].name : "all trial balances")
        model.record("Asked Claude to tie the books to the prior-year return", [
            "Sent the accounts and balances of \(scopeName), the journal entries posted this year, and these files to Anthropic (\(AIGrouping.model))",
        ] + sent.map { a in
            "\(a.role.label): \(a.name)" + (a.role == .priorReturn ? " (\(pages) page\(pages == 1 ? "" : "s"))" : "")
        })

        task = Task { @MainActor [weak self] in
            do {
                let body = await Task.detached(priority: .userInitiated) { ReturnTieOut.requestBody(for: e, entity: entity, attachments: sent) }.value
                self?.progress = "Claude is reading the return…"
                let reply = try await AIClient.send(body, key: key) { count in
                    self?.progress = "Writing up the tie-out… \(count.formatted()) characters so far"
                }
                if let error = reply.error { throw TBError(error) }
                switch reply.stopReason {
                case "refusal": throw TBError("Claude declined this request, so there is no tie-out.")
                case "max_tokens": throw TBError("The answer was cut off before it finished. Try again with fewer files.")
                default: break
                }
                let found = try ReturnTieOut.result(from: reply.text, for: e, entity: entity)
                guard !Task.isCancelled else { return }
                self?.finish(found, servedBy: reply.model.isEmpty ? AIGrouping.model : reply.model)
            } catch is CancellationError {
                return
            } catch let error as URLError where error.code == .cancelled {
                return
            } catch {
                guard !Task.isCancelled else { return }
                self?.failure = error.localizedDescription
                self?.stage = .choose
            }
        }
    }

    /// Shows what came back. The entries Claude was sure of start ticked.
    func finish(_ found: ReturnTieOut.Result, servedBy: String = AIGrouping.model) {
        self.servedBy = servedBy
        if found.rows.isEmpty {
            failure = found.problem.isEmpty ? "Claude found no Schedule L to compare. Check that the PDF is the full return." : found.problem
            stage = .choose
            return
        }
        result = found
        accepted = Set(found.entries.filter { $0.canPost && $0.confidence == "high" }.map(\.id))
        stage = .review
    }

    func cancel() {
        task?.cancel()
        task = nil
        stage = .choose
        progress = ""
    }

    var chosenEntries: [ReturnTieOut.Proposed] { result.entries.filter { accepted.contains($0.id) && $0.canPost } }

    /// Posts the ticked entries as one change that ⌘Z takes back.
    func post(_ model: AppModel) -> Bool {
        let chosen = chosenEntries
        guard !chosen.isEmpty else { return false }
        // The return is linked to each entry when it is kept in the binder.
        let reference = chosenFile(.priorReturn).flatMap { file -> FileReference? in
            let r = FileReference(file: file.url, engagementFolder: model.folder)
            return r.path.hasPrefix("/") ? nil : FileReference(path: r.path, note: "Prior-year return")
        }
        var numbers: [String] = []
        let ok = model.mutate("Post Tie-Out Entries", notes: ["Posted \(chosen.count) entr\(chosen.count == 1 ? "y" : "ies") proposed by Claude (\(servedBy)) to tie the books to the prior-year return, after review"]) {
            numbers = try ReturnTieOut.post(chosen, to: &$0, reference: reference)
        }
        guard ok else { return false }
        posted += numbers
        // What has been posted is no longer a proposal.
        let done = Set(chosen.map(\.id))
        accepted.subtract(done)
        result.entries.removeAll { done.contains($0.id) }
        for i in result.rows.indices {
            let row = result.rows[i]
            if let books = row.perBooks { result.rows[i].perBooks = books + ReturnTieOut.effect(of: chosen, on: row) }
        }
        model.status = "Posted \(numbers.joined(separator: ", ")) from the tie-out. ⌘Z undoes it."
        return true
    }

    private func chosenFile(_ role: ReturnTieOut.Role) -> TieOutFile? { chosen(role).first }

    /// Keeps the tie-out as a note on the file, so what was found is still there next week.
    func keepNote(_ model: AppModel) {
        guard let e = model.engagement else { return }
        let text = ReturnTieOut.noteText(result, accepted: chosenEntries, posted: posted, for: e)
        let request = NoteRequest(noteID: nil, target: .general, place: "", label: "Prior-year return tie-out")
        if model.saveNote(request, text: text, rollForward: false) != nil {
            noteKept = true
            model.status = "The tie-out was kept as a note. It is on the Notes screen."
        }
    }

    func tables(_ e: Engagement) -> [ReportTable] {
        [ReturnTieOut.table(result, accepted: chosenEntries, for: e), ReturnTieOut.entriesTable(result, accepted: accepted, for: e)]
    }
}

/// The window: choose the return and what goes with it, wait, then review what came back.
struct TieOutView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.closeWindow) private var closeWindow
    @StateObject var run = TieOutRun()
    @State private var picking: ReturnTieOut.Role?

    var body: some View {
        if let e = model.engagement {
            VStack(spacing: 0) {
                switch run.stage {
                case .choose: choose(e)
                case .working: working
                case .review: review(e)
                }
            }
            .frame(minWidth: 820, minHeight: 560)
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in run.hasKey = AIKey.isSet }
            .onReceive(NotificationCenter.default.publisher(for: AISettings.keyChanged)) { _ in run.hasKey = AIKey.isSet }
            .onAppear {
                if run.scope != nil, e.entity(run.scope ?? "") == nil { run.scope = nil }
            }
        }
    }

    // MARK: Choosing what to send

    private func choose(_ e: Engagement) -> some View {
        let prior = ReturnTieOut.priorYear(in: e, entity: run.scope)
        let year = e.currentYear.map { String($0 - 1) } ?? "prior-year"
        return VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Tie the books to the \(year) return").font(.title3.weight(.semibold))
                Text("Claude Opus 5.5 reads the return's Schedule L and compares its end-of-year balances with what the books open this year with, line by line. Where it can see why capital differs, it proposes the journal entry. What it can't explain is listed with the amount. You review everything before anything posts.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(16)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if e.entities.count > 1 {
                        HStack(spacing: 8) {
                            Text("The return covers").frame(width: 190, alignment: .leading)
                            Picker("The return covers", selection: $run.scope) {
                                Text("All \(e.entities.count) trial balances together").tag(String?.none)
                                Divider()
                                ForEach(e.entities) { ent in Text(ent.name).tag(String?.some(ent.id)) }
                            }
                            .labelsHidden()
                            .frame(maxWidth: 340)
                            Spacer()
                        }
                    }
                    slot(.priorReturn, required: true, hint: "The full return as filed, with Schedule L, M-1 and M-2 and the supporting statements.")
                    if let file = run.chosen(.priorReturn).first, let count = file.pages {
                        HStack(spacing: 8) {
                            Text("Pages to send").frame(width: 190, alignment: .leading).foregroundStyle(.secondary)
                            TextField("All \(count)", text: $run.pageRange)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 140)
                            Text(pagesNote(count)).foregroundStyle(run.returnPages == nil ? .red : .secondary)
                            Spacer()
                        }
                        .font(.system(size: 12))
                    }
                    Divider()
                    Text("Optional: what shows the books' beginning balances").font(.headline)
                    Text(booksNote(e, prior: prior))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    slot(.currentTrialBalance, required: false, hint: "A trial balance from the client's books with a beginning-of-year column for every account.")
                    slot(.priorTrialBalance, required: false, hint: "The client's closing trial balance for \(year).")
                    slot(.generalLedger, required: false, hint: "This year's general ledger. It shows opening balances and anything posted straight to equity.")
                    Divider()
                    slot(.other, required: false, hint: "Anything else from the binder that explains last year's adjustments: the preparer's adjusting entries, a depreciation schedule.")
                }
                .padding(16)
            }
            Divider()
            if let failure = run.failure {
                Label(failure, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 16)
                    .padding(.top, 10)
            }
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    if run.hasKey {
                        Text(sentLine(e)).fixedSize(horizontal: false, vertical: true)
                        Text("This goes to Anthropic's API under your API key, and Anthropic bills that account for it. A tax return holds the taxpayer's ID number and the owners' names: check your firm's policy before sending one.")
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        Label("No Anthropic API key is saved on this Mac yet.", systemImage: "key")
                        Text("Add one under TB Tool ▸ Settings ▸ AI. It is kept in the Keychain.").foregroundStyle(.secondary)
                    }
                }
                .font(.callout)
                Spacer()
                if !run.hasKey { Button("Add API Key…") { model.showAppSettings(tab: "ai") } }
                Button("Cancel") { closeWindow() }
                    .keyboardShortcut(.cancelAction)
                Button("Send to Claude") { run.start(model) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(run.chosen(.priorReturn).isEmpty || !run.hasKey || run.stillReading)
            }
            .padding(12)
        }
    }

    private func pagesNote(_ count: Int) -> String {
        guard let pages = run.returnPages else { return "Type a range like 1-40, or leave it empty for all \(count) pages." }
        if pages == count { return "Every page is sent. To send part of a long return, type a range like 1-40." }
        return "\(pages) of \(count) pages will be sent."
    }

    private func booksNote(_ e: Engagement, prior: Int?) -> String {
        if let prior {
            return "This file already holds \(prior) closing balances, and they are sent. Add the client's own figures below if their books may have opened the year differently: that difference is what the entries correct."
        }
        return "This file has no prior-year balances. Without one of these, only capital can be compared, from this year's equity accounts. With one, every Schedule L line is."
    }

    private func sentLine(_ e: Engagement) -> String {
        let n = run.all.count
        var line = "Sending: " + (n == 0 ? "nothing yet — choose the return" : "\(n) file\(n == 1 ? "" : "s"), the accounts and balances, and this year's journal entries")
        if n > 0 { line += run.stillReading ? " — reading the files…" : " — about \(run.estimate(e).formatted()) tokens" }
        return line + "."
    }

    /// One role's row: what it is, the file chosen for it, and the buttons that choose one.
    private func slot(_ role: ReturnTieOut.Role, required: Bool, hint: String) -> some View {
        let chosen = run.chosen(role)
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(role == .other ? "Other context files" : role.label).fontWeight(.medium)
                    Text(required ? "Required · PDF" : "Optional").font(.caption).foregroundStyle(required && chosen.isEmpty ? Color.orange : .secondary)
                }
                .frame(width: 190, alignment: .leading)
                VStack(alignment: .leading, spacing: 4) {
                    if chosen.isEmpty {
                        Text(hint).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    ForEach(chosen) { file in fileLine(file, role) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Button(role == .other ? "Add…" : (chosen.isEmpty ? "Choose…" : "Change…")) { picking = role }
                    .popover(isPresented: Binding(get: { picking == role }, set: { if !$0 && picking == role { picking = nil } }), arrowEdge: .trailing) {
                        TieOutFilePicker(role: role, run: run) { picking = nil }
                            .environmentObject(model)
                    }
            }
        }
        .font(.system(size: 12.5))
    }

    private func fileLine(_ file: TieOutFile, _ role: ReturnTieOut.Role) -> some View {
        HStack(spacing: 6) {
            Image(systemName: file.isPDF ? "doc.richtext" : "tablecells").foregroundStyle(.secondary)
            Text(file.name).lineLimit(1).truncationMode(.middle)
            if let problem = file.problem {
                Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red).lineLimit(2)
            } else if let tokens = file.tokens {
                Text(file.isPDF ? "\(file.pages ?? 0) page\(file.pages == 1 ? "" : "s") · \(ReturnTieOut.megabytes(file.bytes))" : "about \(tokens.formatted()) tokens")
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            } else {
                ProgressView().controlSize(.small)
            }
            if file.binderPath == nil { Text("not in the binder").foregroundStyle(.tertiary) }
            Button { run.remove(file, from: role) } label: { Image(systemName: "xmark.circle.fill") }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("Don't send this file")
                .accessibilityLabel("Remove \(file.name)")
        }
    }

    // MARK: Waiting

    private var working: some View {
        VStack(spacing: 14) {
            Spacer()
            ProgressView().controlSize(.large)
            Text(run.progress).font(.headline)
            Text("Reading a return takes a few minutes. Nothing in the file changes while you wait.")
                .foregroundStyle(.secondary)
            Button("Stop") { run.cancel() }
                .keyboardShortcut(.cancelAction)
            Spacer()
        }
        .frame(maxWidth: .infinity)
        .padding(24)
    }

    // MARK: Reviewing

    private func review(_ e: Engagement) -> some View {
        let result = run.result
        let chosen = run.chosenEntries
        let capital = ReturnTieOut.capital(result, after: chosen)
        let open = result.rows.filter { !ReturnTieOut.ties(ReturnTieOut.remaining($0, after: chosen)) }.count
        let what = [result.form.isEmpty ? "" : "Form \(result.form)", result.taxpayer, Timestamp.longDay(result.yearEnd).map { "year ended \($0)" } ?? ""].filter { !$0.isEmpty }.joined(separator: ", ")
        return VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline) {
                    Text(what.isEmpty ? "Schedule L against the books" : what).font(.title3.weight(.semibold)).lineLimit(1)
                    Spacer()
                    Button("Start Over") { run.stage = .choose }
                        .help("Go back to choose different files")
                }
                HStack(spacing: 10) {
                    figure("Capital per return", -capital.perReturn)
                    figure("Capital per books", capital.perBooks.map { -$0 })
                    figure(chosen.isEmpty ? "Difference" : "Unexplained after ticked entries", capital.remaining.map { -$0 },
                           good: ReturnTieOut.ties(capital.remaining))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(open == 0 ? "Every line ties" : "\(open) line\(open == 1 ? "" : "s") still differ\(open == 1 ? "s" : "")")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(open == 0 ? Color.green : Color.orange)
                        Text("Books: \(result.booksSource.label).").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                if !result.summary.isEmpty {
                    Text(result.summary).fixedSize(horizontal: false, vertical: true)
                }
                ForEach(([result.problem] + result.warnings).filter { !$0.isEmpty }, id: \.self) { warning in
                    Label(warning, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(16)
            Divider()
            VSplitView {
                GridPanel(table: ReturnTieOut.table(result, accepted: chosen, for: e), key: "tieout")
                    .frame(minHeight: 170, idealHeight: 330)
                entries(e)
                    .frame(minHeight: 120, idealHeight: 230)
            }
            Divider()
            HStack(spacing: 10) {
                Text("By \(run.servedBy). Check the return's figures and every entry as you would a first-year's work.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                Spacer()
                Button("Save as Excel…") { model.export(tables: run.tables(e), name: "Return Tie-Out") }
                Button(run.noteKept ? "Kept as a Note" : "Keep as a Note") { run.keepNote(model) }
                    .disabled(run.noteKept)
                    .help("Saves the lines that differ, with their comments, as a note on this file")
                Button(run.posted.isEmpty ? "Close" : "Done") { closeWindow() }
                    .keyboardShortcut(.cancelAction)
                Button("Post \(chosen.count) Entr\(chosen.count == 1 ? "y" : "ies")") { _ = run.post(model) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(chosen.isEmpty)
            }
            .padding(12)
        }
        .frame(minWidth: 980)
    }

    private func figure(_ title: String, _ amount: Money?, good: Bool? = nil) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(amount?.formatted ?? "—")
                .font(.system(size: 17, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(good == nil ? Color.primary : (good! ? Color.green : Color.orange))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .frame(minWidth: 150, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(0.05)))
    }

    private func entries(_ e: Engagement) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(run.result.entries.isEmpty
                     ? (run.posted.isEmpty ? "No entries proposed" : "Posted: \(run.posted.joined(separator: ", "))")
                     : "Proposed entries").font(.headline)
                if !run.result.entries.isEmpty {
                    Text("Tick the ones to post. They post as adjusting entries dated \(Reports.printedDate(e.periodEnd)). The ones Claude was less sure of start unticked.")
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
                if !run.posted.isEmpty && !run.result.entries.isEmpty {
                    Text("Posted: \(run.posted.joined(separator: ", "))").foregroundStyle(.secondary)
                }
            }
            .font(.system(size: 12))
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            Divider()
            if run.result.entries.isEmpty {
                Text(run.posted.isEmpty
                     ? "Claude saw nothing it could explain with high or medium confidence. The lines that differ are above, each with a comment on what to look at."
                     : "Every proposed entry has been posted. The table above shows the books with them in.")
                    .foregroundStyle(.secondary)
                    .padding(16)
                Spacer(minLength: 0)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(run.result.entries.enumerated()), id: \.element.id) { n, p in
                            entryCard(p, e, shaded: n % 2 == 1)
                            Divider()
                        }
                    }
                }
                .background(Color(nsColor: .textBackgroundColor))
            }
        }
    }

    private func entryCard(_ p: ReturnTieOut.Proposed, _ e: Engagement, shaded: Bool) -> some View {
        let on = run.accepted.contains(p.id) && p.canPost
        return HStack(alignment: .top, spacing: 10) {
            Button {
                if on { run.accepted.remove(p.id) } else if p.canPost { run.accepted.insert(p.id) }
            } label: {
                Image(systemName: on ? "checkmark.square.fill" : "square")
                    .foregroundStyle(on ? Color.accentColor : .secondary)
                    .font(.system(size: 15))
            }
            .buttonStyle(.plain)
            .disabled(!p.canPost)
            .accessibilityLabel(on ? "Ticked" : "Not ticked")
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(p.description).fontWeight(.semibold).fixedSize(horizontal: false, vertical: true)
                    Text(p.confidence.capitalized + " confidence")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(Capsule().fill((p.confidence == "high" ? Color.green : Color.orange).opacity(0.18)))
                        .foregroundStyle(p.confidence == "high" ? Color.green : Color.orange)
                    if e.entities.count > 1, let ent = e.entity(p.entity) { Text(ent.name).foregroundStyle(.secondary) }
                }
                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 2) {
                    ForEach(Array(p.lines.enumerated()), id: \.offset) { _, l in
                        GridRow {
                            Text(e.account(l.account)?.display ?? l.account)
                                .padding(.leading, l.amount.cents < 0 ? 18 : 0)
                                .frame(minWidth: 300, alignment: .leading)
                            Text(l.amount.cents > 0 ? l.amount.grouped : "").monospacedDigit().frame(width: 100, alignment: .trailing)
                            Text(l.amount.cents < 0 ? (-l.amount).grouped : "").monospacedDigit().frame(width: 100, alignment: .trailing)
                            Text(l.memo).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                }
                Text(p.reason).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                ForEach(p.problems, id: \.self) { problem in
                    Label("Can't be posted as it is: \(problem)", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.system(size: 12))
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(shaded ? Color.primary.opacity(0.03) : .clear)
    }
}

/// The list a file is chosen from: the binder's files that suit the role, likely ones first,
/// and a button for a file kept anywhere else.
struct TieOutFilePicker: View {
    @EnvironmentObject private var model: AppModel
    let role: ReturnTieOut.Role
    @ObservedObject var run: TieOutRun
    let done: () -> Void
    @State private var query = ""

    var body: some View {
        let all = TieOutRun.candidates(model.binder, for: role)
        let shown = all.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) || $0.path.localizedCaseInsensitiveContains(query) }
        let likely = shown.filter { TieOutRun.looksLike($0.name, role) }
        let rest = shown.filter { !TieOutRun.looksLike($0.name, role) }
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                SearchBox(prompt: role == .priorReturn ? "Search the binder's PDFs" : "Search the binder's files", text: $query)
                Button("Choose a File on This Mac…") { browse() }
            }
            .padding(10)
            Divider()
            if all.isEmpty {
                Text(model.binder == nil ? "This trial balance isn't in a binder folder. Choose the file from this Mac."
                                         : "The binder has no \(role == .priorReturn ? "PDFs" : "PDFs or spreadsheets"). Choose the file from this Mac.")
                    .foregroundStyle(.secondary)
                    .padding(14)
            } else if let tree = model.binder {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        if !likely.isEmpty {
                            Text("Likely").font(.caption.weight(.semibold)).foregroundStyle(.secondary).padding(.horizontal, 12).padding(.top, 6)
                            ForEach(likely) { row($0, tree) }
                            if !rest.isEmpty {
                                Text("Everything else").font(.caption.weight(.semibold)).foregroundStyle(.secondary).padding(.horizontal, 12).padding(.top, 8)
                            }
                        }
                        ForEach(rest) { row($0, tree) }
                    }
                    .padding(.bottom, 6)
                }
            }
            if role == .other {
                Divider()
                HStack {
                    Text("\(run.chosen(.other).count) chosen").foregroundStyle(.secondary)
                    Spacer()
                    Button("Done", action: done).keyboardShortcut(.defaultAction)
                }
                .padding(10)
            }
        }
        .font(.system(size: 12))
        .frame(width: 520, height: 380)
    }

    private func row(_ item: BinderItem, _ tree: BinderTree) -> some View {
        let url = tree.url(item)
        let on = run.chosen(role).contains { $0.id == url.path }
        return Button {
            if role == .other {
                if let file = run.chosen(.other).first(where: { $0.id == url.path }) { run.remove(file, from: .other) } else { run.choose(url, as: .other, binderPath: item.path) }
            } else {
                run.choose(url, as: role, binderPath: item.path)
                done()
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: on ? "checkmark.circle.fill" : (item.name.lowercased().hasSuffix(".pdf") ? "doc.richtext" : "tablecells"))
                    .foregroundStyle(on ? Color.accentColor : .secondary)
                    .frame(width: 16)
                Text(item.index?.text ?? "—").monospacedDigit().foregroundStyle(.secondary).frame(width: 64, alignment: .leading)
                Text(item.displayTitle).lineLimit(1)
                if !item.parentPath.isEmpty { Text(item.parentPath).foregroundStyle(.tertiary).lineLimit(1).truncationMode(.head) }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func browse() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = role == .other
        panel.canChooseDirectories = false
        panel.directoryURL = model.folder
        var types: [UTType] = [.pdf]
        if role != .priorReturn { types += TieOutRun.sheetKinds.compactMap { UTType(filenameExtension: $0) } }
        panel.allowedContentTypes = types
        panel.message = role == .priorReturn ? "Choose the prior-year tax return (PDF)" : "Choose the \(role.label.lowercased())"
        panel.prompt = "Choose"
        guard panel.runModal() == .OK else { return }
        for url in panel.urls { run.choose(url, as: role, binderPath: model.binderPath(for: url)) }
        done()
    }
}
