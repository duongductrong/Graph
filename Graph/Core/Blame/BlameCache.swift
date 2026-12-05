import Foundation

/// Bounded LRU cache for parsed blame documents keyed by repository, path, revision, and whitespace mode.
actor BlameCache {
    static let shared = BlameCache(limit: 48)

    struct Key: Hashable, Sendable {
        let repoPath: String
        let path: String
        let revisionKey: String
        let ignoreWhitespace: Bool
    }

    private let limit: Int
    private var entries: [Key: BlameDocument] = [:]
    private var order: [Key] = []

    init(limit: Int = 48) {
        self.limit = max(1, limit)
    }

    func document(for key: Key) -> BlameDocument? {
        guard let value = entries[key] else { return nil }
        touch(key)
        return value
    }

    func store(_ document: BlameDocument, for key: Key) {
        entries[key] = document
        touch(key)
        while order.count > limit {
            let evicted = order.removeFirst()
            entries.removeValue(forKey: evicted)
        }
    }

    func invalidate(repoPath: String, path: String? = nil) {
        let toRemove = order.filter { key in
            key.repoPath == repoPath && (path == nil || key.path == path)
        }
        guard !toRemove.isEmpty else { return }
        let removeSet = Set(toRemove)
        for key in removeSet { entries.removeValue(forKey: key) }
        order.removeAll { removeSet.contains($0) }
    }

    func removeAll() {
        entries.removeAll()
        order.removeAll()
    }

    private func touch(_ key: Key) {
        order.removeAll { $0 == key }
        order.append(key)
    }
}
