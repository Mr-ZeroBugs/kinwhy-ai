import SwiftUI

struct HistoryView: View {
    @EnvironmentObject private var store: AppStore

    @State private var selectedDay: Date? = nil
    @State private var showCalendar: Bool = false
    @State private var displayedMonth: Date = Calendar.current.startOfDay(for: Date())

    private struct DayGroup: Identifiable {
        let id: Date
        let meals: [StoredMeal]
        let balance: DailyBalanceResult?
    }

    private struct HistorySnapshot {
        let groups: [DayGroup]
        let dayMap: [Date: DayGroup]
        let monthAvgScore: Int?
        let monthGoodDays: Int
        let monthLoggedDays: Int
    }

    private static let buddhistCalendar = Calendar(identifier: .buddhist)
    private static let weekdayTh = ["อา", "จ", "อ", "พ", "พฤ", "ศ", "ส"]
    private static let monthNamesTh = [
        "มกราคม", "กุมภาพันธ์", "มีนาคม", "เมษายน", "พฤษภาคม", "มิถุนายน",
        "กรกฎาคม", "สิงหาคม", "กันยายน", "ตุลาคม", "พฤศจิกายน", "ธันวาคม"
    ]

    private func makeSnapshot() -> HistorySnapshot {
        let cal = Calendar.current
        let grouped = Dictionary(grouping: store.meals) { meal in
            cal.startOfDay(for: meal.createdAt)
        }

        var map: [Date: DayGroup] = [:]
        var groups: [DayGroup] = []

        for day in grouped.keys.sorted(by: >) {
            let dayMeals = (grouped[day] ?? []).sorted { $0.createdAt > $1.createdAt }
            let scored = dayMeals.filter { $0.status == .done && $0.isFood && $0.hasRatio }
            let bal = NutritionEngine.dailyBalance(
                meals: scored.map { DailyMealInput(ratio: $0.ratio, weight: $0.mealWeight, mealType: $0.mealType) },
                profile: store.profileId
            )
            let group = DayGroup(id: day, meals: dayMeals, balance: bal)
            groups.append(group)
            map[day] = group
        }

        let monthGroups = groups.filter { cal.isDate($0.id, equalTo: displayedMonth, toGranularity: .month) }
        let monthScores = monthGroups.compactMap { $0.balance?.score }
        let monthAvgScore = monthScores.isEmpty ? nil : Int((Double(monthScores.reduce(0, +)) / Double(monthScores.count)).rounded())
        let monthGoodDays = monthScores.filter { $0 >= 70 }.count
        let monthLoggedDays = monthGroups.filter { $0.meals.contains { $0.status == .done && $0.isFood } }.count

        return HistorySnapshot(
            groups: groups,
            dayMap: map,
            monthAvgScore: monthAvgScore,
            monthGoodDays: monthGoodDays,
            monthLoggedDays: monthLoggedDays
        )
    }

    var body: some View {
        let snap = makeSnapshot()

        return NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    headerBar

                    kpiStrip(snap)

                    weekCard(snap)

                    if showCalendar {
                        calendarCard(snap)
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    }

                    if let selectedDay {
                        selectedDaySection(selectedDay, snap: snap)
                    } else if snap.groups.isEmpty {
                        emptyHistoryView
                    } else {
                        allDaysList(snap.groups)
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

    // MARK: - Header

    private var headerBar: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text("ประวัติ")
                    .font(.system(size: 32, weight: .bold, design: .default))
                    .foregroundStyle(KinWhyTheme.foreground)
                Text("สถิติและบันทึกอาหารรายวัน")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(KinWhyTheme.mutedForeground)
            }

            Spacer()

            Button {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.82)) {
                    showCalendar.toggle()
                }
            } label: {
                HStack(spacing: 6) {
                    LucideIcon("calendar", size: 13)
                    Text("ปฏิทิน")
                        .font(.caption.weight(.semibold))
                }
                .foregroundStyle(showCalendar ? KinWhyTheme.primaryButtonForeground : KinWhyTheme.primary)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(
                    Capsule()
                        .fill(showCalendar ? KinWhyTheme.primary : KinWhyTheme.pillSurface)
                )
            }
            .buttonStyle(PressableStyle(scale: 0.94))
        }
    }

    // MARK: - Monthly History KPI Strip

    private func kpiStrip(_ snap: HistorySnapshot) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("สรุป\(monthYearTh(displayedMonth))")
                .font(.caption.weight(.semibold))
                .foregroundStyle(KinWhyTheme.mutedForeground)

            HStack(spacing: 0) {
                kpiCell(
                    title: "เฉลี่ยเดือนนี้",
                    value: snap.monthAvgScore.map { "\($0)" } ?? "—",
                    subtext: "คะแนน",
                    valueColor: snap.monthAvgScore.map { KinWhyTheme.scoreColor($0) } ?? KinWhyTheme.mutedForeground
                )

                dividerLine

                kpiCell(
                    title: "สมดุลดี",
                    value: "\(snap.monthGoodDays)",
                    subtext: "วัน (≥70)",
                    valueColor: snap.monthGoodDays > 0 ? KinWhyTheme.good : KinWhyTheme.mutedForeground
                )

                dividerLine

                kpiCell(
                    title: "บันทึกแล้ว",
                    value: "\(snap.monthLoggedDays)",
                    subtext: "วันในเดือนนี้",
                    valueColor: KinWhyTheme.foreground
                )
            }
        }
        .ceramicCard(cornerRadius: 24, padding: 14)
    }

    private var dividerLine: some View {
        Capsule()
            .fill(KinWhyTheme.border)
            .frame(width: 1, height: 42)
    }

    private func kpiCell(title: String, value: String, subtext: String, valueColor: Color) -> some View {
        VStack(spacing: 3) {
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(KinWhyTheme.mutedForeground)
            Text(value)
                .font(.system(size: 22, weight: .bold, design: .default).monospacedDigit())
                .foregroundStyle(valueColor)
            Text(subtext)
                .font(.system(size: 10, weight: .medium).monospacedDigit())
                .foregroundStyle(KinWhyTheme.mutedForeground.opacity(0.85))
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Interactive 7-Day Strip

    private func weekCard(_ snap: HistorySnapshot) -> some View {
        let dayScores = snap.dayMap.compactMapValues { $0.balance?.score }
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("7 วันล่าสุด")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(KinWhyTheme.mutedForeground)
                Spacer()
                if selectedDay != nil {
                    Button("ดูทั้งหมด") {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                            selectedDay = nil
                        }
                    }
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(KinWhyTheme.primary)
                }
            }

            WeekStripView(selectedDay: selectedDay, precomputedDayScores: dayScores) { tappedDay in
                let cal = Calendar.current
                withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                    if let current = selectedDay, cal.isDate(current, inSameDayAs: tappedDay) {
                        selectedDay = nil
                    } else {
                        selectedDay = tappedDay
                    }
                }
            }
        }
        .ceramicCard(cornerRadius: 24, padding: 14)
    }

    // MARK: - Expandable Monthly Calendar

    private func calendarCard(_ snap: HistorySnapshot) -> some View {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let monthStart = cal.date(from: cal.dateComponents([.year, .month], from: displayedMonth)) ?? today
        let currentMonthStart = cal.date(from: cal.dateComponents([.year, .month], from: today)) ?? today
        let canGoNext = monthStart < currentMonthStart

        let firstWeekday = cal.component(.weekday, from: monthStart) // 1 = Sun .. 7 = Sat
        let leadingEmpty = max(0, firstWeekday - 1)
        let daysCount = cal.range(of: .day, in: .month, for: monthStart)?.count ?? 30
        let columns = Array(repeating: GridItem(.flexible(), spacing: 4), count: 7)

        return VStack(spacing: 14) {
            HStack {
                Button {
                    if let prev = cal.date(byAdding: .month, value: -1, to: monthStart) {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            displayedMonth = prev
                        }
                    }
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(KinWhyTheme.foreground)
                        .frame(width: 30, height: 30)
                        .background(Circle().fill(KinWhyTheme.pillSurface))
                }
                .buttonStyle(PressableStyle(scale: 0.9))

                Spacer()

                Text(monthYearTh(monthStart))
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(KinWhyTheme.foreground)

                Spacer()

                Button {
                    if canGoNext, let next = cal.date(byAdding: .month, value: 1, to: monthStart) {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            displayedMonth = next
                        }
                    }
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(canGoNext ? KinWhyTheme.foreground : KinWhyTheme.mutedForeground.opacity(0.35))
                        .frame(width: 30, height: 30)
                        .background(Circle().fill(canGoNext ? KinWhyTheme.pillSurface : KinWhyTheme.pillSurface.opacity(0.4)))
                }
                .disabled(!canGoNext)
                .buttonStyle(PressableStyle(scale: 0.9))
            }

            HStack(spacing: 4) {
                ForEach(Self.weekdayTh, id: \.self) { wd in
                    Text(wd)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(KinWhyTheme.mutedForeground)
                        .frame(maxWidth: .infinity)
                }
            }

            LazyVGrid(columns: columns, spacing: 8) {
                ForEach(0..<leadingEmpty, id: \.self) { idx in
                    Color.clear
                        .frame(height: 36)
                        .id("empty-\(idx)")
                }

                ForEach(1...daysCount, id: \.self) { dayNum in
                    if let cellDate = cal.date(byAdding: .day, value: dayNum - 1, to: monthStart) {
                        calendarDayCell(
                            date: cellDate,
                            dayNum: dayNum,
                            today: today,
                            group: snap.dayMap[cellDate]
                        )
                    }
                }
            }
        }
        .ceramicCard(cornerRadius: 24, padding: 16)
    }

    private func calendarDayCell(date: Date, dayNum: Int, today: Date, group: DayGroup?) -> some View {
        let cal = Calendar.current
        let isFuture = date > today
        let isToday = cal.isDate(date, inSameDayAs: today)
        let isSelected = selectedDay.map { cal.isDate($0, inSameDayAs: date) } ?? false
        let score = group?.balance?.score
        let hasAnyMeal = !(group?.meals.isEmpty ?? true)

        return Button {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                if isSelected {
                    selectedDay = nil
                } else {
                    selectedDay = date
                }
            }
        } label: {
            VStack(spacing: 2) {
                ZStack {
                    if isSelected {
                        Circle()
                            .fill(KinWhyTheme.primary)
                            .frame(width: 30, height: 30)
                    } else if let score {
                        Circle()
                            .stroke(KinWhyTheme.scoreColor(score), lineWidth: 2)
                            .frame(width: 30, height: 30)
                    } else if isToday {
                        Circle()
                            .fill(KinWhyTheme.accent)
                            .frame(width: 30, height: 30)
                    }

                    Text("\(dayNum)")
                        .font(.system(size: 13, weight: (isSelected || isToday || score != nil) ? .bold : .medium, design: .default).monospacedDigit())
                        .foregroundStyle(
                            isSelected ? KinWhyTheme.primaryButtonForeground :
                            isFuture ? KinWhyTheme.mutedForeground.opacity(0.35) :
                            isToday ? KinWhyTheme.primary : KinWhyTheme.foreground
                        )
                }
                .frame(width: 32, height: 32)

                Circle()
                    .fill(
                        score.map { KinWhyTheme.scoreColor($0) } ??
                        (hasAnyMeal ? KinWhyTheme.primary.opacity(0.55) : Color.clear)
                    )
                    .frame(width: 4, height: 4)
            }
            .frame(height: 38)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .disabled(isFuture)
        .buttonStyle(.plain)
    }

    // MARK: - Selected Day View

    private func selectedDaySection(_ day: Date, snap: HistorySnapshot) -> some View {
        let group = snap.dayMap[day]
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(TodayView.fullDateTh(day))
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(KinWhyTheme.foreground)
                Spacer()
                Button("ดูทั้งหมด") {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
                        selectedDay = nil
                    }
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(KinWhyTheme.primary)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Capsule().fill(KinWhyTheme.accent))
            }
            .padding(.horizontal, 4)

            if let group {
                if let bal = group.balance {
                    HStack(spacing: 14) {
                        ScoreRingView(score: bal.score, size: 52)

                        VStack(alignment: .leading, spacing: 4) {
                            Text(NutritionEngine.scoreWord(bal.score))
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(KinWhyTheme.foreground)
                            Text("ผัก \(Int(bal.ratio.veg.rounded()))% · แป้ง \(Int(bal.ratio.carb.rounded()))% · โปรตีน \(Int(bal.ratio.protein.rounded()))%")
                                .font(.caption.weight(.medium).monospacedDigit())
                                .foregroundStyle(KinWhyTheme.mutedForeground)
                        }

                        Spacer()
                    }
                    .ceramicCard(cornerRadius: 22, padding: 14)
                }

                mealGroupListCard(group.meals)
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "fork.knife.circle")
                        .font(.system(size: 30))
                        .foregroundStyle(KinWhyTheme.mutedForeground.opacity(0.55))
                    Text("ไม่มีบันทึกอาหารในวันนี้")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(KinWhyTheme.foreground)
                    Text("เลือกวันที่มีวงแหวนสีหรือกดดูทั้งหมด")
                        .font(.caption)
                        .foregroundStyle(KinWhyTheme.mutedForeground)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 32)
                .glassPanel()
            }
        }
    }

    // MARK: - All Days Chronological List

    private var emptyHistoryView: some View {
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
    }

    private func allDaysList(_ groups: [DayGroup]) -> some View {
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

                mealGroupListCard(group.meals)
            }
        }
    }

    private func mealGroupListCard(_ meals: [StoredMeal]) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(meals.enumerated()), id: \.element.id) { idx, meal in
                Button {
                    store.selectedMealForDetail = meal
                } label: {
                    HStack(spacing: 12) {
                        MealMediaImage(localFileName: meal.photoFileName, remotePath: meal.photoPath)
                            .frame(width: 48, height: 48)
                            .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))

                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(mealRowTitle(meal))
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(KinWhyTheme.foreground)
                                    .lineLimit(1)

                                if meal.mealType != .main_meal {
                                    Text("ของว่าง")
                                        .font(.system(size: 10, weight: .semibold))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Capsule().fill(KinWhyTheme.muted))
                                        .foregroundStyle(KinWhyTheme.mutedForeground)
                                }
                            }

                            Text(timeText(meal))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(KinWhyTheme.mutedForeground)
                        }

                        Spacer()

                        if meal.status == .done && meal.isFood && meal.hasRatio {
                            PlateChartView(ratio: meal.ratio, size: 34)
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

                if idx < meals.count - 1 {
                    Divider()
                        .padding(.leading, 74)
                }
            }
        }
        .ceramicCard(cornerRadius: 24, padding: 2)
    }

    private func mealRowTitle(_ meal: StoredMeal) -> String {
        if !meal.isFood { return "ไม่พบอาหาร" }
        if let name = meal.name, !name.isEmpty { return name }
        if meal.hasRatio { return NutritionEngine.plateSummaryTitle(meal.ratio) }
        return "ผลไม้/น้ำ"
    }

    private static let mealTimeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "HH:mm น."
        return df
    }()

    private func timeText(_ meal: StoredMeal) -> String {
        Self.mealTimeFormatter.string(from: meal.createdAt)
    }

    private func monthYearTh(_ date: Date) -> String {
        let comps = Self.buddhistCalendar.dateComponents([.month, .year], from: date)
        let monthIdx = max(0, min(11, (comps.month ?? 1) - 1))
        return "\(Self.monthNamesTh[monthIdx]) \(comps.year ?? 2569)"
    }
}
