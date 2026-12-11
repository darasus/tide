use std::{collections::HashSet, path::PathBuf, sync::Arc, time::Duration};

use gpui::{
    BoxShadow, ClickEvent, Context, ExternalPaths, FocusHandle, FontWeight, Global, Hsla,
    MouseButton, PathPromptOptions, SharedString, Window, WindowAppearance, actions, div, hsla,
    linear_color_stop, linear_gradient, point, prelude::*, px, relative,
};

use crate::{
    engine::{Engine, Status, Torrent},
    settings::Settings,
    update,
};

actions!(
    tide,
    [
        PasteMagnet,
        OpenTorrent,
        OpenSettings,
        CheckForUpdates,
        Quit
    ]
);

const UPDATE_EVERY: Duration = Duration::from_secs(6 * 60 * 60);

// ── Theme ────────────────────────────────────────────────────────────────────

pub(crate) struct Theme {
    pub(crate) text: Hsla,
    pub(crate) sub: Hsla,
    pub(crate) faint: Hsla,
    pub(crate) card_top: Hsla,
    pub(crate) card_bottom: Hsla,
    pub(crate) card_border: Hsla,
    pub(crate) track: Hsla,
    pub(crate) button: Hsla,
    pub(crate) button_hover: Hsla,
    pub(crate) shadow: Hsla,
}

impl Theme {
    pub(crate) fn for_window(window: &Window) -> Self {
        let dark = matches!(
            window.appearance(),
            WindowAppearance::Dark | WindowAppearance::VibrantDark
        );
        if dark {
            Self {
                text: hsla(0., 0., 1., 0.94),
                sub: hsla(0., 0., 1., 0.56),
                faint: hsla(0., 0., 1., 0.34),
                card_top: hsla(0., 0., 1., 0.11),
                card_bottom: hsla(0., 0., 1., 0.04),
                card_border: hsla(0., 0., 1., 0.13),
                track: hsla(0., 0., 1., 0.10),
                button: hsla(0., 0., 1., 0.08),
                button_hover: hsla(0., 0., 1., 0.18),
                shadow: hsla(0., 0., 0., 0.28),
            }
        } else {
            Self {
                text: hsla(0., 0., 0.06, 0.92),
                sub: hsla(0., 0., 0.06, 0.52),
                faint: hsla(0., 0., 0.06, 0.32),
                card_top: hsla(0., 0., 1., 0.70),
                card_bottom: hsla(0., 0., 1., 0.38),
                card_border: hsla(0., 0., 1., 0.85),
                track: hsla(0., 0., 0., 0.07),
                button: hsla(0., 0., 1., 0.55),
                button_hover: hsla(0., 0., 1., 0.92),
                shadow: hsla(220. / 360., 0.3, 0.2, 0.10),
            }
        }
    }
}

pub(crate) fn accent(status: Status) -> (Hsla, Hsla) {
    match status {
        Status::Downloading | Status::Starting => (
            hsla(214. / 360., 1., 0.58, 1.),
            hsla(188. / 360., 0.95, 0.55, 1.),
        ),
        Status::Seeding => (
            hsla(152. / 360., 0.62, 0.46, 1.),
            hsla(172. / 360., 0.7, 0.5, 1.),
        ),
        Status::Paused => (hsla(0., 0., 0.55, 0.9), hsla(0., 0., 0.7, 0.9)),
        Status::Error => (
            hsla(2. / 360., 0.85, 0.58, 1.),
            hsla(22. / 360., 0.9, 0.6, 1.),
        ),
    }
}

// ── Updates ──────────────────────────────────────────────────────────────────

/// The state of the last update check, shown in Settings' Updates card.
#[derive(Clone, Default)]
pub enum UpdateStatus {
    #[default]
    Idle,
    Checking,
    UpToDate,
    /// Installed over the running app, waiting for a restart.
    Ready(semver::Version),
    Failed(SharedString),
    /// Not running from an installed release (e.g. `cargo run`, or straight from the DMG).
    Unavailable,
}

impl Global for UpdateStatus {}

impl UpdateStatus {
    pub fn get(cx: &gpui::App) -> &Self {
        cx.try_global::<Self>().unwrap_or(&Self::Idle)
    }

    fn set(self, cx: &mut gpui::App) {
        cx.set_global(self);
        cx.refresh_windows();
    }
}

// ── View ─────────────────────────────────────────────────────────────────────

pub struct Tide {
    engine: Arc<Engine>,
    torrents: Vec<Torrent>,
    focus: FocusHandle,
    toast: Option<(SharedString, bool)>,
    toast_epoch: u64,
    /// Torrents that were downloading at the last poll, to catch the moment one finishes.
    downloading: HashSet<usize>,
    /// Where Tide is installed, when it runs from an app bundle it can update.
    bundle: Option<PathBuf>,
    checking: bool,
    /// A newer version already installed over `bundle`, waiting for a restart.
    update_ready: Option<semver::Version>,
}

impl Tide {
    pub fn new(
        engine: Arc<Engine>,
        initial: Vec<String>,
        window: &mut Window,
        cx: &mut Context<Self>,
    ) -> Self {
        let focus = cx.focus_handle();
        window.focus(&focus, cx);

        cx.observe_window_appearance(window, |_, _, cx| cx.notify())
            .detach();

        // Poll the engine twice a second; it only reads in-memory counters.
        cx.spawn(async move |this, cx| {
            loop {
                cx.background_executor()
                    .timer(Duration::from_millis(500))
                    .await;
                let alive = this.update(cx, |this, cx| {
                    this.torrents = this.engine.snapshot();
                    this.pause_finished(cx);
                    cx.notify();
                });
                if alive.is_err() {
                    break;
                }
            }
        })
        .detach();

        let bundle = update::installed_bundle();
        if bundle.is_some() && std::env::var_os("TIDE_NO_UPDATE").is_none() {
            cx.spawn(async move |this, cx| {
                let mut wait = Duration::from_secs(10);
                loop {
                    cx.background_executor().timer(wait).await;
                    wait = UPDATE_EVERY;
                    let alive = this.update(cx, |this, cx| {
                        if Settings::get(cx).auto_update {
                            this.check_for_updates(false, cx)
                        }
                    });
                    if alive.is_err() {
                        break;
                    }
                }
            })
            .detach();
        }

        let mut this = Self {
            torrents: engine.snapshot(),
            engine,
            focus,
            toast: None,
            toast_epoch: 0,
            downloading: HashSet::new(),
            bundle,
            checking: false,
            update_ready: None,
        };
        this.add_inputs(initial, cx);
        this
    }

    /// URLs macOS asks Tide to open: `file://` URLs of `.torrent` files double-clicked in Finder
    /// or dropped on the Dock icon, and `magnet:` links clicked in a browser. Brings the window
    /// forward so the user sees the torrent arrive.
    pub(crate) fn open_urls(
        &mut self,
        urls: Vec<String>,
        window: &mut Window,
        cx: &mut Context<Self>,
    ) {
        let inputs = urls
            .into_iter()
            .filter_map(|u| {
                if !u.starts_with("file:") {
                    return Some(u);
                }
                let path = reqwest::Url::parse(&u).ok()?.to_file_path().ok();
                if path.is_none() {
                    log::warn!("can't open {u}");
                }
                Some(path?.to_string_lossy().into_owned())
            })
            .collect();
        self.add_inputs(inputs, cx);
        window.activate_window();
        cx.activate(true);
    }

    /// Magnet links / URLs / .torrent paths, e.g. from the command line.
    fn add_inputs(&mut self, inputs: Vec<String>, cx: &mut Context<Self>) {
        let (links, files): (Vec<_>, Vec<_>) = inputs
            .into_iter()
            .partition(|s| s.starts_with("magnet:") || s.starts_with("http"));
        if !links.is_empty() {
            self.toast("Resolving…", false, cx);
        }
        for link in links {
            let job = self
                .engine
                .add_magnet(link, Settings::get(cx).download_dir.clone());
            self.track(job, cx);
        }
        if !files.is_empty() {
            self.add_paths(files.into_iter().map(PathBuf::from), cx);
        }
    }

    fn toast(&mut self, msg: impl Into<SharedString>, error: bool, cx: &mut Context<Self>) {
        self.toast = Some((msg.into(), error));
        self.toast_epoch += 1;
        let epoch = self.toast_epoch;
        cx.notify();
        cx.spawn(async move |this, cx| {
            cx.background_executor()
                .timer(Duration::from_millis(2800))
                .await;
            let _ = this.update(cx, |this, cx| {
                if this.toast_epoch == epoch {
                    this.toast = None;
                    cx.notify();
                }
            });
        })
        .detach();
    }

    fn track(&mut self, job: tokio::task::JoinHandle<anyhow::Result<()>>, cx: &mut Context<Self>) {
        cx.spawn(async move |this, cx| {
            let res = job.await.map_err(anyhow::Error::from).and_then(|r| r);
            let _ = this.update(cx, |this, cx| {
                this.torrents = this.engine.snapshot();
                match res {
                    Ok(()) => this.toast("Added", false, cx),
                    Err(e) => this.toast(format!("{e:#}"), true, cx),
                }
            });
        })
        .detach();
    }

    /// `manual` checks come from the menu and report every outcome; background ones stay quiet
    /// unless an update was installed.
    /// With "Keep seeding" off, pauses each torrent the moment it finishes downloading. Only at
    /// that moment, so resuming one by hand to seed it still works.
    fn pause_finished(&mut self, cx: &mut Context<Self>) {
        if !Settings::get(cx).keep_seeding {
            for t in &self.torrents {
                if t.status == Status::Seeding && self.downloading.contains(&t.id) {
                    self.engine.pause(t.id);
                }
            }
        }
        self.downloading = self
            .torrents
            .iter()
            .filter(|t| t.status == Status::Downloading)
            .map(|t| t.id)
            .collect();
    }

    /// Checks for and installs an update. Progress and results show in Settings; the main window
    /// only announces an update that is ready to restart into.
    pub(crate) fn check_for_updates(&mut self, manual: bool, cx: &mut Context<Self>) {
        if let Some(version) = &self.update_ready {
            if manual {
                self.toast(
                    format!("Tide {version} is ready: restart to update"),
                    false,
                    cx,
                );
            }
            return;
        }
        let Some(bundle) = self.bundle.clone() else {
            if manual {
                UpdateStatus::Unavailable.set(cx);
            }
            return;
        };
        if self.checking {
            return;
        }
        self.checking = true;
        log::debug!("checking for updates (manual: {manual})");
        UpdateStatus::Checking.set(cx);
        let job = self.engine.spawn(update::check_and_install(bundle));
        cx.spawn(async move |this, cx| {
            let res = job.await.map_err(anyhow::Error::from).and_then(|r| r);
            let _ = this.update(cx, |this, cx| {
                this.checking = false;
                log::debug!("update check finished: {:?}", res.as_ref().map(|_| ()));
                match res {
                    Ok(update::Outcome::Installed(version)) => {
                        this.toast(
                            format!("Tide {version} is ready: restart to update"),
                            false,
                            cx,
                        );
                        UpdateStatus::Ready(version.clone()).set(cx);
                        this.update_ready = Some(version);
                    }
                    Ok(update::Outcome::UpToDate) => UpdateStatus::UpToDate.set(cx),
                    Err(e) => {
                        log::warn!("update check failed: {e:#}");
                        UpdateStatus::Failed(format!("{e:#}").into()).set(cx);
                    }
                }
            });
        })
        .detach();
    }

    fn restart_to_update(&mut self, cx: &mut Context<Self>) {
        let Some(bundle) = &self.bundle else { return };
        match update::relaunch(bundle) {
            Ok(()) => cx.quit(),
            Err(e) => self.toast(format!("Couldn't restart: {e:#}"), true, cx),
        }
    }

    fn add_paths(&mut self, paths: impl IntoIterator<Item = PathBuf>, cx: &mut Context<Self>) {
        let mut any = false;
        for p in paths {
            if p.extension()
                .is_some_and(|e| e.eq_ignore_ascii_case("torrent"))
            {
                any = true;
                let job = self
                    .engine
                    .add_file(p, Settings::get(cx).download_dir.clone());
                self.track(job, cx);
            }
        }
        if !any {
            self.toast("Only .torrent files can be added", true, cx);
        }
    }

    fn paste(&mut self, _: &PasteMagnet, _: &mut Window, cx: &mut Context<Self>) {
        let text = cx
            .read_from_clipboard()
            .and_then(|c| c.text())
            .unwrap_or_default();
        let links: Vec<String> = text
            .split_whitespace()
            .filter(|s| {
                s.starts_with("magnet:")
                    || ((s.starts_with("https://") || s.starts_with("http://"))
                        && s.contains(".torrent"))
            })
            .map(String::from)
            .collect();
        if links.is_empty() {
            self.toast("No magnet link on the clipboard", true, cx);
            return;
        }
        self.toast("Resolving…", false, cx);
        for link in links {
            let job = self
                .engine
                .add_magnet(link, Settings::get(cx).download_dir.clone());
            self.track(job, cx);
        }
    }

    fn open(&mut self, _: &OpenTorrent, _: &mut Window, cx: &mut Context<Self>) {
        let rx = cx.prompt_for_paths(PathPromptOptions {
            files: true,
            directories: false,
            multiple: true,
            prompt: Some("Add".into()),
        });
        cx.spawn(async move |this, cx| {
            if let Ok(Ok(Some(paths))) = rx.await {
                let _ = this.update(cx, |this, cx| this.add_paths(paths, cx));
            }
        })
        .detach();
    }
}

impl Render for Tide {
    fn render(&mut self, window: &mut Window, cx: &mut Context<Self>) -> impl IntoElement {
        let th = Theme::for_window(window);
        let (down, up) = self
            .torrents
            .iter()
            .fold((0, 0), |(d, u), t| (d + t.down_bps, u + t.up_bps));
        let drop_tint = accent(Status::Downloading).0.opacity(0.10);

        let rows: Vec<_> = self.torrents.iter().map(|t| row(t, &th, cx)).collect();
        let body = if rows.is_empty() {
            empty_state(&th).into_any_element()
        } else {
            div()
                .id("list")
                .flex_1()
                .overflow_y_scroll()
                .px(px(14.))
                .pb(px(14.))
                .flex()
                .flex_col()
                .gap(px(10.))
                .children(rows)
                .into_any_element()
        };

        div()
            .id("root")
            .key_context("Tide")
            .track_focus(&self.focus)
            .on_action(cx.listener(Self::paste))
            .on_action(cx.listener(Self::open))
            .relative()
            .size_full()
            .flex()
            .flex_col()
            .text_color(th.text)
            .text_size(px(13.))
            .drag_over::<ExternalPaths>(move |s, _, _, _| s.bg(drop_tint))
            .on_drop(cx.listener(|this, paths: &ExternalPaths, _, cx| {
                this.add_paths(paths.paths().to_vec(), cx)
            }))
            .child(header(&th, down, up, self.update_ready.as_ref(), cx))
            .child(body)
            .children(self.toast.clone().map(|(msg, err)| toast(&th, msg, err)))
    }
}

// ── Pieces ───────────────────────────────────────────────────────────────────

fn header(
    th: &Theme,
    down: u64,
    up: u64,
    update_ready: Option<&semver::Version>,
    cx: &mut Context<Tide>,
) -> gpui::Stateful<gpui::Div> {
    div()
        .id("titlebar")
        .h(px(56.))
        .flex_none()
        .flex()
        .items_center()
        .gap(px(8.))
        .pl(px(96.)) // clear the traffic lights
        .pr(px(14.))
        .on_mouse_down(MouseButton::Left, |e, window, _| {
            if e.click_count == 2 {
                window.titlebar_double_click();
            } else {
                window.start_window_move();
            }
        })
        .child(
            div()
                .text_size(px(15.))
                .font_weight(FontWeight::SEMIBOLD)
                .child("Tide"),
        )
        .child(
            div()
                .flex()
                .gap(px(10.))
                .ml(px(6.))
                .text_size(px(11.5))
                .text_color(th.sub)
                .child(format!("↓ {}", speed(down)))
                .child(format!("↑ {}", speed(up))),
        )
        .child(div().flex_1())
        .children(update_ready.map(|version| {
            pill(th, "restart", "Restart to update", format!("{version}"))
                .on_click(cx.listener(|this, _, _, cx| this.restart_to_update(cx)))
        }))
        .child(
            pill(th, "paste", "Paste magnet", "⌘V")
                .on_click(cx.listener(|this, _, window, cx| this.paste(&PasteMagnet, window, cx))),
        )
        .child(
            pill(th, "open", "Open", "⌘O")
                .on_click(cx.listener(|this, _, window, cx| this.open(&OpenTorrent, window, cx))),
        )
}

pub(crate) fn glass_shadow(th: &Theme) -> Vec<BoxShadow> {
    vec![
        BoxShadow {
            color: th.shadow,
            offset: point(px(0.), px(6.)),
            blur_radius: px(18.),
            spread_radius: px(-6.),
            inset: false,
        },
        // Specular rim on the top edge.
        BoxShadow {
            color: hsla(0., 0., 1., 0.22),
            offset: point(px(0.), px(1.)),
            blur_radius: px(0.),
            spread_radius: px(0.),
            inset: true,
        },
    ]
}

pub(crate) fn pill(
    th: &Theme,
    id: &'static str,
    label: impl Into<SharedString>,
    hint: impl Into<SharedString>,
) -> gpui::Stateful<gpui::Div> {
    let hover = th.button_hover;
    div()
        .id(id)
        .flex()
        .items_center()
        .gap(px(6.))
        .h(px(30.))
        .px(px(13.))
        .rounded_full()
        .bg(th.button)
        .border_1()
        .border_color(th.card_border)
        .shadow(glass_shadow(th))
        .cursor_pointer()
        .hover(move |s| s.bg(hover))
        .active(|s| s.opacity(0.75))
        .on_mouse_down(MouseButton::Left, |_, _, cx| cx.stop_propagation())
        .text_size(px(12.))
        .font_weight(FontWeight::MEDIUM)
        .child(label.into())
        .child(div().text_color(th.faint).child(hint.into()))
}

fn row(t: &Torrent, th: &Theme, cx: &mut Context<Tide>) -> gpui::Stateful<gpui::Div> {
    let id = t.id;
    let (c1, c2) = accent(t.status);
    let shown = if t.progress > 0. {
        t.progress.max(0.015)
    } else {
        0.
    };

    let status = match t.status {
        Status::Starting => "Starting".into(),
        Status::Downloading => format!("{:.0}%", t.progress * 100.),
        Status::Seeding => "Seeding".into(),
        Status::Paused => "Paused".into(),
        Status::Error => "Error".into(),
    };

    let mut meta = vec![if t.total_bytes > 0 {
        if t.progress >= 1. {
            bytes(t.total_bytes)
        } else {
            format!("{} of {}", bytes(t.done_bytes), bytes(t.total_bytes))
        }
    } else {
        "Fetching metadata…".into()
    }];
    if let Some(err) = &t.error {
        meta = vec![err.clone()];
    } else if matches!(t.status, Status::Downloading | Status::Seeding) {
        if t.down_bps > 0 {
            meta.push(format!("↓ {}", speed(t.down_bps)));
        }
        if t.up_bps > 0 {
            meta.push(format!("↑ {}", speed(t.up_bps)));
        }
        meta.push(format!(
            "{} peer{}",
            t.peers,
            if t.peers == 1 { "" } else { "s" }
        ));
        if let Some(eta) = t.eta {
            meta.push(format!("{} left", eta_str(eta)));
        }
    }

    let paused = t.status == Status::Paused;
    let path = t.path.clone();

    div()
        .id(("row", id))
        .group("row")
        .flex()
        .items_center()
        .gap(px(12.))
        .pl(px(16.))
        .pr(px(10.))
        .py(px(12.))
        .rounded(px(20.))
        .bg(linear_gradient(
            180.,
            linear_color_stop(th.card_top, 0.),
            linear_color_stop(th.card_bottom, 1.),
        ))
        .border_1()
        .border_color(th.card_border)
        .shadow(glass_shadow(th))
        .child(
            div()
                .flex_1()
                .min_w_0()
                .flex()
                .flex_col()
                .gap(px(8.))
                .child(
                    div()
                        .flex()
                        .items_center()
                        .gap(px(8.))
                        .child(
                            div()
                                .flex_1()
                                .min_w_0()
                                .truncate()
                                .font_weight(FontWeight::SEMIBOLD)
                                .child(t.name.clone()),
                        )
                        .child(
                            div()
                                .flex_none()
                                .text_size(px(11.))
                                .font_weight(FontWeight::MEDIUM)
                                .text_color(c1)
                                .child(status),
                        ),
                )
                .child(
                    div().h(px(6.)).w_full().rounded_full().bg(th.track).child(
                        div()
                            .h_full()
                            .w(relative(shown))
                            .rounded_full()
                            .bg(linear_gradient(
                                90.,
                                linear_color_stop(c1, 0.),
                                linear_color_stop(c2, 1.),
                            ))
                            .shadow(vec![BoxShadow {
                                color: c2.opacity(0.45),
                                offset: point(px(0.), px(0.)),
                                blur_radius: px(8.),
                                spread_radius: px(0.),
                                inset: false,
                            }]),
                    ),
                )
                .child(
                    div()
                        .truncate()
                        .text_size(px(11.5))
                        .text_color(th.sub)
                        .child(meta.join("  ·  ")),
                ),
        )
        .child(
            div()
                .flex()
                .flex_none()
                .gap(px(4.))
                .opacity(0.4)
                .group_hover("row", |s| s.opacity(1.))
                .child(
                    icon_button(th, ("toggle", id), if paused { "▶" } else { "❙❙" }).on_click(
                        cx.listener(move |this, _, _, cx| {
                            this.engine.toggle(id);
                            cx.notify();
                        }),
                    ),
                )
                .child(icon_button(th, ("reveal", id), "↗").on_click(cx.listener(
                    move |_, _, _, cx| {
                        // Before anything is written, show the nearest folder that exists.
                        if let Some(existing) = path.ancestors().find(|p| p.exists()) {
                            cx.reveal_path(existing);
                        }
                    },
                )))
                .child(icon_button(th, ("remove", id), "✕").on_click(cx.listener(
                    move |this, e: &ClickEvent, _, cx| {
                        // ⌥-click also deletes the downloaded files.
                        let delete_files = e.modifiers().alt;
                        this.engine.remove(id, delete_files);
                        this.torrents.retain(|t| t.id != id);
                        let msg = if delete_files {
                            "Removed with files"
                        } else {
                            "Removed"
                        };
                        this.toast(msg, false, cx);
                    },
                ))),
        )
}

fn icon_button(
    th: &Theme,
    id: (&'static str, usize),
    glyph: &'static str,
) -> gpui::Stateful<gpui::Div> {
    let hover = th.button_hover;
    div()
        .id(id)
        .size(px(28.))
        .flex()
        .items_center()
        .justify_center()
        .rounded_full()
        .text_size(px(11.))
        .text_color(th.sub)
        .cursor_pointer()
        .hover(move |s| s.bg(hover))
        .active(|s| s.opacity(0.7))
        .child(glyph)
}

fn empty_state(th: &Theme) -> impl IntoElement {
    let (c1, c2) = accent(Status::Downloading);
    div()
        .flex_1()
        .flex()
        .flex_col()
        .items_center()
        .justify_center()
        .gap(px(14.))
        .pb(px(40.))
        .child(
            div()
                .size(px(64.))
                .rounded_full()
                .bg(linear_gradient(
                    135.,
                    linear_color_stop(c1.opacity(0.85), 0.),
                    linear_color_stop(c2.opacity(0.85), 1.),
                ))
                .border_1()
                .border_color(hsla(0., 0., 1., 0.5))
                .shadow(vec![
                    BoxShadow {
                        color: c2.opacity(0.45),
                        offset: point(px(0.), px(10.)),
                        blur_radius: px(30.),
                        spread_radius: px(-4.),
                        inset: false,
                    },
                    BoxShadow {
                        color: hsla(0., 0., 1., 0.55),
                        offset: point(px(0.), px(2.)),
                        blur_radius: px(2.),
                        spread_radius: px(0.),
                        inset: true,
                    },
                ]),
        )
        .child(
            div()
                .text_size(px(15.))
                .font_weight(FontWeight::SEMIBOLD)
                .child("Nothing flowing yet"),
        )
        .child(
            div()
                .text_size(px(12.))
                .text_color(th.sub)
                .child("Drop a .torrent here, or press ⌘V to paste a magnet link"),
        )
}

fn toast(th: &Theme, msg: SharedString, error: bool) -> impl IntoElement {
    div()
        .absolute()
        .bottom(px(18.))
        .left_0()
        .right_0()
        .flex()
        .justify_center()
        .child(
            div()
                .max_w(px(460.))
                .truncate()
                .px(px(16.))
                .py(px(8.))
                .rounded_full()
                .bg(th.button_hover)
                .border_1()
                .border_color(th.card_border)
                .shadow(glass_shadow(th))
                .text_size(px(12.))
                .font_weight(FontWeight::MEDIUM)
                .when(error, |s| s.text_color(accent(Status::Error).0))
                .child(msg),
        )
}

// ── Formatting ───────────────────────────────────────────────────────────────

fn bytes(n: u64) -> String {
    const UNITS: [&str; 5] = ["B", "KB", "MB", "GB", "TB"];
    let mut v = n as f64;
    let mut i = 0;
    while v >= 1024. && i < UNITS.len() - 1 {
        v /= 1024.;
        i += 1;
    }
    if i == 0 {
        format!("{n} B")
    } else if v >= 100. {
        format!("{v:.0} {}", UNITS[i])
    } else {
        format!("{v:.1} {}", UNITS[i])
    }
}

fn speed(bps: u64) -> String {
    format!("{}/s", bytes(bps))
}

fn eta_str(d: Duration) -> String {
    let s = d.as_secs();
    match s {
        0..=59 => format!("{s}s"),
        60..=3599 => format!("{}m", s / 60),
        3600..=86_399 => format!("{}h {}m", s / 3600, (s % 3600) / 60),
        _ => format!("{}d", s / 86_400),
    }
}
