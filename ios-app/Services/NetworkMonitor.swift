import Foundation
import Network
import Darwin

struct LoopbackVPNStatus: Equatable {
    var isConnected: Bool
    var interfaceName: String?
    var localAddress: String?
    var recommendedGateway: String
    var discoveredPairingPort: UInt16?
}

/// Inspects active iOS network interfaces (`utun*`) to detect LocalDevVPN or SideStore WireGuard
/// loopback tunnels and optionally discovers the device's `_remotepairing._tcp` port via Bonjour.
final class NetworkMonitor: @unchecked Sendable {
    private var browser: NWBrowser?

    func detectLoopbackVPN() -> LoopbackVPNStatus {
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else {
            return LoopbackVPNStatus(
                isConnected: false,
                interfaceName: nil,
                localAddress: nil,
                recommendedGateway: "10.7.0.1",
                discoveredPairingPort: nil
            )
        }
        defer { freeifaddrs(ifaddr) }

        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        var bestIface: String?
        var bestIP: String?

        while let current = ptr {
            let flags = Int32(current.pointee.ifa_flags)
            let isUp = (flags & IFF_UP) != 0 && (flags & IFF_RUNNING) != 0
            let name = String(cString: current.pointee.ifa_name)

            if isUp, name.hasPrefix("utun"), let addr = current.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) {
                var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                let res = getnameinfo(
                    addr,
                    socklen_t(addr.pointee.sa_len),
                    &hostname,
                    socklen_t(hostname.count),
                    nil,
                    0,
                    NI_NUMERICHOST
                )
                if res == 0 {
                    let ip = String(cString: hostname)
                    // LocalDevVPN (2026+) uses 10.7.1.1/32 or 10.7.0.0/24 locally and routes peer 10.7.0.1 back to the iPhone.
                    // SideStore WireGuard loopback uses 10.7.0.2 locally with gateway 10.7.0.1.
                    if ip.hasPrefix("10.7.") {
                        bestIface = name
                        bestIP = ip
                        break
                    } else if bestIface == nil && !ip.hasPrefix("127.") {
                        bestIface = name
                        bestIP = ip
                    }
                }
            }
            ptr = current.pointee.ifa_next
        }

        return LoopbackVPNStatus(
            isConnected: bestIface != nil,
            interfaceName: bestIface,
            localAddress: bestIP,
            recommendedGateway: "10.7.0.1",
            discoveredPairingPort: nil
        )
    }

    /// Triggers iOS Local Network permission prompt and listens for `_remotepairing._tcp`
    /// in case iOS 27 moved the RemotePairing listener off port 49152.
    func startBonjourPortDiscovery(onPortFound: @escaping @Sendable (UInt16) -> Void) {
        stopBonjourPortDiscovery()
        let descriptor = NWBrowser.Descriptor.bonjour(type: "_remotepairing._tcp", domain: "local.")
        let params = NWParameters()
        params.includePeerToPeer = true
        let browser = NWBrowser(for: descriptor, using: params)
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            for result in results {
                if case let .service(name, type, domain, _) = result.endpoint {
                    self?.resolveService(name: name, type: type, domain: domain, onPortFound: onPortFound)
                }
            }
        }
        browser.start(queue: .global(qos: .utility))
        self.browser = browser
    }

    func stopBonjourPortDiscovery() {
        browser?.cancel()
        browser = nil
    }

    private func resolveService(name: String, type: String, domain: String, onPortFound: @escaping @Sendable (UInt16) -> Void) {
        let conn = NWConnection(to: .service(name: name, type: type, domain: domain, interface: nil), using: .tcp)
        conn.stateUpdateHandler = { state in
            if case .ready = state {
                if let endpoint = conn.currentPath?.remoteEndpoint,
                   case let .hostPort(_, port) = endpoint {
                    onPortFound(port.rawValue)
                }
                conn.cancel()
            } else if case .failed = state {
                conn.cancel()
            }
        }
        conn.start(queue: .global(qos: .utility))
    }
}
