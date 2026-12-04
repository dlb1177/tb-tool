import Foundation

/// A workpaper link on a journal entry whose file is no longer where the link says.
public struct BrokenLink: Equatable, Identifiable, Sendable {
    public var entryID: String
    public var entryNumber: String
    public var entryDescription: String
    public var reference: FileReference
    /// Files with the same name found under the trial balance's folder (paths relative to it).
    public var candidates: [String] = []

    public var id: String { entryID + "\u{1F}" + reference.path }
    /// Offered as a one-click fix only when exactly one file by that name was found.
    public var suggestion: String? { candidates.count == 1 ? candidates[0] : nil }
}

extension Engagement {

    /// Every linked file that can't be found on disk. Relative links resolve against `folder`.
    public func brokenLinks(folder: URL?) -> [BrokenLink] {
        var out: [BrokenLink] = []
        var known: [String: Bool] = [:]
        for je in journalEntries {
            for ref in je.references {
                let path = ref.url(engagementFolder: folder).path
                let exists = known[path] ?? FileManager.default.fileExists(atPath: path)
                known[path] = exists
                if !exists {
                    out.append(BrokenLink(entryID: je.id, entryNumber: je.number, entryDescription: je.description, reference: ref))
                }
            }
        }
        return out
    }

    /// Points every link at `oldPath` to `newPath` instead (in all entries). Returns how many changed.
    @discardableResult
    public mutating func relink(_ oldPath: String, to newPath: String) -> Int {
        var n = 0
        for i in journalEntries.indices {
            for j in journalEntries[i].references.indices where journalEntries[i].references[j].path == oldPath {
                // Don't leave the same file (and the same tab and cells of it) linked twice on one entry.
                let mine = journalEntries[i].references[j]
                if journalEntries[i].references.contains(where: { $0.path == newPath && $0.sheet == mine.sheet && $0.cells == mine.cells }) {
                    journalEntries[i].references[j].path = ""
                } else {
                    journalEntries[i].references[j].path = newPath
                }
                n += 1
            }
            journalEntries[i].references.removeAll { $0.path.isEmpty }
        }
        return n
    }

    /// Removes a link from one entry, or from every entry when `entryID` is nil. The file itself is never touched.
    @discardableResult
    public mutating func removeLink(_ path: String, entryID: String? = nil) -> Int {
        var n = 0
        for i in journalEntries.indices where entryID == nil || journalEntries[i].id == entryID {
            let before = journalEntries[i].references.count
            journalEntries[i].references.removeAll { $0.path == path }
            n += before - journalEntries[i].references.count
        }
        return n
    }
}

/// Paths written from the binder's folder (the folder the trial balance file is in), so a client's
/// folder can be moved, zipped and unzipped, or copied to another Mac without its links breaking.
public enum RelativePath {

    /// `file` as a path from `folder`, going up with ".." where it has to: "2000 Client
    /// Financials/2000.01 TB.xlsx", "../2025/5000 Permanent Files/Return.pdf". Nil when the two have
    /// nothing in common but the root of the disk (a file on another disk or in another user's
    /// folder), which no relative path would survive a move anyway.
    public static func of(_ file: URL, from folder: URL) -> String? {
        if let path = relative(file.standardizedFileURL.pathComponents, from: folder.standardizedFileURL.pathComponents) { return path }
        // /tmp and /private/tmp, or a folder reached through a link: compare where they really are.
        return relative(file.resolvingSymlinksInPath().pathComponents, from: folder.resolvingSymlinksInPath().pathComponents)
    }

    private static func relative(_ file: [String], from folder: [String]) -> String? {
        var common = 0
        while common < file.count, common < folder.count, file[common] == folder[common] { common += 1 }
        // "/" plus at least two names in common: /Users/name, /Volumes/Drive.
        guard common >= 3, file.count > common else { return nil }
        return (Array(repeating: "..", count: folder.count - common) + file[common...]).joined(separator: "/")
    }

    /// True for a path that leaves the binder: a full path, one from the home folder, or one that
    /// goes up with "..".
    public static func isOutside(_ path: String) -> Bool {
        path.hasPrefix("/") || path.hasPrefix("~") || path == ".." || path.hasPrefix("../")
    }

    /// A full path written on another Mac, or before the client's folder was moved: the same file,
    /// found where it sits relative to the binder's folder now. Looks for the binder's folder (or
    /// the client's folder, or the one above that) by name in the old path, and takes what came after
    /// it from where that folder is now. Returns the new relative path only if the file is there.
    public static func reanchor(_ oldPath: String, folder: URL) -> String? {
        let parts = URL(fileURLWithPath: (oldPath as NSString).expandingTildeInPath).standardizedFileURL.pathComponents
        var anchor = folder.standardizedFileURL
        for _ in 0..<4 {
            let name = anchor.lastPathComponent
            guard anchor.pathComponents.count > 2 else { break }
            // The deepest place the name appears first: a subfolder with the same name as the year comes before the year itself.
            for i in stride(from: parts.count - 2, through: 1, by: -1) where parts[i] == name {
                let rest = parts[(i + 1)...].joined(separator: "/")
                let candidate = anchor.appendingPathComponent(rest)
                if FileManager.default.fileExists(atPath: candidate.path), let path = of(candidate, from: folder) { return path }
            }
            anchor = anchor.deletingLastPathComponent()
        }
        return nil
    }
}

extension Engagement {

    /// Rewrites journal entry references kept as full paths (by an older version of TB Tool, or a
    /// script) as paths from the binder's folder. A full path that no longer exists, because the
    /// client's folder came from another Mac or was moved, is looked for where it sits relative to
    /// the binder now (see `RelativePath.reanchor`). References that can't be found are left as
    /// they are, for Fix Links. Returns how many changed.
    @discardableResult
    public mutating func makeReferencesRelative(folder: URL) -> Int {
        var changed = 0
        var answers: [String: String?] = [:]
        for i in journalEntries.indices {
            let before = changed
            for j in journalEntries[i].references.indices where journalEntries[i].references[j].isFullPath {
                let old = journalEntries[i].references[j].path
                let answer: String?
                if let known = answers[old] {
                    answer = known
                } else {
                    let url = journalEntries[i].references[j].url(engagementFolder: folder)
                    answer = FileManager.default.fileExists(atPath: url.path) ? RelativePath.of(url, from: folder) : RelativePath.reanchor(old, folder: folder)
                    answers[old] = answer
                }
                guard let path = answer, path != old else { continue }
                journalEntries[i].references[j].path = path
                changed += 1
            }
            // The same file, tab and cells listed twice on one entry (once by each kind of path) becomes one.
            guard changed > before else { continue }
            var seen = Set<String>()
            journalEntries[i].references.removeAll { !seen.insert($0.path + "\u{1F}" + $0.sheet + "\u{1F}" + $0.cells).inserted }
        }
        return changed
    }
}

extension Engagement {
    /// After a roll forward has put next year's file in `newFolder` (with links carried on the
    /// entries): a link whose file is in the new binder (copied there, or followed to its
    /// placeholder) is left pointing at it. Any other link (to a file left behind, or outside the
    /// binder all along) is written again from the new folder to where the file is, so it still
    /// opens it. Returns how many links changed.
    @discardableResult
    public mutating func carryReferences(from oldFolder: URL, to newFolder: URL) -> Int {
        let old = oldFolder.standardizedFileURL, new = newFolder.standardizedFileURL
        guard old.path != new.path else { return 0 }
        var n = 0
        for i in journalEntries.indices {
            for j in journalEntries[i].references.indices {
                let ref = journalEntries[i].references[j]
                guard !ref.isFullPath else { continue }
                if ref.isInBinder, FileManager.default.fileExists(atPath: ref.url(engagementFolder: new).path) { continue }
                let file = ref.url(engagementFolder: old)
                let path = RelativePath.of(file, from: new) ?? file.path
                if path != ref.path {
                    journalEntries[i].references[j].path = path
                    n += 1
                }
            }
        }
        return n
    }
}

public enum LinkFinder {

    /// Where to start looking for a file that has gone missing: the folder the link last pointed
    /// into, or — if that folder is gone too — the nearest folder above it that still exists.
    public static func lastKnownFolder(for reference: FileReference, folder: URL?) -> URL? {
        var dir = reference.url(engagementFolder: folder).standardizedFileURL.deletingLastPathComponent()
        var isDirectory: ObjCBool = false
        while dir.path != "/" {
            if FileManager.default.fileExists(atPath: dir.path, isDirectory: &isDirectory), isDirectory.boolValue { return dir }
            dir = dir.deletingLastPathComponent()
        }
        return folder
    }

    /// File names (lowercased) under a folder mapped to their paths relative to it. Hidden files,
    /// app bundles and the backups folder are skipped; the walk stops after `limit` files.
    public static func index(folder: URL, limit: Int = 50_000) -> [String: [String]] {
        var out: [String: [String]] = [:]
        let base = folder.standardizedFileURL.path
        let prefix = base.hasSuffix("/") ? base : base + "/"
        guard let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isDirectoryKey],
                                                          options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return out }
        var seen = 0
        for case let url as URL in walker {
            let name = url.lastPathComponent
            if name == "TB Backups" || name == ".build" {
                walker.skipDescendants()
                continue
            }
            let path = url.standardizedFileURL.path
            guard path.hasPrefix(prefix) else { continue }
            out[name.lowercased(), default: []].append(String(path.dropFirst(prefix.count)))
            seen += 1
            if seen >= limit { break }
        }
        return out
    }

    /// Fills in where each broken link's file might have gone: same file name, anywhere under the folder.
    public static func withCandidates(_ links: [BrokenLink], folder: URL?) -> [BrokenLink] {
        guard let folder, !links.isEmpty else { return links }
        let names = index(folder: folder)
        return links.map { link in
            var l = link
            l.candidates = (names[link.reference.fileName.lowercased()] ?? []).sorted()
            return l
        }
    }

    /// When one file has been found again, the other broken links that sat in the same old folder
    /// and exist under the same name in the new folder: old path → new path.
    public static func siblings(of oldPath: String, movedTo newPath: String, among links: [BrokenLink], folder: URL?) -> [String: String] {
        let oldDir = (oldPath as NSString).deletingLastPathComponent
        let newDir = (newPath as NSString).deletingLastPathComponent
        guard oldDir != newDir else { return [:] }
        var out: [String: String] = [:]
        for link in links where link.reference.path != oldPath {
            let p = link.reference.path
            guard (p as NSString).deletingLastPathComponent == oldDir else { continue }
            let moved = newDir.isEmpty ? link.reference.fileName : (newDir as NSString).appendingPathComponent(link.reference.fileName)
            if FileManager.default.fileExists(atPath: FileReference(path: moved).url(engagementFolder: folder).path) {
                out[p] = moved
            }
        }
        return out
    }
}
