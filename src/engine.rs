//! Thin wrapper around a librqbit `Session`, running on its own tokio runtime
//! so the Swift main thread never blocks on network or disk work.

use std::{
    net::Ipv6Addr,
    num::NonZeroU32,
    path::{Component, PathBuf},
    sync::Arc,
};

use anyhow::Result;
use librqbit::{
    AddTorrent, AddTorrentOptions, AddTorrentResponse, ByteBufOwned, ListenerOptions, Magnet,
    ManagedTorrent, Session, SessionOptions, SessionPersistenceConfig, TorrentStatsState,
    ValidatedTorrentMetaV1Info, api::TorrentIdOrHash, limits::LimitsConfig,
};

use serde::{Deserialize, Serialize};

#[derive(Deserialize)]
pub struct Config {
    download_dir: PathBuf,
    download_limit: Option<u32>,
    upload_limit: Option<u32>,
    accept_incoming: bool,
    port: u16,
    isolated_root: Option<PathBuf>,
}

#[derive(Deserialize)]
#[serde(tag = "action", rename_all = "lowercase")]
pub enum Command {
    Add {
        source: String,
        folder: PathBuf,
        remote: bool,
    },
    Pause {
        id: TorrentIdOrHash,
    },
    Resume {
        id: TorrentIdOrHash,
    },
    Remove {
        id: TorrentIdOrHash,
        delete: bool,
    },
}

#[derive(Serialize)]
pub enum Status {
    Starting,
    Downloading,
    Seeding,
    Paused,
    Error,
}

#[derive(Serialize)]
pub struct Torrent {
    pub id: String,
    pub name: String,
    pub status: Status,
    pub done_bytes: u64,
    pub total_bytes: u64,
    pub down_bps: u64,
    pub up_bps: u64,
    pub peers: u32,
    pub error: Option<String>,
    pub path: PathBuf,
}

pub struct Engine {
    rt: tokio::runtime::Runtime,
    session: Arc<Session>,
    registration: Arc<tokio::sync::Mutex<()>>,
}

impl Engine {
    pub fn start(settings: &Config) -> Result<Self> {
        let rt = tokio::runtime::Builder::new_multi_thread()
            .enable_all()
            .thread_name("tide-engine")
            .build()?;

        let opts = |listen: Option<ListenerOptions>| SessionOptions {
            fastresume: true,
            persistence: Some(SessionPersistenceConfig::Json {
                folder: settings
                    .isolated_root
                    .as_ref()
                    .map(|root| root.join("session")),
            }),
            listen,
            ratelimits: LimitsConfig {
                download_bps: settings.download_limit.and_then(NonZeroU32::new),
                upload_bps: settings.upload_limit.and_then(NonZeroU32::new),
            },
            ..Default::default()
        };
        let dir = settings.download_dir.clone();
        let isolated = settings.isolated_root.is_some();
        let session = if isolated {
            rt.block_on(Session::new_with_opts(
                dir,
                SessionOptions {
                    dht: None,
                    disable_trackers: true,
                    disable_local_service_discovery: true,
                    ..opts(None)
                },
            ))?
        } else if settings.accept_incoming {
            let listen = ListenerOptions {
                listen_addr: (Ipv6Addr::UNSPECIFIED, settings.port).into(),
                enable_upnp_port_forwarding: true,
                ..Default::default()
            };
            match rt.block_on(Session::new_with_opts(dir.clone(), opts(Some(listen)))) {
                Ok(session) => session,
                Err(e) => {
                    // Most likely the port is taken; still work, just without incoming peers.
                    eprintln!(
                        "listening on port {} failed ({e:#}); continuing without",
                        settings.port
                    );
                    rt.block_on(Session::new_with_opts(dir, opts(None)))?
                }
            }
        } else {
            rt.block_on(Session::new_with_opts(dir, opts(None)))?
        };

        Ok(Self {
            rt,
            session,
            registration: Arc::default(),
        })
    }

    /// Applies speed limits to the running session; `None` is unlimited.
    pub fn set_limits(&self, download: Option<u32>, upload: Option<u32>) {
        let limits = &self.session.ratelimits;
        limits.set_download_bps(download.and_then(NonZeroU32::new));
        limits.set_upload_bps(upload.and_then(NonZeroU32::new));
    }

    pub fn submit(&self, command: Command, complete: impl FnOnce(Result<()>) + Send + 'static) {
        let session = self.session.clone();
        let registration = self.registration.clone();
        let job = self.rt.spawn(async move {
            match command {
                Command::Add {
                    source,
                    folder,
                    remote,
                } => {
                    let (add, trackers) = if remote {
                        let trackers = Magnet::parse(&source).ok().map(|m| m.trackers);
                        (AddTorrent::from_url(source), trackers)
                    } else {
                        (AddTorrent::from_bytes(tokio::fs::read(source).await?), None)
                    };
                    add_into(&session, &registration, add, folder, trackers).await
                }
                Command::Pause { id } | Command::Resume { id } => {
                    let handle = session
                        .get(id)
                        .ok_or_else(|| anyhow::anyhow!("Transfer no longer exists"))?;
                    if matches!(command, Command::Resume { .. }) {
                        session.unpause(&handle).await
                    } else {
                        session.pause(&handle).await
                    }
                }
                Command::Remove { id, delete } => session.delete(id, delete).await,
            }
        });
        self.rt.spawn(async move {
            complete(job.await.unwrap_or_else(|e| Err(e.into())));
        });
    }

    /// Snapshot of every torrent. Cheap: reads in-memory counters only.
    pub fn snapshot(&self) -> Vec<Torrent> {
        let mut list = self.session.with_torrents(|iter| {
            iter.map(|(_, h)| {
                let s = h.stats();
                let live = s.live.as_ref();
                let status = match s.state {
                    TorrentStatsState::Initializing { .. } => Status::Starting,
                    TorrentStatsState::Paused => Status::Paused,
                    TorrentStatsState::Error => Status::Error,
                    TorrentStatsState::Live if s.finished => Status::Seeding,
                    TorrentStatsState::Live => Status::Downloading,
                };
                let name = h.name().unwrap_or_else(|| "Fetching metadata…".into());
                (
                    h.id(),
                    Torrent {
                        id: h.info_hash().as_string(),
                        path: reveal_path(h),
                        name,
                        status,
                        done_bytes: s.progress_bytes,
                        total_bytes: s.total_bytes,
                        down_bps: live.map(|l| l.download_speed.as_bytes()).unwrap_or(0),
                        up_bps: live.map(|l| l.upload_speed.as_bytes()).unwrap_or(0),
                        peers: live.map(|l| l.snapshot.peer_stats.live).unwrap_or(0),
                        error: s.error.clone(),
                    },
                )
            })
            .collect::<Vec<_>>()
        });
        list.sort_by_key(|t| std::cmp::Reverse(t.0));
        list.into_iter().map(|(_, torrent)| torrent).collect()
    }
}

/// Adds a torrent under `folder`. A torrent with several files gets a folder of its own named
/// after it, as librqbit does by default; librqbit skips that whenever it is given an output
/// folder, so this fetches the metadata first (resolving a magnet if needed) to decide.
async fn add_into(
    session: &Arc<Session>,
    registration: &tokio::sync::Mutex<()>,
    add: AddTorrent<'static>,
    folder: PathBuf,
    trackers: Option<Vec<String>>,
) -> Result<()> {
    let listed = session
        .add_torrent(
            add,
            Some(AddTorrentOptions {
                list_only: true,
                ..Default::default()
            }),
        )
        .await?;
    let AddTorrentResponse::ListOnly(listed) = listed else {
        anyhow::bail!("This transfer is already in Tide");
    };
    let target = match own_folder(&listed.info) {
        Some(name) => folder.join(name),
        None if listed.info.iter_file_details().count() > 1 => {
            folder.join(listed.info_hash.as_string())
        }
        None => folder,
    };
    // The JSON store derives its next ID from the last persisted transfer.
    // Register one at a time so concurrent imports cannot claim the same ID.
    // Metadata resolution above can still run in parallel.
    let _guard = registration.lock().await;
    let result = session
        .add_torrent(
            AddTorrent::from_bytes(listed.torrent_bytes),
            Some(AddTorrentOptions {
                overwrite: true,
                output_folder: Some(target.to_string_lossy().into_owned()),
                initial_peers: Some(listed.seen_peers),
                trackers,
                ..Default::default()
            }),
        )
        .await?;
    if matches!(result, AddTorrentResponse::AlreadyManaged(..)) {
        anyhow::bail!("This transfer is already in Tide");
    }
    Ok(())
}

/// The folder a multi-file torrent goes in: its name, if that is one safe path component.
fn own_folder(info: &ValidatedTorrentMetaV1Info<ByteBufOwned>) -> Option<PathBuf> {
    if info.iter_file_details().count() < 2 {
        return None;
    }
    let name = PathBuf::from(info.name()?.as_ref());
    let mut parts = name.components();
    match (parts.next(), parts.next()) {
        (Some(Component::Normal(_)), None) => Some(name),
        _ => None,
    }
}

/// What "Show in Finder" should select: the file of a single-file torrent, otherwise the
/// torrent's folder (whose `output_folder` already includes its own subfolder).
fn reveal_path(h: &ManagedTorrent) -> PathBuf {
    let folder = h.output_folder();
    h.with_metadata(|m| match m.file_infos.as_slice() {
        [only] => folder.join(&only.relative_filename),
        _ => folder.to_path_buf(),
    })
    .unwrap_or_else(|_| folder.to_path_buf())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[tokio::test(flavor = "multi_thread", worker_threads = 2)]
    async fn concurrent_imports_have_distinct_ids() -> Result<()> {
        let dir = tempfile::tempdir()?;
        let session = Session::new_with_opts(
            dir.path().to_owned(),
            SessionOptions {
                persistence: Some(SessionPersistenceConfig::Json {
                    folder: Some(dir.path().join("session")),
                }),
                dht: None,
                disable_trackers: true,
                disable_local_service_discovery: true,
                ..Default::default()
            },
        )
        .await?;
        let registration = tokio::sync::Mutex::new(());
        let add = |name: char| {
            let torrent = format!(
                "d4:infod6:lengthi1e4:name1:{name}12:piece lengthi16384e6:pieces20:01234567890123456789ee"
            );
            add_into(
                &session,
                &registration,
                AddTorrent::from_bytes(torrent.into_bytes()),
                dir.path().to_owned(),
                None,
            )
        };
        tokio::try_join!(add('a'), add('b'), add('c'))?;
        assert_eq!(session.with_torrents(|iter| iter.count()), 3);
        assert!(add('a').await.is_err());
        Ok(())
    }
}
