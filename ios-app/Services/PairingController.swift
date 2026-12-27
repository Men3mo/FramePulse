import Foundation
import AVFoundation
import UserNotifications
import UIKit

/// Coordinates iOS 27 on-device RPPairing:
/// 1. Keeps the app alive in background via silent audio playback while user is in Settings.
/// 2. Advertises `_remotepairing-pairable-host._tcp` via Bonjour (`NetService`).
/// 3. Surfaces the 6-digit PIN both in-app, via immediate Local Notification over Settings, and on the pasteboard.
final class PairingController: NSObject, NetServiceDelegate, @unchecked Sendable {
    private var netService: NetService?
    private var audioEngine: AVAudioEngine?
    private var playerNode: AVAudioPlayerNode?
    private var isAdvertising = false

    func requestNotificationAccess() async {
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
    }

    func startBackgroundKeepAlive() {
        stopBackgroundKeepAlive()
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)

            let engine = AVAudioEngine()
            let player = AVAudioPlayerNode()
            engine.attach(player)

            let format = AVAudioFormat(standardFormatWithSampleRate: 8000, channels: 1)!
            engine.connect(player, to: engine.mainMixerNode, format: format)
            engine.mainMixerNode.outputVolume = 0.0

            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 8000)!
            buffer.frameLength = 8000
            // Buffer is zero-initialized (pure digital silence) so it keeps the process awake with zero audible sound.
            try engine.start()
            player.scheduleBuffer(buffer, at: nil, options: .loops, completionHandler: nil)
            player.play()

            self.audioEngine = engine
            self.playerNode = player
        } catch {
            RustBridge.shared.onLog?("WARN", "Silent keep-alive audio unavailable: \(error.localizedDescription)")
        }
    }

    func stopBackgroundKeepAlive() {
        playerNode?.stop()
        audioEngine?.stop()
        playerNode = nil
        audioEngine = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    func publishBonjourHost(port: UInt16, serviceId: String, txtRecords: [String: String]) {
        DispatchQueue.main.async {
            self.stopBonjourHost()
            let service = NetService(
                domain: "local.",
                type: "_remotepairing-pairable-host._tcp.",
                name: serviceId,
                port: Int32(port)
            )
            var txtData: [String: Data] = [:]
            for (k, v) in txtRecords {
                txtData[k] = Data(v.utf8)
            }
            service.setTXTRecord(NetService.data(fromTXTRecord: txtData))
            service.delegate = self
            service.publish()
            self.netService = service
            self.isAdvertising = true
        }
    }

    func stopBonjourHost() {
        DispatchQueue.main.async {
            self.netService?.stop()
            self.netService?.delegate = nil
            self.netService = nil
            self.isAdvertising = false
        }
    }

    func postPinNotification(pin: String, lang: AppLanguage) {
        let spaced = pin.map(String.init).joined(separator: " ")
        Task { @MainActor in
            UIPasteboard.general.string = pin
        }

        let content = UNMutableNotificationContent()
        content.title = lang == .arabic ? "كود ربط FramePulse" : "FramePulse Pairing PIN"
        content.body = lang == .arabic
            ? "الكود: \(spaced) — تم نسخه، اكتبه في إعدادات Developer Mode"
            : "PIN: \(spaced) — Copied! Enter it in Settings → Developer Mode"
        content.sound = .default

        let req = UNNotificationRequest(identifier: "framepulse.pairing.pin", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req)
    }

    func postPairedNotification(deviceName: String, lang: AppLanguage) {
        let content = UNMutableNotificationContent()
        content.title = lang == .arabic ? "تم ربط الآيفون بنجاح" : "iPhone Paired Successfully"
        content.body = lang == .arabic
            ? "ارجع لتطبيق FramePulse لتشغيل ألعابك بالـ FPS الحقيقي (\(deviceName))"
            : "Return to FramePulse to launch games with real Metal FPS (\(deviceName))"
        content.sound = .default

        let req = UNNotificationRequest(identifier: "framepulse.pairing.done", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req)
    }

    func netServiceDidPublish(_ sender: NetService) {
        RustBridge.shared.onLog?("INFO", "Bonjour published \(sender.type) name=\(sender.name) port=\(sender.port)")
    }

    func netService(_ sender: NetService, didNotPublish errorDict: [String: NSNumber]) {
        RustBridge.shared.onLog?("ERROR", "Bonjour failed to publish: \(errorDict)")
    }
}
