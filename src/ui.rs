use std::{collections::HashSet, path::PathBuf, sync::Arc, time::Duration};

use gpui::{
    Animation, AnimationExt, ClickEvent, Context, ExternalPaths, FocusHandle, FontWeight, Global,
    Hsla, Image, ImageFormat, MouseButton, ObjectFit, PathBuilder, PathPromptOptions, PromptButton,
    PromptLevel, Role, SharedString, StyledImage, Window, actions, canvas, div, img,
    linear_color_stop, linear_gradient, point, prelude::*, px, relative, rgb, white,
};

use crate::{
    design::{Control, Icon, Theme, button, button_base, control, gradient, icon, navigate, tip},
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
    filter: Filter,
    pending: usize,
    rates: Rates,
    swell: Arc<Image>,
    download: Arc<Image>,
    toast: Option<(SharedString, bool)>,
    toast_epoch: u64,
    /// Finished transfers explicitly resumed by the user for this session.
    manual_seeds: HashSet<usize>,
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
                    let current = this.engine.snapshot();
                    if current.is_empty() && this.torrents.is_empty() {
                        return;
                    }
                    this.torrents = current;
                    this.rates.sample(&this.torrents);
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
            filter: Filter::All,
            pending: 0,
            rates: Rates::default(),
            swell: Arc::new(Image::from_bytes(
                ImageFormat::Svg,
                include_bytes!("../assets/swell.svg").to_vec(),
            )),
            download: Arc::new(Image::from_bytes(
                ImageFormat::Svg,
                include_bytes!("../assets/download.svg").to_vec(),
            )),
            toast: None,
            toast_epoch: 0,
            manual_seeds: HashSet::new(),
            bundle,
            checking: false,
            update_ready: None,
        };
        this.rates.sample(&this.torrents);
        this.add_inputs(initial, cx);
        this
    }

    /// Magnet links / URLs / .torrent paths, e.g. from the command line.
    pub(crate) fn add_inputs(&mut self, inputs: Vec<String>, cx: &mut Context<Self>) {
        let (links, files): (Vec<_>, Vec<_>) = inputs
            .into_iter()
            .partition(|s| s.starts_with("magnet:") || s.starts_with("http"));
        for link in links {
            let job = self
                .engine
                .add_magnet(link, Settings::get(cx).download_dir.clone());
            self.track(job, Operation::Add, cx);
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

    fn track(
        &mut self,
        job: tokio::task::JoinHandle<anyhow::Result<()>>,
        operation: Operation,
        cx: &mut Context<Self>,
    ) {
        if matches!(operation, Operation::Add) {
            self.pending += 1;
            self.toast = None;
            cx.notify();
        }
        cx.spawn(async move |this, cx| {
            let res = job.await.map_err(anyhow::Error::from).and_then(|r| r);
            let _ = this.update(cx, |this, cx| {
                this.torrents = this.engine.snapshot();
                if matches!(operation, Operation::Add) {
                    this.pending -= 1;
                }
                if this.torrents.is_empty() {
                    this.filter = Filter::All;
                    this.rates = Rates::default();
                }
                match res {
                    Ok(()) => match operation {
                        Operation::Add => {
                            this.filter = Filter::All;
                            this.toast("Transfer added", false, cx)
                        }
                        Operation::Toggle => cx.notify(),
                        Operation::Remove(true) => {
                            this.toast("Transfer and files removed", false, cx)
                        }
                        Operation::Remove(false) => {
                            this.toast("Transfer removed. Files kept.", false, cx)
                        }
                    },
                    Err(e) => this.toast(format!("{e:#}"), true, cx),
                }
            });
        })
        .detach();
    }

    /// Also cover restored transfers and downloads that finish between two polls.
    fn pause_finished(&mut self, cx: &mut Context<Self>) {
        let keep = Settings::get(cx).keep_seeding;
        for id in completed_to_pause(&self.torrents, keep, &mut self.manual_seeds) {
            self.engine.pause(id);
        }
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
                self.track(job, Operation::Add, cx);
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

        for link in links {
            let job = self
                .engine
                .add_magnet(link, Settings::get(cx).download_dir.clone());
            self.track(job, Operation::Add, cx);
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

    fn remove(&mut self, id: usize, delete: bool, window: &mut Window, cx: &mut Context<Self>) {
        if !delete {
            self.track(self.engine.remove(id, false), Operation::Remove(false), cx);
            return;
        }
        let Some(t) = self.torrents.iter().find(|t| t.id == id) else {
            return;
        };
        let answer = window.prompt(
            PromptLevel::Warning,
            &format!("Delete “{}”?", t.name),
            Some("This removes the transfer and permanently deletes its downloaded files."),
            &[
                PromptButton::cancel("Cancel"),
                PromptButton::new("Delete Files"),
            ],
            cx,
        );
        cx.spawn(async move |this, cx| {
            if let Ok(1) = answer.await {
                let _ = this.update(cx, |this, cx| {
                    this.track(this.engine.remove(id, true), Operation::Remove(true), cx)
                });
            }
        })
        .detach();
    }
}

fn completed_to_pause(torrents: &[Torrent], keep: bool, manual: &mut HashSet<usize>) -> Vec<usize> {
    if keep {
        manual.clear();
        return vec![];
    }
    manual.retain(|id| {
        torrents
            .iter()
            .any(|t| t.id == *id && matches!(t.status, Status::Seeding | Status::Starting))
    });
    torrents
        .iter()
        .filter(|t| t.status == Status::Seeding && !manual.contains(&t.id))
        .map(|t| t.id)
        .collect()
}

enum Operation {
    Add,
    Toggle,
    Remove(bool),
}

#[derive(Clone, Copy, PartialEq)]
enum Filter {
    All,
    Downloading,
    Seeding,
    Paused,
}

impl Filter {
    fn label(self) -> &'static str {
        match self {
            Self::All => "All",
            Self::Downloading => "Downloading",
            Self::Seeding => "Seeding",
            Self::Paused => "Paused",
        }
    }

    fn includes(self, status: Status) -> bool {
        match self {
            Self::All => true,
            Self::Downloading => matches!(status, Status::Downloading | Status::Starting),
            Self::Seeding => status == Status::Seeding,
            Self::Paused => status == Status::Paused,
        }
    }
}

// One minute at two samples per second. Keep unsampled history blank.
const SAMPLES: usize = 121;
#[derive(Default)]
struct Rates {
    down: Vec<u64>,
    up: Vec<u64>,
}

impl Rates {
    fn sample(&mut self, torrents: &[Torrent]) {
        if torrents.is_empty() {
            self.down.clear();
            self.up.clear();
            return;
        }
        if self.down.len() == SAMPLES {
            self.down.remove(0);
            self.up.remove(0);
        }
        self.down.push(torrents.iter().map(|t| t.down_bps).sum());
        self.up.push(torrents.iter().map(|t| t.up_bps).sum());
    }
}

impl Render for Tide {
    fn render(&mut self, window: &mut Window, cx: &mut Context<Self>) -> impl IntoElement {
        let th = Theme::for_window(window);
        let empty = self.torrents.is_empty();
        let size = window.viewport_size();
        let narrow = size.width < px(580.);
        let short = size.height < px(420.);
        let inset = if narrow { 12. } else { 20. };
        let mut root = div()
            .id("root")
            .key_context("Tide")
            .track_focus(&self.focus)
            .tab_group()
            .on_key_down(navigate)
            .on_action(cx.listener(Self::paste))
            .on_action(cx.listener(Self::open))
            .relative()
            .size_full()
            .flex()
            .flex_col()
            .overflow_hidden()
            .text_color(th.text)
            .text_size(px(13.))
            .bg(th.background())
            .drag_over::<ExternalPaths>(move |s, _, _, _| {
                s.border_2().border_color(th.blue).bg(th.solid)
            })
            .on_drop(cx.listener(|this, paths: &ExternalPaths, _, cx| {
                this.add_paths(paths.paths().to_vec(), cx)
            }))
            .child(
                img(self.swell.clone())
                    .absolute()
                    .bottom_0()
                    .left_0()
                    .w_full()
                    .h(relative(0.35))
                    // Otherwise the SVG's aspect ratio turns the height cap into a width cap.
                    .max_w_full()
                    .max_h(px(260.))
                    .object_fit(ObjectFit::Fill)
                    .opacity(if empty { 0.92 } else { 0.68 }),
            )
            .child(header(&th, empty, narrow, self.update_ready.as_ref(), cx));

        if empty {
            root = root.child(empty_state(&th, self.download.clone(), short, cx));
        } else {
            let rows = self
                .torrents
                .iter()
                .filter(|t| self.filter.includes(t.status))
                .map(|t| row(t, &th, narrow, cx))
                .collect::<Vec<_>>();
            root = root
                .child(summary(&th, &self.rates, short, inset))
                .child(filters(
                    &th,
                    self.filter,
                    self.torrents.len(),
                    narrow,
                    inset,
                    cx,
                ));
            root = if rows.is_empty() {
                root.child(
                    div()
                        .flex_1()
                        .flex()
                        .flex_col()
                        .items_center()
                        .justify_center()
                        .gap(px(12.))
                        .pb(px(32.))
                        .text_color(th.sub)
                        .child(match self.filter {
                            Filter::Downloading => "No downloads in progress",
                            Filter::Seeding => "No transfers seeding",
                            _ => "No paused transfers",
                        })
                        .child(
                            button(&th, "clear", "Show All")
                                .text_color(th.text)
                                .child("Show All")
                                .on_click(cx.listener(|this, _, _, cx| {
                                    this.filter = Filter::All;
                                    cx.notify();
                                })),
                        ),
                )
            } else {
                root.child(transfer_list(rows, inset, self.filter))
            };
        }

        if let Some((msg, error)) = self.toast.clone() {
            root.child(toast(&th, msg, error, false, self.toast_epoch))
        } else if self.pending > 0 {
            let msg = if self.pending == 1 {
                "Adding transfer…".into()
            } else {
                format!("Adding {} transfers…", self.pending)
            };
            root.child(toast(&th, msg.into(), false, true, self.toast_epoch))
        } else {
            root
        }
    }
}

fn transfer_list(rows: Vec<Control>, inset: f32, filter: Filter) -> Control {
    div()
        .id(("list", filter as usize))
        .flex_1()
        .min_h_0()
        .overflow_y_scroll()
        .px(px(inset))
        .pb(px(20.))
        .flex()
        .flex_col()
        .gap(px(10.))
        .children(rows)
}

fn header(
    th: &Theme,
    empty: bool,
    narrow: bool,
    update: Option<&semver::Version>,
    cx: &mut Context<Tide>,
) -> Control {
    let compact = narrow || update.is_some();
    div()
        .id("titlebar")
        .h(px(62.))
        .flex_none()
        .flex()
        .items_center()
        .gap(px(8.))
        .pl(px(94.))
        .pr(px(if narrow { 12. } else { 20. }))
        .on_mouse_down(MouseButton::Left, |e, w, _| {
            if e.click_count == 2 {
                w.titlebar_double_click()
            } else {
                w.start_window_move()
            }
        })
        .child(
            div()
                .text_size(px(17.))
                .font_weight(FontWeight::BOLD)
                .child("Tide"),
        )
        .child(div().flex_1())
        .children(update.map(|v| {
            button(th, "restart", "Restart to update")
                .text_color(th.blue)
                .child(if narrow {
                    "Restart"
                } else {
                    "Restart to Update"
                })
                .tooltip(tip(format!("Restart to use Tide {v}")))
                .on_click(cx.listener(|this, _, _, cx| this.restart_to_update(cx)))
        }))
        .when(!empty, |s| s.child(add_actions(th, false, compact, cx)))
        .child(
            div()
                .flex()
                .gap(px(1.))
                .items_center()
                .rounded_full()
                .bg(th.button)
                .border_1()
                .border_color(th.border)
                .shadow(th.shadow())
                .on_mouse_down(MouseButton::Left, |_, _, cx| cx.stop_propagation())
                .child(
                    tool(th, "downloads", Icon::Folder, "Open download folder").on_click(
                        cx.listener(|this, _, _, cx| {
                            let path = &Settings::get(cx).download_dir;
                            if path.is_dir() {
                                cx.open_with_system(path)
                            } else {
                                this.toast("Choose an available folder in Settings", true, cx)
                            }
                        }),
                    ),
                )
                .child(div().h(px(15.)).w(px(1.)).bg(th.border))
                .child(
                    tool(th, "settings", Icon::Settings, "Settings  ⌘,")
                        .on_click(|_, _, cx| crate::prefs::open(cx)),
                ),
        )
}

fn tool(th: &Theme, id: &'static str, kind: Icon, label: &'static str) -> Control {
    let hover = th.hover;
    control(id, label)
        .w(px(38.))
        .h(px(32.))
        .hover(move |s| s.bg(hover))
        .child(icon(kind, 17., th.text))
        .tooltip(tip(label))
}

fn add_actions(th: &Theme, large: bool, compact: bool, cx: &mut Context<Tide>) -> gpui::Div {
    let height = if large { 40. } else { 34. };
    let size = if large { 17. } else { 16. };
    let open = if large { "Open Torrent" } else { "Open" };
    let paste = button_base(th, "paste", "Paste Magnet")
        .aria_keyshortcuts("Meta+V")
        .h(px(height))
        .text_color(white())
        .border_color(white().opacity(0.24))
        .bg(gradient(rgb(0x269dff).into(), rgb(0x0064ed).into()))
        .hover(|s| s.bg(rgb(0x178bff)))
        .child(icon(Icon::Link, size, white()))
        .when(!compact, |s| s.child("Paste Magnet"))
        .when(large, |s| {
            s.child(
                div()
                    .text_size(px(12.))
                    .text_color(white().opacity(0.82))
                    .child("⌘V"),
            )
        })
        .tooltip(tip("Paste magnet link  ⌘V"))
        .on_click(cx.listener(|this, _, w, cx| this.paste(&PasteMagnet, w, cx)));
    let file = button(th, "open", "Open Torrent")
        .aria_keyshortcuts("Meta+O")
        .h(px(height))
        .child(icon(Icon::Open, size, th.text))
        .when(!compact, |s| s.child(open))
        .when(large, |s| {
            s.child(div().text_size(px(12.)).text_color(th.sub).child("⌘O"))
        })
        .tooltip(tip("Open torrent files  ⌘O"))
        .on_click(cx.listener(|this, _, w, cx| this.open(&OpenTorrent, w, cx)));
    div()
        .flex()
        .gap(px(if large { 12. } else { 8. }))
        .child(paste.when(compact, |s| s.px_0().w(px(height))))
        .child(file.when(compact, |s| s.px_0().w(px(height))))
}

fn empty_state(
    th: &Theme,
    art: Arc<Image>,
    short: bool,
    cx: &mut Context<Tide>,
) -> impl IntoElement {
    div()
        .flex_1()
        .flex()
        .flex_col()
        .items_center()
        .justify_center()
        .pb(px(if short { 30. } else { 76. }))
        .child(
            img(art)
                .w(px(if short { 132. } else { 220. }))
                .h(px(if short { 90. } else { 150. })),
        )
        .child(
            div()
                .mt(px(if short { 0. } else { 9. }))
                .text_size(px(if short { 21. } else { 26. }))
                .line_height(px(32.))
                .font_weight(FontWeight::BOLD)
                .child("No transfers yet"),
        )
        .child(
            div()
                .mt(px(6.))
                .text_size(px(14.))
                .text_color(th.sub)
                .child("Drop .torrent files anywhere in this window."),
        )
        .child(
            div()
                .mt(px(if short { 14. } else { 24. }))
                .child(add_actions(th, true, false, cx)),
        )
        .with_animation(
            "welcome",
            Animation::new(Duration::from_millis(300)).with_easing(gpui::ease_out_quint()),
            |s, t| s.opacity(t).top(px((1. - t) * 8.)),
        )
}

fn summary(th: &Theme, rates: &Rates, short: bool, inset: f32) -> impl IntoElement {
    let metric = |data: &[u64], direction, label: &'static str, color: Hsla| {
        let rate = *data.last().unwrap_or(&0);
        let peak = speed(data.iter().copied().max().unwrap_or_default());
        let speed = speed(rate);
        let (number, unit) = speed.split_once(' ').unwrap();
        div()
            .id(label)
            .role(Role::Group)
            .aria_label(format!("{label} speed {speed}"))
            .flex_1()
            .min_w_0()
            .flex()
            .items_center()
            .gap(px(10.))
            .px(px(inset))
            .tooltip(tip(format!("{label} peak in the last minute · {peak}")))
            .child(
                div()
                    .size(px(if short { 26. } else { 36. }))
                    .rounded_full()
                    .flex_none()
                    .flex()
                    .items_center()
                    .justify_center()
                    .bg(color.opacity(0.14))
                    .child(icon(direction, if short { 15. } else { 20. }, color)),
            )
            .child(
                div()
                    .flex_none()
                    .flex()
                    .flex_col()
                    .when(!short, |s| {
                        s.child(
                            div()
                                .text_size(px(12.))
                                .text_color(th.sub)
                                .font_weight(FontWeight::MEDIUM)
                                .child(label),
                        )
                    })
                    .child(
                        div()
                            .flex()
                            .items_baseline()
                            .gap(px(4.))
                            .child(
                                div()
                                    .text_size(px(if short { 16. } else { 23. }))
                                    .line_height(px(28.))
                                    .font_weight(FontWeight::SEMIBOLD)
                                    .child(number.to_owned()),
                            )
                            .child(
                                div()
                                    .text_size(px(12.))
                                    .text_color(th.sub)
                                    .font_weight(FontWeight::MEDIUM)
                                    .child(unit.to_owned()),
                            ),
                    ),
            )
            .child(sparkline(data.to_vec(), color, short))
    };
    th.panel()
        .mx(px(inset))
        .h(px(if short { 46. } else { 86. }))
        .flex()
        .items_center()
        .child(metric(&rates.down, Icon::Down, "Download", th.blue))
        .child(div().w(px(1.)).h(relative(0.54)).bg(th.border))
        .child(metric(&rates.up, Icon::Up, "Upload", th.green))
}

fn sparkline(data: Vec<u64>, color: Hsla, short: bool) -> impl IntoElement {
    canvas(
        |_, _, _| (),
        move |bounds, _, window, _| {
            let width = bounds.size.width - px(4.);
            if width < px(15.) {
                return;
            }
            let peak = data.iter().copied().max().unwrap_or_default();
            let height = bounds.size.height - px(8.);
            let baseline_y = if peak == 0 {
                bounds.size.height * 0.5
            } else {
                px(4.)
            };
            let origin = bounds.bottom_left() - point(px(0.), baseline_y);
            let max = peak.max(1) as f32;
            let mut baseline = PathBuilder::stroke(px(1.)).dash_array(&[px(2.), px(3.)]);
            baseline.move_to(origin);
            baseline.line_to(origin + point(width, px(0.)));
            if let Ok(path) = baseline.build() {
                window.paint_path(path, color.opacity(0.38));
            }

            if data.is_empty() {
                return;
            }
            let mut line = PathBuilder::stroke(px(1.8));
            let mut area = PathBuilder::fill();
            let mut end = origin;
            for (i, sample) in data.iter().enumerate() {
                let x = width * ((SAMPLES - data.len() + i) as f32 / (SAMPLES - 1) as f32);
                let p = origin + point(x, -height * (*sample as f32 / max));
                if i == 0 {
                    area.move_to(origin + point(x, px(0.)));
                    area.line_to(p);
                    line.move_to(p);
                } else {
                    let mid = (end.x + p.x) * 0.5;
                    for path in [&mut area, &mut line] {
                        path.cubic_bezier_to(p, point(mid, end.y), point(mid, p.y));
                    }
                }
                end = p;
            }
            area.line_to(origin + point(width, px(0.)));
            if let Ok(path) = area.build() {
                window.paint_path(path, gradient(color.opacity(0.32), color.opacity(0.01)));
            }
            if let Ok(path) = line.build() {
                window.paint_path(path, color);
            }
            for (r, fill) in [(4., color.opacity(0.20)), (2.4, color)] {
                let marker = gpui::Bounds::centered_at(end, gpui::size(px(2. * r), px(2. * r)));
                window.paint_quad(gpui::fill(marker, fill).corner_radii(px(r)));
            }
        },
    )
    .flex_1()
    .min_w_0()
    .h(px(if short { 24. } else { 42. }))
}

fn filters(
    th: &Theme,
    current: Filter,
    total: usize,
    narrow: bool,
    inset: f32,
    cx: &mut Context<Tide>,
) -> impl IntoElement {
    let hover = th.hover;
    div()
        .flex()
        .items_center()
        .flex_none()
        .justify_between()
        .mx(px(inset + 2.))
        .h(px(if narrow { 50. } else { 60. }))
        .child(
            div()
                .flex()
                .items_center()
                .gap(px(8.))
                .child(
                    div()
                        .font_weight(FontWeight::SEMIBOLD)
                        .text_size(px(if narrow { 15. } else { 18. }))
                        .child("Transfers"),
                )
                .when(!narrow, |s| {
                    s.child(
                        div()
                            .rounded_full()
                            .bg(th.track)
                            .text_color(th.sub)
                            .text_size(px(12.))
                            .font_weight(FontWeight::SEMIBOLD)
                            .px(px(7.))
                            .child(total.to_string()),
                    )
                }),
        )
        .child(
            div().flex().p(px(2.)).rounded_full().bg(th.track).children(
                [
                    Filter::All,
                    Filter::Downloading,
                    Filter::Seeding,
                    Filter::Paused,
                ]
                .into_iter()
                .map(|f| {
                    let selected = f == current;
                    control(f.label(), f.label())
                        .aria_toggled(selected.into())
                        .h(px(25.))
                        .px(px(if narrow { 7. } else { 12. }))
                        .text_size(px(12.))
                        .font_weight(FontWeight::MEDIUM)
                        .child(f.label())
                        .when(selected, |s| s.bg(th.selected).shadow(th.shadow()))
                        .when(!selected, |s| {
                            s.text_color(th.sub).hover(move |s| s.bg(hover))
                        })
                        .on_click(cx.listener(move |this, _, _, cx| {
                            this.filter = f;
                            cx.notify();
                        }))
                }),
            ),
        )
}

fn file_icon(name: &str) -> impl IntoElement {
    let ext = name
        .rsplit_once('.')
        .map(|(_, ext)| ext.to_ascii_lowercase());
    let (kind, top, bottom) = match ext.as_deref() {
        Some("mkv" | "mp4" | "avi" | "mov" | "webm" | "m4v") => (Icon::Film, 0xc582ff, 0x752fe0),
        Some("mp3" | "aac" | "wav" | "flac" | "m4a") => (Icon::Music, 0xff8493, 0xe52357),
        Some("zip" | "tar" | "7z" | "gz" | "xz" | "rar") => (Icon::Archive, 0xffc666, 0xe8750b),
        Some("iso" | "dmg" | "img") => (Icon::Disk, 0x9caec9, 0x4a5e82),
        Some("pdf" | "epub" | "txt") => (Icon::File, 0x63bdff, 0x2266ef),
        _ => (Icon::Folder, 0x60ceff, 0x1374ef),
    };
    div()
        .size(px(42.))
        .flex_none()
        .rounded(px(11.))
        .flex()
        .items_center()
        .justify_center()
        .bg(gradient(rgb(top).into(), rgb(bottom).into()))
        .border_1()
        .border_color(white().opacity(0.27))
        .child(icon(kind, 25., white()))
}

fn row(t: &Torrent, th: &Theme, narrow: bool, cx: &mut Context<Tide>) -> Control {
    let id = t.id;
    let paused = t.status == Status::Paused;
    let done = t.total_bytes > 0 && t.done_bytes >= t.total_bytes;
    let pct = if done {
        100
    } else {
        (t.progress * 100.).round().clamp(0., 99.) as u32
    };
    let (status, color, fill) = match t.status {
        Status::Starting => ("Starting".into(), th.blue, 0x368eff),
        Status::Downloading => (format!("{pct}%"), th.blue, 0x1680ff),
        Status::Seeding => ("Seeding".into(), th.green, 0x11b18c),
        Status::Paused if done => ("Completed".into(), th.green, 0x11b18c),
        Status::Paused => (format!("Paused · {pct}%"), th.sub, 0x8c9aae),
        Status::Error => ("Error".into(), th.red, 0xff514d),
    };
    let mut meta = vec![if done {
        bytes(t.total_bytes)
    } else if t.total_bytes > 0 {
        format!("{} of {}", bytes(t.done_bytes), bytes(t.total_bytes))
    } else {
        "Fetching metadata…".into()
    }];
    if let Some(err) = &t.error {
        meta = vec![err.clone()];
    } else if matches!(t.status, Status::Downloading | Status::Seeding) {
        if let Some(eta) = t.eta {
            meta.push(format!("{} left", eta_str(eta)))
        }
        if t.down_bps > 0 {
            meta.push(format!("↓ {}", speed(t.down_bps)))
        }
        if t.up_bps > 0 {
            meta.push(format!("↑ {}", speed(t.up_bps)))
        }
        meta.push(format!(
            "{} peer{}",
            t.peers,
            if t.peers == 1 { "" } else { "s" }
        ));
    }
    let meta = meta.join("  ·  ");
    let path = t.path.clone();
    let action = |key, kind, name: &'static str| {
        let remove = matches!(kind, Icon::Close);
        let hover = if remove {
            Hsla::from(rgb(0xf53f42)).opacity(0.2)
        } else {
            th.hover
        };
        control((key, id), format!("{name} {}", t.name))
            .size(px(30.))
            .hover(move |s| s.bg(hover))
            .text_color(th.sub)
            .child(icon(kind, 16., th.sub))
            .tooltip(tip(if remove {
                "Remove transfer · ⌥-click to delete files…"
            } else {
                name
            }))
    };

    th.panel()
        .id(("row", id))
        .role(Role::Group)
        .aria_label(format!("{} · {status} · {meta}", t.name))
        .flex()
        .items_center()
        .gap(px(if narrow { 10. } else { 14. }))
        .pl(px(if narrow { 12. } else { 16. }))
        .pr(px(10.))
        .py(px(15.))
        .hover(move |s| s.border_color(color.opacity(0.48)))
        .when(!narrow, |s| s.child(file_icon(&t.name)))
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
                                .id(("title", id))
                                .flex_1()
                                .min_w_0()
                                .truncate()
                                .text_size(px(14.))
                                .font_weight(FontWeight::SEMIBOLD)
                                .child(t.name.clone())
                                .tooltip(tip(t.name.clone())),
                        )
                        .child(
                            div()
                                .flex_none()
                                .flex()
                                .items_center()
                                .gap(px(4.))
                                .text_size(px(12.))
                                .font_weight(FontWeight::SEMIBOLD)
                                .text_color(color)
                                .when(
                                    done && matches!(t.status, Status::Paused | Status::Seeding),
                                    |s| {
                                        s.child(icon(
                                            if paused { Icon::Check } else { Icon::Up },
                                            13.,
                                            color,
                                        ))
                                    },
                                )
                                .child(status),
                        ),
                )
                .child(
                    div().h(px(5.)).rounded_full().bg(th.track).child(
                        div()
                            .h_full()
                            .rounded_full()
                            .bg(linear_gradient(
                                90.,
                                linear_color_stop(rgb(fill), 0.),
                                linear_color_stop(color, 1.),
                            ))
                            .with_spring(
                                "progress",
                                gpui::SpringAnimation::new(gpui::SpringConfig::new(380., 40., 1.))
                                    .to(t.progress),
                                |s, value| s.w(relative(value.clamp(0., 1.))),
                            ),
                    ),
                )
                .child(
                    div()
                        .id(("details", id))
                        .truncate()
                        .text_size(px(12.))
                        .text_color(if t.error.is_some() { th.red } else { th.sub })
                        .child(meta.clone())
                        .tooltip(tip(meta)),
                ),
        )
        .child(
            div()
                .flex()
                .items_center()
                .gap(px(2.))
                .flex_none()
                .child(
                    action(
                        "toggle",
                        if paused { Icon::Play } else { Icon::Pause },
                        if paused { "Resume" } else { "Pause" },
                    )
                    .bg(th.button)
                    .on_click(cx.listener(move |this, _, _, cx| {
                        if paused && done {
                            this.manual_seeds.insert(id);
                        } else {
                            this.manual_seeds.remove(&id);
                        }
                        this.track(this.engine.toggle(id), Operation::Toggle, cx)
                    })),
                )
                .child(action("reveal", Icon::Reveal, "Show in Finder").on_click(
                    move |_, _, cx| {
                        if let Some(existing) = path.ancestors().find(|p| p.exists()) {
                            cx.reveal_path(existing);
                        }
                    },
                ))
                .child(
                    action("remove", Icon::Close, "Remove transfer").on_click(cx.listener(
                        move |this, e: &ClickEvent, w, cx| {
                            this.remove(id, e.modifiers().alt, w, cx)
                        },
                    )),
                ),
        )
}

fn toast(
    th: &Theme,
    msg: SharedString,
    error: bool,
    pending: bool,
    epoch: u64,
) -> impl IntoElement {
    let (kind, color) = if error {
        (Icon::Alert, th.red)
    } else if pending {
        (Icon::Refresh, th.blue)
    } else {
        (Icon::Check, th.green)
    };
    div()
        .absolute()
        .bottom(px(18.))
        .left_0()
        .right_0()
        .flex()
        .justify_center()
        .child(
            div()
                .id("toast")
                .role(Role::Status)
                .flex()
                .items_center()
                .gap(px(7.))
                .max_w(px(400.))
                .px(px(15.))
                .py(px(9.))
                .rounded(px(19.))
                .bg(th.solid)
                .border_1()
                .border_color(th.border)
                .shadow(th.shadow())
                .text_size(px(13.))
                .font_weight(FontWeight::MEDIUM)
                .child(icon(kind, 16., color))
                .child(div().min_w_0().truncate().child(msg.clone()))
                .tooltip(tip(msg)),
        )
        .with_animation(
            ("notice", epoch as usize),
            Animation::new(Duration::from_millis(180)).with_easing(gpui::ease_out_quint()),
            |s, t| s.opacity(t).bottom(px(10. + 8. * t)),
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

#[cfg(test)]
mod tests {
    use super::*;

    fn transfer() -> Torrent {
        Torrent {
            id: 1,
            name: "test".into(),
            status: Status::Downloading,
            progress: 0.,
            done_bytes: 0,
            total_bytes: 0,
            down_bps: 10,
            up_bps: 2,
            peers: 0,
            eta: None,
            error: None,
            path: PathBuf::new(),
        }
    }

    #[test]
    fn completed_transfers_pause_even_without_a_previous_download_sample() {
        let mut item = transfer();
        let mut manual = HashSet::new();
        let mut poll = |status, keep, manual: &mut HashSet<usize>| {
            item.status = status;
            completed_to_pause(std::slice::from_ref(&item), keep, manual)
        };
        assert_eq!(poll(Status::Seeding, false, &mut manual), [1]);
        assert!(poll(Status::Seeding, true, &mut manual).is_empty());
        manual.insert(1);
        assert!(poll(Status::Starting, false, &mut manual).is_empty());
        assert!(poll(Status::Seeding, false, &mut manual).is_empty());
        assert!(poll(Status::Paused, false, &mut manual).is_empty());
        assert_eq!(poll(Status::Seeding, false, &mut manual), [1]);
    }

    #[test]
    fn history_totals_both_directions_and_expires_old_samples() {
        let mut rates = Rates::default();
        let mut transfer = transfer();
        rates.sample(&[transfer.clone(), transfer.clone()]);
        assert_eq!(rates.down, [20]);
        assert_eq!(rates.up, [4]);

        for i in 1..=SAMPLES {
            transfer.down_bps = i as u64;
            rates.sample(std::slice::from_ref(&transfer));
        }
        assert_eq!(rates.down.len(), SAMPLES);
        assert_eq!(rates.down[0], 1);
        assert_eq!(rates.up[0], 2);
        rates.sample(&[]);
        assert!(rates.down.is_empty() && rates.up.is_empty());
    }
}
