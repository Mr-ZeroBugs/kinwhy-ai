import SwiftUI

enum KinWhyTheme {
    // Light Liquid Glass & Warm Ceramic Palette
    static let background = Color(hex: 0xF3F6F5)
    static let foreground = Color(hex: 0x1A1F1D)
    static let primary = Color(hex: 0x1B804F)
    static let muted = Color(hex: 0xE5EBE8)
    static let mutedForeground = Color(hex: 0x6A7571)
    static let accent = Color(hex: 0x1B804F).opacity(0.09)
    static let border = Color(hex: 0x22302A).opacity(0.07)

    // Food-group semantic palette
    static let veg = Color(hex: 0x22A05A)
    static let carb = Color(hex: 0xE09A00)
    static let protein = Color(hex: 0xE5484D)
    static let fruit = Color(hex: 0x8E4EC6)
    static let good = Color(hex: 0x1B8652)
    static let ok = Color(hex: 0xD48806)
    static let low = Color(hex: 0xDE4B3D)
    static let destructive = Color(hex: 0xC62E26)

    static let ceramicSurface = Color.white.opacity(0.74)
    static let glassSurface = Color.white.opacity(0.52)

    static let specularStroke = LinearGradient(
        colors: [
            Color.white.opacity(0.95),
            Color.white.opacity(0.32),
            Color.white.opacity(0.75)
        ],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static func scoreColor(_ score: Int) -> Color {
        if score >= 70 { return good }
        if score >= 50 { return ok }
        return low
    }
}

extension Color {
    init(hex: UInt32, alpha: Double = 1.0) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: alpha)
    }
}

struct CeramicCardModifier: ViewModifier {
    var cornerRadius: CGFloat = 24
    var paddingAmount: CGFloat = 18

    func body(content: Content) -> some View {
        content
            .padding(paddingAmount)
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(.thinMaterial)
                    .overlay(
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .fill(KinWhyTheme.ceramicSurface)
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(KinWhyTheme.specularStroke, lineWidth: 1)
            )
            .shadow(color: Color(hex: 0x2C2218).opacity(0.05), radius: 14, x: 0, y: 6)
    }
}

struct GlassPanelModifier: ViewModifier {
    var cornerRadius: CGFloat = 28
    var paddingAmount: CGFloat = 20

    func body(content: Content) -> some View {
        content
            .padding(paddingAmount)
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(.ultraThinMaterial)
                    .overlay(
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .fill(KinWhyTheme.glassSurface)
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(KinWhyTheme.specularStroke, lineWidth: 1.2)
            )
            .shadow(color: Color(hex: 0x281E14).opacity(0.08), radius: 22, x: 0, y: 10)
    }
}

struct LiquidGlassDockModifier: ViewModifier {
    func body(content: Content) -> some View {
        // Fill AND stroke live in the background so the rim never draws on top of content (e.g. the camera button).
        content
            .background {
                Capsule(style: .continuous)
                    .fill(.ultraThinMaterial)
                    .overlay(Capsule(style: .continuous).fill(Color.white.opacity(0.56)))
                    .overlay(Capsule(style: .continuous).stroke(KinWhyTheme.specularStroke, lineWidth: 1.2))
                    .shadow(color: Color(hex: 0x201810).opacity(0.12), radius: 20, x: 0, y: 8)
            }
    }
}

struct PressableStyle: ButtonStyle {
    var scale: CGFloat = 0.96

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1.0)
            .opacity(configuration.isPressed ? 0.92 : 1.0)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

struct StaggeredAppear: ViewModifier {
    let index: Int
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown ? 0 : 18)
            .scaleEffect(shown ? 1 : 0.98)
            .onAppear {
                withAnimation(.spring(response: 0.55, dampingFraction: 0.85).delay(Double(index) * 0.06)) {
                    shown = true
                }
            }
    }
}

extension View {
    func ceramicCard(cornerRadius: CGFloat = 24, padding: CGFloat = 18) -> some View {
        modifier(CeramicCardModifier(cornerRadius: cornerRadius, paddingAmount: padding))
    }

    func glassPanel(cornerRadius: CGFloat = 28, padding: CGFloat = 20) -> some View {
        modifier(GlassPanelModifier(cornerRadius: cornerRadius, paddingAmount: padding))
    }

    func liquidGlassDock() -> some View {
        modifier(LiquidGlassDockModifier())
    }

    func staggeredAppear(_ index: Int) -> some View {
        modifier(StaggeredAppear(index: index))
    }
}

struct KinWhyBackdrop: View {
    @State private var drift = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            KinWhyTheme.background

            // Radial-gradient blobs (no blur filter) keep the animated backdrop cheap on the GPU.
            GeometryReader { geo in
                blob(KinWhyTheme.primary, size: 420, opacity: 0.20)
                    .offset(x: drift ? geo.size.width * 0.38 : geo.size.width * 0.1, y: drift ? -60 : 30)

                blob(Color(hex: 0x4FB3BF), size: 400, opacity: 0.17)
                    .offset(x: drift ? -70 : 10, y: drift ? geo.size.height * 0.64 : geo.size.height * 0.5)

                blob(Color(hex: 0x7C8CF0), size: 340, opacity: 0.11)
                    .offset(x: drift ? geo.size.width * 0.5 : geo.size.width * 0.28, y: drift ? geo.size.height * 0.3 : geo.size.height * 0.42)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 12).repeatForever(autoreverses: true)) {
                drift = true
            }
        }
    }

    private func blob(_ color: Color, size: CGFloat, opacity: Double) -> some View {
        Circle()
            .fill(
                RadialGradient(
                    colors: [color.opacity(opacity), color.opacity(0)],
                    center: .center,
                    startRadius: 0,
                    endRadius: size / 2
                )
            )
            .frame(width: size, height: size)
    }
}
