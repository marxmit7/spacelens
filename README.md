<div align="center">

# SpaceLens

**See what's filling your Mac — including the mysterious "System Data" — and clean it up safely.**
**Built-in MCP server so Claude (or any MCP client) can do it for you.**

![macOS 13+](https://img.shields.io/badge/macOS-13%2B-blue)
![Swift 5.7+](https://img.shields.io/badge/Swift-5.7%2B-orange)
![SwiftUI](https://img.shields.io/badge/UI-SwiftUI-purple)
![MCP](https://img.shields.io/badge/MCP-server-green)
![No dependencies](https://img.shields.io/badge/dependencies-none-lightgrey)
[![Release](https://img.shields.io/github/v/release/marxmit7/spacelens)](https://github.com/marxmit7/spacelens/releases/latest)
[![License: PolyForm Noncommercial](https://img.shields.io/badge/license-PolyForm%20Noncommercial%201.0.0-red)](LICENSE.md)

<img src="docs/images/overview.jpg" alt="SpaceLens overview: disk ring gauge, top-level breakdown, biggest folders and quick wins" width="860">

</div>

---

macOS Storage settings will happily tell you that **161 GB is "System Data"** and then refuse to say what it is.
SpaceLens scans the whole Data volume, shows you exactly which folders hold that space, explains the parts that
aren't in folders at all (APFS volumes, Time Machine local snapshots, swap), and lets you clean up with guard rails
so you can't delete something macOS needs.

It's a single native SwiftUI app with **no third-party dependencies**, built with just the Xcode Command Line Tools.

## Contents

- [Features](#features)
- [Screenshots](#screenshots)
- [Install](#install)
- [Full Disk Access](#full-disk-access)
- [Using the app](#using-the-app)
- [MCP server: let Claude manage your disk](#mcp-server-let-claude-manage-your-disk)
- [Safety](#safety)
- [How it works](#how-it-works)
- [Project layout](#project-layout)
- [Troubleshooting](#troubleshooting)
- [FAQ](#faq)
- [Documentation](#documentation)
- [License](#license)

## Features

| | |
|---|---|
| **Whole-disk scan** | Measures every folder on the Data volume — your files *and* everything macOS calls "System Data". Parallel, stays on one volume, counts hard links once, uses real on-disk (allocated) sizes. |
| **Overview dashboard** | Disk ring gauge, a colour breakdown of the top-level folders, the **biggest folders** (deepest folders still holding ≥ 1 GB — usually the real culprits) and **quick wins**. |
| **Folder explorer** | Drill down by size with breadcrumbs, coloured size bars and % of parent. Reveal, copy path, move to Trash or delete permanently. |
| **Largest files** | Every file over 50 MB, typed (video, model weights, archives, disk images, Blender files…). |
| **Quick Cleanup** | ~30 known space hogs (Trash, caches, Xcode, npm/bun/gradle/cargo, `~/.cache` ML models, Ollama, Docker, iPhone backups, logs…) with sizes, a safety level and one-click cleaning where it's safe. |
| **System Data explained** | APFS volumes (Data, VM/swap, Preboot, Recovery, Update), what the scan *can't* see, Time Machine local snapshots (deletable), swap usage, unreadable folders. |
| **MCP server** | `SpaceLens --mcp` exposes 9 tools over stdio. One switch installs it into Claude Desktop and Claude Code. **On by default.** |
| **Guard rails** | System locations and top-level folders can't be deleted. Warnings for app data, iCloud and cloud-synced folders. Admin deletes only when you explicitly ask. |

## Screenshots

| Overview | Folders |
|---|---|
| <img src="docs/images/overview.jpg" alt="Overview" width="420"> | <img src="docs/images/folders.jpg" alt="Folder explorer sorted by size" width="420"> |
| **Quick Cleanup** | **System Data** |
| <img src="docs/images/cleanup.jpg" alt="Quick Cleanup cards with safety levels" width="420"> | <img src="docs/images/system-data.jpg" alt="System Data: APFS volumes, scan coverage, snapshots, swap" width="420"> |

<p align="center">
  <img src="docs/images/connect-to-ai.jpg" alt="Connect to AI: MCP switches for Claude Desktop and Claude Code" width="640"><br>
  <em>Connect to AI — one switch installs the MCP server into Claude Desktop and Claude Code.</em>
</p>

## Install

### Download (Apple silicon)

1. Download **`SpaceLens-<version>-macOS-arm64.zip`** from the [latest release](https://github.com/marxmit7/spacelens/releases/latest) and unzip it.
2. Move **SpaceLens.app** to `/Applications` (or `~/Applications`).
3. The build is signed with a local certificate, not an Apple Developer ID, so macOS blocks the first launch.
   Either run:
   ```bash
   xattr -dr com.apple.quarantine /Applications/SpaceLens.app
   ```
   or open it once, then go to **System Settings → Privacy & Security** and click **Open Anyway**.
4. Give it [Full Disk Access](#full-disk-access).

> Intel Mac, or prefer not to run a downloaded binary? Build from source below — it takes about a minute.

### Build from source

**Requirements:** macOS 13 Ventura or later, Xcode Command Line Tools (`xcode-select --install`). Full Xcode is not needed.

```bash
git clone https://github.com/marxmit7/spacelens.git
cd spacelens
./build.sh --install        # builds, copies to ~/Applications, launches
```

| Command | What it does |
|---|---|
| `./build.sh` | Build `SpaceLens.app` in the project folder |
| `./build.sh --run` | Build, then open it |
| `./build.sh --install` | Build, copy to `~/Applications/SpaceLens.app`, open it |

The first build creates a local code-signing certificate called **"SpaceLens Local Signing"** in your login keychain
(click **Always Allow** if macOS asks). Signing with a stable identity means the Full Disk Access permission survives
rebuilds. See [docs/BUILDING.md](docs/BUILDING.md) for details.

## Full Disk Access

Without Full Disk Access, macOS hides a large part of "System Data" (other apps' containers, Mail, Messages, Safari,
parts of `/Library`) from every app.

1. **System Settings → Privacy & Security → Full Disk Access**
2. Click **+**, choose `~/Applications/SpaceLens.app`, switch it on
3. **Quit SpaceLens (⌘Q) and reopen it** — macOS only applies the change on relaunch

> **Using MCP?** When Claude launches the MCP server, macOS checks *Claude's* permissions, not SpaceLens's.
> Add the Claude app to Full Disk Access too if you want Claude to see every protected folder.

## Using the app

### Overview
Disk usage at a glance: a ring gauge with used / free / purgeable space, a breakdown bar of the top-level folders
(click any segment to jump there), the **biggest folders** list and a **quick wins** card with how much can be cleared
safely. Scan from the header button or the toolbar (⌘R).

**Scopes** (toolbar → scope menu):
- **Whole Disk** — scans `/System/Volumes/Data`, the APFS volume that holds your files and nearly all of System Data.
  The sealed, read-only macOS system volume isn't scanned (nothing there is deletable anyway).
- **Home Folder** — faster, just `~`.
- **Choose Folder…** — any folder (⌘O).

### Folders
Browse the scan like Finder, sorted by size. Double-click a folder to open it, **⌘↑** to go up, click a breadcrumb to
jump. Select rows (⌘-click / ⇧-click for several) and use the action bar or right-click:
**Reveal in Finder · Copy Path · Move to Trash · Delete Permanently**.

Files under 1 MB are grouped per folder as "N smaller files", and folders under 1 MB can't be opened — this keeps
memory low on disks with millions of files.

### Largest Files
Every file ≥ 50 MB from the last scan, biggest first, with the same actions.

### Quick Cleanup
A grid of known space hogs that exist on *your* Mac, sorted by size, each tagged:

| Level | Meaning | Action |
|---|---|---|
| 🟢 **Safe to clear** | Caches and logs that rebuild themselves | **Clean** → delete contents permanently or move them to Trash |
| 🟠 **Check first** | Your data (models, archives, downloads, backups) | Clean or Reveal — look before you delete |
| 🔴 **Use the app's tool** | Managed by another app (Docker, swap, temp files) | Reveal + the right Terminal command (e.g. `docker system prune -a --volumes`) |

"Clean" empties the folder and keeps the folder itself.

### System Data
- **APFS volumes** — Data, VM (swap), Preboot, Recovery, Update, each with its size and what it's for.
- **Scan coverage** — Data volume usage vs. what the scan found in folders. The difference is space no folder scan
  can see: local snapshots, SIP-protected folders and purgeable space.
- **Time Machine local snapshots** — listed, with a button to delete them all (asks for your admin password).
- **Swap** — current usage; a restart resets it.
- **Unreadable folders** — what the scan couldn't open (mostly fixed by Full Disk Access).

### Connect to AI
The MCP control centre: a master switch, per-app switches for Claude Desktop and Claude Code, copyable config for
other clients, and the list of tools Claude gets. The same master switch lives in the toolbar and the sidebar.

## MCP server: let Claude manage your disk

The app binary doubles as an [MCP](https://modelcontextprotocol.io) server when started with `--mcp`
(newline-delimited JSON-RPC 2.0 over stdio):

```bash
~/Applications/SpaceLens.app/Contents/MacOS/SpaceLens --mcp
```

### Turning it on

**MCP is on by default.** On first launch SpaceLens registers itself with Claude Desktop and (if installed) Claude
Code. After that your choice sticks, and on every launch it re-points the config at the current build. Restart
Claude after switching.

Or manually:

```bash
# Claude Code
claude mcp add spacelens --scope user -- ~/Applications/SpaceLens.app/Contents/MacOS/SpaceLens --mcp
```

```jsonc
// Claude Desktop: ~/Library/Application Support/Claude/claude_desktop_config.json
// (Cursor, VS Code, Windsurf… use the same shape)
{
  "mcpServers": {
    "spacelens": {
      "command": "/Users/<you>/Applications/SpaceLens.app/Contents/MacOS/SpaceLens",
      "args": ["--mcp"]
    }
  }
}
```

### Tools

| Tool | Changes files? | What it does |
|---|---|---|
| `disk_overview` | no | Capacity / used / free, APFS volumes, local snapshots, swap |
| `scan` | no | Measure a folder tree (`/` = whole disk, `~` = home). Returns top folders, biggest folders, largest files |
| `scan_status` | no | Progress of a running scan, or the last summary |
| `list_folder` | no | Children of any folder, biggest first |
| `largest_files` | no | Files ≥ 50 MB, optionally under a path |
| `cleanup_suggestions` | no | Known space hogs with size, safety level, how to clean |
| `clean_target` | **yes** | Empty one cleanup target — to Trash (default) or permanently |
| `move_to_trash` | **yes** | Move specific paths to the Trash |
| `reveal_in_finder` | no | Show an item in Finder |

Try asking Claude: *"What's filling my disk?"*, *"Why is System Data so big?"*, *"Which caches are safe to clear?"*,
*"Find videos over 1 GB in Movies."*

Full reference with parameters, outputs and examples: **[docs/MCP.md](docs/MCP.md)**.

## Safety

SpaceLens is a deletion tool, so it's deliberately conservative:

- **Never deletable** (app or MCP): `/System`, `/usr` (except `/usr/local`), `/bin`, `/sbin`, `/private/var/db`,
  `/private/var/vm`, `/private/var/folders`, `/private/etc`, `/Library/Apple`, hidden items at the disk root, and
  top-level folders such as `~`, `~/Library`, `~/Library/Caches`, `~/Library/Application Support`, Desktop,
  Documents, Downloads.
- **Warnings** before deleting app data inside `Library`, apps in `/Applications`, iCloud Drive
  (`~/Library/Mobile Documents`) and cloud-synced folders (`~/Library/CloudStorage`).
- **Every delete is confirmed** with the item list and total size.
- **Trash vs permanent** — both are offered; the Trash is on the same disk, so the app reminds you to empty it.
- **Admin delete** only when a normal delete fails *and* you click "Delete as Administrator" (macOS password prompt).
  Never available over MCP.
- **MCP deletes** are limited to `move_to_trash` (recoverable) and `clean_target`, which only accepts the known
  cleanup locations from `cleanup_suggestions`.

More in [docs/SAFETY.md](docs/SAFETY.md).

## How it works

- **Scanner** — `FileManager.contentsOfDirectory` with prefetched resource keys, parallelised across the first three
  directory levels with `DispatchQueue.concurrentPerform`. Sizes use `totalFileAllocatedSize`, so sparse files (Docker
  disks) count what they really use. Symlinks are skipped, other volumes aren't entered (device-ID check), and hard
  links are counted once (inode set).
- **System Data** — `diskutil apfs list -plist` for volumes, `tmutil listlocalsnapshots /` for snapshots,
  `sysctl vm.swapusage` for swap, `URLResourceKey.volumeAvailableCapacityForImportantUsageKey` for purgeable space.
- **One binary, two modes** — `@main` checks for `--mcp` and either runs the stdio MCP server or launches the SwiftUI app.

Deep dive: [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).

## Project layout

```
spacelens/
├── Package.swift            SwiftPM manifest (one executable target, no dependencies)
├── Info.plist               App bundle metadata + privacy usage strings
├── build.sh                 Build → .app bundle → sign → (install)
├── Sources/SpaceLens/
│   ├── SpaceLensApp.swift   Entry point: app or --mcp server
│   ├── AppState.swift       ObservableObject: scanning, navigation, deletes, MCP switches
│   ├── Model.swift          FolderNode tree, paths, formatting, shell, permissions
│   ├── Scanner.swift        Parallel disk scanner + quick sizer
│   ├── Safety.swift         Protected paths, warnings, delete helpers
│   ├── SystemInfo.swift     Disk/APFS/snapshot/swap info + cleanup catalog
│   ├── MCPServer.swift      MCP stdio server, tools, Claude config installer
│   ├── Views.swift          Root split view, sidebar, toolbar, alerts
│   ├── Components.swift     Design system: cards, gauges, bars, tiles, action bar
│   ├── OverviewPage.swift   Overview dashboard
│   ├── FoldersPage.swift    Folder explorer + largest files
│   ├── CleanupPage.swift    Quick Cleanup grid
│   ├── SystemPage.swift     System Data page
│   └── MCPPage.swift        Connect to AI page
└── docs/                    Architecture, MCP, safety, building
```

## Troubleshooting

| Problem | Fix |
|---|---|
| "Full Disk Access is off" banner stays after enabling | Quit (⌘Q) and reopen. If you rebuilt with ad-hoc signing, remove SpaceLens from the list with **−** and add it again. |
| Build error: `external macro implementation type 'SwiftUIMacros.StateMacro' could not be found` | Your SDK's `@State` is a macro whose plugin ships only with full Xcode. SpaceLens doesn't use `@State` — if you add views, keep state in `AppState`. See [docs/BUILDING.md](docs/BUILDING.md). |
| Build fails with "No space left on device" | The build needs ~300–600 MB. Empty the Trash or `rm -rf ~/Library/Developer/Xcode/DerivedData`. |
| iCloud Drive permission prompt during a scan | Click **Allow** — it only lets SpaceLens measure iCloud folders. |
| MCP tools don't appear in Claude | Check the switch is on (Connect to AI page), then fully quit and reopen Claude. |
| Claude Code switch fails with "claude native binary not installed" | A broken npm install of Claude Code is first on your PATH. SpaceLens falls back to writing `~/.claude.json` directly; to fix the CLI, `npm uninstall -g @anthropic-ai/claude-code` and use the native installer. |
| "Not visible to scan" is huge | Usually Time Machine local snapshots — delete them on the System Data page, then restart. |

## FAQ

**Why is "System Data" so big?**
It's a catch-all: app support data, caches, Docker/VM disk images, ML models in hidden folders (`~/.cache`,
`~/.ollama`), Xcode and simulators, logs, temp files, swap and local snapshots. Run a Whole Disk scan, open
**Users → you → Library** and your hidden dot-folders first.

**I moved stuff to the Trash but free space didn't change.**
The Trash is on the same disk. Empty it (Quick Cleanup → Trash → Empty).

**Is my data sent anywhere?**
No. SpaceLens makes no network requests. The MCP server talks only to the local client that launched it over stdio.

**Why not the App Store / notarized?**
It's built locally from source and signed with a local certificate, which is all macOS needs to run it on your own Mac.

## Documentation

- [docs/MCP.md](docs/MCP.md) — MCP setup and full tool reference
- [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) — how the scanner, state and UI fit together
- [docs/SAFETY.md](docs/SAFETY.md) — protected paths, deletion modes, cleanup catalog
- [docs/BUILDING.md](docs/BUILDING.md) — toolchain, signing, build gotchas
- [CONTRIBUTING.md](CONTRIBUTING.md) — how to hack on it
- [CHANGELOG.md](CHANGELOG.md) — release notes

## License

SpaceLens is **free for personal and other noncommercial use** under the
[PolyForm Noncommercial License 1.0.0](LICENSE.md).

| ✅ Allowed | ❌ Not allowed without a commercial license |
|---|---|
| Using it on your own Mac, for yourself | Using it at or for a for-profit business |
| Hobby projects, personal study, research, experimenting | Selling it, bundling it in a paid product or service |
| Charities, schools, universities, public research and government bodies | Offering it as part of commercial support or consulting |
| Changing the code and sharing your changes for noncommercial use (keep the license and the `Required Notice` line) | Removing the license or copyright notice |

This table is a plain-language summary; the [license text](LICENSE.md) is what applies.

Want to use SpaceLens commercially? Open an issue or contact [@marxmit7](https://github.com/marxmit7) to ask
about a commercial license.

Copyright © 2026 Amit Kumar.

