import SwiftUI

struct OverviewView: View {
    @EnvironmentObject var state: AppState

    private var scanTitle: String {
        state.root == nil ? "Scan " + state.scope.title : "Rescan"
    }

    var body: some View {
        let _ = state.tick
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                PageHeader(title: "Overview",
                           subtitle: state.lastScanInfo.isEmpty ? "See what's filling your Mac, including System Data." : state.lastScanInfo,
                           symbol: "chart.pie.fill",
                           colors: Theme.brand) {
                    if !state.isScanning {
                        Button {
                            state.scan()
                        } label: {
                            Label(scanTitle, systemImage: "arrow.clockwise")
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                    }
                }
                if state.showFDABanner {
                    FDABanner()
                }
                DiskHeroCard()
                if state.isScanning {
                    ScanProgressCard()
                } else if state.root == nil {
                    ScanPromptCard()
                } else {
                    BreakdownCard()
                    HStack(alignment: .top, spacing: 18) {
                        HotspotsCard()
                        QuickWinsCard()
                            .frame(width: 300)
                    }
                }
            }
            .padding(28)
            .frame(maxWidth: 1100)
            .frame(maxWidth: .infinity)
        }
    }
}

// MARK: - Hero

struct DiskHeroCard: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        Card(tint: Theme.usageColors(state.disk?.fractionUsed ?? 0)) {
            if let d = state.disk {
                HStack(spacing: 28) {
                    ZStack {
                        RingGauge(fraction: d.fractionUsed, lineWidth: 16, colors: Theme.usageColors(d.fractionUsed))
                        VStack(spacing: 0) {
                            Text(Fmt.percentWhole(d.fractionUsed))
                                .font(.system(size: 30, weight: .bold, design: .rounded))
                            Text("used").font(.caption).foregroundColor(.secondary)
                        }
                    }
                    .frame(width: 140, height: 140)
                    .shadow(color: Color.black.opacity(0.08), radius: 8, x: 0, y: 3)

                    VStack(alignment: .leading, spacing: 14) {
                        HStack(spacing: 8) {
                            Image(systemName: "internaldrive.fill").foregroundColor(.secondary)
                            Text("Macintosh HD").font(.title2.weight(.semibold))
                        }
                        HStack(spacing: 28) {
                            Stat(label: "Used", value: Fmt.bytes(d.used))
                            Stat(label: "Free", value: Fmt.bytes(d.available),
                                 color: d.available < 10_000_000_000 ? Color.red : Color.green)
                            Stat(label: "Capacity", value: Fmt.bytes(d.total))
                            if d.availableImportant > d.available + 500_000_000 {
                                Stat(label: "Purgeable", value: Fmt.bytes(d.availableImportant - d.available),
                                     color: Color.secondary)
                            }
                        }
                        if d.available < 20_000_000_000 {
                            Label("Your disk is nearly full. macOS works best with 20 GB or more free.",
                                  systemImage: "exclamationmark.triangle.fill")
                                .font(.callout)
                                .foregroundColor(.orange)
                        }
                    }
                    Spacer(minLength: 0)
                }
            } else {
                Text("Couldn't read disk information.").foregroundColor(.secondary)
            }
        }
    }
}

// MARK: - Not scanned yet

struct ScanPromptCard: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 14) {
                CardTitle(title: "Find what's filling your disk",
                          subtitle: "Pick what to scan. Whole Disk includes everything macOS calls \u{201C}System Data\u{201D}.")
                HStack(spacing: 12) {
                    ScopeTile(symbol: "internaldrive.fill", color: .blue,
                              title: "Whole Disk", detail: "Files + System Data") {
                        state.setScope(.disk)
                    }
                    ScopeTile(symbol: "house.fill", color: .purple,
                              title: "Home Folder", detail: "Faster, just your stuff") {
                        state.setScope(.home)
                    }
                    ScopeTile(symbol: "folder.fill.badge.plus", color: .teal,
                              title: "A Folder\u{2026}", detail: "Pick any folder") {
                        state.chooseFolder()
                    }
                }
            }
        }
    }
}

struct ScopeTile: View {
    let symbol: String
    let color: Color
    let title: String
    let detail: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                IconTile(symbol: symbol, color: color, size: 40)
                Text(title).font(.headline)
                Text(detail).font(.caption).foregroundColor(.secondary)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(color.opacity(0.07))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(color.opacity(0.25))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Breakdown

struct BreakdownCard: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        if let root = state.root {
            let segs = Breakdown.segments(of: root, count: 7) { state.displayName($0) }
            Card {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(alignment: .firstTextBaseline) {
                        CardTitle(title: "What's using space", subtitle: "Top level of \(state.displayName(root))")
                        Spacer()
                        Text(Fmt.bytes(root.size))
                            .font(.system(.title2, design: .rounded).weight(.bold))
                    }
                    SegmentBar(segments: segs, total: max(root.size, 1), height: 16)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 10)], alignment: .leading, spacing: 8) {
                        ForEach(segs) { s in
                            LegendItem(segment: s, total: root.size) {
                                if let n = s.node { state.showInBrowser(n) } else { state.showInBrowser(root) }
                            }
                        }
                    }
                }
            }
        }
    }
}

struct LegendItem: View {
    let segment: Segment
    let total: Int64
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Circle().fill(segment.color).frame(width: 9, height: 9)
                Text(segment.label).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 4)
                Text(Fmt.bytes(segment.size)).font(.callout.monospacedDigit()).foregroundColor(.secondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.primary.opacity(0.04))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Show in Folders")
    }
}

// MARK: - Hotspots

struct HotspotsCard: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 12) {
                CardTitle(title: "Biggest folders",
                          subtitle: "The deepest folders still holding 1 GB or more. These are usually what to clean.",
                          symbol: "flame.fill")
                if state.hotspots.isEmpty {
                    Text("No single folder holds more than 1 GB.").foregroundColor(.secondary)
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(state.hotspots.enumerated()), id: \.element.id) { item in
                            HotspotRow(node: item.element, rank: item.offset, maxSize: state.hotspots[0].size)
                            if item.offset < state.hotspots.count - 1 {
                                Divider().padding(.leading, 44)
                            }
                        }
                    }
                }
            }
        }
    }
}

struct HotspotRow: View {
    @EnvironmentObject var state: AppState
    let node: FolderNode
    let rank: Int
    let maxSize: Int64

    var body: some View {
        Button {
            state.showInBrowser(node)
        } label: {
            HStack(spacing: 12) {
                IconTile(symbol: node.isPackage ? "shippingbox.fill" : "folder.fill", color: Theme.color(rank % 8), size: 32)
                VStack(alignment: .leading, spacing: 2) {
                    Text(node.name).font(.body.weight(.medium)).lineLimit(1)
                    Text(Paths.pretty(Paths.parent(node.path)))
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 12)
                VStack(alignment: .trailing, spacing: 4) {
                    Text(Fmt.bytes(node.size)).font(.body.monospacedDigit().weight(.semibold))
                    SizeBar(fraction: Double(node.size) / Double(max(maxSize, 1)), color: Theme.color(rank % 8))
                        .frame(width: 110, height: 5)
                }
                Image(systemName: "chevron.right").font(.caption).foregroundColor(.secondary)
            }
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            ItemMenu(state: state, items: [DeleteItem(path: node.path, size: node.size)])
        }
    }
}

// MARK: - Quick wins

struct QuickWinsCard: View {
    @EnvironmentObject var state: AppState

    private var top: [CleanupTarget] {
        Array(state.cleanupTargets.filter { $0.level == .safe && ($0.size ?? 0) > 0 }.prefix(5))
    }

    var body: some View {
        Card(tint: [Color.green, Color.teal]) {
            VStack(alignment: .leading, spacing: 12) {
                CardTitle(title: "Quick wins", symbol: "sparkles")
                VStack(alignment: .leading, spacing: 2) {
                    Text(Fmt.bytes(state.reclaimableSafe))
                        .font(.system(size: 32, weight: .bold, design: .rounded))
                        .foregroundColor(.green)
                    Text("can be cleared safely").font(.caption).foregroundColor(.secondary)
                }
                VStack(spacing: 6) {
                    ForEach(top) { t in
                        HStack {
                            Text(t.title).font(.callout).lineLimit(1)
                            Spacer()
                            Text(Fmt.bytes(t.size ?? 0)).font(.callout.monospacedDigit()).foregroundColor(.secondary)
                        }
                    }
                }
                Button {
                    state.section = .cleanup
                } label: {
                    Label("Open Quick Cleanup", systemImage: "arrow.right")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(.green)
                .controlSize(.large)
            }
        }
    }
}
