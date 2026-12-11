//! Thin wrapper around a librqbit `Session`, running on its own tokio runtime
//! so the GPUI main thread never blocks on network or disk work.

use std::{net::Ipv6Addr, num::NonZeroU32, path::PathBuf, sync::Arc, time::Duration};

use anyhow::Result;
use librqbit::{
    AddTorrent, AddTorrentOptions, ListenerOptions, Session, SessionOptions,
    SessionPersistenceConfig, TorrentStatsState, api::TorrentIdOrHash, limits::LimitsConfig,
};

use crate::settings::Settings;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Status {
    Starting,
    Downloading,
    Seeding,
    Paused,
    Error,
}

#[derive(Clone, Debug)]
pub struct Torrent {
    pub id: usize,
    pub name: String,
    pub status: Status,
    pub progress: f32,
    pub done_bytes: u64,
    pub total_bytes: u64,
    pub down_bps: u64,
    pub up_bps: u64,
    pub peers: u32,
    pub eta: Option<Duration>,
    pub error: Option<String>,
    pub path: PathBuf,
}

pub struct Engine {
    rt: tokio::runtime::Runtime,
    session: Arc<Session>,
}

impl Engine {
    pub fn start(settings: &Settings) -> Result<Arc<Self>> {
        let rt = tokio::runtime::Builder::new_multi_thread()
            .enable_all()
            .thread_name("tide-engine")
            .build()?;

        let opts = |listen: Option<ListenerOptions>| SessionOptions {
            fastresume: true,
            persistence: Some(SessionPersistenceConfig::Json { folder: None }),
            listen,
            ratelimits: LimitsConfig {
                download_bps: settings.download_limit.and_then(NonZeroU32::new),
                upload_bps: settings.upload_limit.and_then(NonZeroU32::new),
            },
            ..Default::default()
        };
        let dir = settings.download_dir.clone();
        let session = if settings.accept_incoming {
            let listen = ListenerOptions {
                listen_addr: (Ipv6Addr::UNSPECIFIED, settings.port).into(),
                enable_upnp_port_forwarding: true,
                ..Default::default()
            };
            match rt.block_on(Session::new_with_opts(dir.clone(), opts(Some(listen)))) {
                Ok(session) => session,
                Err(e) => {
                    // Most likely the port is taken; still work, just without incoming peers.
                    log::warn!(
                        "listening on port {} failed ({e:#}); continuing without",
                        settings.port
                    );
                    rt.block_on(Session::new_with_opts(dir, opts(None)))?
                }
            }
        } else {
            rt.block_on(Session::new_with_opts(dir, opts(None)))?
        };

        Ok(Arc::new(Self { rt, session }))
    }

    /// Applies speed limits to the running session; `None` is unlimited.
    pub fn set_limits(&self, download: Option<u32>, upload: Option<u32>) {
        let limits = &self.session.ratelimits;
        limits.set_download_bps(download.and_then(NonZeroU32::new));
        limits.set_upload_bps(upload.and_then(NonZeroU32::new));
    }

    /// Runs `fut` on the engine's tokio runtime (reqwest and friends need one).
    pub fn spawn<F>(&self, fut: F) -> tokio::task::JoinHandle<F::Output>
    where
        F: std::future::Future + Send + 'static,
        F::Output: Send + 'static,
    {
        self.rt.spawn(fut)
    }

    pub fn add_magnet(
        self: &Arc<Self>,
        uri: String,
        folder: PathBuf,
    ) -> tokio::task::JoinHandle<Result<()>> {
        let session = self.session.clone();
        self.rt.spawn(async move {
            session
                .add_torrent(AddTorrent::from_url(uri), Some(Self::add_opts(folder)))
                .await?;
            Ok(())
        })
    }

    pub fn add_file(
        self: &Arc<Self>,
        path: PathBuf,
        folder: PathBuf,
    ) -> tokio::task::JoinHandle<Result<()>> {
        let session = self.session.clone();
        self.rt.spawn(async move {
            let bytes = tokio::fs::read(&path).await?;
            session
                .add_torrent(AddTorrent::from_bytes(bytes), Some(Self::add_opts(folder)))
                .await?;
            Ok(())
        })
    }

    fn add_opts(folder: PathBuf) -> AddTorrentOptions {
        AddTorrentOptions {
            overwrite: true,
            output_folder: Some(folder.to_string_lossy().into_owned()),
            ..Default::default()
        }
    }

    pub fn pause(self: &Arc<Self>, id: usize) {
        let session = self.session.clone();
        self.rt.spawn(async move {
            if let Some(handle) = session.get(TorrentIdOrHash::Id(id)) {
                let _ = session.pause(&handle).await;
            }
        });
    }

    pub fn toggle(self: &Arc<Self>, id: usize) {
        let session = self.session.clone();
        self.rt.spawn(async move {
            let Some(handle) = session.get(TorrentIdOrHash::Id(id)) else {
                return;
            };
            let _ = if handle.is_paused() {
                session.unpause(&handle).await
            } else {
                session.pause(&handle).await
            };
        });
    }

    pub fn remove(self: &Arc<Self>, id: usize, delete_files: bool) {
        let session = self.session.clone();
        self.rt.spawn(async move {
            let _ = session.delete(TorrentIdOrHash::Id(id), delete_files).await;
        });
    }

    /// Snapshot of every torrent. Cheap: reads in-memory counters only.
    pub fn snapshot(&self) -> Vec<Torrent> {
        let mut list = self.session.with_torrents(|iter| {
            iter.map(|(id, h)| {
                let s = h.stats();
                let live = s.live.as_ref();
                let status = match s.state {
                    TorrentStatsState::Initializing { .. } => Status::Starting,
                    TorrentStatsState::Paused => Status::Paused,
                    TorrentStatsState::Error => Status::Error,
                    TorrentStatsState::Live if s.finished => Status::Seeding,
                    TorrentStatsState::Live => Status::Downloading,
                };
                let progress = if s.total_bytes == 0 {
                    0.0
                } else {
                    (s.progress_bytes as f64 / s.total_bytes as f64) as f32
                };
                let down_bps = live.map(|l| l.download_speed.as_bytes()).unwrap_or(0);
                let remaining = s.total_bytes.saturating_sub(s.progress_bytes);
                let eta = (down_bps > 0 && remaining > 0)
                    .then(|| Duration::from_secs(remaining / down_bps));
                let name = h.name().unwrap_or_else(|| "Fetching metadata…".into());
                Torrent {
                    id,
                    path: h.output_folder().join(&name),
                    name,
                    status,
                    progress,
                    done_bytes: s.progress_bytes,
                    total_bytes: s.total_bytes,
                    down_bps,
                    up_bps: live.map(|l| l.upload_speed.as_bytes()).unwrap_or(0),
                    peers: live.map(|l| l.snapshot.peer_stats.live).unwrap_or(0),
                    eta,
                    error: s.error.clone(),
                }
            })
            .collect::<Vec<_>>()
        });
        list.sort_by_key(|t| std::cmp::Reverse(t.id));
        list
    }
}
