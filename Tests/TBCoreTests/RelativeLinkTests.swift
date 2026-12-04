import XCTest
@testable import TBCore

/// Workpaper links are kept as paths from the trial balance file's folder, so a client's folder can
/// be zipped, moved to another Mac and unzipped, and every link, sign-off and note still finds its file.
final class RelativeLinkTests: XCTestCase {
    var top: URL!

    override func setUpWithError() throws {
        top = FileManager.default.temporaryDirectory.appendingPathComponent("tbtool-relative-\(UUID().uuidString)").standardizedFileURL
        try FileManager.default.createDirectory(at: top, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: top)
    }

    private func make(_ url: URL, _ text: String = "x") throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    func testPathsFromTheBindersFolder() {
        let folder = URL(fileURLWithPath: "/Users/jordan/Clients/[SS1] Summit Storage, LLC/2026")
        func path(_ file: String) -> String? { RelativePath.of(URL(fileURLWithPath: file), from: folder) }
        // In the binder: from its folder, as always.
        XCTAssertEqual(path("/Users/jordan/Clients/[SS1] Summit Storage, LLC/2026/2000 Client Financials/2000.01 TB.xlsx"), "2000 Client Financials/2000.01 TB.xlsx")
        // Beside it: last year's binder, the client's folder, another client.
        XCTAssertEqual(path("/Users/jordan/Clients/[SS1] Summit Storage, LLC/2025/5000 Permanent Files/Return.pdf"), "../2025/5000 Permanent Files/Return.pdf")
        XCTAssertEqual(path("/Users/jordan/Clients/[SS1] Summit Storage, LLC/Engagement letter.pdf"), "../Engagement letter.pdf")
        XCTAssertEqual(path("/Users/jordan/Downloads/Bank.pdf"), "../../../Downloads/Bank.pdf")
        // Nothing in common but the root: another disk, another user. Kept in full.
        XCTAssertNil(path("/Volumes/Archive/Return.pdf"))
        XCTAssertNil(path("/Users/Shared/Return.pdf"))
        // Which paths leave the binder.
        XCTAssertFalse(RelativePath.isOutside("2000 Client Financials/2000.01 TB.xlsx"))
        XCTAssertFalse(RelativePath.isOutside("..Notes.pdf"))
        XCTAssertTrue(RelativePath.isOutside("../2025/Return.pdf"))
        XCTAssertTrue(RelativePath.isOutside("/Volumes/Archive/Return.pdf"))
        XCTAssertTrue(RelativePath.isOutside("~/Downloads/Bank.pdf"))
    }

    func testAReferenceBesideTheBinderIsKeptRelativeAndFoundAgain() throws {
        let client = top.appendingPathComponent("Clients/[SS1] Summit Storage, LLC")
        let binder = client.appendingPathComponent("2026")
        let lastYear = client.appendingPathComponent("2025/5000 Permanent Files/5010.01 2025 Form 1065.pdf")
        try make(lastYear)
        let ref = FileReference(file: lastYear, engagementFolder: binder)
        XCTAssertEqual(ref.path, "../2025/5000 Permanent Files/5010.01 2025 Form 1065.pdf")
        XCTAssertFalse(ref.isInBinder)
        XCTAssertFalse(ref.isFullPath)
        XCTAssertEqual(ref.url(engagementFolder: binder).path, lastYear.path)
        XCTAssertTrue(FileManager.default.fileExists(atPath: ref.url(engagementFolder: binder).path))
    }

    /// The whole client folder zipped on one Mac and unzipped on another, under a different user:
    /// every link, sign-off and note on a file still finds its file, including a link an older
    /// version kept as a full path.
    func testAClientFolderZippedAndUnzippedElsewhereKeepsEveryLink() throws {
        let first = top.appendingPathComponent("Users/jordan/Clients")
        let client = first.appendingPathComponent("[SS1] Summit Storage, LLC")
        let binder = client.appendingPathComponent("2026")
        let json = binder.appendingPathComponent("Summit Storage 2026 Trial Balance.json")
        let tb = binder.appendingPathComponent("2000 Client Financials/2000.01 Ashford TB.xlsx")
        let schedule = binder.appendingPathComponent("3000 Standard Workpapers/3000.02 Depreciation schedule.xlsx")
        let lastReturn = client.appendingPathComponent("2025/5000 Permanent Files/5010.01 2025 Form 1065.pdf")
        for file in [tb, schedule, lastReturn] { try make(file) }

        var e = Engagement(name: "Summit Storage", periodEnd: "2026-12-31")
        var je = JournalEntry(number: "AJE-1", type: .adjusting, date: "2026-12-31", description: "Depreciation")
        je.references = [
            FileReference(file: schedule, engagementFolder: binder),
            FileReference(file: lastReturn, engagementFolder: binder),
            // As versions before 2.1 could write it: the full path on the first Mac.
            FileReference(path: tb.path, note: "Client's trial balance"),
        ]
        e.journalEntries = [je]
        e.signOffs = [SignOff(path: "3000 Standard Workpapers/3000.02 Depreciation schedule.xlsx", level: .prepared,
                              actor: Actor(name: "Jordan Avery", account: "jordan", computer: "Jordan's Mac", device: "test"))]
        try Store.save(e, to: json)
        XCTAssertEqual(je.references.map(\.path), ["3000 Standard Workpapers/3000.02 Depreciation schedule.xlsx",
                                                   "../2025/5000 Permanent Files/5010.01 2025 Form 1065.pdf", tb.path])

        // Zip the client's folder, unzip it on "another Mac" (another user's folder), and remove the original.
        let zip = top.appendingPathComponent("client.zip")
        try ditto(["-c", "-k", "--keepParent", client.path, zip.path])
        let second = top.appendingPathComponent("Users/riley/Documents/Tax 2026")
        try FileManager.default.createDirectory(at: second, withIntermediateDirectories: true)
        try ditto(["-x", "-k", zip.path, second.path])
        try FileManager.default.removeItem(at: first)

        let moved = second.appendingPathComponent("[SS1] Summit Storage, LLC/2026")
        let opened = try Store.load(moved.appendingPathComponent(json.lastPathComponent))
        // The full path from the first Mac was found by where it sits in the client's folder.
        XCTAssertEqual(opened.journalEntries[0].references.map(\.path), ["3000 Standard Workpapers/3000.02 Depreciation schedule.xlsx",
                                                                         "../2025/5000 Permanent Files/5010.01 2025 Form 1065.pdf",
                                                                         "2000 Client Financials/2000.01 Ashford TB.xlsx"])
        XCTAssertEqual(opened.journalEntries[0].references[2].note, "Client's trial balance")
        XCTAssertEqual(opened.brokenLinks(folder: moved), [])
        // The binder reads the same from its new place, and the sign-off is still on its file.
        let tree = BinderScanner.scan(moved)
        XCTAssertNotNil(tree.item(opened.signOffs[0].path))
        XCTAssertNotNil(tree.item("2000 Client Financials/2000.01 Ashford TB.xlsx"))
    }

    func testAFullPathThatCantBeFoundIsLeftForFixLinks() throws {
        let binder = top.appendingPathComponent("Clients/[SS1] Summit Storage, LLC/2026")
        try FileManager.default.createDirectory(at: binder, withIntermediateDirectories: true)
        var e = Engagement(name: "Summit Storage", periodEnd: "2026-12-31")
        var je = JournalEntry(number: "AJE-1", type: .adjusting, date: "2026-12-31", description: "Accrual")
        je.references = [FileReference(path: "/Users/someone/Clients/[SS1] Summit Storage, LLC/2026/Gone.xlsx")]
        e.journalEntries = [je]
        XCTAssertEqual(e.makeReferencesRelative(folder: binder), 0)
        XCTAssertEqual(e.journalEntries[0].references[0].path, "/Users/someone/Clients/[SS1] Summit Storage, LLC/2026/Gone.xlsx")
        XCTAssertEqual(e.brokenLinks(folder: binder).count, 1)

        // A full path from another Mac to a file that is here, beside the binder, is found again.
        try make(binder.deletingLastPathComponent().appendingPathComponent("2025/Workpapers/Fixed assets.xlsx"))
        je.references = [FileReference(path: "/Users/someone/Clients/[SS1] Summit Storage, LLC/2025/Workpapers/Fixed assets.xlsx", sheet: "Additions")]
        e.journalEntries = [je]
        XCTAssertEqual(e.makeReferencesRelative(folder: binder), 1)
        XCTAssertEqual(e.journalEntries[0].references[0].path, "../2025/Workpapers/Fixed assets.xlsx")
        XCTAssertEqual(e.journalEntries[0].references[0].sheet, "Additions")
    }

    /// Links carried by a roll forward keep opening their files from next year's folder.
    func testLinksCarriedByARollForwardStillOpen() throws {
        let client = top.appendingPathComponent("Clients/[SS1] Summit Storage, LLC")
        let binder = client.appendingPathComponent("2026")
        let schedule = binder.appendingPathComponent("3000 Standard Workpapers/3000.02 Depreciation schedule.xlsx")
        let leftBehind = binder.appendingPathComponent("4000 Support/4000.01 Bank statement.pdf")
        let lastReturn = client.appendingPathComponent("2025/5000 Permanent Files/5010.01 2025 Form 1065.pdf")
        for file in [schedule, leftBehind, lastReturn] { try make(file) }
        var e = Engagement(name: "Summit Storage", periodEnd: "2026-12-31")
        var je = JournalEntry(number: "AJE-1", type: .adjusting, date: "2026-12-31", description: "Depreciation")
        je.rollForward = .withoutAmounts
        je.references = [schedule, leftBehind, lastReturn].map { FileReference(file: $0, engagementFolder: binder) }
        e.journalEntries = [je]
        var o = RollForwardOptions()
        o.keepLinks = true

        // Next year beside this one, with the schedule copied into it and the bank statement left behind.
        let next = client.appendingPathComponent("2027")
        try make(next.appendingPathComponent("3000 Standard Workpapers/3000.02 Depreciation schedule.xlsx"))
        var rolled = try e.rolledForward(o)
        XCTAssertEqual(rolled.carryReferences(from: binder, to: next), 1)
        XCTAssertEqual(rolled.journalEntries[0].references.map(\.path), [
            "3000 Standard Workpapers/3000.02 Depreciation schedule.xlsx",
            "../2026/4000 Support/4000.01 Bank statement.pdf",
            "../2025/5000 Permanent Files/5010.01 2025 Form 1065.pdf",
        ])
        XCTAssertEqual(rolled.brokenLinks(folder: next), [])

        // Next year somewhere else entirely: every link is written from there.
        let elsewhere = top.appendingPathComponent("Archive/Summit 2027")
        try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        rolled = try e.rolledForward(o)
        XCTAssertEqual(rolled.carryReferences(from: binder, to: elsewhere), 3)
        XCTAssertEqual(rolled.brokenLinks(folder: elsewhere), [])
        XCTAssertTrue(rolled.journalEntries[0].references.allSatisfy { $0.path.hasPrefix("../../Clients/[SS1] Summit Storage, LLC/") },
                      "\(rolled.journalEntries[0].references.map(\.path))")
    }

    private func ditto(_ arguments: [String]) throws {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        task.arguments = arguments
        try task.run()
        task.waitUntilExit()
        XCTAssertEqual(task.terminationStatus, 0, arguments.joined(separator: " "))
    }
}
