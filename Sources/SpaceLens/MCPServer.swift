import Foundation

/// Minimal MCP (Model Context Protocol) server over stdio.
/// Run with:  SpaceLens.app/Contents/MacOS/SpaceLens --mcp
/// Messages are newline-delimited JSON-RPC 2.0. Nothing else may be written to stdout.
final class MCPServer {
    static func run() -> Never {
        let server = MCPServer()
        server.loop()
        exit(0)
    }

    // Scan state (scans run on a background queue; the request loop is single-threaded).
    private let lock = NSLock()
    private var scanner: DiskScanner?
    private var scanPath: String?
    private var scanStarted: Date?
    private var scanSem: DispatchSemaphore?
    private var result: ScanResult?
    private var resultPath: String?
    private var changedSinceScan = false

    // MARK: - Transport

    private func loop() {
        log("SpaceLens MCP server started")
        while let line = readLine(strippingNewline: true) {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }
            guard let data = trimmed.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) else {
                send(["jsonrpc": "2.0", "id": NSNull(), "error": ["code": -32700, "message": "Parse error"] as [String: Any]])
                continue
            }
            if let batch = obj as? [[String: Any]] {
                for m in batch { handle(m) }
            } else if let msg = obj as? [String: Any] {
                handle(msg)
            }
        }
        log("stdin closed, exiting")
    }

    private func send(_ obj: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: obj, options: [.withoutEscapingSlashes]) else { return }
        FileHandle.standardOutput.write(data)
        FileHandle.standardOutput.write("\n".data(using: .utf8)!)
    }

    private func reply(_ id: Any, _ result: [String: Any]) {
        send(["jsonrpc": "2.0", "id": id, "result": result])
    }

    private func log(_ s: String) {
        FileHandle.standardError.write(("[spacelens] " + s + "\n").data(using: .utf8)!)
    }

    private func jsonText(_ obj: Any) -> String {
        guard JSONSerialization.isValidJSONObject(obj),
              let data = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]),
              let s = String(data: data, encoding: .utf8) else { return "\(obj)" }
        return s
    }

    // MARK: - Dispatch

    private func handle(_ msg: [String: Any]) {
        let method = (msg["method"] as? String) ?? ""
        let params = (msg["params"] as? [String: Any]) ?? [:]
        guard let id = msg["id"], !(id is NSNull) else { return }   // notification

        switch method {
        case "initialize":
            let requested = (params["protocolVersion"] as? String) ?? "2025-06-18"
            reply(id, [
                "protocolVersion": requested,
                "capabilities": ["tools": ["listChanged": false]],
                "serverInfo": ["name": "spacelens", "version": "1.1.0"],
                "instructions": MCPServer.instructions
            ])
        case "ping":
            reply(id, [:])
        case "tools/list":
            reply(id, ["tools": MCPServer.toolDefinitions])
        case "tools/call":
            let name = (params["name"] as? String) ?? ""
            let args = (params["arguments"] as? [String: Any]) ?? [:]
            let out = callTool(name, args)
            reply(id, [
                "content": [["type": "text", "text": jsonText(out.payload)]],
                "isError": out.isError
            ])
        case "resources/list":
            reply(id, ["resources": [Any]()])
        case "prompts/list":
            reply(id, ["prompts": [Any]()])
        default:
            send(["jsonrpc": "2.0", "id": id, "error": ["code": -32601, "message": "Method not found: \(method)"] as [String: Any]])
        }
    }

    private func callTool(_ name: String, _ args: [String: Any]) -> (payload: Any, isError: Bool) {
        switch name {
        case "disk_overview": return (diskOverview(), false)
        case "scan": return scanTool(args)
        case "scan_status": return scanStatus()
        case "list_folder": return listFolder(args)
        case "largest_files": return largestFiles(args)
        case "cleanup_suggestions": return (cleanupSuggestions(), false)
        case "move_to_trash": return moveToTrash(args)
        case "clean_target": return cleanTarget(args)
        case "reveal_in_finder": return revealInFinder(args)
        default: return (["error": "Unknown tool: \(name)"], true)
        }
    }

    // MARK: - Helpers

    private func resolve(_ raw: String?) -> String {
        guard let r = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !r.isEmpty else {
            return ScanScope.disk.path
        }
        let low = r.lowercased()
        if r == "/" || low == "disk" || low == "whole disk" || low == "macintosh hd" {
            return ScanScope.disk.path
        }
        let expanded = (r as NSString).expandingTildeInPath
        return (expanded as NSString).standardizingPath
    }

    private func nodeDict(_ n: FolderNode) -> [String: Any] {
        var d: [String: Any] = [
            "name": n.name,
            "size": Fmt.bytes(n.size),
            "bytes": n.size
        ]
        if n.isSynthetic {
            d["kind"] = "group of small files (<1 MB each)"
            d["files"] = n.fileCount
            return d
        }
        d["path"] = Paths.logical(n.path)
        d["kind"] = n.isDirectory ? (n.isPackage ? "package" : "folder") : "file"
        if n.isDirectory { d["files"] = n.fileCount }
        if n.unreadable { d["unreadable"] = true }
        if let reason = Safety.blockReason(for: n.path) { d["protected"] = reason }
        return d
    }

    private func fileDict(_ f: LargeFile) -> [String: Any] {
        ["path": Paths.logical(f.path), "size": Fmt.bytes(f.size), "bytes": f.size]
    }

    private func find(_ path: String, in root: FolderNode) -> FolderNode? {
        guard let rp = root.rootPath else { return nil }
        let lr = Paths.logical(rp)
        let lp = Paths.logical(path)
        if lp == lr { return root }
        let prefix = lr.hasSuffix("/") ? lr : lr + "/"
        guard lp.hasPrefix(prefix) else { return nil }
        var n = root
        for comp in lp.dropFirst(prefix.count).split(separator: "/") {
            guard let next = n.children.first(where: { !$0.isSynthetic && $0.name == comp }) else { return nil }
            n = next
        }
        return n
    }

    private func hotspots(_ root: FolderNode, limit: Int = 15) -> [FolderNode] {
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
        return Array(out.sorted { $0.size > $1.size }.prefix(limit))
    }

    private func intArg(_ args: [String: Any], _ key: String, _ def: Int, min lo: Int, max hi: Int) -> Int {
        let v = (args[key] as? NSNumber)?.intValue ?? def
        return Swift.min(Swift.max(v, lo), hi)
    }

    // MARK: - Tools

    private func diskOverview() -> [String: Any] {
        var d: [String: Any] = [:]
        if let disk = DiskInfo.load() {
            d["disk"] = [
                "capacity": Fmt.bytes(disk.total),
                "used": Fmt.bytes(disk.used),
                "free": Fmt.bytes(disk.available),
                "free_incl_purgeable": Fmt.bytes(disk.availableImportant),
                "percent_used": Fmt.percentWhole(disk.fractionUsed)
            ]
        }
        let sys = SystemSnapshot.load()
        d["apfs_volumes"] = sys.volumes.map { v -> [String: Any] in
            ["name": v.name, "role": v.roleDescription, "used": Fmt.bytes(v.used), "bytes": v.used]
        }
        d["time_machine_local_snapshots"] = sys.snapshots
        d["swap"] = sys.swap
        d["full_disk_access"] = Permissions.hasFullDiskAccess()
        d["note"] = "Storage settings' \"System Data\" = most of the Data volume outside normal user files. Run `scan` (path \"/\") to see exactly which folders hold it."
        return d
    }

    private func startScan(_ path: String) -> DispatchSemaphore {
        let s = DiskScanner()
        let sem = DispatchSemaphore(value: 0)
        lock.lock()
        scanner?.progress.cancel()
        scanner = s
        scanPath = path
        scanStarted = Date()
        scanSem = sem
        lock.unlock()
        DispatchQueue.global(qos: .userInitiated).async {
            let r = s.scan(path: path)
            self.lock.lock()
            if self.scanner === s {
                self.result = r
                self.resultPath = path
                self.scanner = nil
                self.changedSinceScan = false
            }
            self.lock.unlock()
            sem.signal()
        }
        return sem
    }

    private func summary(_ r: ScanResult, path: String) -> [String: Any] {
        let root = r.root
        var d: [String: Any] = [
            "path": Paths.logical(path),
            "total": Fmt.bytes(root.size),
            "bytes": root.size,
            "files": root.fileCount,
            "seconds": Int(r.duration.rounded()),
            "top_level": root.children.prefix(15).map { nodeDict($0) },
            "biggest_folders": hotspots(root).map { nodeDict($0) },
            "largest_files": r.largeFiles.prefix(15).map { fileDict($0) },
            "unreadable_folders": r.unreadable.count,
            "next": "Use list_folder on any path to drill in, largest_files for more files, cleanup_suggestions for known caches."
        ]
        if r.cancelled { d["partial"] = true }
        if changedSinceScan { d["stale"] = "Items were deleted since this scan; rescan for exact numbers." }
        if path == ScanScope.disk.path,
           let data = SystemSnapshot.load().volumes.first(where: { $0.isData }) {
            d["data_volume_used"] = Fmt.bytes(data.used)
            d["not_visible_to_scan"] = Fmt.bytes(max(0, data.used - root.size))
        }
        return d
    }

    private func progressDict() -> [String: Any] {
        lock.lock()
        let s = scanner
        let p = scanPath
        let started = scanStarted
        lock.unlock()
        guard let s = s, let p = p else { return ["status": "idle"] }
        let snap = s.progress.snapshot()
        return [
            "status": "scanning",
            "path": Paths.logical(p),
            "files_so_far": snap.files,
            "size_so_far": Fmt.bytes(snap.bytes),
            "elapsed_seconds": Int(Date().timeIntervalSince(started ?? Date())),
            "current": Paths.pretty(snap.current),
            "next": "Call scan_status again in ~30 seconds."
        ]
    }

    private func scanTool(_ args: [String: Any]) -> (payload: Any, isError: Bool) {
        let path = resolve(args["path"] as? String)
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue else {
            return (["error": "Not a folder: \(path)"], true)
        }
        let rescan = (args["rescan"] as? Bool) ?? false
        let wait = Double(intArg(args, "wait_seconds", 45, min: 0, max: 110))

        lock.lock()
        let cached = result
        let cachedPath = resultPath
        let runningPath = scanner != nil ? scanPath : nil
        let runningSem = scanSem
        lock.unlock()

        if !rescan, let c = cached, cachedPath == path {
            var s = summary(c, path: path)
            s["cached"] = true
            return (s, false)
        }
        let sem: DispatchSemaphore
        if runningPath == path, let rs = runningSem {
            sem = rs
        } else {
            sem = startScan(path)
        }
        if sem.wait(timeout: .now() + wait) == .success {
            sem.signal()   // let later waiters through too
            lock.lock(); let r = result; lock.unlock()
            if let r = r { return (summary(r, path: path), false) }
        }
        return (progressDict(), false)
    }

    private func scanStatus() -> (payload: Any, isError: Bool) {
        let p = progressDict()
        if (p["status"] as? String) == "scanning" { return (p, false) }
        lock.lock(); let r = result; let rp = resultPath; lock.unlock()
        if let r = r, let rp = rp { return (summary(r, path: rp), false) }
        return (["status": "idle", "next": "Call scan with a path (\"/\" for the whole disk)."], false)
    }

    private func listFolder(_ args: [String: Any]) -> (payload: Any, isError: Bool) {
        let path = resolve(args["path"] as? String)
        let limit = intArg(args, "limit", 30, min: 1, max: 300)

        lock.lock(); let r = result; lock.unlock()
        if let r = r, let n = find(path, in: r.root), !(n.isDirectory && n.children.isEmpty && n.size >= DiskScanner.collapseThreshold) {
            var d = nodeDict(n)
            d["children"] = n.children.prefix(limit).map { nodeDict($0) }
            if n.children.count > limit { d["more_children"] = n.children.count - limit }
            d["source"] = "last scan"
            return (d, false)
        }

        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue else {
            return (["error": "Not a folder: \(path)"], true)
        }
        // Not covered by the last scan: measure this folder now.
        let s = DiskScanner()
        let sem = DispatchSemaphore(value: 0)
        var fresh: ScanResult?
        DispatchQueue.global(qos: .userInitiated).async {
            fresh = s.scan(path: path)
            sem.signal()
        }
        if sem.wait(timeout: .now() + 90) == .timedOut {
            s.progress.cancel()
            sem.wait()
        }
        guard let f = fresh else { return (["error": "Scan failed"], true) }
        var d = nodeDict(f.root)
        d["path"] = Paths.logical(path)
        d["children"] = f.root.children.prefix(limit).map { nodeDict($0) }
        if f.root.children.count > limit { d["more_children"] = f.root.children.count - limit }
        d["source"] = "fresh scan"
        if f.cancelled { d["partial"] = "Folder too big to finish in 90 s; numbers are a lower bound. Use scan for this path." }
        return (d, false)
    }

    private func largestFiles(_ args: [String: Any]) -> (payload: Any, isError: Bool) {
        lock.lock(); let r = result; lock.unlock()
        guard let r = r else { return (["error": "No scan yet. Call scan first."], true) }
        let limit = intArg(args, "limit", 30, min: 1, max: 300)
        let minBytes = Int64(intArg(args, "min_mb", 50, min: 50, max: 1_000_000)) << 20
        let under = (args["under_path"] as? String).map { Paths.logical(resolve($0)) }
        let files = r.largeFiles.filter { f in
            guard f.size >= minBytes else { return false }
            guard let u = under else { return true }
            let lp = Paths.logical(f.path)
            return lp == u || lp.hasPrefix(u.hasSuffix("/") ? u : u + "/")
        }
        let d: [String: Any] = [
            "count": files.count,
            "total": Fmt.bytes(files.reduce(Int64(0)) { $0 + $1.size }),
            "files": files.prefix(limit).map { fileDict($0) }
        ]
        return (d, false)
    }

    private func levelName(_ l: SafetyLevel) -> String {
        switch l {
        case .safe: return "safe"
        case .review: return "review"
        case .caution: return "caution"
        }
    }

    private func cleanupSuggestions() -> [String: Any] {
        let fm = FileManager.default
        lock.lock(); let r = result; lock.unlock()
        var items: [(CleanupTarget, Int64)] = []
        for t in CleanupCatalog.all() where fm.fileExists(atPath: t.path) {
            var size: Int64
            if let r = r, let n = find(t.path, in: r.root), !n.unreadable {
                size = n.size
            } else {
                size = Sizer.quickSize(t.path)
            }
            if size < 0 { size = 0 }
            items.append((t, size))
        }
        items.sort { $0.1 > $1.1 }
        let safeTotal = items.filter { $0.0.level == .safe && $0.0.mode == .contents }.reduce(Int64(0)) { $0 + $1.1 }
        return [
            "safe_to_clear_total": Fmt.bytes(safeTotal),
            "targets": items.map { pair -> [String: Any] in
                let t = pair.0
                let size = pair.1
                var d: [String: Any] = [
                    "title": t.title,
                    "path": t.path,
                    "size": Fmt.bytes(size),
                    "bytes": size,
                    "safety": levelName(t.level),
                    "what": t.detail,
                    "clean_with": t.mode == .contents ? "clean_target" : "the app itself or Terminal (not auto-cleanable)"
                ]
                if let tip = t.tip { d["terminal_command"] = tip }
                return d
            },
            "safety_levels": "safe = caches/logs that rebuild themselves; review = user data worth checking first; caution = use the owning app's own tool."
        ]
    }

    private func moveToTrash(_ args: [String: Any]) -> (payload: Any, isError: Bool) {
        guard let raw = args["paths"] as? [String], !raw.isEmpty else {
            return (["error": "paths (array of strings) is required"], true)
        }
        var trashed: [[String: Any]] = []
        var refused: [[String: Any]] = []
        for r in raw {
            let p = resolve(r)
            if let reason = Safety.blockReason(for: p) {
                refused.append(["path": p, "reason": "protected: \(reason)"])
                continue
            }
            guard FileManager.default.fileExists(atPath: p) else {
                refused.append(["path": p, "reason": "does not exist"])
                continue
            }
            let size = Sizer.quickSize(p)
            do {
                try Deleter.delete(p, mode: .trash)
                var d: [String: Any] = ["path": p, "size": Fmt.bytes(size)]
                if let w = Safety.warning(for: p) { d["warning"] = w }
                trashed.append(d)
            } catch {
                refused.append(["path": p, "reason": error.localizedDescription])
            }
        }
        if !trashed.isEmpty {
            lock.lock(); changedSinceScan = true; lock.unlock()
        }
        let d: [String: Any] = [
            "moved_to_trash": trashed,
            "not_moved": refused,
            "note": "Space is only freed after the Trash is emptied (clean_target with path ~/.Trash, mode delete)."
        ]
        return (d, trashed.isEmpty && !refused.isEmpty)
    }

    private func cleanTarget(_ args: [String: Any]) -> (payload: Any, isError: Bool) {
        guard let raw = args["path"] as? String else { return (["error": "path is required"], true) }
        let p = Paths.logical(resolve(raw))
        guard let t = CleanupCatalog.all().first(where: { Paths.logical($0.path) == p }) else {
            return (["error": "Not a known cleanup target. Call cleanup_suggestions and pass one of its paths."], true)
        }
        guard t.mode == .contents else {
            return (["error": "\(t.title) can't be bulk-cleaned safely.", "do_instead": t.tip ?? "Clean it from the owning app."], true)
        }
        var mode: DeleteMode = ((args["mode"] as? String) == "delete") ? .permanent : .trash
        if !t.allowTrash { mode = .permanent }

        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: t.path) else {
            return (["error": "Can't list \(t.path). The MCP host app may need Full Disk Access."], true)
        }
        let before = Sizer.quickSize(t.path)
        var failed: [String] = []
        for name in names {
            let item = t.path + "/" + name
            if Safety.blockReason(for: item) != nil { continue }
            do {
                try Deleter.delete(item, mode: mode)
            } catch {
                if failed.count < 20 { failed.append("\(name): \(error.localizedDescription)") }
            }
        }
        let after = Sizer.quickSize(t.path)
        lock.lock(); changedSinceScan = true; lock.unlock()
        var d: [String: Any] = [
            "target": t.title,
            "mode": mode == .trash ? "moved to Trash" : "deleted permanently",
            "before": Fmt.bytes(before),
            "after": Fmt.bytes(after),
            "cleared": Fmt.bytes(max(0, before - after))
        ]
        if !failed.isEmpty { d["failed"] = failed }
        if mode == .trash { d["note"] = "Empty the Trash to actually free the space." }
        return (d, false)
    }

    private func revealInFinder(_ args: [String: Any]) -> (payload: Any, isError: Bool) {
        guard let raw = args["path"] as? String else { return (["error": "path is required"], true) }
        let p = Paths.logical(resolve(raw))
        guard FileManager.default.fileExists(atPath: p) else { return (["error": "Not found: \(p)"], true) }
        Shell.run("/usr/bin/open", ["-R", p])
        return (["revealed": p], false)
    }

    // MARK: - Schema

    static let instructions = """
    SpaceLens measures disk usage on this Mac, including the folders macOS lumps into "System Data". \
    Typical flow: disk_overview -> scan (path "/" for the whole disk, or "~") -> list_folder to drill into big folders -> \
    cleanup_suggestions for known caches -> clean_target / move_to_trash after the user agrees. \
    Deletion tools refuse macOS system locations. Always tell the user what will be removed and how big it is before calling a deletion tool.
    """

    private static func prop(_ type: String, _ desc: String) -> [String: Any] {
        ["type": type, "description": desc]
    }

    private static func schema(_ props: [String: Any], required: [String] = []) -> [String: Any] {
        var s: [String: Any] = ["type": "object", "properties": props]
        if !required.isEmpty { s["required"] = required }
        return s
    }

    private static func tool(_ name: String, _ desc: String, _ schema: [String: Any], readOnly: Bool?) -> [String: Any] {
        var t: [String: Any] = ["name": name, "description": desc, "inputSchema": schema]
        if let r = readOnly {
            let ann: [String: Bool] = r ? ["readOnlyHint": true] : ["destructiveHint": true]
            t["annotations"] = ann
        }
        return t
    }

    static var toolDefinitions: [[String: Any]] {
        let noArgs = schema([:])
        let pathsProp: [String: Any] = [
            "type": "array",
            "items": ["type": "string"],
            "description": "Paths to move to the Trash."
        ]
        let modeProp: [String: Any] = [
            "type": "string",
            "enum": ["trash", "delete"],
            "description": "trash (default) or delete permanently."
        ]
        return [
            tool("disk_overview",
                 "Disk capacity/used/free, APFS volumes (Data, VM swap, Preboot, Update...), Time Machine local snapshots and swap. Fast; call first.",
                 noArgs, readOnly: true),
            tool("scan",
                 "Measure every folder under a path (allocated size, hard links once, stays on one volume). Use path \"/\" for the whole disk including System Data, or \"~\" for home. A whole-disk scan can take a few minutes: if it isn't finished within wait_seconds you get progress, then call scan_status. Results are cached for list_folder / largest_files.",
                 schema([
                    "path": prop("string", "Folder to scan. \"/\" = whole disk (default), \"~\" = home, or any absolute/~ path."),
                    "wait_seconds": prop("integer", "How long to wait for completion (0-110, default 45)."),
                    "rescan": prop("boolean", "Ignore the cached result and scan again.")
                 ]), readOnly: true),
            tool("scan_status",
                 "Progress of a running scan, or the summary of the last finished scan.",
                 noArgs, readOnly: true),
            tool("list_folder",
                 "Children of a folder sorted by size (biggest first). Uses the last scan when it covers the path, otherwise measures the folder now (up to 90 s).",
                 schema([
                    "path": prop("string", "Folder path, e.g. \"~/Library\" or \"/Library/Caches\"."),
                    "limit": prop("integer", "Max children to return (default 30).")
                 ], required: ["path"]), readOnly: true),
            tool("largest_files",
                 "Largest individual files (>= 50 MB) from the last scan, optionally only under a path.",
                 schema([
                    "limit": prop("integer", "Max files (default 30)."),
                    "min_mb": prop("integer", "Minimum size in MB (default 50)."),
                    "under_path": prop("string", "Only files inside this folder.")
                 ]), readOnly: true),
            tool("cleanup_suggestions",
                 "Known space hogs that exist on this Mac (Trash, app caches, Xcode, npm/bun/gradle/cargo caches, ~/.cache ML models, Ollama, Docker, iPhone backups, logs, swap, temp) with sizes, a safety level and how to clean each.",
                 noArgs, readOnly: true),
            tool("clean_target",
                 "Empty one cleanup target returned by cleanup_suggestions (deletes what's inside, keeps the folder). mode \"trash\" (default) moves contents to the Trash; \"delete\" removes them permanently. The Trash target is always emptied permanently. Confirm with the user first.",
                 schema([
                    "path": prop("string", "Exact path of a cleanup target, e.g. \"~/Library/Caches\"."),
                    "mode": modeProp
                 ], required: ["path"]), readOnly: false),
            tool("move_to_trash",
                 "Move specific files or folders to the Trash. Refuses macOS system locations and top-level folders like ~/Library. Confirm with the user first.",
                 schema(["paths": pathsProp], required: ["paths"]), readOnly: false),
            tool("reveal_in_finder",
                 "Open Finder with the item selected so the user can look at it.",
                 schema(["path": prop("string", "File or folder to show.")], required: ["path"]), readOnly: nil)
        ]
    }
}

// MARK: - Connecting MCP clients

enum MCPInstaller {
    static var executablePath: String {
        Bundle.main.executablePath ?? (Paths.home + "/Applications/SpaceLens.app/Contents/MacOS/SpaceLens")
    }

    static var claudeDesktopConfigPath: String {
        Paths.home + "/Library/Application Support/Claude/claude_desktop_config.json"
    }

    static var claudeCodeCommand: String {
        "claude mcp add spacelens --scope user -- \(Shell.quote(executablePath)) --mcp"
    }

    static var configSnippet: String {
        let obj: [String: Any] = ["mcpServers": ["spacelens": ["command": executablePath, "args": ["--mcp"]]]]
        guard let data = try? JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .withoutEscapingSlashes]),
              let s = String(data: data, encoding: .utf8) else { return "" }
        return s
    }

    // MARK: Claude Desktop

    static var claudeDesktopAvailable: Bool {
        let fm = FileManager.default
        return fm.fileExists(atPath: "/Applications/Claude.app")
            || fm.fileExists(atPath: Paths.home + "/Applications/Claude.app")
            || fm.fileExists(atPath: Paths.parent(claudeDesktopConfigPath))
    }

    private static func readJSON(_ path: String) -> [String: Any]? {
        guard let data = FileManager.default.contents(atPath: path), !data.isEmpty else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    static func isEnabledInClaudeDesktop() -> Bool {
        guard let obj = readJSON(claudeDesktopConfigPath),
              let servers = obj["mcpServers"] as? [String: Any] else { return false }
        return servers["spacelens"] != nil
    }

    /// Adds (or refreshes) or removes the "spacelens" entry. Keeps a .bak of the previous file.
    static func setClaudeDesktop(enabled: Bool) -> (ok: Bool, message: String) {
        let fm = FileManager.default
        let path = claudeDesktopConfigPath
        var root: [String: Any] = [:]
        if let data = fm.contents(atPath: path), !data.isEmpty {
            guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                return (false, "Couldn't parse \(Paths.pretty(path)). Fix or remove it, then try again.")
            }
            root = obj
            try? data.write(to: URL(fileURLWithPath: path + ".bak"))
        } else if !enabled {
            return (true, "Already off in Claude Desktop.")
        }
        var servers = (root["mcpServers"] as? [String: Any]) ?? [:]
        if enabled {
            servers["spacelens"] = ["command": executablePath, "args": ["--mcp"]]
        } else {
            servers.removeValue(forKey: "spacelens")
        }
        root["mcpServers"] = servers
        do {
            try fm.createDirectory(atPath: Paths.parent(path), withIntermediateDirectories: true)
            let data = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .withoutEscapingSlashes])
            try data.write(to: URL(fileURLWithPath: path))
            return (true, enabled
                    ? "Enabled in Claude Desktop. Quit Claude (Cmd-Q) and reopen it to load the tools."
                    : "Disabled in Claude Desktop. Restart Claude to unload it.")
        } catch {
            return (false, "Couldn't write \(Paths.pretty(path)): \(error.localizedDescription)")
        }
    }

    // MARK: Claude Code

    static var claudeCodeConfigPath: String { Paths.home + "/.claude.json" }

    private static let cliCandidates: [String] = [
        Paths.home + "/.local/bin/claude",
        Paths.home + "/.claude/local/claude",
        "/opt/homebrew/bin/claude",
        "/usr/local/bin/claude",
        Paths.home + "/.bun/bin/claude",
        Paths.home + "/.npm-global/bin/claude"
    ]

    static var claudeCodeAvailable: Bool {
        let fm = FileManager.default
        return fm.fileExists(atPath: claudeCodeConfigPath) || cliCandidates.contains { fm.isExecutableFile(atPath: $0) }
    }

    static func isEnabledInClaudeCode() -> Bool {
        guard let obj = readJSON(claudeCodeConfigPath),
              let servers = obj["mcpServers"] as? [String: Any] else { return false }
        return servers["spacelens"] != nil
    }

    static func desktopCommand() -> String? {
        guard let obj = readJSON(claudeDesktopConfigPath),
              let servers = obj["mcpServers"] as? [String: Any],
              let me = servers["spacelens"] as? [String: Any] else { return nil }
        return me["command"] as? String
    }

    static func codeCommand() -> String? {
        guard let obj = readJSON(claudeCodeConfigPath),
              let servers = obj["mcpServers"] as? [String: Any],
              let me = servers["spacelens"] as? [String: Any] else { return nil }
        return me["command"] as? String
    }

    private static func isCodeStateCorrect(_ enabled: Bool) -> Bool {
        enabled ? codeCommand() == executablePath : !isEnabledInClaudeCode()
    }

    /// Tries every `claude` CLI it can find (some installs are broken), then
    /// falls back to editing ~/.claude.json directly, which is what
    /// `claude mcp add --scope user` writes anyway.
    static func setClaudeCode(enabled: Bool) -> (ok: Bool, message: String) {
        let extraPath = (cliCandidates.map { Paths.parent($0) } + ["/opt/homebrew/bin", "/usr/local/bin"])
            .map { Shell.quote($0) }
            .joined(separator: ":")
        let pathExport = "export PATH=\(extraPath):\"$PATH\"; "

        var bins: [String] = []
        let found = Shell.run("/bin/zsh", ["-lc", pathExport + "whence -ap claude 2>/dev/null"])
        for line in String(decoding: found.out, as: UTF8.self).split(separator: "\n") {
            let p = line.trimmingCharacters(in: .whitespaces)
            if !p.isEmpty && !bins.contains(p) { bins.append(p) }
        }
        for c in cliCandidates where FileManager.default.isExecutableFile(atPath: c) && !bins.contains(c) {
            bins.append(c)
        }

        for bin in bins {
            let q = Shell.quote(bin)
            var script = pathExport + "\(q) mcp remove spacelens --scope user >/dev/null 2>&1; "
            script += enabled
                ? "\(q) mcp add spacelens --scope user -- \(Shell.quote(executablePath)) --mcp >/dev/null 2>&1"
                : "true"
            _ = Shell.run("/bin/zsh", ["-lc", script])
            if isCodeStateCorrect(enabled) {
                return (true, enabled ? "Enabled in Claude Code." : "Disabled in Claude Code.")
            }
        }

        let r = setClaudeCodeJSON(enabled: enabled)
        if r.ok && isCodeStateCorrect(enabled) {
            return (true, enabled
                    ? "Enabled in Claude Code (written to ~/.claude.json). New sessions will have the tools."
                    : "Disabled in Claude Code.")
        }
        return (false, "Claude Code: " + r.message)
    }

    private static func setClaudeCodeJSON(enabled: Bool) -> (ok: Bool, message: String) {
        let fm = FileManager.default
        let path = claudeCodeConfigPath
        var root: [String: Any] = [:]
        if let data = fm.contents(atPath: path), !data.isEmpty {
            guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                return (false, "couldn't parse ~/.claude.json.")
            }
            root = obj
            try? data.write(to: URL(fileURLWithPath: path + ".spacelens.bak"))
        } else if !enabled {
            return (true, "Already off.")
        }
        var servers = (root["mcpServers"] as? [String: Any]) ?? [:]
        if enabled {
            servers["spacelens"] = [
                "type": "stdio",
                "command": executablePath,
                "args": ["--mcp"],
                "env": [String: String]()
            ]
        } else {
            servers.removeValue(forKey: "spacelens")
        }
        root["mcpServers"] = servers
        do {
            let data = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .withoutEscapingSlashes])
            try data.write(to: URL(fileURLWithPath: path), options: .atomic)
            return (true, "ok")
        } catch {
            return (false, "couldn't write ~/.claude.json: \(error.localizedDescription)")
        }
    }
}
