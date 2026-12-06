import SwiftUI

enum KinWhyTheme {
    // Apple Fitness–inspired OLED Dark Liquid Glass Palette
    static let background = Color(hex: 0x000000)
    static let foreground = Color(hex: 0xFFFFFF)
    static let primary = Color(hex: 0x30D158)
    static let muted = Color(hex: 0x2C2C2E)
    static let mutedForeground = Color(hex: 0x8E8E93)
    static let accent = Color(hex: 0x30D158).opacity(0.16)
    static let border = Color.white.opacity(0.10)
    static let pillSurface = Color.white.opacity(0.10)
    static let surfaceTrack = Color.white.opacity(0.12)

    // Food-group semantic palette (vibrant Apple Fitness accents)
    static let veg = Color(hex: 0x30D158)
    static let carb = Color(hex: 0xFF9F0A)
    static let protein = Color(hex: 0xFF375F)
    static let fruit = Color(hex: 0xBF5AF2)
    static let vegIcon = "leaf"
    static let carbIcon = "wheat"
    static let proteinIcon = "drumstick"
    static let good = Color(hex: 0x30D158)
    static let ok = Color(hex: 0xFF9F0A)
    static let low = Color(hex: 0xFF453A)
    static let destructive = Color(hex: 0xFF453A)

    static let ceramicSurface = Color(hex: 0x161618).opacity(0.86)
    static let glassSurface = Color(hex: 0x1A1A1E).opacity(0.76)

    static let specularStroke = LinearGradient(
        colors: [
            Color.white.opacity(0.24),
            Color.white.opacity(0.04),
            Color.white.opacity(0.12)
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
            .shadow(color: Color.black.opacity(0.35), radius: 14, x: 0, y: 6)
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
            .shadow(color: Color.black.opacity(0.45), radius: 22, x: 0, y: 10)
    }
}

struct LiquidGlassDockModifier: ViewModifier {
    func body(content: Content) -> some View {
        // Fill AND stroke live in the background so the rim never draws on top of content (e.g. the camera button).
        content
            .background {
                Capsule(style: .continuous)
                    .fill(.ultraThinMaterial)
                    .overlay(Capsule(style: .continuous).fill(Color(hex: 0x18181C).opacity(0.58)))
                    .overlay(Capsule(style: .continuous).stroke(KinWhyTheme.specularStroke, lineWidth: 1.2))
                    .shadow(color: Color.black.opacity(0.45), radius: 20, x: 0, y: 8)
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
                blob(KinWhyTheme.primary, size: 460, opacity: 0.07)
                    .offset(x: drift ? geo.size.width * 0.34 : geo.size.width * 0.14, y: drift ? -90 : -10)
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

struct LucideIcon: View {
    let name: String
    var size: CGFloat = 18

    init(_ name: String, size: CGFloat = 18) {
        self.name = name
        self.size = size
    }

    var body: some View {
        Image("lucide-\(name)")
            .renderingMode(.template)
            .resizable()
            .scaledToFit()
            .frame(width: size, height: size)
    }
}
