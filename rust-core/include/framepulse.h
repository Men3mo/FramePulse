#ifndef FRAMEPULSE_H
#define FRAMEPULSE_H

#include <stdint.h>
#include <stdbool.h>

#ifdef __cplusplus
extern "C" {
#endif

/// Log callback forwarded from Rust tracing / tunnel diagnostics to Swift.
typedef void (*fp_log_cb)(const char *level, const char *message);

/// Callback invoked when iOS 27 Settings initiates pairing and requests a 6-digit PIN.
typedef void (*fp_pin_cb)(const char *pin);

/// Callback invoked once the local TCP listener is bound and ready for Bonjour advertising.
/// `txt_json` is a JSON object mapping TXT record keys to values.
typedef void (*fp_ready_cb)(uint16_t port, const char *service_id, const char *txt_json);

/// Initialize global logging bridge (idempotent).
void fp_init_logging(fp_log_cb cb);

/// Free any heap-allocated UTF-8 string returned by `fp_*` functions.
void fp_free_string(char *ptr);

/// Start an iOS 27 on-device RPPairing pairable host.
/// Blocks the calling worker thread until pairing succeeds, fails, or is cancelled.
/// Writes the resulting pairing plist to `pairing_out_path` and persists host `alt_irk` in `state_dir`.
/// Returns JSON string: `{"ok":true,"device_name":"...","model":"...","udid":"..."}` or `{"ok":false,"error":"..."}`.
char *fp_start_pairing_host(
    const char *host_name,
    const char *pairing_out_path,
    const char *state_dir,
    uint32_t timeout_secs,
    fp_ready_cb on_ready,
    fp_pin_cb on_pin
);

/// Cancel an active pairing host listener so `fp_start_pairing_host` returns cleanly.
void fp_cancel_pairing_host(void);

/// Probe connectivity to the device via loopback VPN + RPPairing + RSD.
/// `gateway_csv`: comma-separated candidate gateway IPs (e.g., "10.7.0.1").
/// Returns JSON: `{"ok":true,"gateway":"...","port":49152,"service_count":65,"has_dvt":true,"has_appservice":true,"services":[...]}`
char *fp_probe_tunnel(
    const char *pairing_path,
    const char *gateway_csv,
    uint16_t preferred_port
);

/// List installed launchable apps/games on the device (DVT ApplicationListing -> CoreDevice AppService -> InstallationProxy).
/// Returns JSON: `{"ok":true,"channel":"dvt","apps":[{"bundle_id":"...","name":"...","version":"...","is_game":true,"is_system":false}]}`
char *fp_list_apps(
    const char *pairing_path,
    const char *gateway_csv,
    uint16_t preferred_port
);

/// Launch an App Store game/app with injected Apple Metal Performance HUD environment variables.
/// `env_json`: JSON object of `{"MTL_HUD_ENABLED":"1", ...}` strings.
/// `kill_existing`: if true, terminates any existing process before relaunching so Metal reads fresh env vars.
/// Returns JSON: `{"ok":true,"channel":"dvt","pid":12345}` or `{"ok":false,"error":"..."}`.
char *fp_launch_with_hud(
    const char *pairing_path,
    const char *gateway_csv,
    uint16_t preferred_port,
    const char *bundle_id,
    const char *env_json,
    bool kill_existing
);

/// Build and validate the exact Apple `MTL_HUD_*` environment dictionary from a HUD config JSON payload.
/// Returns JSON object of validated key/value pairs.
char *fp_build_hud_env(const char *config_json);

#ifdef __cplusplus
}
#endif

#endif /* FRAMEPULSE_H */
