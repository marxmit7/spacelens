# Architecture

SpaceLens is one SwiftPM executable target (`Sources/SpaceLens`) with no dependencies. The same binary runs either
the SwiftUI app or a stdio MCP server.

```
                       ┌──────────────────────────────┐
  SpaceLens            │ Entry.main()  (SpaceLensApp) │
  (no args)  ─────────▶│   --mcp ? MCPServer.run()    │◀───────── SpaceLens --mcp
                       │         : SpaceLensApp.main()│           (launched by an MCP client)
                       └──────────────┬───────────────┘
                 SwiftUI app          │                 MCP server
        ┌─────────────────────────────┴─────────────┐   ┌──────────────────────────┐
        │ AppState (ObservableObject)               │   │ MCPServer                │
        │  scan / navigate / delete / MCP switches  │   │  JSON-RPC loop on stdin  │
        │ Views: Root · Overview · Folders · …      │   │  tools/call → handlers   │
        └──────────────┬────────────────────────────┘   └────────────┬─────────────┘
                       │            shared core                      │
        ┌──────────────┴─────────────────────────────────────────────┴─────────────┐
        │ DiskScanner · Sizer · Safety · Deleter · DiskInfo · SystemSnapshot ·      │
        │ CleanupCatalog · Paths · Fmt · Shell · Permissions · MCPInstaller         │
        └──────────────────────────────────────────────────────────────────────────┘
```

## Files

| File | Responsibility |
|---|---|
| `SpaceLensApp.swift` | `@main enum Entry` picks app vs. MCP mode; `SpaceLensApp` scene, menu commands, app delegate (quit on last window close) |
| `Model.swift` | `FolderNode` tree, `LargeFile`, `DeleteItem`, `Paths` (firmlink-aware path mapping), `Fmt` (byte/number formatting), `Shell` (process + admin `osascript`), `Permissions` (Full Disk Access probe) |
| `Scanner.swift` | `DiskScanner` (tree builder), `ScanProgress` (thread-safe counters/cancel), `Sizer.quickSize` |
| `Safety.swift` | `Safety.blockReason` / `warning`, `Deleter` (trash / remove / admin `rm -rf`) |
| `SystemInfo.swift` | `DiskInfo`, `APFSVolume`, `SystemSnapshot` (diskutil / tmutil / sysctl), `SafetyLevel`, `CleanupTarget`, `CleanupCatalog` |
| `AppState.swift` | All UI state, scan lifecycle, tree bookkeeping after deletes, hotspot detection, MCP switch logic |
| `MCPServer.swift` | MCP transport + 9 tools, `MCPInstaller` (Claude Desktop / Claude Code config) |
| `Views.swift` | `RootView` (NavigationSplitView), sidebar, toolbar, alert modifier |
| `Components.swift` | Design system: `Theme`, `Card`, `RingGauge`, `SegmentBar`, `SizeBar`, `IconTile`, `GradientTile`, `PageHeader`, `ActionBar`, `MCPMasterSwitch`, … |
| `OverviewPage.swift`, `FoldersPage.swift`, `CleanupPage.swift`, `SystemPage.swift`, `MCPPage.swift` | One file per sidebar section |

## The scanner

`DiskScanner.scan(path:)` returns a `ScanResult` (root `FolderNode`, largest files, unreadable folders, duration,
cancelled flag).

Per directory (`scanDirectory`):

1. `FileManager.contentsOfDirectory(at:includingPropertiesForKeys:)` with prefetched keys:
   `isDirectory`, `isSymbolicLink`, `isPackage`, `totalFileAllocatedSize`, `fileAllocatedSize`, `linkCount`.
2. **Symlinks** are skipped (they'd double count or loop).
3. **Sub-directories** on a different device (`lstat().st_dev` ≠ root's) are skipped — external drives, autofs and
   other mounts aren't entered.
4. **File size** = `totalFileAllocatedSize` (bytes actually allocated, incl. resource forks). Sparse files like
   `Docker.raw` count what they really occupy, matching Finder's "on disk".
5. **Hard links** (`linkCount > 1`) are de-duplicated with a `dev:inode` set, so Time Machine-style hard-linked trees
   and package-manager stores aren't double counted.
6. Files ≥ 50 MB are recorded for *Largest Files*.
7. Files ≥ 1 MB become nodes; smaller ones are aggregated into one synthetic "N smaller files" node per folder.
8. Sub-directories are scanned recursively — **in parallel** for the first three levels
   (`DispatchQueue.concurrentPerform`), serially below that.
9. Folders whose total is < 1 MB are **collapsed** (children dropped) to keep memory down.
10. Children are sorted by size, descending.

Unreadable directories (permission / TCC errors) are flagged on the node and collected (max 5 000).

**Cancellation** is cooperative: `ScanProgress.cancel()` makes every pending `scanDirectory` return immediately, so a
stopped scan still yields a consistent partial tree.

**Progress** counters are updated once per directory under an `NSLock`; the UI polls them every 250 ms.

### Why `/System/Volumes/Data`?

Since Catalina the boot disk is split into a sealed read-only **System** volume and a writable **Data** volume,
joined by firmlinks (`/Users` → `/System/Volumes/Data/Users`, …). Scanning `/` would visit Data twice (once through
firmlinks, once through `/System/Volumes/Data`). SpaceLens scans the Data volume directly: everything deletable lives
there, and so does almost all of "System Data". `Paths.logical()` maps results back to the familiar `/Users/…` form.

### What a folder scan can't see

The *System Data* page compares the Data volume's `CapacityInUse` (from `diskutil apfs list -plist`) with the scanned
total. The gap is:

- **APFS local snapshots** (Time Machine): blocks held by snapshots don't belong to any current file.
- **SIP-protected folders** nobody can list, even with Full Disk Access.
- **Purgeable space** and APFS clone accounting (clones are counted once per copy by a file scan, but share blocks on disk).

## Data model

```swift
final class FolderNode: Identifiable {
    let name: String; let isDirectory: Bool; let isSynthetic: Bool
    var size: Int64; var fileCount: Int
    var children: [FolderNode]
    var collapsed, unreadable, stale, isPackage: Bool
    weak var parent: FolderNode?
    var rootPath: String?            // only on the root
    var path: String { … }           // built from the parent chain
}
```

Nodes store only their name; full paths are derived on demand. That and the 1 MB grouping/collapsing keep a
multi-million-file disk at a reasonable memory footprint.

The tree isn't `@Published` (too big to diff). `AppState` mutates nodes in place after deletions and bumps a
`tick` counter that views read to re-render.

### After a delete

- **Single items** — `applyDeletion` finds the node, detaches it and subtracts its size/file count from every
  ancestor; the largest-files list is filtered.
- **Cleanup targets** — the folder is re-measured with `Sizer.quickSize`, the node's size is set to the remaining
  bytes (propagated up), its children are cleared and it's marked `stale` ("rescan to browse").
- Then hotspots, cleanup sizes, disk info and system info are refreshed.

### Hotspots ("Biggest folders")

Depth-first walk: descend into every child folder ≥ 1 GB; a folder with no child ≥ 1 GB is a hotspot. Top 12 (app) /
15 (MCP) by size. This surfaces e.g. `~/.cache/huggingface/hub` instead of `~/.cache` or `~`.

## App state & UI

- `AppState` is a plain `ObservableObject`. All mutations happen on the main thread; background work uses
  `DispatchQueue.global` and hops back with `DispatchQueue.main.async`.
- **No `@State` anywhere.** In recent SDKs `@State` is a macro whose compiler plugin ships only with full Xcode, so
  building with the Command Line Tools fails on it. All view state (selected section, selections, dialogs) lives in
  `AppState`; views use `@EnvironmentObject` / `@ObservedObject` and `Binding(get:set:)`.
- Navigation: `NavigationSplitView` with a sidebar `List(selection: $state.section)` and a `DetailRouter` switch.
- Lists use `List(selection:)` + `contextMenu(forSelectionType:primaryAction:)` (macOS 13) for multi-select, context
  menus and double-click-to-open.
- Alerts are attached in one `AlertsModifier` (delete confirmation + info/error with optional "Delete as
  Administrator").
- Toasts: `statusMessage` clears itself after 4 s via `didSet`.

## System information

| Data | Source |
|---|---|
| Capacity / free / purgeable | `URL("/").resourceValues` — `volumeTotalCapacity`, `volumeAvailableCapacity`, `volumeAvailableCapacityForImportantUsage` |
| APFS volumes | `/usr/sbin/diskutil apfs list -plist` → the container holding the `Data`/`System` roles |
| Local snapshots | `/usr/bin/tmutil listlocalsnapshots /` |
| Delete snapshots | `tmutil listlocalsnapshotdates /` + `tmutil deletelocalsnapshots <date>` via `osascript … with administrator privileges` |
| Swap | `/usr/sbin/sysctl -n vm.swapusage` |
| Full Disk Access | Try to open `~/Library/Application Support/com.apple.TCC/TCC.db`, then try to list several TCC-protected folders (Safari, Mail, Messages, …) |

## MCP server

- `readLine()` loop on the main thread; each line is a JSON-RPC message (or batch). Responses are written with
  `FileHandle.standardOutput.write` + `\n`. Logs go to stderr.
- Scans run on a background queue; the request handler waits on a `DispatchSemaphore` for up to `wait_seconds`, then
  returns progress instead of blocking the client past typical request timeouts.
- One cached `ScanResult` per server process; `list_folder` falls back to a bounded fresh scan (90 s).
- Tool schemas are built with small helpers (`tool`, `schema`, `prop`) and carry `readOnlyHint` /
  `destructiveHint` annotations.

### `MCPInstaller`

- **Claude Desktop:** read/merge/write `claude_desktop_config.json` (`mcpServers.spacelens = {command, args}`), `.bak`
  backup first.
- **Claude Code:** find every `claude` binary (`zsh -lc 'whence -ap claude'` plus common install locations), run
  `claude mcp remove/add --scope user` through a login shell so Node-based installs resolve, then **verify** by reading
  `~/.claude.json`. If no CLI works, merge `mcpServers.spacelens = {type: "stdio", command, args, env}` into
  `~/.claude.json` directly (backup first, atomic write).
- **Default on:** `UserDefaults` key `mcpDefaultOnApplied` — the first launch enables MCP everywhere; later launches
  only repair entries whose `command` no longer matches the running binary.

## Signing

`build.sh` creates a self-signed code-signing identity ("SpaceLens Local Signing") once and signs every build with
it. TCC ties privacy grants to the code's designated requirement; with ad-hoc signing that's the binary hash, which
changes every build, so Full Disk Access would silently stop working after each rebuild. A stable certificate keeps
the grant valid. If the certificate can't be created, the script falls back to ad-hoc signing.
