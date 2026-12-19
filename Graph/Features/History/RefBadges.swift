import SwiftUI

/// Display model for a branch/tag label attached to a commit.
struct RefBadge: Identifiable, Hashable, Sendable {
    enum Kind { case local, remote, tag, head }
    let id: String
    let label: String
    let kind: Kind
    var isCurrent = false
    /// Remotes that point at the same commit as this local branch (shown as a small secondary tag, e.g. "origin").
    var remotes: [String] = []

    /// Builds badges for the refs of one commit: current branch first, then locals, remotes, tags.
    static func make(from refs: [GitRef], isHead: Bool) -> [RefBadge] {
        guard !refs.isEmpty || isHead else { return [] }
        let localNames = Set(refs.lazy.filter { $0.kind == .localBranch }.map(\.name))
        var paired: [String: [String]] = [:]
        var remotes: [GitRef] = []
        for ref in refs where ref.kind == .remoteBranch {
            if !localNames.isEmpty, let remote = ref.remoteName {
                let short = String(ref.name.dropFirst(remote.count + 1))
                if localNames.contains(short) {
                    paired[short, default: []].append(remote)
                    continue
                }
            }
            remotes.append(ref)
        }
        var locals: [RefBadge] = []
        for ref in refs where ref.kind == .localBranch {
            let remoteNames = paired.removeValue(forKey: ref.name) ?? []
            locals.append(RefBadge(id: ref.id, label: ref.name, kind: .local, isCurrent: ref.isCurrent, remotes: remoteNames))
        }
        locals.sort { $0.isCurrent && !$1.isCurrent }
        var result = locals
        if isHead && !locals.contains(where: \.isCurrent) {
            result.insert(RefBadge(id: "HEAD", label: "HEAD", kind: .head, isCurrent: true), at: 0)
        }
        result += remotes.map { RefBadge(id: $0.id, label: $0.name, kind: .remote) }
        result += refs.filter { $0.kind == .tag }.map { RefBadge(id: $0.id, label: $0.name, kind: .tag) }
        return result
    }
}

/// Tinted capsule badge with an icon mapped to the commit's lane colour.
/// Current branch / HEAD carry a stronger tinted border and fill so HEAD stands out at a glance,
/// sibling local branches and remotes step down progressively, and tags use a refined warm hairline tint.
struct RefBadgeView: View {
    let badge: RefBadge
    let color: Color

    var body: some View {
        HStack(spacing: Spacing.xs) {
            capsule
            ForEach(badge.remotes, id: \.self) { remote in
                Text(remote)
                    .appFont(.micro, .medium)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, Spacing.s)
                    .padding(.vertical, 1.5)
                    .background(Palette.subtleFill, in: Capsule())
                    .overlay(Capsule().strokeBorder(Palette.subtleStroke, lineWidth: 0.5))
                    .help("Also on remote “\(remote)”")
            }
        }
        .fixedSize()
    }

    private var capsule: some View {
        HStack(spacing: Spacing.xs) {
            Image(systemName: icon)
                .appFont(.mini, .bold)
                .foregroundStyle(iconColor)
            Text(badge.label)
                .appFont(.caption, badge.isCurrent ? .semibold : .medium)
                .foregroundStyle(textColor)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: Sizing.refBadgeMaxWidth, alignment: .leading)
                .fixedSize(horizontal: true, vertical: false)
        }
        .padding(.horizontal, Spacing.m - 1)
        .padding(.vertical, 2.5)
        .background(background, in: Capsule())
        .overlay(Capsule().strokeBorder(stroke, lineWidth: badge.isCurrent || badge.kind == .head ? 1 : 0.75))
    }

    private var icon: String {
        switch badge.kind {
        case .local: badge.isCurrent ? "checkmark" : "arrow.triangle.branch"
        case .remote: "cloud.fill"
        case .tag: "tag.fill"
        case .head: "location.fill"
        }
    }

    private var iconColor: Color {
        switch badge.kind {
        case .local, .head: color
        case .remote: color.opacity(0.85)
        case .tag: Palette.warning
        }
    }

    private var textColor: Color {
        switch badge.kind {
        case .local, .head: .primary
        case .remote: .secondary
        case .tag: .primary.opacity(0.9)
        }
    }

    private var background: Color {
        switch badge.kind {
        case .local: badge.isCurrent ? color.opacity(0.22) : color.opacity(0.12)
        case .head: color.opacity(0.22)
        case .remote: color.opacity(0.07)
        case .tag: Palette.warning.opacity(0.12)
        }
    }

    private var stroke: Color {
        switch badge.kind {
        case .local: badge.isCurrent ? color.opacity(0.58) : color.opacity(0.32)
        case .head: color.opacity(0.58)
        case .remote: color.opacity(0.26)
        case .tag: Palette.warning.opacity(0.36)
        }
    }
}
