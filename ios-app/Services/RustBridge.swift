import Foundation
import FramePulseFFI

struct LogLine: Identifiable, Equatable, Sendable {
    let id = UUID()
    let timestamp: Date
    let level: String
    let message: String
}

struct InstalledApp: Identifiable, Codable, Equatable, Sendable {
    let bundleId: String
    let name: String
    let version: String
    let isGame: Bool
    let isSystem: Bool

    var id: String { bundleId }

    enum CodingKeys: String, CodingKey {
        case bundleId = "bundle_id"
        case name
        case version
        case isGame = "is_game"
        case isSystem = "is_system"
    }
}

struct ProbeResult: Codable, Sendable {
    let ok: Bool
    let gateway: String?
    let port: UInt16?
    let serviceCount: Int
    let hasDvt: Bool
    let hasAppservice: Bool
    let hasInstallProxy: Bool
    let services: [String]
    let error: String?

    enum CodingKeys: String, CodingKey {
        case ok, gateway, port, services, error
        case serviceCount = "service_count"
        case hasDvt = "has_dvt"
        case hasAppservice = "has_appservice"
        case hasInstallProxy = "has_install_proxy"
    }
}

struct ListAppsResult: Codable, Sendable {
    let ok: Bool
    let channel: String?
    let apps: [InstalledApp]
    let error: String?
}

struct LaunchResult: Codable, Sendable {
    let ok: Bool
    let channel: String?
    let pid: UInt64?
    let error: String?
}

struct PairingHostResult: Codable, Sendable {
    let ok: Bool
    let deviceName: String?
    let model: String?
    let udid: String?
    let error: String?

    enum CodingKeys: String, CodingKey {
        case ok, model, udid, error
        case deviceName = "device_name"
    }
}

/// Thread-safe bridge to the `FramePulseFFI` Rust static library.
final class RustBridge: @unchecked Sendable {
    static let shared = RustBridge()

    var onLog: (@Sendable (String, String) -> Void)?
    fileprivate var onPairingReady: (@Sendable (UInt16, String, [String: String]) -> Void)?
    fileprivate var onPairingPin: (@Sendable (String) -> Void)?

    private var loggingInitialized = false
    private let lock = NSLock()

    private init() {}

    func ensureInitialized() {
        lock.lock()
        defer { lock.unlock() }
        guard !loggingInitialized else { return }
        loggingInitialized = true
        fp_init_logging(rustLogTrampoline)
    }

    func probeTunnel(pairingPath: String, gatewayCSV: String, port: UInt16) async -> ProbeResult {
        await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                let raw = pairingPath.withCString { pPtr in
                    gatewayCSV.withCString { gPtr in
                        fp_probe_tunnel(pPtr, gPtr, port)
                    }
                }
                let json = Self.consumeCString(raw)
                let decoded = (try? JSONDecoder().decode(ProbeResult.self, from: Data(json.utf8)))
                    ?? ProbeResult(ok: false, gateway: nil, port: nil, serviceCount: 0, hasDvt: false, hasAppservice: false, hasInstallProxy: false, services: [], error: "Invalid FFI response: \(json)")
                cont.resume(returning: decoded)
            }
        }
    }

    func listApps(pairingPath: String, gatewayCSV: String, port: UInt16) async -> ListAppsResult {
        await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                let raw = pairingPath.withCString { pPtr in
                    gatewayCSV.withCString { gPtr in
                        fp_list_apps(pPtr, gPtr, port)
                    }
                }
                let json = Self.consumeCString(raw)
                let decoded = (try? JSONDecoder().decode(ListAppsResult.self, from: Data(json.utf8)))
                    ?? ListAppsResult(ok: false, channel: nil, apps: [], error: "Invalid FFI response: \(json)")
                cont.resume(returning: decoded)
            }
        }
    }

    func launchWithHud(
        pairingPath: String,
        gatewayCSV: String,
        port: UInt16,
        bundleId: String,
        envVars: [String: String],
        killExisting: Bool
    ) async -> LaunchResult {
        let envData = (try? JSONSerialization.data(withJSONObject: envVars)) ?? Data("{}".utf8)
        let envJSON = String(decoding: envData, as: UTF8.self)

        return await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                let raw = pairingPath.withCString { pPtr in
                    gatewayCSV.withCString { gPtr in
                        bundleId.withCString { bPtr in
                            envJSON.withCString { ePtr in
                                fp_launch_with_hud(pPtr, gPtr, port, bPtr, ePtr, killExisting)
                            }
                        }
                    }
                }
                let json = Self.consumeCString(raw)
                let decoded = (try? JSONDecoder().decode(LaunchResult.self, from: Data(json.utf8)))
                    ?? LaunchResult(ok: false, channel: nil, pid: nil, error: "Invalid FFI response: \(json)")
                cont.resume(returning: decoded)
            }
        }
    }

    func startPairingHost(
        hostName: String,
        pairingOutPath: String,
        stateDir: String,
        timeoutSecs: UInt32 = 300,
        onReady: @escaping @Sendable (UInt16, String, [String: String]) -> Void,
        onPin: @escaping @Sendable (String) -> Void
    ) async -> PairingHostResult {
        self.onPairingReady = onReady
        self.onPairingPin = onPin

        return await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                let raw = hostName.withCString { hPtr in
                    pairingOutPath.withCString { outPtr in
                        stateDir.withCString { sPtr in
                            fp_start_pairing_host(
                                hPtr,
                                outPtr,
                                sPtr,
                                timeoutSecs,
                                rustPairingReadyTrampoline,
                                rustPairingPinTrampoline
                            )
                        }
                    }
                }
                let json = Self.consumeCString(raw)
                let decoded = (try? JSONDecoder().decode(PairingHostResult.self, from: Data(json.utf8)))
                    ?? PairingHostResult(ok: false, deviceName: nil, model: nil, udid: nil, error: "Invalid FFI response: \(json)")
                cont.resume(returning: decoded)
            }
        }
    }

    func cancelPairingHost() {
        fp_cancel_pairing_host()
    }

    private static func consumeCString(_ ptr: UnsafeMutablePointer<CChar>?) -> String {
        guard let ptr else { return "{}" }
        defer { fp_free_string(ptr) }
        return String(cString: ptr)
    }
}

private func rustLogTrampoline(_ levelPtr: UnsafePointer<CChar>?, _ msgPtr: UnsafePointer<CChar>?) {
    let level = levelPtr.map { String(cString: $0) } ?? "INFO"
    let msg = msgPtr.map { String(cString: $0) } ?? ""
    RustBridge.shared.onLog?(level, msg)
}

private func rustPairingReadyTrampoline(
    _ port: UInt16,
    _ serviceIdPtr: UnsafePointer<CChar>?,
    _ txtJsonPtr: UnsafePointer<CChar>?
) {
    let serviceId = serviceIdPtr.map { String(cString: $0) } ?? ""
    let txtJson = txtJsonPtr.map { String(cString: $0) } ?? "{}"
    let txtMap = (try? JSONDecoder().decode([String: String].self, from: Data(txtJson.utf8))) ?? [:]
    RustBridge.shared.onPairingReady?(port, serviceId, txtMap)
}

private func rustPairingPinTrampoline(_ pinPtr: UnsafePointer<CChar>?) {
    let pin = pinPtr.map { String(cString: $0) } ?? ""
    RustBridge.shared.onPairingPin?(pin)
}
