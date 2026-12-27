import Foundation

enum AppLanguage: String, CaseIterable, Identifiable, Codable {
    case arabic = "ar"
    case english = "en"

    var id: String { rawValue }
    var isRTL: Bool { self == .arabic }
    var displayName: String { self == .arabic ? "العربية" : "English" }
}

enum HudAlignment: String, CaseIterable, Identifiable, Codable {
    case topleft
    case topcenter
    case topright
    case centerleft
    case centered
    case centerright
    case bottomleft
    case bottomcenter
    case bottomright

    var id: String { rawValue }

    func label(lang: AppLanguage) -> String {
        switch (self, lang) {
        case (.topleft, .arabic): return "أعلى يسار"
        case (.topcenter, .arabic): return "أعلى وسط"
        case (.topright, .arabic): return "أعلى يمين"
        case (.centerleft, .arabic): return "وسط يسار"
        case (.centered, .arabic): return "المنتصف"
        case (.centerright, .arabic): return "وسط يمين"
        case (.bottomleft, .arabic): return "أسفل يسار"
        case (.bottomcenter, .arabic): return "أسفل وسط"
        case (.bottomright, .arabic): return "أسفل يمين"
        case (.topleft, .english): return "Top Left"
        case (.topcenter, .english): return "Top Center"
        case (.topright, .english): return "Top Right"
        case (.centerleft, .english): return "Center Left"
        case (.centered, .english): return "Centered"
        case (.centerright, .english): return "Center Right"
        case (.bottomleft, .english): return "Bottom Left"
        case (.bottomcenter, .english): return "Bottom Center"
        case (.bottomright, .english): return "Bottom Right"
        }
    }
}

enum HudMetricElement: String, CaseIterable, Identifiable, Codable {
    case fps
    case fpsgraph
    case frameinterval
    case frameintervalgraph
    case frameintervalhistogram
    case gputime
    case presentdelay
    case thermal
    case memory
    case device
    case layersize
    case layerscale
    case metalcpu
    case shaders
    case framenumber
    case disk
    case gputimeline
    case toplabeledcommandbuffers
    case toplabeledencoders

    var id: String { rawValue }

    func title(lang: AppLanguage) -> String {
        switch (self, lang) {
        case (.fps, .arabic): return "الفريمات (FPS)"
        case (.fpsgraph, .arabic): return "مخطط الفريمات"
        case (.frameinterval, .arabic): return "زمن الفريم (ms)"
        case (.frameintervalgraph, .arabic): return "مخطط الثبات"
        case (.frameintervalhistogram, .arabic): return "توزيع التقطيع"
        case (.gputime, .arabic): return "وقت المعالج الرسومي GPU"
        case (.presentdelay, .arabic): return "تأخير العرض"
        case (.thermal, .arabic): return "حرارة الجهاز"
        case (.memory, .arabic): return "استهلاك الرام"
        case (.device, .arabic): return "اسم الشريحة / API"
        case (.layersize, .arabic): return "دقة العرض"
        case (.layerscale, .arabic): return "مقياس الدقة"
        case (.metalcpu, .arabic): return "استهلاك Metal CPU"
        case (.shaders, .arabic): return "الشيدرز (Shaders)"
        case (.framenumber, .arabic): return "رقم الفريم"
        case (.disk, .arabic): return "قراءة التخزين"
        case (.gputimeline, .arabic): return "الخط الزمني للـ GPU"
        case (.toplabeledcommandbuffers, .arabic): return "أثقل Command Buffers"
        case (.toplabeledencoders, .arabic): return "أثقل Encoders"
        case (.fps, .english): return "Real FPS"
        case (.fpsgraph, .english): return "FPS Graph"
        case (.frameinterval, .english): return "Frame Time (ms)"
        case (.frameintervalgraph, .english): return "Frame Time Graph"
        case (.frameintervalhistogram, .english): return "Frame Histogram"
        case (.gputime, .english): return "GPU Time"
        case (.presentdelay, .english): return "Present Delay"
        case (.thermal, .english): return "Thermal State"
        case (.memory, .english): return "Memory"
        case (.device, .english): return "Chip & Metal API"
        case (.layersize, .english): return "Render Resolution"
        case (.layerscale, .english): return "Layer Scale"
        case (.metalcpu, .english): return "Metal CPU"
        case (.shaders, .english): return "Shaders"
        case (.framenumber, .english): return "Frame Counter"
        case (.disk, .english): return "Disk I/O"
        case (.gputimeline, .english): return "GPU Timeline"
        case (.toplabeledcommandbuffers, .english): return "Top Cmd Buffers"
        case (.toplabeledencoders, .english): return "Top Encoders"
        }
    }
}

enum HudPreset: String, CaseIterable, Identifiable, Codable {
    case gaming120Hz
    case proMotionBenchmark
    case gpuProfiler
    case custom

    var id: String { rawValue }

    func title(lang: AppLanguage) -> String {
        switch (self, lang) {
        case (.gaming120Hz, .arabic): return "لعب 120Hz خفيف"
        case (.proMotionBenchmark, .arabic): return "اختبار أداء ProMotion"
        case (.gpuProfiler, .arabic): return "تحليل GPU عميق"
        case (.custom, .arabic): return "مخصص"
        case (.gaming120Hz, .english): return "120Hz Minimal"
        case (.proMotionBenchmark, .english): return "ProMotion Benchmark"
        case (.gpuProfiler, .english): return "GPU Deep Profiler"
        case (.custom, .english): return "Custom"
        }
    }

    func subtitle(lang: AppLanguage) -> String {
        switch (self, lang) {
        case (.gaming120Hz, .arabic): return "FPS + زمن الفريم + GPU بدون إزعاج"
        case (.proMotionBenchmark, .arabic): return "مخططات الفريمات والحرارة والرام لـ A19 Pro"
        case (.gpuProfiler, .arabic): return "الدقة + Metal 4 + الشيدرز + GPU Timeline"
        case (.custom, .arabic): return "اختار المؤشرات اللي تحبها بنفسك"
        case (.gaming120Hz, .english): return "FPS, frame time & GPU time with minimal footprint"
        case (.proMotionBenchmark, .english): return "FPS/frame graphs, thermal throttling & memory"
        case (.gpuProfiler, .english): return "Resolution, Metal API, shaders & GPU timeline"
        case (.custom, .english): return "Pick exact metrics & placement"
        }
    }
}

struct HudSettings: Codable, Equatable {
    var enabled: Bool = true
    var preset: HudPreset = .gaming120Hz
    var alignment: HudAlignment = .topright
    var scale: Double = 0.22
    var opacity: Double = 0.90
    var useCustomCoordinates: Bool = false
    var positionX: Int = 40
    var positionY: Int = 80
    var elements: [HudMetricElement] = [.fps, .frameinterval, .gputime]
    var showMetricsRange: Bool = false
    var encoderTimingEnabled: Bool = false
    var insightsEnabled: Bool = false
    var killExistingBeforeLaunch: Bool = true

    mutating func apply(preset: HudPreset) {
        self.preset = preset
        switch preset {
        case .gaming120Hz:
            scale = 0.20
            opacity = 0.88
            alignment = .topright
            elements = [.fps, .frameinterval, .gputime]
            showMetricsRange = false
            encoderTimingEnabled = false
            insightsEnabled = false
        case .proMotionBenchmark:
            scale = 0.28
            opacity = 0.92
            alignment = .topleft
            elements = [.device, .layersize, .fps, .fpsgraph, .frameinterval, .frameintervalgraph, .gputime, .thermal, .memory]
            showMetricsRange = true
            encoderTimingEnabled = false
            insightsEnabled = false
        case .gpuProfiler:
            scale = 0.32
            opacity = 0.95
            alignment = .topleft
            elements = [.device, .layersize, .layerscale, .fps, .fpsgraph, .frameinterval, .gputime, .presentdelay, .metalcpu, .shaders, .thermal, .memory, .gputimeline]
            showMetricsRange = true
            encoderTimingEnabled = true
            insightsEnabled = true
        case .custom:
            break
        }
    }

    /// Generates the exact Apple `MTL_HUD_*` environment dictionary injected on app launch.
    func environmentDictionary() -> [String: String] {
        guard enabled else { return [:] }
        var env: [String: String] = ["MTL_HUD_ENABLED": "1"]

        let clampedOpacity = min(max(opacity, 0.1), 1.0)
        if abs(clampedOpacity - 1.0) > 0.005 {
            env["MTL_HUD_OPACITY"] = String(format: "%.2f", clampedOpacity)
        }

        let clampedScale = min(max(scale, 0.10), 1.0)
        if abs(clampedScale - 0.20) > 0.005 {
            env["MTL_HUD_SCALE"] = String(format: "%.2f", clampedScale)
        }

        if useCustomCoordinates {
            env["MTL_HUD_POSITION_X"] = "\(max(0, positionX))"
            env["MTL_HUD_POSITION_Y"] = "\(max(0, positionY))"
        } else if alignment != .topright {
            env["MTL_HUD_ALIGNMENT"] = alignment.rawValue
        }

        if !elements.isEmpty {
            env["MTL_HUD_ELEMENTS"] = elements.map(\.rawValue).joined(separator: ",")
        }

        let needsEncoder = encoderTimingEnabled || elements.contains(.gputimeline) || elements.contains(.toplabeledencoders)
        if needsEncoder {
            env["MTL_HUD_ENCODER_TIMING_ENABLED"] = "1"
        }
        if showMetricsRange {
            env["MTL_HUD_SHOW_METRICS_RANGE"] = "1"
        }
        if insightsEnabled {
            env["MTL_HUD_INSIGHTS_ENABLED"] = "1"
        }
        return env
    }
}
