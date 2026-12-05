import SwiftUI
import AppKit

enum ScanScope: Equatable {
    case disk, home, custom(String)

    var path: String {
        switch self {
        case .disk:
            return FileManager.default.fileExists(atPath: Paths.dataVolume) ? Paths.dataVolume : "/"
        case .home:
            return Paths.home
        case .custom(let p):
            return p
        }
    }

    var title: String {
        switch self {
        case .disk: return "Whole Disk"
        case .home: return "Home Folder"
        case .custom(let p): return (p as NSString).lastPathComponent
        }
    }
}

struct PendingDelete: Identifiable {
    let id = UUID()
    let items: [DeleteItem]
    let mode: DeleteMode
    let title: String
    let message: String
    var cleanupTarget: String? = nil

    var confirmLabel: String { mode == .trash ? "Move to Trash" : "Delete Permanently" }
}

struct AlertInfo: Identifiable {
    let id = UUID()
    let title: String
    let message: String
    var adminItems: [DeleteItem] = []
}

enum AppSection: String, CaseIterable, Identifiable, Hashable {
    case overview, folders, largest, cleanup, system, mcp

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: return "Overview"
        case .folders: return "Folders"
        case .largest: return "Largest Files"
        case .cleanup: return "Quick Cleanup"
        case .system: return "System Data"
        case .mcp: return "Connect to AI"
        }
    }

    var symbol: String {
        switch self {
        case .overview: return "chart.pie"
        case .folders: return "folder"
        case .largest: return "doc.text.magnifyingglass"
        case .cleanup: return "sparkles"
        case .system: return "gearshape.2"
        case .mcp: return "link"
        }
    }
}

final class AppState: ObservableObject {
    // Scan
    @Published var scope: ScanScope = .disk
    @Published var isScanning = false
    @Published var progressText = ""
    @Published var progressPath = ""
    @Published var progressFraction: Double?
    @Published var root: FolderNode?
    @Published var current: FolderNode?
    @Published var selection = Set<UUID>()
    @Published var largeFiles: [LargeFile] = []
    @Published var unreadable: [String] = []
    @Published var lastScanInfo = ""
    @Published var statusMessage = "" {
        didSet {
            guard !statusMessage.isEmpty else { return }
            let m = statusMessage
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
                if self?.statusMessage == m { self?.statusMessage = "" }
            }
        }
    }
    @Published var scannedScope: ScanScope?
    /// Bumped whenever the (non-published) tree is mutated.
    @Published var tick = 0

    // UI
    @Published var hasFullDiskAccess = true
    @Published var pendingDelete: PendingDelete?
    @Published var alert: AlertInfo?
    @Published var busyMessage: String?
    // View state lives here: @State is a macro in newer SDKs and the
    // Command Line Tools don't ship its plugin.
    @Published var selectedTab = 0
    @Published var largeSelection = Set<UUID>()
    @Published var confirmSnapshots = false
    @Published var fdaBannerDismissed = false
    @Published var section: AppSection? = .overview
    @Published var hotspots: [FolderNode] = []
    @Published var mcpDesktopOn = false
    @Published var mcpCodeOn = false
    @Published var mcpDesktopAvailable = false
    @Published var mcpCodeAvailable = false
    @Published var mcpWorking = false

    // Cleanup + system
    @Published var cleanupTargets: [CleanupTarget] = []
    @Published var cleanupLoading = false
    @Published var disk: DiskInfo?
    @Published var volumes: [APFSVolume] = []
    @Published var snapshots: [String] = []
    @Published var swapUsage = ""

    private var scanner: DiskScanner?
    private var timer: Timer?
    private var scanningScope: ScanScope = .disk
    private var activeObserver: Any?

    init() {
        hasFullDiskAccess = Permissions.hasFullDiskAccess()
        activeObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            self?.hasFullDiskAccess = Permissions.hasFullDiskAccess()
            self?.refreshDisk()
        }
        refreshDisk()
        refreshSystemInfo()
        refreshCleanup()
        applyMCPDefaults()
    }

    var dataVolume: APFSVolume? { volumes.first(where: { $0.isData }) }

    var showFDABanner: Bool { !hasFullDiskAccess && !fdaBannerDismissed }

    /// Space in "safe to clear" quick-cleanup targets.
    var reclaimableSafe: Int64 {
        cleanupTargets
            .filter { $0.level == .safe && $0.mode == .contents }
            .reduce(Int64(0)) { $0 + ($1.size ?? 0) }
    }

    var subtitle: String {
        if isScanning { return "Scanning \(scope.title)\u{2026}" }
        return lastScanInfo
    }

    func badge(for s: AppSection) -> Text? {
        switch s {
        case .overview:
            return nil
        case .folders:
            return root.map { Text(Fmt.bytes($0.size)) }
        case .largest:
            return largeFiles.isEmpty ? nil : Text("\(largeFiles.count)")
        case .cleanup:
            return reclaimableSafe > 0 ? Text(Fmt.bytes(reclaimableSafe)) : nil
        case .system:
            return snapshots.isEmpty ? nil : Text("\(snapshots.count)")
        case .mcp:
            return mcpEnabled ? Text("On") : nil
        }
    }

    var mcpEnabled: Bool { mcpDesktopOn || mcpCodeOn }

    func refreshMCPStatus() {
        mcpDesktopOn = MCPInstaller.isEnabledInClaudeDesktop()
        mcpCodeOn = MCPInstaller.isEnabledInClaudeCode()
        mcpDesktopAvailable = MCPInstaller.claudeDesktopAvailable
        mcpCodeAvailable = MCPInstaller.claudeCodeAvailable
    }

    /// Master switch: turns SpaceLens on/off in every MCP client found on this Mac.
    func setMCP(_ on: Bool) {
        var targets: [String] = []
        if mcpDesktopAvailable || on == false { targets.append("desktop") }
        if mcpCodeAvailable { targets.append("code") }
        if targets.isEmpty { targets = ["desktop"] }
        runMCPChange(targets, on)
    }

    func setMCPDesktop(_ on: Bool) { runMCPChange(["desktop"], on) }
    func setMCPCode(_ on: Bool) { runMCPChange(["code"], on) }

    private static let mcpDefaultKey = "mcpDefaultOnApplied"

    /// MCP is on by default: the first launch switches it on everywhere. After that the
    /// user's choice sticks, and enabled entries are kept pointing at this build.
    func applyMCPDefaults() {
        refreshMCPStatus()
        let d = UserDefaults.standard
        if !d.bool(forKey: Self.mcpDefaultKey) {
            d.set(true, forKey: Self.mcpDefaultKey)
            var targets = ["desktop"]
            if mcpCodeAvailable { targets.append("code") }
            runMCPChange(targets, true, quiet: true)
            return
        }
        var stale: [String] = []
        if mcpDesktopOn && MCPInstaller.desktopCommand() != MCPInstaller.executablePath { stale.append("desktop") }
        if mcpCodeOn && MCPInstaller.codeCommand() != MCPInstaller.executablePath { stale.append("code") }
        if !stale.isEmpty { runMCPChange(stale, true, quiet: true) }
    }

    private func runMCPChange(_ targets: [String], _ on: Bool, quiet: Bool = false) {
        guard !mcpWorking else { return }
        mcpWorking = true
        // Optimistic UI so the switch moves immediately.
        if targets.contains("desktop") { mcpDesktopOn = on }
        if targets.contains("code") { mcpCodeOn = on }
        DispatchQueue.global(qos: .userInitiated).async {
            var messages: [String] = []
            var errors: [String] = []
            for t in targets {
                let r = t == "desktop"
                    ? MCPInstaller.setClaudeDesktop(enabled: on)
                    : MCPInstaller.setClaudeCode(enabled: on)
                if r.ok { messages.append(r.message) } else { errors.append(r.message) }
            }
            DispatchQueue.main.async {
                self.mcpWorking = false
                self.refreshMCPStatus()
                if quiet {
                    if self.mcpEnabled && errors.isEmpty { self.statusMessage = "MCP is on for Claude" }
                } else if !errors.isEmpty {
                    self.alert = AlertInfo(title: on ? "Couldn't turn on MCP everywhere" : "Couldn't turn off MCP everywhere",
                                           message: (errors + messages).joined(separator: "\n\n"))
                } else {
                    self.statusMessage = on
                        ? "MCP on \u{00B7} restart Claude to load SpaceLens"
                        : "MCP off"
                }
            }
        }
    }

    func showInBrowser(_ node: FolderNode) {
        if node.canDrill {
            current = node
            selection = []
        } else if let p = node.parent {
            current = p
            selection = [node.id]
        }
        section = .folders
    }

    /// Deepest folders that still hold >= 1 GB: usually the actionable ones.
    private func computeHotspots() {
        guard let root = root else { hotspots = []; return }
        let threshold: Int64 = 1 << 30
        var out: [FolderNode] = []
        func visit(_ n: FolderNode) {
            let big = n.children.filter { $0.isDirectory && !$0.isSynthetic && $0.size >= threshold }
            if big.isEmpty {
                if n.parent != nil && n.size >= threshold { out.append(n) }
                return
            }
            for k in big { visit(k) }
        }
        visit(root)
        hotspots = Array(out.sorted { $0.size > $1.size }.prefix(12))
    }

    /// Space the Data volume reports as used but no folder scan can see.
    var hiddenBytes: Int64? {
        guard scannedScope == .disk, let root = root, let data = dataVolume else { return nil }
        return max(0, data.used - root.size)
    }

    // MARK: - Scanning

    func setScope(_ s: ScanScope) {
        scope = s
        if !isScanning { scan() }
    }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = URL(fileURLWithPath: Paths.home)
        panel.prompt = "Scan"
        if panel.runModal() == .OK, let url = panel.url {
            setScope(.custom(url.path))
        }
    }

    func scan() {
        guard !isScanning else { return }
        let scanner = DiskScanner()
        self.scanner = scanner
        scanningScope = scope
        let path = scope.path
        isScanning = true
        statusMessage = ""
        root = nil
        current = nil
        selection = []
        largeFiles = []
        progressText = ""
        progressPath = ""
        progressFraction = nil

        let t = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            self?.updateProgress()
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t

        DispatchQueue.global(qos: .userInitiated).async {
            let result = scanner.scan(path: path)
            DispatchQueue.main.async {
                self.finish(result)
            }
        }
    }

    func stopScan() {
        scanner?.progress.cancel()
    }

    private func updateProgress() {
        guard let s = scanner?.progress.snapshot() else { return }
        progressText = "\(Fmt.count(s.files)) files \u{00B7} \(Fmt.bytes(s.bytes))"
        progressPath = Paths.pretty(s.current)
        if scanningScope == .disk {
            let expected = dataVolume?.used ?? disk?.used ?? 0
            progressFraction = expected > 0 ? min(Double(s.bytes) / Double(expected), 1) : nil
        } else {
            progressFraction = nil
        }
    }

    private func finish(_ r: ScanResult) {
        timer?.invalidate()
        timer = nil
        scanner = nil
        isScanning = false
        root = r.root
        current = r.root
        selection = []
        largeFiles = r.largeFiles
        unreadable = r.unreadable
        scannedScope = scanningScope
        computeHotspots()
        var info = r.cancelled ? "Stopped early (partial results). " : ""
        info += "Scanned \(Fmt.count(r.root.fileCount)) files, \(Fmt.bytes(r.root.size)) in \(Int(r.duration.rounded()))s"
        if !r.unreadable.isEmpty { info += " \u{00B7} \(Fmt.count(r.unreadable.count)) folders unreadable" }
        lastScanInfo = info
        tick += 1
        refreshDisk()
        refreshSystemInfo()
        refreshCleanup()
    }

    // MARK: - Navigation

    func open(_ node: FolderNode) {
        guard node.canDrill else { return }
        current = node
        selection = []
    }

    func goUp() {
        guard let cur = current, let p = cur.parent else { return }
        current = p
        selection = [cur.id]
    }

    func go(to node: FolderNode) {
        current = node
        selection = []
    }

    func displayName(_ node: FolderNode) -> String {
        if node.parent == nil {
            switch scannedScope {
            case .some(.disk): return "Macintosh HD"
            case .some(.home): return "Home"
            default: return Paths.pretty(node.path)
            }
        }
        return node.name
    }

    func nodes(for ids: Set<UUID>) -> [FolderNode] {
        current?.children.filter { ids.contains($0.id) && !$0.isSynthetic } ?? []
    }

    // MARK: - Finder helpers

    func reveal(_ paths: [String]) {
        let urls = paths.map { URL(fileURLWithPath: Paths.logical($0)) }
        NSWorkspace.shared.activateFileViewerSelecting(urls)
    }

    func copyPaths(_ paths: [String]) {
        copyText(paths.map { Paths.logical($0) }.joined(separator: "\n"))
    }

    func copyText(_ s: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
        statusMessage = "Copied to clipboard."
    }

    func recheckAccess() {
        hasFullDiskAccess = Permissions.hasFullDiskAccess()
        if !hasFullDiskAccess {
            alert = AlertInfo(title: "Still no Full Disk Access",
                              message: "After switching SpaceLens on in System Settings, quit SpaceLens (Cmd-Q) and open it again - macOS only applies the change on relaunch.")
        }
    }

    // MARK: - Deleting

    func requestDelete(_ items: [DeleteItem], mode: DeleteMode) {
        guard !items.isEmpty else { return }
        let blocked = items.compactMap { it in
            Safety.blockReason(for: it.path).map { "\(Paths.pretty(it.path)): \($0)" }
        }
        if !blocked.isEmpty {
            alert = AlertInfo(title: "SpaceLens won't delete this", message: blocked.prefix(5).joined(separator: "\n"))
            return
        }
        let total = items.reduce(Int64(0)) { $0 + $1.size }
        var msg = items.prefix(6).map { "\u{2022} " + Paths.pretty($0.path) }.joined(separator: "\n")
        if items.count > 6 { msg += "\n\u{2026}and \(items.count - 6) more" }
        msg += "\n\nTotal: " + Fmt.bytes(total)
        let warnings = Set(items.compactMap { Safety.warning(for: $0.path) })
        if !warnings.isEmpty {
            msg += "\n\n\u{26A0}\u{FE0F} " + warnings.sorted().joined(separator: "\n\u{26A0}\u{FE0F} ")
        }
        msg += mode == .trash
            ? "\n\nThe Trash is on the same disk, so empty it to actually get the space back."
            : "\n\nThis can't be undone."
        let noun = items.count == 1 ? "item" : "\(items.count) items"
        pendingDelete = PendingDelete(
            items: items, mode: mode,
            title: mode == .trash ? "Move \(noun) to the Trash?" : "Permanently delete \(noun)?",
            message: msg
        )
    }

    func requestCleanup(_ t: CleanupTarget, mode: DeleteMode) {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: t.path) else {
            alert = AlertInfo(title: "Can't open \(t.title)",
                              message: "SpaceLens couldn't list \(Paths.pretty(t.path)). Turn on Full Disk Access and try again.")
            return
        }
        let items = names.map { DeleteItem(path: t.path + "/" + $0, size: 0) }
        guard !items.isEmpty else {
            statusMessage = "\(t.title) is already empty."
            return
        }
        if let reason = items.compactMap({ Safety.blockReason(for: $0.path) }).first {
            alert = AlertInfo(title: "SpaceLens won't clean this", message: reason)
            return
        }
        var msg = "\(Fmt.count(items.count)) items inside \(Paths.pretty(t.path)), about \(Fmt.bytes(t.size ?? 0)).\n\n\(t.detail)"
        msg += mode == .trash
            ? "\n\nThe Trash is on the same disk, so empty it to actually get the space back."
            : "\n\nThis can't be undone."
        let title = t.allowTrash
            ? "\(mode == .trash ? "Move to Trash" : "Permanently delete") everything in \(t.title)?"
            : "Empty the Trash?"
        pendingDelete = PendingDelete(items: items, mode: mode, title: title, message: msg, cleanupTarget: t.path)
    }

    func performDelete(_ p: PendingDelete) {
        busyMessage = p.mode == .trash ? "Moving to Trash\u{2026}" : "Deleting\u{2026}"
        let items = p.items
        let mode = p.mode
        let target = p.cleanupTarget
        DispatchQueue.global(qos: .userInitiated).async {
            var done: [DeleteItem] = []
            var failed: [DeleteItem] = []
            var errors: [String] = []
            for it in items {
                do {
                    try Deleter.delete(it.path, mode: mode)
                    done.append(it)
                } catch {
                    failed.append(it)
                    errors.append("\(Paths.pretty(it.path)): \(error.localizedDescription)")
                }
            }
            let remaining = target.map { Sizer.quickSize($0) }
            DispatchQueue.main.async {
                self.busyMessage = nil
                if let target = target, let remaining = remaining {
                    self.adjustNode(path: target, newSize: remaining)
                } else {
                    for d in done { self.applyDeletion(d) }
                }
                self.afterChange()
                if !failed.isEmpty {
                    var msg = errors.prefix(6).joined(separator: "\n")
                    if errors.count > 6 { msg += "\n\u{2026}and \(errors.count - 6) more" }
                    msg += "\n\nIf this is a permissions problem, you can delete them permanently with your admin password."
                    self.alert = AlertInfo(
                        title: "\(failed.count) of \(items.count) couldn't be deleted",
                        message: msg,
                        adminItems: failed.filter { Safety.blockReason(for: $0.path) == nil }
                    )
                } else {
                    self.statusMessage = mode == .trash
                        ? "Moved \(done.count) item(s) to the Trash. Empty the Trash to free the space."
                        : "Deleted \(done.count) item(s)."
                }
            }
        }
    }

    func deleteAsAdmin(_ items: [DeleteItem]) {
        busyMessage = "Waiting for administrator password\u{2026}"
        DispatchQueue.global(qos: .userInitiated).async {
            let r = Deleter.deleteAsAdmin(items.map { $0.path })
            DispatchQueue.main.async {
                self.busyMessage = nil
                let fm = FileManager.default
                for it in items where !fm.fileExists(atPath: Paths.logical(it.path)) {
                    self.applyDeletion(it)
                }
                self.afterChange()
                if r.ok {
                    self.statusMessage = "Deleted as administrator."
                } else if r.message != "Cancelled." {
                    self.alert = AlertInfo(title: "Admin delete failed",
                                           message: r.message + "\n\nSome locations are protected by macOS (System Integrity Protection) and can't be deleted by anyone.")
                }
            }
        }
    }

    func deleteAllSnapshots() {
        busyMessage = "Deleting local snapshots\u{2026}"
        DispatchQueue.global(qos: .userInitiated).async {
            let cmd = "for d in $(/usr/bin/tmutil listlocalsnapshotdates / | /usr/bin/grep -E '^[0-9]{4}-'); do /usr/bin/tmutil deletelocalsnapshots \"$d\"; done"
            let r = Shell.runAsAdmin(cmd)
            DispatchQueue.main.async {
                self.busyMessage = nil
                if r.ok {
                    self.statusMessage = "Local Time Machine snapshots deleted."
                } else if r.message != "Cancelled." {
                    self.alert = AlertInfo(title: "Couldn't delete snapshots", message: r.message)
                }
                self.refreshSystemInfo()
                self.refreshDisk()
            }
        }
    }

    // MARK: - Tree bookkeeping

    private func walk(_ path: String) -> (node: FolderNode, complete: Bool)? {
        guard let root = root, let rp = root.rootPath else { return nil }
        let lr = Paths.logical(rp)
        let lp = Paths.logical(path)
        if lp == lr { return (root, true) }
        let prefix = lr.hasSuffix("/") ? lr : lr + "/"
        guard lp.hasPrefix(prefix) else { return nil }
        var n = root
        for comp in lp.dropFirst(prefix.count).split(separator: "/") {
            guard let next = n.children.first(where: { !$0.isSynthetic && $0.name == comp }) else {
                return (n, false)
            }
            n = next
        }
        return (n, true)
    }

    func findNode(_ path: String) -> FolderNode? {
        guard let w = walk(path), w.complete else { return nil }
        return w.node
    }

    private func detach(_ node: FolderNode) {
        guard let parent = node.parent else { return }
        if let cur = current, cur.ancestors.contains(where: { $0 === node }) {
            current = parent
        }
        parent.children.removeAll { $0 === node }
        var a: FolderNode? = parent
        while let x = a {
            x.size -= node.size
            x.fileCount -= node.fileCount
            a = x.parent
        }
    }

    private func applyDeletion(_ item: DeleteItem) {
        if let n = findNode(item.path), n.parent != nil {
            detach(n)
        } else if item.size > 0, let w = walk(item.path) {
            var a: FolderNode? = w.node
            while let x = a {
                x.size -= item.size
                x.fileCount -= 1
                a = x.parent
            }
        }
        let p = Paths.logical(item.path)
        largeFiles.removeAll {
            let lp = Paths.logical($0.path)
            return lp == p || lp.hasPrefix(p + "/")
        }
    }

    private func adjustNode(path: String, newSize: Int64) {
        let p = Paths.logical(path)
        largeFiles.removeAll {
            let lp = Paths.logical($0.path)
            return lp.hasPrefix(p + "/") && !FileManager.default.fileExists(atPath: lp)
        }
        guard let n = findNode(path) else { return }
        let delta = n.size - newSize
        guard delta != 0 else { return }
        if let cur = current, cur !== n, cur.ancestors.contains(where: { $0 === n }) {
            current = n
        }
        n.children = []
        n.stale = true
        var a: FolderNode? = n
        while let x = a {
            x.size -= delta
            a = x.parent
        }
    }

    private func afterChange() {
        selection = []
        tick += 1
        computeHotspots()
        refreshDisk()
        refreshSystemInfo()
        refreshCleanup()
    }

    // MARK: - Refreshers

    func refreshDisk() {
        disk = DiskInfo.load()
    }

    func refreshSystemInfo() {
        DispatchQueue.global(qos: .utility).async {
            let s = SystemSnapshot.load()
            DispatchQueue.main.async {
                self.volumes = s.volumes
                self.snapshots = s.snapshots
                self.swapUsage = s.swap
            }
        }
    }

    func refreshCleanup() {
        cleanupLoading = true
        let fm = FileManager.default
        var targets = CleanupCatalog.all().filter { fm.fileExists(atPath: $0.path) }
        for i in targets.indices {
            if let n = findNode(targets[i].path), n.isDirectory, !n.unreadable {
                targets[i].size = n.size
            }
        }
        cleanupTargets = targets.sorted { ($0.size ?? 0) > ($1.size ?? 0) }
        let needs = targets.filter { $0.size == nil }.map { $0.path }
        DispatchQueue.global(qos: .utility).async {
            var sizes: [String: Int64] = [:]
            for p in needs { sizes[p] = Sizer.quickSize(p) }
            DispatchQueue.main.async {
                for i in self.cleanupTargets.indices {
                    if let s = sizes[self.cleanupTargets[i].path] {
                        self.cleanupTargets[i].size = s
                    }
                }
                self.cleanupTargets.sort { ($0.size ?? 0) > ($1.size ?? 0) }
                self.cleanupLoading = false
            }
        }
    }
}
