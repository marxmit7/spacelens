import SwiftUI
import AppKit

// Note: no @State anywhere. In newer SDKs @State is a macro whose plugin only
// ships with full Xcode, so all view state lives in AppState instead.

struct RootView: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        NavigationSplitView {
            Sidebar()
                .navigationSplitViewColumnWidth(min: 220, ideal: 240, max: 300)
        } detail: {
            DetailRouter()
                .toolbar {
                    ToolbarItemGroup(placement: .primaryAction) {
                        MCPMasterSwitch(state: state)
                            .padding(.horizontal, 6)
                        ScopeMenu(state: state)
                        ScanButton(state: state)
                    }
                }
        }
        .modifier(AlertsModifier(state: state))
        .overlay(alignment: .bottom) {
            if !state.statusMessage.isEmpty {
                Toast(message: state.statusMessage)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .overlay {
            if let msg = state.busyMessage {
                BusyOverlay(message: msg)
            }
        }
        .animation(.easeInOut(duration: 0.25), value: state.statusMessage)
    }
}

// MARK: - Sidebar

struct Sidebar: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        List(selection: $state.section) {
            Section("SpaceLens") {
                ForEach(AppSection.allCases) { s in
                    Label(s.title, systemImage: s.symbol)
                        .badge(state.badge(for: s))
                        .tag(s)
                }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .top) {
            BrandHeader()
                .padding(.horizontal, 16)
                .padding(.top, 6)
                .padding(.bottom, 4)
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 8) {
                SidebarMCPRow()
                SidebarDiskCard()
            }
            .padding(12)
        }
    }
}

struct SidebarDiskCard: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        if let d = state.disk {
            HStack(spacing: 12) {
                ZStack {
                    RingGauge(fraction: d.fractionUsed, lineWidth: 5, colors: Theme.usageColors(d.fractionUsed))
                    Image(systemName: "internaldrive.fill")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                }
                .frame(width: 36, height: 36)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Macintosh HD").font(.caption).foregroundColor(.secondary)
                    Text("\(Fmt.bytes(d.available)) free")
                        .font(.callout.weight(.semibold))
                        .foregroundColor(d.available < 10_000_000_000 ? Color.red : Color.primary)
                    Text("of \(Fmt.bytes(d.total))").font(.caption2).foregroundColor(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.primary.opacity(0.05))
            )
        }
    }
}

struct SidebarMCPRow: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        HStack(spacing: 10) {
            GradientTile(symbol: "link", colors: state.mcpEnabled ? Theme.brand : [Color.gray, Color.gray], size: 26)
            VStack(alignment: .leading, spacing: 0) {
                Text("Claude MCP").font(.callout.weight(.semibold))
                Text(state.mcpEnabled ? "Tools available" : "Off")
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }
            Spacer(minLength: 0)
            MCPMasterSwitch(state: state, showLabel: false)
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.primary.opacity(0.05))
        )
    }
}

// MARK: - Detail

struct DetailRouter: View {
    @EnvironmentObject var state: AppState

    private var current: AppSection { state.section ?? .overview }

    var body: some View {
        Group {
            switch current {
            case .overview: OverviewView()
            case .folders: FoldersView()
            case .largest: LargestFilesView()
            case .cleanup: CleanupView()
            case .system: SystemDataView()
            case .mcp: MCPPageView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
        .navigationTitle(current.title)
        .navigationSubtitle(state.subtitle)
    }
}

// MARK: - Toolbar

struct ScopeMenu: View {
    @ObservedObject var state: AppState

    var body: some View {
        Menu {
            Button {
                state.setScope(.disk)
            } label: {
                Label("Whole Disk (includes System Data)", systemImage: "internaldrive")
            }
            Button {
                state.setScope(.home)
            } label: {
                Label("Home Folder", systemImage: "house")
            }
            Divider()
            Button {
                state.chooseFolder()
            } label: {
                Label("Choose Folder\u{2026}", systemImage: "folder.badge.plus")
            }
        } label: {
            Label(state.scope.title, systemImage: "scope")
                .labelStyle(.titleAndIcon)
        }
        .help("What to scan")
        .disabled(state.isScanning)
    }
}

struct ScanButton: View {
    @ObservedObject var state: AppState

    var body: some View {
        if state.isScanning {
            Button { state.stopScan() } label: {
                Label("Stop", systemImage: "stop.circle.fill").labelStyle(.titleAndIcon)
            }
        } else {
            Button { state.scan() } label: {
                Label("Scan", systemImage: "arrow.clockwise").labelStyle(.titleAndIcon)
            }
        }
    }
}

// MARK: - Alerts

struct AlertsModifier: ViewModifier {
    @ObservedObject var state: AppState

    private var pendingShown: Binding<Bool> {
        Binding(get: { state.pendingDelete != nil }, set: { if !$0 { state.pendingDelete = nil } })
    }

    private var alertShown: Binding<Bool> {
        Binding(get: { state.alert != nil }, set: { if !$0 { state.alert = nil } })
    }

    private var pendingTitle: String { state.pendingDelete?.title ?? "Delete?" }
    private var alertTitle: String { state.alert?.title ?? "" }

    func body(content: Content) -> some View {
        content
            .alert(pendingTitle, isPresented: pendingShown, presenting: state.pendingDelete) { (p: PendingDelete) in
                Button(p.confirmLabel, role: .destructive) { state.performDelete(p) }
                Button("Cancel", role: .cancel) {}
            } message: { (p: PendingDelete) in
                Text(p.message)
            }
            .background(
                Color.clear
                    .alert(alertTitle, isPresented: alertShown, presenting: state.alert) { (a: AlertInfo) in
                        if !a.adminItems.isEmpty {
                            Button("Delete as Administrator\u{2026}", role: .destructive) {
                                state.deleteAsAdmin(a.adminItems)
                            }
                        }
                        Button("OK", role: .cancel) {}
                    } message: { (a: AlertInfo) in
                        Text(a.message)
                    }
            )
    }
}
