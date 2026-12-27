//! On-device iOS 27 RemotePairing Pairable Host.
//!
//! Starting in iOS 27, an iPhone can pair directly with an on-device host
//! advertising `_remotepairing-pairable-host._tcp` via Bonjour. The user taps
//! "Pair with FramePulse" under Settings -> Privacy & Security -> Developer Mode
//! and enters the 6-digit PIN emitted by `PairableHost::accept`.

use std::collections::BTreeMap;
use std::ffi::CString;
use std::net::{Ipv4Addr, SocketAddr};
use std::os::raw::c_char;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, AtomicU16, Ordering};
use std::time::Duration;

use idevice::remote_pairing::{
    PairableHost, PairableHostInfo, PeerDevice, RpPairingFile, RpPairingSocket,
};
use serde::Serialize;
use tokio::net::{TcpListener, TcpStream};

use crate::logging;

const HOST_MODEL: &str = "Mac17,7";
const MAX_PAIRING_ATTEMPTS: u32 = 3;

static CANCEL_FLAG: AtomicBool = AtomicBool::new(false);
static ACTIVE_LISTENER_PORT: AtomicU16 = AtomicU16::new(0);

pub type ReadyCallback = extern "C" fn(u16, *const c_char, *const c_char);
pub type PinCallback = extern "C" fn(*const c_char);

#[derive(Debug, Serialize)]
pub struct PairingOutcome {
    pub ok: bool,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub device_name: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub model: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub udid: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub error: Option<String>,
}

/// Signal an active pairing host to stop waiting and wake up `accept()`.
pub fn cancel_active() {
    CANCEL_FLAG.store(true, Ordering::SeqCst);
    let port = ACTIVE_LISTENER_PORT.load(Ordering::SeqCst);
    if port != 0 {
        // Connect locally and drop immediately to unblock TcpListener::accept.
        let _ = std::net::TcpStream::connect_timeout(
            &SocketAddr::from((Ipv4Addr::LOCALHOST, port)),
            Duration::from_millis(250),
        );
    }
}

fn alt_irk_path(state_dir: &Path) -> PathBuf {
    state_dir.join("host_alt_irk.hex")
}

fn load_or_create_identity(
    host_name: &str,
    pairing_out_path: &Path,
    state_dir: &Path,
) -> (RpPairingFile, Option<[u8; 16]>) {
    let pairing_file = match std::fs::read(pairing_out_path)
        .ok()
        .and_then(|bytes| RpPairingFile::from_bytes(&bytes).ok())
    {
        Some(mut existing) => {
            existing.alt_irk = None;
            logging::info("Reusing existing host Ed25519 identity for re-pairing");
            existing
        }
        None => {
            let mut fresh = RpPairingFile::generate(host_name);
            fresh.identifier = uuid::Uuid::new_v4().to_string().to_uppercase();
            logging::info(format!(
                "Generated new host identity identifier={}",
                fresh.identifier
            ));
            fresh
        }
    };

    let saved_alt_irk = std::fs::read_to_string(alt_irk_path(state_dir))
        .ok()
        .and_then(|hex_str| hex::decode(hex_str.trim()).ok())
        .and_then(|bytes| <[u8; 16]>::try_from(bytes).ok());

    (pairing_file, saved_alt_irk)
}

fn write_restricted(path: &Path, bytes: &[u8]) -> std::io::Result<()> {
    if let Some(parent) = path.parent() {
        std::fs::create_dir_all(parent)?;
    }
    std::fs::write(path, bytes)?;
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        std::fs::set_permissions(path, std::fs::Permissions::from_mode(0o600))?;
    }
    Ok(())
}

pub async fn run_pairing_host(
    host_name: String,
    pairing_out_path: PathBuf,
    state_dir: PathBuf,
    timeout_secs: u32,
    on_ready: Option<ReadyCallback>,
    on_pin: Option<PinCallback>,
) -> PairingOutcome {
    CANCEL_FLAG.store(false, Ordering::SeqCst);

    let (mut pairing_file, saved_alt_irk) =
        load_or_create_identity(&host_name, &pairing_out_path, &state_dir);

    let mut host_info = PairableHostInfo::generate(host_name.clone(), HOST_MODEL);
    if let Some(irk) = saved_alt_irk {
        host_info.alt_irk = irk;
    }

    let listener = match TcpListener::bind((Ipv4Addr::UNSPECIFIED, 0)).await {
        Ok(l) => l,
        Err(e) => {
            let msg = format!("Failed to bind pairing listener: {e}");
            logging::error(&msg);
            return PairingOutcome {
                ok: false,
                device_name: None,
                model: None,
                udid: None,
                error: Some(msg),
            };
        }
    };

    let port = match listener.local_addr() {
        Ok(addr) => addr.port(),
        Err(e) => {
            return PairingOutcome {
                ok: false,
                device_name: None,
                model: None,
                udid: None,
                error: Some(format!("Failed to inspect listener port: {e}")),
            };
        }
    };
    ACTIVE_LISTENER_PORT.store(port, Ordering::SeqCst);

    let service_id = pairing_file.identifier.clone();
    let txt_pairs = host_info.mdns_txt_records(&service_id);
    let txt_map: BTreeMap<String, String> = txt_pairs.into_iter().collect();
    let txt_json = serde_json::to_string(&txt_map).unwrap_or_else(|_| "{}".to_string());

    logging::info(format!(
        "Pairing host listening on TCP :{port} (service_id={service_id}); ready for Bonjour _remotepairing-pairable-host._tcp"
    ));

    if let Some(cb) = on_ready {
        if let (Ok(c_id), Ok(c_txt)) = (CString::new(service_id.as_str()), CString::new(txt_json)) {
            cb(port, c_id.as_ptr(), c_txt.as_ptr());
        }
    }

    let deadline = tokio::time::Instant::now() + Duration::from_secs(timeout_secs.max(30) as u64);
    let mut attempt = 0u32;
    let mut final_peer: Option<PeerDevice> = None;
    let mut last_err = String::from("Pairing timed out waiting for iOS Settings");

    while attempt < MAX_PAIRING_ATTEMPTS {
        if CANCEL_FLAG.load(Ordering::SeqCst) {
            last_err = "Pairing cancelled by user".to_string();
            break;
        }

        let accepted = tokio::time::timeout_at(deadline, listener.accept()).await;
        let stream: TcpStream = match accepted {
            Ok(Ok((s, peer_addr))) => {
                if CANCEL_FLAG.load(Ordering::SeqCst) {
                    last_err = "Pairing cancelled by user".to_string();
                    break;
                }
                logging::info(format!(
                    "Inbound connection from iOS Settings ({peer_addr}), starting SRP handshake"
                ));
                s
            }
            Ok(Err(e)) => {
                last_err = format!("Accept failed: {e}");
                logging::error(&last_err);
                break;
            }
            Err(_) => {
                last_err = format!(
                    "Timed out after {timeout_secs}s waiting for Settings -> Developer Mode -> Pair with {host_name}"
                );
                logging::warn(&last_err);
                break;
            }
        };

        attempt += 1;
        let socket = RpPairingSocket::new_device(stream);
        let mut host = PairableHost::new(socket, host_info.clone());

        let pin_cb = on_pin;
        let result = tokio::time::timeout(
            Duration::from_secs(180),
            host.accept(&mut pairing_file, move |pin: String| async move {
                logging::info("iOS requested 6-digit pairing PIN");
                if let Some(cb) = pin_cb {
                    if let Ok(c_pin) = CString::new(pin.as_str()) {
                        cb(c_pin.as_ptr());
                    }
                }
            }),
        )
        .await;

        match result {
            Ok(Ok(peer)) => {
                logging::info(format!(
                    "Pairing succeeded with {} ({}) UDID={}",
                    peer.name, peer.model, peer.remotepairing_udid
                ));
                final_peer = Some(peer);
                break;
            }
            Ok(Err(e)) => {
                last_err = format!("Pairing attempt {attempt} failed: {e}");
                logging::warn(&last_err);
            }
            Err(_) => {
                last_err = "Timed out waiting for 6-digit PIN entry in Settings".to_string();
                logging::warn(&last_err);
            }
        }
    }

    ACTIVE_LISTENER_PORT.store(0, Ordering::SeqCst);

    let Some(peer) = final_peer else {
        return PairingOutcome {
            ok: false,
            device_name: None,
            model: None,
            udid: None,
            error: Some(last_err),
        };
    };

    let bytes = pairing_file.to_bytes();
    if bytes.is_empty() {
        return PairingOutcome {
            ok: false,
            device_name: None,
            model: None,
            udid: None,
            error: Some("Generated pairing file was empty".to_string()),
        };
    }

    if let Err(e) = write_restricted(&pairing_out_path, &bytes) {
        return PairingOutcome {
            ok: false,
            device_name: None,
            model: None,
            udid: None,
            error: Some(format!("Failed writing pairing plist: {e}")),
        };
    }
    let _ = write_restricted(
        &alt_irk_path(&state_dir),
        hex::encode(host_info.alt_irk).as_bytes(),
    );

    logging::info(format!(
        "Saved RPPairing record ({} bytes) to {}",
        bytes.len(),
        pairing_out_path.display()
    ));

    PairingOutcome {
        ok: true,
        device_name: Some(peer.name),
        model: Some(peer.model),
        udid: Some(peer.remotepairing_udid),
        error: None,
    }
}
