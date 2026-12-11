//! Shared surfaces, controls and template icons for the two Tide windows.
use gpui::{
    AnyView, App, BoxShadow, Context, Div, ElementId, FontWeight, Hsla, KeyDownEvent, MouseButton,
    Role, SharedString, Stateful, Window, WindowAppearance, div, linear_color_stop,
    linear_gradient, point, prelude::*, px, rgb, svg,
};

pub type Control = Stateful<Div>;

#[derive(Clone, Copy)]
pub struct Theme {
    pub dark: bool,
    pub text: Hsla,
    pub sub: Hsla,
    pub border: Hsla,
    pub track: Hsla,
    pub hover: Hsla,
    pub button: Hsla,
    pub selected: Hsla,
    pub blue: Hsla,
    pub green: Hsla,
    pub red: Hsla,
    pub solid: Hsla,
}

impl Theme {
    pub fn for_window(window: &Window) -> Self {
        let dark = matches!(
            window.appearance(),
            WindowAppearance::Dark | WindowAppearance::VibrantDark
        );
        let color = |night, day| Hsla::from(rgb(if dark { night } else { day }));
        Self {
            dark,
            text: color(0xf6f9ff, 0x121d31),
            sub: color(0xb7c4d7, 0x495b73),
            border: color(0xe4efff, 0x3e6089).opacity(if dark { 0.13 } else { 0.14 }),
            track: color(0xd0e4ff, 0x224268).opacity(0.13),
            hover: color(0xffffff, 0x204877).opacity(if dark { 0.16 } else { 0.10 }),
            button: color(0xe5f2ff, 0xffffff).opacity(if dark { 0.095 } else { 0.70 }),
            selected: color(0x59657a, 0xffffff),
            blue: color(0x64bdff, 0x0062c9),
            green: color(0x54e6bd, 0x007759),
            red: color(0xff8984, 0xbc251d),
            solid: color(0x232e41, 0xf9fcff),
        }
    }

    pub fn background(&self) -> gpui::Background {
        // Tint the native material so type stays readable even over a bright desktop.
        let (top, bottom) = if self.dark {
            (0x131b29, 0x061631)
        } else {
            (0xf9fbff, 0xdcecff)
        };
        let opacity = if std::env::var_os("TIDE_NO_GLASS").is_some() {
            1.
        } else {
            0.86
        };
        gradient(
            rgb(top).opacity(opacity).into(),
            rgb(bottom).opacity(opacity).into(),
        )
    }

    pub fn panel(&self) -> Div {
        let (a, b) = if self.dark {
            (rgb(0x34445b).opacity(0.84), rgb(0x233249).opacity(0.88))
        } else {
            (rgb(0xffffff).opacity(0.92), rgb(0xf7fbff).opacity(0.82))
        };
        div()
            .flex_none()
            .rounded(px(18.))
            .border_1()
            .border_color(self.border)
            .bg(gradient(a.into(), b.into()))
            .shadow(self.shadow())
    }

    pub fn shadow(&self) -> Vec<BoxShadow> {
        vec![
            BoxShadow {
                color: rgb(0x00133a)
                    .opacity(if self.dark { 0.2 } else { 0.09 })
                    .into(),
                offset: point(px(0.), px(4.)),
                blur_radius: px(12.),
                spread_radius: px(-4.),
                inset: false,
            },
            BoxShadow {
                color: gpui::white().opacity(if self.dark { 0.08 } else { 0.68 }),
                offset: point(px(0.), px(1.)),
                blur_radius: px(0.),
                spread_radius: px(0.),
                inset: true,
            },
        ]
    }
}

pub fn gradient(top: Hsla, bottom: Hsla) -> gpui::Background {
    linear_gradient(
        180.,
        linear_color_stop(top, 0.),
        linear_color_stop(bottom, 1.),
    )
}

pub fn navigate(e: &KeyDownEvent, window: &mut Window, cx: &mut App) {
    if e.keystroke.key == "tab" {
        if e.keystroke.modifiers.shift {
            window.focus_prev(cx)
        } else {
            window.focus_next(cx)
        }
        cx.stop_propagation();
    }
}

pub fn control(id: impl Into<ElementId>, name: impl Into<SharedString>) -> Control {
    div()
        .id(id)
        .role(Role::Button)
        .aria_label(name)
        .tab_index(0)
        .flex_none()
        .flex()
        .items_center()
        .justify_center()
        .rounded_full()
        .border_1()
        .border_color(gpui::transparent_black())
        .focus_visible(|s| s.border_color(rgb(0x329dff)))
        .cursor_pointer()
        .active(|s| s.opacity(0.68))
}

pub fn button(th: &Theme, id: &'static str, label: &'static str) -> Control {
    let hover = th.selected;
    button_base(th, id, label).hover(move |s| s.bg(hover))
}

pub fn button_base(th: &Theme, id: &'static str, label: &'static str) -> Control {
    control(id, label)
        .h(px(30.))
        .px(px(13.))
        .gap(px(7.))
        .bg(th.button)
        .border_color(th.border)
        .shadow(th.shadow())
        .on_mouse_down(MouseButton::Left, |_, _, cx| cx.stop_propagation())
        .text_size(px(13.))
        .font_weight(FontWeight::MEDIUM)
}

struct Tip(SharedString);

impl Render for Tip {
    fn render(&mut self, window: &mut Window, _: &mut Context<Self>) -> impl IntoElement {
        let th = Theme::for_window(window);
        div()
            .bg(th.solid)
            .text_color(th.text)
            .text_size(px(12.))
            .max_w(px(360.))
            .px(px(10.))
            .py(px(6.))
            .rounded(px(8.))
            .border_1()
            .border_color(th.border)
            .shadow(th.shadow())
            .child(self.0.clone())
    }
}

pub fn tip(text: impl Into<SharedString>) -> impl Fn(&mut Window, &mut App) -> AnyView + 'static {
    let text = text.into();
    move |_, cx| cx.new(|_| Tip(text.clone())).into()
}

#[derive(Clone, Copy)]
pub enum Icon {
    Link,
    Open,
    Folder,
    Settings,
    Pause,
    Play,
    Close,
    Reveal,
    Down,
    Up,
    Check,
    Alert,
    Film,
    Music,
    Archive,
    Disk,
    File,
    Peers,
    Refresh,
}

pub fn icon(kind: Icon, size: f32, color: Hsla) -> gpui::Svg {
    let path = match kind {
        Icon::Link => {
            "M9.5 14.5l5-5 M10.5 7.5l2.6-2.6a5 5 0 0 1 7 7l-2.6 2.6 M13.5 16.5l-2.6 2.6a5 5 0 1 1-7-7l2.6-2.6"
        }
        Icon::Open => {
            "M13 21H6a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2h7l6 6v3 M13 3v4a2 2 0 0 0 2 2h4 M18 14v8m-4-4h8"
        }
        Icon::Folder => {
            "M2 7a2.5 2.5 0 0 1 2.5-2.5h5L12 7h7.5A2.5 2.5 0 0 1 22 9.5v8a2.5 2.5 0 0 1-2.5 2.5h-15A2.5 2.5 0 0 1 2 17.5Z M2 10h20"
        }
        Icon::Settings => {
            "M10 2h4l.6 2.4 1.8.8L18.6 4l2.5 2.8-1.2 2.1.7 1.6 2 .6v3l-2.2.6-.8 1.7 1.1 2-2.8 2.7-2.2-1.3-1.6.6-.5 2h-3.4l-.6-2.3-1.8-.8-2 1.2-2.7-2.8 1.2-2.1-.7-1.7-2.1-.6V10l2.3-.6.7-1.7-1-2L6.2 3l2.1 1.3 1.2-.5Z M15.8 12a3.8 3.8 0 1 1-7.6 0 3.8 3.8 0 1 1 7.6 0"
        }
        Icon::Pause => "M8 5v14 M16 5v14",
        Icon::Play => "M7 5Q7 3 9 4L20 11Q21.5 12 20 13L9 20Q7 21 7 19Z",
        Icon::Close => "M5 5l14 14 M19 5L5 19",
        Icon::Reveal => "M16.5 10a6.8 6.8 0 1 1-13.6 0 6.8 6.8 0 1 1 13.6 0 M15 15l6 6",
        Icon::Down => "M12 3v17 M5 13l7 7 7-7",
        Icon::Up => "M12 21V4 M5 11l7-7 7 7",
        Icon::Check => "M4 13l5 5L20 6",
        Icon::Alert => "M12 6v8 M12 18v.5 M22 12a10 10 0 1 1-20 0 10 10 0 1 1 20 0",
        Icon::Film => {
            "M3 6Q3 3 6 3H18Q21 3 21 6V18Q21 21 18 21H6Q3 21 3 18Z M7 3v18 M17 3v18 M3 9h4 M3 15h4 M17 9h4 M17 15h4 M7 12h10"
        }
        Icon::Music => {
            "M9 18V6L20 3V15 M9 10L20 7 M9 18a3 2.5 0 1 1-6 0 3 2.5 0 1 1 6 0 M20 15a3 2.5 0 1 1-6 0 3 2.5 0 1 1 6 0"
        }
        Icon::Archive => "M3 7l9-4 9 4v10l-9 4-9-4Z M3 7l9 4 9-4 M12 11v10 M8 5l9 4v4",
        Icon::Disk => {
            "M22 12a10 10 0 1 1-20 0 10 10 0 1 1 20 0 M15 12a3 3 0 1 1-6 0 3 3 0 1 1 6 0 M6 11Q7 7 11 6"
        }
        Icon::File => "M5 5Q5 3 7 3H13L19 9V19Q19 21 17 21H7Q5 21 5 19Z M13 3v6h6 M9 13h6 M9 17h4",
        Icon::Peers => {
            "M13 8a3.5 3.5 0 1 1-7 0 3.5 3.5 0 1 1 7 0 M2 20c0-8 15-8 15 0 M17 5a3 3 0 0 1 0 6 M18 14q4 1 4 5"
        }
        Icon::Refresh => "M20 6v5h-5 M20 11a8 8 0 1 0-2 7",
    };
    let width = match kind {
        Icon::Pause => 4.,
        Icon::Up | Icon::Down | Icon::Close | Icon::Check => 2.5,
        _ => 1.9,
    };
    let fill = if matches!(kind, Icon::Play) {
        "black"
    } else {
        "none"
    };
    let data = format!(
        r#"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"><path d="{path}" stroke="black" stroke-width="{width}" fill="{fill}" stroke-linecap="round" stroke-linejoin="round"/></svg>"#
    );
    svg()
        .data(data.as_bytes())
        .size(px(size))
        .flex_none()
        .text_color(color)
}
