import SwiftUI
import UIKit

enum AppThemeMode: String, CaseIterable, Identifiable {
    case dark
    case light
    case system

    var id: String { rawValue }

    var labelTh: String {
        switch self {
        case .dark: return "มืด"
        case .light: return "สว่าง"
        case .system: return "ตามระบบ"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .dark: return .dark
        case .light: return .light
        case .system: return nil
        }
    }
}

enum KinWhyTheme {
    // Adaptive Light & OLED Dark Liquid Glass Palette
    // Flat, monochrome, photo-first (Instagram-like). Colour comes from food data + photos only.
    static let background = Color.adaptive(light: 0xFFFFFF, dark: 0x000000)
    static let foreground = Color.adaptive(light: 0x0A0A0A, dark: 0xFFFFFF)
    /// UI chrome accent = ink (black on light, white on dark). Green is reserved for `brand`/`veg`/`good`.
    static let primary = Color.adaptive(light: 0x0A0A0A, dark: 0xFFFFFF)
    static let brand = Color.adaptive(light: 0x16A34A, dark: 0x30D158)
    static let primaryButtonForeground = Color.adaptive(light: 0xFFFFFF, dark: 0x000000)
    static let muted = Color.adaptive(light: 0xF3F5F7, dark: 0x262626)
    static let mutedForeground = Color.adaptive(light: 0x737373, dark: 0xA8A8A8)
    static let accent = Color.adaptive(light: 0x000000, lightAlpha: 0.06, dark: 0xFFFFFF, darkAlpha: 0.12)
    static let border = Color.adaptive(light: 0x000000, lightAlpha: 0.08, dark: 0xFFFFFF, darkAlpha: 0.14)
    static let pillSurface = Color.adaptive(light: 0xF3F5F7, dark: 0x262626)
    static let selectedPillSurface = Color.adaptive(light: 0xE9ECEF, dark: 0x3A3A3C)
    static let surfaceTrack = Color.adaptive(light: 0x000000, lightAlpha: 0.07, dark: 0xFFFFFF, darkAlpha: 0.14)
    static let plateSurface = Color.adaptive(light: 0xF7F8FA, dark: 0x1C1C1E)
    static let storyGap = Color.adaptive(light: 0xFFFFFF, dark: 0x000000)

    // Food-group semantic palette
    static let veg = Color.adaptive(light: 0x16A34A, dark: 0x30D158)
    static let carb = Color.adaptive(light: 0xD97706, dark: 0xFF9F0A)
    static let protein = Color.adaptive(light: 0xE11D48, dark: 0xFF375F)
    static let fruit = Color.adaptive(light: 0x9333EA, dark: 0xBF5AF2)
    static let vegIcon = "leaf"
    static let carbIcon = "wheat"
    static let proteinIcon = "drumstick"
    static let good = Color.adaptive(light: 0x16A34A, dark: 0x30D158)
    static let ok = Color.adaptive(light: 0xD97706, dark: 0xFF9F0A)
    static let low = Color.adaptive(light: 0xDC2626, dark: 0xFF453A)
    static let destructive = Color.adaptive(light: 0xDC2626, dark: 0xFF453A)

    static let ceramicSurface = Color.adaptive(light: 0xF7F8FA, dark: 0x1A1A1A)
    static let glassSurface = Color.adaptive(light: 0xF7F8FA, dark: 0x1A1A1A)
    static let dockSurface = Color.adaptive(light: 0xFFFFFF, lightAlpha: 0.24, dark: 0x1C1C1E, darkAlpha: 0.28)

    static let specularStroke = LinearGradient(
        colors: [
            Color.white.opacity(0.45),
            Color.white.opacity(0.08),
            Color.white.opacity(0.24)
        ],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static func specularStroke(for scheme: ColorScheme) -> LinearGradient {
        LinearGradient(
            colors: scheme == .dark
                ? [Color.white.opacity(0.24), Color.white.opacity(0.04), Color.white.opacity(0.12)]
                : [Color.white.opacity(0.95), Color.white.opacity(0.35), Color.white.opacity(0.75)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    static func glassOuterRim(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.06)
    }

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

    static func adaptive(light: UInt32, lightAlpha: Double = 1.0, dark: UInt32, darkAlpha: Double = 1.0) -> Color {
        Color(uiColor: UIColor { traits in
            let isDark = traits.userInterfaceStyle == .dark
            let hex = isDark ? dark : light
            let alpha = isDark ? darkAlpha : lightAlpha
            return UIColor(
                red: CGFloat((hex >> 16) & 0xFF) / 255.0,
                green: CGFloat((hex >> 8) & 0xFF) / 255.0,
                blue: CGFloat(hex & 0xFF) / 255.0,
                alpha: alpha
            )
        })
    }
}

struct CeramicCardModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    var cornerRadius: CGFloat = 24
    var paddingAmount: CGFloat = 18

    func body(content: Content) -> some View {
        content
            .padding(paddingAmount)
            .background(
                RoundedRectangle(cornerRadius: min(cornerRadius, 22), style: .continuous)
                    .fill(KinWhyTheme.ceramicSurface)
            )
    }
}

struct GlassPanelModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    var cornerRadius: CGFloat = 28
    var paddingAmount: CGFloat = 20

    func body(content: Content) -> some View {
        content
            .padding(paddingAmount)
            .background(
                RoundedRectangle(cornerRadius: min(cornerRadius, 24), style: .continuous)
                    .fill(KinWhyTheme.glassSurface)
            )
    }
}

struct LiquidGlassDockModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        // Fill AND stroke live in the background so the rim never draws on top of content (e.g. the camera button).
        content
            .background {
                Capsule(style: .continuous)
                    .fill(.ultraThinMaterial)
                    .overlay(Capsule(style: .continuous).fill(KinWhyTheme.dockSurface))
                    .overlay(Capsule(style: .continuous).stroke(KinWhyTheme.border, lineWidth: 0.5))
                    .shadow(
                        color: Color.black.opacity(colorScheme == .dark ? 0.35 : 0.08),
                        radius: 16,
                        x: 0,
                        y: 6
                    )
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
    var body: some View {
        KinWhyTheme.background
            .ignoresSafeArea()
            .allowsHitTesting(false)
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
