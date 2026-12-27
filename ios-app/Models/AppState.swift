import Foundation
import SwiftUI
import Observation

enum PairingStage: Equatable {
    case idle
    case advertising(port: UInt16)
    case waitingForPin(pin: String)
    case paired(deviceName: String)
    case failed(String)
}

@MainActor
@Observable
final class AppState {
    // MARK: - Persistent User Preferences
    var language: AppLanguage = .arabic {
        didSet { savePrefs() }
    }
    var hudSettings: HudSettings = HudSettings() {
        didSet { savePrefs() }
    }
    var gatewayIP: String = "10.7.0.1" {
        didSet { savePrefs() }
    }
    var rppairingPort: UInt16 = 49152
    var gamesOnlyFilter: Bool = true
    var favoriteBundleIds: Set<String> = [] {
        didSet { savePrefs() }
    }

    // MARK: - Live Runtime State
    var vpnStatus = LoopbackVPNStatus(
        isConnected: false,
        interfaceName: nil,
        localAddress: nil,
        recommendedGateway: "10.7.0.1",
        discoveredPairingPort: nil
    )
    var hasPairingFile: Bool = false
    var pairingStage: PairingStage = .idle
    var lastProbe: ProbeResult?
    var apps: [InstalledApp] = []
    var searchQuery: String = ""
    var isBusy: Bool = false
    var statusBanner: String?
    var statusIsError: Bool = false
    var logs: [LogLine] = []

    private let networkMonitor = NetworkMonitor()
    private let pairingController = PairingController()
    private let bridge = RustBridge.shared

    private let prefsKey = "FramePulse.Prefs.v1"

    init() {
        loadPrefs()
        bridge.onLog = { [weak self] level, msg in
            Task { @MainActor in
                self?.appendLog(level: level, message: msg)
            }
        }
        bridge.ensureInitialized()
        refreshEnvironmentStatus()
    }

    // MARK: - Storage Paths (Private Application Support directory, excluded from backup)
    var supportDir: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = base.appendingPathComponent("FramePulse", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    var pairingFileURL: URL {
        supportDir.appendingPathComponent("rp_pairing_file.plist")
    }

    // MARK: - Filtering & Sorting
    var filteredApps: [InstalledApp] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return apps.filter { app in
            if gamesOnlyFilter && !app.isGame && !favoriteBundleIds.contains(app.bundleId) {
                return false
            }
            if app.isSystem && gamesOnlyFilter {
                return false
            }
            guard !q.isEmpty else { return true }
            return app.name.lowercased().contains(q) || app.bundleId.lowercased().contains(q)
        }.sorted { a, b in
            let fa = favoriteBundleIds.contains(a.bundleId)
            let fb = favoriteBundleIds.contains(b.bundleId)
            if fa != fb { return fa }
            if a.isGame != b.isGame { return a.isGame }
            return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        }
    }

    // MARK: - Environment Checks
    func refreshEnvironmentStatus() {
        vpnStatus = networkMonitor.detectLoopbackVPN()
        hasPairingFile = FileManager.default.fileExists(atPath: pairingFileURL.path)

        // Guard against common mistake where user copies utun's own IP (10.7.1.1) instead of peer (10.7.0.1)
        if let local = vpnStatus.localAddress, gatewayIP == local || gatewayIP == "127.0.0.1" {
            gatewayIP = vpnStatus.recommendedGateway
        }

        networkMonitor.startBonjourPortDiscovery { [weak self] discoveredPort in
            Task { @MainActor in
                guard let self else { return }
                if discoveredPort != 0 && self.rppairingPort != discoveredPort {
                    self.rppairingPort = discoveredPort
                    self.vpnStatus.discoveredPairingPort = discoveredPort
                    self.appendLog(level: "INFO", message: "Discovered iOS _remotepairing._tcp port: \(discoveredPort)")
                }
            }
        }
    }

    // MARK: - On-Device iOS 27 Pairing
    func startOnDevicePairing() {
        guard !isBusy else { return }
        isBusy = true
        pairingStage = .advertising(port: 0)
        statusBanner = nil

        Task {
            await pairingController.requestNotificationAccess()
            pairingController.startBackgroundKeepAlive()

            let res = await bridge.startPairingHost(
                hostName: "FramePulse",
                pairingOutPath: pairingFileURL.path,
                stateDir: supportDir.path,
                timeoutSecs: 300,
                onReady: { [weak self] port, serviceId, txt in
                    guard let self else { return }
                    self.pairingController.publishBonjourHost(port: port, serviceId: serviceId, txtRecords: txt)
                    Task { @MainActor in
                        self.pairingStage = .advertising(port: port)
                    }
                },
                onPin: { [weak self] pin in
                    guard let self else { return }
                    Task { @MainActor in
                        self.pairingStage = .waitingForPin(pin: pin)
                        self.pairingController.postPinNotification(pin: pin, lang: self.language)
                    }
                }
            )

            pairingController.stopBonjourHost()
            pairingController.stopBackgroundKeepAlive()
            isBusy = false
            hasPairingFile = FileManager.default.fileExists(atPath: pairingFileURL.path)

            if res.ok {
                let name = res.deviceName ?? "iPhone 17 Pro"
                pairingStage = .paired(deviceName: name)
                pairingController.postPairedNotification(deviceName: name, lang: language)
                showBanner(
                    language == .arabic ? "تم ربط \(name) بنجاح! تقدر تشغّل ألعابك الآن." : "Paired with \(name)! Ready to launch games.",
                    isError: false
                )
            } else {
                let err = res.error ?? "Pairing failed"
                pairingStage = .failed(err)
                showBanner(err, isError: true)
            }
        }
    }

    func cancelPairing() {
        bridge.cancelPairingHost()
        pairingController.stopBonjourHost()
        pairingController.stopBackgroundKeepAlive()
        pairingStage = .idle
        isBusy = false
    }

    func importPairingFile(from url: URL) {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }

        do {
            let data = try Data(contentsOf: url)
            guard !data.isEmpty else {
                showBanner(language == .arabic ? "ملف الربط فارغ." : "Selected pairing file is empty.", isError: true)
                return
            }
            try data.write(to: pairingFileURL, options: [.atomic, .completeFileProtection])
            hasPairingFile = true
            pairingStage = .paired(deviceName: "Imported Record")
            appendLog(level: "INFO", message: "Imported pairing file (\(data.count) bytes) from \(url.lastPathComponent)")
            showBanner(language == .arabic ? "تم استيراد ملف الربط بنجاح." : "Pairing file imported successfully.", isError: false)
        } catch {
            showBanner("Import failed: \(error.localizedDescription)", isError: true)
        }
    }

    func forgetPairingFile() {
        try? FileManager.default.removeItem(at: pairingFileURL)
        hasPairingFile = false
        pairingStage = .idle
        lastProbe = nil
        showBanner(language == .arabic ? "تم مسح ملف الربط." : "Pairing record removed.", isError: false)
    }

    // MARK: - Tunnel Probe, App Listing, and Metal HUD Launch
    func probeConnection() {
        guard !isBusy else { return }
        refreshEnvironmentStatus()
        isBusy = true
        Task {
            let res = await bridge.probeTunnel(
                pairingPath: pairingFileURL.path,
                gatewayCSV: gatewayIP,
                port: rppairingPort
            )
            lastProbe = res
            isBusy = false
            if res.ok {
                showBanner(
                    language == .arabic
                        ? "النفق شغال! تم اكتشاف \(res.serviceCount) خدمة مطور (DVT: \(res.hasDvt ? "نعم" : "لا"))."
                        : "Tunnel healthy! Discovered \(res.serviceCount) developer services (DVT: \(res.hasDvt ? "yes" : "no")).",
                    isError: false
                )
            } else {
                showBanner(res.error ?? "Tunnel probe failed", isError: true)
            }
        }
    }

    func refreshInstalledApps() {
        guard !isBusy else { return }
        refreshEnvironmentStatus()
        isBusy = true
        Task {
            let res = await bridge.listApps(
                pairingPath: pairingFileURL.path,
                gatewayCSV: gatewayIP,
                port: rppairingPort
            )
            isBusy = false
            if res.ok {
                apps = res.apps
                let gameCount = res.apps.filter(\.isGame).count
                showBanner(
                    language == .arabic
                        ? "تم جلب \(res.apps.count) تطبيق (\(gameCount) لعبة) عبر \(res.channel ?? "dvt")."
                        : "Loaded \(res.apps.count) apps (\(gameCount) games) via \(res.channel ?? "dvt").",
                    isError: false
                )
            } else {
                showBanner(res.error ?? "Failed to list apps", isError: true)
            }
        }
    }

    func launchApp(_ app: InstalledApp) {
        guard !isBusy else { return }
        isBusy = true
        let env = hudSettings.environmentDictionary()

        Task {
            let res = await bridge.launchWithHud(
                pairingPath: pairingFileURL.path,
                gatewayCSV: gatewayIP,
                port: rppairingPort,
                bundleId: app.bundleId,
                envVars: env,
                killExisting: hudSettings.killExistingBeforeLaunch
            )
            isBusy = false
            if res.ok {
                let pidText = res.pid.map { "PID \($0)" } ?? ""
                showBanner(
                    language == .arabic
                        ? "تم تشغيل \(app.name) بعداد Metal FPS الحقيقي (\(pidText))!"
                        : "Launched \(app.name) with real Metal Performance HUD (\(pidText))!",
                    isError: false
                )
            } else {
                showBanner(res.error ?? "Failed to launch \(app.name)", isError: true)
            }
        }
    }

    func toggleFavorite(_ bundleId: String) {
        if favoriteBundleIds.contains(bundleId) {
            favoriteBundleIds.remove(bundleId)
        } else {
            favoriteBundleIds.insert(bundleId)
        }
    }

    func clearLogs() {
        logs.removeAll()
    }

    func appendLog(level: String, message: String) {
        logs.append(LogLine(timestamp: Date(), level: level, message: message))
        if logs.count > 400 {
            logs.removeFirst(logs.count - 400)
        }
    }

    private func showBanner(_ text: String, isError: Bool) {
        statusBanner = text
        statusIsError = isError
    }

    // MARK: - Persistence
    private struct StoredPrefs: Codable {
        var language: AppLanguage
        var hudSettings: HudSettings
        var gatewayIP: String
        var favorites: [String]
    }

    private func savePrefs() {
        let payload = StoredPrefs(
            language: language,
            hudSettings: hudSettings,
            gatewayIP: gatewayIP,
            favorites: Array(favoriteBundleIds)
        )
        if let data = try? JSONEncoder().encode(payload) {
            UserDefaults.standard.set(data, forKey: prefsKey)
        }
    }

    private func loadPrefs() {
        guard let data = UserDefaults.standard.data(forKey: prefsKey),
              let decoded = try? JSONDecoder().decode(StoredPrefs.self, from: data) else {
            return
        }
        language = decoded.language
        hudSettings = decoded.hudSettings
        gatewayIP = decoded.gatewayIP
        favoriteBundleIds = Set(decoded.favorites)
    }
}
