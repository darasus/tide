//! User settings, kept as a GPUI global and saved to
//! `~/Library/Application Support/Tide/settings.json` on every change.

use std::path::PathBuf;

use gpui::{App, Global};
use serde::{Deserialize, Serialize};

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct Settings {
    /// Where new torrents are saved. Torrents already added keep their folder.
    pub download_dir: PathBuf,
    /// Bytes per second; `None` is unlimited.
    pub download_limit: Option<u32>,
    pub upload_limit: Option<u32>,
    /// When off, a torrent is paused as soon as it finishes downloading.
    pub keep_seeding: bool,
    /// Listen for peers on `port`, and ask the router to forward it (UPnP).
    /// Applied at launch.
    pub accept_incoming: bool,
    pub port: u16,
    pub auto_update: bool,
    pub network_notice_seen: bool,
}

impl Default for Settings {
    fn default() -> Self {
        Self {
            download_dir: dirs::download_dir()
                .or_else(|| dirs::home_dir().map(|h| h.join("Downloads")))
                .unwrap_or_else(|| PathBuf::from("/tmp")),
            download_limit: None,
            upload_limit: None,
            keep_seeding: false,
            accept_incoming: false,
            port: random_port(),
            auto_update: true,
            network_notice_seen: false,
        }
    }
}

/// A port in the dynamic range, picked once and then kept, so peers that know us can return.
fn random_port() -> u16 {
    let nanos = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.subsec_nanos())
        .unwrap_or(0);
    49152 + (nanos % 16000) as u16
}

fn path() -> Option<PathBuf> {
    Some(dirs::config_dir()?.join("Tide").join("settings.json"))
}

impl Settings {
    /// Reads the saved settings, falling back to defaults for anything missing or unreadable.
    /// The defaults are written back so values picked at random, like `port`, stay put.
    pub fn load() -> Self {
        let saved = path()
            .and_then(|p| std::fs::read(p).ok())
            .and_then(|bytes| match serde_json::from_slice(&bytes) {
                Ok(s) => Some(s),
                Err(e) => {
                    log::warn!("ignoring unreadable settings: {e}");
                    None
                }
            });
        let settings: Settings = saved.unwrap_or_default();
        settings.save();
        settings
    }

    fn save(&self) {
        let Some(path) = path() else { return };
        let write = || -> anyhow::Result<()> {
            std::fs::create_dir_all(path.parent().unwrap())?;
            let tmp = path.with_extension("json.tmp");
            std::fs::write(&tmp, serde_json::to_vec_pretty(self)?)?;
            std::fs::rename(&tmp, &path)?;
            Ok(())
        };
        if let Err(e) = write() {
            log::warn!("couldn't save settings: {e:#}");
        }
    }

    pub fn get(cx: &App) -> &Self {
        &cx.global::<Store>().0
    }

    /// Changes the settings, saves them, and lets observers (`cx.observe_global::<Store>`) react.
    pub fn update(cx: &mut App, f: impl FnOnce(&mut Settings)) {
        let mut next = Self::get(cx).clone();
        f(&mut next);
        if next != *Self::get(cx) {
            next.save();
            cx.set_global(Store(next));
            cx.refresh_windows();
        }
    }
}

pub struct Store(pub Settings);

impl Global for Store {}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn upgrades_require_review_without_resetting_preferences() {
        let old: Settings = serde_json::from_str(
            r#"{"keep_seeding":true,"accept_incoming":true,"auto_update":false,"port":51321}"#,
        )
        .unwrap();
        assert!(!old.network_notice_seen);
        assert!(old.keep_seeding && old.accept_incoming && !old.auto_update);
        assert_eq!(old.port, 51321);
        let reviewed = Settings {
            network_notice_seen: true,
            ..old
        };
        let saved = serde_json::to_vec(&reviewed).unwrap();
        assert_eq!(
            serde_json::from_slice::<Settings>(&saved).unwrap(),
            reviewed
        );
    }

    #[test]
    fn fresh_install_starts_with_incoming_and_seeding_off() {
        let s = Settings::default();
        assert!(!s.network_notice_seen && !s.keep_seeding && !s.accept_incoming);
    }
}
