import Foundation

/// How a single conflict hunk is resolved.
enum ConflictResolution: Equatable, Sendable {
    case unresolved
    case ours
    case theirs
    case oursThenTheirs
    case theirsThenOurs
    case base
}

/// One `<<<<<<< … >>>>>>>` region of a file with conflict markers.
struct ConflictHunk: Identifiable, Equatable, Sendable {
    let id: Int
    var ours: [String]
    var base: [String]?
    var theirs: [String]
    var oursLabel: String
    var baseLabel: String?
    var theirsLabel: String

    /// Lines produced by a resolution, or nil when unresolved (or base is unavailable).
    func lines(for resolution: ConflictResolution) -> [String]? {
        switch resolution {
        case .unresolved: nil
        case .ours: ours
        case .theirs: theirs
        case .oursThenTheirs: ours + theirs
        case .theirsThenOurs: theirs + ours
        case .base: base
        }
    }

    /// The marker block exactly as git writes it.
    var markerLines: [String] {
        var out = ["<<<<<<< " + oursLabel]
        out += ours
        if let base {
            out.append("||||||| " + (baseLabel ?? "base"))
            out += base
        }
        out.append("=======")
        out += theirs
        out.append(">>>>>>> " + theirsLabel)
        return out
    }
}

enum MergeSegment: Equatable, Sendable {
    case common([String])
    case conflict(ConflictHunk)
}

enum MergeSide: Sendable { case ours, theirs }

/// A file split into common text and conflict hunks.
struct ParsedConflictFile: Equatable, Sendable {
    var segments: [MergeSegment]
    var trailingNewline: Bool
    var usesCRLF: Bool
    let hunks: [ConflictHunk]

    init(segments: [MergeSegment], trailingNewline: Bool = true, usesCRLF: Bool = false) {
        self.segments = segments
        self.trailingNewline = trailingNewline
        self.usesCRLF = usesCRLF
        self.hunks = segments.compactMap { if case .conflict(let h) = $0 { h } else { nil } }
    }

    var hasConflicts: Bool { !hunks.isEmpty }

    /// Lines of the whole file with each hunk replaced by its resolution (marker block when unresolved).
    func composedLines(_ resolutions: [Int: ConflictResolution]) -> [String] {
        var out: [String] = []
        for seg in segments {
            switch seg {
            case .common(let lines): out += lines
            case .conflict(let h): out += h.lines(for: resolutions[h.id] ?? .unresolved) ?? h.markerLines
            }
        }
        return out
    }

    func compose(_ resolutions: [Int: ConflictResolution]) -> String {
        join(composedLines(resolutions))
    }

    /// Full file as seen by one side (common text + that side of every hunk).
    func lines(side: MergeSide) -> [String] {
        var out: [String] = []
        for seg in segments {
            switch seg {
            case .common(let lines): out += lines
            case .conflict(let h): out += side == .ours ? h.ours : h.theirs
            }
        }
        return out
    }

    func join(_ lines: [String]) -> String {
        if lines.isEmpty { return "" }
        let eol = usesCRLF ? "\r\n" : "\n"
        return lines.joined(separator: eol) + (trailingNewline ? eol : "")
    }
}

enum ConflictParser {
    /// Parses git conflict markers (default and diff3/zdiff3 styles).
    /// Unterminated or malformed marker blocks are kept as ordinary text.
    static func parse(_ text: String) -> ParsedConflictFile {
        let usesCRLF = text.contains("\r\n")
        var lines: [String] = text.isEmpty ? [] : text.components(separatedBy: "\n")
        var trailing = false
        if let last = lines.last, last.isEmpty, !lines.isEmpty {
            lines.removeLast()
            trailing = true
        }
        if usesCRLF {
            lines = lines.map { $0.hasSuffix("\r") ? String($0.dropLast()) : $0 }
        }

        var segments: [MergeSegment] = []
        var common: [String] = []
        var nextID = 0
        var i = 0
        while i < lines.count {
            if isMarker(lines[i], "<"), let (hunk, next) = parseHunk(lines, from: i, id: nextID) {
                if !common.isEmpty { segments.append(.common(common)); common = [] }
                segments.append(.conflict(hunk))
                nextID += 1
                i = next
            } else {
                common.append(lines[i])
                i += 1
            }
        }
        if !common.isEmpty { segments.append(.common(common)) }
        return ParsedConflictFile(segments: segments, trailingNewline: trailing, usesCRLF: usesCRLF)
    }

    private enum Phase { case ours, base, theirs }

    private static func parseHunk(_ lines: [String], from start: Int, id: Int) -> (ConflictHunk, Int)? {
        var phase = Phase.ours
        var ours: [String] = [], base: [String]? = nil, theirs: [String] = []
        var baseLabel: String?
        var j = start + 1
        while j < lines.count {
            let line = lines[j]
            switch phase {
            case .ours:
                if isMarker(line, "<") { return nil }
                else if isMarker(line, "|") { phase = .base; base = []; baseLabel = label(line, 7) }
                else if isMarker(line, "=", exact: true) { phase = .theirs }
                else { ours.append(line) }
            case .base:
                if isMarker(line, "<") { return nil }
                else if isMarker(line, "=", exact: true) { phase = .theirs }
                else { base?.append(line) }
            case .theirs:
                if isMarker(line, ">") {
                    let hunk = ConflictHunk(id: id, ours: ours, base: base, theirs: theirs,
                                            oursLabel: label(lines[start], 7), baseLabel: baseLabel,
                                            theirsLabel: label(line, 7))
                    return (hunk, j + 1)
                }
                theirs.append(line)
            }
            j += 1
        }
        return nil
    }

    private static func isMarker(_ line: String, _ ch: Character, exact: Bool = false) -> Bool {
        guard line.count >= 7 else { return false }
        let prefix = line.prefix(7)
        guard prefix.allSatisfy({ $0 == ch }) else { return false }
        if line.count == 7 { return true }
        if exact { return false }
        return line[line.index(line.startIndex, offsetBy: 7)] == " "
    }

    private static func label(_ line: String, _ n: Int) -> String {
        line.count > n ? String(line.dropFirst(n)).trimmingCharacters(in: .whitespaces) : ""
    }
}
