import CoreGraphics
import CoreText
import XCTest
import TBCore
@testable import TBMCP

/// A server working in a temporary client folder, with made-up Summit Storage data. Nothing a
/// test does reaches the real Trash, the app's settings, or anything outside the temp folder,
/// and the person the server acts for is made up too.
class ServerTestCase: XCTestCase {
    static let fixtures = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("TBCoreTests/Fixtures")
    static let actor = Actor(name: "Claude (MCP) for Jordan Avery", account: "javery", computer: "Test Mac", device: "TEST-DEVICE")

    let fm = FileManager.default
    var root: URL!
    /// The client's folder, with a folder per year inside it.
    var client: URL!
    /// The 2026 binder.
    var binder: URL!
    var trashFolder: URL!
    var server: MCPServer!
    /// The trial balance file, once `createFile` has made it.
    var file: URL!

    override func setUpWithError() throws {
        root = fm.temporaryDirectory.appendingPathComponent("tbmcp-tests-\(UUID().uuidString)").standardizedFileURL
        client = root.appendingPathComponent("[SS1] Summit Storage, LLC", isDirectory: true)
        binder = client.appendingPathComponent("2026", isDirectory: true)
        trashFolder = root.appendingPathComponent("Trash", isDirectory: true)
        try fm.createDirectory(at: client, withIntermediateDirectories: true)
        server = MCPServer(options: options())
    }

    override func tearDownWithError() throws {
        // The temp folder is the test's own.
        try? fm.removeItem(at: root)
    }

    func options() -> MCPServer.Options {
        var o = MCPServer.Options(actor: ServerTestCase.actor)
        o.roots = [root]
        o.trashFolder = trashFolder
        o.importProfiles = { [] }
        o.binderLayouts = { BinderLayouts() }
        o.groupingLists = { [GroupingList.standard] }
        return o
    }

    // MARK: Calling tools

    /// Calls a tool that should succeed, and returns its text.
    @discardableResult
    func call(_ name: String, _ arguments: [String: Any] = [:], file: StaticString = #filePath, line: UInt = #line) throws -> String {
        let result = try server.callTool(name, arguments)
        XCTAssertFalse(result.isError, "\(name) failed: \(result.text)", file: file, line: line)
        return result.text
    }

    /// Calls a tool that should refuse, and returns what it said.
    @discardableResult
    func refused(_ name: String, _ arguments: [String: Any] = [:], file: StaticString = #filePath, line: UInt = #line) throws -> String {
        let result = try server.callTool(name, arguments)
        XCTAssertTrue(result.isError, "\(name) should have refused but said: \(result.text)", file: file, line: line)
        return result.text
    }

    /// Calls a tool on the test's trial balance file.
    @discardableResult
    func on(_ name: String, _ arguments: [String: Any] = [:], file: StaticString = #filePath, line: UInt = #line) throws -> String {
        try call(name, arguments.merging(["file": self.file.path]) { a, _ in a }, file: file, line: line)
    }

    @discardableResult
    func onRefused(_ name: String, _ arguments: [String: Any] = [:], file: StaticString = #filePath, line: UInt = #line) throws -> String {
        try refused(name, arguments.merging(["file": self.file.path]) { a, _ in a }, file: file, line: line)
    }

    // MARK: Protocol

    /// Sends one JSON-RPC message and returns the answer as a dictionary (nil for no answer).
    func send(_ message: [String: Any]) throws -> [String: Any]? {
        let data = try JSONSerialization.data(withJSONObject: message)
        guard let line = server.handle(line: String(data: data, encoding: .utf8)!) else { return nil }
        XCTAssertFalse(line.contains("\n"), "an answer must be one line")
        return try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any]
    }

    func request(_ method: String, _ params: [String: Any]? = nil, id: Any = 1) throws -> [String: Any] {
        var message: [String: Any] = ["jsonrpc": "2.0", "id": id, "method": method]
        if let params { message["params"] = params }
        return try XCTUnwrap(try send(message), "\(method) got no answer")
    }

    // MARK: Files

    func fixture(_ name: String) -> URL { ServerTestCase.fixtures.appendingPathComponent(name) }

    /// A copy of a fixture outside the binder, as a client would send a file.
    func incoming(_ name: String, as newName: String? = nil) throws -> URL {
        let dir = root.appendingPathComponent("Incoming", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let to = dir.appendingPathComponent(newName ?? name)
        if !fm.fileExists(atPath: to.path) { try fm.copyItem(at: fixture(name), to: to) }
        return to
    }

    /// A small file of text outside the binder.
    func note(_ name: String, _ text: String = "A workpaper.\n") throws -> URL {
        let dir = root.appendingPathComponent("Incoming", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let to = dir.appendingPathComponent(name)
        try Data(text.utf8).write(to: to)
        return to
    }

    func exists(_ relative: String) -> Bool { fm.fileExists(atPath: binder.appendingPathComponent(relative).path) }

    var engagement: Engagement {
        get throws { try Store.load(file) }
    }

    // MARK: A file to work on

    /// A new 2026 file for Summit Storage, with the standard binder folders.
    func createFile() throws {
        let text = try call("tb_create_file", [
            "folder": binder.path, "client_name": "Summit Storage, LLC", "period_end": "2026-12-31",
            "entity_type": "Partnership", "client_number": "SS1", "firm": "Example CPAs", "prepared_by": "J. Avery",
        ])
        file = binder.appendingPathComponent("Summit Storage, LLC 2026 Trial Balance.json")
        XCTAssertTrue(text.contains(file.path), text)
    }

    func importFixture(_ name: String, as trialBalance: String) throws {
        try on("tb_import_trial_balance", ["source": try incoming(name).path, "new_trial_balance": trialBalance])
    }

    /// The file with Ashford and the Parent imported and every account grouped.
    func sampleFile() throws {
        try createFile()
        try importFixture("Summit_TB_Ashford_2026-12-31.csv", as: "Ashford")
        try importFixture("Summit_TB_Parent_2026-12-31.csv", as: "Parent")
        try on("tb_import_chart", ["source": try incoming("grouping-map.csv").path])
    }

    /// All five trial balances, grouped.
    func fullFile() throws {
        try createFile()
        for name in ["Ashford", "Brighton", "Clayton", "West_Clayton", "Parent"] {
            try importFixture("Summit_TB_\(name)_2026-12-31.csv", as: name.replacingOccurrences(of: "_", with: " "))
        }
        try on("tb_import_chart", ["source": try incoming("grouping-map.csv").path])
    }

    /// A PDF with one line of text on each page.
    func makePDF(_ url: URL, pages: [String]) throws {
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let context = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &box, nil))
        let font = CTFontCreateWithName("Helvetica" as CFString, 14, nil)
        for text in pages {
            context.beginPDFPage(nil)
            let attributed = NSAttributedString(string: text, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
            context.textPosition = CGPoint(x: 72, y: 700)
            CTLineDraw(CTLineCreateWithAttributedString(attributed), context)
            context.endPDFPage()
        }
        context.closePDF()
    }
}
