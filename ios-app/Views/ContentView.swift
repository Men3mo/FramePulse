import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @Bindable var state: AppState
    @State private var selectedTab: Int = 0
    @State private var showImportPicker = false

    private var ar: Bool { state.language == .arabic }

    var body: some View {
        TabView(selection: $selectedTab) {
            gamesTab
                .tabItem {
                    Label(ar ? "الألعاب" : "Games", systemImage: "gamecontroller.fill")
                }
                .tag(0)

            hudTab
                .tabItem {
                    Label(ar ? "عداد FPS" : "Metal HUD", systemImage: "gauge.with.dots.needle.67percent")
                }
                .tag(1)

            setupTab
                .tabItem {
                    Label(ar ? "الربط" : "Setup", systemImage: "link.badge.plus")
                }
                .tag(2)

            logsTab
                .tabItem {
                    Label(ar ? "السجل" : "Logs", systemImage: "terminal.fill")
                }
                .tag(3)
        }
        .environment(\.layoutDirection, state.language.isRTL ? .rightToLeft : .leftToRight)
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in
            state.refreshEnvironmentStatus()
        }
        .fileImporter(
            isPresented: $showImportPicker,
            allowedContentTypes: [.propertyList, .data, .item],
            allowsMultipleSelection: false
        ) { result in
            if case let .success(urls) = result, let first = urls.first {
                state.importPairingFile(from: first)
            }
        }
    }

    // MARK: - Tab 1: Games & Apps Launcher
    private var gamesTab: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    statusStrip

                    if let banner = state.statusBanner {
                        bannerView(banner, isError: state.statusIsError)
                    }

                    // Search + Games-Only filter
                    VStack(spacing: 10) {
                        HStack(spacing: 10) {
                            Image(systemName: "magnifyingglass")
                                .foregroundStyle(.secondary)
                            TextField(
                                ar ? "ابحث باسم اللعبة أو الـ Bundle ID..." : "Search game name or bundle ID...",
                                text: $state.searchQuery
                            )
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                        }
                        .padding(12)
                        .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 14))

                        Toggle(isOn: $state.gamesOnlyFilter) {
                            Label(
                                ar ? "عرض الألعاب والمفضلة فقط" : "Games & Favorites only",
                                systemImage: "sparkles"
                            )
                            .font(.subheadline)
                        }
                        .tint(.cyan)
                    }
                    .glassCard()

                    if state.apps.isEmpty {
                        VStack(spacing: 12) {
                            Image(systemName: "gamecontroller")
                                .font(.system(size: 40))
                                .foregroundStyle(.cyan)
                            Text(ar ? "جاهز لجلب ألعابك المثبّتة" : "Ready to Load Installed Games")
                                .font(.headline)
                            Text(
                                ar
                                ? "اضغط تحديث لجلب الألعاب عبر نفق Developer Mode وتشغيلها بعداد Metal Performance HUD الحقيقي (حتى 120Hz)."
                                : "Tap Refresh to list installed games over the Developer Mode tunnel and launch them with Apple's real Metal Performance HUD."
                            )
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)

                            Button {
                                if !state.hasPairingFile || !state.vpnStatus.isConnected {
                                    selectedTab = 2
                                } else {
                                    state.refreshInstalledApps()
                                }
                            } label: {
                                Label(
                                    (!state.hasPairingFile || !state.vpnStatus.isConnected)
                                        ? (ar ? "أكمل خطوات الربط أولاً" : "Complete Setup First")
                                        : (ar ? "جلب قائمة الألعاب الآن" : "Fetch Installed Games"),
                                    systemImage: (!state.hasPairingFile || !state.vpnStatus.isConnected)
                                        ? "wrench.and.screwdriver.fill"
                                        : "arrow.clockwise"
                                )
                                .font(.headline)
                                .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(.cyan)
                            .disabled(state.isBusy)
                        }
                        .glassCard()
                    } else {
                        LazyVStack(spacing: 10) {
                            ForEach(state.filteredApps) { app in
                                appRow(app)
                            }
                        }
                    }
                }
                .padding()
            }
            .navigationTitle("FramePulse")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        state.language = (state.language == .arabic) ? .english : .arabic
                    } label: {
                        Text(state.language == .arabic ? "EN" : "عربي")
                            .font(.caption.bold())
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        state.refreshInstalledApps()
                    } label: {
                        if state.isBusy {
                            ProgressView()
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                    }
                    .disabled(state.isBusy || !state.hasPairingFile)
                }
            }
        }
    }

    private func appRow(_ app: InstalledApp) -> some View {
        HStack(spacing: 12) {
            Button {
                state.toggleFavorite(app.bundleId)
            } label: {
                Image(systemName: state.favoriteBundleIds.contains(app.bundleId) ? "star.fill" : "star")
                    .foregroundStyle(state.favoriteBundleIds.contains(app.bundleId) ? .yellow : .secondary)
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(app.name)
                        .font(.headline)
                        .lineLimit(1)
                    if app.isGame {
                        Text("GAME")
                            .font(.system(size: 9, weight: .bold, design: .rounded))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.cyan.opacity(0.22), in: Capsule())
                            .foregroundStyle(.cyan)
                    }
                }
                Text(app.bundleId)
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            Button {
                state.launchApp(app)
            } label: {
                Label(ar ? "تشغيل" : "Play", systemImage: "play.fill")
                    .font(.subheadline.bold())
            }
            .buttonStyle(.borderedProminent)
            .tint(.green)
            .disabled(state.isBusy)
        }
        .glassCard(cornerRadius: 16)
    }

    private var statusStrip: some View {
        HStack(spacing: 10) {
            statusPill(
                ok: state.vpnStatus.isConnected,
                title: ar ? "نفق VPN" : "Loopback VPN",
                detail: state.vpnStatus.interfaceName ?? (ar ? "غير متصل" : "Off")
            )
            statusPill(
                ok: state.hasPairingFile,
                title: ar ? "ربط iOS 27" : "iOS 27 Pair",
                detail: state.hasPairingFile ? (ar ? "جاهز" : "Paired") : (ar ? "مطلوب" : "Needed")
            )
            statusPill(
                ok: state.hudSettings.enabled,
                title: "Metal HUD",
                detail: state.hudSettings.preset.title(lang: state.language)
            )
        }
    }

    private func statusPill(ok: Bool, title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                Circle()
                    .fill(ok ? Color.green : Color.orange)
                    .frame(width: 8, height: 8)
                Text(title)
                    .font(.caption2.bold())
                    .foregroundStyle(.secondary)
            }
            Text(detail)
                .font(.caption.bold())
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Color.secondary.opacity(0.10), in: RoundedRectangle(cornerRadius: 14))
    }

    // MARK: - Tab 2: Metal Performance HUD Customizer
    private var hudTab: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    HudPreviewCanvas(settings: state.hudSettings)

                    VStack(alignment: .leading, spacing: 12) {
                        Toggle(isOn: $state.hudSettings.enabled) {
                            Label(
                                ar ? "تفعيل عداد Metal FPS الحقيقي" : "Enable Apple Metal Performance HUD",
                                systemImage: "bolt.horizontal.circle.fill"
                            )
                            .font(.headline)
                        }
                        .tint(.green)

                        Toggle(isOn: $state.hudSettings.killExistingBeforeLaunch) {
                            Text(ar ? "إعادة تشغيل اللعبة لو مفتوحة (لضمان ظهور العداد)" : "Restart game if already running")
                                .font(.subheadline)
                        }
                        .tint(.cyan)
                    }
                    .glassCard()

                    // Presets tuned for iPhone 17 Pro
                    VStack(alignment: .leading, spacing: 10) {
                        Text(ar ? "أوضاع جاهزة لـ iPhone 17 Pro (120Hz)" : "iPhone 17 Pro Presets")
                            .font(.headline)

                        ForEach(HudPreset.allCases) { preset in
                            Button {
                                state.hudSettings.apply(preset: preset)
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(preset.title(lang: state.language))
                                            .font(.subheadline.bold())
                                        Text(preset.subtitle(lang: state.language))
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if state.hudSettings.preset == preset {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundStyle(.cyan)
                                    }
                                }
                                .padding(10)
                                .background(
                                    state.hudSettings.preset == preset
                                        ? Color.cyan.opacity(0.16)
                                        : Color.secondary.opacity(0.08),
                                    in: RoundedRectangle(cornerRadius: 12)
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .glassCard()

                    // Position & Appearance
                    VStack(alignment: .leading, spacing: 12) {
                        Text(ar ? "المكان والحجم والشفافية" : "Placement, Scale & Opacity")
                            .font(.headline)

                        Picker(ar ? "المكان" : "Alignment", selection: $state.hudSettings.alignment) {
                            ForEach(HudAlignment.allCases) { align in
                                Text(align.label(lang: state.language)).tag(align)
                            }
                        }
                        .pickerStyle(.menu)

                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(ar ? "حجم العداد" : "HUD Scale")
                                Spacer()
                                Text(String(format: "%.0f%%", state.hudSettings.scale * 100))
                                    .font(.caption.monospaced())
                            }
                            Slider(value: $state.hudSettings.scale, in: 0.12...0.60, step: 0.02)
                                .tint(.cyan)
                        }

                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(ar ? "الشفافية" : "Opacity")
                                Spacer()
                                Text(String(format: "%.0f%%", state.hudSettings.opacity * 100))
                                    .font(.caption.monospaced())
                            }
                            Slider(value: $state.hudSettings.opacity, in: 0.25...1.0, step: 0.05)
                                .tint(.cyan)
                        }

                        Toggle(ar ? "إظهار أقل/أعلى قيمة لآخر 1200 فريم" : "Show Min/Max Range (1200 frames)", isOn: $state.hudSettings.showMetricsRange)
                        Toggle(ar ? "تحليل اختناقات الـ GPU (Insights)" : "Performance Insights", isOn: $state.hudSettings.insightsEnabled)
                        Toggle(ar ? "تتبع توقيت الـ Encoders (GPU Timeline)" : "Encoder GPU Timing", isOn: $state.hudSettings.encoderTimingEnabled)
                    }
                    .glassCard()

                    // 19 Metric Toggles
                    VStack(alignment: .leading, spacing: 10) {
                        Text(ar ? "المؤشرات المعروضة (MTL_HUD_ELEMENTS)" : "Displayed Metrics (MTL_HUD_ELEMENTS)")
                            .font(.headline)

                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 145), spacing: 8)], spacing: 8) {
                            ForEach(HudMetricElement.allCases) { metric in
                                let active = state.hudSettings.elements.contains(metric)
                                Button {
                                    state.hudSettings.preset = .custom
                                    if active {
                                        state.hudSettings.elements.removeAll { $0 == metric }
                                    } else {
                                        state.hudSettings.elements.append(metric)
                                    }
                                } label: {
                                    HStack(spacing: 6) {
                                        Image(systemName: active ? "checkmark.circle.fill" : "circle")
                                            .font(.caption)
                                        Text(metric.title(lang: state.language))
                                            .font(.caption.bold())
                                            .lineLimit(1)
                                        Spacer(minLength: 0)
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 8)
                                    .background(
                                        active ? Color.cyan.opacity(0.22) : Color.secondary.opacity(0.10),
                                        in: RoundedRectangle(cornerRadius: 10)
                                    )
                                    .foregroundStyle(active ? .primary : .secondary)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .glassCard()

                    // Exact Injected Environment Variables Preview
                    VStack(alignment: .leading, spacing: 8) {
                        Text(ar ? "المتغيرات اللي هتتحقن فعلياً وقت التشغيل" : "Injected Launch Environment")
                            .font(.subheadline.bold())
                        let env = state.hudSettings.environmentDictionary()
                        if env.isEmpty {
                            Text(ar ? "معطّل (لن يتم حقن أي متغيرات)" : "Disabled (no variables injected)")
                                .font(.caption.monospaced())
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(env.keys.sorted(), id: \.self) { key in
                                Text("\(key)=\(env[key] ?? "")")
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.cyan)
                                    .textSelection(.enabled)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .glassCard()
                }
                .padding()
            }
            .navigationTitle(ar ? "إعدادات العداد" : "Metal HUD")
        }
    }

    // MARK: - Tab 3: iOS 27 Developer Mode & Loopback Setup
    private var setupTab: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    if let banner = state.statusBanner {
                        bannerView(banner, isError: state.statusIsError)
                    }

                    // Step 1: Developer Mode
                    VStack(alignment: .leading, spacing: 8) {
                        Label(ar ? "١. تفعيل Developer Mode على iOS 27" : "1. Enable Developer Mode (iOS 27)", systemImage: "1.circle.fill")
                            .font(.headline)
                            .foregroundStyle(.cyan)
                        Text(
                            ar
                            ? "افتح الإعدادات ← الخصوصية والأمان ← نمط المطور (Developer Mode) وتأكد إنه شغال."
                            : "Open Settings → Privacy & Security → Developer Mode and make sure it is turned ON."
                        )
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .glassCard()

                    // Step 2: Loopback VPN
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Label(ar ? "٢. تفعيل نفق Loopback VPN" : "2. Connect Loopback VPN", systemImage: "2.circle.fill")
                                .font(.headline)
                                .foregroundStyle(.cyan)
                            Spacer()
                            Text(state.vpnStatus.isConnected ? (ar ? "متصل" : "Connected") : (ar ? "غير متصل" : "Disconnected"))
                                .font(.caption.bold())
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background((state.vpnStatus.isConnected ? Color.green : Color.orange).opacity(0.2), in: Capsule())
                                .foregroundStyle(state.vpnStatus.isConnected ? .green : .orange)
                        }

                        Text(
                            ar
                            ? "نزّل LocalDevVPN مجاناً من App Store وفعّله (أو نفق SideStore WireGuard). دوره يوجّه الاتصال محلياً على جهازك فقط إلى 10.7.0.1 بدون خروج أي بيانات للإنترنت."
                            : "Install LocalDevVPN (free on App Store) and tap Connect (or use SideStore's WireGuard loopback). Traffic stays 100% on your iPhone."
                        )
                        .font(.subheadline)
                        .foregroundStyle(.secondary)

                        if let iface = state.vpnStatus.interfaceName, let localIP = state.vpnStatus.localAddress {
                            Text("Detected \(iface) (\(localIP)) → peer \(state.gatewayIP):\(state.rppairingPort)")
                                .font(.caption.monospaced())
                                .foregroundStyle(.green)
                        }

                        HStack {
                            TextField("10.7.0.1", text: $state.gatewayIP)
                                .textFieldStyle(.roundedBorder)
                                .keyboardType(.numbersAndPunctuation)
                                .font(.subheadline.monospaced())
                            Button(ar ? "فحص" : "Refresh") {
                                state.refreshEnvironmentStatus()
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                    .glassCard()

                    // Step 3: On-Device iOS 27 Pairing (No Mac Required!)
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Label(ar ? "٣. الربط المباشر على iOS 27 (بدون ماك)" : "3. On-Device iOS 27 Pairing (No Mac)", systemImage: "3.circle.fill")
                                .font(.headline)
                                .foregroundStyle(.cyan)
                            Spacer()
                            if state.hasPairingFile {
                                Image(systemName: "checkmark.seal.fill")
                                    .foregroundStyle(.green)
                            }
                        }

                        Text(
                            ar
                            ? "اضغط (بدء الربط)، وبعدها افتح الإعدادات ← الخصوصية والأمان ← نمط المطور ← اضغط (Pair with FramePulse) واكتب الكود المكون من 6 أرقام اللي هيوصلك في إشعار."
                            : "Tap Start Pairing Host, then open Settings → Privacy & Security → Developer Mode → tap 'Pair with FramePulse' and enter the 6-digit PIN."
                        )
                        .font(.subheadline)
                        .foregroundStyle(.secondary)

                        pairingStageView

                        HStack(spacing: 10) {
                            if case .advertising = state.pairingStage {
                                Button(role: .destructive) {
                                    state.cancelPairing()
                                } label: {
                                    Text(ar ? "إلغاء الربط" : "Cancel Pairing")
                                        .frame(maxWidth: .infinity)
                                }
                                .buttonStyle(.bordered)
                            } else if case .waitingForPin = state.pairingStage {
                                Button(role: .destructive) {
                                    state.cancelPairing()
                                } label: {
                                    Text(ar ? "إلغاء" : "Cancel")
                                        .frame(maxWidth: .infinity)
                                }
                                .buttonStyle(.bordered)
                            } else {
                                Button {
                                    state.startOnDevicePairing()
                                } label: {
                                    Label(ar ? "بدء الربط المباشر" : "Start Pairing Host", systemImage: "wave.3.right")
                                        .frame(maxWidth: .infinity)
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(.cyan)
                                .disabled(state.isBusy)
                            }

                            Button {
                                showImportPicker = true
                            } label: {
                                Label(ar ? "استيراد ملف" : "Import File", systemImage: "doc.badge.plus")
                            }
                            .buttonStyle(.bordered)
                        }

                        if state.hasPairingFile {
                            Button(role: .destructive) {
                                state.forgetPairingFile()
                            } label: {
                                Label(ar ? "مسح ملف الربط المحفوظ" : "Forget Saved Pairing", systemImage: "trash")
                                    .font(.caption)
                            }
                        }
                    }
                    .glassCard()

                    // Step 4: Probe RSD Tunnel
                    VStack(alignment: .leading, spacing: 10) {
                        Label(ar ? "٤. اختبار النفق وخدمات DVT" : "4. Verify Tunnel & DVT Services", systemImage: "4.circle.fill")
                            .font(.headline)
                            .foregroundStyle(.cyan)

                        Button {
                            state.probeConnection()
                        } label: {
                            Label(ar ? "اختبار الاتصال الآن (Probe)" : "Probe Tunnel Now", systemImage: "stethoscope")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.indigo)
                        .disabled(state.isBusy || !state.hasPairingFile)

                        if let probe = state.lastProbe {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(probe.ok ? "RSD Services: \(probe.serviceCount)" : "Probe Failed")
                                    .font(.caption.bold())
                                    .foregroundStyle(probe.ok ? .green : .red)
                                if probe.ok {
                                    Text("DVT (dtservicehub): \(probe.hasDvt ? "OK" : "NO") · AppService: \(probe.hasAppservice ? "OK" : "NO")")
                                        .font(.caption2.monospaced())
                                        .foregroundStyle(.secondary)
                                } else if let err = probe.error {
                                    Text(err)
                                        .font(.caption2)
                                        .foregroundStyle(.red)
                                }
                            }
                        }
                    }
                    .glassCard()
                }
                .padding()
            }
            .navigationTitle(ar ? "إعداد الربط" : "Developer Setup")
        }
    }

    @ViewBuilder
    private var pairingStageView: some View {
        switch state.pairingStage {
        case .idle:
            EmptyView()
        case let .advertising(port):
            HStack(spacing: 10) {
                ProgressView()
                Text(
                    ar
                    ? "جاري البث على بورت \(port)... افتح الإعدادات ← Developer Mode ← Pair with FramePulse"
                    : "Advertising on port \(port)... Open Settings → Developer Mode → Pair with FramePulse"
                )
                .font(.caption)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.cyan.opacity(0.14), in: RoundedRectangle(cornerRadius: 12))
        case let .waitingForPin(pin):
            VStack(spacing: 6) {
                Text(ar ? "اكتب هذا الكود في الإعدادات (تم نسخه):" : "Enter this PIN in Settings (Copied):")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(pin.map(String.init).joined(separator: " "))
                    .font(.system(size: 32, weight: .heavy, design: .monospaced))
                    .foregroundStyle(.green)
                    .textSelection(.enabled)
            }
            .frame(maxWidth: .infinity)
            .padding(12)
            .background(Color.green.opacity(0.14), in: RoundedRectangle(cornerRadius: 14))
        case let .paired(deviceName):
            Label(
                ar ? "مربوط مع: \(deviceName)" : "Paired with: \(deviceName)",
                systemImage: "checkmark.circle.fill"
            )
            .font(.subheadline.bold())
            .foregroundStyle(.green)
        case let .failed(msg):
            Text(msg)
                .font(.caption)
                .foregroundStyle(.red)
        }
    }

    // MARK: - Tab 4: Live Tunnel Logs
    private var logsTab: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    ForEach(state.logs) { entry in
                        HStack(alignment: .top, spacing: 6) {
                            Text(entry.level)
                                .font(.system(size: 10, weight: .bold, design: .monospaced))
                                .foregroundStyle(entry.level == "ERROR" ? .red : (entry.level == "WARN" ? .orange : .cyan))
                            Text(entry.message)
                                .font(.system(size: 11, design: .monospaced))
                                .textSelection(.enabled)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding()
            }
            .environment(\.layoutDirection, .leftToRight)
            .navigationTitle(ar ? "سجل النفق" : "Tunnel Logs")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        let dump = state.logs.map { "[\($0.level)] \($0.message)" }.joined(separator: "\n")
                        UIPasteboard.general.string = dump
                    } label: {
                        Image(systemName: "doc.on.doc")
                    }
                }
                ToolbarItem(placement: .topBarLeading) {
                    Button(role: .destructive) {
                        state.clearLogs()
                    } label: {
                        Image(systemName: "trash")
                    }
                }
            }
        }
    }

    private func bannerView(_ text: String, isError: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundStyle(isError ? .red : .green)
            Text(text)
                .font(.caption.bold())
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .background((isError ? Color.red : Color.green).opacity(0.16), in: RoundedRectangle(cornerRadius: 14))
    }
}
