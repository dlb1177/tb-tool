import Foundation
import PDFKit
import TBCore

/// The text layer of a PDF, a page at a time. Nothing is recognised from images: a scanned
/// page simply has no text.
enum PDFText {
    struct Result {
        var pageCount: Int
        /// Page number (from 1) and the text on it.
        var pages: [(Int, String)]
        /// Says what was left out, when something was.
        var note: String?
    }

    static func read(_ url: URL, first: Int, last: Int, maxChars: Int) throws -> Result {
        guard let document = PDFDocument(url: url) else {
            throw TBError("\(url.lastPathComponent) can't be read as a PDF.")
        }
        if document.isLocked {
            throw TBError("\(url.lastPathComponent) is protected by a password, so its text can't be read.")
        }
        let count = document.pageCount
        guard count > 0 else { return Result(pageCount: 0, pages: [], note: "The PDF has no pages.") }
        guard first <= count else {
            throw TBError("\(url.lastPathComponent) has \(count) page\(count == 1 ? "" : "s"); there is no page \(first).")
        }
        let end = min(max(last, first), count)
        var pages: [(Int, String)] = []
        var used = 0
        var note: String?
        for number in first...end {
            let text = (document.page(at: number - 1)?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if used + text.count > maxChars {
                let room = maxChars - used
                if room > 200 || pages.isEmpty {
                    pages.append((number, String(text.prefix(max(room, 200)))))
                    note = "Cut partway through page \(number) of \(count) at \(maxChars) characters. Call again with first_page \(number) and a larger max_chars, or a shorter range, for the rest."
                } else {
                    note = "Stopped before page \(number) of \(count) at \(maxChars) characters. Call again with first_page \(number) for more."
                }
                break
            }
            pages.append((number, text))
            used += text.count
        }
        if note == nil, end < count {
            note = "Pages \(first)–\(end) of \(count). Call again with first_page \(end + 1) for more."
        }
        return Result(pageCount: count, pages: pages, note: note)
    }
}
