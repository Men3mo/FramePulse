//! Loopback VPN -> RPPairing -> TLS-PSK CDTunnel -> Userspace TCP -> RSD Handshake.
//!
//! Connects from inside the iOS app through a local loopback VPN (such as LocalDevVPN
//! or SideStore's WireGuard loopback on 10.7.0.1) to the device's own RemotePairing
//! listener, performs pair-verify, brings up the encrypted IPv6 CDTunnel in userspace,
//! and discovers all RSD developer services (`dtservicehub`, `appservice`, etc.).

use std::net::{IpAddr, SocketAddr};
use std::path::Path;
use std::time::Duration;

use idevice::remote_pairing::{
    connect_tls_psk_tunnel_native, RemotePairingClient, RpPairingFile, RpPairingSocket,
};
use idevice::rsd::RsdHandshake;
use idevice::tcp::adapter::Adapter;
use idevice::tcp::handle::AdapterHandle;
use idevice::tunnel::TunnelInfo;
use serde::Serialize;
use tokio::net::TcpStream;

use crate::hud_config::parse_candidate_gateways;
use crate::logging;

pub const DEFAULT_RPPAIRING_PORT: u16 = 49152;
const CONNECT_TIMEOUT: Duration = Duration::from_secs(4);
const HANDSHAKE_TIMEOUT: Duration = Duration::from_secs(12);

/// An active userspace CoreDevice/RSD tunnel session to the local iPhone.
pub struct ActiveTunnel {
    pub gateway: String,
    pub port: u16,
    pub adapter: AdapterHandle,
    pub rsd: RsdHandshake,
    pub tunnel_info: TunnelInfo,
}

#[derive(Debug, Serialize)]
pub struct ProbeOutcome {
    pub ok: bool,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub gateway: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub port: Option<u16>,
    pub service_count: usize,
    pub has_dvt: bool,
    pub has_appservice: bool,
    pub has_install_proxy: bool,
    pub services: Vec<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub error: Option<String>,
}

/// Establish an encrypted RPPairing + RSD tunnel using the saved pairing plist.
pub async fn open_tunnel(
    pairing_path: &Path,
    gateway_csv: &str,
    preferred_port: u16,
) -> Result<ActiveTunnel, String> {
    if !pairing_path.exists() {
        return Err(
            "Pairing file not found. Pair this iPhone in Developer Mode first or import a pairing plist."
                .to_string(),
        );
    }

    let mut pairing_file = RpPairingFile::read_from_file(pairing_path)
        .await
        .map_err(|e| format!("Failed to read RPPairing file: {e}"))?;

    let gateways = parse_candidate_gateways(gateway_csv);
    let port = if preferred_port == 0 {
        DEFAULT_RPPAIRING_PORT
    } else {
        preferred_port
    };

    let mut last_error = String::from("Could not reach device over loopback VPN");

    for gw in &gateways {
        let ip: IpAddr = match gw.parse() {
            Ok(ip) => ip,
            Err(_) => {
                logging::warn(format!("Skipping invalid gateway IP: {gw}"));
                continue;
            }
        };

        let addr = SocketAddr::new(ip, port);
        logging::info(format!("Dialing RPPairing service at {addr}..."));

        let stream = match tokio::time::timeout(CONNECT_TIMEOUT, TcpStream::connect(addr)).await {
            Ok(Ok(s)) => s,
            Ok(Err(e)) => {
                last_error = format!(
                    "Could not reach {addr} ({e}). Make sure LocalDevVPN is connected and Developer Mode is enabled."
                );
                logging::warn(&last_error);
                continue;
            }
            Err(_) => {
                last_error = format!(
                    "Timed out connecting to {addr}. Check that LocalDevVPN is active."
                );
                logging::warn(&last_error);
                continue;
            }
        };

        logging::info(format!("Connected to {addr}; running pair-verify..."));
        let mut rp_client =
            RemotePairingClient::new(RpPairingSocket::new(stream), "FramePulse");

        let verify_res = tokio::time::timeout(
            HANDSHAKE_TIMEOUT,
            rp_client.connect(&mut pairing_file, || async { String::new() }),
        )
        .await;

        match verify_res {
            Ok(Ok(())) => {
                logging::info("RPPairing pair-verify succeeded");
            }
            Ok(Err(e)) => {
                return Err(format!(
                    "Pair-verify rejected by device ({e}). Forget pairing record and pair again in Settings -> Developer Mode."
                ));
            }
            Err(_) => {
                last_error = "Timed out during RPPairing pair-verify handshake".to_string();
                logging::warn(&last_error);
                continue;
            }
        }

        logging::info("Requesting encrypted CDTunnel listener port...");
        let tunnel_port = match tokio::time::timeout(
            HANDSHAKE_TIMEOUT,
            rp_client.create_tcp_listener(),
        )
        .await
        {
            Ok(Ok(p)) => p,
            Ok(Err(e)) => {
                last_error = format!("create_tcp_listener failed ({e})");
                logging::warn(&last_error);
                continue;
            }
            Err(_) => {
                last_error = "Timed out requesting CDTunnel listener".to_string();
                logging::warn(&last_error);
                continue;
            }
        };

        let tunnel_addr = SocketAddr::new(ip, tunnel_port);
        logging::info(format!("Dialing TLS-PSK CDTunnel at {tunnel_addr}..."));
        let tunnel_stream = match tokio::time::timeout(CONNECT_TIMEOUT, TcpStream::connect(tunnel_addr)).await {
            Ok(Ok(s)) => s,
            Ok(Err(e)) => {
                last_error = format!(
                    "Failed connecting to CDTunnel port {tunnel_addr} ({e}). Reconnect LocalDevVPN and retry."
                );
                logging::warn(&last_error);
                continue;
            }
            Err(_) => {
                last_error = format!("Timed out connecting to CDTunnel port {tunnel_addr}");
                logging::warn(&last_error);
                continue;
            }
        };

        let cd_tunnel = match tokio::time::timeout(
            HANDSHAKE_TIMEOUT,
            connect_tls_psk_tunnel_native(tunnel_stream, rp_client.encryption_key()),
        )
        .await
        {
            Ok(Ok(t)) => t,
            Ok(Err(e)) => {
                last_error = format!(
                    "TLS-PSK CDTunnel handshake failed ({e}). Reconnect LocalDevVPN or re-pair."
                );
                logging::warn(&last_error);
                continue;
            }
            Err(_) => {
                last_error = "Timed out during TLS-PSK CDTunnel handshake".to_string();
                logging::warn(&last_error);
                continue;
            }
        };

        let client_ip: IpAddr = cd_tunnel
            .info
            .client_address
            .parse()
            .map_err(|e| format!("Invalid tunnel client IPv6 address: {e}"))?;
        let server_ip: IpAddr = cd_tunnel
            .info
            .server_address
            .parse()
            .map_err(|e| format!("Invalid tunnel server IPv6 address: {e}"))?;
        let mtu = cd_tunnel.info.mtu as usize;
        let rsd_port = cd_tunnel.info.server_rsd_port;
        let tunnel_info = cd_tunnel.info.clone();

        logging::info(format!(
            "CDTunnel up (server={} rsd_port={rsd_port} mtu={mtu}); starting userspace TCP stack...",
            tunnel_info.server_address
        ));

        let raw = cd_tunnel.into_inner();
        let mut raw_adapter = Adapter::new(Box::new(raw), client_ip, server_ip);
        raw_adapter.set_mss(mtu.min(8192).saturating_sub(60).max(536));
        let mut adapter = raw_adapter.to_async_handle();

        let rsd_stream = adapter
            .connect(rsd_port)
            .await
            .map_err(|e| format!("Failed connecting to RSD port {rsd_port}: {e}"))?;

        let rsd = tokio::time::timeout(HANDSHAKE_TIMEOUT, RsdHandshake::new(rsd_stream))
            .await
            .map_err(|_| "Timed out during RemoteXPC RSD handshake".to_string())?
            .map_err(|e| format!("RSD handshake failed: {e}"))?;

        logging::info(format!(
            "RSD ready: discovered {} developer services",
            rsd.services.len()
        ));

        return Ok(ActiveTunnel {
            gateway: gw.clone(),
            port,
            adapter,
            rsd,
            tunnel_info,
        });
    }

    Err(last_error)
}

/// Probe tunnel health and list advertised RSD developer services.
pub async fn probe_tunnel(
    pairing_path: &Path,
    gateway_csv: &str,
    preferred_port: u16,
) -> ProbeOutcome {
    match open_tunnel(pairing_path, gateway_csv, preferred_port).await {
        Ok(tunnel) => {
            let mut services: Vec<String> = tunnel.rsd.services.keys().cloned().collect();
            services.sort();
            let has_dvt = tunnel
                .rsd
                .services
                .contains_key("com.apple.instruments.dtservicehub");
            let has_appservice = tunnel
                .rsd
                .services
                .contains_key("com.apple.coredevice.appservice");
            let has_install_proxy = tunnel
                .rsd
                .services
                .contains_key("com.apple.mobile.installation_proxy.shim.remote");

            ProbeOutcome {
                ok: true,
                gateway: Some(tunnel.gateway),
                port: Some(tunnel.port),
                service_count: services.len(),
                has_dvt,
                has_appservice,
                has_install_proxy,
                services,
                error: None,
            }
        }
        Err(err) => ProbeOutcome {
            ok: false,
            gateway: None,
            port: None,
            service_count: 0,
            has_dvt: false,
            has_appservice: false,
            has_install_proxy: false,
            services: Vec::new(),
            error: Some(err),
        },
    }
}
