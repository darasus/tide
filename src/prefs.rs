//! The Settings window (⌘,).

use std::path::Path;

use gpui::{
    Action, AnimationExt, App, AppContext as _, Bounds, Context, FontWeight, MouseButton,
    PathPromptOptions, Role, SharedString, SpringAnimation, SpringConfig, TaskExt as _,
    TitlebarOptions, Window, WindowBackgroundAppearance, WindowBounds, WindowOptions, div, point,
    prelude::*, px, rgb, size,
};

use crate::{
    design::{Icon, Theme, button, control, icon, navigate, tip},
    settings::Settings,
    ui::{CheckForUpdates, UpdateStatus},
    update,
};

const DOWNLOAD_LIMITS: &[(&str, Option<u32>)] = &[
    ("Unlimited", None),
    ("1 MB/s", Some(1_000_000)),
    ("5 MB/s", Some(5_000_000)),
    ("20 MB/s", Some(20_000_000)),
];
const UPLOAD_LIMITS: &[(&str, Option<u32>)] = &[
    ("Unlimited", None),
    ("100 KB/s", Some(100_000)),
    ("1 MB/s", Some(1_000_000)),
    ("5 MB/s", Some(5_000_000)),
];

pub struct Prefs(gpui::FocusHandle);

/// Brings the Settings window forward, opening it if needed.
pub fn open(cx: &mut App) {
    if let Some(existing) = cx.windows().into_iter().find_map(|w| w.downcast::<Prefs>()) {
        let _ = existing.update(cx, |_, window, _| window.activate_window());
        return;
    }
    let bounds = Bounds::centered(None, size(px(510.), px(610.)), cx);
    let opened = cx.open_window(
        WindowOptions {
            window_bounds: Some(WindowBounds::Windowed(bounds)),
            titlebar: Some(TitlebarOptions {
                title: Some("Settings".into()),
                appears_transparent: true,
                traffic_light_position: Some(point(px(20.), px(20.))),
            }),
            window_background: WindowBackgroundAppearance::Transparent,
            is_resizable: false,
            ..Default::default()
        },
        |window, cx| {
            if std::env::var_os("TIDE_NO_GLASS").is_none() {
                crate::glass::apply(window);
            }
            cx.new(|cx| {
                let focus = cx.focus_handle();
                window.focus(&focus, cx);
                Prefs(focus)
            })
        },
    );
    opened.detach_and_log_err(cx);
}

impl Prefs {
    fn choose_folder(&mut self, cx: &mut Context<Self>) {
        let rx = cx.prompt_for_paths(PathPromptOptions {
            files: false,
            directories: true,
            multiple: false,
            prompt: Some("Choose".into()),
        });
        cx.spawn(async move |this, cx| {
            if let Ok(Ok(Some(mut paths))) = rx.await
                && let Some(dir) = paths.pop()
            {
                let _ = this.update(cx, |_, cx| {
                    Settings::update(cx, |s| s.download_dir = dir);
                    cx.notify();
                });
            }
        })
        .detach();
    }
}

impl Render for Prefs {
    fn render(&mut self, window: &mut Window, cx: &mut Context<Self>) -> impl IntoElement {
        let th = Theme::for_window(window);
        let s = Settings::get(cx).clone();

        let downloads = card(&th, "Downloads", Icon::Folder).child(
            line(&th, "Save to", None).child(
                div()
                    .flex()
                    .items_center()
                    .gap(px(8.))
                    .min_w_0()
                    .child(
                        div()
                            .id("path")
                            .tooltip(tip(pretty_path(&s.download_dir)))
                            .text_color(th.sub)
                            .truncate()
                            .child(pretty_path(&s.download_dir)),
                    )
                    .child(
                        button(&th, "folder", "Change download folder")
                            .child("Change…")
                            .on_click(cx.listener(|this, _, _, cx| this.choose_folder(cx))),
                    ),
            ),
        );

        let speed = card(&th, "Speed Limits", Icon::Down)
            .child(line(&th, "Download", None).child(segmented(
                &th,
                "down",
                DOWNLOAD_LIMITS,
                s.download_limit,
                |s, v| s.download_limit = v,
            )))
            .child(line(&th, "Upload", None).child(segmented(
                &th,
                "up",
                UPLOAD_LIMITS,
                s.upload_limit,
                |s, v| s.upload_limit = v,
            )));

        let sharing = card(&th, "Sharing", Icon::Peers)
            .child(
                line(
                    &th,
                    "Keep seeding when done",
                    Some("Uploads can still occur during downloads.".into()),
                )
                .child(switch(
                    &th,
                    "Keep seeding when done",
                    s.keep_seeding,
                    |s| s.keep_seeding = !s.keep_seeding,
                )),
            )
            .child(
                line(
                    &th,
                    "Accept incoming connections",
                    Some(
                        format!(
                            "Ask your router to open port {} via UPnP. \
                             Restart Tide to apply.",
                            s.port
                        )
                        .into(),
                    ),
                )
                .child(switch(
                    &th,
                    "Accept incoming connections",
                    s.accept_incoming,
                    |s| s.accept_incoming = !s.accept_incoming,
                )),
            );

        let current = update::current_version();
        let status = UpdateStatus::get(cx).clone();
        let checking = matches!(status, UpdateStatus::Checking);
        let blocked = checking || !s.network_notice_seen;
        let note: SharedString = match status {
            UpdateStatus::Idle if !s.network_notice_seen => {
                "Start Tide before checking for updates.".into()
            }
            UpdateStatus::Idle => format!("Tide {current}"),
            UpdateStatus::Checking => "Checking for updates…".into(),
            UpdateStatus::UpToDate => format!("Tide {current} is the latest version."),
            UpdateStatus::Ready(v) => format!("Tide {v} is downloaded. Restart Tide to update."),
            UpdateStatus::Failed(e) => format!("Couldn't check for updates: {e}"),
            UpdateStatus::Unavailable => "Install a release build to receive updates.".into(),
        }
        .into();
        let updates = card(&th, "Updates", Icon::Refresh)
            .child(line(&th, "Check automatically", None).child(switch(
                &th,
                "Check automatically",
                s.auto_update,
                |s| s.auto_update = !s.auto_update,
            )))
            .child(
                div()
                    .flex()
                    .items_center()
                    .justify_between()
                    .gap(px(14.))
                    .child(
                        div()
                            .min_w_0()
                            .text_size(px(12.))
                            .text_color(th.sub)
                            .child(note),
                    )
                    .child(
                        button(&th, "check-now", "Check for updates")
                            .child(if checking { "Checking…" } else { "Check Now" })
                            .when(blocked, |s| s.opacity(0.55).cursor_default())
                            .when(!blocked, |s| {
                                s.on_click(|_, window, cx| {
                                    window.dispatch_action(CheckForUpdates.boxed_clone(), cx)
                                })
                            }),
                    ),
            );

        div()
            .id("prefs")
            .track_focus(&self.0)
            .tab_group()
            .on_key_down(navigate)
            .bg(th.background())
            .size_full()
            .flex()
            .flex_col()
            .text_color(th.text)
            .text_size(px(13.))
            .child(
                div()
                    .id("prefs-titlebar")
                    .h(px(56.))
                    .flex_none()
                    .flex()
                    .items_center()
                    .justify_center()
                    .text_size(px(16.))
                    .font_weight(FontWeight::SEMIBOLD)
                    .on_mouse_down(MouseButton::Left, |_, window, _| window.start_window_move())
                    .child("Settings"),
            )
            .child(
                div()
                    .id("prefs-body")
                    .flex_1()
                    .overflow_y_scroll()
                    .px(px(20.))
                    .pb(px(16.))
                    .flex()
                    .flex_col()
                    .gap(px(14.))
                    .child(downloads)
                    .child(speed)
                    .child(sharing)
                    .child(updates),
            )
    }
}

// ── Pieces ───────────────────────────────────────────────────────────────────

fn card(th: &Theme, title: &'static str, kind: Icon) -> gpui::Div {
    th.panel()
        .flex()
        .flex_col()
        .gap(px(10.))
        .px(px(16.))
        .py(px(12.))
        .child(
            div()
                .flex()
                .items_center()
                .gap(px(7.))
                .text_size(px(14.))
                .font_weight(FontWeight::SEMIBOLD)
                .child(icon(kind, 17., th.blue))
                .child(title),
        )
}

/// A label (with an optional explanation under it) on the left, a control on the right.
pub(crate) fn line(th: &Theme, label: &'static str, note: Option<SharedString>) -> gpui::Div {
    div()
        .flex()
        .items_center()
        .justify_between()
        .gap(px(16.))
        .child(
            div()
                .flex()
                .flex_col()
                .gap(px(3.))
                .min_w_0()
                .flex_shrink(1.)
                .child(div().font_weight(FontWeight::MEDIUM).child(label))
                .children(note.map(|n| div().text_size(px(11.5)).text_color(th.sub).child(n))),
        )
}

pub(crate) fn switch(
    th: &Theme,
    id: &'static str,
    on: bool,
    flip: fn(&mut Settings),
) -> gpui::Stateful<gpui::Div> {
    control(id, id)
        .role(Role::Switch)
        .aria_toggled(on.into())
        .w(px(38.))
        .h(px(23.))
        .justify_start()
        .p(px(2.))
        .bg(if on { rgb(0x087fff).into() } else { th.track })
        .child(
            div()
                .size(px(17.))
                .rounded_full()
                .bg(gpui::white())
                .shadow(th.shadow())
                .with_spring(
                    "knob",
                    SpringAnimation::new(SpringConfig::new(520., 38., 1.)).to(if on {
                        15.0_f32
                    } else {
                        0.
                    }),
                    |s, x| s.left(px(x)),
                ),
        )
        .on_click(move |_, _, cx| Settings::update(cx, flip))
}

fn segmented(
    th: &Theme,
    id: &'static str,
    options: &'static [(&'static str, Option<u32>)],
    current: Option<u32>,
    set: fn(&mut Settings, Option<u32>),
) -> gpui::Div {
    let selected_bg = th.selected;
    let hover = th.hover;
    div()
        .flex()
        .flex_none()
        .p(px(2.))
        .gap(px(2.))
        .rounded_full()
        .bg(th.track)
        .children(options.iter().enumerate().map(|(i, &(label, value))| {
            let chosen = value == current;
            let seg = control((id, i), format!("{id} {label}"))
                .aria_toggled(chosen.into())
                .h(px(24.))
                .w(px(76.))
                .flex()
                .items_center()
                .rounded_full()
                .text_size(px(11.5))
                .cursor_pointer()
                .child(label)
                .on_click(move |_, _, cx| Settings::update(cx, |s| set(s, value)));
            if chosen {
                seg.bg(selected_bg)
                    .font_weight(FontWeight::MEDIUM)
                    .shadow(th.shadow())
            } else {
                seg.text_color(th.sub).hover(move |s| s.bg(hover))
            }
        }))
}

/// `/Users/me/Downloads` → `~/Downloads`.
fn pretty_path(path: &Path) -> String {
    match dirs::home_dir().and_then(|home| path.strip_prefix(home).ok().map(Path::to_path_buf)) {
        Some(rest) => format!("~/{}", rest.display()),
        None => path.display().to_string(),
    }
}
