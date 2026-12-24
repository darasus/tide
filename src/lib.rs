//! C ABI for the Swift client. The Swift owner holds the engine for the
//! lifetime of every outstanding operation, including its completion.
mod engine;

use engine::Engine;
use std::ffi::{CStr, CString, c_char, c_void};
use std::ptr::null_mut;

fn message(error: anyhow::Error) -> CString {
    CString::new(format!("{error:#}").replace('\0', "�")).unwrap()
}

/// # Safety
/// `config` is a NUL-terminated UTF-8 string and `error` is writable.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn tide_open(config: *const c_char, error: *mut *mut c_char) -> *mut Engine {
    let bytes = unsafe { CStr::from_ptr(config) }.to_bytes();
    match serde_json::from_slice(bytes)
        .map_err(Into::into)
        .and_then(|c| Engine::start(&c))
    {
        Ok(engine) => Box::into_raw(Box::new(engine)),
        Err(e) => {
            unsafe { *error = message(e).into_raw() };
            null_mut()
        }
    }
}

/// # Safety
/// Pass an engine from tide_open exactly once, after all commands complete.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn tide_close(engine: *mut Engine) {
    drop(unsafe { Box::from_raw(engine) });
}

/// # Safety
/// Pass an owned string returned by this library exactly once.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn tide_free(string: *mut c_char) {
    drop(unsafe { CString::from_raw(string) });
}

#[unsafe(no_mangle)]
pub extern "C" fn tide_limits(engine: &Engine, download: u32, upload: u32) {
    engine.set_limits(Some(download), Some(upload));
}

#[unsafe(no_mangle)]
pub extern "C" fn tide_snapshot(engine: &Engine) -> *mut c_char {
    serde_json::to_string(&engine.snapshot())
        .ok()
        .and_then(|s| CString::new(s).ok())
        .map_or(null_mut(), CString::into_raw)
}

/// # Safety
/// `json` is NUL-terminated UTF-8. The callback and context must remain
/// valid until completion and may be passed to another thread.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn tide_submit(
    engine: &Engine,
    json: *const c_char,
    context: *mut c_void,
    complete: extern "C" fn(*mut c_void, *const c_char),
) {
    let context = context as usize;
    let finish = move |result: anyhow::Result<()>| {
        let error = result.err().map(message);
        complete(
            context as *mut c_void,
            error.as_ref().map_or(std::ptr::null(), |s| s.as_ptr()),
        );
    };
    match serde_json::from_slice(unsafe { CStr::from_ptr(json) }.to_bytes()) {
        Ok(command) => engine.submit(command, finish),
        Err(e) => finish(Err(e.into())),
    }
}
