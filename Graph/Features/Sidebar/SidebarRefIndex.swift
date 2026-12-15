import Foundation

/// Pre-sorted & grouped snapshot of `RepositoryStore.refs`, built once per ref reload (off the main thread in
/// `RepositoryStore.reload()`) so filtering, expanding, selection and status changes never re-sort refs.
struct SidebarRefIndex: Equatable, Sendable {
    struct BranchEntry: Equatable, Sendable {
        let ref: GitRef
        let searchKey: String
    }

    struct RemoteBranchEntry: Equatable, Sendable {
        let ref: GitRef
        let shortName: String
        let searchKey: String
    }

    struct RemoteGroupEntry: Equatable, Sendable {
        let name: String
        let remote: GitRemote
        let entries: [RemoteBranchEntry]
    }

    struct TagEntry: Equatable, Sendable {
        let ref: GitRef
        let searchKey: String
    }

    let locals: [BranchEntry]
    let remoteGroups: [RemoteGroupEntry]
    let tags: [TagEntry]

    let freeBranches: [String]
    private let localPositions: [String: Int]
    let tagIDs: Set<String>
    let switcher: BranchChoices
    let rebaseNames: [String]
    let reflogNames: [String]

    static let empty = build(refs: [])

    func local(named name: String) -> GitRef? {
        localPositions[name].map { locals[$0].ref }
    }

    func isFree(_ name: String) -> Bool {
        guard let ref = local(named: name) else { return false }
        return !ref.isCurrent && ref.worktreePath == nil
    }

    static func build(refs: [GitRef], remotes: [GitRemote] = []) -> SidebarRefIndex {
        var locals: [BranchEntry] = []
        var remotesByName: [String: [GitRef]] = [:]
        var rawTags: [GitRef] = []

        for ref in refs {
            switch ref.kind {
            case .localBranch:
                locals.append(BranchEntry(ref: ref, searchKey: ref.name.lowercased()))
            case .remoteBranch:
                remotesByName[ref.remoteName ?? "origin", default: []].append(ref)
            case .tag:
                rawTags.append(ref)
            default:
                break
            }
        }

        locals.sort { ($0.ref.isCurrent ? 0 : 1, $0.searchKey) < ($1.ref.isCurrent ? 0 : 1, $1.searchKey) }

        var remoteInfoByName: [String: GitRemote] = [:]
        for remote in remotes { remoteInfoByName[remote.name] = remote }
        let allRemoteNames = Set(remotesByName.keys).union(remoteInfoByName.keys).sorted()

        let remoteGroups: [RemoteGroupEntry] = allRemoteNames.map { remoteName in
            let prefix = remoteName + "/"
            let sorted = (remotesByName[remoteName] ?? []).sorted { $0.name < $1.name }
            let entries = sorted.map { ref in
                let short = ref.name.hasPrefix(prefix) ? String(ref.name.dropFirst(prefix.count)) : ref.name
                return RemoteBranchEntry(ref: ref, shortName: short, searchKey: ref.name.lowercased())
            }
            let info = remoteInfoByName[remoteName] ?? GitRemote(name: remoteName, fetchURL: "", pushURL: "")
            return RemoteGroupEntry(name: remoteName, remote: info, entries: entries)
        }

        rawTags.sort { $0.name.localizedStandardCompare($1.name) == .orderedDescending }
        let tags = rawTags.map { TagEntry(ref: $0, searchKey: $0.name.lowercased()) }

        var localPositions = [String: Int](minimumCapacity: locals.count)
        for i in locals.indices { localPositions[locals[i].ref.name] = i }
        let free = locals.lazy.filter { !$0.ref.isCurrent && $0.ref.worktreePath == nil }.map(\.ref.name)
        let branches = locals.map(\.ref) + remoteGroups.flatMap(\.entries)
            .sorted { $0.searchKey < $1.searchKey }.map(\.ref)
        return SidebarRefIndex(
            locals: locals, remoteGroups: remoteGroups, tags: tags,
            freeBranches: free.sorted { $0.localizedStandardCompare($1) == .orderedAscending },
            localPositions: localPositions, tagIDs: Set(rawTags.lazy.map(\.id)),
            switcher: BranchChoices(refs: branches),
            rebaseNames: refs.compactMap { ref in
                guard !ref.isCurrent else { return nil }
                switch ref.kind {
                case .localBranch, .remoteBranch, .tag: return ref.name
                case .head, .stash: return nil
                }
            },
            reflogNames: ["HEAD"] + locals.map(\.ref.name).sorted()
        )
    }
}

/// Local branches first, then remotes. The switcher keeps one projection per query.
struct BranchChoices: Sendable, Equatable {
    let refs: [GitRef]
    let localCount: Int
    let positions: [String: Int]

    init(refs: [GitRef]) {
        self.refs = refs
        localCount = refs.firstIndex { $0.kind == .remoteBranch } ?? refs.count
        var positions = [String: Int](minimumCapacity: refs.count)
        for i in refs.indices { positions[refs[i].id] = i }
        self.positions = positions
    }

    func matching(_ query: String) async -> Self {
        guard !query.isEmpty else { return self }
        let filter = RefNameQuery(query)
        var matches: [GitRef] = []
        for ref in refs {
            if Task.isCancelled { return Self(refs: []) }
            if filter.matches(ref.name.lowercased()) { matches.append(ref) }
        }
        return Self(refs: matches)
    }
}
