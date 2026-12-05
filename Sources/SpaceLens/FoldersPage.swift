import SwiftUI

struct FoldersView: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        let _ = state.tick
        VStack(spacing: 0) {
            if state.showFDABanner {
                FDABanner().padding([.horizontal, .top], 16)
            }
            if let current = state.current {
                FolderHeader(node: current)
                Divider()
                FolderList(node: current)
                ActionBar(
                    state: state,
                    items: state.nodes(for: state.selection).map { DeleteItem(path: $0.path, size: $0.size) },
                    hint: "Double-click a folder to open it \u{00B7} \u{2318}\u{2191} goes up"
                )
            } else if state.isScanning {
                ScanProgressCard().padding(24)
                Spacer()
            } else {
                EmptyStateView(symbol: "folder.badge.questionmark",
                               title: "No scan yet",
                               message: "Press Scan in the toolbar to map your disk, then drill into the biggest folders here.")
            }
        }
    }
}

struct FolderHeader: View {
    @EnvironmentObject var state: AppState
    let node: FolderNode

    var body: some View {
        let segs = Breakdown.segments(of: node, count: 8) { $0.name }
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Button {
                    state.goUp()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 12, weight: .semibold))
                        .frame(width: 26, height: 26)
                        .background(Circle().fill(Color.primary.opacity(0.07)))
                }
                .buttonStyle(.plain)
                .disabled(node.parent == nil)
                .keyboardShortcut(.upArrow, modifiers: .command)
                .help("Up one level")

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(node.ancestors) { a in
                            if a.parent != nil {
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundColor(.secondary)
                            }
                            CrumbPill(title: state.displayName(a), isCurrent: a === node) {
                                state.go(to: a)
                            }
                        }
                    }
                }
            }

            HStack(alignment: .center, spacing: 14) {
                GradientTile(symbol: node.parent == nil ? "internaldrive.fill" : "folder.fill",
                             colors: [Color.blue, Color.cyan], size: 46)
                VStack(alignment: .leading, spacing: 2) {
                    Text(state.displayName(node))
                        .font(.system(size: 24, weight: .bold, design: .rounded))
                        .lineLimit(1)
                    Text("\(Fmt.count(node.fileCount)) files \u{00B7} \(Paths.pretty(node.path))")
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer()
                Text(Fmt.bytes(node.size))
                    .font(.system(size: 28, weight: .bold, design: .rounded))
            }

            if !segs.isEmpty {
                SegmentBar(segments: segs, total: max(node.size, 1), height: 10)
            }
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 16)
        .background(
            LinearGradient(colors: [Color.blue.opacity(0.06), Color.clear], startPoint: .top, endPoint: .bottom)
        )
    }
}

struct CrumbPill: View {
    let title: String
    let isCurrent: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.callout.weight(isCurrent ? Font.Weight.semibold : Font.Weight.regular))
                .foregroundColor(isCurrent ? Color.accentColor : Color.primary)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(
                    Capsule().fill(isCurrent ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.05))
                )
        }
        .buttonStyle(.plain)
    }
}

struct FolderList: View {
    @EnvironmentObject var state: AppState
    let node: FolderNode

    var body: some View {
        let rows = Array(node.children.enumerated())
        List(selection: $state.selection) {
            ForEach(rows, id: \.element.id) { item in
                FolderRow(node: item.element, parentSize: max(node.size, 1), color: Theme.color(item.offset))
                    .tag(item.element.id)
            }
        }
        .listStyle(.inset)
        .contextMenu(forSelectionType: UUID.self) { ids in
            let nodes = state.nodes(for: ids)
            let openAction: (() -> Void)? = (nodes.count == 1 && nodes[0].canDrill)
                ? { state.open(nodes[0]) }
                : nil
            ItemMenu(
                state: state,
                items: nodes.map { DeleteItem(path: $0.path, size: $0.size) },
                openAction: openAction
            )
        } primaryAction: { ids in
            if ids.count == 1, let id = ids.first,
               let n = node.children.first(where: { $0.id == id }) {
                state.open(n)
            }
        }
    }
}

struct FolderRow: View {
    let node: FolderNode
    let parentSize: Int64
    let color: Color

    var body: some View {
        HStack(spacing: 12) {
            IconTile(symbol: icon, color: tileColor, size: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(node.name)
                    .font(.body.weight(node.isSynthetic ? Font.Weight.regular : Font.Weight.medium))
                    .foregroundColor(node.isSynthetic ? Color.secondary : Color.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 16)
            Text(Fmt.percent(node.size, of: parentSize))
                .font(.caption.monospacedDigit())
                .foregroundColor(.secondary)
                .frame(width: 44, alignment: .trailing)
            SizeBar(fraction: Double(node.size) / Double(parentSize), color: color)
                .frame(width: 150, height: 6)
            Text(Fmt.bytes(node.size))
                .font(.body.monospacedDigit().weight(.semibold))
                .frame(width: 86, alignment: .trailing)
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundColor(.secondary)
                .opacity(node.canDrill ? 1 : 0)
        }
        .padding(.vertical, 5)
    }

    private var icon: String {
        if node.isSynthetic { return "square.stack.3d.up" }
        if node.unreadable { return "lock.fill" }
        if node.isPackage { return "shippingbox.fill" }
        if node.isDirectory { return "folder.fill" }
        return Theme.fileSymbol(node.name)
    }

    private var tileColor: Color {
        if node.isSynthetic { return .gray }
        if node.unreadable { return .orange }
        if !node.isDirectory { return Theme.fileColor(node.name) }
        return color
    }

    private var subtitle: String {
        if node.isSynthetic { return "Files under 1 MB, grouped" }
        if node.unreadable { return "No access \u{2014} needs Full Disk Access, or protected by macOS" }
        if node.stale { return "Changed \u{2014} rescan to browse inside" }
        if node.isDirectory {
            var s = "\(Fmt.count(node.fileCount)) files"
            if node.collapsed { s += " \u{00B7} small folder" }
            if Safety.blockReason(for: node.path) != nil { s += " \u{00B7} protected" }
            return s
        }
        return ""
    }
}

// MARK: - Largest files

struct LargestFilesView: View {
    @EnvironmentObject var state: AppState

    private var total: Int64 { state.largeFiles.reduce(Int64(0)) { $0 + $1.size } }

    var body: some View {
        VStack(spacing: 0) {
            if state.largeFiles.isEmpty {
                EmptyStateView(symbol: "doc.text.magnifyingglass",
                               title: state.root == nil ? "No scan yet" : "Nothing over 50 MB",
                               message: state.root == nil
                                   ? "Run a scan to list every file over 50 MB, biggest first."
                                   : "This scan found no single file larger than 50 MB.")
            } else {
                PageHeader(title: "Largest Files",
                           subtitle: "\(state.largeFiles.count) files over 50 MB from the last scan",
                           symbol: "doc.text.magnifyingglass",
                           colors: [Color.pink, Color.orange]) {
                    Text(Fmt.bytes(total)).font(.system(size: 26, weight: .bold, design: .rounded))
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 16)
                Divider()
                List(selection: $state.largeSelection) {
                    ForEach(state.largeFiles) { f in
                        LargeFileRow(file: f, maxSize: state.largeFiles[0].size)
                            .tag(f.id)
                    }
                }
                .listStyle(.inset)
                .contextMenu(forSelectionType: UUID.self) { ids in
                    ItemMenu(state: state, items: items(ids))
                }
                ActionBar(state: state, items: items(state.largeSelection), hint: "Select files to clean up")
            }
        }
    }

    private func items(_ ids: Set<UUID>) -> [DeleteItem] {
        state.largeFiles.filter { ids.contains($0.id) }.map { DeleteItem(path: $0.path, size: $0.size) }
    }
}

struct LargeFileRow: View {
    let file: LargeFile
    let maxSize: Int64

    var body: some View {
        let color = Theme.fileColor(file.path)
        HStack(spacing: 12) {
            IconTile(symbol: Theme.fileSymbol(file.path), color: color, size: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text((file.path as NSString).lastPathComponent)
                    .font(.body.weight(.medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(Paths.pretty(Paths.parent(file.path)))
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 16)
            SizeBar(fraction: Double(file.size) / Double(max(maxSize, 1)), color: color)
                .frame(width: 150, height: 6)
            Text(Fmt.bytes(file.size))
                .font(.body.monospacedDigit().weight(.semibold))
                .frame(width: 86, alignment: .trailing)
        }
        .padding(.vertical, 5)
    }
}
