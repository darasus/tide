# Tide

A minimal, liquid-glass torrent client for macOS, written in Rust.

- **UI:** [GPUI](https://github.com/zed-industries/gpui) on a transparent window over a native `NSGlassEffectView` (macOS 26+ Liquid Glass; falls back to vibrancy on older systems).
- **Engine:** [librqbit](https://github.com/ikatson/rqbit) on its own tokio runtime. Session is persisted and resumes on launch. Downloads go to `~/Downloads`.

## Install

Download the `.dmg` for your Mac from [Releases](https://github.com/darasus/tide/releases): `arm64` for Apple silicon, `x64` for Intel. Drag Tide to Applications.

Builds are signed ad hoc until a Developer ID is configured: the first time, macOS will block it. Open **System Settings → Privacy & Security** and choose **Open Anyway**.

## Use

| Action | How |
| --- | --- |
| Add magnet | Copy a magnet link, press **⌘V** |
| Add .torrent | **⌘O**, or drag files onto the window |
| Pause / resume / reveal | Hover a row |
| Remove | ✕ — **⌥-click** also deletes the files |

You can also pass magnets or `.torrent` paths on the command line: `Tide.app/Contents/MacOS/Tide <magnet-or-path>…`

### Updates

Tide checks GitHub for a new release shortly after launch and every 6 hours, or on demand from **Tide → Check for Updates…**. It installs a new version only if it is signed with the project's Developer ID, then shows **Restart to update**. Set `TIDE_NO_UPDATE=1` to turn the automatic check off.

## Build

Needs Rust (stable) and Xcode command line tools.

```bash
./scripts/bundle.sh                    # release build → target/release/Tide.app
./scripts/bundle.sh debug              # debug build   → target/debug/Tide.app
./scripts/dmg.sh target/release/Tide.app arm64   # → dist/Tide-<version>-arm64.dmg + .zip
```

`gpui_platform` is built with `runtime_shaders` (no Xcode Metal Toolchain needed) and `font-kit` (required for text).

## Releasing

Bump `version` in `Cargo.toml`, commit, tag `vX.Y.Z` and push the tag. The release workflow builds Apple silicon and Intel apps, packages each as a `.dmg` and `.zip`, and publishes them to GitHub Releases.

To sign and notarize, export your Developer ID Application certificate from Keychain Access as a `.p12`, then run:

```sh
./scripts/setup-signing.sh path/to/DeveloperID.p12
```

It checks the certificate and your Apple ID with Apple, then stores `MAC_CSC_LINK`, `MAC_CSC_KEY_PASSWORD`, `APPLE_ID`, `APPLE_APP_SPECIFIC_PASSWORD` and `APPLE_TEAM_ID` as repository secrets. Without them the app is signed ad hoc, and macOS blocks it until it is allowed in System Settings → Privacy & Security.

## License

MIT
