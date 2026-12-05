import SwiftUI
import AppKit

// MARK: - Theme

enum Theme {
    static let palette: [Color] = [.blue, .purple, .pink, .orange, .teal, .green, .indigo, .yellow]
    static let cardRadius: CGFloat = 16
    static let brand: [Color] = [Color.purple, Color.blue]

    static func color(_ i: Int) -> Color {
        i < palette.count ? palette[i] : Color.gray
    }

    static func usageColors(_ fraction: Double) -> [Color] {
        if fraction > 0.9 { return [Color.orange, Color.red] }
        if fraction > 0.75 { return [Color.yellow, Color.orange] }
        return [Color.teal, Color.blue]
    }

    static func fileSymbol(_ path: String) -> String {
        switch (path as NSString).pathExtension.lowercased() {
        case "mov", "mp4", "mkv", "m4v", "avi", "webm": return "film"
        case "wav", "mp3", "aif", "aiff", "flac", "m4a": return "waveform"
        case "dmg", "iso", "zip", "tar", "gz", "xz", "7z", "rar", "pkg", "xip": return "archivebox"
        case "gguf", "safetensors", "bin", "pt", "pth", "ckpt", "onnx", "mlmodel", "npz", "h5": return "cpu"
        case "raw", "img", "qcow2", "vmdk", "sparseimage", "sparsebundle": return "externaldrive"
        case "blend", "blend1": return "cube"
        case "jpg", "jpeg", "png", "heic", "tif", "tiff", "psd", "exr": return "photo"
        default: return "doc"
        }
    }

    static func fileColor(_ path: String) -> Color {
        switch fileSymbol(path) {
        case "film": return .pink
        case "waveform": return .orange
        case "archivebox": return .brown
        case "cpu": return .purple
        case "externaldrive": return .indigo
        case "cube": return .orange
        case "photo": return .teal
        default: return .blue
        }
    }
}

// MARK: - Building blocks

struct Card<Content: View>: View {
    let content: Content
    var tint: [Color]? = nil

    init(tint: [Color]? = nil, @ViewBuilder content: () -> Content) {
        self.tint = tint
        self.content = content()
    }

    var body: some View {
        content
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(CardBackground(tint: tint))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.06))
            )
            .shadow(color: Color.black.opacity(0.06), radius: 12, x: 0, y: 4)
    }
}

struct CardBackground: View {
    let tint: [Color]?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
            if let tint = tint {
                RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                    .fill(LinearGradient(colors: tint.map { $0.opacity(0.13) },
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
            }
        }
    }
}

struct CardTitle: View {
    let title: String
    var subtitle: String? = nil
    var symbol: String? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            if let symbol = symbol {
                Image(systemName: symbol).foregroundColor(.secondary)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                if let subtitle = subtitle {
                    Text(subtitle).font(.caption).foregroundColor(.secondary)
                }
            }
        }
    }
}

struct RingGauge: View {
    let fraction: Double
    var lineWidth: CGFloat = 14
    var colors: [Color] = [Color.teal, Color.blue]

    var body: some View {
        ZStack {
            Circle()
                .stroke(Color.primary.opacity(0.08), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: CGFloat(min(max(fraction, 0), 1)))
                .stroke(
                    AngularGradient(gradient: Gradient(colors: colors), center: .center),
                    style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
        }
    }
}

struct Segment: Identifiable {
    let id = UUID()
    let node: FolderNode?
    let label: String
    let size: Int64
    let color: Color
}

enum Breakdown {
    static func segments(of node: FolderNode, count: Int = 7, name: (FolderNode) -> String) -> [Segment] {
        let kids = node.children.filter { $0.size > 0 }
        var segs: [Segment] = []
        for (i, k) in kids.prefix(count).enumerated() {
            segs.append(Segment(node: k, label: name(k), size: k.size, color: Theme.color(i)))
        }
        let rest = kids.dropFirst(count).reduce(Int64(0)) { $0 + $1.size }
        if rest > 0 {
            segs.append(Segment(node: nil, label: "Everything else", size: rest, color: Color.gray.opacity(0.55)))
        }
        return segs
    }
}

struct SegmentBar: View {
    let segments: [Segment]
    let total: Int64
    var height: CGFloat = 14

    var body: some View {
        GeometryReader { g in
            HStack(spacing: 2) {
                ForEach(segments) { s in
                    Rectangle()
                        .fill(s.color.gradient)
                        .frame(width: width(of: s, in: g.size.width))
                }
                Spacer(minLength: 0)
            }
        }
        .frame(height: height)
        .background(Color.primary.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: height / 2, style: .continuous))
    }

    private func width(of s: Segment, in full: CGFloat) -> CGFloat {
        guard total > 0 else { return 0 }
        let gaps = CGFloat(max(segments.count - 1, 0)) * 2
        let w = (full - gaps) * CGFloat(Double(s.size) / Double(total))
        return max(2, w)
    }
}

struct SizeBar: View {
    let fraction: Double
    var color: Color = .accentColor

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.07))
                Capsule()
                    .fill(color.gradient)
                    .frame(width: max(3, g.size.width * CGFloat(min(max(fraction, 0), 1))))
            }
        }
    }
}

struct IconTile: View {
    let symbol: String
    let color: Color
    var size: CGFloat = 30

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.46, weight: .semibold))
            .foregroundColor(color)
            .frame(width: size, height: size)
            .background(
                RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                    .fill(color.opacity(0.15))
            )
    }
}

struct Chip: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .foregroundColor(color)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Capsule().fill(color.opacity(0.14)))
    }
}

struct Stat: View {
    let label: String
    let value: String
    var color: Color = .primary

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label.uppercased())
                .font(.caption2.weight(.semibold))
                .foregroundColor(.secondary)
            Text(value)
                .font(.system(.title3, design: .rounded).weight(.semibold))
                .foregroundColor(color)
        }
    }
}

struct EmptyStateView: View {
    let symbol: String
    let title: String
    let message: String

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 42, weight: .light))
                .foregroundColor(.secondary)
            Text(title).font(.title3.weight(.semibold))
            Text(message)
                .font(.callout)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 380)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(40)
    }
}

// MARK: - Overlays

struct BusyOverlay: View {
    let message: String

    var body: some View {
        ZStack {
            Color.black.opacity(0.18).ignoresSafeArea()
            VStack(spacing: 12) {
                ProgressView().controlSize(.large)
                Text(message).font(.callout)
            }
            .padding(28)
            .background(.regularMaterial)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .shadow(color: Color.black.opacity(0.15), radius: 20, x: 0, y: 8)
        }
    }
}

struct Toast: View {
    let message: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.circle.fill").foregroundColor(.green)
            Text(message).font(.callout)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.regularMaterial)
        .clipShape(Capsule())
        .shadow(color: Color.black.opacity(0.12), radius: 12, x: 0, y: 4)
        .padding(.bottom, 24)
    }
}

struct FDABanner: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        HStack(spacing: 12) {
            IconTile(symbol: "lock.shield.fill", color: .orange, size: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text("Full Disk Access is off").font(.headline)
                Text("Without it macOS hides much of \u{201C}System Data\u{201D}. Switch SpaceLens on in Settings, then quit and reopen.")
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Button("Open Settings") { Permissions.openFullDiskAccessSettings() }
                .buttonStyle(.borderedProminent)
                .tint(.orange)
            Button("Recheck") { state.recheckAccess() }
            Button {
                state.fdaBannerDismissed = true
            } label: {
                Image(systemName: "xmark")
            }
            .buttonStyle(.borderless)
            .help("Hide")
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.orange.opacity(0.10))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.orange.opacity(0.25))
        )
    }
}

// MARK: - Scan progress

struct ScanProgressCard: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        Card {
            HStack(spacing: 22) {
                ZStack {
                    if let f = state.progressFraction {
                        RingGauge(fraction: f, lineWidth: 10, colors: [Color.blue, Color.purple])
                        Text(Fmt.percentWhole(f))
                            .font(.system(.title3, design: .rounded).weight(.bold))
                    } else {
                        ProgressView().controlSize(.large)
                    }
                }
                .frame(width: 84, height: 84)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Scanning \(state.scope.title)\u{2026}").font(.title3.weight(.semibold))
                    Text(state.progressText).font(.body.monospacedDigit())
                    Text(state.progressPath)
                        .font(.caption.monospaced())
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer()
                Button("Stop") { state.stopScan() }
                    .controlSize(.large)
            }
        }
    }
}

// MARK: - Actions

struct ItemMenu: View {
    let state: AppState
    let items: [DeleteItem]
    var openAction: (() -> Void)? = nil

    var body: some View {
        if let openAction = openAction {
            Button("Open") { openAction() }
            Divider()
        }
        Button("Reveal in Finder") { state.reveal(items.map { $0.path }) }
        Button("Copy Path") { state.copyPaths(items.map { $0.path }) }
        Divider()
        Button("Move to Trash") { state.requestDelete(items, mode: .trash) }
        Button("Delete Permanently\u{2026}") { state.requestDelete(items, mode: .permanent) }
    }
}

struct ActionBar: View {
    let state: AppState
    let items: [DeleteItem]
    let hint: String

    private var total: Int64 { items.reduce(Int64(0)) { $0 + $1.size } }

    var body: some View {
        HStack(spacing: 10) {
            if items.isEmpty {
                Label(hint, systemImage: "cursorarrow.click")
                    .font(.callout)
                    .foregroundColor(.secondary)
            } else {
                Text("\(items.count) selected").font(.callout.weight(.semibold))
                Text(Fmt.bytes(total)).font(.callout.monospacedDigit()).foregroundColor(.secondary)
            }
            Spacer()
            Group {
                Button {
                    state.reveal(items.map { $0.path })
                } label: {
                    Label("Reveal", systemImage: "magnifyingglass")
                }
                Button {
                    state.copyPaths(items.map { $0.path })
                } label: {
                    Label("Copy Path", systemImage: "doc.on.doc")
                }
                Button {
                    state.requestDelete(items, mode: .trash)
                } label: {
                    Label("Move to Trash", systemImage: "trash")
                }
                Button(role: .destructive) {
                    state.requestDelete(items, mode: .permanent)
                } label: {
                    Label("Delete", systemImage: "xmark.bin.fill")
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
            }
            .disabled(items.isEmpty)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .background(.bar)
        .overlay(Divider(), alignment: .top)
    }
}


// MARK: - Branding & headers

struct GradientTile: View {
    let symbol: String
    let colors: [Color]
    var size: CGFloat = 44

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.44, weight: .semibold))
            .foregroundColor(.white)
            .frame(width: size, height: size)
            .background(
                RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
                    .fill(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
            )
            .shadow(color: (colors.last ?? Color.blue).opacity(0.35), radius: 6, x: 0, y: 3)
    }
}

struct PageHeader<Trailing: View>: View {
    let title: String
    let subtitle: String
    let symbol: String
    let colors: [Color]
    let trailing: Trailing

    init(title: String, subtitle: String, symbol: String, colors: [Color],
         @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.subtitle = subtitle
        self.symbol = symbol
        self.colors = colors
        self.trailing = trailing()
    }

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            GradientTile(symbol: symbol, colors: colors, size: 46)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 26, weight: .bold, design: .rounded))
                if !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.callout)
                        .foregroundColor(.secondary)
                        .lineLimit(2)
                }
            }
            Spacer(minLength: 12)
            trailing
        }
    }
}

extension PageHeader where Trailing == EmptyView {
    init(title: String, subtitle: String, symbol: String, colors: [Color]) {
        self.init(title: title, subtitle: subtitle, symbol: symbol, colors: colors) { EmptyView() }
    }
}

struct BrandHeader: View {
    var body: some View {
        HStack(spacing: 10) {
            GradientTile(symbol: "chart.pie.fill", colors: Theme.brand, size: 34)
            VStack(alignment: .leading, spacing: 0) {
                Text("SpaceLens").font(.system(size: 16, weight: .bold, design: .rounded))
                Text("Disk space, explained").font(.caption).foregroundColor(.secondary)
            }
            Spacer(minLength: 0)
        }
    }
}

// MARK: - MCP switch

struct MCPMasterSwitch: View {
    @ObservedObject var state: AppState
    var showLabel = true

    private var binding: Binding<Bool> {
        Binding(get: { state.mcpEnabled }, set: { state.setMCP($0) })
    }

    var body: some View {
        HStack(spacing: 7) {
            if state.mcpWorking {
                ProgressView().controlSize(.small)
            } else {
                Circle()
                    .fill(state.mcpEnabled ? Color.green : Color.secondary.opacity(0.45))
                    .frame(width: 7, height: 7)
            }
            if showLabel {
                Text("MCP").font(.callout.weight(.semibold))
            }
            Toggle("MCP", isOn: binding)
                .toggleStyle(.switch)
                .labelsHidden()
                .controlSize(.small)
                .disabled(state.mcpWorking)
        }
        .help(state.mcpEnabled
              ? "Claude can use SpaceLens tools. Switch off to remove them."
              : "Switch on to install SpaceLens as an MCP server for Claude.")
    }
}
