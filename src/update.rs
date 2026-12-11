//! Self-updater. Asks GitHub for the latest release, downloads the zip built for this CPU,
//! checks that it is signed by our Developer ID team, and swaps it in for the running app
//! bundle. The new version runs from the next launch; `relaunch` gets there right away.

use std::{
    path::{Path, PathBuf},
    process::Command,
};

use anyhow::{Context as _, Result, bail};
use semver::Version;
use serde::Deserialize;

const REPO: &str = "darasus/tide";
/// Only builds signed with this team's Developer ID certificate are installed.
const REQUIREMENT: &str = concat!(
    r#"=identifier "dev.tide.app" and anchor apple generic"#,
    r#" and certificate 1[field.1.2.840.113635.100.6.2.6] exists"#,
    r#" and certificate leaf[field.1.2.840.113635.100.6.1.13] exists"#,
    r#" and certificate leaf[subject.OU] = "F7V5WN6QMV""#,
);
const ARCH: &str = if cfg!(target_arch = "aarch64") {
    "arm64"
} else {
    "x64"
};

pub enum Outcome {
    UpToDate,
    Installed(Version),
}

#[derive(Deserialize)]
struct Release {
    tag_name: String,
    assets: Vec<Asset>,
}

#[derive(Deserialize)]
struct Asset {
    name: String,
    browser_download_url: String,
}

pub fn current_version() -> Version {
    Version::parse(env!("CARGO_PKG_VERSION")).expect("crate version is semver")
}

/// The `.app` this process runs from, if it runs from one it could replace: not `cargo run`,
/// not a mounted DMG, and not a translocated copy macOS made of an app it still quarantines.
pub fn installed_bundle() -> Option<PathBuf> {
    let exe = std::env::current_exe().ok()?.canonicalize().ok()?;
    let bundle = exe.parent()?.parent()?.parent()?; // Tide.app/Contents/MacOS/Tide
    let path = bundle.to_str()?;
    if !path.ends_with(".app")
        || path.starts_with("/Volumes/")
        || path.contains("/AppTranslocation/")
    {
        return None;
    }
    Some(bundle.to_path_buf())
}

/// Installs the latest release over `bundle` if it is newer than this build.
pub async fn check_and_install(bundle: PathBuf) -> Result<Outcome> {
    let client = reqwest::Client::builder()
        .user_agent(concat!("Tide/", env!("CARGO_PKG_VERSION")))
        .build()?;
    let release: Release = client
        .get(format!(
            "https://api.github.com/repos/{REPO}/releases/latest"
        ))
        .header("Accept", "application/vnd.github+json")
        .send()
        .await?
        .error_for_status()
        .context("couldn't reach GitHub")?
        .json()
        .await?;

    let latest = Version::parse(release.tag_name.trim_start_matches('v'))
        .with_context(|| format!("unexpected release tag {}", release.tag_name))?;
    if latest <= current_version() {
        return Ok(Outcome::UpToDate);
    }

    let name = format!("Tide-{latest}-{ARCH}.zip");
    let asset = release
        .assets
        .iter()
        .find(|a| a.name == name)
        .with_context(|| format!("release {latest} has no {name}"))?;
    let zip = client
        .get(&asset.browser_download_url)
        .send()
        .await?
        .error_for_status()?
        .bytes()
        .await
        .context("download failed")?;

    tokio::task::spawn_blocking(move || install(&bundle, &zip)).await??;
    Ok(Outcome::Installed(latest))
}

fn install(bundle: &Path, zip: &[u8]) -> Result<()> {
    // Stage next to the bundle so both renames stay on one volume.
    let parent = bundle.parent().context("app has no parent folder")?;
    let staging = tempfile::Builder::new()
        .prefix(".tide-update-")
        .tempdir_in(parent)
        .with_context(|| format!("can't write to {}", parent.display()))?;

    let zip_path = staging.path().join("update.zip");
    std::fs::write(&zip_path, zip)?;
    run(Command::new("/usr/bin/ditto")
        .args(["-x", "-k"])
        .arg(&zip_path)
        .arg(staging.path()))
    .context("couldn't unpack the update")?;

    let new = staging.path().join("Tide.app");
    run(Command::new("/usr/bin/codesign")
        .args(["--verify", "--deep", "--strict", "-R", REQUIREMENT])
        .arg(&new))
    .context("the update isn't signed by Tide's developer; not installing it")?;

    // The running process keeps its already-open executable; the swap only affects new launches.
    let old = staging.path().join("Old.app");
    std::fs::rename(bundle, &old)?;
    if let Err(e) = std::fs::rename(&new, bundle) {
        std::fs::rename(&old, bundle)?;
        return Err(e.into());
    }
    Ok(()) // dropping `staging` deletes the old version
}

fn run(cmd: &mut Command) -> Result<()> {
    let out = cmd.output()?;
    if !out.status.success() {
        bail!("{}", String::from_utf8_lossy(&out.stderr).trim());
    }
    Ok(())
}

/// Opens `bundle` again once this process has exited. Call right before quitting.
pub fn relaunch(bundle: &Path) -> Result<()> {
    Command::new("/bin/sh")
        .args([
            "-c",
            r#"while kill -0 "$1" 2>/dev/null; do sleep 0.1; done; exec /usr/bin/open "$2""#,
            "sh",
        ])
        .arg(std::process::id().to_string())
        .arg(bundle)
        .spawn()?;
    Ok(())
}
