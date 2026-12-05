import Foundation

/// A directory-based file group for instant zero-AI quick selection in Quick Commit.
struct FolderGroup: Identifiable, Equatable, Hashable, Sendable {
    var id: String { label }
    let label: String
    let paths: Set<String>
    var count: Int { paths.count }
}

/// Pure helpers for grouping changed files by folder or status without invoking AI.
enum FileGrouping {
    /// Groups files by their directory (capped at the top 2 path segments so deep trees stay scannable).
    /// Returns an empty array when fewer than 2 distinct folders exist.
    static func folderGroups(for files: [FileChange]) -> [FolderGroup] {
        var buckets: [String: Set<String>] = [:]
        for file in files {
            let key = groupKey(for: file.path)
            buckets[key, default: []].insert(file.path)
        }
        guard buckets.count >= 2 else { return [] }
        return buckets
            .map { FolderGroup(label: $0.key, paths: $0.value) }
            .sorted { lhs, rhs in
                if lhs.count != rhs.count { return lhs.count > rhs.count }
                return lhs.label.localizedStandardCompare(rhs.label) == .orderedAscending
            }
    }

    /// Groups files into coarse status buckets (Modified, Added / Untracked, Deleted) when ≥ 2 buckets exist.
    static func statusGroups(for files: [FileChange]) -> [FolderGroup] {
        var buckets: [String: Set<String>] = [:]
        for file in files {
            let label: String
            switch file.status {
            case .added, .untracked: label = "New & Untracked"
            case .deleted: label = "Deleted"
            case .renamed, .copied: label = "Renamed"
            default: label = "Modified"
            }
            buckets[label, default: []].insert(file.path)
        }
        guard buckets.count >= 2 else { return [] }
        let order = ["Modified", "New & Untracked", "Renamed", "Deleted"]
        return order.compactMap { label in
            guard let paths = buckets[label], !paths.isEmpty else { return nil }
            return FolderGroup(label: label, paths: paths)
        }
    }

    private static func groupKey(for path: String) -> String {
        let dir = (path as NSString).deletingLastPathComponent
        guard !dir.isEmpty else { return "Root" }
        let parts = dir.split(separator: "/").map(String.init)
        if parts.count <= 2 {
            return parts.joined(separator: "/")
        }
        return parts.prefix(2).joined(separator: "/")
    }
}
