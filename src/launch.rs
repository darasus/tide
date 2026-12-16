//! No session restoration, peer discovery or update checks before review.
use gpui::{
    App, Context, Entity, FocusHandle, FontWeight, MouseButton, Window, actions, div, prelude::*,
    px, rgb, white,
};

use crate::{
    design::{Theme, button, button_base, navigate},
    engine::Engine,
    prefs::{line, switch},
    settings::{Settings, Store},
    ui::Tide,
};

actions!(tide, [Privacy, Licenses, RustLicenses]);

pub fn show(name: &str, cx: &App) {
    if let Ok(exe) = std::env::current_exe()
        && let Some(contents) = exe.parent().and_then(|p| p.parent())
    {
        let path = contents.join("Resources").join(name);
        if path.is_file() {
            cx.open_with_system(&path);
            return;
        }
    }
    // A source build run directly with cargo has no Resources directory.
    let root = std::path::Path::new(env!("CARGO_MANIFEST_DIR"));
    cx.open_with_system(&root.join(if name == "Privacy.txt" {
        name
    } else {
        "scripts/licenses/README.md"
    }));
}

pub struct Launch {
    focus: FocusHandle,
    initial: Vec<String>,
    tide: Option<Entity<Tide>>,
}

impl Launch {
    pub fn new(initial: Vec<String>, window: &mut Window, cx: &mut Context<Self>) -> Self {
        let focus = cx.focus_handle();
        window.focus(&focus, cx);
        let mut launch = Self {
            focus,
            initial,
            tide: None,
        };
        if Settings::get(cx).network_notice_seen {
            launch.start(window, cx);
        } else {
            cx.observe_window_appearance(window, |_, _, cx| cx.notify())
                .detach();
        }
        launch
    }

    fn start(&mut self, window: &mut Window, cx: &mut Context<Self>) {
        if self.tide.is_some() {
            return;
        }
        let engine = Engine::start(Settings::get(cx)).expect("failed to start the torrent engine");
        Settings::update(cx, |s| s.network_notice_seen = true);
        let limits = engine.clone();
        cx.observe_global::<Store>(move |_, cx| {
            let s = Settings::get(cx);
            limits.set_limits(s.download_limit, s.upload_limit);
        })
        .detach();
        let initial = std::mem::take(&mut self.initial);
        self.tide = Some(cx.new(|cx| Tide::new(engine, initial, window, cx)));
        cx.notify();
    }

    /// URLs macOS asks Tide to open: `file://` URLs of `.torrent` files double-clicked in Finder
    /// or dropped on the Dock icon, and `magnet:` links clicked in a browser. Until the user
    /// starts Tide they wait with the command-line inputs, so nothing connects before the review.
    /// Brings the window forward either way.
    pub fn open_urls(&mut self, urls: Vec<String>, window: &mut Window, cx: &mut Context<Self>) {
        let inputs = urls.into_iter().filter_map(|u| {
            if !u.starts_with("file:") {
                return Some(u);
            }
            let path = reqwest::Url::parse(&u).ok()?.to_file_path().ok();
            if path.is_none() {
                log::warn!("can't open {u}");
            }
            Some(path?.to_string_lossy().into_owned())
        });
        match &self.tide {
            Some(tide) => tide.update(cx, |tide, cx| tide.add_inputs(inputs.collect(), cx)),
            None => self.initial.extend(inputs),
        }
        window.activate_window();
        cx.activate(true);
    }

    pub fn check_for_updates(&self, cx: &mut Context<Self>) {
        if let Some(tide) = &self.tide {
            tide.update(cx, |tide, cx| tide.check_for_updates(true, cx));
        }
    }
}

impl Render for Launch {
    fn render(&mut self, window: &mut Window, cx: &mut Context<Self>) -> impl IntoElement {
        if let Some(tide) = &self.tide {
            return tide.clone().into_any_element();
        }
        let th = Theme::for_window(window);
        let s = Settings::get(cx);
        let options = th
            .panel()
            .flex()
            .flex_col()
            .gap(px(15.))
            .p(px(18.))
            .child(
                line(
                    &th,
                    "Keep seeding when done",
                    Some("Share completed files until you pause them.".into()),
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
                    Some("Listen for peers and ask your router to open a port via UPnP.".into()),
                )
                .child(switch(
                    &th,
                    "Accept incoming connections",
                    s.accept_incoming,
                    |s| s.accept_incoming = !s.accept_incoming,
                )),
            )
            .child(
                line(
                    &th,
                    "Check automatically for updates",
                    Some("Contact GitHub and install signed updates in the background.".into()),
                )
                .child(switch(
                    &th,
                    "Check automatically for updates",
                    s.auto_update,
                    |s| s.auto_update = !s.auto_update,
                )),
            );

        let network = "Tide uses BitTorrent. Peers, trackers and discovery services can see your IP address and torrent identifiers. Discovery can run even when no transfers are active.";
        let sharing = "Files can upload while downloading, even with seeding off. Only download and share content you have permission to receive and redistribute.";
        let resume =
            "Starting Tide resumes active transfers. You can change these choices in Settings.";
        let actions = div()
            .flex()
            .items_center()
            .gap(px(10.))
            .child(
                button(&th, "privacy", "Privacy and Use")
                    .child("Privacy and Use")
                    .on_click(|_, _, cx| show("Privacy.txt", cx)),
            )
            .child(div().flex_1())
            .child(
                button(&th, "quit", "Quit")
                    .child("Quit")
                    .on_click(|_, _, cx| cx.quit()),
            )
            .child(
                button_base(&th, "connect", "Start Tide")
                    .aria_description(resume)
                    .bg(rgb(0x0064d9))
                    .text_color(white())
                    .hover(|s| s.bg(rgb(0x0053bf)))
                    .child("Start Tide")
                    .on_click(cx.listener(|this, _, window, cx| this.start(window, cx))),
            );

        div()
            .id("review")
            .aria_label("Before you connect")
            .aria_description(format!("{network} {sharing}"))
            .track_focus(&self.focus)
            .tab_group()
            .on_key_down(navigate)
            .size_full()
            .bg(th.background())
            .text_color(th.text)
            .text_size(px(14.))
            .overflow_y_scroll()
            .child(
                div()
                    .h(px(48.))
                    .on_mouse_down(MouseButton::Left, |_, window, _| window.start_window_move()),
            )
            .child(
                div()
                    .px(px(32.))
                    .pb(px(24.))
                    .flex()
                    .flex_col()
                    .gap(px(16.))
                    .child(
                        div()
                            .text_size(px(26.))
                            .font_weight(FontWeight::SEMIBOLD)
                            .child("Before you connect"),
                    )
                    .child(div().line_height(px(20.)).child(network))
                    .child(div().line_height(px(20.)).child(sharing))
                    .child(options)
                    .child(div().text_color(th.sub).text_size(px(13.)).child(resume))
                    .child(actions),
            )
            .into_any_element()
    }
}
