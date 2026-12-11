mod engine;
mod glass;
mod ui;
mod update;

use gpui::{
    App, AppContext as _, Bounds, KeyBinding, Menu, MenuItem, TaskExt as _, TitlebarOptions,
    WindowBackgroundAppearance, WindowBounds, WindowOptions, point, px, size,
};

fn main() {
    env_logger::Builder::from_env(env_logger::Env::default().default_filter_or("warn")).init();
    let initial: Vec<String> = std::env::args()
        .skip(1)
        .filter(|a| !a.starts_with("-psn_"))
        .collect();
    let engine = engine::Engine::start().expect("failed to start the torrent engine");

    gpui_platform::application().run(move |cx: &mut App| {
        cx.bind_keys([
            KeyBinding::new("cmd-v", ui::PasteMagnet, None),
            KeyBinding::new("cmd-o", ui::OpenTorrent, None),
            KeyBinding::new("cmd-q", ui::Quit, None),
        ]);
        cx.on_action(|_: &ui::Quit, cx| cx.quit());
        cx.set_menus(vec![
            Menu {
                name: "Tide".into(),
                items: vec![
                    MenuItem::action("Check for Updates…", ui::CheckForUpdates),
                    MenuItem::separator(),
                    MenuItem::action("Quit Tide", ui::Quit),
                ],
                disabled: false,
            },
            Menu {
                name: "File".into(),
                items: vec![
                    MenuItem::action("Open Torrent…", ui::OpenTorrent),
                    MenuItem::action("Paste Magnet Link", ui::PasteMagnet),
                ],
                disabled: false,
            },
        ]);
        cx.on_window_closed(|cx, _| cx.quit()).detach();

        let engine = engine.clone();
        let initial = initial.clone();
        let bounds = Bounds::centered(None, size(px(640.), px(560.)), cx);
        cx.open_window(
            WindowOptions {
                window_bounds: Some(WindowBounds::Windowed(bounds)),
                titlebar: Some(TitlebarOptions {
                    title: Some("Tide".into()),
                    appears_transparent: true,
                    traffic_light_position: Some(point(px(20.), px(20.))),
                }),
                window_background: WindowBackgroundAppearance::Transparent,
                window_min_size: Some(size(px(440.), px(320.))),
                ..Default::default()
            },
            move |window, cx| {
                if std::env::var_os("TIDE_NO_GLASS").is_none() {
                    glass::apply(window);
                }
                cx.new(|cx| ui::Tide::new(engine, initial, window, cx))
            },
        )
        .detach_and_log_err(cx);

        cx.activate(true);
    });
}
