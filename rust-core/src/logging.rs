//! Thread-safe logging bridge forwarding Rust diagnostic events to SwiftUI.

use std::ffi::CString;
use std::os::raw::c_char;
use std::sync::OnceLock;

pub type LogCallback = extern "C" fn(*const c_char, *const c_char);

static LOG_CB: OnceLock<LogCallback> = OnceLock::new();

pub fn init(cb: LogCallback) {
    let _ = LOG_CB.set(cb);
}

pub fn emit(level: &str, msg: impl AsRef<str>) {
    if let Some(cb) = LOG_CB.get() {
        if let (Ok(c_level), Ok(c_msg)) = (CString::new(level), CString::new(msg.as_ref())) {
            cb(c_level.as_ptr(), c_msg.as_ptr());
        }
    }
}

pub fn info(msg: impl AsRef<str>) {
    emit("INFO", msg);
}

pub fn warn(msg: impl AsRef<str>) {
    emit("WARN", msg);
}

pub fn error(msg: impl AsRef<str>) {
    emit("ERROR", msg);
}
