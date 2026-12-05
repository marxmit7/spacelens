# Safety model

SpaceLens deletes files, so it errs on the side of refusing. The same rules apply to the app and to the MCP server
(`Sources/SpaceLens/Safety.swift`).

## Contents

- [Protected paths](#protected-paths)
- [Warnings](#warnings)
- [Deletion modes](#deletion-modes)
- [Confirmation flow](#confirmation-flow)
- [Cleanup catalog](#cleanup-catalog)
- [What SpaceLens never does](#what-spacelens-never-does)

## Protected paths

Paths are normalised first (`/System/Volumes/Data/Users/x` → `/Users/x`, trailing slashes removed). A path is
**refused** when it is:

**Exactly one of these folders** (you can still clean *inside* them):

| System | Your home (`~`) |
|---|---|
| `/`, `/System`, `/Users`, `/Applications`, `/Library`, `/private`, `/private/var`, `/private/tmp`, `/usr`, `/usr/local`, `/bin`, `/sbin`, `/opt`, `/Volumes`, `/cores`, `/etc`, `/var`, `/tmp` | `~`, `~/Library`, `~/Library/Caches`, `~/Library/Application Support`, `~/Library/Containers`, `~/Library/Group Containers`, `~/Library/Preferences`, `~/Library/Logs`, `~/Library/Mobile Documents`, `~/Library/CloudStorage`, `~/Desktop`, `~/Documents`, `~/Downloads`, `~/Movies`, `~/Music`, `~/Pictures`, `~/Public`, `~/Applications`, `~/.Trash` |
| `/Library/Caches`, `/Library/Application Support`, `/Library/Logs`, `/Library/Preferences` | |

**Anywhere inside** these (managed by macOS):

`/System/`, `/bin/`, `/sbin/`, `/usr/` (except `/usr/local/`), `/private/etc/`, `/private/var/db/`,
`/private/var/vm/` (swap & sleep image), `/private/var/folders/` (live per-app temp/caches), `/private/var/protected/`,
`/Library/Apple/`, `/etc/`, `/var/`

**Hidden items at the root of the disk** — `/.Spotlight-V100`, `/.fseventsd`, `/.DocumentRevisions-V100`, …

In the Folders view, protected folders are labelled "protected". In MCP results they carry a `protected` field with
the reason.

## Warnings

Allowed, but the confirmation dialog (app) or tool result (MCP) carries a warning:

| Location | Warning |
|---|---|
| `~/Library/Mobile Documents/…` | iCloud Drive — deleting here deletes it from iCloud on all devices |
| `~/Library/CloudStorage/…` | Cloud-synced folder (Google Drive, Dropbox, OneDrive…) — deleting also deletes from the cloud |
| `~/Library/…`, `/Library/…` (except `Caches`) | App data — deleting may reset or break an app; quit it first |
| `/Applications/…` | Deleting an app here uninstalls it |

## Deletion modes

| Mode | How | Recoverable? | Where |
|---|---|---|---|
| **Move to Trash** | `FileManager.trashItem` | Yes, until the Trash is emptied | App, MCP `move_to_trash`, MCP `clean_target` (`mode: "trash"`) |
| **Delete permanently** | `FileManager.removeItem` | No | App, MCP `clean_target` (`mode: "delete"`), emptying the Trash |
| **Delete as Administrator** | `osascript … do shell script "/bin/rm -rf -- <quoted paths>" with administrator privileges` | No | **App only**, offered when a normal delete fails with a permission error and you click it. Still filtered by the protected list. SIP-protected files stay undeletable. |
| **Delete local snapshots** | `tmutil deletelocalsnapshots <date>` for each date, as administrator | No | App only (System Data page) |

The Trash lives on the same disk, so moving to Trash frees nothing until it's emptied. The app says so after every
trash operation.

## Confirmation flow

**App**

1. Protected items → the request is rejected with the reason; nothing is deleted.
2. Otherwise a dialog lists up to 6 items, the total size, any warnings, and "can't be undone" for permanent deletes.
3. Failures (e.g. permissions) are reported per item, with an optional **Delete as Administrator** button for
   non-protected items.

**MCP**

- `instructions` and the tool descriptions tell the model to state what will be removed and its size, and to get the
  user's agreement, before calling `clean_target` or `move_to_trash`.
- Both tools are annotated `destructiveHint: true`, so clients that honour annotations ask for approval.
- `clean_target` accepts only paths from the cleanup catalog whose mode is *Clean*; arbitrary folders can't be
  emptied through it.
- There is no MCP tool for admin deletes, permanent deletion of arbitrary paths, or snapshot deletion.

## Cleanup catalog

The known locations shown in *Quick Cleanup* and returned by `cleanup_suggestions` (only those that exist on your Mac
appear). *Clean* empties the folder's contents and keeps the folder; *Reveal only* targets must be cleaned with the
owning app or the command shown.

| Target | Path | Level | Action | Suggested command |
|---|---|---|---|---|
| Trash | `~/.Trash` | 🟢 safe | Clean (empties folder) — always permanent |  |
| App caches (yours) | `~/Library/Caches` | 🟢 safe | Clean (empties folder) | `brew cleanup --prune=all` |
| App caches (shared) | `/Library/Caches` | 🟢 safe | Clean (empties folder) |  |
| Xcode DerivedData | `~/Library/Developer/Xcode/DerivedData` | 🟢 safe | Clean (empties folder) |  |
| iOS DeviceSupport | `~/Library/Developer/Xcode/iOS DeviceSupport` | 🟢 safe | Clean (empties folder) |  |
| Xcode Archives | `~/Library/Developer/Xcode/Archives` | 🟠 check first | Clean (empties folder) |  |
| iOS Simulators | `~/Library/Developer/CoreSimulator` | 🟠 check first | Reveal only | `xcrun simctl delete unavailable` |
| Docker | `~/Library/Containers/com.docker.docker` | 🔴 use app tool | Reveal only | `docker system prune -a --volumes` |
| OrbStack | `~/.orbstack` | 🔴 use app tool | Reveal only | `orb list` |
| ~/.cache (models, pip, uv, torch...) | `~/.cache` | 🟠 check first | Clean (empties folder) |  |
| Ollama models | `~/.ollama/models` | 🟠 check first | Reveal only | `ollama list ; ollama rm <model>` |
| LM Studio models | `~/.lmstudio/models` | 🟠 check first | Reveal only |  |
| npm cache | `~/.npm/_cacache` | 🟢 safe | Clean (empties folder) | `npm cache clean --force` |
| Bun cache | `~/.bun/install/cache` | 🟢 safe | Clean (empties folder) |  |
| pnpm store | `~/Library/pnpm/store` | 🟢 safe | Clean (empties folder) | `pnpm store prune` |
| Gradle caches | `~/.gradle/caches` | 🟢 safe | Clean (empties folder) |  |
| Cargo registry | `~/.cargo/registry` | 🟢 safe | Clean (empties folder) |  |
| Rust toolchains | `~/.rustup/toolchains` | 🟠 check first | Reveal only | `rustup toolchain list` |
| Hyperframes | `~/.hyperframes` | 🟠 check first | Reveal only |  |
| VS Code cached data | `~/Library/Application Support/Code/CachedData` | 🟢 safe | Clean (empties folder) |  |
| Cursor cached data | `~/Library/Application Support/Cursor/CachedData` | 🟢 safe | Clean (empties folder) |  |
| iPhone / iPad backups | `~/Library/Application Support/MobileSync/Backup` | 🟠 check first | Reveal only |  |
| iOS software updates | `~/Library/iTunes/iPhone Software Updates` | 🟢 safe | Clean (empties folder) |  |
| Logs (yours) | `~/Library/Logs` | 🟢 safe | Clean (empties folder) |  |
| Logs (system) | `/Library/Logs` | 🟢 safe | Clean (empties folder) |  |
| Mail downloads | `~/Library/Containers/com.apple.mail/Data/Library/Mail Downloads` | 🟢 safe | Clean (empties folder) |  |
| Messages attachments | `~/Library/Messages/Attachments` | 🟠 check first | Reveal only |  |
| Downloads | `~/Downloads` | 🟠 check first | Reveal only |  |
| Movies | `~/Movies` | 🟠 check first | Reveal only |  |
| Swap & sleep image | `/private/var/vm` | 🔴 use app tool | Reveal only |  |
| Temporary files | `/private/var/folders` | 🔴 use app tool | Reveal only |  |

Levels:

- 🟢 **safe** — caches, logs and build output that apps recreate on demand.
- 🟠 **check first** — your own data (models, archives, downloads, backups). Look before deleting.
- 🔴 **use the app's tool** — managed by another program (Docker, OrbStack, the OS). Deleting files directly can
  corrupt it.

## What SpaceLens never does

- Delete anything without a confirmation (app) or an explicit tool call (MCP).
- Touch the sealed macOS system volume.
- Follow symlinks or cross into other volumes while scanning.
- Send data over the network.
- Store your admin password — admin actions go through the standard macOS prompt each time.
