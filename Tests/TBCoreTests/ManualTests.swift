import XCTest
@testable import TBCore

/// The manual as the app shows it: every link inside it, every picture, and every screen's help
/// topic lead somewhere real.
final class ManualTests: XCTestCase {
    static let docs = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("docs")

    static func manual() throws -> Manual {
        Manual(markdown: try String(contentsOf: docs.appendingPathComponent("MANUAL.md"), encoding: .utf8))
    }

    func testAnchorsAreGitHubs() {
        XCTAssertEqual(Manual.slug("15. Tools: Claude inside TB Tool"), "15-tools-claude-inside-tb-tool")
        XCTAssertEqual(Manual.slug("A trial balance's name and activity number"), "a-trial-balances-name-and-activity-number")
        XCTAssertEqual(Manual.slug("Two views: Folders and All Files"), "two-views-folders-and-all-files")
        XCTAssertEqual(Manual.slug("TB Tool — the manual"), "tb-tool--the-manual")
        XCTAssertEqual(Manual.slug("The `tb_` tools"), "the-tb_-tools")
    }

    func testReadingTheMarkdown() {
        let m = Manual(markdown: """
        ## Lists

        Text that is
        wrapped over two lines.

        - First item, which
          wraps.
        - Second item
          - nested one
          - nested two
        - Third

        1. Step one
           continues here.
        2. Step two

        | Field | What it is |
        | :- | -: |
        | `a\\|b` | **bold** and [link](#lists) |

        > Quoted
        > text.

        ```
        code | not a table
        ```

        ![A picture](images/x.png)

        ## Lists
        """)
        XCTAssertEqual(m.headings.map(\.slug), ["lists", "lists-1"])
        XCTAssertEqual(m.blocks[1], .paragraph("Text that is wrapped over two lines."))
        XCTAssertEqual(m.blocks[2], .list(ordered: false, start: 0, items: [
            [.paragraph("First item, which wraps.")],
            [.paragraph("Second item"), .list(ordered: false, start: 0, items: [[.paragraph("nested one")], [.paragraph("nested two")]])],
            [.paragraph("Third")],
        ]))
        XCTAssertEqual(m.blocks[3], .list(ordered: true, start: 1, items: [[.paragraph("Step one continues here.")], [.paragraph("Step two")]]))
        XCTAssertEqual(m.blocks[4], .table(header: ["Field", "What it is"], alignments: [.leading, .trailing],
                                            rows: [["`a|b`", "**bold** and [link](#lists)"]]))
        XCTAssertEqual(m.blocks[5], .quote([.paragraph("Quoted text.")]))
        XCTAssertEqual(m.blocks[6], .code("code | not a table"))
        XCTAssertEqual(m.blocks[7], .image(alt: "A picture", path: "images/x.png"))
        XCTAssertEqual(m.search("nested wraps").map(\.heading.slug), ["lists"])
        XCTAssertEqual(Manual.plainInline("**Bold**, `code` and [a link](#x) ![pic](y.png)"), "Bold, code and a link ")
    }

    func testEveryLinkPictureAndTopicInTheManualLeadsSomewhere() throws {
        let manual = try Self.manual()
        let slugs = Set(manual.headings.map(\.slug))
        XCTAssertGreaterThan(manual.headings.count, 80)

        // Every link to a section of the manual names a section that is there.
        var targets: [String] = []
        func collect(_ text: String) {
            var rest = Substring(text)
            while let open = rest.range(of: "](") {
                let after = rest[open.upperBound...]
                guard let close = after.firstIndex(of: ")") else { break }
                targets.append(String(after[..<close]))
                rest = after[close...]
            }
        }
        func walk(_ blocks: [Manual.Block]) {
            for block in blocks {
                switch block {
                case .paragraph(let t): collect(t)
                case .list(_, _, let items): items.forEach(walk)
                case .table(let header, _, let rows): (header + rows.flatMap { $0 }).forEach(collect)
                case .quote(let inner): walk(inner)
                case .image(_, let path): targets.append(path)
                default: break
                }
            }
        }
        walk(manual.blocks)
        let anchors = targets.filter { $0.hasPrefix("#") }.map { String($0.dropFirst()) }
        XCTAssertGreaterThan(anchors.count, 20)
        XCTAssertEqual(anchors.filter { !slugs.contains($0) }, [])
        // Every picture is in docs/images.
        let pictures = targets.filter { $0.hasPrefix("images/") }
        XCTAssertGreaterThan(pictures.count, 50)
        XCTAssertEqual(pictures.filter { !FileManager.default.fileExists(atPath: Self.docs.appendingPathComponent($0).path) }, [])
        // Every screen's help topic is a section of the manual.
        XCTAssertEqual(ManualTopic.allCases.map(\.rawValue).filter { !slugs.contains($0) }, [])
        // Wrapped list items read as one line each: no item's text starts in lowercase mid-sentence.
        XCTAssertFalse(manual.blocks.contains { if case .paragraph(let t) = $0 { return t.hasPrefix("- ") }; return false })
    }
}
