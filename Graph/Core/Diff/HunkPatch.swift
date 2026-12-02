import Foundation

/// One hunk of a unified diff, kept as raw lines so it can be re-applied byte for byte.
///
/// Diff text handed to this file is decoded as ISO-8859-1 (a lossless byte <-> character mapping),
/// so patches round-trip files that are not valid UTF-8.
struct RawHunk: Equatable, Sendable, Identifiable {
    let index: Int
    let oldStart: Int
    let oldCount: Int
    let newStart: Int
    let newCount: Int
    let section: String
    /// Body lines including the leading `' '`, `'+'`, `'-'` or `'\'` marker.
    let lines: [String]

    var id: Int { index }
    var additions: Int { lines.reduce(0) { $0 + ($1.first == "+" ? 1 : 0) } }
    var deletions: Int { lines.reduce(0) { $0 + ($1.first == "-" ? 1 : 0) } }

    /// Line number of the first changed line: `old` for a deletion, `new` for an addition (exactly one is set).
    var firstChange: (old: Int?, new: Int?) {
        var o = oldCount == 0 ? oldStart + 1 : oldStart
        var n = newCount == 0 ? newStart + 1 : newStart
        for l in lines {
            switch l.first {
            case "-": return (o, nil)
            case "+": return (nil, n)
            case "\\": continue
            default: o += 1; n += 1
            }
        }
        return (nil, nil)
    }
}

/// The header and hunks of the diff of a single file.
struct FileDiffPatch: Equatable, Sendable {
    /// Lines before the first `@@` (`diff --git`, `index`, mode lines, `---`, `+++`).
    var header: [String] = []
    var hunks: [RawHunk] = []
    var isBinary = false
    /// The file has no index entry, so there are no hunks to stage separately.
    var isUntracked = false
}

enum HunkPatch {
    /// Splits the diff of one file into header + hunks. Anything after the first file is ignored.
    static func split(_ diff: String) -> FileDiffPatch {
        var out = FileDiffPatch()
        var lines = diff.components(separatedBy: "\n")
        if lines.last == "" { lines.removeLast() }

        var current: (header: DiffHunk, body: [String])?
        func finish() {
            guard let c = current else { return }
            out.hunks.append(RawHunk(index: out.hunks.count, oldStart: c.header.oldStart, oldCount: c.header.oldCount,
                                     newStart: c.header.newStart, newCount: c.header.newCount,
                                     section: c.header.section, lines: c.body))
            current = nil
        }

        var seenFile = false
        for line in lines {
            if line.hasPrefix("@@"), let h = DiffParser.parseHunkHeader(line) {
                finish()
                current = (h, [])
            } else if current != nil, let f = line.first, f == " " || f == "+" || f == "-" || f == "\\" {
                current!.body.append(line)
            } else if current != nil, line.isEmpty {
                current!.body.append(" ")      // context line whose single space was stripped
            } else if line.hasPrefix("diff --git ") || line.hasPrefix("diff --cc ") {
                if seenFile { break }
                seenFile = true
                finish()
                out.header.append(line)
            } else {
                finish()
                if line.hasPrefix("Binary files ") || line.hasPrefix("GIT binary patch") { out.isBinary = true }
                if out.hunks.isEmpty { out.header.append(line) }
            }
        }
        finish()
        return out
    }

    /// Builds a minimal patch containing just `hunk`.
    ///
    /// `reverse == false` produces a patch to apply forward to the *old* side (stage a worktree hunk);
    /// `reverse == true` one for `git apply -R` against the *new* side (unstage / discard). The start
    /// line of the side being patched is the real one; the other side is derived so the hunk is
    /// self-consistent even when earlier hunks of the file are left out.
    static func patch(header: [String], hunk: RawHunk, reverse: Bool) -> String {
        var body: [String] = []
        var oc = 0, nc = 0
        for l in hunk.lines {
            switch l.first {
            case "+": nc += 1; body.append(l)
            case "-": oc += 1; body.append(l)
            case "\\": body.append(l)
            case " ": oc += 1; nc += 1; body.append(l)
            default: oc += 1; nc += 1; body.append(" " + l)
            }
        }
        let os: Int, ns: Int
        if reverse {
            ns = hunk.newStart
            os = counterpartStart(of: ns, count: nc, otherCount: oc)
        } else {
            os = hunk.oldStart
            ns = counterpartStart(of: os, count: oc, otherCount: nc)
        }
        var text = header.joined(separator: "\n") + "\n"
        text += "@@ -\(os),\(oc) +\(ns),\(nc) @@" + (hunk.section.isEmpty ? "" : " " + hunk.section) + "\n"
        text += body.joined(separator: "\n") + "\n"
        return text
    }

    /// Start line of the other side of a lone hunk. Empty ranges are addressed as "after line N".
    static func counterpartStart(of start: Int, count: Int, otherCount: Int) -> Int {
        switch (count > 0, otherCount > 0) {
        case (true, false): return max(0, start - 1)
        case (false, true): return start + 1
        default: return start
        }
    }

    /// Finds `target` in a freshly generated diff by content (closest start line wins on duplicates).
    static func locate(_ target: RawHunk, in hunks: [RawHunk]) -> RawHunk? {
        hunks.filter { $0.lines == target.lines }
            .min { abs($0.oldStart - target.oldStart) < abs($1.oldStart - target.oldStart) }
    }

    /// Encodes a patch for `git apply` (inverse of the ISO-8859-1 decoding of diff output).
    static func data(_ patch: String) -> Data {
        patch.data(using: .isoLatin1, allowLossyConversion: true) ?? Data(patch.utf8)
    }

    /// Maps git hunks onto the diff view's change blocks: returns block index -> hunk index.
    /// The i-th block never maps to an earlier hunk's block, so anchors stay in document order.
    static func anchors(hunks: [RawHunk], spans: [BlockSpan]) -> [Int: Int] {
        var result: [Int: Int] = [:]
        var last = -1
        for (hi, h) in hunks.enumerated() {
            let fc = h.firstChange
            var chosen: Int?
            for bi in spans.indices where bi > last {
                let s = spans[bi]
                if let o = fc.old, let r = s.old, r.contains(o) { chosen = bi; break }
                if fc.old == nil, let n = fc.new, let r = s.new, r.contains(n) { chosen = bi; break }
            }
            if chosen == nil {
                let target = fc.old ?? fc.new ?? 0
                chosen = spans.indices.filter { $0 > last }.min {
                    abs((spans[$0].old?.lowerBound ?? spans[$0].new?.lowerBound ?? 0) - target)
                        < abs((spans[$1].old?.lowerBound ?? spans[$1].new?.lowerBound ?? 0) - target)
                }
            }
            if let c = chosen { result[c] = hi; last = c }
        }
        return result
    }
}

/// Old/new line-number extents (1-based, inclusive) of a diff block.
struct BlockSpan: Equatable, Sendable {
    var old: ClosedRange<Int>?
    var new: ClosedRange<Int>?
}

extension DiffDocument {
    func blockSpans() -> [BlockSpan] {
        func extend(_ r: inout ClosedRange<Int>?, _ n: Int) {
            r = r.map { min($0.lowerBound, n)...max($0.upperBound, n) } ?? n...n
        }
        return blocks.map { b in
            var span = BlockSpan()
            for row in sideBySide.rows[b.rows] {
                if let l = row.left?.number { extend(&span.old, l) }
                if let r = row.right?.number { extend(&span.new, r) }
            }
            return span
        }
    }
}
