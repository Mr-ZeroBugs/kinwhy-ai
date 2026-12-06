import SwiftUI

/// Apple Fitness–style concentric rings: veg (outer), carb (middle), protein (inner).
/// Each ring fills toward the active plate profile's target.
struct ActivityRingsView: View {
    let ratio: PlateRatio
    let target: PlateRatio
    var score: Int? = nil
    var size: CGFloat = 176

    @State private var appeared = false
    @State private var bump = false

    var body: some View {
        let line = size * 0.085
        let step = line + 6

        ZStack {
            ringLayer(progress: appeared ? progress(ratio.veg, target.veg) : 0, color: KinWhyTheme.veg, diameter: size, line: line)
            ringLayer(progress: appeared ? progress(ratio.carb, target.carb) : 0, color: KinWhyTheme.carb, diameter: size - step * 2, line: line)
            ringLayer(progress: appeared ? progress(ratio.protein, target.protein) : 0, color: KinWhyTheme.protein, diameter: size - step * 4, line: line)

            if let score {
                VStack(spacing: 0) {
                    Text("\(score)")
                        .font(.system(size: size * 0.24, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(KinWhyTheme.foreground)
                        .contentTransition(.numericText())
                }
            } else {
                Image(systemName: "fork.knife")
                    .font(.system(size: size * 0.16, weight: .semibold))
                    .foregroundStyle(KinWhyTheme.primary.opacity(0.75))
                    .symbolEffect(.pulse, options: .repeating)
            }
        }
        .frame(width: size, height: size)
        .scaleEffect(bump ? 1.06 : 1.0)
        .animation(.spring(response: 0.3, dampingFraction: 0.5), value: bump)
        .sensoryFeedback(.impact(flexibility: .soft), trigger: bump)
        .contentShape(Circle())
        .onTapGesture {
            bump = true
            Task {
                try? await Task.sleep(for: .milliseconds(140))
                bump = false
            }
        }
        .onAppear {
            withAnimation(.spring(response: 1.1, dampingFraction: 0.8).delay(0.25)) {
                appeared = true
            }
        }
    }

    private func progress(_ actual: Double, _ goal: Double) -> Double {
        guard goal > 0 else { return 0 }
        return min(1.0, max(0.0, actual / goal))
    }

    private func ringLayer(progress: Double, color: Color, diameter: CGFloat, line: CGFloat) -> some View {
        ZStack {
            Circle()
                .stroke(color.opacity(0.14), lineWidth: line)
            Circle()
                .trim(from: 0, to: max(0.001, progress))
                .stroke(
                    AngularGradient(
                        colors: [color.opacity(0.65), color],
                        center: .center,
                        startAngle: .degrees(0),
                        endAngle: .degrees(360 * max(0.05, progress))
                    ),
                    style: StrokeStyle(lineWidth: line, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
                .shadow(color: color.opacity(progress > 0 ? 0.35 : 0), radius: 4, x: 0, y: 2)
                .animation(.spring(response: 0.9, dampingFraction: 0.78), value: progress)
        }
        .frame(width: diameter, height: diameter)
    }
}

/// Last 7 days as mini score rings.
struct WeekStripView: View {
    @EnvironmentObject private var store: AppStore

    private struct Day: Identifiable {
        let id: Date
        let label: String
        let score: Int?
        let isToday: Bool
    }

    private static let weekdayTh = ["อา", "จ", "อ", "พ", "พฤ", "ศ", "ส"]

    private var days: [Day] {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        return (0..<7).reversed().compactMap { offset -> Day? in
            guard let day = cal.date(byAdding: .day, value: -offset, to: today) else { return nil }
            let meals = store.meals.filter {
                cal.isDate($0.createdAt, inSameDayAs: day) && $0.status == .done && $0.isFood && $0.hasRatio
            }
            let bal = NutritionEngine.dailyBalance(
                meals: meals.map { DailyMealInput(ratio: $0.ratio, weight: $0.mealWeight, mealType: $0.mealType) },
                profile: store.profileId
            )
            let wd = cal.component(.weekday, from: day) - 1
            return Day(id: day, label: Self.weekdayTh[wd], score: bal?.score, isToday: offset == 0)
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(days) { day in
                VStack(spacing: 7) {
                    ZStack {
                        if let score = day.score {
                            Circle()
                                .stroke(KinWhyTheme.scoreColor(score).opacity(0.18), lineWidth: 4)
                            Circle()
                                .trim(from: 0, to: max(0.05, Double(score) / 100.0))
                                .stroke(KinWhyTheme.scoreColor(score), style: StrokeStyle(lineWidth: 4, lineCap: .round))
                                .rotationEffect(.degrees(-90))
                            Image(systemName: "checkmark")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(KinWhyTheme.scoreColor(score))
                        } else {
                            Circle()
                                .stroke(
                                    KinWhyTheme.mutedForeground.opacity(0.25),
                                    style: StrokeStyle(lineWidth: 2, dash: [2, 4])
                                )
                        }
                    }
                    .frame(width: 32, height: 32)
                    .scaleEffect(day.isToday ? 1.08 : 1.0)

                    Text(day.label)
                        .font(.system(size: 11, weight: day.isToday ? .bold : .medium))
                        .foregroundStyle(day.isToday ? KinWhyTheme.primary : KinWhyTheme.mutedForeground)
                }
                .frame(maxWidth: .infinity)
            }
        }
    }
}
