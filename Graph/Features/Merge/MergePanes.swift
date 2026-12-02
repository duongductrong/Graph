import SwiftUI

private let codeFont = Font.system(size: 12.5, design: .monospaced)
private let numberFont = Font.system(size: 11, design: .monospaced)

private func display(_ s: String) -> String { s.replacingOccurrences(of: "\t", with: "    ") }

private func cellBackground(for kind: MergeCellKind) -> Color {
    switch kind {
    case .plain: .clear
    case .conflict: GraphPalette.conflictBG
    case .addition: GraphPalette.additionBG
    case .deletion: GraphPalette.deletionBG
    case .modification: GraphPalette.modificationBG
    case .resolved: GraphPalette.addition.opacity(0.10)
    case .marker: GraphPalette.conflictBG
    case .placeholder: Color.secondary.opacity(0.08)
    }
}

// MARK: - Breadcrumbs

struct MergeBreadcrumbs: View {
    let model: MergeResolverModel
    let colW: CGFloat
    let conn: CGFloat

    var body: some View {
        let path = model.selectedPath ?? ""
        let crumbs = path.replacingOccurrences(of: "/", with: " › ")
        HStack(spacing: 0) {
            bar(marker: "A", path: crumbs, note: "Version from \(model.header?.oursBranch ?? "ours")")
                .frame(width: colW)
            Color.clear.frame(width: conn)
            HStack(spacing: 6) {
                Image(systemName: "arrow.triangle.merge").foregroundStyle(GraphPalette.accent)
                Text(crumbs).lineLimit(1).truncationMode(.head)
                if model.isEditing { Text("Editing").font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.orange) }
            }
            .font(.system(size: 11.5))
            .padding(.horizontal, 10)
            .frame(width: colW, height: 26, alignment: .leading)
            Color.clear.frame(width: conn)
            bar(marker: "B", path: crumbs, note: "Version from \(model.header?.theirsBranch ?? "theirs")")
                .frame(width: colW)
        }
        .frame(height: 26)
        .background(GraphPalette.surface)
    }

    private func bar(marker: String, path: String, note: String) -> some View {
        HStack(spacing: 6) {
            SideMarker(label: marker)
            Text(path).lineLimit(1).truncationMode(.head)
            Text(note).foregroundStyle(.secondary).lineLimit(1)
            Spacer(minLength: 0)
        }
        .font(.system(size: 11.5))
        .padding(.horizontal, 10)
        .frame(height: 26)
    }
}

// MARK: - Aligned rows

struct MergeRowsScroll: View {
    let model: MergeResolverModel
    let colW: CGFloat
    let conn: CGFloat

    var body: some View {
        let session = model.session
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                LazyVStack(spacing: 0) {
                    ForEach(model.layout.rows) { row in
                        MergeRowView(model: model, row: row, colW: colW, conn: conn,
                                     isCurrent: row.hunk != nil && row.hunk == model.currentHunk,
                                     resolved: row.hunk.map { (session?.resolution($0) ?? .unresolved) != .unresolved } ?? false)
                            .id(row.id)
                    }
                }
            }
            .onChange(of: model.scrollToken) { _, _ in
                withAnimation(.easeInOut(duration: 0.2)) { proxy.scrollTo(model.scrollRow, anchor: .top) }
            }
            .onAppear {
                DispatchQueue.main.async { proxy.scrollTo(model.scrollRow, anchor: .top) }
            }
        }
    }
}

struct MergeRowView: View {
    let model: MergeResolverModel
    let row: MergeRow
    let colW: CGFloat
    let conn: CGFloat
    let isCurrent: Bool
    let resolved: Bool

    private var inHunk: Bool { row.hunk != nil }
    private var dim: Double { inHunk && !isCurrent ? 0.6 : 1 }

    var body: some View {
        HStack(spacing: 0) {
            cell(row.a)
            connector(showMarker: true)
            cell(row.r)
            connector(showMarker: false)
            cell(row.b)
        }
        .frame(height: MergeMetrics.rowHeight)
        .overlay(alignment: .top) { if isCurrent && row.firstOfHunk { edge } }
        .overlay(alignment: .bottom) { if isCurrent && row.lastOfHunk { edge } }
        .contentShape(Rectangle())
        .onTapGesture { if let h = row.hunk { model.setCurrent(h) } }
    }

    private var edge: some View {
        Rectangle().fill(GraphPalette.conflict).frame(height: 1.5)
    }

    private func cell(_ c: MergeCell?) -> some View {
        HStack(spacing: 0) {
            Text(c?.number.flatMap { $0 > 0 ? String($0) : nil } ?? "")
                .font(numberFont).foregroundStyle(.tertiary)
                .frame(width: MergeMetrics.numberWidth - 8, alignment: .trailing)
            Text(display(c?.text ?? ""))
                .font(codeFont)
                .italic(c?.kind == .placeholder)
                .foregroundStyle(c?.kind == .placeholder ? AnyShapeStyle(.secondary)
                                 : c?.kind == .marker ? AnyShapeStyle(GraphPalette.conflict) : AnyShapeStyle(.primary))
                .lineLimit(1)
                .padding(.leading, 12)
            Spacer(minLength: 0)
        }
        .frame(width: colW, height: MergeMetrics.rowHeight, alignment: .leading)
        .background(c.map { cellBackground(for: $0.kind).opacity(dim) } ?? (inHunk ? Color.secondary.opacity(0.05) : .clear))
        .clipped()
    }

    private func connector(showMarker: Bool) -> some View {
        ZStack {
            if inHunk {
                Rectangle().fill(resolved ? GraphPalette.additionBG : GraphPalette.conflictBG)
                if row.firstOfHunk && showMarker, let h = row.hunk { marker(h) }
            }
        }
        .frame(width: conn, height: MergeMetrics.rowHeight)
    }

    private func marker(_ hunk: Int) -> some View {
        Button {
            model.setCurrent(hunk)
            model.popoverHunk = hunk
        } label: {
            ZStack {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(resolved ? GraphPalette.addition : GraphPalette.conflict)
                if resolved {
                    Image(systemName: "checkmark").font(.system(size: 9, weight: .heavy)).foregroundStyle(.white)
                } else {
                    Text("!").font(.system(size: 11, weight: .heavy, design: .rounded)).foregroundStyle(.black.opacity(0.75))
                }
            }
            .frame(width: 16, height: 16)
        }
        .buttonStyle(.plain)
        .help("Compare this conflict with the common ancestor")
        .popover(isPresented: Binding(get: { model.popoverHunk == hunk },
                                      set: { if !$0 && model.popoverHunk == hunk { model.popoverHunk = nil } }),
                 arrowEdge: .trailing) {
            if let h = model.session?.hunks.first(where: { $0.id == hunk }) {
                HunkComparePopover(model: model, hunk: h)
            }
        }
    }
}

// MARK: - Manual edit mode

struct MergeEditPanes: View {
    @Bindable var model: MergeResolverModel
    let session: MergeFileSession
    let colW: CGFloat
    let conn: CGFloat

    var body: some View {
        HStack(spacing: 0) {
            FlatPane(lines: session.parsed.lines(side: .ours)).frame(width: colW)
            Divider().frame(width: conn)
            TextEditor(text: $model.editText)
                .font(codeFont)
                .scrollContentBackground(.hidden)
                .padding(.horizontal, 6)
                .background(GraphPalette.accent.opacity(0.05))
                .frame(width: colW)
            Divider().frame(width: conn)
            FlatPane(lines: session.parsed.lines(side: .theirs)).frame(width: colW)
        }
    }
}

private struct FlatPane: View {
    let lines: [String]
    var body: some View {
        ScrollView(.vertical) {
            LazyVStack(spacing: 0) {
                ForEach(Array(lines.enumerated()), id: \.offset) { i, l in
                    HStack(spacing: 0) {
                        Text(String(i + 1)).font(numberFont).foregroundStyle(.tertiary)
                            .frame(width: MergeMetrics.numberWidth - 8, alignment: .trailing)
                        Text(display(l)).font(codeFont).lineLimit(1).padding(.leading, 12)
                        Spacer(minLength: 0)
                    }
                    .frame(height: MergeMetrics.rowHeight)
                }
            }
        }
    }
}

// MARK: - Compare popover

struct HunkComparePopover: View {
    let model: MergeResolverModel
    let hunk: ConflictHunk
    @State private var side: MergeSide = .theirs

    private var other: [String] { side == .ours ? hunk.ours : hunk.theirs }

    var body: some View {
        let h = model.header
        let sha = side == .ours ? h?.oursSHA : h?.theirsSHA
        let branch = side == .ours ? h?.oursBranch : h?.theirsBranch
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Text("BASE").font(.system(size: 9.5, weight: .bold, design: .rounded)).foregroundStyle(.white).padding(.horizontal, 5).frame(height: 16).background(Color.gray, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                Text("vs").foregroundStyle(.secondary)
                SideMarker(label: side == .ours ? "A" : "B").fixedSize()
                Text("On branch \(branch ?? "—") (\(MergeHeaderInfo.shortSHA(sha)))")
                    .font(.system(size: 12, weight: .medium))
                Spacer(minLength: 8)
                Picker("", selection: $side) {
                    Text("A").tag(MergeSide.ours)
                    Text("B").tag(MergeSide.theirs)
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 70)
            }
            HStack(alignment: .top, spacing: 8) {
                miniPane(title: "BASE", lines: hunk.base, against: other, tint: GraphPalette.deletionBG)
                miniPane(title: side == .ours ? "A" : "B", lines: other, against: hunk.base ?? [], tint: GraphPalette.additionBG)
            }
            HStack {
                if hunk.base == nil {
                    Text("Common ancestor text isn't available for this conflict.")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Compare Entire Files") {
                    model.popoverHunk = nil
                    if let path = model.selectedPath {
                        model.store.diffRequest = .compare(a: "HEAD", b: "MERGE_HEAD", path: path)
                    }
                }
                .glassButtonStyle()
            }
        }
        .padding(14)
        .frame(width: 560)
    }

    private func miniPane(title: String, lines: [String]?, against: [String], tint: Color) -> some View {
        let set = Set(against)
        return VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.system(size: 10.5, weight: .bold)).foregroundStyle(.secondary).padding(.bottom, 4)
            ScrollView([.vertical, .horizontal]) {
                VStack(alignment: .leading, spacing: 0) {
                    if let lines {
                        if lines.isEmpty {
                            Text("(empty)").font(codeFont).foregroundStyle(.secondary).italic()
                        }
                        ForEach(Array(lines.enumerated()), id: \.offset) { _, l in
                            Text(display(l).isEmpty ? " " : display(l))
                                .font(.system(size: 11.5, design: .monospaced))
                                .lineLimit(1)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(set.contains(l) ? Color.clear : tint)
                        }
                    } else {
                        Text("(unavailable)").font(codeFont).foregroundStyle(.secondary).italic()
                    }
                }
                .padding(6)
            }
            .frame(height: 170)
            .background(GraphPalette.surface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(.quaternary))
        }
        .frame(maxWidth: .infinity)
    }
}
