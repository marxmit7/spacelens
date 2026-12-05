# Contributing

Thanks for helping! SpaceLens is small and dependency-free; please keep it that way.

## Setup

```bash
git clone https://github.com/marxmit7/spacelens.git
cd spacelens
./build.sh --run
```

See [docs/BUILDING.md](docs/BUILDING.md) for toolchain notes and [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) for how
the pieces fit.

## Guidelines

- **Target macOS 13** APIs. Guard anything newer with `if #available`.
- **No `@State`.** It breaks Command Line Tools builds (see BUILDING.md). Put view state in `AppState`.
- **Keep the UI on the main thread**; do disk work on `DispatchQueue.global` and hop back with `DispatchQueue.main.async`.
- **Safety first.** Any new way to delete files must go through `Safety.blockReason` and show a confirmation. New
  cleanup locations go in `CleanupCatalog` with an honest `SafetyLevel`; use `.revealOnly` plus a `tip` command when
  an app should clean its own data.
- **MCP:** never write to stdout outside the JSON-RPC transport (log to stderr). New tools need a JSON Schema,
  `readOnlyHint`/`destructiveHint`, and an entry in [docs/MCP.md](docs/MCP.md).
- **Small views.** Split big SwiftUI bodies into structs to keep the type-checker fast.
- Keep `build.sh` pure ASCII.

## Testing changes

- Scan your home folder and a whole-disk scan; compare totals with Finder's Get Info for a few folders.
- Try deleting a protected folder (e.g. `~/Library`) — it must be refused.
- MCP: pipe a few requests into `SpaceLens --mcp` (see [docs/MCP.md](docs/MCP.md#testing-by-hand)) or use
  `npx @modelcontextprotocol/inspector`.

## Pull requests

One topic per PR, a short description of what changed and how you tested it, and screenshots for UI changes.

## License of contributions

SpaceLens is licensed under the [PolyForm Noncommercial License 1.0.0](LICENSE.md). By submitting a pull request you
agree that your contribution is licensed under the same terms, and that the project owner may also offer it under
commercial licenses.

