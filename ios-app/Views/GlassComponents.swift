import SwiftUI

/// Native iOS 26/27 Liquid Glass card modifier with clean material fallback.
struct GlassCardModifier: ViewModifier {
    var cornerRadius: CGFloat = 20

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content
                .padding(16)
                .glassEffect(.regular, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        } else {
            content
                .padding(16)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.75)
                )
        }
    }
}

extension View {
    func glassCard(cornerRadius: CGFloat = 20) -> some View {
        modifier(GlassCardModifier(cornerRadius: cornerRadius))
    }
}

/// Interactive visual preview of how Apple's Metal Performance HUD appears on an iPhone 17 Pro landscape game frame.
struct HudPreviewCanvas: View {
    let settings: HudSettings

    private var alignment: Alignment {
        switch settings.alignment {
        case .topleft: return .topLeading
        case .topcenter: return .top
        case .topright: return .topTrailing
        case .centerleft: return .leading
        case .centered: return .center
        case .centerright: return .trailing
        case .bottomleft: return .bottomLeading
        case .bottomcenter: return .bottom
        case .bottomright: return .bottomTrailing
        }
    }

    var body: some View {
        ZStack(alignment: alignment) {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Color(red: 0.08, green: 0.11, blue: 0.19), Color(red: 0.04, green: 0.06, blue: 0.11)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(Color.cyan.opacity(0.25), lineWidth: 1)
                )

            // Subtle Dynamic Island pill hint on left edge (landscape iPhone 17 Pro)
            Capsule()
                .fill(Color.black)
                .frame(width: 14, height: 52)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .padding(.leading, 8)

            if settings.enabled {
                VStack(alignment: .leading, spacing: 2) {
                    if settings.elements.contains(.device) {
                        Text("Apple A19 Pro · Metal 4")
                            .font(.system(size: 8.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.85))
                    }
                    HStack(spacing: 6) {
                        if settings.elements.contains(.fps) || settings.elements.isEmpty {
                            Text("119.8 fps")
                                .font(.system(size: 11, weight: .bold, design: .monospaced))
                                .foregroundStyle(.green)
                        }
                        if settings.elements.contains(.frameinterval) {
                            Text("8.34 ms")
                                .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                                .foregroundStyle(.white)
                        }
                    }
                    HStack(spacing: 6) {
                        if settings.elements.contains(.gputime) {
                            Text("GPU 3.12 ms")
                                .font(.system(size: 8.5, design: .monospaced))
                                .foregroundStyle(.cyan)
                        }
                        if settings.elements.contains(.thermal) {
                            Text("Nominal")
                                .font(.system(size: 8.5, design: .monospaced))
                                .foregroundStyle(.mint)
                        }
                        if settings.elements.contains(.memory) {
                            Text("2.4 GB")
                                .font(.system(size: 8.5, design: .monospaced))
                                .foregroundStyle(.orange)
                        }
                    }
                    if settings.elements.contains(.fpsgraph) || settings.elements.contains(.frameintervalgraph) {
                        HStack(alignment: .bottom, spacing: 1.5) {
                            ForEach(0..<18, id: \.self) { idx in
                                let h: CGFloat = idx % 7 == 0 ? 7 : 11
                                Capsule()
                                    .fill(idx % 7 == 0 ? Color.yellow : Color.green)
                                    .frame(width: 3, height: h)
                            }
                        }
                        .padding(.top, 2)
                    }
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(Color.black.opacity(0.78 * settings.opacity), in: RoundedRectangle(cornerRadius: 8))
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(Color.white.opacity(0.16), lineWidth: 0.5)
                )
                .scaleEffect(0.78 + settings.scale * 0.45)
                .padding(14)
            } else {
                Text("HUD Disabled")
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(height: 145)
        .environment(\.layoutDirection, .leftToRight)
    }
}
