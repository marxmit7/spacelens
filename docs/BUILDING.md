# Building SpaceLens

## Requirements

- macOS 13 Ventura or later (Apple silicon or Intel)
- Xcode **Command Line Tools** — `xcode-select --install`. Full Xcode works too but isn't needed.
- ~600 MB free disk space for the build (the script removes its cache afterwards when the disk is nearly full)

There are no package dependencies; `Package.swift` declares a single executable target.

## build.sh

```bash
./build.sh            # build SpaceLens.app in the project folder
./build.sh --run      # build and open it
./build.sh --install  # build, copy to ~/Applications/SpaceLens.app, open it
```

What it does:

1. `swift build -c release`
2. Assembles `SpaceLens.app` (`Contents/MacOS/SpaceLens`, `Info.plist`, `PkgInfo`)
3. Signs it (see below)
4. Removes the quarantine attribute
5. If less than ~2 GB is free, deletes `.build/` to give the space back
6. Prints the Full Disk Access steps and the MCP command line

The script is kept pure ASCII and brace-expands every variable (`${APP}`), because macOS's bash 3.2 can swallow
multibyte characters into variable names.

## Code signing

On the first build the script creates a self-signed code-signing certificate, **"SpaceLens Local Signing"**, with
`/usr/bin/openssl` and imports it into your login keychain (`security import … -T /usr/bin/codesign`). macOS may ask
whether `codesign` can use the key — choose **Always Allow**.

Why: macOS privacy permissions (Full Disk Access) are tied to the app's code signature. An ad-hoc signature changes
with every build, so the toggle in System Settings would stay on but silently stop applying. A stable certificate
keeps the grant across rebuilds.

If the certificate can't be created or used, the script falls back to ad-hoc signing and tells you; you'll then need
to remove and re-add SpaceLens under Full Disk Access after each rebuild.

To remove the certificate later: Keychain Access → login → My Certificates → "SpaceLens Local Signing" → Delete.

## Running from Xcode / `swift run`

`swift run` works for quick UI checks, but the process isn't an `.app` bundle, so privacy prompts and Full Disk Access
behave differently. Use `./build.sh --run` for anything involving permissions.

To try the MCP server without building the bundle:

```bash
swift build -c release
"$(swift build -c release --show-bin-path)/SpaceLens" --mcp
```

## Known toolchain gotchas

### `external macro implementation type 'SwiftUIMacros.StateMacro' could not be found`

In recent SDKs SwiftUI's `@State` is implemented as a Swift macro, and the macro plugin (`SwiftUIMacros`) ships only
with full Xcode — not the Command Line Tools. SpaceLens therefore **doesn't use `@State`**. When adding views, keep
state in `AppState` (`@Published`) and pass bindings with `$state.someProperty` or `Binding(get:set:)`.
`@StateObject`, `@ObservedObject`, `@EnvironmentObject` and `@Published` are fine.

### `the compiler is unable to type-check this expression in reasonable time`

Usually a large view builder with nested ternaries or literals. Split it into small `View` structs or computed
properties, and give ternaries explicit types (`Color.red`, `Font.Weight.semibold`).

### Heterogeneous dictionary literals

The MCP server builds JSON with `[String: Any]`. Give mixed-type literals a type annotation
(`let d: [String: Any] = [...]`) or build them through the `tool` / `schema` / `prop` helpers.

### "No space left on device"

Empty the Trash, clear `~/Library/Developer/Xcode/DerivedData`, or run SpaceLens itself from a previous build.

## Releasing

There's no notarised release yet. To share a build with someone else you'd need a Developer ID certificate and
notarisation; locally built and locally signed copies run fine on the Mac that built them.
