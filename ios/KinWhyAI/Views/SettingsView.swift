import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var store: AppStore
    var onTriggerCapture: (() -> Void)? = nil

    @State private var showSettingsSheet = false
    @State private var showAuthSheet = false
    @State private var activeHighlight: ProfileHighlight = .all

    private enum ProfileHighlight: String, CaseIterable, Identifiable {
        case all
        case balanced
        case veg
        case protein
        case snack

        var id: String { rawValue }

        var title: String {
            switch self {
            case .all: return "ทั้งหมด"
            case .balanced: return "ครบ 3 หมวด"
            case .veg: return "เน้นผัก"
            case .protein: return "โปรตีน"
            case .snack: return "ของว่าง"
            }
        }

        var icon: String {
            switch self {
            case .all: return "layout-grid"
            case .balanced: return "sparkles"
            case .veg: return "leaf"
            case .protein: return "drumstick"
            case .snack: return "coffee"
            }
        }

        var color: Color {
            switch self {
            case .all: return KinWhyTheme.foreground
            case .balanced: return KinWhyTheme.primary
            case .veg: return KinWhyTheme.veg
            case .protein: return KinWhyTheme.protein
            case .snack: return KinWhyTheme.carb
            }
        }
    }

    private struct ProfileSnapshot {
        let foodMeals: [StoredMeal]
        let filteredMeals: [StoredMeal]
        let lifetimeAvgScore: Int?
        let activeDaysCount: Int
        let todaySummary: String?
    }

    private var profile: PlateProfile {
        NutritionEngine.getProfile(store.profileId)
    }

    private func makeSnapshot() -> ProfileSnapshot {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())

        let foodMeals = store.meals
            .filter { $0.status == .done && $0.isFood }
            .sorted { $0.createdAt > $1.createdAt }

        let grouped = Dictionary(grouping: foodMeals) { cal.startOfDay(for: $0.createdAt) }
        let activeDaysCount = grouped.keys.count

        var allDayScores: [Int] = []
        for (_, dayMeals) in grouped {
            let scored = dayMeals.filter { $0.hasRatio }
            if let bal = NutritionEngine.dailyBalance(
                meals: scored.map { DailyMealInput(ratio: $0.ratio, weight: $0.mealWeight, mealType: $0.mealType) },
                profile: store.profileId
            ) {
                allDayScores.append(bal.score)
            }
        }
        let lifetimeAvgScore = allDayScores.isEmpty
            ? nil
            : Int((Double(allDayScores.reduce(0, +)) / Double(allDayScores.count)).rounded())

        var todaySummary: String? = nil
        let todayScored = (grouped[today] ?? []).filter { $0.hasRatio }
        if let bal = NutritionEngine.dailyBalance(
            meals: todayScored.map { DailyMealInput(ratio: $0.ratio, weight: $0.mealWeight, mealType: $0.mealType) },
            profile: store.profileId
        ) {
            let main = todayScored.filter { $0.mealWeight >= 0.8 }.count
            todaySummary = NutritionEngine.formatCaregiverSummary(
                dateText: TodayView.fullDateTh(today),
                balance: bal,
                mainCount: main,
                snackCount: todayScored.count - main,
                profile: store.profileId
            )
        }

        let filtered: [StoredMeal]
        switch activeHighlight {
        case .all:
            filtered = foodMeals
        case .balanced:
            filtered = foodMeals.filter { $0.hasRatio && NutritionEngine.dominantGroup($0.ratio) == "balanced" }
        case .veg:
            filtered = foodMeals.filter { $0.hasRatio && NutritionEngine.dominantGroup($0.ratio) == "veg" }
        case .protein:
            filtered = foodMeals.filter { $0.hasRatio && NutritionEngine.dominantGroup($0.ratio) == "protein" }
        case .snack:
            filtered = foodMeals.filter { $0.mealType != .main_meal }
        }

        return ProfileSnapshot(
            foodMeals: foodMeals,
            filteredMeals: filtered,
            lifetimeAvgScore: lifetimeAvgScore,
            activeDaysCount: activeDaysCount,
            todaySummary: todaySummary
        )
    }

    var body: some View {
        let snap = makeSnapshot()

        return NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    topBar
                        .padding(.horizontal, 18)

                    profileHeader(snap)
                        .padding(.horizontal, 18)

                    bioPill
                        .padding(.horizontal, 18)

                    actionButtonsRow(snap)
                        .padding(.horizontal, 18)

                    highlightsRow
                        .padding(.top, 2)

                    gridTabDivider

                    photoGrid(snap.filteredMeals)
                }
                .padding(.top, 10)
                .padding(.bottom, 112)
            }
            .background(KinWhyBackdrop())
            .navigationBarHidden(true)
            .refreshable {
                await store.refreshMeals()
            }
            .sheet(isPresented: $showSettingsSheet) {
                SettingsSheetView(showAuthSheet: $showAuthSheet)
            }
            .sheet(isPresented: $showAuthSheet) {
                AuthSheetView()
            }
        }
    }

    // MARK: - IG Top Bar

    private var topBar: some View {
        let handle = store.supabase.session.map { String($0.email.split(separator: "@").first ?? "kinwhy_user") } ?? "kinwhy_member"

        return HStack {
            Button {
                onTriggerCapture?()
            } label: {
                LucideIcon("plus", size: 18)
                    .foregroundStyle(KinWhyTheme.foreground)
                    .frame(width: 36, height: 36)
            }
            .buttonStyle(PressableStyle(scale: 0.9))

            Spacer()

            Button {
                showAuthSheet = true
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: store.supabase.session != nil ? "lock.fill" : "person.crop.circle")
                        .font(.caption.weight(.semibold))
                    Text(handle)
                        .font(.system(size: 16, weight: .bold, design: .rounded))
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .bold))
                }
                .foregroundStyle(KinWhyTheme.foreground)
            }
            .buttonStyle(.plain)

            Spacer()

            Button {
                showSettingsSheet = true
            } label: {
                LucideIcon("menu", size: 19)
                    .foregroundStyle(KinWhyTheme.foreground)
                    .frame(width: 36, height: 36)
            }
            .buttonStyle(PressableStyle(scale: 0.9))
            .accessibilityLabel("ตั้งค่า")
        }
    }

    // MARK: - IG Avatar + 3 Stat Columns

    private func profileHeader(_ snap: ProfileSnapshot) -> some View {
        let displayName = store.supabase.session.map { String($0.email.split(separator: "@").first ?? "สมาชิก KinWhy") } ?? "โหมดผู้มาเยือน"

        return HStack(spacing: 18) {
            Button {
                showAuthSheet = true
            } label: {
                ZStack {
                    if let session = store.supabase.session {
                        Circle()
                            .fill(
                                LinearGradient(
                                    colors: [Color(hex: 0x27A96A), KinWhyTheme.primary],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .frame(width: 82, height: 82)
                        Text(String(session.email.prefix(1)).uppercased())
                            .font(.system(size: 32, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                    } else {
                        Circle()
                            .fill(KinWhyTheme.pillSurface)
                            .frame(width: 82, height: 82)
                            .overlay(Circle().stroke(KinWhyTheme.specularStroke, lineWidth: 1.5))
                        Image(systemName: "person.fill")
                            .font(.system(size: 34, weight: .medium))
                            .foregroundStyle(KinWhyTheme.primary)
                    }
                }
            }
            .buttonStyle(PressableStyle(scale: 0.94))

            VStack(alignment: .leading, spacing: 10) {
                Text(displayName)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(KinWhyTheme.foreground)
                    .lineLimit(1)

                HStack(spacing: 0) {
                    igStat(value: "\(snap.foodMeals.count)", label: "มื้อทั้งหมด")
                    igStat(value: snap.lifetimeAvgScore.map { "\($0)" } ?? "—", label: "เฉลี่ยรวม")
                    igStat(value: "\(snap.activeDaysCount)", label: "วันที่บันทึก")
                }
            }
        }
    }

    private func igStat(value: String, label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.system(size: 17, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(KinWhyTheme.foreground)
            Text(label)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(KinWhyTheme.mutedForeground)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Bio Pill

    private var bioPill: some View {
        Button {
            showSettingsSheet = true
        } label: {
            HStack(spacing: 6) {
                LucideIcon("leaf", size: 13)
                    .foregroundStyle(KinWhyTheme.primary)
                Text("โปรไฟล์ \(profile.code) · \(profile.shortTh)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(KinWhyTheme.foreground)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .background(Capsule().fill(KinWhyTheme.pillSurface))
            .overlay(Capsule().stroke(KinWhyTheme.specularStroke, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }

    // MARK: - IG Action Buttons Row

    private func actionButtonsRow(_ snap: ProfileSnapshot) -> some View {
        HStack(spacing: 8) {
            Button {
                showSettingsSheet = true
            } label: {
                Text("ตั้งค่าโปรไฟล์")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(KinWhyTheme.foreground)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                    .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(KinWhyTheme.pillSurface))
                    .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).stroke(KinWhyTheme.border, lineWidth: 1))
            }
            .buttonStyle(PressableStyle(scale: 0.96))

            if let summary = snap.todaySummary {
                ShareLink(item: summary) {
                    Text("แชร์สรุปวันนี้")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(KinWhyTheme.foreground)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(KinWhyTheme.pillSurface))
                        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).stroke(KinWhyTheme.border, lineWidth: 1))
                }
            } else {
                Button {
                    store.notify("บันทึกมื้อแรกของวันนี้เพื่อสร้างสรุปแชร์")
                } label: {
                    Text("แชร์สรุปวันนี้")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(KinWhyTheme.mutedForeground)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.white.opacity(0.05)))
                        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).stroke(KinWhyTheme.border, lineWidth: 1))
                }
                .buttonStyle(PressableStyle(scale: 0.96))
            }

            Button {
                showSettingsSheet = true
            } label: {
                LucideIcon("user-plus", size: 15)
                    .foregroundStyle(KinWhyTheme.foreground)
                    .frame(width: 36, height: 34)
                    .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(KinWhyTheme.pillSurface))
                    .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).stroke(KinWhyTheme.border, lineWidth: 1))
            }
            .buttonStyle(PressableStyle(scale: 0.94))
        }
    }

    // MARK: - IG Highlights Filter Row

    private var highlightsRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 14) {
                ForEach(ProfileHighlight.allCases) { item in
                    let active = activeHighlight == item
                    Button {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                            activeHighlight = item
                        }
                    } label: {
                        VStack(spacing: 6) {
                            ZStack {
                                Circle()
                                    .stroke(
                                        active ? KinWhyTheme.primary : KinWhyTheme.border,
                                        lineWidth: active ? 2.2 : 1.2
                                    )
                                    .frame(width: 64, height: 64)

                                Circle()
                                    .fill(active ? KinWhyTheme.accent : KinWhyTheme.pillSurface)
                                    .frame(width: 56, height: 56)

                                LucideIcon(item.icon, size: 20)
                                    .foregroundStyle(active ? KinWhyTheme.primary : KinWhyTheme.mutedForeground)
                            }

                            Text(item.title)
                                .font(.system(size: 11, weight: active ? .bold : .medium))
                                .foregroundStyle(active ? KinWhyTheme.foreground : KinWhyTheme.mutedForeground)
                                .lineLimit(1)
                        }
                        .frame(width: 66)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PressableStyle(scale: 0.92))
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 2)
        }
    }

    // MARK: - IG Grid Tab Bar & 3-Column Photo Grid

    private var gridTabDivider: some View {
        VStack(spacing: 0) {
            LucideIcon("layout-grid", size: 18)
                .foregroundStyle(KinWhyTheme.foreground)
                .padding(.vertical, 10)
            Rectangle()
                .fill(KinWhyTheme.foreground)
                .frame(width: 72, height: 1.8)
            Divider()
        }
    }

    private func photoGrid(_ meals: [StoredMeal]) -> some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 2), count: 3)

        return Group {
            if meals.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "photo.on.rectangle.angled")
                        .font(.system(size: 34))
                        .foregroundStyle(KinWhyTheme.mutedForeground.opacity(0.55))
                    Text("ยังไม่มีภาพอาหารในหมวดนี้")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(KinWhyTheme.foreground)
                    Text("กดปุ่มกล้องด้านล่างเพื่อบันทึกมื้ออาหาร")
                        .font(.caption)
                        .foregroundStyle(KinWhyTheme.mutedForeground)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 48)
                .padding(.horizontal, 20)
            } else {
                LazyVGrid(columns: columns, spacing: 2) {
                    ForEach(meals) { meal in
                        Button {
                            store.selectedMealForDetail = meal
                        } label: {
                            Color.clear
                                .aspectRatio(1, contentMode: .fit)
                                .overlay {
                                    GeometryReader { geo in
                                        MealMediaImage(
                                            localFileName: meal.photoFileName,
                                            remotePath: meal.photoPath,
                                            contentMode: .fill
                                        )
                                        .frame(width: geo.size.width, height: geo.size.height)
                                        .clipped()
                                    }
                                }
                                .clipped()
                                .overlay(alignment: .topTrailing) {
                                    if meal.hasRatio {
                                        Circle()
                                            .fill(groupColor(meal.ratio))
                                            .frame(width: 9, height: 9)
                                            .overlay(Circle().stroke(Color.black, lineWidth: 1.5))
                                            .padding(6)
                                    }
                                }
                                .overlay(alignment: .bottomLeading) {
                                    if meal.mealType != .main_meal {
                                        Text("รอง")
                                            .font(.system(size: 9, weight: .bold))
                                            .foregroundStyle(.white)
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 2)
                                            .background(Capsule().fill(.black.opacity(0.55)))
                                            .padding(6)
                                    }
                                }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func groupColor(_ ratio: PlateRatio) -> Color {
        switch NutritionEngine.dominantGroup(ratio) {
        case "veg": return KinWhyTheme.veg
        case "carb": return KinWhyTheme.carb
        case "protein": return KinWhyTheme.protein
        default: return KinWhyTheme.primary
        }
    }
}

// MARK: - Settings Sheet (opened from ≡ or ตั้งค่าโปรไฟล์)

private struct SettingsSheetView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    @Binding var showAuthSheet: Bool
    @State private var confirmClearLocal = false

    private var profile: PlateProfile {
        NutritionEngine.getProfile(store.profileId)
    }

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 20) {
                    accountCard
                    profileCard
                    groupedLinksCard
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
            }
            .background(KinWhyBackdrop())
            .navigationTitle("ตั้งค่า")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("เสร็จ") {
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
            .confirmationDialog("ลบประวัติมื้ออาหารทั้งหมดในเครื่อง?", isPresented: $confirmClearLocal, titleVisibility: .visible) {
                Button("ลบทั้งหมด", role: .destructive) {
                    store.clearLocalMeals()
                }
                Button("ยกเลิก", role: .cancel) {}
            }
        }
    }

    private var accountCard: some View {
        Button {
            dismiss()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                showAuthSheet = true
            }
        } label: {
            HStack(spacing: 14) {
                if let session = store.supabase.session {
                    Text(String(session.email.prefix(1)).uppercased())
                        .font(.headline.weight(.bold))
                        .frame(width: 44, height: 44)
                        .background(Circle().fill(KinWhyTheme.primary))
                        .foregroundStyle(.white)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(session.email)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(KinWhyTheme.foreground)
                            .lineLimit(1)
                        Text("ซิงก์ข้อมูลเปิดอยู่")
                            .font(.caption)
                            .foregroundStyle(KinWhyTheme.mutedForeground)
                    }
                } else {
                    Image(systemName: "person.crop.circle.fill")
                        .font(.system(size: 38))
                        .foregroundStyle(KinWhyTheme.primary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("เข้าสู่ระบบ")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(KinWhyTheme.foreground)
                        Text("ซิงก์รูปและมื้ออาหารข้ามเครื่อง")
                            .font(.caption)
                            .foregroundStyle(KinWhyTheme.mutedForeground)
                    }
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(KinWhyTheme.mutedForeground.opacity(0.6))
            }
            .glassPanel(cornerRadius: 24, padding: 16)
            .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        }
        .buttonStyle(PressableStyle(scale: 0.97))
    }

    private var profileCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("โปรไฟล์จาน")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(KinWhyTheme.foreground)
                Spacer()
                Text(profile.labelTh)
                    .font(.caption)
                    .foregroundStyle(KinWhyTheme.mutedForeground)
            }

            Text("ใช้กำหนดเป้าสัดส่วนจานเพื่อคำนวณคะแนนของคุณ")
                .font(.caption)
                .foregroundStyle(KinWhyTheme.mutedForeground)

            ProfilePickerView(selection: store.profileId) { next in
                store.setProfile(next)
            }

            Text("เป้าหมาย ผัก \(NutritionEngine.formatPct(profile.target.veg))% · แป้ง \(NutritionEngine.formatPct(profile.target.carb))% · โปรตีน \(NutritionEngine.formatPct(profile.target.protein))%")
                .font(.caption.monospacedDigit())
                .foregroundStyle(KinWhyTheme.mutedForeground)
        }
        .ceramicCard(cornerRadius: 24, padding: 18)
    }

    private var groupedLinksCard: some View {
        VStack(spacing: 0) {
            NavigationLink {
                CaregiverSettingsView()
            } label: {
                settingsRow(icon: "heart.text.square.fill", iconColor: KinWhyTheme.protein, title: "ครอบครัว / ผู้ดูแล", detail: store.caregiverLinks.isEmpty ? nil : "\(store.caregiverLinks.count)")
            }

            Divider().padding(.leading, 54)

            Button {
                confirmClearLocal = true
            } label: {
                HStack(spacing: 12) {
                    LucideIcon("trash-2", size: 15)
                        .foregroundStyle(store.meals.isEmpty ? KinWhyTheme.mutedForeground : KinWhyTheme.destructive)
                        .frame(width: 30, height: 30)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(KinWhyTheme.pillSurface))
                    Text("ข้อมูลในเครื่อง")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(KinWhyTheme.foreground)
                    Spacer()
                    Text("\(store.meals.count) มื้อ")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(KinWhyTheme.mutedForeground)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 13)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(store.meals.isEmpty)
        }
        .ceramicCard(cornerRadius: 24, padding: 2)
    }

    private func settingsRow(icon: String, iconColor: Color, title: String, detail: String?) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.subheadline)
                .foregroundStyle(iconColor)
                .frame(width: 30, height: 30)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(iconColor.opacity(0.12)))
            Text(title)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(KinWhyTheme.foreground)
            Spacer()
            if let detail {
                Text(detail)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(KinWhyTheme.mutedForeground)
            }
            Image(systemName: "chevron.right")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(KinWhyTheme.mutedForeground.opacity(0.6))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 13)
        .contentShape(Rectangle())
    }
}

// MARK: - Caregiver Sub-view

private struct CaregiverSettingsView: View {
    @EnvironmentObject private var store: AppStore
    @State private var inviteInput = ""

    var body: some View {
        Form {
            if store.supabase.session == nil {
                Section {
                    Text("กรุณาเข้าสู่ระบบในหน้าตั้งค่าก่อนใช้งานโหมดครอบครัว")
                        .font(.subheadline)
                        .foregroundStyle(KinWhyTheme.mutedForeground)
                }
            } else {
                Section("แชร์ให้ครอบครัว / แพทย์") {
                    Button {
                        Task { await store.createInviteCode() }
                    } label: {
                        Label("สร้างรหัสเชิญ 6 หลัก", systemImage: "person.badge.plus")
                    }
                }

                Section("เข้าร่วมเป็นผู้ดูแล") {
                    HStack {
                        TextField("กรอกรหัส 6 หลัก", text: $inviteInput)
                            .textInputAutocapitalization(.characters)
                            .autocorrectionDisabled()
                        Button("เข้าร่วม") {
                            Task {
                                if await store.acceptInviteCode(inviteInput) {
                                    inviteInput = ""
                                }
                            }
                        }
                        .disabled(inviteInput.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }

                if !store.caregiverLinks.isEmpty {
                    Section("รายการที่เชื่อมต่อ") {
                        ForEach(store.caregiverLinks) { link in
                            let isPatient = link.patientId == store.supabase.session?.userId
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(link.inviteCode)
                                        .font(.headline.monospaced())
                                    Text(isPatient ? "คุณแชร์ข้อมูล · \(link.status)" : "คุณเป็นผู้ดูแล · \(link.status)")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button {
                                    UIPasteboard.general.string = link.inviteCode
                                    store.notify("คัดลอกรหัสแล้ว")
                                } label: {
                                    Image(systemName: "doc.on.doc")
                                }
                                .buttonStyle(.borderless)

                                if isPatient {
                                    Button(role: .destructive) {
                                        Task { await store.revokeInviteLink(link.id) }
                                    } label: {
                                        Image(systemName: "trash")
                                    }
                                    .buttonStyle(.borderless)
                                }
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("ครอบครัว / ผู้ดูแล")
        .navigationBarTitleDisplayMode(.inline)
    }
}
