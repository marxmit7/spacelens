import SwiftUI

struct CleanupView: View {
    @EnvironmentObject var state: AppState

    private var reviewTotal: Int64 {
        state.cleanupTargets.filter { $0.level != .safe }.reduce(Int64(0)) { $0 + ($1.size ?? 0) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                PageHeader(title: "Quick Cleanup",
                           subtitle: "Known space hogs on this Mac, biggest first.",
                           symbol: "sparkles",
                           colors: [Color.green, Color.teal])
                Card(tint: [Color.green, Color.teal]) {
                    HStack(spacing: 28) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Safe to clear").font(.caption.weight(.semibold)).foregroundColor(.secondary)
                            Text(Fmt.bytes(state.reclaimableSafe))
                                .font(.system(size: 34, weight: .bold, design: .rounded))
                                .foregroundColor(.green)
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Worth a look").font(.caption.weight(.semibold)).foregroundColor(.secondary)
                            Text(Fmt.bytes(reviewTotal))
                                .font(.system(size: 34, weight: .bold, design: .rounded))
                                .foregroundColor(.orange)
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 6) {
                            HStack(spacing: 6) {
                                Chip(text: SafetyLevel.safe.label, color: .green)
                                Chip(text: SafetyLevel.review.label, color: .orange)
                                Chip(text: SafetyLevel.caution.label, color: .red)
                            }
                            HStack(spacing: 8) {
                                if state.cleanupLoading { ProgressView().controlSize(.small) }
                                Button {
                                    state.refreshCleanup()
                                } label: {
                                    Label("Refresh", systemImage: "arrow.clockwise")
                                }
                            }
                        }
                    }
                }

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 340), spacing: 16)], alignment: .leading, spacing: 16) {
                    ForEach(state.cleanupTargets) { t in
                        CleanupCard(state: state, target: t)
                    }
                }
            }
            .padding(28)
        }
    }
}

struct CleanupCard: View {
    @ObservedObject var state: AppState
    let target: CleanupTarget

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top, spacing: 12) {
                    GradientTile(symbol: CleanupCard.symbol(for: target.path),
                                 colors: [target.level.color.opacity(0.75), target.level.color],
                                 size: 40)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(target.title).font(.headline).lineLimit(1)
                        Chip(text: target.level.label, color: target.level.color)
                    }
                    Spacer(minLength: 8)
                    Text(target.size.map { Fmt.bytes($0) } ?? "\u{2026}")
                        .font(.system(.title2, design: .rounded).weight(.bold))
                }
                Text(target.detail)
                    .font(.callout)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(Paths.pretty(target.path))
                    .font(.caption.monospaced())
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let tip = target.tip {
                    HStack(spacing: 6) {
                        Image(systemName: "terminal").font(.caption).foregroundColor(.secondary)
                        Text(tip)
                            .font(.caption.monospaced())
                            .textSelection(.enabled)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                        Button {
                            state.copyText(tip)
                        } label: {
                            Image(systemName: "doc.on.doc")
                        }
                        .buttonStyle(.borderless)
                        .help("Copy command")
                    }
                    .padding(8)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.primary.opacity(0.05))
                    )
                }
                Spacer(minLength: 0)
                HStack(spacing: 8) {
                    Button {
                        state.reveal([target.path])
                    } label: {
                        Label("Reveal", systemImage: "magnifyingglass")
                    }
                    Spacer()
                    CleanActions(state: state, target: target)
                }
            }
        }
    }

    static func symbol(for path: String) -> String {
        let p = path.lowercased()
        if p.hasSuffix("/.trash") { return "trash.fill" }
        if p.contains("xcode") || p.contains("coresimulator") { return "hammer.fill" }
        if p.contains("docker") || p.contains("orbstack") { return "shippingbox.fill" }
        if p.contains("ollama") || p.contains("lmstudio") { return "brain" }
        if p.hasSuffix("/.cache") { return "cpu" }
        if p.contains("npm") || p.contains("bun") || p.contains("pnpm") || p.contains("gradle")
            || p.contains("cargo") || p.contains("rustup") { return "cube.box.fill" }
        if p.contains("mobilesync") || p.contains("iphone") { return "iphone" }
        if p.contains("/logs") { return "doc.text.fill" }
        if p.contains("mail") { return "envelope.fill" }
        if p.contains("messages") { return "message.fill" }
        if p.hasSuffix("/downloads") { return "arrow.down.circle.fill" }
        if p.hasSuffix("/movies") { return "film.fill" }
        if p.hasSuffix("/vm") { return "memorychip" }
        if p.hasSuffix("/folders") { return "clock.arrow.circlepath" }
        if p.contains("/code/") || p.contains("/cursor/") { return "chevron.left.forwardslash.chevron.right" }
        if p.contains("hyperframes") { return "sparkles" }
        if p.contains("caches") { return "archivebox.fill" }
        return "folder.fill"
    }
}

struct CleanActions: View {
    @ObservedObject var state: AppState
    let target: CleanupTarget

    var body: some View {
        if target.mode == .contents {
            if target.allowTrash {
                Menu {
                    Button("Delete contents permanently\u{2026}") { state.requestCleanup(target, mode: .permanent) }
                    Button("Move contents to Trash\u{2026}") { state.requestCleanup(target, mode: .trash) }
                } label: {
                    Label("Clean", systemImage: "sparkles")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Capsule().fill(target.level.color.opacity(0.15)))
            } else {
                Button {
                    state.requestCleanup(target, mode: .permanent)
                } label: {
                    Label("Empty", systemImage: "trash")
                }
                .buttonStyle(.borderedProminent)
                .tint(target.level.color)
            }
        } else {
            Text("Clean from the app or Terminal")
                .font(.caption)
                .foregroundColor(.secondary)
        }
    }
}
