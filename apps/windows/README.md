# Tide for Windows

This is an unsigned development build for x64 Windows. It uses WPF and the same Rust engine as Tide for Mac. The portable ZIP includes the .NET runtime. Keep the executable, engine DLL and notices together when extracting it. Windows signing, an installer and automatic updates are still pending.

## Build from source

Use a Windows x64 machine with Git, PowerShell 7.4+, .NET 10 SDK, Python 3, stable Rust (MSVC toolchain with rust-docs) and Visual Studio Build Tools with Desktop development with C++. From the repository root, run

```powershell
rustup component add rust-docs
pwsh -File apps/windows/build.ps1
```

This produces a community ZIP in `dist`. Move the output directory before rebuilding. To test the 14-day trial and activation flow instead, add `-Store`. This edition uses the production license endpoint. Both builds run an isolated smoke test using a synthetic local torrent, with peer discovery disabled. The test checks the UI, engine controls, trial persistence and Windows data protection without claiming a license slot.

## Use Tide

Extract the ZIP into its own folder and launch `Tide.exe`. Review the [privacy notice](Privacy.txt) before connecting. Change the download folder, incoming connections or speed limits in Settings.

With no transfers, use **Paste Magnet** or **Open Torrent**. Once a transfer starts, use the same keyboard shortcuts, drag files onto the window, or right-click the background for the File commands.

| Action | Shortcut |
| --- | --- |
| Open .torrent files | Ctrl+O |
| Paste magnet links | Ctrl+V |
| File commands | Alt+F |
| Settings | Ctrl+, |
| Return to transfers | Ctrl+1 or Escape |

Use the three controls on each row to pause or resume, reveal the file in Explorer or remove the transfer. Removing keeps downloaded files. Alt-click the remove icon or right-click and choose **Delete Files…** to permanently delete the files after confirmation. The Filter menu offers All, Downloading, Seeding and Paused.

In a trial build, select **Settings → License** to enter a key. The same key covers five running installations across Mac and Windows. Activation and startup require an internet connection. Tide checks every five minutes and stops transfers after 15 minutes without a successful check. Exit Tide to release a slot immediately.

## GitHub Actions

The Windows workflow builds and runs the trial smoke test on Windows Server 2025. Pull requests and pushes to main upload no binaries. For a private copy of an unsigned test build, run the workflow manually and supply the base64 encoding of a binary OpenPGP **public** key in the recipient field. Keep your secret key local. Download the one-day artifact and use `gpg --output Tide-Trial.zip --decrypt Tide-Trial.zip.gpg`. The screenshots use synthetic data.

## Artwork

The WPF resources use PNG exports of the Mac client’s SVGs. Regenerate them on macOS from the repository root with `sips -s format png assets/download.svg --out apps/windows/download.png` and `sips -s format png assets/swell.svg --out apps/windows/swell.png`.
