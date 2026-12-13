import SwiftUI

struct PlateChartView: View {
    let ratio: PlateRatio
    var size: CGFloat = 68

    var body: some View {
        let total = max(1.0, ratio.veg + ratio.carb + ratio.protein)
        let vegFrac = ratio.veg / total
        let carbFrac = ratio.carb / total

        ZStack {
            Circle()
                .fill(KinWhyTheme.plateSurface)
                .overlay(Circle().stroke(KinWhyTheme.border, lineWidth: 1))
                .shadow(color: Color.black.opacity(0.14), radius: 6, x: 0, y: 3)

            Canvas { ctx, canvasSize in
                let center = CGPoint(x: canvasSize.width / 2, y: canvasSize.height / 2)
                let radius = min(canvasSize.width, canvasSize.height) / 2 - 4
                let segments: [(Double, Double, Color)] = [
                    (0, vegFrac, KinWhyTheme.veg),
                    (vegFrac, vegFrac + carbFrac, KinWhyTheme.carb),
                    (vegFrac + carbFrac, 1.0, KinWhyTheme.protein)
                ]

                for (startF, endF, color) in segments where endF > startF {
                    var path = Path()
                    path.move(to: center)
                    path.addArc(
                        center: center,
                        radius: radius,
                        startAngle: .degrees(-90 + startF * 360),
                        endAngle: .degrees(-90 + endF * 360),
                        clockwise: false
                    )
                    path.closeSubpath()
                    ctx.fill(path, with: .color(color.opacity(0.88)))
                }

                // Crisp divider lines between plate sections
                for boundary in [0.0, vegFrac, vegFrac + carbFrac] {
                    let rad = (-90 + boundary * 360) * .pi / 180
                    var line = Path()
                    line.move(to: center)
                    line.addLine(to: CGPoint(
                        x: center.x + cos(rad) * radius,
                        y: center.y + sin(rad) * radius
                    ))
                    ctx.stroke(line, with: .color(KinWhyTheme.plateSurface.opacity(0.95)), lineWidth: 1.8)
                }

                ctx.stroke(
                    Path { p in
                        p.addEllipse(in: CGRect(
                            x: center.x - radius,
                            y: center.y - radius,
                            width: radius * 2,
                            height: radius * 2
                        ))
                    },
                    with: .color(KinWhyTheme.border),
                    lineWidth: 2
                )
            }

            Circle()
                .fill(KinWhyTheme.plateSurface)
                .frame(width: size * 0.24, height: size * 0.24)
                .shadow(color: .black.opacity(0.12), radius: 2, x: 0, y: 1)
        }
        .frame(width: size, height: size)
    }
}

struct ScoreRingView: View {
    let score: Int
    var size: CGFloat = 56

    var body: some View {
        let progress = max(0.0, min(1.0, Double(score) / 100.0))
        let color = KinWhyTheme.scoreColor(score)
        let strokeW = max(4.5, size * 0.1)

        ZStack {
            Circle()
                .stroke(KinWhyTheme.surfaceTrack, lineWidth: strokeW)
            Circle()
                .trim(from: 0, to: progress)
                .stroke(color, style: StrokeStyle(lineWidth: strokeW, lineCap: .round))
                .rotationEffect(.degrees(-90))
            HStack(alignment: .firstTextBaseline, spacing: 1) {
                Text("\(score)")
                    .font(.system(size: size * 0.29, weight: .bold, design: .default))
                    .monospacedDigit()
                    .foregroundStyle(KinWhyTheme.foreground)
                Text("%")
                    .font(.system(size: size * 0.18, weight: .semibold, design: .default))
                    .foregroundStyle(KinWhyTheme.mutedForeground)
            }
        }
        .frame(width: size, height: size)
    }
}

struct ShareBarsView: View {
    let ratio: PlateRatio
    let target: PlateRatio
    var lang: AppLanguage = L10n.current

    var body: some View {
        VStack(spacing: 10) {
            ShareBarRow(label: L10n.t("ผัก", "Veg", lang: lang), icon: KinWhyTheme.vegIcon, actual: ratio.veg, target: target.veg, color: KinWhyTheme.veg)
            ShareBarRow(label: L10n.t("ข้าว-แป้ง", "Carbs", lang: lang), icon: KinWhyTheme.carbIcon, actual: ratio.carb, target: target.carb, color: KinWhyTheme.carb)
            ShareBarRow(label: L10n.t("โปรตีน", "Protein", lang: lang), icon: KinWhyTheme.proteinIcon, actual: ratio.protein, target: target.protein, color: KinWhyTheme.protein)
        }
    }
}

private struct ShareBarRow: View {
    let label: String
    let icon: String
    let actual: Double
    let target: Double
    let color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                HStack(spacing: 6) {
                    LucideIcon(icon, size: 12)
                        .foregroundStyle(color)
                    Text(label)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(KinWhyTheme.foreground)
                }
                Spacer()
                Text("\(Int(actual.rounded()))%")
                    .font(.caption.weight(.bold).monospacedDigit())
                    .foregroundStyle(KinWhyTheme.foreground)
            }
            GeometryReader { geo in
                let width = geo.size.width
                let fillW = width * min(1.0, max(0.0, actual / 100.0))
                let targetX = width * min(1.0, max(0.0, target / 100.0))

                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(KinWhyTheme.surfaceTrack)
                    Capsule()
                        .fill(color.opacity(0.9))
                        .frame(width: max(6, fillW))
                    Capsule()
                        .fill(KinWhyTheme.foreground.opacity(0.35))
                        .frame(width: 2, height: 10)
                        .offset(x: max(0, min(width - 2, targetX - 1)))
                }
            }
            .frame(height: 6)
        }
    }
}

struct ProfilePickerView: View {
    let selection: ProfileId
    let onSelect: (ProfileId) -> Void

    @Namespace private var pillNamespace

    var body: some View {
        HStack(spacing: 4) {
            ForEach(NutritionEngine.profileOrder) { pid in
                let prof = NutritionEngine.getProfile(pid)
                let active = pid == selection
                Button {
                    withAnimation(KinWhyMotion.snappy) {
                        onSelect(pid)
                    }
                } label: {
                    Text(prof.code)
                        .font(.caption.weight(.bold).monospacedDigit())
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background {
                            if active {
                                Capsule(style: .continuous)
                                    .fill(KinWhyTheme.selectedPillSurface)
                                    .matchedGeometryEffect(id: "activeProfilePill", in: pillNamespace)
                            }
                        }
                        .foregroundStyle(active ? KinWhyTheme.primary : KinWhyTheme.mutedForeground)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .background(Capsule(style: .continuous).fill(KinWhyTheme.pillSurface))
    }
}
