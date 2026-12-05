import SwiftUI

struct SystemDataView: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                PageHeader(title: "System Data",
                           subtitle: "Where macOS's catch-all storage really goes.",
                           symbol: "gearshape.2.fill",
                           colors: [Color.purple, Color.pink])
                Card(tint: [Color.purple, Color.pink]) {
                    HStack(alignment: .top, spacing: 14) {
                        IconTile(symbol: "questionmark.folder.fill", color: .purple, size: 40)
                        VStack(alignment: .leading, spacing: 6) {
                            Text("What \u{201C}System Data\u{201D} really is").font(.headline)
                            Text("Storage settings use it as a catch-all: app support files, caches, Docker and VM disks, ML models in hidden folders, Xcode and simulator files, logs, temp files, swap and Time Machine local snapshots. Everything that lives in folders shows up in a Whole Disk scan. The rest is below.")
                                .font(.callout)
                                .foregroundColor(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }

                VolumesCard()

                HStack(alignment: .top, spacing: 18) {
                    CoverageCard()
                    SnapshotsCard()
                }

                HStack(alignment: .top, spacing: 18) {
                    SwapCard()
                    UnreadableCard()
                }

                HStack {
                    Spacer()
                    Button {
                        state.refreshSystemInfo()
                        state.refreshDisk()
                    } label: {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                }
            }
            .padding(28)
        }
        .alert("Delete all Time Machine local snapshots?", isPresented: $state.confirmSnapshots) {
            Button("Delete Snapshots", role: .destructive) { state.deleteAllSnapshots() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("These are hourly safety copies Time Machine keeps on this disk. Your backup drive isn't touched. macOS will ask for your admin password.")
        }
    }
}

struct VolumesCard: View {
    @EnvironmentObject var state: AppState

    private var segments: [Segment] {
        state.volumes.enumerated().map { item in
            Segment(node: nil, label: item.element.name, size: item.element.used, color: Theme.color(item.offset))
        }
    }

    private var total: Int64 {
        let used = state.volumes.reduce(Int64(0)) { $0 + $1.used }
        return max(state.disk?.total ?? used, used, 1)
    }

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 14) {
                CardTitle(title: "APFS volumes on this disk",
                          subtitle: "One physical disk, several volumes sharing its space",
                          symbol: "square.stack.3d.down.right")
                if state.volumes.isEmpty {
                    Text("Couldn't read volume info.").foregroundColor(.secondary)
                } else {
                    SegmentBar(segments: segments, total: total, height: 16)
                    VStack(spacing: 0) {
                        ForEach(Array(state.volumes.enumerated()), id: \.element.id) { item in
                            HStack(spacing: 10) {
                                Circle().fill(Theme.color(item.offset)).frame(width: 9, height: 9)
                                Text(item.element.name).font(.body.weight(.medium)).frame(width: 200, alignment: .leading)
                                Text(item.element.roleDescription).font(.callout).foregroundColor(.secondary)
                                Spacer()
                                Text(Fmt.bytes(item.element.used)).font(.body.monospacedDigit().weight(.semibold))
                            }
                            .padding(.vertical, 6)
                            if item.offset < state.volumes.count - 1 { Divider() }
                        }
                    }
                }
            }
        }
    }
}

struct CoverageCard: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                CardTitle(title: "Scan coverage", symbol: "eye")
                if let hidden = state.hiddenBytes, let root = state.root, let data = state.dataVolume {
                    HStack(spacing: 22) {
                        Stat(label: "Data volume", value: Fmt.bytes(data.used))
                        Stat(label: "In folders", value: Fmt.bytes(root.size), color: .blue)
                        Stat(label: "Not visible", value: Fmt.bytes(hidden), color: .purple)
                    }
                    Text("\u{201C}Not visible\u{201D} is local snapshots, folders macOS protects even from admins, and purgeable space. If it's big, delete local snapshots and restart.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("Run a Whole Disk scan to compare what's in folders with what the disk reports.")
                        .font(.callout)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let d = state.disk, d.availableImportant > d.available + 500_000_000 {
                    Label("About \(Fmt.bytes(d.availableImportant - d.available)) is purgeable; macOS frees it automatically when needed.",
                          systemImage: "arrow.3.trianglepath")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
        }
    }
}

struct SnapshotsCard: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                CardTitle(title: "Time Machine local snapshots", symbol: "clock.arrow.circlepath")
                if state.snapshots.isEmpty {
                    Label("None on this disk", systemImage: "checkmark.circle.fill")
                        .foregroundColor(.green)
                } else {
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(state.snapshots, id: \.self) { s in
                            Text(s).font(.caption.monospaced()).foregroundColor(.secondary)
                        }
                    }
                    Button(role: .destructive) {
                        state.confirmSnapshots = true
                    } label: {
                        Label("Delete All Local Snapshots\u{2026}", systemImage: "trash")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                }
            }
        }
    }
}

struct SwapCard: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                CardTitle(title: "Swap memory", symbol: "memorychip")
                Text(state.swapUsage.isEmpty ? "-" : state.swapUsage)
                    .font(.caption.monospaced())
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.primary.opacity(0.05))
                    )
                Text("Swap lives on the VM volume. A restart resets it; quitting heavy apps (Blender, browsers, local models) keeps it small.")
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct UnreadableCard: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                CardTitle(title: "Folders the scan couldn't open",
                          subtitle: state.root == nil ? "Run a scan first" : "\(state.unreadable.count) folders",
                          symbol: "lock")
                if !state.unreadable.isEmpty {
                    Text(state.hasFullDiskAccess
                         ? "These are protected by macOS itself. That's normal."
                         : "Turn on Full Disk Access to see most of these.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    DisclosureGroup("Show folders") {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(Array(state.unreadable.prefix(150)), id: \.self) { p in
                                Text(Paths.pretty(p))
                                    .font(.caption.monospaced())
                                    .textSelection(.enabled)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                            if state.unreadable.count > 150 {
                                Text("\u{2026}and \(state.unreadable.count - 150) more")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
    }
}
