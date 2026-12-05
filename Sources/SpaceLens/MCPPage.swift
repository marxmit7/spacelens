import SwiftUI

struct ToolInfo: Identifiable {
    let name: String
    let detail: String
    var id: String { name }
}

struct MCPPageView: View {
    @EnvironmentObject var state: AppState

    private var tools: [ToolInfo] {
        MCPServer.toolDefinitions.map { t in
            ToolInfo(name: (t["name"] as? String) ?? "", detail: (t["description"] as? String) ?? "")
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                PageHeader(title: "Connect to AI",
                           subtitle: "Give Claude the SpaceLens tools so it can find and clear space for you.",
                           symbol: "link",
                           colors: Theme.brand)

                MCPHeroCard()

                VStack(alignment: .leading, spacing: 10) {
                    Text("APPS").font(.caption.weight(.semibold)).foregroundColor(.secondary)
                    ClientToggleRow(
                        symbol: "desktopcomputer",
                        colors: [Color.orange, Color.pink],
                        title: "Claude Desktop",
                        detail: state.mcpDesktopAvailable
                            ? "Adds SpaceLens to claude_desktop_config.json (a .bak backup is kept). Restart Claude after switching."
                            : "Claude Desktop wasn't found, but switching on still writes its config.",
                        isOn: Binding(get: { state.mcpDesktopOn }, set: { state.setMCPDesktop($0) }),
                        working: state.mcpWorking
                    )
                    ClientToggleRow(
                        symbol: "terminal.fill",
                        colors: [Color.teal, Color.blue],
                        title: "Claude Code",
                        detail: state.mcpCodeAvailable
                            ? "Registers SpaceLens for all projects (user scope) with the claude CLI."
                            : "Claude Code wasn't found on this Mac.",
                        isOn: Binding(get: { state.mcpCodeOn }, set: { state.setMCPCode($0) }),
                        working: state.mcpWorking
                    )
                    .disabled(!state.mcpCodeAvailable && !state.mcpCodeOn)
                }

                HStack(alignment: .top, spacing: 18) {
                    Card {
                        VStack(alignment: .leading, spacing: 10) {
                            CardTitle(title: "Claude Code command", subtitle: "Same as the switch, if you prefer Terminal", symbol: "terminal")
                            CodeBlock(text: MCPInstaller.claudeCodeCommand, state: state)
                        }
                    }
                    Card {
                        VStack(alignment: .leading, spacing: 10) {
                            CardTitle(title: "Other MCP apps", subtitle: "Cursor, VS Code, Windsurf\u{2026}", symbol: "curlybraces")
                            CodeBlock(text: MCPInstaller.configSnippet, state: state)
                        }
                    }
                }

                Card {
                    VStack(alignment: .leading, spacing: 4) {
                        CardTitle(title: "Tools Claude gets", symbol: "wrench.and.screwdriver")
                            .padding(.bottom, 8)
                        ForEach(tools) { t in
                            HStack(alignment: .top, spacing: 12) {
                                Text(t.name)
                                    .font(.callout.monospaced().weight(.semibold))
                                    .foregroundColor(.accentColor)
                                    .frame(width: 170, alignment: .leading)
                                Text(t.detail)
                                    .font(.callout)
                                    .foregroundColor(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .padding(.vertical, 6)
                            Divider().opacity(0.5)
                        }
                    }
                }

                Card(tint: [Color.orange, Color.yellow]) {
                    HStack(alignment: .top, spacing: 12) {
                        GradientTile(symbol: "lock.shield.fill", colors: [Color.orange, Color.red], size: 34)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Let Claude see all of System Data").font(.headline)
                            Text("When Claude starts the server, macOS checks Claude's permissions, not SpaceLens's. Add the Claude app to Full Disk Access too, otherwise scans skip protected folders.")
                                .font(.callout)
                                .foregroundColor(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            Button("Open Full Disk Access Settings") { Permissions.openFullDiskAccessSettings() }
                                .padding(.top, 4)
                        }
                    }
                }
            }
            .padding(28)
            .frame(maxWidth: 1000)
            .frame(maxWidth: .infinity)
        }
        .onAppear { state.refreshMCPStatus() }
    }
}

struct MCPHeroCard: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        Card(tint: state.mcpEnabled ? Theme.brand : nil) {
            HStack(spacing: 18) {
                ZStack {
                    Circle()
                        .fill(state.mcpEnabled ? Color.green.opacity(0.15) : Color.primary.opacity(0.06))
                        .frame(width: 64, height: 64)
                    Image(systemName: state.mcpEnabled ? "bolt.horizontal.circle.fill" : "bolt.horizontal.circle")
                        .font(.system(size: 30, weight: .semibold))
                        .foregroundColor(state.mcpEnabled ? Color.green : Color.secondary)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(state.mcpEnabled ? "MCP is on" : "MCP is off")
                        .font(.system(size: 22, weight: .bold, design: .rounded))
                    Text(state.mcpEnabled
                         ? "Ask Claude \u{201C}what's filling my disk?\u{201D} or \u{201C}clear my safe caches\u{201D}. Restart Claude if you just switched it on."
                         : "Switch on to install SpaceLens as an MCP server in every Claude app on this Mac.")
                        .font(.callout)
                        .foregroundColor(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 12)
                Toggle("MCP", isOn: Binding(get: { state.mcpEnabled }, set: { state.setMCP($0) }))
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .controlSize(.large)
                    .disabled(state.mcpWorking)
            }
        }
    }
}

struct ClientToggleRow: View {
    let symbol: String
    let colors: [Color]
    let title: String
    let detail: String
    let isOn: Binding<Bool>
    let working: Bool

    var body: some View {
        HStack(spacing: 14) {
            GradientTile(symbol: symbol, colors: colors, size: 38)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(title).font(.headline)
                    Chip(text: isOn.wrappedValue ? "On" : "Off",
                         color: isOn.wrappedValue ? Color.green : Color.secondary)
                }
                Text(detail)
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            if working {
                ProgressView().controlSize(.small)
            }
            Toggle(title, isOn: isOn)
                .toggleStyle(.switch)
                .labelsHidden()
                .disabled(working)
        }
        .padding(16)
        .background(CardBackground(tint: nil))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06))
        )
    }
}

struct CodeBlock: View {
    let text: String
    let state: AppState

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Text(text)
                .font(.caption.monospaced())
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                state.copyText(text)
            } label: {
                Image(systemName: "doc.on.doc")
            }
            .buttonStyle(.borderless)
            .help("Copy")
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(0.06))
        )
    }
}
