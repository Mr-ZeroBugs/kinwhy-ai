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
            profile: store.profileId
        )
        let main = scored.filter { $0.mealWeight >= 0.8 }.count

        let grouped = Dictionary(grouping: store.meals) { cal.startOfDay(for: $0.createdAt) }
        var last7: [DayBarPoint] = []
        var scores7d: [Int] = []
        var veg7d: [Double] = []
        var carb7d: [Double] = []
        var prot7d: [Double] = []

        for offset in (0..<7).reversed() {
            guard let day = cal.date(byAdding: .day, value: -offset, to: today) else { continue }
            let dayMeals = grouped[day] ?? []
            let dayFood = dayMeals.contains { $0.status == .done && $0.isFood }
            let dayScored = dayMeals.filter { $0.status == .done && $0.isFood && $0.hasRatio }
            let dayBal = NutritionEngine.dailyBalance(
                meals: dayScored.map { DailyMealInput(ratio: $0.ratio, weight: $0.mealWeight, mealType: $0.mealType) },
                profile: store.profileId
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
                label: Self.weekdayTh[wd],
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
                LazyVStack(spacing: 18) {
                    headerBar
                        .padding(.horizontal, 20)
                        .staggeredAppear(0)

                    storyRail(snap)
                        .staggeredAppear(1)

                    if store.ble.state != .disconnected {
                        bleStatusPill
                            .padding(.horizontal, 20)
                            .staggeredAppear(1)
                    }

                    heroCard(snap)
                        .padding(.horizontal, 20)
                        .staggeredAppear(2)

                    bentoStatsGrid(snap)
                        .padding(.horizontal, 20)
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
            Text("วันนี้")
                .font(.system(size: 32, weight: .bold, design: .default))
                .foregroundStyle(KinWhyTheme.foreground)

            Spacer()

            Button {
                showAuthSheet = true
            } label: {
                if store.supabase.session != nil {
                    Text(store.currentUserAvatarInitial)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(KinWhyTheme.primaryButtonForeground)
                        .frame(width: 38, height: 38)
                        .background(Circle().fill(KinWhyTheme.primary))
                } else {
                    Image(systemName: "person.crop.circle.fill")
                        .font(.system(size: 26))
                        .foregroundStyle(KinWhyTheme.primary)
                        .frame(width: 40, height: 40)
                        .background(Circle().fill(KinWhyTheme.pillSurface))
                }
            }
            .buttonStyle(PressableStyle(scale: 0.9))
            .accessibilityLabel("บัญชีผู้ใช้")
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
            colors: [KinWhyTheme.brand, Color(hex: 0x34D399)],
            startPoint: .topTrailing,
            endPoint: .bottomLeading
        )

        return VStack(spacing: 6) {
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
            .onTapGesture {
                if hasToday {
                    storyLaunch = StoryLaunch(
                        ownerPatientId: nil,
                        ownerTitle: "ของฉัน",
                        link: nil,
                        fallbackIndex: 0,
                        mealIds: snap.chronological.map(\.id)
                    )
                } else {
                    onTriggerCapture()
                }
            }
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
                .offset(x: -1, y: -1)
            }

            Text("ของฉัน")
                .font(.system(size: 11, weight: .semibold))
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
        let scoredToday = todayMeals.filter { $0.hasRatio }
        let todayBalance = NutritionEngine.dailyBalance(
            meals: scoredToday.map { DailyMealInput(ratio: $0.ratio, weight: $0.mealWeight, mealType: $0.mealType) },
            profile: store.patientProfileId(for: link.patientId)
        )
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
                    if let bal = todayBalance {
                        Circle()
                            .stroke(KinWhyTheme.scoreColor(bal.score), lineWidth: 2.8)
                            .frame(width: 70, height: 70)
                    } else if !todayMeals.isEmpty {
                        Circle()
                            .stroke(KinWhyTheme.primary, lineWidth: 2.5)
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

                    if let bal = todayBalance {
                        Text("\(bal.score)")
                            .font(.system(size: 10.5, weight: .bold, design: .default).monospacedDigit())
                            .foregroundStyle(.white)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(KinWhyTheme.scoreColor(bal.score)))
                            .overlay(Capsule().stroke(KinWhyTheme.storyGap, lineWidth: 1.5))
                            .offset(x: 22, y: 24)
                    }
                }
                .frame(width: 72, height: 72)

                Text(circleLabel)
                    .font(.system(size: 11, weight: nickTag != nil ? .semibold : .medium))
                    .foregroundStyle(nickTag != nil ? KinWhyTheme.primary : KinWhyTheme.foreground)
                    .lineLimit(1)
            }
            .frame(width: 72)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle(scale: 0.92))
        .contextMenu {
            if !todayMeals.isEmpty {
                Button("ดูสตอรี่วันนี้") {
                    storyLaunch = StoryLaunch(
                        ownerPatientId: link.patientId,
                        ownerTitle: realName,
                        link: link,
                        fallbackIndex: index,
                        mealIds: todayMeals.map(\.id)
                    )
                }
            }
            Button("ดูโปรไฟล์ & สถิติ") {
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

                Text("ติดตาม")
                    .font(.system(size: 11, weight: .medium))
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
                            ? "กำลังรับภาพ \(store.ble.receivedBytes / 1024) KB"
                            : (store.ble.connectedDeviceName ?? store.ble.state.labelTh)
                    )
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(KinWhyTheme.foreground)
                    .lineLimit(1)
                }
            }
            .buttonStyle(.plain)

            Spacer()

            if store.ble.state == .connected {
                Button("ถ่ายภาพ") {
                    store.ble.triggerRemoteCapture()
                }
                .font(.caption2.weight(.bold))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Capsule().fill(KinWhyTheme.primary))
                .foregroundStyle(KinWhyTheme.primaryButtonForeground)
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
            ZStack(alignment: .topTrailing) {
                ActivityRingsView(
                    ratio: displayRatio,
                    target: currentProfile.target,
                    score: balance?.score,
                    size: 176
                )
                .frame(maxWidth: .infinity)
                .padding(.top, 4)

                if let balance {
                    let summaryText = NutritionEngine.formatCaregiverSummary(
                        dateText: Self.fullDateTh(Date()),
                        balance: balance,
                        mainCount: mainCount,
                        snackCount: snackCount,
                        profile: store.profileId
                    )
                    Menu {
                        ShareLink(item: summaryText) {
                            Label("แชร์สรุปวันนี้", systemImage: "square.and.arrow.up")
                        }
                        Button {
                            UIPasteboard.general.string = summaryText
                            store.notify("คัดลอกสรุปส่ง LINE แล้ว")
                        } label: {
                            Label("คัดลอกสรุปส่ง LINE", systemImage: "doc.on.doc")
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.subheadline.weight(.semibold))
                            .frame(width: 32, height: 32)
                            .background(Circle().fill(KinWhyTheme.pillSurface))
                            .foregroundStyle(KinWhyTheme.mutedForeground)
                    }
                    .accessibilityLabel("แชร์หรือคัดลอกสรุป")
                }
            }

            if let balance {
                VStack(spacing: 3) {
                    Text(NutritionEngine.scoreWord(balance.score))
                        .font(.headline.weight(.bold))
                        .foregroundStyle(KinWhyTheme.foreground)

                    if let countLine = mealCountSummary(main: mainCount, snack: snackCount) {
                        Text(countLine)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(KinWhyTheme.mutedForeground)
                    }
                }
            } else {
                Text("พร้อมบันทึกมื้อแรก")
                    .font(.headline.weight(.bold))
                    .foregroundStyle(KinWhyTheme.foreground)
            }

            HStack(spacing: 0) {
                macroStatColumn("ผัก", actual: balance?.ratio.veg, target: currentProfile.target.veg, color: KinWhyTheme.veg)

                Capsule()
                    .fill(KinWhyTheme.border)
                    .frame(width: 1, height: 28)

                macroStatColumn("แป้ง", actual: balance?.ratio.carb, target: currentProfile.target.carb, color: KinWhyTheme.carb)

                Capsule()
                    .fill(KinWhyTheme.border)
                    .frame(width: 1, height: 28)

                macroStatColumn("โปรตีน", actual: balance?.ratio.protein, target: currentProfile.target.protein, color: KinWhyTheme.protein)
            }
            .padding(.top, 2)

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
        case (true, true): return "\(main) มื้อหลัก · \(snack) ของว่าง"
        case (true, false): return "\(main) มื้อหลัก"
        case (false, true): return "\(snack) ของว่าง"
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
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(KinWhyTheme.mutedForeground)
            }
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Apple Fitness 2x2 Bento Stats Grid

    private func bentoStatsGrid(_ snap: Snapshot) -> some View {
        let columns = [
            GridItem(.flexible(), spacing: 12),
            GridItem(.flexible(), spacing: 12)
        ]

        return VStack(alignment: .leading, spacing: 10) {
            Text("สถิติของคุณ")
                .font(.caption.weight(.semibold))
                .foregroundStyle(KinWhyTheme.mutedForeground)
                .padding(.horizontal, 4)

            LazyVGrid(columns: columns, spacing: 12) {
                scoreTrendBentoCard(snap)
                macroProgressBentoCard(snap)
                streakBentoCard(snap)
                todayPlateBentoCard(snap)
            }
        }
    }

    private func scoreTrendBentoCard(_ snap: Snapshot) -> some View {
        let accent = Color(hex: 0x32ADE6)
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("คะแนน 7 วัน")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(KinWhyTheme.foreground)
                Spacer()
                LucideIcon("bar-chart-2", size: 14)
                    .foregroundStyle(accent)
            }

            VStack(alignment: .leading, spacing: 1) {
                Text("เฉลี่ย")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(KinWhyTheme.mutedForeground)
                Text(snap.avgScore7d.map { "\($0)" } ?? "—")
                    .font(.system(size: 24, weight: .bold, design: .default).monospacedDigit())
                    .foregroundStyle(accent)
            }

            Spacer(minLength: 0)

            miniBarChart(
                values: snap.last7Days.map { (label: $0.label, frac: $0.score.map { Double($0) / 100.0 }) },
                color: accent
            )
        }
        .frame(maxWidth: .infinity, minHeight: 146, alignment: .leading)
        .ceramicCard(cornerRadius: 22, padding: 14)
    }

    private func macroProgressBentoCard(_ snap: Snapshot) -> some View {
        let t = currentProfile.target
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("สัดส่วน 7 วัน")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(KinWhyTheme.foreground)
                Spacer()
                Text(currentProfile.code)
                    .font(.system(size: 10, weight: .bold).monospacedDigit())
                    .foregroundStyle(KinWhyTheme.mutedForeground)
            }

            Spacer(minLength: 0)

            VStack(spacing: 9) {
                targetBarRow(label: "ผัก", actual: snap.avgVeg7d, target: t.veg, color: KinWhyTheme.veg)
                targetBarRow(label: "แป้ง", actual: snap.avgCarb7d, target: t.carb, color: KinWhyTheme.carb)
                targetBarRow(label: "โปรตีน", actual: snap.avgProt7d, target: t.protein, color: KinWhyTheme.protein)
            }

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, minHeight: 146, alignment: .leading)
        .ceramicCard(cornerRadius: 22, padding: 14)
    }

    private func targetBarRow(label: String, actual: Int?, target: Double, color: Color) -> some View {
        let tInt = max(1, Int(target.rounded()))
        let fillFrac: Double = actual.map { min(1.0, max(0.06, Double($0) / Double(tInt))) } ?? 0

        return VStack(spacing: 4) {
            HStack {
                HStack(spacing: 5) {
                    Circle()
                        .fill(color)
                        .frame(width: 6, height: 6)
                    Text(label)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(KinWhyTheme.foreground)
                }
                Spacer()
                Text(actual.map { "\($0)/\(tInt)%" } ?? "—/\(tInt)%")
                    .font(.system(size: 10, weight: .semibold).monospacedDigit())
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

    private func streakBentoCard(_ snap: Snapshot) -> some View {
        let accent = Color(hex: 0xFF9F0A)
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("ต่อเนื่อง")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(KinWhyTheme.foreground)
                Spacer()
                LucideIcon("flame", size: 14)
                    .foregroundStyle(accent)
            }

            VStack(alignment: .leading, spacing: 1) {
                Text("บันทึกอาหาร")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(KinWhyTheme.mutedForeground)
                Text("\(snap.streakDays) วัน")
                    .font(.system(size: 24, weight: .bold, design: .default).monospacedDigit())
                    .foregroundStyle(accent)
            }

            Spacer(minLength: 0)

            HStack(spacing: 4) {
                ForEach(snap.last7Days) { day in
                    VStack(spacing: 4) {
                        ZStack {
                            Circle()
                                .fill(day.hasMeal ? accent.opacity(0.24) : KinWhyTheme.surfaceTrack)
                                .frame(width: 18, height: 18)
                            if day.hasMeal {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 8, weight: .bold))
                                    .foregroundStyle(accent)
                            }
                        }
                        Text(day.label)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(KinWhyTheme.mutedForeground)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: 146, alignment: .leading)
        .ceramicCard(cornerRadius: 22, padding: 14)
    }

    private func todayPlateBentoCard(_ snap: Snapshot) -> some View {
        let displayRatio = snap.balance?.ratio ?? currentProfile.target
        let hasMeals = !snap.chronological.isEmpty

        return Button {
            if hasMeals {
                storyLaunch = StoryLaunch(
                    ownerPatientId: nil,
                    ownerTitle: "ของฉัน",
                    link: nil,
                    fallbackIndex: 0,
                    mealIds: snap.chronological.map(\.id)
                )
            } else {
                onTriggerCapture()
            }
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("จานวันนี้ \(currentProfile.code)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(KinWhyTheme.foreground)
                    Spacer()
                    LucideIcon(hasMeals ? "play" : "plus", size: 13)
                        .foregroundStyle(KinWhyTheme.primary)
                }

                Spacer(minLength: 0)

                HStack(spacing: 10) {
                    PlateChartView(ratio: displayRatio, size: 54)
                        .opacity(snap.balance != nil ? 1.0 : 0.45)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(hasMeals ? "\(snap.chronological.count) มื้อ" : "เริ่มบันทึก")
                            .font(.system(size: 17, weight: .bold, design: .default).monospacedDigit())
                            .foregroundStyle(KinWhyTheme.foreground)
                        Text(hasMeals ? "แตะดูสตอรี่" : "ถ่ายภาพจาน")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(KinWhyTheme.primary)
                    }
                }

                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, minHeight: 146, alignment: .leading)
            .ceramicCard(cornerRadius: 22, padding: 14)
            .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(PressableStyle(scale: 0.96))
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
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(KinWhyTheme.mutedForeground)
                }
                .frame(maxWidth: .infinity)
            }
        }
    }

    // MARK: - Thai Date Formatters

    private static let buddhistCalendar = Calendar(identifier: .buddhist)
    private static let shortMonthsTh = ["ม.ค.", "ก.พ.", "มี.ค.", "เม.ย.", "พ.ค.", "มิ.ย.", "ก.ค.", "ส.ค.", "ก.ย.", "ต.ค.", "พ.ย.", "ธ.ค."]
    private static let fullMonthsTh = ["มกราคม", "กุมภาพันธ์", "มีนาคม", "เมษายน", "พฤษภาคม", "มิถุนายน", "กรกฎาคม", "สิงหาคม", "กันยายน", "ตุลาคม", "พฤศจิกายน", "ธันวาคม"]

    static func shortDateTh(_ date: Date) -> String {
        let comps = Calendar.current.dateComponents([.day, .month], from: date)
        let idx = max(0, min(11, (comps.month ?? 1) - 1))
        return "\(comps.day ?? 1) \(shortMonthsTh[idx])"
    }

    static func fullDateTh(_ date: Date) -> String {
        let comps = buddhistCalendar.dateComponents([.day, .month, .year], from: date)
        let idx = max(0, min(11, (comps.month ?? 1) - 1))
        return "\(comps.day ?? 1) \(fullMonthsTh[idx]) \(comps.year ?? 2569)"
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
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 22, style: .continuous)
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
                                        withAnimation(.easeInOut(duration: 0.18)) {
                                            currentIndex = max(0, safeIndex - 1)
                                        }
                                    }

                                Color.clear
                                    .frame(width: geo.size.width * 0.65)
                                    .contentShape(Rectangle())
                                    .onTapGesture {
                                        if safeIndex < meals.count - 1 {
                                            withAnimation(.easeInOut(duration: 0.18)) {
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
                                withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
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
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(Color(hex: 0x34D399))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(Capsule().fill(Color.white.opacity(0.14)))
                            .lineLimit(1)
                    }
                    Text(timeString(meal.createdAt))
                        .font(.caption2.weight(.medium).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.78))
                    Text(meal.mealType == .main_meal ? "มื้อหลัก" : "ของว่าง")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.9))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.white.opacity(0.18)))
                }
                Text("มื้อที่ \(safeIndex + 1) จาก \(count)")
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
                            macroBadge("ผัก", icon: KinWhyTheme.vegIcon, val: meal.ratio.veg, color: KinWhyTheme.veg)
                            macroBadge("แป้ง", icon: KinWhyTheme.carbIcon, val: meal.ratio.carb, color: KinWhyTheme.carb)
                            macroBadge("โปรตีน", icon: KinWhyTheme.proteinIcon, val: meal.ratio.protein, color: KinWhyTheme.protein)
                        }
                    } else {
                        Text(meal.status == .analyzing ? "กำลังวิเคราะห์ภาพ..." : "ปัดขึ้นหรือแตะรายละเอียด")
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.75))
                    }
                }

                Spacer()

                Button {
                    detailMeal = meal
                } label: {
                    Text("รายละเอียด")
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
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .fill(Color(hex: 0x161618).opacity(0.55))
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(KinWhyTheme.specularStroke, lineWidth: 1)
        )
    }

    private func macroBadge(_ name: String, icon: String, val: Double, color: Color) -> some View {
        HStack(spacing: 4) {
            LucideIcon(icon, size: 11)
                .foregroundStyle(color)
            Text("\(name) \(Int(val.rounded()))%")
                .font(.system(size: 11, weight: .semibold).monospacedDigit())
                .foregroundStyle(.white.opacity(0.92))
        }
    }

    private func storyTitle(_ meal: StoredMeal) -> String {
        switch meal.status {
        case .analyzing: return "กำลังวิเคราะห์..."
        case .error: return "วิเคราะห์ไม่สำเร็จ"
        case .done:
            if !meal.isFood { return "ไม่พบอาหาร" }
            if let name = meal.name, !name.isEmpty { return name }
            if meal.hasRatio { return NutritionEngine.plateSummaryTitle(meal.ratio) }
            return "ผลไม้ / เครื่องดื่ม"
        }
    }

    private static let storyTimeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "HH:mm น."
        return df
    }()

    private func timeString(_ date: Date) -> String {
        Self.storyTimeFormatter.string(from: date)
    }
}
