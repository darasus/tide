mod design;
mod engine;
mod glass;
mod launch;
mod prefs;
mod settings;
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
    let settings = settings::Settings::load();

    // Files and magnet links macOS asks Tide to open (Finder, the Dock icon, a browser). They can
    // arrive before the main window exists, on a launch they caused, so the channel holds them
    // until the window is ready to take them.
    let (opened_tx, mut opened) = tokio::sync::mpsc::unbounded_channel::<Vec<String>>();
    let app = gpui_platform::application();
    app.on_open_urls(move |urls| {
        let _ = opened_tx.send(urls);
    });
    app.run(move |cx: &mut App| {
        cx.set_global(settings::Store(settings));
        cx.on_action(|_: &launch::Privacy, cx| launch::show("Privacy.txt", cx));
        cx.on_action(|_: &launch::Licenses, cx| launch::show("Third-Party-Notices.txt", cx));
        cx.on_action(|_: &launch::RustLicenses, cx| launch::show("COPYRIGHT-library.html", cx));
        cx.bind_keys([
            KeyBinding::new("cmd-,", ui::OpenSettings, None),
            KeyBinding::new("cmd-v", ui::PasteMagnet, None),
            KeyBinding::new("cmd-o", ui::OpenTorrent, None),
            KeyBinding::new("cmd-q", ui::Quit, None),
        ]);
        cx.on_action(|_: &ui::Quit, cx| cx.quit());
        cx.on_action(|_: &ui::OpenSettings, cx| prefs::open(cx));
        cx.set_menus(vec![
            Menu {
                name: "Tide".into(),
                items: vec![
                    MenuItem::action("Settings…", ui::OpenSettings),
                    MenuItem::action("Check for Updates…", ui::CheckForUpdates),
                    MenuItem::separator(),
                    MenuItem::action("Privacy and Use", launch::Privacy),
                    MenuItem::action("Third-Party Notices", launch::Licenses),
                    MenuItem::action("Rust Library Notices", launch::RustLicenses),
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

        let bounds = Bounds::centered(None, size(px(700.), px(552.)), cx);
        let opening = cx.open_window(
            WindowOptions {
                window_bounds: Some(WindowBounds::Windowed(bounds)),
                titlebar: Some(TitlebarOptions {
                    title: Some("Tide".into()),
                    appears_transparent: true,
                    traffic_light_position: Some(point(px(21.), px(24.))),
                }),
                window_background: WindowBackgroundAppearance::Transparent,
                window_min_size: Some(size(px(440.), px(320.))),
                ..Default::default()
            },
            move |window, cx| {
                // Keep the transfer engine and its polling tasks alive with the main window.
                #[cfg(target_os = "macos")]
                window.on_window_should_close(cx, |_, cx| {
                    cx.hide();
                    false
                });
                if std::env::var_os("TIDE_NO_GLASS").is_none() {
                    glass::apply(window);
                }
                cx.new(|cx| launch::Launch::new(initial, window, cx))
            },
        );
        cx.spawn(async move |cx| {
            let main = opening.await?;
            cx.update(|cx| {
                #[cfg(not(target_os = "macos"))]
                cx.on_window_closed(move |cx, id| {
                    if id == main.window_id() {
                        cx.quit();
                    }
                })
                .detach();
                // App-level so it works from the menu and from Settings too. Progress and results
                // show in Settings, so the menu item opens it.
                cx.on_action(move |_: &ui::CheckForUpdates, cx| {
                    if !settings::Settings::get(cx).network_notice_seen {
                        return;
                    }
                    prefs::open(cx);
                    // Deferred: from the menu this runs while GPUI is still updating the main
                    // window, which can't be updated again until that finishes.
                    cx.defer(move |cx| {
                        if let Err(e) =
                            main.update(cx, |launch, _, cx| launch.check_for_updates(cx))
                        {
                            log::error!("couldn't start an update check: {e:#}");
                        }
                    });
                });
            });
            while let Some(urls) = opened.recv().await {
                main.update(cx, |launch, window, cx| launch.open_urls(urls, window, cx))?;
            }
            anyhow::Ok(())
        })
        .detach_and_log_err(cx);

        cx.activate(true);
    });
}
