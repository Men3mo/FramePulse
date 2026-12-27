//! C FFI surface for FramePulseFFI.xcframework.
//!
//! All async network/crypto calls execute on a dedicated Tokio worker thread
//! with an 8 MiB stack so SwiftUI threads never suffer stack overflow on iOS.

pub mod hud_config;
mod launch;
mod logging;
mod pairing;
mod tunnel;

use std::collections::HashMap;
use std::ffi::{CStr, CString};
use std::os::raw::c_char;
use std::path::PathBuf;

use serde::Deserialize;

use crate::hud_config::HudConfig;
use crate::logging::LogCallback;
use crate::pairing::{PinCallback, ReadyCallback};

fn cstr_to_string(ptr: *const c_char) -> String {
    if ptr.is_null() {
        return String::new();
    }
    unsafe { CStr::from_ptr(ptr) }
        .to_string_lossy()
        .into_owned()
}

fn into_c_string(s: String) -> *mut c_char {
    CString::new(s)
        .unwrap_or_else(|_| CString::new("{\"ok\":false,\"error\":\"null byte in json\"}").unwrap())
        .into_raw()
}

fn run_on_large_stack<F, Fut, T>(make_fut: F) -> T
where
    F: FnOnce() -> Fut + Send + 'static,
    Fut: std::future::Future<Output = T>,
    T: Send + 'static,
{
    std::thread::Builder::new()
        .name("framepulse-tokio".to_string())
        .stack_size(8 * 1024 * 1024)
        .spawn(move || {
            let rt = tokio::runtime::Builder::new_multi_thread()
                .worker_threads(2)
                .enable_all()
                .build()
                .expect("failed to start Tokio runtime");
            rt.block_on(make_fut())
        })
        .expect("failed to spawn FramePulse worker thread")
        .join()
        .expect("FramePulse worker thread panicked")
}

#[no_mangle]
pub extern "C" fn fp_init_logging(cb: LogCallback) {
    logging::init(cb);
    logging::info("FramePulse Rust core initialized (idevice 0.1.68 / iOS 27)");
}

#[no_mangle]
pub unsafe extern "C" fn fp_free_string(ptr: *mut c_char) {
    if !ptr.is_null() {
        drop(CString::from_raw(ptr));
    }
}

#[no_mangle]
pub extern "C" fn fp_start_pairing_host(
    host_name: *const c_char,
    pairing_out_path: *const c_char,
    state_dir: *const c_char,
    timeout_secs: u32,
    on_ready: Option<ReadyCallback>,
    on_pin: Option<PinCallback>,
) -> *mut c_char {
    let host_name = {
        let s = cstr_to_string(host_name);
        if s.is_empty() {
            "FramePulse".to_string()
        } else {
            s
        }
    };
    let pairing_out = PathBuf::from(cstr_to_string(pairing_out_path));
    let state = PathBuf::from(cstr_to_string(state_dir));

    let outcome = run_on_large_stack(move || async move {
        pairing::run_pairing_host(host_name, pairing_out, state, timeout_secs, on_ready, on_pin)
            .await
    });

    into_c_string(serde_json::to_string(&outcome).unwrap_or_else(|e| {
        format!("{{\"ok\":false,\"error\":\"json encode failed: {e}\"}}")
    }))
}

#[no_mangle]
pub extern "C" fn fp_cancel_pairing_host() {
    pairing::cancel_active();
}

#[no_mangle]
pub extern "C" fn fp_probe_tunnel(
    pairing_path: *const c_char,
    gateway_csv: *const c_char,
    preferred_port: u16,
) -> *mut c_char {
    let pairing = PathBuf::from(cstr_to_string(pairing_path));
    let gateways = cstr_to_string(gateway_csv);

    let outcome = run_on_large_stack(move || async move {
        tunnel::probe_tunnel(&pairing, &gateways, preferred_port).await
    });

    into_c_string(serde_json::to_string(&outcome).unwrap_or_else(|e| {
        format!("{{\"ok\":false,\"error\":\"json encode failed: {e}\"}}")
    }))
}

#[no_mangle]
pub extern "C" fn fp_list_apps(
    pairing_path: *const c_char,
    gateway_csv: *const c_char,
    preferred_port: u16,
) -> *mut c_char {
    let pairing = PathBuf::from(cstr_to_string(pairing_path));
    let gateways = cstr_to_string(gateway_csv);

    let outcome = run_on_large_stack(move || async move {
        launch::list_installed_apps(&pairing, &gateways, preferred_port).await
    });

    into_c_string(serde_json::to_string(&outcome).unwrap_or_else(|e| {
        format!("{{\"ok\":false,\"error\":\"json encode failed: {e}\"}}")
    }))
}

#[no_mangle]
pub extern "C" fn fp_launch_with_hud(
    pairing_path: *const c_char,
    gateway_csv: *const c_char,
    preferred_port: u16,
    bundle_id: *const c_char,
    env_json: *const c_char,
    kill_existing: bool,
) -> *mut c_char {
    let pairing = PathBuf::from(cstr_to_string(pairing_path));
    let gateways = cstr_to_string(gateway_csv);
    let bid = cstr_to_string(bundle_id);
    let env_str = cstr_to_string(env_json);

    let env_map: HashMap<String, String> = serde_json::from_str(&env_str).unwrap_or_default();

    let outcome = run_on_large_stack(move || async move {
        launch::launch_game_with_hud(&pairing, &gateways, preferred_port, &bid, env_map, kill_existing)
            .await
    });

    into_c_string(serde_json::to_string(&outcome).unwrap_or_else(|e| {
        format!("{{\"ok\":false,\"error\":\"json encode failed: {e}\"}}")
    }))
}

#[derive(Deserialize)]
struct HudConfigWire {
    #[serde(default = "default_true")]
    enabled: bool,
    #[serde(default = "default_opacity")]
    opacity: f64,
    #[serde(default = "default_scale")]
    scale: f64,
    #[serde(default = "default_alignment")]
    alignment: String,
    position_x: Option<u32>,
    position_y: Option<u32>,
    #[serde(default)]
    elements: Vec<String>,
    #[serde(default)]
    encoder_timing: bool,
    #[serde(default = "default_timeline_frames")]
    gpu_timeline_frames: u32,
    #[serde(default = "default_swap_delta")]
    gpu_timeline_swap_delta: f64,
    #[serde(default)]
    show_zero_metrics: bool,
    #[serde(default)]
    show_metrics_range: bool,
    #[serde(default)]
    insights_enabled: bool,
    #[serde(default = "default_insight_timeout")]
    insight_timeout: f64,
    #[serde(default = "default_insight_interval")]
    insight_report_interval: f64,
    #[serde(default = "default_rusage")]
    rusage_update_interval: f64,
    #[serde(default = "default_metric_timeout")]
    metric_timeout: f64,
}

fn default_true() -> bool { true }
fn default_opacity() -> f64 { 0.92 }
fn default_scale() -> f64 { 0.25 }
fn default_alignment() -> String { "topright".to_string() }
fn default_timeline_frames() -> u32 { 6 }
fn default_swap_delta() -> f64 { 1.0 }
fn default_insight_timeout() -> f64 { 10.0 }
fn default_insight_interval() -> f64 { 5.0 }
fn default_rusage() -> f64 { 3.0 }
fn default_metric_timeout() -> f64 { 5.0 }

#[no_mangle]
pub extern "C" fn fp_build_hud_env(config_json: *const c_char) -> *mut c_char {
    let raw = cstr_to_string(config_json);
    let cfg = match serde_json::from_str::<HudConfigWire>(&raw) {
        Ok(w) => HudConfig {
            enabled: w.enabled,
            opacity: w.opacity,
            scale: w.scale,
            alignment: w.alignment,
            position_x: w.position_x,
            position_y: w.position_y,
            elements: w.elements,
            encoder_timing: w.encoder_timing,
            gpu_timeline_frames: w.gpu_timeline_frames,
            gpu_timeline_swap_delta: w.gpu_timeline_swap_delta,
            show_zero_metrics: w.show_zero_metrics,
            show_metrics_range: w.show_metrics_range,
            insights_enabled: w.insights_enabled,
            insight_timeout: w.insight_timeout,
            insight_report_interval: w.insight_report_interval,
            rusage_update_interval: w.rusage_update_interval,
            metric_timeout: w.metric_timeout,
        },
        Err(_) => HudConfig::default(),
    };

    let env = cfg.to_env_map();
    into_c_string(serde_json::to_string(&env).unwrap_or_else(|_| "{}".to_string()))
}
