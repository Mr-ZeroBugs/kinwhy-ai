import SwiftUI

struct TodayView: View {
    @EnvironmentObject private var store: AppStore
    @Binding var openSettingsRequested: Bool
    let onTriggerCapture: () -> Void

    @State private var showAuthSheet = false
    @State private var storyLaunch: StoryLaunch? = nil
    @State private var selectedPatientProfile: PatientProfileTarget? = nil
    @State private var showFollowSheet = false

    private struct StoryLaunch: Identifiable {
        let id = UUID()
        let ownerPatientId: String?
        let ownerTitle: String
        let link: CaregiverLink?
        let fallbackIndex: Int
        let mealIds: [String]
    }

    private struct PatientProfileTarget: Identifiable {
        let id: String
        let link: CaregiverLink
        let index: Int
    }

    private struct DayBarPoint: Identifiable {
        let id: Date
        let label: String
        let score: Int?
        let hasMeal: Bool
    }

    private struct Snapshot {
        let todays: [StoredMeal]
        let chronological: [StoredMeal]
        let balance: DailyBalanceResult?
        let mainCount: Int
        let snackCount: Int
        let last7Days: [DayBarPoint]
        let avgScore7d: Int?
        let avgVeg7d: Int?
        let avgCarb7d: Int?
        let avgProt7d: Int?
        let streakDays: Int
    }

    private static let weekdayTh = ["อา", "จ", "อ", "พ", "พฤ", "ศ", "ส"]

    private var currentProfile: PlateProfile {
        NutritionEngine.getProfile(store.profileId)
    }

    /// Computed once per render and passed down to avoid redundant filtering.
    private func makeSnapshot() -> Snapshot {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let todays = store.meals.filter { $0.createdAt >= today }
        let chronological = todays.sorted { $0.createdAt < $1.createdAt }
        let scored = todays.filter { $0.status == .done && $0.isFood && $0.hasRatio }
        let balance = NutritionEngine.dailyBalance(
            meals: scored.map { DailyMealInput(ratio: $0.ratio, weight: $0.mealWeight, mealType: $0.mealType) },
            profile: store.profileId,
            lang: store.language
        )
        let main = scored.filter { $0.mealWeight >= 0.8 }.count

        let grouped = Dictionary(grouping: store.meals) { cal.startOfDay(for: $0.createdAt) }
        var last7: [DayBarPoint] = []
        var scores7d: [Int] = []
        var veg7d: [Double] = []
        var carb7d: [Double] = []
        var prot7d: [Double] = []

        let weekdays = L10n.weekdays(store.language)
        for offset in (0..<7).reversed() {
            guard let day = cal.date(byAdding: .day, value: -offset, to: today) else { continue }
            let dayMeals = grouped[day] ?? []
            let dayFood = dayMeals.contains { $0.status == .done && $0.isFood }
            let dayScored = dayMeals.filter { $0.status == .done && $0.isFood && $0.hasRatio }
            let dayBal = NutritionEngine.dailyBalance(
                meals: dayScored.map { DailyMealInput(ratio: $0.ratio, weight: $0.mealWeight, mealType: $0.mealType) },
                profile: store.profileId,
                lang: store.language
            )
            if let dayBal {
                scores7d.append(dayBal.score)
                veg7d.append(dayBal.ratio.veg)
                carb7d.append(dayBal.ratio.carb)
                prot7d.append(dayBal.ratio.protein)
            }
            let wd = max(0, min(6, cal.component(.weekday, from: day) - 1))
            last7.append(DayBarPoint(
                id: day,
                label: weekdays[wd],
                score: dayBal?.score,
                hasMeal: dayFood
            ))
        }

        let avgScore = scores7d.isEmpty ? nil : Int((Double(scores7d.reduce(0, +)) / Double(scores7d.count)).rounded())
        let avgVeg = veg7d.isEmpty ? nil : Int((veg7d.reduce(0, +) / Double(veg7d.count)).rounded())
        let avgCarb = carb7d.isEmpty ? nil : Int((carb7d.reduce(0, +) / Double(carb7d.count)).rounded())
        let avgProt = prot7d.isEmpty ? nil : Int((prot7d.reduce(0, +) / Double(prot7d.count)).rounded())

        func hasFoodMeal(on day: Date) -> Bool {
            (grouped[day] ?? []).contains { $0.status == .done && $0.isFood }
        }

        var streak = 0
        var cursor = today
        if !hasFoodMeal(on: today), let yesterday = cal.date(byAdding: .day, value: -1, to: today) {
            cursor = yesterday
        }
        while hasFoodMeal(on: cursor) {
            streak += 1
            guard let prev = cal.date(byAdding: .day, value: -1, to: cursor) else { break }
            cursor = prev
        }

        return Snapshot(
            todays: todays,
            chronological: chronological,
            balance: balance,
            mainCount: main,
            snackCount: scored.count - main,
            last7Days: last7,
            avgScore7d: avgScore,
            avgVeg7d: avgVeg,
            avgCarb7d: avgCarb,
            avgProt7d: avgProt,
            streakDays: streak
        )
    }

    var body: some View {
        let snap = makeSnapshot()

        return NavigationStack {
            ScrollView(showsIndicators: false) {
                LazyVStack(spacing: 24) {
                    headerBar
                        .padding(.horizontal, KinWhySpacing.screen)
                        .staggeredAppear(0)

                    storyRail(snap)
                        .staggeredAppear(1)

                    if store.ble.state != .disconnected {
                        bleStatusPill
                            .padding(.horizontal, KinWhySpacing.screen)
                            .staggeredAppear(1)
                    }

                    heroCard(snap)
                        .padding(.horizontal, KinWhySpacing.screen)
                        .staggeredAppear(2)

                    bentoStatsGrid(snap)
                        .padding(.horizontal, KinWhySpacing.screen)
                        .staggeredAppear(3)
                }
                .padding(.top, 14)
                .padding(.bottom, 120)
            }
            .background(KinWhyBackdrop())
            .navigationBarHidden(true)
            .refreshable {
                async let m: Void = store.refreshMeals()
                async let c: Void = store.refreshCaregiverLinks()
                async let p: Void = store.refreshMyProfile()
                _ = await (m, c, p)
            }
            .sheet(isPresented: $showAuthSheet) {
                AuthSheetView()
            }
            .sheet(item: $selectedPatientProfile) { target in
                PatientProfileView(link: target.link, fallbackIndex: target.index)
            }
            .sheet(isPresented: $showFollowSheet) {
                FollowByCodeSheet(onRequireAuth: {
                    showAuthSheet = true
                })
                .presentationDetents([.medium])
                .presentationDragIndicator(.visible)
            }
            .fullScreenCover(item: $storyLaunch) { launch in
                MealStoryViewer(
                    ownerPatientId: launch.ownerPatientId,
                    ownerTitle: launch.ownerTitle,
                    link: launch.link,
                    fallbackIndex: launch.fallbackIndex,
                    mealIds: launch.mealIds
                )
                .preferredColorScheme(.dark)
            }
        }
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(alignment: .center) {
            Text(store.t("วันนี้", "Today"))
                .kwFont(32, weight: .bold)
                .foregroundStyle(KinWhyTheme.foreground)

            Spacer()

            Button {
                showAuthSheet = true
            } label: {
                if store.supabase.session != nil {
                    Text(store.currentUserAvatarInitial)
                        .kwFont(15, weight: .semibold)
                        .foregroundStyle(KinWhyTheme.primaryButtonForeground)
                        .frame(width: 40, height: 40)
                        .background(Circle().fill(KinWhyTheme.primary))
                } else {
                    LucideIcon("user", size: 17)
                        .foregroundStyle(KinWhyTheme.foreground)
                        .frame(width: 40, height: 40)
                        .background(Circle().fill(KinWhyTheme.pillSurface))
                }
            }
            .buttonStyle(PressableStyle(scale: 0.9))
            .accessibilityLabel(store.t("บัญชีผู้ใช้", "Account"))
        }
    }

    // MARK: - IG-Style People Story Bar (1 Circle = 1 Person)

    private func storyRail(_ snap: Snapshot) -> some View {
        let followed = store.followedPatients
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 14) {
                myStoryCircle(snap)

                ForEach(Array(followed.enumerated()), id: \.element.id) { idx, link in
                    patientStoryCircle(link: link, index: idx)
                }

                followPatientCircle
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 2)
        }
    }

    private func myStoryCircle(_ snap: Snapshot) -> some View {
        let hasToday = !snap.chronological.isEmpty
        let latest = snap.chronological.last
        let myRingGrad = LinearGradient(
            colors: [KinWhyTheme.brand, KinWhyTheme.brand.opacity(0.65)],
            startPoint: .topTrailing,
            endPoint: .bottomLeading
        )

        return VStack(spacing: 6) {
            Button {
                if hasToday {
                    storyLaunch = StoryLaunch(
                        ownerPatientId: nil,
                        ownerTitle: store.t("ของฉัน", "Me"),
                        link: nil,
                        fallbackIndex: 0,
                        mealIds: snap.chronological.map(\.id)
                    )
                } else {
                    onTriggerCapture()
                }
            } label: {
            ZStack {
                if hasToday {
                    Circle()
                        .stroke(myRingGrad, lineWidth: 2.8)
                        .frame(width: 70, height: 70)
                } else {
                    Circle()
                        .stroke(KinWhyTheme.border, style: StrokeStyle(lineWidth: 1.5, dash: [4, 4]))
                        .frame(width: 70, height: 70)
                }

                Circle()
                    .fill(KinWhyTheme.storyGap)
                    .frame(width: 64, height: 64)

                if let latest {
                    MealMediaImage(localFileName: latest.photoFileName, remotePath: latest.photoPath, thumbnailSize: 140)
                        .frame(width: 60, height: 60)
                        .clipShape(Circle())
                } else {
                    Circle()
                        .fill(
                            LinearGradient(
                                colors: [KinWhyTheme.ceramicSurface, KinWhyTheme.accent],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 60, height: 60)
                    LucideIcon("utensils", size: 20)
                        .foregroundStyle(KinWhyTheme.primary)
                }
            }
            .frame(width: 72, height: 72)
            .contentShape(Circle())
            }
            .buttonStyle(PressableStyle(scale: 0.94))
            .accessibilityLabel(hasToday ? store.t("ดูสตอรี่มื้ออาหารของฉันวันนี้", "View my meal stories today") : store.t("เพิ่มมื้ออาหาร", "Add meal"))
            .overlay(alignment: .bottomTrailing) {
                Button {
                    onTriggerCapture()
                } label: {
                    Circle()
                        .fill(KinWhyTheme.primary)
                        .frame(width: 22, height: 22)
                        .overlay(
                            LucideIcon("plus", size: 12)
                                .foregroundStyle(KinWhyTheme.primaryButtonForeground)
                        )
                        .overlay(Circle().stroke(KinWhyTheme.storyGap, lineWidth: 2))
                }
                .buttonStyle(PressableStyle(scale: 0.88))
                .accessibilityLabel(store.t("เพิ่มมื้ออาหาร", "Add meal"))
                .offset(x: -1, y: -1)
            }

            Text(store.t("ของฉัน", "Me"))
                .kwFont(11, weight: .semibold)
                .foregroundStyle(KinWhyTheme.foreground)
                .lineLimit(1)
        }
        .frame(width: 72)
    }

    private func patientStoryCircle(link: CaregiverLink, index: Int) -> some View {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let allPatientMeals = (store.patientMealsById[link.patientId] ?? [])
            .filter { $0.status == .done && $0.isFood }
        let todayMeals = allPatientMeals
            .filter { $0.createdAt >= today }
            .sorted { $0.createdAt < $1.createdAt }
        let latestPhotoMeal = todayMeals.last ?? allPatientMeals.sorted { $0.createdAt > $1.createdAt }.first
        let realName = store.patientRealName(for: link, index: index)
        let nickTag = store.patientNicknameTag(for: link.patientId)
        let circleLabel = nickTag ?? realName

        return Button {
            if !todayMeals.isEmpty {
                storyLaunch = StoryLaunch(
                    ownerPatientId: link.patientId,
                    ownerTitle: realName,
                    link: link,
                    fallbackIndex: index,
                    mealIds: todayMeals.map(\.id)
                )
            } else {
                selectedPatientProfile = PatientProfileTarget(id: link.id, link: link, index: index)
            }
        } label: {
            VStack(spacing: 6) {
                ZStack {
                    // Calm story ring: green = has meals today, hairline = nothing yet (no score colours).
                    if !todayMeals.isEmpty {
                        Circle()
                            .stroke(KinWhyTheme.brand, lineWidth: 2.5)
                            .frame(width: 70, height: 70)
                    } else {
                        Circle()
                            .stroke(KinWhyTheme.border, lineWidth: 1.5)
                            .frame(width: 70, height: 70)
                    }

                    Circle()
                        .fill(KinWhyTheme.storyGap)
                        .frame(width: 64, height: 64)

                    if let latestPhotoMeal {
                        MealMediaImage(localFileName: latestPhotoMeal.photoFileName, remotePath: latestPhotoMeal.photoPath, thumbnailSize: 140)
                            .frame(width: 60, height: 60)
                            .clipShape(Circle())
                    } else {
                        Circle()
                            .fill(KinWhyTheme.pillSurface)
                            .frame(width: 60, height: 60)
                        LucideIcon("user", size: 20)
                            .foregroundStyle(KinWhyTheme.mutedForeground)
                    }

                }
                .frame(width: 72, height: 72)

                Text(circleLabel)
                    .kwFont(11, weight: nickTag != nil ? .semibold : .medium)
                    .foregroundStyle(nickTag != nil ? KinWhyTheme.primary : KinWhyTheme.foreground)
                    .lineLimit(1)
            }
            .frame(width: 72)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle(scale: 0.92))
        .contextMenu {
            if !todayMeals.isEmpty {
                Button(store.t("ดูสตอรี่วันนี้", "View today's stories")) {
                    storyLaunch = StoryLaunch(
                        ownerPatientId: link.patientId,
                        ownerTitle: realName,
                        link: link,
                        fallbackIndex: index,
                        mealIds: todayMeals.map(\.id)
                    )
                }
            }
            Button(store.t("ดูโปรไฟล์ & สถิติ", "View profile & stats")) {
                selectedPatientProfile = PatientProfileTarget(id: link.id, link: link, index: index)
            }
        }
    }

    private var followPatientCircle: some View {
        Button {
            showFollowSheet = true
        } label: {
            VStack(spacing: 6) {
                ZStack {
                    Circle()
                        .stroke(KinWhyTheme.border, style: StrokeStyle(lineWidth: 1.5, dash: [4, 4]))
                        .frame(width: 68, height: 68)
                    Circle()
                        .fill(KinWhyTheme.pillSurface)
                        .frame(width: 60, height: 60)
                    LucideIcon("user-plus", size: 20)
                        .foregroundStyle(KinWhyTheme.mutedForeground)
                }
                .frame(width: 72, height: 72)

                Text(store.t("ติดตาม", "Follow"))
                    .kwFont(11, weight: .medium)
                    .foregroundStyle(KinWhyTheme.mutedForeground)
                    .lineLimit(1)
            }
            .frame(width: 72)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle(scale: 0.92))
    }

    // MARK: - BLE Live Pill

    private var bleStatusPill: some View {
        HStack(spacing: 10) {
            Button {
                openSettingsRequested = true
            } label: {
                HStack(spacing: 8) {
                    Circle()
                        .fill(store.ble.state.isLive ? KinWhyTheme.good : KinWhyTheme.ok)
                        .frame(width: 8, height: 8)
                    Text(
                        store.ble.state == .receiving
                            ? store.t("กำลังรับภาพ \(store.ble.receivedBytes / 1024) KB", "Receiving \(store.ble.receivedBytes / 1024) KB")
                            : (store.ble.connectedDeviceName ?? store.ble.state.label(store.language))
                    )
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(KinWhyTheme.foreground)
                    .lineLimit(1)

                    if store.ble.state == .connected {
                        Text(store.t("เชื่อมต่อแล้ว", "Connected"))
                            .kwFont(10, weight: .bold)
                            .foregroundStyle(KinWhyTheme.good)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(KinWhyTheme.good.opacity(0.15)))
                    }
                }
            }
            .buttonStyle(.plain)

            Spacer()

            if store.ble.state == .connected {
                Button {
                    KinWhyHaptics.tap()
                    store.ble.triggerRemoteCapture()
                } label: {
                    Text(store.t("ถ่ายภาพ", "Capture"))
                        .kwFont(12, weight: .semibold)
                        .foregroundStyle(KinWhyTheme.primaryButtonForeground)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(Capsule().fill(KinWhyTheme.primary))
                        .padding(.vertical, 6)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressableStyle())
                .padding(.vertical, -6)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .liquidGlassDock()
    }

    // MARK: - Hero (Activity Rings)

    private func heroCard(_ snap: Snapshot) -> some View {
        let balance = snap.balance
        let mainCount = snap.mainCount
        let snackCount = snap.snackCount
        let zero = PlateRatio(veg: 0, carb: 0, protein: 0)
        let displayRatio = balance?.ratio ?? zero

        return VStack(spacing: 16) {
            ActivityRingsView(
                ratio: displayRatio,
                target: currentProfile.target,
                score: balance?.score,
                size: 176
            )
            .frame(maxWidth: .infinity)
            .padding(.top, 4)

            if let balance {
                VStack(spacing: 3) {
                    Text(NutritionEngine.scoreWord(balance.score, lang: store.language))
                        .kwFont(20, weight: .semibold)
                        .foregroundStyle(KinWhyTheme.foreground)

                    if let countLine = mealCountSummary(main: mainCount, snack: snackCount) {
                        Text(countLine)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(KinWhyTheme.mutedForeground)
                    }
                }
            } else {
                VStack(spacing: 14) {
                    VStack(spacing: 4) {
                        Text(store.t("พร้อมบันทึกมื้อแรก", "Log your first meal"))
                            .kwFont(20, weight: .semibold)
                            .foregroundStyle(KinWhyTheme.foreground)
                        Text(store.t("ถ่ายภาพจานอาหาร แล้ว AI จะประเมินสัดส่วนให้", "Snap a photo to check your plate balance."))
                            .kwFont(13, weight: .regular)
                            .foregroundStyle(KinWhyTheme.mutedForeground)
                            .multilineTextAlignment(.center)
                    }

                    Button {
                        KinWhyHaptics.tap()
                        onTriggerCapture()
                    } label: {
                        HStack(spacing: 8) {
                            LucideIcon("camera", size: 16)
                            Text(store.t("ถ่ายมื้อแรก", "Scan Meal"))
                                .kwFont(15, weight: .semibold)
                        }
                        .foregroundStyle(KinWhyTheme.primaryButtonForeground)
                        .frame(maxWidth: .infinity)
                        .frame(height: 52)
                        .background(Capsule(style: .continuous).fill(KinWhyTheme.primary))
                    }
                    .buttonStyle(PressableStyle())
                }
            }

            if balance != nil {
            HStack(spacing: 0) {
                macroStatColumn(store.t("ผัก", "Veg"), actual: balance?.ratio.veg, target: currentProfile.target.veg, color: KinWhyTheme.veg)

                Capsule()
                    .fill(KinWhyTheme.border)
                    .frame(width: 1, height: 28)

                macroStatColumn(store.t("แป้ง", "Carbs"), actual: balance?.ratio.carb, target: currentProfile.target.carb, color: KinWhyTheme.carb)

                Capsule()
                    .fill(KinWhyTheme.border)
                    .frame(width: 1, height: 28)

                macroStatColumn(store.t("โปรตีน", "Protein"), actual: balance?.ratio.protein, target: currentProfile.target.protein, color: KinWhyTheme.protein)
            }
            .padding(.top, 2)
            }

            if let balance {
                VStack(spacing: 12) {
                    Divider()
                        .overlay(KinWhyTheme.border)

                    Text(balance.nextMeal)
                        .font(.caption)
                        .foregroundStyle(KinWhyTheme.foreground.opacity(0.85))
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.top, 2)
            }
        }
        .glassPanel()
    }

    private func mealCountSummary(main: Int, snack: Int) -> String? {
        switch (main > 0, snack > 0) {
        case (true, true): return store.t("\(main) มื้อหลัก · \(snack) ของว่าง", "\(main) main · \(snack) snack")
        case (true, false): return store.t("\(main) มื้อหลัก", "\(main) main")
        case (false, true): return store.t("\(snack) ของว่าง", "\(snack) snack")
        case (false, false): return nil
        }
    }

    private func macroStatColumn(_ label: String, actual: Double?, target: Double, color: Color) -> some View {
        VStack(spacing: 3) {
            HStack(spacing: 5) {
                Circle()
                    .fill(color)
                    .frame(width: 6, height: 6)
                Text(label)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(KinWhyTheme.mutedForeground)
            }
            HStack(alignment: .firstTextBaseline, spacing: 1) {
                Text(actual.map { "\(Int($0.rounded()))" } ?? "—")
                    .font(.headline.weight(.semibold).monospacedDigit())
                    .foregroundStyle(actual == nil ? KinWhyTheme.mutedForeground.opacity(0.5) : KinWhyTheme.foreground)
                Text("/\(Int(target.rounded()))%")
                    .kwFont(11, weight: .medium, mono: .digit)
                    .foregroundStyle(KinWhyTheme.mutedForeground)
            }
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Stats (2 columns + full-width 7-day macro balance)

    private func bentoStatsGrid(_ snap: Snapshot) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(store.t("ภาพรวม 7 วันล่าสุด", "Last 7 Days"))
                .kwFont(13, weight: .medium)
                .foregroundStyle(KinWhyTheme.mutedForeground)
                .padding(.horizontal, 4)

            HStack(alignment: .top, spacing: 12) {
                scoreTrendBentoCard(snap)
                streakBentoCard(snap)
            }

            macroProgressBentoCard(snap)
        }
    }

    private func scoreTrendBentoCard(_ snap: Snapshot) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(store.t("ความใกล้เคียงเป้า \(currentProfile.code)", "\(currentProfile.code) Match"))
                .kwFont(12, weight: .medium)
                .foregroundStyle(KinWhyTheme.mutedForeground)
                .lineLimit(1)

            Text(snap.avgScore7d.map { "\($0)%" } ?? "—")
                .kwFont(30, weight: .light, mono: .digit)
                .foregroundStyle(KinWhyTheme.foreground)

            Spacer(minLength: 0)

            miniBarChart(
                values: snap.last7Days.map { (label: $0.label, frac: $0.score.map { Double($0) / 100.0 }) },
                color: KinWhyTheme.foreground
            )
        }
        .frame(maxWidth: .infinity, minHeight: 156, alignment: .leading)
        .ceramicCard(cornerRadius: KinWhyRadius.card, padding: 14)
    }

    private func streakBentoCard(_ snap: Snapshot) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(store.t("บันทึกต่อเนื่อง", "Streak"))
                .kwFont(12, weight: .medium)
                .foregroundStyle(KinWhyTheme.mutedForeground)
                .lineLimit(1)

            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text("\(snap.streakDays)")
                    .kwFont(30, weight: .light, mono: .digit)
                    .foregroundStyle(KinWhyTheme.foreground)
                Text(store.t("วัน", snap.streakDays == 1 ? "day" : "days"))
                    .kwFont(13, weight: .medium)
                    .foregroundStyle(KinWhyTheme.mutedForeground)
            }

            Spacer(minLength: 0)

            HStack(spacing: 4) {
                ForEach(snap.last7Days) { day in
                    VStack(spacing: 6) {
                        Circle()
                            .fill(day.hasMeal ? KinWhyTheme.foreground : KinWhyTheme.surfaceTrack)
                            .frame(width: 8, height: 8)
                        Text(day.label)
                            .kwFont(11, weight: .medium)
                            .foregroundStyle(KinWhyTheme.mutedForeground)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: 156, alignment: .leading)
        .ceramicCard(cornerRadius: KinWhyRadius.card, padding: 14)
    }

    private func macroProgressBentoCard(_ snap: Snapshot) -> some View {
        let t = currentProfile.target
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(store.t("สัดส่วนเฉลี่ย 7 วัน", "7-Day Balance"))
                    .kwFont(12, weight: .medium)
                    .foregroundStyle(KinWhyTheme.mutedForeground)
                Spacer()
                Text(currentProfile.code)
                    .kwFont(11, weight: .medium, mono: .digit)
                    .foregroundStyle(KinWhyTheme.mutedForeground)
            }

            VStack(spacing: 11) {
                targetBarRow(label: store.t("ผัก", "Veg"), actual: snap.avgVeg7d, target: t.veg, color: KinWhyTheme.veg)
                targetBarRow(label: store.t("แป้ง", "Carbs"), actual: snap.avgCarb7d, target: t.carb, color: KinWhyTheme.carb)
                targetBarRow(label: store.t("โปรตีน", "Protein"), actual: snap.avgProt7d, target: t.protein, color: KinWhyTheme.protein)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .ceramicCard(cornerRadius: KinWhyRadius.card, padding: 16)
    }

    private func targetBarRow(label: String, actual: Int?, target: Double, color: Color) -> some View {
        let tInt = max(1, Int(target.rounded()))
        let fillFrac: Double = actual.map { min(1.0, max(0.06, Double($0) / Double(tInt))) } ?? 0

        return VStack(spacing: 5) {
            HStack {
                HStack(spacing: 6) {
                    Circle()
                        .fill(color)
                        .frame(width: 6, height: 6)
                    Text(label)
                        .kwFont(13, weight: .medium)
                        .foregroundStyle(KinWhyTheme.foreground)
                }
                Spacer()
                Text(actual.map { "\($0)/\(tInt)%" } ?? "—/\(tInt)%")
                    .kwFont(12, weight: .medium, mono: .digit)
                    .foregroundStyle(KinWhyTheme.mutedForeground)
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(KinWhyTheme.surfaceTrack)
                    if fillFrac > 0 {
                        Capsule()
                            .fill(color)
                            .frame(width: max(6, geo.size.width * fillFrac))
                    }
                }
            }
            .frame(height: 5)
        }
    }

    private func miniBarChart(values: [(label: String, frac: Double?)], color: Color) -> some View {
        HStack(alignment: .bottom, spacing: 5) {
            ForEach(Array(values.enumerated()), id: \.offset) { _, item in
                VStack(spacing: 4) {
                    ZStack(alignment: .bottom) {
                        Capsule()
                            .fill(KinWhyTheme.surfaceTrack)
                            .frame(width: 6, height: 42)
                        if let frac = item.frac {
                            Capsule()
                                .fill(color)
                                .frame(width: 6, height: max(6, 42 * min(1.0, max(0.0, frac))))
                        }
                    }
                    Text(item.label)
                        .kwFont(10, weight: .medium)
                        .foregroundStyle(KinWhyTheme.mutedForeground)
                }
                .frame(maxWidth: .infinity)
            }
        }
    }

    // MARK: - Thai Date Formatters

    static func shortDateTh(_ date: Date, lang: AppLanguage = L10n.current) -> String {
        L10n.shortDate(date, lang: lang)
    }

    static func fullDateTh(_ date: Date, lang: AppLanguage = L10n.current) -> String {
        L10n.fullDate(date, lang: lang)
    }
}

// MARK: - Full-Screen IG Story Viewer (Live Data + Tap Left/Right + Profile Peek)

private struct MealStoryViewer: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    let ownerPatientId: String?
    let ownerTitle: String
    let link: CaregiverLink?
    let fallbackIndex: Int
    let mealIds: [String]

    @State private var currentIndex: Int = 0
    @State private var detailMeal: StoredMeal? = nil
    @State private var showPatientProfile = false
    @State private var dismissDragOffset: CGFloat = 0

    private var liveMeals: [StoredMeal] {
        let pool = ownerPatientId == nil ? store.meals : (store.patientMealsById[ownerPatientId!] ?? [])
        let byId = Dictionary(uniqueKeysWithValues: pool.map { ($0.id, $0) })
        return mealIds.compactMap { byId[$0] }
    }

    private var safeIndex: Int {
        guard !liveMeals.isEmpty else { return 0 }
        return max(0, min(liveMeals.count - 1, currentIndex))
    }

    private var currentMeal: StoredMeal? {
        guard !liveMeals.isEmpty else { return nil }
        return liveMeals[safeIndex]
    }

    private var liveOwnerTitle: String {
        if let link {
            return store.patientRealName(for: link, index: fallbackIndex)
        }
        return ownerTitle
    }

    private var liveNicknameTag: String? {
        guard let link else { return nil }
        return store.patientNicknameTag(for: link.patientId)
    }

    var body: some View {
        let meals = liveMeals
        return ZStack {
            Color.black.ignoresSafeArea()

            if let meal = currentMeal {
                VStack(spacing: 12) {
                    storyProgressBars(count: meals.count)
                        .padding(.horizontal, 12)
                        .padding(.top, 10)

                    storyTopBar(meal, count: meals.count)
                        .padding(.horizontal, 14)

                    Spacer(minLength: 4)

                    // Framed photo respecting natural landscape/portrait ratio without distorting
                    MealMediaImage(
                        localFileName: meal.photoFileName,
                        remotePath: meal.photoPath,
                        contentMode: .fit
                    )
                    .clipShape(RoundedRectangle(cornerRadius: KinWhyRadius.card, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: KinWhyRadius.card, style: .continuous)
                            .stroke(Color.white.opacity(0.14), lineWidth: 1)
                    )
                    .padding(.horizontal, 12)
                    .overlay {
                        // IG-style invisible tap zones: Left 35% -> previous, Right 65% -> next / dismiss
                        GeometryReader { geo in
                            HStack(spacing: 0) {
                                Color.clear
                                    .frame(width: geo.size.width * 0.35)
                                    .contentShape(Rectangle())
                                    .onTapGesture {
                                        withAnimation(KinWhyMotion.fade) {
                                            currentIndex = max(0, safeIndex - 1)
                                        }
                                    }

                                Color.clear
                                    .frame(width: geo.size.width * 0.65)
                                    .contentShape(Rectangle())
                                    .onTapGesture {
                                        if safeIndex < meals.count - 1 {
                                            withAnimation(KinWhyMotion.fade) {
                                                currentIndex = safeIndex + 1
                                            }
                                        } else {
                                            dismiss()
                                        }
                                    }
                            }
                        }
                    }

                    Spacer(minLength: 4)

                    storyBottomCard(meal)
                        .padding(.horizontal, 16)
                        .padding(.bottom, 16)
                        .gesture(
                            DragGesture(minimumDistance: 24)
                                .onEnded { value in
                                    if value.translation.height < -32 {
                                        detailMeal = meal
                                    }
                                }
                        )
                }
                .offset(y: max(0, dismissDragOffset))
                .scaleEffect(max(0.92, 1.0 - max(0, dismissDragOffset) / 1400))
                .gesture(
                    DragGesture(minimumDistance: 24)
                        .onChanged { value in
                            if value.translation.height > 0 && abs(value.translation.height) > abs(value.translation.width) {
                                dismissDragOffset = value.translation.height
                            }
                        }
                        .onEnded { value in
                            if value.translation.height > 90 {
                                dismiss()
                            } else {
                                withAnimation(KinWhyMotion.snappy) {
                                    dismissDragOffset = 0
                                }
                            }
                        }
                )
            }
        }
        .onAppear {
            if liveMeals.isEmpty { dismiss() }
        }
        .onChange(of: liveMeals.count) { _, newCount in
            if newCount == 0 {
                dismiss()
            } else if currentIndex >= newCount {
                currentIndex = newCount - 1
            }
        }
        .sheet(item: $detailMeal) { selected in
            MealDetailView(
                meal: selected,
                isReadOnly: ownerPatientId != nil,
                targetProfileId: ownerPatientId.map { store.patientProfileId(for: $0) }
            )
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                .preferredColorScheme(store.themeMode.colorScheme)
        }
        .sheet(isPresented: $showPatientProfile) {
            if let link {
                PatientProfileView(link: link, fallbackIndex: fallbackIndex)
                    .preferredColorScheme(store.themeMode.colorScheme)
            }
        }
    }

    private func storyProgressBars(count: Int) -> some View {
        HStack(spacing: 4) {
            ForEach(0..<count, id: \.self) { idx in
                Capsule()
                    .fill(idx <= safeIndex ? Color.white : Color.white.opacity(0.28))
                    .frame(height: 2.5)
            }
        }
    }

    private func storyTopBar(_ meal: StoredMeal, count: Int) -> some View {
        let ownerInfo = HStack(spacing: 10) {
            MealMediaImage(localFileName: meal.photoFileName, remotePath: meal.photoPath)
                .frame(width: 34, height: 34)
                .clipShape(Circle())
                .overlay(Circle().stroke(Color.white.opacity(0.6), lineWidth: 1))

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(liveOwnerTitle)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    if let tag = liveNicknameTag {
                        Text(tag)
                            .kwFont(10, weight: .semibold)
                            .foregroundStyle(KinWhyTheme.brand)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(Capsule().fill(Color.white.opacity(0.14)))
                            .lineLimit(1)
                    }
                    Text(L10n.time(meal.createdAt, lang: store.language))
                        .font(.caption2.weight(.medium).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.78))
                    Text(meal.mealType == .main_meal ? store.t("มื้อหลัก", "Main") : store.t("ของว่าง", "Snack"))
                        .kwFont(10, weight: .semibold)
                        .foregroundStyle(.white.opacity(0.9))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.white.opacity(0.18)))
                }
                Text(store.t("มื้อที่ \(safeIndex + 1) จาก \(count)", "Meal \(safeIndex + 1) of \(count)"))
                    .font(.system(size: 10))
                    .foregroundStyle(.white.opacity(0.72))
            }
        }

        return HStack(spacing: 10) {
            if link != nil {
                Button {
                    showPatientProfile = true
                } label: {
                    ownerInfo
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else {
                ownerInfo
            }

            Spacer()

            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.white)
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(.ultraThinMaterial))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(store.t("ปิด", "Close"))
        }
    }

    private func storyBottomCard(_ meal: StoredMeal) -> some View {
        VStack(spacing: 8) {
            Capsule()
                .fill(Color.white.opacity(0.28))
                .frame(width: 32, height: 3.5)

            HStack(spacing: 12) {
                if meal.status == .done && meal.isFood && meal.hasRatio {
                    PlateChartView(ratio: meal.ratio, size: 46)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text(storyTitle(meal))
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)

                    if meal.status == .done && meal.isFood && meal.hasRatio {
                        HStack(spacing: 8) {
                            macroBadge(store.t("ผัก", "Veg"), icon: KinWhyTheme.vegIcon, val: meal.ratio.veg, color: KinWhyTheme.veg)
                            macroBadge(store.t("แป้ง", "Carbs"), icon: KinWhyTheme.carbIcon, val: meal.ratio.carb, color: KinWhyTheme.carb)
                            macroBadge(store.t("โปรตีน", "Protein"), icon: KinWhyTheme.proteinIcon, val: meal.ratio.protein, color: KinWhyTheme.protein)
                        }
                    } else {
                        Text(meal.status == .analyzing ? store.t("กำลังวิเคราะห์ภาพ...", "Analyzing photo...") : store.t("ปัดขึ้นหรือแตะรายละเอียด", "Swipe up or tap Details"))
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.75))
                    }
                }

                Spacer()

                Button {
                    detailMeal = meal
                } label: {
                    Text(store.t("รายละเอียด", "Details"))
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(Capsule().fill(Color.white))
                }
                .buttonStyle(PressableStyle(scale: 0.94))
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 8)
        .padding(.bottom, 14)
        .background(
            RoundedRectangle(cornerRadius: KinWhyRadius.card, style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay(
                    RoundedRectangle(cornerRadius: KinWhyRadius.card, style: .continuous)
                        .fill(Color(hex: 0x161618).opacity(0.55))
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: KinWhyRadius.card, style: .continuous)
                .stroke(KinWhyTheme.specularStroke, lineWidth: 1)
        )
    }

    private func macroBadge(_ name: String, icon: String, val: Double, color: Color) -> some View {
        HStack(spacing: 4) {
            LucideIcon(icon, size: 11)
                .foregroundStyle(color)
            Text("\(name) \(Int(val.rounded()))%")
                .kwFont(11, weight: .semibold, mono: .digit)
                .foregroundStyle(.white.opacity(0.92))
        }
    }

    private func storyTitle(_ meal: StoredMeal) -> String {
        switch meal.status {
        case .analyzing: return store.t("กำลังวิเคราะห์...", "Analyzing...")
        case .error: return store.t("วิเคราะห์ไม่สำเร็จ", "Analysis failed")
        case .done:
            if !meal.isFood { return store.t("ไม่พบอาหาร", "No food detected") }
            if let name = meal.name, !name.isEmpty { return name }
            if meal.hasRatio { return NutritionEngine.plateSummaryTitle(meal.ratio, lang: store.language) }
            return store.t("ผลไม้ / เครื่องดื่ม", "Fruit / Drink")
        }
    }
}
