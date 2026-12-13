import SwiftUI
import UIKit

enum AppLanguage: String, CaseIterable, Identifiable {
    case th
    case en

    var id: String { rawValue }

    var shortLabel: String {
        switch self {
        case .th: return "ไทย"
        case .en: return "EN"
        }
    }

    var fullLabel: String {
        switch self {
        case .th: return "ไทย"
        case .en: return "English"
        }
    }
}

enum L10n {
    static var current: AppLanguage = .th

    static func t(_ th: String, _ en: String, lang: AppLanguage = current) -> String {
        lang == .en ? en : th
    }

    static func weekdays(_ lang: AppLanguage = current) -> [String] {
        lang == .en
            ? ["S", "M", "T", "W", "T", "F", "S"]
            : ["อา", "จ", "อ", "พ", "พฤ", "ศ", "ส"]
    }

    private static let shortWeekdaysEn = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]

    private static let shortMonthsTh = ["ม.ค.", "ก.พ.", "มี.ค.", "เม.ย.", "พ.ค.", "มิ.ย.", "ก.ค.", "ส.ค.", "ก.ย.", "ต.ค.", "พ.ย.", "ธ.ค."]
    private static let shortMonthsEn = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
    private static let fullMonthsTh = [
        "มกราคม", "กุมภาพันธ์", "มีนาคม", "เมษายน", "พฤษภาคม", "มิถุนายน",
        "กรกฎาคม", "สิงหาคม", "กันยายน", "ตุลาคม", "พฤศจิกายน", "ธันวาคม"
    ]
    private static let fullMonthsEn = [
        "January", "February", "March", "April", "May", "June",
        "July", "August", "September", "October", "November", "December"
    ]
    private static let fullWeekdaysTh = ["วันอาทิตย์", "วันจันทร์", "วันอังคาร", "วันพุธ", "วันพฤหัส", "วันศุกร์", "วันเสาร์"]

    static func shortDate(_ date: Date, lang: AppLanguage = current) -> String {
        let cal = Calendar(identifier: .gregorian)
        let comps = cal.dateComponents([.month, .day], from: date)
        let m = max(1, min(12, comps.month ?? 1)) - 1
        let d = comps.day ?? 1
        return lang == .en ? "\(shortMonthsEn[m]) \(d)" : "\(d) \(shortMonthsTh[m])"
    }

    static func fullDate(_ date: Date, lang: AppLanguage = current) -> String {
        let cal = Calendar(identifier: .gregorian)
        let comps = cal.dateComponents([.year, .month, .day, .weekday], from: date)
        let wdIdx = max(1, min(7, comps.weekday ?? 1)) - 1
        let mIdx = max(1, min(12, comps.month ?? 1)) - 1
        let d = comps.day ?? 1
        let y = comps.year ?? 2026
        if lang == .en {
            return "\(shortWeekdaysEn[wdIdx]), \(shortMonthsEn[mIdx]) \(d), \(y)"
        }
        return "\(fullWeekdaysTh[wdIdx]) \(d) \(shortMonthsTh[mIdx]) \(y + 543)"
    }

    static func monthYear(_ date: Date, lang: AppLanguage = current) -> String {
        let cal = Calendar(identifier: .gregorian)
        let comps = cal.dateComponents([.year, .month], from: date)
        let mIdx = max(1, min(12, comps.month ?? 1)) - 1
        let y = comps.year ?? 2026
        if lang == .en {
            return "\(fullMonthsEn[mIdx]) \(y)"
        }
        return "\(fullMonthsTh[mIdx]) \(y + 543)"
    }

    static func hm(_ date: Date) -> String {
        let cal = Calendar.current
        let comps = cal.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", comps.hour ?? 0, comps.minute ?? 0)
    }

    static func time(_ date: Date, lang: AppLanguage = current) -> String {
        let s = hm(date)
        return lang == .en ? s : "\(s) น."
    }
}

enum AppThemeMode: String, CaseIterable, Identifiable {
    case dark
    case light
    case system

    var id: String { rawValue }

    var labelTh: String { label(.th) }

    func label(_ lang: AppLanguage) -> String {
        if lang == .en {
            switch self {
            case .dark: return "Dark"
            case .light: return "Light"
            case .system: return "Auto"
            }
        }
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
    static let brand = Color.adaptive(light: 0x10B981, dark: 0x34D399)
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

    // Food-group semantic palette (Crisp Editorial Jewel)
    static let veg = Color.adaptive(light: 0x10B981, dark: 0x34D399)
    static let carb = Color.adaptive(light: 0xD97706, dark: 0xFBBF24)
    static let protein = Color.adaptive(light: 0xE11D48, dark: 0xFB7185)
    static let fruit = Color.adaptive(light: 0x7C3AED, dark: 0xA78BFA)
    static let vegIcon = "leaf"
    static let carbIcon = "wheat"
    static let proteinIcon = "drumstick"
    static let good = Color.adaptive(light: 0x10B981, dark: 0x34D399)
    static let ok = Color.adaptive(light: 0xD97706, dark: 0xFBBF24)
    static let low = Color.adaptive(light: 0xE11D48, dark: 0xFB7185)
    static let destructive = Color.adaptive(light: 0xDC2626, dark: 0xEF4444)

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

// MARK: - Design tokens

/// 4-pt spacing scale. Screen margins are always `screen` so every page shares one left edge.
enum KinWhySpacing {
    static let xs: CGFloat = 4
    static let sm: CGFloat = 8
    static let md: CGFloat = 12
    static let lg: CGFloat = 16
    static let xl: CGFloat = 24
    static let xxl: CGFloat = 32
    static let screen: CGFloat = 20
}

/// Three corner radii only: small controls, cards, hero surfaces.
enum KinWhyRadius {
    static let chip: CGFloat = 12
    static let card: CGFloat = 20
    static let hero: CGFloat = 24
}

/// Three spring presets so every transition in the app shares one rhythm.
enum KinWhyMotion {
    static let snappy = Animation.spring(response: 0.3, dampingFraction: 0.86)
    static let smooth = Animation.spring(response: 0.45, dampingFraction: 0.88)
    static let gentle = Animation.spring(response: 0.6, dampingFraction: 0.9)
    static let fade = Animation.easeInOut(duration: 0.2)
}

/// Central haptics so primary actions feel consistent (and can be tuned in one place).
@MainActor
enum KinWhyHaptics {
    static func tap() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    static func select() { UISelectionFeedbackGenerator().selectionChanged() }
    static func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    static func warning() { UINotificationFeedbackGenerator().notificationOccurred(.warning) }
}

// MARK: - Typography (Dynamic Type aware)

enum KWMono { case none, digit, full }

private extension DynamicTypeSize {
    var uiCategory: UIContentSizeCategory {
        switch self {
        case .xSmall: return .extraSmall
        case .small: return .small
        case .medium: return .medium
        case .large: return .large
        case .xLarge: return .extraLarge
        case .xxLarge: return .extraExtraLarge
        case .xxxLarge: return .extraExtraExtraLarge
        case .accessibility1: return .accessibilityMedium
        case .accessibility2: return .accessibilityLarge
        case .accessibility3: return .accessibilityExtraLarge
        case .accessibility4: return .accessibilityExtraExtraLarge
        case .accessibility5: return .accessibilityExtraExtraExtraLarge
        @unknown default: return .large
        }
    }
}

/// Base-size font that scales with the user's Dynamic Type setting, never drops below 11 pt for
/// text, and uses lighter weights for a calmer, more editorial feel.
struct KWFontModifier: ViewModifier {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let size: CGFloat
    let weight: Font.Weight
    let mono: KWMono
    let isText: Bool

    private var textStyle: UIFont.TextStyle {
        switch size {
        case ..<12.5: return .caption2
        case ..<14: return .footnote
        case ..<16: return .subheadline
        case ..<19: return .body
        case ..<23: return .title3
        case ..<28: return .title2
        default: return .title1
        }
    }

    private var softened: Font.Weight {
        guard size >= 13 else { return weight == .bold ? .semibold : weight }
        switch weight {
        case .bold, .heavy, .black: return .semibold
        case .semibold: return size >= 20 ? .semibold : .medium
        default: return weight
        }
    }

    func body(content: Content) -> some View {
        let base = isText ? max(size, 11) : size
        let traits = UITraitCollection(preferredContentSizeCategory: dynamicTypeSize.uiCategory)
        let scaled = UIFontMetrics(forTextStyle: textStyle).scaledValue(for: base, compatibleWith: traits)
        var font = Font.system(size: min(scaled, base * 1.45), weight: softened)
        switch mono {
        case .none: break
        case .digit: font = font.monospacedDigit()
        case .full: font = font.monospaced()
        }
        return content.font(font)
    }
}

extension View {
    func kwFont(_ size: CGFloat, weight: Font.Weight = .regular, mono: KWMono = .none, isText: Bool = true) -> some View {
        modifier(KWFontModifier(size: size, weight: weight, mono: mono, isText: isText))
    }
}

// MARK: - Surfaces

/// Hairline + very soft ambient shadow: depth without heavy chrome.
private struct KWSurface: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    let radius: CGFloat
    let fill: Color

    func body(content: Content) -> some View {
        content.background(
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(fill)
                .overlay(
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .strokeBorder(KinWhyTheme.border, lineWidth: 0.5)
                )
                .shadow(
                    color: Color.black.opacity(colorScheme == .dark ? 0 : 0.05),
                    radius: 18,
                    x: 0,
                    y: 6
                )
        )
    }
}

struct CeramicCardModifier: ViewModifier {
    var cornerRadius: CGFloat = KinWhyRadius.card
    var paddingAmount: CGFloat = 18

    func body(content: Content) -> some View {
        content
            .padding(paddingAmount)
            .modifier(KWSurface(radius: cornerRadius, fill: KinWhyTheme.ceramicSurface))
    }
}

struct GlassPanelModifier: ViewModifier {
    var cornerRadius: CGFloat = KinWhyRadius.hero
    var paddingAmount: CGFloat = 20

    func body(content: Content) -> some View {
        content
            .padding(paddingAmount)
            .modifier(KWSurface(radius: cornerRadius, fill: KinWhyTheme.glassSurface))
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
    var scale: CGFloat = 0.98

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? max(scale, 0.9) : 1.0)
            .animation(KinWhyMotion.snappy, value: configuration.isPressed)
    }
}

struct StaggeredAppear: ViewModifier {
    let index: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown || reduceMotion ? 0 : 12)
            .onAppear {
                if reduceMotion {
                    shown = true
                } else {
                    withAnimation(KinWhyMotion.gentle.delay(Double(min(index, 8)) * 0.05)) {
                        shown = true
                    }
                }
            }
    }
}

extension View {
    func ceramicCard(cornerRadius: CGFloat = KinWhyRadius.card, padding: CGFloat = 18) -> some View {
        modifier(CeramicCardModifier(cornerRadius: cornerRadius, paddingAmount: padding))
    }

    func glassPanel(cornerRadius: CGFloat = KinWhyRadius.hero, padding: CGFloat = 20) -> some View {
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
