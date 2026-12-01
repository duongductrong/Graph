import Foundation

/// One line inside a unified-diff hunk.
struct DiffHunkLine: Equatable, Sendable {
    enum Kind: Sendable, Equatable { case context, added, deleted }
    let kind: Kind
    let text: String
    let oldNumber: Int?
    let newNumber: Int?
    var noNewlineAtEnd = false
}

struct DiffHunk: Equatable, Sendable {
    var oldStart: Int
    var oldCount: Int
    var newStart: Int
    var newCount: Int
    var section: String
    var lines: [DiffHunkLine] = []
}

/// One file section of a `git diff` output.
struct UnifiedDiffFile: Equatable, Sendable {
    var oldPath: String?
    var newPath: String?
    var isBinary = false
    var isNew = false
    var isDeleted = false
    var isRename = false
    var hunks: [DiffHunk] = []

    var path: String { newPath ?? oldPath ?? "" }
    var additions: Int { hunks.reduce(0) { $0 + $1.lines.filter { $0.kind == .added }.count } }
    var deletions: Int { hunks.reduce(0) { $0 + $1.lines.filter { $0.kind == .deleted }.count } }
}

/// Parser for git's unified diff format (multiple files, multiple hunks, binary / new / deleted / renamed files).
enum DiffParser {
    static func parse(_ text: String) -> [UnifiedDiffFile] {
        var files: [UnifiedDiffFile] = []
        var current: UnifiedDiffFile?
        var hunk: DiffHunk?
        var oldLeft = 0, newLeft = 0, oldNo = 0, newNo = 0

        func finishHunk() {
            if let h = hunk { current?.hunks.append(h) }
            hunk = nil
        }
        func finishFile() {
            finishHunk()
            if let c = current { files.append(c) }
            current = nil
        }

        var lines = text.components(separatedBy: "\n")
        if lines.last == "" { lines.removeLast() }

        for raw in lines {
            let line = raw.hasSuffix("\r") ? String(raw.dropLast()) : raw
            // Inside a hunk body: consume by counts so "---"/"+++" content lines are not mistaken for headers.
            if hunk != nil, oldLeft > 0 || newLeft > 0 || line.hasPrefix("\\") {
                if line.hasPrefix("\\") {
                    if let last = hunk!.lines.indices.last { hunk!.lines[last].noNewlineAtEnd = true }
                    continue
                }
                let first = line.first
                let body = line.isEmpty ? "" : String(line.dropFirst())
                switch first {
                case "+":
                    hunk!.lines.append(DiffHunkLine(kind: .added, text: body, oldNumber: nil, newNumber: newNo))
                    newNo += 1; newLeft -= 1
                    continue
                case "-":
                    hunk!.lines.append(DiffHunkLine(kind: .deleted, text: body, oldNumber: oldNo, newNumber: nil))
                    oldNo += 1; oldLeft -= 1
                    continue
                case " ", nil:
                    hunk!.lines.append(DiffHunkLine(kind: .context, text: body, oldNumber: oldNo, newNumber: newNo))
                    oldNo += 1; newNo += 1; oldLeft -= 1; newLeft -= 1
                    continue
                default:
                    break // malformed: fall through to header handling
                }
            }

            if line.hasPrefix("diff --git ") || line.hasPrefix("diff --cc ") || line.hasPrefix("diff --combined ") {
                finishFile()
                var f = UnifiedDiffFile()
                let rest = String(line.drop(while: { $0 != " " }).dropFirst().drop(while: { $0 != " " }).dropFirst())
                if let r = rest.range(of: " b/") ?? rest.range(of: " \"b/") {
                    f.oldPath = stripPrefix(String(rest[..<r.lowerBound]))
                    f.newPath = stripPrefix(String(rest[r.lowerBound...].dropFirst()))
                }
                current = f
            } else if line.hasPrefix("@@") {
                if current == nil { current = UnifiedDiffFile() }
                finishHunk()
                if let h = parseHunkHeader(line) {
                    hunk = h
                    oldLeft = h.oldCount; newLeft = h.newCount
                    oldNo = h.oldStart; newNo = h.newStart
                    // Empty ranges are reported as start 0 (e.g. "-0,0"); numbering starts at 1.
                    if h.oldCount == 0 { oldNo = h.oldStart + 1 }
                    if h.newCount == 0 { newNo = h.newStart + 1 }
                }
            } else if line.hasPrefix("--- ") {
                if current == nil { current = UnifiedDiffFile() }
                let p = String(line.dropFirst(4))
                if p == "/dev/null" { current?.isNew = true; current?.oldPath = nil }
                else { current?.oldPath = stripPrefix(trimTab(p)) }
            } else if line.hasPrefix("+++ ") {
                if current == nil { current = UnifiedDiffFile() }
                let p = String(line.dropFirst(4))
                if p == "/dev/null" { current?.isDeleted = true; current?.newPath = nil }
                else { current?.newPath = stripPrefix(trimTab(p)) }
            } else if line.hasPrefix("new file mode") {
                current?.isNew = true
            } else if line.hasPrefix("deleted file mode") {
                current?.isDeleted = true
            } else if line.hasPrefix("rename from ") {
                current?.isRename = true
                current?.oldPath = unquote(String(line.dropFirst("rename from ".count)))
            } else if line.hasPrefix("rename to ") {
                current?.isRename = true
                current?.newPath = unquote(String(line.dropFirst("rename to ".count)))
            } else if line.hasPrefix("Binary files ") || line.hasPrefix("GIT binary patch") {
                if current == nil { current = UnifiedDiffFile() }
                current?.isBinary = true
            }
        }
        finishFile()
        // A new/deleted file has no counterpart path.
        for i in files.indices {
            if files[i].isNew && !files[i].isRename { files[i].oldPath = nil }
            if files[i].isDeleted && !files[i].isRename { files[i].newPath = nil }
        }
        return files
    }

    /// "@@ -1,7 +1,8 @@ fn main()" → hunk with empty lines.
    static func parseHunkHeader(_ line: String) -> DiffHunk? {
        let body = line.dropFirst(2)
        guard let end = body.range(of: "@@") else { return nil }
        let ranges = body[..<end.lowerBound].split(separator: " ")
        let section = body[end.upperBound...].trimmingCharacters(in: .whitespaces)
        guard ranges.count >= 2 else { return nil }
        func parseRange(_ s: Substring) -> (Int, Int)? {
            let p = s.dropFirst().split(separator: ",", omittingEmptySubsequences: false)
            guard let start = Int(p[0]) else { return nil }
            return (start, p.count > 1 ? Int(p[1]) ?? 1 : 1)
        }
        guard let o = parseRange(ranges[0]), let n = parseRange(ranges[ranges.count - 1]) else { return nil }
        return DiffHunk(oldStart: o.0, oldCount: o.1, newStart: n.0, newCount: n.1, section: section)
    }

    /// Converts a file diff (ideally produced with a huge -U so it contains the whole file) into
    /// old/new line arrays plus an edit script.
    static func editScript(from file: UnifiedDiffFile) -> (old: [String], new: [String], ops: [DiffOp]) {
        var old: [String] = [], new: [String] = [], ops: [DiffOp] = []
        for h in file.hunks {
            for l in h.lines {
                switch l.kind {
                case .context:
                    ops.append(.equal(old.count, new.count)); old.append(l.text); new.append(l.text)
                case .deleted:
                    ops.append(.delete(old.count)); old.append(l.text)
                case .added:
                    ops.append(.insert(new.count)); new.append(l.text)
                }
            }
        }
        return (old, new, ops)
    }

    private static func trimTab(_ s: String) -> String {
        // git appends a tab after paths containing spaces in ---/+++ lines.
        if let t = s.firstIndex(of: "\t") { return String(s[..<t]) }
        return s
    }
    private static func unquote(_ s: String) -> String {
        if s.hasPrefix("\""), s.hasSuffix("\""), s.count >= 2 { return String(s.dropFirst().dropLast()) }
        return s
    }
    private static func stripPrefix(_ s: String) -> String {
        let u = unquote(s)
        if u.hasPrefix("a/") || u.hasPrefix("b/") { return String(u.dropFirst(2)) }
        return u
    }
}
