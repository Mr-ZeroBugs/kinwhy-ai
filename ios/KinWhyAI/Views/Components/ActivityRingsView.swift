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
                HStack(alignment: .firstTextBaseline, spacing: 1) {
                    Text("\(score)")
                        .font(.system(size: size * 0.23, weight: .bold, design: .default))
                        .monospacedDigit()
                        .foregroundStyle(KinWhyTheme.foreground)
                        .contentTransition(.numericText())
                    Text("%")
                        .font(.system(size: size * 0.11, weight: .semibold, design: .default))
                        .foregroundStyle(KinWhyTheme.mutedForeground)
                }
            } else {
                LucideIcon("utensils", size: size * 0.16)
                    .foregroundStyle(KinWhyTheme.primary.opacity(0.8))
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

/// Last 7 days as mini score rings, optionally interactive for filtering by day.
struct WeekStripView: View {
    @EnvironmentObject private var store: AppStore
    var selectedDay: Date? = nil
    var precomputedDayScores: [Date: Int]? = nil
    var onSelectDay: ((Date) -> Void)? = nil

    private struct Day: Identifiable {
        let id: Date
        let label: String
        let dayNumber: Int
        let score: Int?
        let isToday: Bool
    }

    private var days: [Day] {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let weekdays = L10n.weekdays(store.language)
        return (0..<7).reversed().compactMap { offset -> Day? in
            guard let day = cal.date(byAdding: .day, value: -offset, to: today) else { return nil }
            let score: Int?
            if let precomputedDayScores {
                score = precomputedDayScores[day]
            } else {
                let meals = store.meals.filter {
                    cal.isDate($0.createdAt, inSameDayAs: day) && $0.status == .done && $0.isFood && $0.hasRatio
                }
                let bal = NutritionEngine.dailyBalance(
                    meals: meals.map { DailyMealInput(ratio: $0.ratio, weight: $0.mealWeight, mealType: $0.mealType) },
                    profile: store.profileId,
                    lang: store.language
                )
                score = bal?.score
            }
            let wd = cal.component(.weekday, from: day) - 1
            let dayNum = cal.component(.day, from: day)
            return Day(id: day, label: weekdays[wd], dayNumber: dayNum, score: score, isToday: offset == 0)
        }
    }

    var body: some View {
        let cal = Calendar.current
        HStack(spacing: 4) {
            ForEach(days) { day in
                let isSelected = selectedDay.map { cal.isDate($0, inSameDayAs: day.id) } ?? false
                if let onSelectDay {
                    Button {
                        onSelectDay(day.id)
                    } label: {
                        dayColumn(day, isSelected: isSelected)
                    }
                    .buttonStyle(PressableStyle(scale: 0.92))
                } else {
                    dayColumn(day, isSelected: isSelected)
                }
            }
        }
    }

    private func dayColumn(_ day: Day, isSelected: Bool) -> some View {
        VStack(spacing: 5) {
            ZStack {
                if let score = day.score {
                    Circle()
                        .stroke(KinWhyTheme.scoreColor(score).opacity(0.18), lineWidth: 4)
                    Circle()
                        .trim(from: 0, to: max(0.05, Double(score) / 100.0))
                        .stroke(KinWhyTheme.scoreColor(score), style: StrokeStyle(lineWidth: 4, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Text("\(day.dayNumber)")
                        .kwFont(10, weight: .bold, mono: .digit)
                        .foregroundStyle(isSelected ? KinWhyTheme.primary : KinWhyTheme.foreground)
                } else {
                    Circle()
                        .stroke(
                            isSelected ? KinWhyTheme.primary.opacity(0.6) : KinWhyTheme.mutedForeground.opacity(0.25),
                            style: StrokeStyle(lineWidth: 2, dash: [2, 4])
                        )
                    Text("\(day.dayNumber)")
                        .kwFont(10, weight: .medium, mono: .digit)
                        .foregroundStyle(isSelected ? KinWhyTheme.primary : KinWhyTheme.mutedForeground)
                }
            }
            .frame(width: 32, height: 32)
            .scaleEffect((day.isToday || isSelected) ? 1.06 : 1.0)

            Text(day.label)
                .kwFont(11, weight: (day.isToday || isSelected) ? .bold : .medium)
                .foregroundStyle((day.isToday || isSelected) ? KinWhyTheme.primary : KinWhyTheme.mutedForeground)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: KinWhyRadius.chip, style: .continuous)
                .fill(isSelected ? KinWhyTheme.primary.opacity(0.14) : Color.clear)
        )
        .overlay(
            RoundedRectangle(cornerRadius: KinWhyRadius.chip, style: .continuous)
                .stroke(isSelected ? KinWhyTheme.primary.opacity(0.35) : Color.clear, lineWidth: 1)
        )
        .contentShape(Rectangle())
    }
}
