import SwiftUI

struct HistoryView: View {
    @EnvironmentObject private var store: AppStore

    private struct DayGroup: Identifiable {
        let id: Date
        let meals: [StoredMeal]
        let balance: DailyBalanceResult?
    }

    private var groups: [DayGroup] {
        let cal = Calendar.current
        let grouped = Dictionary(grouping: store.meals) { meal in
            cal.startOfDay(for: meal.createdAt)
        }
        return grouped.keys.sorted(by: >).map { day in
            let dayMeals = (grouped[day] ?? []).sorted { $0.createdAt > $1.createdAt }
            let scored = dayMeals.filter { $0.status == .done && $0.isFood && $0.hasRatio }
            let bal = NutritionEngine.dailyBalance(
                meals: scored.map { DailyMealInput(ratio: $0.ratio, weight: $0.mealWeight, mealType: $0.mealType) },
                profile: store.profileId
            )
            return DayGroup(id: day, meals: dayMeals, balance: bal)
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("ประวัติ")
                            .font(.system(size: 32, weight: .bold, design: .rounded))
                            .foregroundStyle(KinWhyTheme.foreground)
                        Text("บันทึกสัดส่วนอาหารรายวัน")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(KinWhyTheme.mutedForeground)
                    }

                    if groups.isEmpty {
                        VStack(spacing: 12) {
                            Image(systemName: "calendar")
                                .font(.system(size: 36))
                                .foregroundStyle(KinWhyTheme.mutedForeground.opacity(0.6))
                            Text("ยังไม่มีประวัติ")
                                .font(.headline)
                                .foregroundStyle(KinWhyTheme.foreground)
                            Text("มื้ออาหารที่บันทึกจะแสดงเรียงตามวัน")
                                .font(.caption)
                                .foregroundStyle(KinWhyTheme.mutedForeground)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 44)
                        .glassPanel()
                    } else {
                        ForEach(groups) { group in
                            VStack(alignment: .leading, spacing: 10) {
                                HStack {
                                    Text(TodayView.fullDateTh(group.id))
                                        .font(.subheadline.weight(.bold))
                                        .foregroundStyle(KinWhyTheme.foreground)
                                    Spacer()
                                    if let bal = group.balance {
                                        Text("\(bal.score)")
                                            .font(.caption.weight(.bold).monospacedDigit())
                                            .foregroundStyle(.white)
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 4)
                                            .background(Capsule().fill(KinWhyTheme.scoreColor(bal.score)))
                                    }
                                }
                                .padding(.horizontal, 4)

                                VStack(spacing: 0) {
                                    ForEach(Array(group.meals.enumerated()), id: \.element.id) { idx, meal in
                                        let sc = meal.status == .done && meal.isFood && meal.hasRatio
                                            ? NutritionEngine.scoreRatio(meal.ratio, profile: store.profileId)
                                            : nil

                                        Button {
                                            store.selectedMealForDetail = meal
                                        } label: {
                                            HStack(spacing: 12) {
                                                MealMediaImage(localFileName: meal.photoFileName, remotePath: meal.photoPath)
                                                    .frame(width: 48, height: 48)
                                                    .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))

                                                VStack(alignment: .leading, spacing: 3) {
                                                    Text(meal.isFood ? (meal.name ?? (sc.map { NutritionEngine.scoreWord($0) } ?? "ผลไม้/น้ำ")) : "ไม่พบอาหาร")
                                                        .font(.subheadline.weight(.semibold))
                                                        .foregroundStyle(KinWhyTheme.foreground)
                                                        .lineLimit(1)
                                                    Text(timeText(meal))
                                                        .font(.caption2.monospacedDigit())
                                                        .foregroundStyle(KinWhyTheme.mutedForeground)
                                                }

                                                Spacer()

                                                if let sc {
                                                    ScoreRingView(score: sc, size: 36)
                                                }

                                                Image(systemName: "chevron.right")
                                                    .font(.caption2.weight(.semibold))
                                                    .foregroundStyle(KinWhyTheme.mutedForeground.opacity(0.6))
                                            }
                                            .padding(.horizontal, 14)
                                            .padding(.vertical, 12)
                                            .contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)

                                        if idx < group.meals.count - 1 {
                                            Divider()
                                                .padding(.leading, 74)
                                        }
                                    }
                                }
                                .ceramicCard(cornerRadius: 24, padding: 2)
                            }
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 14)
                .padding(.bottom, 108)
            }
            .background(KinWhyBackdrop())
            .navigationBarHidden(true)
            .refreshable {
                await store.refreshMeals()
            }
        }
    }

    private func timeText(_ meal: StoredMeal) -> String {
        let df = DateFormatter()
        df.dateFormat = "HH:mm น."
        return df.string(from: meal.createdAt)
    }
}
