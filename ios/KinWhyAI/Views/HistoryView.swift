import SwiftUI

struct HistoryView: View {
    @EnvironmentObject private var store: AppStore

    @State private var selectedDay: Date? = nil
    @State private var showCalendar: Bool = false
    @State private var displayedMonth: Date = Calendar.current.startOfDay(for: Date())
    @State private var dateConfirmMeal: StoredMeal? = nil

    private struct DayGroup: Identifiable {
        let id: Date
        let meals: [StoredMeal]
        let balance: DailyBalanceResult?
    }

    private struct HistorySnapshot {
        let groups: [DayGroup]
        let dayMap: [Date: DayGroup]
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
            profile: store.profileId,
            lang: store.language
        )
            let group = DayGroup(id: day, meals: dayMeals, balance: bal)
            groups.append(group)
            map[day] = group
        }

        return HistorySnapshot(
            groups: groups,
            dayMap: map
        )
    }

    var body: some View {
        let snap = makeSnapshot()

        return NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    headerBar

                    overviewCard(snap)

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
            .sheet(item: $dateConfirmMeal) { meal in
                DateConfirmSheet(meal: meal)
                    .presentationDetents([.medium])
                    .presentationDragIndicator(.visible)
            }
        }
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text(store.t("ประวัติ", "History"))
                    .kwFont(32, weight: .bold)
                    .foregroundStyle(KinWhyTheme.foreground)
                Text(store.t("บันทึกอาหารรายวัน", "Daily meal log"))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(KinWhyTheme.mutedForeground)
            }

            Spacer()

            Button {
                withAnimation(KinWhyMotion.snappy) {
                    showCalendar.toggle()
                }
            } label: {
                HStack(spacing: 6) {
                    LucideIcon("calendar", size: 13)
                    Text(store.t("ปฏิทิน", "Calendar"))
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

    // MARK: - Date Picker Card (7-Day <-> Calendar)

    private func overviewCard(_ snap: HistorySnapshot) -> some View {
        Group {
            if showCalendar {
                calendarContent(snap)
                    .transition(.opacity)
            } else {
                weekContent(snap)
                    .transition(.opacity)
            }
        }
        .ceramicCard(cornerRadius: KinWhyRadius.hero, padding: 14)
    }

    // MARK: - Interactive 7-Day Strip (Inline)

    private func weekContent(_ snap: HistorySnapshot) -> some View {
        let dayScores = snap.dayMap.compactMapValues { $0.balance?.score }
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(store.t("7 วันล่าสุด", "Last 7 Days"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(KinWhyTheme.mutedForeground)
                Spacer()
                if selectedDay != nil {
                    Button(store.t("ดูทั้งหมด", "Show all")) {
                        withAnimation(KinWhyMotion.snappy) {
                            selectedDay = nil
                        }
                    }
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(KinWhyTheme.primary)
                }
            }

            WeekStripView(selectedDay: selectedDay, precomputedDayScores: dayScores) { tappedDay in
                let cal = Calendar.current
                withAnimation(KinWhyMotion.snappy) {
                    if let current = selectedDay, cal.isDate(current, inSameDayAs: tappedDay) {
                        selectedDay = nil
                    } else {
                        selectedDay = tappedDay
                    }
                }
            }
        }
    }

    // MARK: - Expandable Monthly Calendar (Inline)

    private func calendarContent(_ snap: HistorySnapshot) -> some View {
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
                        withAnimation(KinWhyMotion.fade) {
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
                .accessibilityLabel(store.t("เดือนก่อนหน้า", "Previous month"))

                Spacer()

                Text(monthYearTh(monthStart))
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(KinWhyTheme.foreground)

                Spacer()

                Button {
                    if canGoNext, let next = cal.date(byAdding: .month, value: 1, to: monthStart) {
                        withAnimation(KinWhyMotion.fade) {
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
                .accessibilityLabel(store.t("เดือนถัดไป", "Next month"))
            }

            HStack(spacing: 4) {
                ForEach(L10n.weekdays(store.language), id: \.self) { wd in
                    Text(wd)
                        .kwFont(11, weight: .semibold)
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
    }

    private func calendarDayCell(date: Date, dayNum: Int, today: Date, group: DayGroup?) -> some View {
        let cal = Calendar.current
        let isFuture = date > today
        let isToday = cal.isDate(date, inSameDayAs: today)
        let isSelected = selectedDay.map { cal.isDate($0, inSameDayAs: date) } ?? false
        let score = group?.balance?.score
        let hasAnyMeal = !(group?.meals.isEmpty ?? true)

        return Button {
            withAnimation(KinWhyMotion.snappy) {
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
                        .kwFont(13, weight: (isSelected || isToday || score != nil) ? .bold : .medium, mono: .digit)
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
                Text(TodayView.fullDateTh(day, lang: store.language))
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(KinWhyTheme.foreground)
                Spacer()
                Button(store.t("ดูทั้งหมด", "Show all")) {
                    withAnimation(KinWhyMotion.snappy) {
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
                VStack(spacing: 0) {
                    if let bal = group.balance {
                        HStack(spacing: 14) {
                            ScoreRingView(score: bal.score, size: 52)

                            VStack(alignment: .leading, spacing: 4) {
                                Text(NutritionEngine.scoreWord(bal.score, lang: store.language))
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(KinWhyTheme.foreground)
                                Text("\(store.t("ผัก", "Veg")) \(Int(bal.ratio.veg.rounded()))% · \(store.t("แป้ง", "Carbs")) \(Int(bal.ratio.carb.rounded()))% · \(store.t("โปรตีน", "Protein")) \(Int(bal.ratio.protein.rounded()))%")
                                    .font(.caption.weight(.medium).monospacedDigit())
                                    .foregroundStyle(KinWhyTheme.mutedForeground)
                            }

                            Spacer()
                        }
                        .padding(14)

                        if !group.meals.isEmpty {
                            Divider().overlay(KinWhyTheme.border)
                        }
                    }

                    mealRows(group.meals)
                }
                .ceramicCard(cornerRadius: KinWhyRadius.hero, padding: 2)
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "fork.knife.circle")
                        .font(.system(size: 30))
                        .foregroundStyle(KinWhyTheme.mutedForeground.opacity(0.55))
                    Text(store.t("ไม่มีบันทึกอาหารในวันนี้", "No meals logged on this day"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(KinWhyTheme.foreground)
                    Text(store.t("เลือกวันที่มีวงแหวนสีหรือกดดูทั้งหมด", "Pick a highlighted date or tap Show all"))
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
            Text(store.t("ยังไม่มีประวัติ", "No history yet"))
                .font(.headline)
                .foregroundStyle(KinWhyTheme.foreground)
            Text(store.t("มื้ออาหารที่บันทึกจะแสดงเรียงตามวัน", "Logged meals will appear grouped by day"))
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
                    Text(TodayView.fullDateTh(group.id, lang: store.language))
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(KinWhyTheme.foreground)
                    Spacer()
                    if let bal = group.balance {
                        Text("\(bal.score)%")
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
        mealRows(meals)
            .ceramicCard(cornerRadius: KinWhyRadius.hero, padding: 2)
    }

    private func mealRows(_ meals: [StoredMeal]) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(meals.enumerated()), id: \.element.id) { idx, meal in
                Button {
                    store.selectedMealForDetail = meal
                } label: {
                    HStack(spacing: 12) {
                        MealMediaImage(localFileName: meal.photoFileName, remotePath: meal.photoPath)
                            .frame(width: 48, height: 48)
                            .clipShape(RoundedRectangle(cornerRadius: KinWhyRadius.chip, style: .continuous))

                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(mealRowTitle(meal))
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(KinWhyTheme.foreground)
                                    .lineLimit(1)

                                if meal.mealType != .main_meal {
                                    Text(store.t("ของว่าง", "Snack"))
                                        .kwFont(10, weight: .semibold)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Capsule().fill(KinWhyTheme.muted))
                                        .foregroundStyle(KinWhyTheme.mutedForeground)
                                }

                                if meal.capturedRange != nil {
                                    Text(store.t("ซิงก์ออฟไลน์", "Synced"))
                                        .kwFont(10, weight: .semibold)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Capsule().fill(KinWhyTheme.muted))
                                        .foregroundStyle(KinWhyTheme.mutedForeground)
                                }

                                if meal.needsDateConfirm == true {
                                    Button {
                                        dateConfirmMeal = meal
                                    } label: {
                                        Text(store.t("ยืนยันวัน", "Confirm date"))
                                            .kwFont(10, weight: .bold)
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 2)
                                            .background(Capsule().fill(KinWhyTheme.ok.opacity(0.16)))
                                            .foregroundStyle(KinWhyTheme.ok)
                                    }
                                    .buttonStyle(.plain)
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
    }

    private func mealRowTitle(_ meal: StoredMeal) -> String {
        if !meal.isFood { return store.t("ไม่พบอาหาร", "No food detected") }
        if let name = meal.name, !name.isEmpty { return name }
        if meal.hasRatio { return NutritionEngine.plateSummaryTitle(meal.ratio, lang: store.language) }
        return store.t("ผลไม้/น้ำ", "Fruit / Drink")
    }

    private func timeText(_ meal: StoredMeal) -> String {
        if let range = meal.capturedRange {
            return formatCaptureRange(range)
        }
        return L10n.time(meal.createdAt, lang: store.language)
    }

    private func formatCaptureRange(_ range: CaptureWindow) -> String {
        let cal = Calendar.current
        let hmFrom = L10n.hm(range.from)
        let hmTo = L10n.hm(range.to)
        if cal.isDate(range.from, inSameDayAs: range.to) {
            return store.t("ช่วง \(hmFrom) – \(hmTo) น.", "\(hmFrom) – \(hmTo)")
        }
        let fromStr = "\(L10n.shortDate(range.from, lang: store.language)) \(hmFrom)"
        let toStr = "\(L10n.shortDate(range.to, lang: store.language)) \(hmTo)"
        return store.t("ช่วง \(fromStr) – \(toStr)", "\(fromStr) – \(toStr)")
    }

    private func monthYearTh(_ date: Date) -> String {
        L10n.monthYear(date, lang: store.language)
    }
}

private struct DateConfirmSheet: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    let meal: StoredMeal
    @State private var chosenDate: Date

    init(meal: StoredMeal) {
        self.meal = meal
        _chosenDate = State(initialValue: meal.createdAt)
    }

    private var candidateDates: [Date] {
        var bkkCal = Calendar(identifier: .gregorian)
        bkkCal.timeZone = TimeZone(identifier: "Asia/Bangkok") ?? TimeZone(secondsFromGMT: 7 * 3600)!
        guard let range = meal.capturedRange else {
            return [bkkCal.startOfDay(for: meal.createdAt)]
        }
        var dates: [Date] = []
        var cursor = bkkCal.startOfDay(for: range.from)
        let endDay = bkkCal.startOfDay(for: range.to)
        while cursor <= endDay && dates.count < 7 {
            dates.append(cursor)
            guard let next = bkkCal.date(byAdding: .day, value: 1, to: cursor) else { break }
            cursor = next
        }
        if !dates.contains(where: { bkkCal.isDate($0, inSameDayAs: endDay) }) {
            dates.append(endDay)
        }
        return dates
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(candidateDates, id: \.self) { day in
                            Button {
                                store.confirmMealDate(mealId: meal.id, date: day)
                                dismiss()
                            } label: {
                                Text(TodayView.fullDateTh(day, lang: store.language))
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(KinWhyTheme.foreground)
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 9)
                                    .background(Capsule().fill(KinWhyTheme.pillSurface))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                DatePicker(
                    store.t("เลือกวันอื่น", "Pick another date"),
                    selection: $chosenDate,
                    displayedComponents: .date
                )
                .datePickerStyle(.compact)

                Button {
                    store.confirmMealDate(mealId: meal.id, date: chosenDate)
                    dismiss()
                } label: {
                    Text(store.t("ยืนยันวันที่", "Confirm date"))
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(KinWhyTheme.primaryButtonForeground)
                        .frame(maxWidth: .infinity)
                        .frame(height: 48)
                        .background(Capsule().fill(KinWhyTheme.primary))
                }
                .buttonStyle(PressableStyle(scale: 0.97))

                Spacer()
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .background(KinWhyBackdrop())
            .navigationTitle(store.t("ยืนยันวันที่ของมื้อนี้", "Confirm meal date"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(KinWhyTheme.foreground)
                            .frame(width: 30, height: 30)
                            .background(Circle().fill(KinWhyTheme.pillSurface))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .preferredColorScheme(store.themeMode.colorScheme)
    }
}
