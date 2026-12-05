import Foundation

/// High-level category of a reflog entry derived from git's reflog subject (`%gs`).
enum ReflogActionKind: String, CaseIterable, Identifiable, Sendable {
    case commit
    case amend
    case checkout
    case reset
    case rebase
    case merge
    case pull
    case cherryPick
    case revert
    case branch
    case other

    var id: String { rawValue }

    var label: String {
        switch self {
        case .commit: "Commit"
        case .amend: "Amend"
        case .checkout: "Checkout"
        case .reset: "Reset"
        case .rebase: "Rebase"
        case .merge: "Merge"
        case .pull: "Pull"
        case .cherryPick: "Cherry-pick"
        case .revert: "Revert"
        case .branch: "Branch"
        case .other: "Other"
        }
    }

    static func classify(_ actionMessage: String) -> ReflogActionKind {
        let lower = actionMessage.trimmingCharacters(in: .whitespaces).lowercased()
        if lower.hasPrefix("commit (amend)") { return .amend }
        if lower.hasPrefix("commit") { return .commit }
        if lower.hasPrefix("checkout") { return .checkout }
        if lower.hasPrefix("reset") { return .reset }
        if lower.hasPrefix("rebase") { return .rebase }
        if lower.hasPrefix("merge") { return .merge }
        if lower.hasPrefix("pull") { return .pull }
        if lower.hasPrefix("cherry-pick") { return .cherryPick }
        if lower.hasPrefix("revert") { return .revert }
        if lower.hasPrefix("branch") { return .branch }
        return .other
    }
}

/// One entry from `git log -g` (the Git reflog).
struct ReflogEntry: Identifiable, Hashable, Sendable {
    /// Identifies the reflog record itself: its time, commit and message. `selector` is positional and shifts
    /// every time git records a newer entry, so it must not be part of this.
    fileprivate(set) var id: String = ""
    let index: Int
    let selector: String        // e.g. HEAD@{0}, main@{3}
    let sha: String             // full 40-char commit SHA
    let action: String          // raw %gs (e.g. "reset: moving to HEAD~2")
    let kind: ReflogActionKind
    let date: Date
    let authorName: String
    let commitSubject: String

    var shortSHA: String { String(sha.prefix(8)) }
}

/// Pure Foundation parser for `git log -g --date=unix --format=%H\u{1f}%gd\u{1f}%gs\u{1f}%an\u{1f}%s\u{1f}%ct\u{1e}`.
enum ReflogParser {
    static func parse(_ output: String, ref: String = "HEAD") -> [ReflogEntry] {
        guard !output.isEmpty else { return [] }
        var entries: [ReflogEntry] = []
        var index = 0
        for raw in output.split(separator: "\u{1e}") {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let fields = trimmed.components(separatedBy: "\u{1f}")
            guard fields.count >= 5 else { continue }
            let sha = fields[0]
            guard !sha.isEmpty else { continue }
            let reflogDateField = fields[1]
            let action = fields[2]
            let authorName = fields[3]
            let commitSubject = fields[4]
            let fallbackCommitTime = fields.count > 5 ? TimeInterval(fields[5]) : nil

            let timestamp = extractUnixTimestamp(from: reflogDateField) ?? fallbackCommitTime ?? 0
            let selector = "\(ref)@{\(index)}"
            entries.append(ReflogEntry(
                index: index,
                selector: selector,
                sha: sha,
                action: action,
                kind: ReflogActionKind.classify(action),
                date: Date(timeIntervalSince1970: timestamp),
                authorName: authorName,
                commitSubject: commitSubject
            ))
            index += 1
        }
        // Identical records (same second, commit and message) are numbered from the oldest, which stays put
        // when newer entries arrive.
        var seen: [String: Int] = [:]
        for i in entries.indices.reversed() {
            let entry = entries[i]
            let key = "\(Int(entry.date.timeIntervalSince1970))\u{1f}\(entry.sha)\u{1f}\(entry.action)"
            let occurrence = seen[key, default: 0]
            seen[key] = occurrence + 1
            entries[i].id = "\(key)\u{1f}\(occurrence)"
        }
        return entries
    }

    /// Parses the Unix timestamp inside `HEAD@{1796455990}` emitted by `--date=unix`.
    static func extractUnixTimestamp(from selector: String) -> TimeInterval? {
        guard let open = selector.lastIndex(of: "{"),
              let close = selector.lastIndex(of: "}"),
              open < close else { return nil }
        let inner = selector[selector.index(after: open)..<close]
        return TimeInterval(inner)
    }
}
