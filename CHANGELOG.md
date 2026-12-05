# Changelog

## Unreleased

- Licensed under the PolyForm Noncommercial License 1.0.0: free for personal and noncommercial use, commercial use needs a separate license.

## [1.0.0] - 2026-12-05

First release.

### App
- Whole-disk scan of the Data volume, including everything macOS calls "System Data". Parallel, allocated (on-disk) sizes, one volume only, hard links counted once.
- **Overview**: disk ring gauge (used / free / purgeable), top-level breakdown bar, biggest folders (deepest folders still ≥ 1 GB) and quick wins.
- **Folders**: size-sorted explorer with breadcrumbs, size bars, multi-select, Reveal / Copy Path / Move to Trash / Delete Permanently.
- **Largest Files**: every file ≥ 50 MB, typed by kind.
- **Quick Cleanup**: 31 known space hogs (caches, Xcode, npm/bun/gradle/cargo, `~/.cache` models, Ollama, Docker, iPhone backups, logs…) with safety levels and one-click cleaning where safe.
- **System Data**: APFS volumes, scan coverage vs. Data volume usage, Time Machine local snapshots (deletable with admin password), swap, unreadable folders.
- Guard rails: protected system and top-level paths, warnings for app data / iCloud / cloud-synced folders, confirmations for every delete, opt-in admin delete.
- Full Disk Access detection with a banner and shortcut to System Settings.

### MCP server
- `SpaceLens --mcp`: stdio JSON-RPC MCP server with 9 tools — `disk_overview`, `scan`, `scan_status`, `list_folder`, `largest_files`, `cleanup_suggestions`, `clean_target`, `move_to_trash`, `reveal_in_finder`.
- **Connect to AI** page and a master MCP switch (toolbar, sidebar) that installs/removes SpaceLens in Claude Desktop and Claude Code. On by default; keeps the config pointing at the current build.

### Build
- `build.sh` builds the `.app` with only the Xcode Command Line Tools and signs it with a stable local certificate so Full Disk Access survives rebuilds.

[1.0.0]: https://github.com/marxmit7/spacelens/releases/tag/v1.0.0
