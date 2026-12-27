//! Installed app discovery and Metal Performance HUD process launch.
//!
//! Uses a resilient multi-channel fallback strategy tuned for iOS 27:
//! - App listing:  DVT `ApplicationListingClient` -> CoreDevice `AppServiceClient` -> `InstallationProxy`
//!   (DVT is tried first because CoreDevice `listapps` can stall or require new keys on iOS 27.3/27.4.)
//! - App launch:   DVT `ProcessControlClient` -> CoreDevice `AppServiceClient`
//!   Both channels accept `environmentVariables` and inject `MTL_HUD_*` cleanly at process spawn.

use std::collections::HashMap;
use std::path::Path;
use std::time::Duration;

use idevice::dvt::application_listing::ApplicationListingClient;
use idevice::dvt::process_control::ProcessControlClient;
use idevice::dvt::remote_server::RemoteServerClient;
use idevice::services::core_device::AppServiceClient;
use idevice::services::installation_proxy::InstallationProxyClient;
use idevice::RsdService;
use plist::Dictionary;
use serde::Serialize;

use crate::hud_config::{is_launchable_app, is_likely_game};
use crate::logging;
use crate::tunnel::open_tunnel;

const OP_TIMEOUT: Duration = Duration::from_secs(12);

#[derive(Debug, Clone, Serialize)]
pub struct InstalledAppInfo {
    pub bundle_id: String,
    pub name: String,
    pub version: String,
    pub is_game: bool,
    pub is_system: bool,
}

#[derive(Debug, Serialize)]
pub struct ListAppsOutcome {
    pub ok: bool,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub channel: Option<String>,
    pub apps: Vec<InstalledAppInfo>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub error: Option<String>,
}

#[derive(Debug, Serialize)]
pub struct LaunchOutcome {
    pub ok: bool,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub channel: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub pid: Option<u64>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub error: Option<String>,
}

/// List launchable user/game apps installed on the iPhone.
pub async fn list_installed_apps(
    pairing_path: &Path,
    gateway_csv: &str,
    preferred_port: u16,
) -> ListAppsOutcome {
    let mut tunnel = match open_tunnel(pairing_path, gateway_csv, preferred_port).await {
        Ok(t) => t,
        Err(e) => {
            return ListAppsOutcome {
                ok: false,
                channel: None,
                apps: Vec::new(),
                error: Some(e),
            };
        }
    };

    // Channel 1 (Primary on iOS 27): DVT ApplicationListing over dtservicehub
    if tunnel
        .rsd
        .services
        .contains_key("com.apple.instruments.dtservicehub")
    {
        logging::info("Listing installed apps via DVT ApplicationListingClient...");
        match list_via_dvt(&mut tunnel.adapter, &mut tunnel.rsd).await {
            Ok(apps) if !apps.is_empty() => {
                logging::info(format!("DVT listed {} launchable apps", apps.len()));
                return ListAppsOutcome {
                    ok: true,
                    channel: Some("dvt".to_string()),
                    apps,
                    error: None,
                };
            }
            Ok(_) => logging::warn("DVT ApplicationListing returned empty list, falling back"),
            Err(e) => logging::warn(format!("DVT ApplicationListing failed ({e}), falling back")),
        }
    }

    // Channel 2: CoreDevice AppService
    if tunnel
        .rsd
        .services
        .contains_key("com.apple.coredevice.appservice")
    {
        logging::info("Listing installed apps via CoreDevice AppServiceClient...");
        match list_via_appservice(&mut tunnel.adapter, &mut tunnel.rsd).await {
            Ok(apps) if !apps.is_empty() => {
                logging::info(format!("CoreDevice listed {} launchable apps", apps.len()));
                return ListAppsOutcome {
                    ok: true,
                    channel: Some("coredevice".to_string()),
                    apps,
                    error: None,
                };
            }
            Ok(_) => logging::warn("CoreDevice AppService returned empty list, falling back"),
            Err(e) => logging::warn(format!("CoreDevice AppService failed ({e}), falling back")),
        }
    }

    // Channel 3: InstallationProxy shim over RSD
    if tunnel
        .rsd
        .services
        .contains_key("com.apple.mobile.installation_proxy.shim.remote")
    {
        logging::info("Listing installed apps via InstallationProxyClient...");
        match list_via_install_proxy(&mut tunnel.adapter, &mut tunnel.rsd).await {
            Ok(apps) => {
                logging::info(format!(
                    "InstallationProxy listed {} launchable apps",
                    apps.len()
                ));
                return ListAppsOutcome {
                    ok: true,
                    channel: Some("installation_proxy".to_string()),
                    apps,
                    error: None,
                };
            }
            Err(e) => {
                return ListAppsOutcome {
                    ok: false,
                    channel: None,
                    apps: Vec::new(),
                    error: Some(format!("All app-listing channels failed. Last error: {e}")),
                };
            }
        }
    }

    ListAppsOutcome {
        ok: false,
        channel: None,
        apps: Vec::new(),
        error: Some("No supported app-listing service found in RSD advertisement".to_string()),
    }
}

async fn list_via_dvt(
    adapter: &mut idevice::tcp::handle::AdapterHandle,
    rsd: &mut idevice::rsd::RsdHandshake,
) -> Result<Vec<InstalledAppInfo>, String> {
    let mut remote = tokio::time::timeout(OP_TIMEOUT, RemoteServerClient::connect_rsd(adapter, rsd))
        .await
        .map_err(|_| "DVT connect timeout".to_string())?
        .map_err(|e| e.to_string())?;

    remote
        .read_message(0)
        .await
        .ok(); // consume optional initial capability reply if queued

    let mut listing = tokio::time::timeout(OP_TIMEOUT, ApplicationListingClient::new(&mut remote))
        .await
        .map_err(|_| "DVT ApplicationListing channel timeout".to_string())?
        .map_err(|e| e.to_string())?;

    let raw_apps = tokio::time::timeout(OP_TIMEOUT, listing.installed_applications())
        .await
        .map_err(|_| "DVT installed_applications timeout".to_string())?
        .map_err(|e| e.to_string())?;

    let mut out = Vec::new();
    for entry in raw_apps {
        let Some(bundle_id) = entry
            .get("CFBundleIdentifier")
            .and_then(|v| v.as_string())
            .map(str::to_string)
        else {
            continue;
        };

        let bundle_path = entry.get("Path").and_then(|v| v.as_string());
        if !is_launchable_app(&bundle_id, bundle_path) {
            continue;
        }

        let name = entry
            .get("DisplayName")
            .or_else(|| entry.get("CFBundleDisplayName"))
            .or_else(|| entry.get("CFBundleName"))
            .and_then(|v| v.as_string())
            .unwrap_or(&bundle_id)
            .to_string();

        let version = entry
            .get("Version")
            .or_else(|| entry.get("CFBundleShortVersionString"))
            .and_then(|v| v.as_string())
            .unwrap_or("")
            .to_string();

        let app_type = entry
            .get("Type")
            .and_then(|v| v.as_string())
            .unwrap_or("User");
        let is_system = app_type.eq_ignore_ascii_case("System") || bundle_id.starts_with("com.apple.");

        out.push(InstalledAppInfo {
            is_game: is_likely_game(&bundle_id, &name),
            bundle_id,
            name,
            version,
            is_system,
        });
    }

    sort_apps(&mut out);
    Ok(out)
}

async fn list_via_appservice(
    adapter: &mut idevice::tcp::handle::AdapterHandle,
    rsd: &mut idevice::rsd::RsdHandshake,
) -> Result<Vec<InstalledAppInfo>, String> {
    let mut client = tokio::time::timeout(OP_TIMEOUT, AppServiceClient::connect_rsd(adapter, rsd))
        .await
        .map_err(|_| "AppService connect timeout".to_string())?
        .map_err(|e| e.to_string())?;

    let apps = tokio::time::timeout(OP_TIMEOUT, client.list_apps(true, true, false, false, false))
        .await
        .map_err(|_| "AppService list_apps timeout".to_string())?
        .map_err(|e| e.to_string())?;

    let mut out = Vec::new();
    for app in apps {
        if !is_launchable_app(&app.bundle_identifier, Some(&app.path)) {
            continue;
        }
        let is_system = app.bundle_identifier.starts_with("com.apple.");
        let is_game = is_likely_game(&app.bundle_identifier, &app.name);
        out.push(InstalledAppInfo {
            bundle_id: app.bundle_identifier,
            name: app.name,
            version: app.bundle_version.unwrap_or_default(),
            is_game,
            is_system,
        });
    }
    sort_apps(&mut out);
    Ok(out)
}

async fn list_via_install_proxy(
    adapter: &mut idevice::tcp::handle::AdapterHandle,
    rsd: &mut idevice::rsd::RsdHandshake,
) -> Result<Vec<InstalledAppInfo>, String> {
    let mut client =
        tokio::time::timeout(OP_TIMEOUT, InstallationProxyClient::connect_rsd(adapter, rsd))
            .await
            .map_err(|_| "InstallationProxy connect timeout".to_string())?
            .map_err(|e| e.to_string())?;

    let apps = tokio::time::timeout(OP_TIMEOUT, client.get_apps(Some("User"), None))
    .await
    .map_err(|_| "InstallationProxy get_apps timeout".to_string())?
    .map_err(|e| e.to_string())?;

    let mut out = Vec::new();
    for (bundle_id, val) in apps {
        let Some(dict) = val.as_dictionary() else {
            continue;
        };
        let path = dict.get("Path").and_then(|v| v.as_string());
        if !is_launchable_app(&bundle_id, path) {
            continue;
        }
        let name = dict
            .get("CFBundleDisplayName")
            .or_else(|| dict.get("CFBundleName"))
            .and_then(|v| v.as_string())
            .unwrap_or(&bundle_id)
            .to_string();
        let version = dict
            .get("CFBundleShortVersionString")
            .and_then(|v| v.as_string())
            .unwrap_or("")
            .to_string();
        out.push(InstalledAppInfo {
            is_game: is_likely_game(&bundle_id, &name),
            is_system: bundle_id.starts_with("com.apple."),
            bundle_id,
            name,
            version,
        });
    }
    sort_apps(&mut out);
    Ok(out)
}

fn sort_apps(apps: &mut [InstalledAppInfo]) {
    apps.sort_by(|a, b| {
        b.is_game
            .cmp(&a.is_game)
            .then_with(|| a.name.to_ascii_lowercase().cmp(&b.name.to_ascii_lowercase()))
    });
}

/// Launch target App Store game with injected `MTL_HUD_*` environment variables.
pub async fn launch_game_with_hud(
    pairing_path: &Path,
    gateway_csv: &str,
    preferred_port: u16,
    bundle_id: &str,
    env_vars: HashMap<String, String>,
    kill_existing: bool,
) -> LaunchOutcome {
    logging::info(format!(
        "Launching {bundle_id} with {} MTL_HUD env vars (kill_existing={kill_existing})",
        env_vars.len()
    ));

    let mut tunnel = match open_tunnel(pairing_path, gateway_csv, preferred_port).await {
        Ok(t) => t,
        Err(e) => {
            return LaunchOutcome {
                ok: false,
                channel: None,
                pid: None,
                error: Some(e),
            };
        }
    };

    let mut last_err = String::from("No supported process-launch channel available");

    // Primary channel: DVT ProcessControl (almost always advertised across iOS 26/27)
    if tunnel
        .rsd
        .services
        .contains_key("com.apple.instruments.dtservicehub")
    {
        logging::info("Attempting launch via DVT ProcessControlClient...");
        match launch_via_dvt(
            &mut tunnel.adapter,
            &mut tunnel.rsd,
            bundle_id,
            &env_vars,
            kill_existing,
        )
        .await
        {
            Ok(pid) => {
                logging::info(format!("DVT launched {bundle_id} successfully (PID={pid})"));
                return LaunchOutcome {
                    ok: true,
                    channel: Some("dvt".to_string()),
                    pid: Some(pid),
                    error: None,
                };
            }
            Err(e) => {
                last_err = format!("DVT ProcessControl launch failed: {e}");
                logging::warn(&last_err);
            }
        }
    }

    // Secondary channel: CoreDevice AppService
    if tunnel
        .rsd
        .services
        .contains_key("com.apple.coredevice.appservice")
    {
        logging::info("Attempting fallback launch via CoreDevice AppServiceClient...");
        match launch_via_appservice(
            &mut tunnel.adapter,
            &mut tunnel.rsd,
            bundle_id,
            &env_vars,
            kill_existing,
        )
        .await
        {
            Ok(pid) => {
                logging::info(format!(
                    "CoreDevice AppService launched {bundle_id} successfully (PID={pid})"
                ));
                return LaunchOutcome {
                    ok: true,
                    channel: Some("coredevice".to_string()),
                    pid: Some(pid),
                    error: None,
                };
            }
            Err(e) => {
                last_err = format!("{last_err}; CoreDevice AppService failed: {e}");
                logging::error(&last_err);
            }
        }
    }

    LaunchOutcome {
        ok: false,
        channel: None,
        pid: None,
        error: Some(last_err),
    }
}

async fn launch_via_dvt(
    adapter: &mut idevice::tcp::handle::AdapterHandle,
    rsd: &mut idevice::rsd::RsdHandshake,
    bundle_id: &str,
    env_vars: &HashMap<String, String>,
    kill_existing: bool,
) -> Result<u64, String> {
    let mut remote = tokio::time::timeout(OP_TIMEOUT, RemoteServerClient::connect_rsd(adapter, rsd))
        .await
        .map_err(|_| "DVT connect timeout".to_string())?
        .map_err(|e| e.to_string())?;

    let mut proc_ctrl = tokio::time::timeout(OP_TIMEOUT, ProcessControlClient::new(&mut remote))
        .await
        .map_err(|_| "DVT ProcessControl channel timeout".to_string())?
        .map_err(|e| e.to_string())?;

    let mut env_dict = Dictionary::new();
    for (k, v) in env_vars {
        env_dict.insert(k.clone(), plist::Value::String(v.clone()));
    }

    let pid = tokio::time::timeout(
        OP_TIMEOUT,
        proc_ctrl.launch_app(
            bundle_id,
            Some(env_dict),
            None,
            false, // start_suspended = false (let the game run immediately with HUD)
            kill_existing,
        ),
    )
    .await
    .map_err(|_| "DVT launch_app timeout".to_string())?
    .map_err(|e| e.to_string())?;

    Ok(pid)
}

async fn launch_via_appservice(
    adapter: &mut idevice::tcp::handle::AdapterHandle,
    rsd: &mut idevice::rsd::RsdHandshake,
    bundle_id: &str,
    env_vars: &HashMap<String, String>,
    kill_existing: bool,
) -> Result<u64, String> {
    let mut client = tokio::time::timeout(OP_TIMEOUT, AppServiceClient::connect_rsd(adapter, rsd))
        .await
        .map_err(|_| "CoreDevice AppService connect timeout".to_string())?
        .map_err(|e| e.to_string())?;

    let mut env_dict = Dictionary::new();
    for (k, v) in env_vars {
        env_dict.insert(k.clone(), plist::Value::String(v.clone()));
    }

    let res = tokio::time::timeout(
        OP_TIMEOUT,
        client.launch_application(
            bundle_id,
            &[],
            kill_existing,
            false,
            Some(env_dict),
            None,
            None,
        ),
    )
    .await
    .map_err(|_| "CoreDevice launch_application timeout".to_string())?
    .map_err(|e| e.to_string())?;

    Ok(res.pid as u64)
}
