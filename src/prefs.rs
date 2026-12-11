//! The Settings window (⌘,).

use std::path::Path;

use gpui::{
    Action, App, AppContext as _, Bounds, Context, FontWeight, MouseButton, PathPromptOptions,
    SharedString, TaskExt as _, TitlebarOptions, Window, WindowBackgroundAppearance, WindowBounds,
    WindowOptions, div, hsla, linear_color_stop, linear_gradient, point, prelude::*, px, size,
};

use crate::{
    engine::Status,
    settings::Settings,
    ui::{CheckForUpdates, Theme, UpdateStatus, accent, glass_shadow, pill},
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

pub struct Prefs;

/// Brings the Settings window forward, opening it if needed.
pub fn open(cx: &mut App) {
    if let Some(existing) = cx.windows().into_iter().find_map(|w| w.downcast::<Prefs>()) {
        let _ = existing.update(cx, |_, window, _| window.activate_window());
        return;
    }
    let bounds = Bounds::centered(None, size(px(480.), px(640.)), cx);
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
            cx.new(|_| Prefs)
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

        let downloads = card(&th, "Downloads").child(
            line(&th, "Save to", None).child(
                div()
                    .flex()
                    .items_center()
                    .gap(px(8.))
                    .min_w_0()
                    .child(
                        div()
                            .text_color(th.sub)
                            .truncate()
                            .child(pretty_path(&s.download_dir)),
                    )
                    .child(
                        pill(&th, "folder", "Change…", "")
                            .on_click(cx.listener(|this, _, _, cx| this.choose_folder(cx))),
                    ),
            ),
        );

        let speed = card(&th, "Speed limits")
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

        let sharing = card(&th, "Sharing")
            .child(
                line(
                    &th,
                    "Keep seeding when done",
                    Some("Share finished downloads back until you pause them.".into()),
                )
                .child(switch(&th, "seed", s.keep_seeding, |s| {
                    s.keep_seeding = !s.keep_seeding
                })),
            )
            .child(
                line(
                    &th,
                    "Accept incoming connections",
                    Some(
                        format!(
                            "Listens on port {} and asks your router to open it. \
                             Applies the next time Tide opens.",
                            s.port
                        )
                        .into(),
                    ),
                )
                .child(switch(&th, "incoming", s.accept_incoming, |s| {
                    s.accept_incoming = !s.accept_incoming
                })),
            );

        let current = update::current_version();
        let status = UpdateStatus::get(cx).clone();
        let checking = matches!(status, UpdateStatus::Checking);
        let note: SharedString = match status {
            UpdateStatus::Idle => format!("You have Tide {current}."),
            UpdateStatus::Checking => "Checking for updates…".into(),
            UpdateStatus::UpToDate => format!("Tide {current} is the latest version."),
            UpdateStatus::Ready(v) => format!("Tide {v} is downloaded. Restart Tide to update."),
            UpdateStatus::Failed(e) => format!("Couldn't check for updates: {e}"),
            UpdateStatus::Unavailable => {
                "Updates work only in Tide installed from a release.".into()
            }
        }
        .into();
        let updates = card(&th, "Updates")
            .child(line(&th, "Check automatically", Some(note)).child(switch(
                &th,
                "auto-update",
                s.auto_update,
                |s| s.auto_update = !s.auto_update,
            )))
            .child(
                line(&th, "", None).child(
                    pill(
                        &th,
                        "check-now",
                        if checking { "Checking…" } else { "Check Now" },
                        "",
                    )
                    .on_click(|_, window, cx| {
                        window.dispatch_action(CheckForUpdates.boxed_clone(), cx)
                    }),
                ),
            );

        div()
            .id("prefs")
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
                    .text_size(px(14.))
                    .font_weight(FontWeight::SEMIBOLD)
                    .on_mouse_down(MouseButton::Left, |_, window, _| window.start_window_move())
                    .child("Settings"),
            )
            .child(
                div()
                    .id("prefs-body")
                    .flex_1()
                    .overflow_y_scroll()
                    .px(px(16.))
                    .pb(px(16.))
                    .flex()
                    .flex_col()
                    .gap(px(12.))
                    .child(downloads)
                    .child(speed)
                    .child(sharing)
                    .child(updates),
            )
    }
}

// ── Pieces ───────────────────────────────────────────────────────────────────

fn card(th: &Theme, title: &'static str) -> gpui::Div {
    div()
        .flex()
        .flex_col()
        .gap(px(12.))
        .px(px(16.))
        .py(px(14.))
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
                .text_size(px(11.))
                .font_weight(FontWeight::SEMIBOLD)
                .text_color(th.faint)
                .child(title.to_uppercase()),
        )
}

/// A label (with an optional explanation under it) on the left, a control on the right.
fn line(th: &Theme, label: &'static str, note: Option<SharedString>) -> gpui::Div {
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

fn switch(
    th: &Theme,
    id: &'static str,
    on: bool,
    flip: fn(&mut Settings),
) -> gpui::Stateful<gpui::Div> {
    let (c1, c2) = accent(Status::Downloading);
    let track = div()
        .id(id)
        .flex_none()
        .w(px(40.))
        .h(px(24.))
        .p(px(2.))
        .flex()
        .rounded_full()
        .cursor_pointer()
        .border_1()
        .border_color(th.card_border);
    let track = if on {
        track.justify_end().bg(linear_gradient(
            90.,
            linear_color_stop(c1, 0.),
            linear_color_stop(c2, 1.),
        ))
    } else {
        track.justify_start().bg(th.track)
    };
    track
        .child(
            div()
                .size(px(18.))
                .rounded_full()
                .bg(hsla(0., 0., 1., 1.))
                .shadow(glass_shadow(th)),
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
    let selected_bg = th.button_hover;
    div()
        .flex()
        .flex_none()
        .p(px(2.))
        .gap(px(2.))
        .rounded_full()
        .bg(th.track)
        .children(options.iter().enumerate().map(|(i, &(label, value))| {
            let chosen = value == current;
            let seg = div()
                .id((id, i))
                .h(px(24.))
                .px(px(10.))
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
                    .shadow(glass_shadow(th))
            } else {
                seg.text_color(th.sub)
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
