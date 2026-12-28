<p align="center">
  <img src="assets/banner.svg" width="100%" alt="Tide, a small, fast torrent client for macOS: a Liquid Glass window listing three transfers">
</p>

<p align="center">
  <a href="https://itstide.com/"><img src="https://img.shields.io/badge/latest-download-2e86ff" alt="Latest release"></a>
  <img src="https://img.shields.io/badge/macOS-13%2B-555" alt="macOS 13 or later">
  <img src="https://img.shields.io/badge/Apple%20silicon%20%26%20Intel-555" alt="Apple silicon and Intel">
  <a href="LICENSE"><img src="https://img.shields.io/github/license/darasus/tide?color=555" alt="MIT license"></a>
</p>

<p align="center">
  <a href="https://itstide.com/"><img src="https://img.shields.io/badge/Download%20for%20Mac-2e86ff?style=for-the-badge&logo=apple&logoColor=white" height="40" alt="Download for Mac"></a>
</p>

---

Tide shares one [Rust transfer engine](src/) between the [Mac app](Sources/Tide/) and the [Windows x64 app](apps/windows/). The Mac download is signed and notarized. The [Windows client](apps/windows/README.md) uses a signed x64 MSI for official releases. Both share the same 14-day trial policy and license key.

## Tide for Mac

- **Simple.** One window, one list of torrents. Paste a magnet link and it starts.
- **Native and light.** Built in Swift with SwiftUI and AppKit.
- **Glass.** A translucent window with macOS 26's Liquid Glass, or vibrancy on older macOS.
- **Picks up where it left off.** Torrents resume after you quit Tide or restart your Mac.
- **In-app updates.** Download signed updates in the background and install when you’re ready.
- **Signed with Developer ID and notarized by Apple.** No ads or built-in analytics.

## Install

You can build the complete macOS app for free from its MIT-licensed source. Official store builds include a 14-day trial. A €9.99 one-time purchase covers activation and signed updates. Earlier free releases continue to work.

1. Download the `.dmg` for your Mac from the [Tide website](https://itstide.com/):
   - **`arm64`** for Apple silicon (M1 and later)
   - **`x64`** for Intel

   Not sure which you have? Open the Apple menu › **About This Mac** and look at **Chip** (Apple) or **Processor** (Intel).
2. Open it and drag **Tide** into **Applications**.
3. Open Tide from Applications or Spotlight. Review sharing, incoming connections and updates, then choose **Start Tide**. Upgrading from an earlier version also shows this screen once and keeps your saved settings.

Lost your activation key? [Recover it using your checkout email](https://itstide.com/#recover) or [contact support privately](mailto:support@itstide.com).

## Before you connect

BitTorrent can expose your IP address and torrent identifiers to peers, trackers and discovery services. **Pieces can upload while downloading, even with seeding turned off.** Only download and share content you have permission to receive and redistribute.

Read [Privacy and use](Privacy.txt) for network activity, local storage, deletion and contact details. The same notice is available offline under **Tide › Privacy and Use**.

## Using Tide

**Add a torrent** in any of these ways:

- Click a magnet link in your browser.
- Double-click a `.torrent` file in Finder, or drop it on Tide's icon in the Dock.
- Copy a magnet link, then press **⌘V** in Tide or choose **File › Paste Magnet Link**.
- Press **⌘O** or choose **File › Open Torrent…** to select a `.torrent` file.
- Drag `.torrent` files onto the Tide window.

If another torrent app opens `.torrent` files instead, select one in Finder, choose **File › Get Info**, pick Tide under **Open with** and click **Change All**. Magnet links go to whichever torrent app macOS picks as the default. If that isn't Tide, use **⌘V** instead.

Closing the main window keeps downloads and uploads running in the background. Click Tide in the Dock to bring it back, or press **⌘Q** in Tide to quit.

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

Click the gear in the toolbar or choose **Tide › Settings…** (**⌘,**) to open Settings in the same window. Click the back arrow or press **⌘1** to return to transfers.

| Setting | What it does |
| --- | --- |
| **Save to** | The folder new downloads go to. Default: `~/Downloads`. |
| **Speed limits** | Cap download and upload speed. Takes effect immediately. |
| **Keep seeding when done** | Off by default on new installs. Tide requests a pause when it detects a completed transfer, including on restore. Resume a finished transfer to seed it for this session. |
| **Accept incoming connections** | Off by default on new installs. When enabled, Tide listens for peers and asks the router to forward a port using UPnP. Restart to apply changes. |
| **Check automatically for updates** | On activated official builds, check Tide at startup and every six hours, then download and verify new releases in the background. |

## Activation and updates

Buy the official build on the Tide site through Stripe. Save your key from the confirmation page or purchase email. Enter it under **Tide → Settings → License**. You can reinstall with the same key. One key covers up to five running Macs and Windows PCs combined. Start online. Tide checks every five minutes. Quit to release a slot, or reconnect within 15 minutes of the last successful check to keep transferring. After the trial, starting the engine, adding transfers and resuming require a key. Already running transfers can finish.

Default community builds have no trial, activation or automatic updates. Rebuild from source to update them.

On activated builds, choose **Check for Updates** in Settings or the Tide menu. If a newer version is available, Tide downloads it immediately. You can follow the progress in Settings or above the transfer list. After verification, click **Update and Restart** to install it and reopen Tide. Automatic checks use the same flow and wait for your click to install.

Tide only installs updates signed by this project's Apple Developer ID. To turn automatic checks off, switch off **Check automatically for updates** in Settings.

## FAQ

<details>
<summary><b>Where do my downloads go?</b></summary>

To `~/Downloads` unless you changed **Save to** in Settings. A torrent with several files gets a folder of its own. Click the magnifying glass on a row to reveal it in Finder. Choose **File › Open Download Folder** to open your download folder.
</details>

<details>
<summary><b>Why does a finished torrent say "Seeding"?</b></summary>

BitTorrent works because people share what they've downloaded. Seeding means Tide is uploading the finished torrent to others. Pause it with **❙❙**, set an upload limit, or turn off **Keep seeding when done** in Settings.
</details>

<details>
<summary><b>A download is stuck at 0 peers.</b></summary>

Nobody sharing that torrent is reachable right now. Give it a few minutes; if it never starts, the torrent may no longer have any seeders. Turning **Accept incoming connections** on helps Tide reach more peers.
</details>

<details>
<summary><b>How do I uninstall Tide?</b></summary>

Quit Tide and drag it from Applications to the Trash. To remove its settings and torrent list as well, delete these folders:

- `~/Library/Application Support/Tide`
- `~/Library/Application Support/com.rqbit.session`
- `~/Library/Caches/com.rqbit.dht`

Check whether other rqbit apps share these folders first. Downloads stored elsewhere are unaffected.
</details>

<details>
<summary><b>Is this legal?</b></summary>

Check the source, license and laws that apply where you live. Use authorized torrents, such as a Linux distribution shared by its publisher. Permission to watch or download a work may not include permission to upload it.
</details>

## For developers

The macOS application is a Swift package. SwiftUI draws the transfer list, settings and charts. AppKit handles the windows, menus and file associations. The app links the [librqbit](https://github.com/ikatson/rqbit) BitTorrent engine statically through the C interface in `Sources/CTide`. Rust code is confined to the engine library in `src/`. This keeps the existing rqbit session and resume files compatible.

<details>
<summary><b>Build from source</b></summary>

You need Xcode 26 or newer, stable Rust with the standard library documentation, and Python 3.9 or newer.

```bash
./scripts/bundle.sh          # release build → target/release/Tide.app
./scripts/bundle.sh debug    # debug build   → target/debug/Tide.app
./scripts/dmg.sh target/release/Tide.app arm64   # → dist/Tide-<version>-arm64.dmg + .zip
```

For development, run `cargo build --locked` before opening `Package.swift` in Xcode or running `swift test`. Rebuild the static library after changing Rust code. Use `cargo test --locked` to test concurrent imports. The bundle script also packages the app icon, file and URL handlers, and offline notices.

To try a separate session without restoring your regular transfers, run this from the repository root after a debug build.

```bash
TIDE_ISOLATED_ROOT="$(mktemp -d)" target/debug/Tide.app/Contents/MacOS/Tide
```

This redirects settings, the default downloads folder and session storage, and disables incoming connections, trackers, DHT, local discovery and automatic update checks. Store builds can still contact the activation service manually, but installation is disabled. Use local test torrents. Opening a remote URL can still contact its host.

You can pass magnet links or `.torrent` paths on the command line: `Tide.app/Contents/MacOS/Tide <magnet-or-path>…`. Set `TIDE_NO_UPDATE=1` to skip the automatic update check.

The app icon is drawn in code by `scripts/icon.swift`. After changing it, run `./scripts/icon.sh` to regenerate `assets/icon.png` and `assets/Tide.icns`.

The banner at the top of this README is drawn by `scripts/banner.py` from the icon and the app's dark-theme colours. Run `python3 scripts/banner.py` to regenerate `assets/banner.svg`.
</details>

<details>
<summary><b>Releasing</b></summary>

Every push to `main`, including a merged pull request, triggers **Tide release**. GitHub Actions assigns the next patch version, tests and signs both apps, then publishes the Mac installers, in-app updates and Windows MSI to [itstide.com](https://itstide.com/). Pull requests and tags run checks only. See [release setup](aws/README.md). The storefront and licensing service deploy separately from a private repository. Building the app from source requires no access to that repository.
</details>

## License

Tide is available under the [MIT license](LICENSE). Its dependencies have their own
[licenses](scripts/licenses/README.md). Each app bundle includes **Tide › Third-Party Notices**
with the source of option-ext, plus **Tide › Rust Library Notices**.
