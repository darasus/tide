<p align="center">
  <img src="assets/banner.svg" width="100%" alt="Tide, a small, fast torrent client for macOS: a Liquid Glass window listing three transfers">
</p>

<p align="center">
  <a href="https://github.com/darasus/tide/releases/latest"><img src="https://img.shields.io/github/v/release/darasus/tide?label=latest&color=2e86ff" alt="Latest release"></a>
  <img src="https://img.shields.io/badge/macOS-13%2B-555" alt="macOS 13 or later">
  <img src="https://img.shields.io/badge/Apple%20silicon%20%26%20Intel-555" alt="Apple silicon and Intel">
  <a href="LICENSE"><img src="https://img.shields.io/github/license/darasus/tide?color=555" alt="MIT license"></a>
</p>

<p align="center">
  <a href="https://github.com/darasus/tide/releases/latest"><img src="https://img.shields.io/badge/Download%20for%20Mac-2e86ff?style=for-the-badge&logo=apple&logoColor=white" height="40" alt="Download for Mac"></a>
</p>

---

- **Simple.** One window, one list of torrents. Paste a magnet link and it starts.
- **Native and light.** Written in Rust, and an 8 MB download.
- **Glass.** A translucent window with macOS 26's Liquid Glass, or vibrancy on older macOS.
- **Picks up where it left off.** Torrents resume after you quit Tide or restart your Mac.
- **Updates itself.** New versions install in the background; you restart when it suits you.
- **Signed and notarized** by Apple, so it opens like any other app. No ads, no tracking.

## Install

1. Download the `.dmg` for your Mac from the [latest release](https://github.com/darasus/tide/releases/latest):
   - **`arm64`** for Apple silicon (M1 and later)
   - **`x64`** for Intel

   Not sure which you have? Open the Apple menu › **About This Mac** and look at **Chip** (Apple) or **Processor** (Intel).
2. Open it and drag **Tide** into **Applications**.
3. Open Tide from Applications or Spotlight.

## Using Tide

**Add a torrent** in any of these ways:

- Click a magnet link in your browser.
- Double-click a `.torrent` file in Finder, or drop it on Tide's icon in the Dock.
- Copy a magnet link, then press **⌘V** in Tide or click **Paste Magnet**.
- Press **⌘O** or click **Open** to choose a `.torrent` file.
- Drag `.torrent` files onto the Tide window.

If another torrent app opens `.torrent` files instead, select one in Finder, choose **File › Get Info**, pick Tide under **Open with** and click **Change All**. Magnet links go to whichever torrent app macOS picks as the default. If that isn't Tide, use **⌘V** instead.

The graphs show total download and upload speeds over the last minute. Hover over either graph to see the peak. Choose **Downloading**, **Seeding**, or **Paused** to filter the list. The graphs always include all transfers.

Each row shows progress, size, speed and peers. Use the controls on the right or press **Tab** to move between controls and **Space** to activate one.

| Button | What it does |
| :---: | --- |
| ❙❙ / ▶ | Pause or resume the torrent |
| Magnifying glass | Show its files in Finder |
| ✕ | Remove it from the list, keeping its files. **⌥-click** and confirm to delete the files too. |

### Keyboard shortcuts

| Shortcut | Action |
| :---: | --- |
| **⌘V** | Add the magnet link on the clipboard |
| **⌘O** | Open a `.torrent` file |
| **⌘,** | Settings |
| **⌘Q** | Quit |

## Settings

Click the gear in the toolbar or choose **Tide › Settings…** (**⌘,**).

| Setting | What it does |
| --- | --- |
| **Save to** | The folder new downloads go to. Default: `~/Downloads`. |
| **Speed limits** | Cap download and upload speed. Takes effect immediately. |
| **Keep seeding when done** | Keep sharing finished downloads with other people. Turn it off to pause each torrent as soon as it finishes. |
| **Accept incoming connections** | Lets other peers connect to you, which usually makes downloads faster. Tide asks your router to open its port (UPnP). Takes effect the next time Tide opens. |
| **Check automatically** | Look for new versions of Tide. **Check Now** checks right away. |

## Updates

Tide looks for a new version shortly after it opens and then every 6 hours. When it finds one, it downloads and installs it in the background, then shows **Restart to update** at the top of the window. Click it when you're ready; your torrents carry on after the restart.

Tide only installs updates signed by this project's Apple Developer ID. To turn automatic checks off, switch off **Check automatically** in Settings.

## FAQ

<details>
<summary><b>Where do my downloads go?</b></summary>

To `~/Downloads` unless you changed **Save to** in Settings. A torrent with several files gets a folder of its own. Click the magnifying glass on a row to reveal it in Finder. The toolbar folder opens your download folder.
</details>

<details>
<summary><b>Why does a finished torrent say "Seeding"?</b></summary>

BitTorrent works because people share what they've downloaded. Seeding means Tide is uploading the finished torrent to others. Pause it with **❙❙**, set an upload limit, or turn off **Keep seeding when done** in Settings.
</details>

<details>
<summary><b>A download is stuck at 0 peers.</b></summary>

Nobody sharing that torrent is reachable right now. Give it a few minutes; if it never starts, the torrent may no longer have any seeders. Keeping **Accept incoming connections** on helps Tide reach more peers.
</details>

<details>
<summary><b>How do I uninstall Tide?</b></summary>

Quit Tide and drag it from Applications to the Trash. To remove its settings and torrent list as well, delete these folders:

- `~/Library/Application Support/Tide`
- `~/Library/Application Support/com.rqbit.session`

Your downloaded files are not touched.
</details>

<details>
<summary><b>Is this legal?</b></summary>

BitTorrent itself is legal and is widely used for Linux distributions, open datasets and free films such as Blender's open movies. Downloading copyrighted material you don't have the rights to is not. Tide is a tool: what you download is up to you.
</details>

## For developers

Tide is built with [GPUI](https://github.com/zed-industries/gpui), the UI framework behind the Zed editor, and the [librqbit](https://github.com/ikatson/rqbit) BitTorrent engine.

<details>
<summary><b>Build from source</b></summary>

You need Rust (stable) and the Xcode command line tools.

```bash
./scripts/bundle.sh          # release build → target/release/Tide.app
./scripts/bundle.sh debug    # debug build   → target/debug/Tide.app
./scripts/dmg.sh target/release/Tide.app arm64   # → dist/Tide-<version>-arm64.dmg + .zip
```

`gpui_platform` is built with `runtime_shaders`, so no Xcode Metal toolchain is needed, and with `font-kit`, which text rendering requires.

You can pass magnet links or `.torrent` paths on the command line: `Tide.app/Contents/MacOS/Tide <magnet-or-path>…`. Set `TIDE_NO_UPDATE=1` to skip the automatic update check.

The app icon is drawn in code by `scripts/icon.swift`. After changing it, run `./scripts/icon.sh` to regenerate `assets/icon.png` and `assets/Tide.icns`.

The banner at the top of this README is drawn by `scripts/banner.py` from the icon and the app's dark-theme colours. Run `python3 scripts/banner.py` to regenerate `assets/banner.svg`.
</details>

<details>
<summary><b>Releasing</b></summary>

Bump `version` in `Cargo.toml`, commit, then tag `vX.Y.Z` and push the tag. The release workflow builds the Apple silicon and Intel apps, packages each as a `.dmg` and a `.zip`, and publishes them to GitHub Releases. Installed copies pick the release up through the updater.

Release builds reuse a build cache that CI keeps warm on `main`, so a release takes about 7 minutes.

To sign and notarize, export your Developer ID Application certificate from Keychain Access as a `.p12`, then run:

```bash
./scripts/setup-signing.sh path/to/Certificates.p12
```

It checks the certificate and your Apple ID with Apple, then stores `MAC_CSC_LINK`, `MAC_CSC_KEY_PASSWORD`, `APPLE_ID`, `APPLE_APP_SPECIFIC_PASSWORD` and `APPLE_TEAM_ID` as repository secrets. Without them, releases are signed ad hoc, and macOS blocks the app until it is allowed in **System Settings › Privacy & Security**.
</details>

## License

[MIT](LICENSE)
