# SpaceLens MCP server

SpaceLens ships an [MCP](https://modelcontextprotocol.io) server inside the app binary. An MCP client (Claude Desktop,
Claude Code, Cursor, VS Code, Windsurf…) launches it and gets tools to inspect disk usage and clean up — so you can
ask *"what's filling my disk?"* instead of clicking around.

- **Transport:** stdio, newline-delimited JSON-RPC 2.0
- **Command:** `<SpaceLens.app>/Contents/MacOS/SpaceLens --mcp`
- **Server name:** `spacelens` · **version** `1.1.0`
- **Capabilities:** `tools` (9 tools). `resources/list` and `prompts/list` return empty lists.
- **Network:** none. The server only reads your disk and talks to the client over stdin/stdout.

## Contents

- [Setup](#setup)
- [Permissions](#permissions)
- [Typical flow](#typical-flow)
- [Tool reference](#tool-reference)
- [Example prompts](#example-prompts)
- [Protocol details](#protocol-details)
- [Testing by hand](#testing-by-hand)
- [Troubleshooting](#troubleshooting)

## Setup

### Automatic (default)

MCP is **on by default**. The first time SpaceLens opens it registers itself with:

| Client | Where it's written | How |
|---|---|---|
| Claude Desktop | `~/Library/Application Support/Claude/claude_desktop_config.json` | JSON merge; previous file kept as `.bak` |
| Claude Code | `~/.claude.json` (user scope, all projects) | `claude mcp add --scope user`; if no working `claude` CLI is found, a direct JSON merge (backup `~/.claude.json.spacelens.bak`) |

After that:

- The **MCP switch** (toolbar, sidebar, or *Connect to AI* page) turns it on/off for every client found. The *Connect
  to AI* page also has one switch per client.
- Turning it **off** removes the `spacelens` entry. Your choice is remembered; the app won't switch it back on.
- On every launch, enabled entries are re-pointed at the current app binary, so rebuilding or moving the app doesn't
  break the connection.

**Restart the client** (fully quit Claude Desktop with ⌘Q; start a new Claude Code session) after switching.

### Manual

**Claude Code**

```bash
claude mcp add spacelens --scope user -- ~/Applications/SpaceLens.app/Contents/MacOS/SpaceLens --mcp
claude mcp list            # should show spacelens
claude mcp remove spacelens --scope user
```

**Claude Desktop, Cursor, VS Code, Windsurf and other JSON-configured clients**

```json
{
  "mcpServers": {
    "spacelens": {
      "command": "/Users/<you>/Applications/SpaceLens.app/Contents/MacOS/SpaceLens",
      "args": ["--mcp"]
    }
  }
}
```

Use the absolute path; clients don't expand `~`. The *Connect to AI* page shows the exact snippet with your path and
a copy button.

## Permissions

macOS privacy (TCC) checks are made against the **responsible process**. When Claude launches the server, that's the
Claude app, not SpaceLens. So:

- To let Claude see protected parts of System Data (other apps' containers, Mail, Messages, parts of `/Library`), add
  **Claude** (and/or your terminal, for Claude Code) to *System Settings → Privacy & Security → Full Disk Access*.
- Without it, scans still work but skip protected folders. `disk_overview` reports `full_disk_access` as seen from the
  server process, and `scan` reports `unreadable_folders`.

## Typical flow

```
disk_overview            → how full is the disk, what are the APFS volumes, any snapshots?
scan { path: "/" }       → whole-disk map (may return progress first)
scan_status              → poll until the summary arrives
list_folder { path }     → drill into the biggest folders
largest_files            → individual big files
cleanup_suggestions      → known caches with safety levels
clean_target / move_to_trash   → only after the user agrees
```

The server's `instructions` tell the model to describe what will be removed, with sizes, before calling a deletion
tool. Clients like Claude Desktop also ask for approval before running a tool.

## Tool reference

All results are returned as a single `text` content block containing pretty-printed JSON. Sizes appear twice:
human-readable (`"size": "12.4 GB"`) and exact (`"bytes": 12400000000`). Paths are returned in their normal form
(`/Users/…`, not `/System/Volumes/Data/Users/…`).

Path arguments accept absolute paths, `~` paths, and for scans `"/"`, `"disk"`, `"whole disk"` or `"Macintosh HD"`
for the whole Data volume.

### `disk_overview`

Read-only. No arguments. Fast — call it first.

Returns:

| Field | Meaning |
|---|---|
| `disk.capacity / used / free / free_incl_purgeable / percent_used` | Volume totals |
| `apfs_volumes[]` | `name`, `role` (plain-English), `used`, `bytes` for every volume in the boot container |
| `time_machine_local_snapshots[]` | Snapshot names from `tmutil listlocalsnapshots /` |
| `swap` | Raw `vm.swapusage` string |
| `full_disk_access` | Whether the server process can read TCC-protected folders |

### `scan`

Read-only. Measures every folder under a path.

| Argument | Type | Default | Notes |
|---|---|---|---|
| `path` | string | `"/"` | `"/"` = whole Data volume (incl. System Data), `"~"` = home, or any folder |
| `wait_seconds` | integer | `45` | 0–110. How long to block waiting for completion |
| `rescan` | boolean | `false` | Ignore the cached result for this path |

Behaviour:

- Runs in the background. If it finishes within `wait_seconds` you get the **summary**; otherwise you get
  **progress** (`status: "scanning"`, `files_so_far`, `size_so_far`, `elapsed_seconds`, `current`) and should call
  `scan_status` later. A whole-disk scan of a ~250 GB disk typically takes a few minutes.
- The latest finished scan is cached and reused by `list_folder`, `largest_files` and `cleanup_suggestions`. Calling
  `scan` again for the same path returns the cache (`cached: true`) unless `rescan` is set.
- Starting a scan of a different path cancels the running one.

Summary fields: `path`, `total`, `bytes`, `files`, `seconds`, `top_level[]` (15 biggest children),
`biggest_folders[]` (up to 15 deepest folders still ≥ 1 GB), `largest_files[]` (15), `unreadable_folders`, plus for
whole-disk scans `data_volume_used` and `not_visible_to_scan`. `partial: true` if the scan was cancelled; `stale` if
items were deleted since.

Folder/file entries look like:

```jsonc
{
  "name": "huggingface",
  "path": "/Users/me/.cache/huggingface",
  "kind": "folder",
  "size": "38.2 GB",
  "bytes": 38200000000,
  "files": 412,
  "protected": "top-level or system folder. Open it and clean inside instead."   // only when deletion is blocked
}
```

`kind` is `folder`, `package` (e.g. `.app`, `.photoslibrary`), `file`, or `group of small files (<1 MB each)`.
`unreadable: true` marks folders the server couldn't list.

### `scan_status`

Read-only. No arguments. Returns progress while a scan runs, the last summary when done, or `status: "idle"`.

### `list_folder`

Read-only. Children of one folder, biggest first.

| Argument | Type | Default | Notes |
|---|---|---|---|
| `path` | string | — (required) | e.g. `"~/Library"`, `"/Library/Caches"` |
| `limit` | integer | `30` | 1–300 |

If the last scan covers the path, its data is used (`source: "last scan"`). Otherwise the folder is measured on the
spot (`source: "fresh scan"`, up to 90 s; if that's not enough you get `partial` and should use `scan` instead).
`more_children` tells you how many were cut off by `limit`.

### `largest_files`

Read-only. Requires a previous `scan`.

| Argument | Type | Default | Notes |
|---|---|---|---|
| `limit` | integer | `30` | 1–300 |
| `min_mb` | integer | `50` | The scanner only records files ≥ 50 MB, so lower values have no effect |
| `under_path` | string | — | Only files inside this folder |

Returns `count`, `total` and `files[]` (`path`, `size`, `bytes`).

### `cleanup_suggestions`

Read-only. No arguments. Lists the known space hogs from the [cleanup catalog](SAFETY.md#cleanup-catalog) that exist
on this Mac, biggest first:

```json
{
  "title": "npm cache",
  "path": "/Users/me/.npm/_cacache",
  "size": "4.1 GB",
  "bytes": 4100000000,
  "safety": "safe",
  "what": "Package download cache.",
  "clean_with": "clean_target",
  "terminal_command": "npm cache clean --force"
}
```

`safety` is `safe` (rebuilds itself), `review` (user data, check first) or `caution` (use the owning app's tool).
Targets whose `clean_with` isn't `clean_target` (Docker, Ollama, simulators, swap…) can't be bulk-cleaned; use the
`terminal_command` or the owning app. Also returns `safe_to_clear_total`.

### `clean_target` ⚠️ destructive

Empties one cleanup target: deletes what's inside, keeps the folder.

| Argument | Type | Default | Notes |
|---|---|---|---|
| `path` | string | — (required) | Must exactly match a `path` from `cleanup_suggestions` |
| `mode` | `"trash"` \| `"delete"` | `"trash"` | `trash` moves contents to the Trash; `delete` removes them permanently |

- Only catalog targets with `clean_with: "clean_target"` are accepted; anything else is refused.
- The Trash target (`~/.Trash`) is always emptied permanently.
- Protected items are skipped.
- Returns `before`, `after`, `cleared` and any `failed` items (first 20).

### `move_to_trash` ⚠️ destructive (recoverable)

| Argument | Type | Notes |
|---|---|---|
| `paths` | string[] (required) | Files or folders |

Each path is checked against the [protected list](SAFETY.md#protected-paths); protected or missing paths are returned
in `not_moved` with a reason. Moved items appear in `moved_to_trash` with their size and any warning (e.g. iCloud).
Space is only freed once the Trash is emptied (`clean_target` with `~/.Trash`).

### `reveal_in_finder`

| Argument | Type | Notes |
|---|---|---|
| `path` | string (required) | Opens Finder with the item selected (`open -R`) |

## Example prompts

- "What's filling my disk?"
- "Why is System Data 160 GB? Break it down."
- "Scan my home folder and show the 10 biggest folders in ~/Library."
- "Which caches are safe to clear? Clear the safe ones permanently."
- "List videos over 1 GB under ~/Movies and move the ones older than a year to the Trash."
- "How much space are Time Machine local snapshots using?"
- "Empty the Trash."

## Protocol details

Implemented methods:

| Method | Response |
|---|---|
| `initialize` | Echoes the client's `protocolVersion` (default `2025-06-18`), `capabilities.tools`, `serverInfo`, `instructions` |
| `notifications/initialized` (and any notification) | Ignored |
| `ping` | `{}` |
| `tools/list` | 9 tool definitions with JSON Schemas and `readOnlyHint` / `destructiveHint` annotations |
| `tools/call` | `{ content: [{ type: "text", text: "<json>" }], isError }` |
| `resources/list`, `prompts/list` | Empty lists |
| anything else | JSON-RPC error `-32601` |

Malformed JSON gets error `-32700`. JSON-RPC batches (arrays) are accepted. Diagnostics go to **stderr** prefixed
`[spacelens]`; stdout carries only protocol messages. The server exits when stdin closes.

## Testing by hand

```bash
BIN=~/Applications/SpaceLens.app/Contents/MacOS/SpaceLens

printf '%s\n' \
  '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18"}}' \
  '{"jsonrpc":"2.0","id":2,"method":"tools/list"}' \
  '{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"disk_overview","arguments":{}}}' \
  | "$BIN" --mcp
```

Or with the MCP Inspector:

```bash
npx @modelcontextprotocol/inspector ~/Applications/SpaceLens.app/Contents/MacOS/SpaceLens --mcp
```

## Troubleshooting

| Symptom | Cause / fix |
|---|---|
| Tools don't show up in Claude Desktop | Switch on? Fully quit Claude (⌘Q) and reopen. Check the `spacelens` entry in `claude_desktop_config.json` points at an existing binary. |
| Tools don't show up in Claude Code | Start a new session. `claude mcp list` should list `spacelens`. |
| Claude Code switch error "claude native binary not installed" | A broken npm install of Claude Code is first on your PATH. SpaceLens tries every `claude` it finds, then writes `~/.claude.json` directly. Fix the CLI with `npm uninstall -g @anthropic-ai/claude-code` and the native installer. |
| Many `unreadable_folders` / small System Data numbers | The client app lacks Full Disk Access (see [Permissions](#permissions)). |
| `scan` keeps returning progress | Normal for whole-disk scans. Call `scan_status` every ~30 s. |
| `largest_files` says "No scan yet" | Each server process has its own cache; run `scan` first in that session. |
