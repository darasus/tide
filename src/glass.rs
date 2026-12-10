//! Native macOS Liquid Glass behind GPUI's (transparent) Metal view.
//!
//! GPUI places its `GPUIView` inside the window's content view. We insert an
//! `NSGlassEffectView` into that same content view, ordered below everything,
//! exactly like GPUI's own `Blurred` background does with `NSVisualEffectView`.

use gpui::{Window, WindowBackgroundAppearance};

#[cfg(target_os = "macos")]
pub fn apply(window: &mut Window) {
    use std::{ffi::c_void, ptr::NonNull};

    use objc2_app_kit::NSView;
    use raw_window_handle::{
        AppKitWindowHandle, HandleError, HasWindowHandle, RawWindowHandle, WindowHandle,
    };
    use window_vibrancy::{LiquidGlassOptions, NSGlassEffectViewStyle, apply_liquid_glass};

    struct Container(NonNull<c_void>);
    impl HasWindowHandle for Container {
        fn window_handle(&self) -> Result<WindowHandle<'_>, HandleError> {
            let raw = RawWindowHandle::AppKit(AppKitWindowHandle::new(self.0));
            Ok(unsafe { WindowHandle::borrow_raw(raw) })
        }
    }

    let content = (|| {
        let handle = window.window_handle().ok()?;
        let RawWindowHandle::AppKit(h) = handle.as_raw() else {
            return None;
        };
        let gpui_view: &NSView = unsafe { h.ns_view.cast().as_ref() };
        unsafe { gpui_view.superview() }
    })();

    let applied = content.is_some_and(|content| {
        let ptr = NonNull::from(&*content).cast::<c_void>();
        apply_liquid_glass(
            Container(ptr),
            LiquidGlassOptions::new(NSGlassEffectViewStyle::Regular),
        )
        .is_ok()
    });

    // Older macOS (pre-26) or anything unexpected: fall back to classic vibrancy.
    if !applied {
        window.set_background_appearance(WindowBackgroundAppearance::Blurred);
    }
}

#[cfg(not(target_os = "macos"))]
pub fn apply(window: &mut Window) {
    window.set_background_appearance(WindowBackgroundAppearance::Blurred);
}
