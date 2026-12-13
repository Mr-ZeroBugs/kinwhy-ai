import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var store: AppStore
    var onTriggerCapture: (() -> Void)? = nil

    @State private var showSettingsSheet = false
    @State private var showAuthSheet = false
    @State private var showFollowSheet = false
    @State private var activeHighlight: ProfileHighlight = .all
    @State private var activeTab: OwnProfileTab = .photos
    @Namespace private var ownTabNamespace

    private enum OwnProfileTab {
        case photos
        case overview
    }

    private enum ProfileHighlight: String, CaseIterable, Identifiable {
        case all
        case balanced
        case veg
        case carb
        case protein
        case snack

        var id: String { rawValue }

        func title(_ lang: AppLanguage) -> String {
            switch self {
            case .all: return L10n.t("ทั้งหมด", "All", lang: lang)
            case .balanced: return L10n.t("ครบ 3 หมวด", "Balanced", lang: lang)
            case .veg: return L10n.t("เน้นผัก", "Veggies", lang: lang)
            case .carb: return L10n.t("เน้นแป้ง", "Carbs", lang: lang)
            case .protein: return L10n.t("โปรตีน", "Protein", lang: lang)
            case .snack: return L10n.t("ของว่าง", "Snacks", lang: lang)
            }
        }

        var icon: String {
            switch self {
            case .all: return "layout-grid"
            case .balanced: return "sparkles"
            case .veg: return "leaf"
            case .carb: return "wheat"
            case .protein: return "drumstick"
            case .snack: return "coffee"
            }
        }

        var color: Color {
            switch self {
            case .all: return KinWhyTheme.foreground
            case .balanced: return KinWhyTheme.primary
            case .veg: return KinWhyTheme.veg
            case .carb: return KinWhyTheme.carb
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

        let filtered: [StoredMeal]
        switch activeHighlight {
        case .all:
            filtered = foodMeals
        case .balanced:
            filtered = foodMeals.filter { $0.hasRatio && NutritionEngine.dominantGroup($0.ratio) == "balanced" }
        case .veg:
            filtered = foodMeals.filter { $0.hasRatio && NutritionEngine.dominantGroup($0.ratio) == "veg" }
        case .carb:
            filtered = foodMeals.filter { $0.hasRatio && NutritionEngine.dominantGroup($0.ratio) == "carb" }
        case .protein:
            filtered = foodMeals.filter { $0.hasRatio && NutritionEngine.dominantGroup($0.ratio) == "protein" }
        case .snack:
            filtered = foodMeals.filter { $0.mealType != .main_meal }
        }

        return ProfileSnapshot(
            foodMeals: foodMeals,
            filteredMeals: filtered,
            lifetimeAvgScore: lifetimeAvgScore,
            activeDaysCount: activeDaysCount
        )
    }

    var body: some View {
        let snap = makeSnapshot()

        return NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    topBar
                        .padding(.horizontal, KinWhySpacing.screen)

                    profileHeader(snap)
                        .padding(.horizontal, KinWhySpacing.screen)

                    bioPill
                        .padding(.horizontal, KinWhySpacing.screen)

                    actionButtonsRow
                        .padding(.horizontal, KinWhySpacing.screen)

                    highlightsRow
                        .padding(.top, 2)

                    gridTabDivider

                    if activeTab == .photos {
                        photoGrid(snap.filteredMeals)
                    } else {
                        NutritionOverviewView(
                            meals: snap.foodMeals,
                            profileId: store.profileId,
                            reportTitle: store.currentUserDisplayName,
                            nicknameTag: nil
                        )
                        .padding(.horizontal, KinWhySpacing.screen)
                    }
                }
                .padding(.top, 10)
                .padding(.bottom, 112)
            }
            .background(KinWhyBackdrop())
            .navigationBarHidden(true)
            .refreshable {
                async let m: Void = store.refreshMeals()
                async let p: Void = store.refreshMyProfile()
                _ = await (m, p)
            }
            .sheet(isPresented: $showSettingsSheet) {
                SettingsSheetView(showAuthSheet: $showAuthSheet)
            }
            .sheet(isPresented: $showAuthSheet) {
                AuthSheetView()
            }
            .sheet(isPresented: $showFollowSheet) {
                FollowByCodeSheet(onRequireAuth: {
                    showAuthSheet = true
                })
                .presentationDetents([.medium])
                .presentationDragIndicator(.visible)
            }
        }
    }

    // MARK: - IG Top Bar

    private var topBar: some View {
        let handle = store.currentUserHandle

        return HStack {
            Button {
                onTriggerCapture?()
            } label: {
                LucideIcon("plus", size: 18)
                    .foregroundStyle(KinWhyTheme.foreground)
                    .frame(width: 36, height: 36)
            }
            .buttonStyle(PressableStyle(scale: 0.9))
            .accessibilityLabel(store.t("เพิ่มมื้ออาหาร", "Add meal"))

            Spacer()

            Button {
                showAuthSheet = true
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: store.supabase.session != nil ? "lock.fill" : "person.crop.circle")
                        .font(.caption.weight(.semibold))
                    Text(handle)
                        .kwFont(16, weight: .bold)
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .kwFont(10, weight: .bold, isText: false)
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
            .accessibilityLabel(store.t("ตั้งค่า", "Settings"))
        }
    }

    // MARK: - IG Avatar + 3 Stat Columns

    private func profileHeader(_ snap: ProfileSnapshot) -> some View {
        let displayName = store.currentUserDisplayName

        return HStack(spacing: 18) {
            Button {
                showAuthSheet = true
            } label: {
                ZStack {
                    if store.supabase.session != nil {
                        Circle()
                            .fill(KinWhyTheme.primary)
                            .frame(width: 82, height: 82)
                        Text(store.currentUserAvatarInitial)
                            .kwFont(32, weight: .bold)
                            .foregroundStyle(KinWhyTheme.primaryButtonForeground)
                    } else {
                        Circle()
                            .fill(KinWhyTheme.pillSurface)
                            .frame(width: 82, height: 82)
                        Image(systemName: "person.fill")
                            .kwFont(34, weight: .medium, isText: false)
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
                    igStat(value: "\(snap.foodMeals.count)", label: store.t("มื้อทั้งหมด", "Meals"))
                    igStat(value: snap.lifetimeAvgScore.map { "\($0)%" } ?? "—", label: store.t("เฉลี่ยรวม", "Avg"))
                    igStat(value: "\(snap.activeDaysCount)", label: store.t("วันที่บันทึก", "Days"))
                }
            }
        }
    }

    private func igStat(value: String, label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .kwFont(17, weight: .bold, mono: .digit)
                .foregroundStyle(KinWhyTheme.foreground)
            Text(label)
                .kwFont(11, weight: .medium)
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
                Text(store.language == .en ? "\(profile.code) · \(profile.short(.en))" : "โปรไฟล์ \(profile.code) · \(profile.short(.th))")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(KinWhyTheme.foreground)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .background(Capsule().fill(KinWhyTheme.pillSurface))
        }
        .buttonStyle(.plain)
    }

    // MARK: - IG Action Buttons Row

    private var actionButtonsRow: some View {
        HStack(spacing: 8) {
            Button {
                showSettingsSheet = true
            } label: {
                Text(store.t("ตั้งค่าโปรไฟล์", "Edit Profile"))
                    .font(.caption.weight(.bold))
                    .foregroundStyle(KinWhyTheme.foreground)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                    .background(RoundedRectangle(cornerRadius: KinWhyRadius.chip, style: .continuous).fill(KinWhyTheme.pillSurface))
                    .overlay(RoundedRectangle(cornerRadius: KinWhyRadius.chip, style: .continuous).stroke(KinWhyTheme.border, lineWidth: 1))
            }
            .buttonStyle(PressableStyle(scale: 0.96))

            Button {
                showFollowSheet = true
            } label: {
                LucideIcon("user-plus", size: 15)
                    .foregroundStyle(KinWhyTheme.foreground)
                    .frame(width: 36, height: 34)
                    .background(RoundedRectangle(cornerRadius: KinWhyRadius.chip, style: .continuous).fill(KinWhyTheme.pillSurface))
                    .overlay(RoundedRectangle(cornerRadius: KinWhyRadius.chip, style: .continuous).stroke(KinWhyTheme.border, lineWidth: 1))
            }
            .buttonStyle(PressableStyle(scale: 0.94))
            .accessibilityLabel(store.t("ติดตามผู้อื่นด้วยรหัส", "Follow someone with code"))
        }
    }

    // MARK: - IG Highlights Filter Row

    private var highlightsRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 14) {
                ForEach(ProfileHighlight.allCases) { item in
                    let active = activeHighlight == item
                    Button {
                        withAnimation(KinWhyMotion.snappy) {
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

                            Text(item.title(store.language))
                                .kwFont(11, weight: active ? .bold : .medium)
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
            HStack(spacing: 0) {
                ownTabButton(.photos, icon: "layout-grid", label: store.t("รูปอาหาร", "Meals"))
                ownTabButton(.overview, icon: "bar-chart-2", label: store.t("ภาพรวมสถิติ", "Nutrition Overview"))
            }
            Divider()
        }
    }

    private func ownTabButton(_ tab: OwnProfileTab, icon: String, label: String) -> some View {
        let active = activeTab == tab
        return Button {
            withAnimation(KinWhyMotion.snappy) {
                activeTab = tab
            }
        } label: {
            VStack(spacing: 0) {
                LucideIcon(icon, size: 18)
                    .foregroundStyle(active ? KinWhyTheme.foreground : KinWhyTheme.mutedForeground.opacity(0.6))
                    .padding(.vertical, 10)

                ZStack {
                    Color.clear.frame(height: 1.8)
                    if active {
                        Rectangle()
                            .fill(KinWhyTheme.foreground)
                            .frame(width: 72, height: 1.8)
                            .matchedGeometryEffect(id: "ownTabUnderline", in: ownTabNamespace)
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func photoGrid(_ meals: [StoredMeal]) -> some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 2), count: 3)

        return Group {
            if meals.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "photo.on.rectangle.angled")
                        .font(.system(size: 34))
                        .foregroundStyle(KinWhyTheme.mutedForeground.opacity(0.55))
                    Text(store.t("ยังไม่มีภาพอาหารในหมวดนี้", "No meals in this category"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(KinWhyTheme.foreground)
                    Text(store.t("กดปุ่มกล้องด้านล่างเพื่อบันทึกมื้ออาหาร", "Tap the camera button below to log a meal."))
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
                                            contentMode: .fill,
                                            thumbnailSize: 280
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
                                            .overlay(Circle().stroke(KinWhyTheme.storyGap, lineWidth: 1.5))
                                            .padding(6)
                                    }
                                }
                                .overlay(alignment: .bottomLeading) {
                                    if meal.mealType != .main_meal {
                                        Text(store.t("รอง", "Snack"))
                                            .kwFont(9, weight: .bold)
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
    @State private var confirmDeleteAccount = false
    @State private var isDeletingAccount = false
    @State private var showEditMyNameAlert = false
    @State private var myNameDraft = ""
    @Namespace private var themeNamespace
    @Namespace private var langNamespace

    private var profile: PlateProfile {
        NutritionEngine.getProfile(store.profileId)
    }

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    accountCard
                    preferencesCard
                    groupedLinksCard
                    medicalDisclaimer
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
            }
            .background(KinWhyBackdrop())
            .navigationTitle(store.t("ตั้งค่า", "Settings"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(store.t("เสร็จ", "Done")) {
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
            .confirmationDialog(store.t("ลบบัญชีถาวร?", "Delete account permanently?"), isPresented: $confirmDeleteAccount, titleVisibility: .visible) {
                Button(store.t("ลบบัญชีและข้อมูลทั้งหมด", "Delete account & all data"), role: .destructive) {
                    isDeletingAccount = true
                    Task {
                        let ok = await store.deleteMyAccount()
                        isDeletingAccount = false
                        if ok {
                            KinWhyHaptics.success()
                            dismiss()
                        } else {
                            KinWhyHaptics.warning()
                        }
                    }
                }
                Button(store.t("ยกเลิก", "Cancel"), role: .cancel) {}
            } message: {
                Text(store.t("โปรไฟล์ มื้ออาหาร รูปภาพ และการเชื่อมต่อผู้ดูแลของบัญชีนี้จะถูกลบถาวร และกู้คืนไม่ได้", "Your profile, meals, photos, and caregiver links will be permanently deleted and cannot be recovered."))
            }
            .confirmationDialog(store.t("ลบประวัติมื้ออาหารทั้งหมดในเครื่อง?", "Delete all local meal history?"), isPresented: $confirmClearLocal, titleVisibility: .visible) {
                Button(store.t("ลบทั้งหมด", "Delete All"), role: .destructive) {
                    store.clearLocalMeals()
                }
                Button(store.t("ยกเลิก", "Cancel"), role: .cancel) {}
            }
            .alert(store.t("เปลี่ยนชื่อแสดงผล", "Edit Display Name"), isPresented: $showEditMyNameAlert) {
                TextField(store.t("เช่น คุณสมชาย, แม่แดง", "e.g. Alex, Mom"), text: $myNameDraft)
                Button(store.t("บันทึก", "Save")) {
                    Task { await store.updateMyDisplayName(myNameDraft) }
                }
                Button(store.t("ยกเลิก", "Cancel"), role: .cancel) {}
            } message: {
                Text(store.t("ชื่อนี้จะแสดงบนโปรไฟล์ของคุณและให้ครอบครัว/ผู้ดูแลเห็น", "This name appears on your profile and for family/caregivers."))
            }
        }
        .preferredColorScheme(store.themeMode.colorScheme)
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
                    Text(store.currentUserAvatarInitial)
                        .font(.headline.weight(.bold))
                        .frame(width: 44, height: 44)
                        .background(Circle().fill(KinWhyTheme.primary))
                        .foregroundStyle(KinWhyTheme.primaryButtonForeground)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(store.currentUserDisplayName)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(KinWhyTheme.foreground)
                            .lineLimit(1)
                        Text("\(session.email) · \(store.t("ซิงก์เปิดอยู่", "Sync on"))")
                            .font(.caption)
                            .foregroundStyle(KinWhyTheme.mutedForeground)
                            .lineLimit(1)
                    }
                } else {
                    Image(systemName: "person.crop.circle.fill")
                        .font(.system(size: 38))
                        .foregroundStyle(KinWhyTheme.primary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(store.t("เข้าสู่ระบบ", "Sign In"))
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(KinWhyTheme.foreground)
                        Text(store.t("ซิงก์รูปและมื้ออาหารข้ามเครื่อง", "Sync photos and meals across devices"))
                            .font(.caption)
                            .foregroundStyle(KinWhyTheme.mutedForeground)
                    }
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(KinWhyTheme.mutedForeground.opacity(0.6))
            }
            .glassPanel(cornerRadius: KinWhyRadius.hero, padding: 16)
            .contentShape(RoundedRectangle(cornerRadius: KinWhyRadius.hero, style: .continuous))
        }
        .buttonStyle(PressableStyle(scale: 0.97))
    }

    private var preferencesCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Theme
            HStack(spacing: 12) {
                Text(store.t("ธีม", "Theme"))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(KinWhyTheme.foreground)

                Spacer()

                HStack(spacing: 3) {
                    ForEach(AppThemeMode.allCases) { mode in
                        let active = store.themeMode == mode
                        Button {
                            withAnimation(KinWhyMotion.snappy) {
                                store.setThemeMode(mode)
                            }
                        } label: {
                            Text(mode.label(store.language))
                                .font(.caption.weight(.bold))
                                .padding(.horizontal, 11)
                                .padding(.vertical, 6)
                                .background {
                                    if active {
                                        Capsule(style: .continuous)
                                            .fill(KinWhyTheme.selectedPillSurface)
                                            .matchedGeometryEffect(id: "activeThemePill", in: themeNamespace)
                                    }
                                }
                                .foregroundStyle(active ? KinWhyTheme.primary : KinWhyTheme.mutedForeground)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(3)
                .background(Capsule(style: .continuous).fill(KinWhyTheme.pillSurface))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 13)

            Divider()

            // Language
            HStack(spacing: 12) {
                Text(store.t("ภาษา", "Language"))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(KinWhyTheme.foreground)

                Spacer()

                HStack(spacing: 3) {
                    ForEach(AppLanguage.allCases) { opt in
                        let active = store.language == opt
                        Button {
                            KinWhyHaptics.select()
                            withAnimation(KinWhyMotion.snappy) {
                                store.setLanguage(opt)
                            }
                        } label: {
                            Text(opt.shortLabel)
                                .font(.caption.weight(.bold))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background {
                                    if active {
                                        Capsule(style: .continuous)
                                            .fill(KinWhyTheme.selectedPillSurface)
                                            .matchedGeometryEffect(id: "activeLangPill", in: langNamespace)
                                    }
                                }
                                .foregroundStyle(active ? KinWhyTheme.primary : KinWhyTheme.mutedForeground)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(3)
                .background(Capsule(style: .continuous).fill(KinWhyTheme.pillSurface))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 13)

            Divider()

            // Plate Profile
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(store.t("โปรไฟล์จาน", "Plate Profile"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(KinWhyTheme.foreground)
                    Spacer()
                    Text("\(store.t("ผัก", "Veg")) \(NutritionEngine.formatPct(profile.target.veg)) · \(store.t("แป้ง", "Carbs")) \(NutritionEngine.formatPct(profile.target.carb)) · \(store.t("โปรตีน", "Protein")) \(NutritionEngine.formatPct(profile.target.protein))%")
                        .kwFont(11, weight: .medium, mono: .digit)
                        .foregroundStyle(KinWhyTheme.mutedForeground)
                }

                ProfilePickerView(selection: store.profileId) { next in
                    store.setProfile(next)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)

            Divider()

            // On-Device AI
            Toggle(isOn: Binding(
                get: { store.preferOnDeviceOnly },
                set: { store.setPreferOnDeviceOnly($0) }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("On-Device AI")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(KinWhyTheme.foreground)
                    Text(store.t("ประมวลผลบนเครื่อง", "Run AI locally on device"))
                        .font(.caption)
                        .foregroundStyle(KinWhyTheme.mutedForeground)
                }
            }
            .tint(KinWhyTheme.brand)
            .padding(.horizontal, 16)
            .padding(.vertical, 13)
        }
        .ceramicCard(cornerRadius: KinWhyRadius.hero, padding: 2)
    }

    private var groupedLinksCard: some View {
        VStack(spacing: 0) {
            Button {
                myNameDraft = store.myDisplayName.isEmpty
                    ? (store.supabase.session != nil ? store.currentUserDisplayName : "")
                    : store.myDisplayName
                showEditMyNameAlert = true
            } label: {
                settingsRow(icon: "pencil", iconColor: KinWhyTheme.foreground, title: store.t("เปลี่ยนชื่อแสดงผล", "Edit display name"), detail: store.currentUserDisplayName)
            }
            .buttonStyle(.plain)

            Divider().padding(.leading, 54)

            NavigationLink {
                CaregiverSettingsView()
            } label: {
                settingsRow(icon: "heart.text.square.fill", iconColor: KinWhyTheme.protein, title: store.t("ครอบครัว / ผู้ดูแล", "Family / Caregivers"), detail: store.caregiverLinks.isEmpty ? nil : "\(store.caregiverLinks.count)")
            }

            Divider().padding(.leading, 54)

            Button {
                confirmClearLocal = true
            } label: {
                HStack(spacing: 12) {
                    LucideIcon("trash-2", size: 15)
                        .foregroundStyle(store.meals.isEmpty ? KinWhyTheme.mutedForeground : KinWhyTheme.destructive)
                        .frame(width: 30, height: 30)
                        .background(RoundedRectangle(cornerRadius: KinWhyRadius.chip, style: .continuous).fill(KinWhyTheme.pillSurface))
                    Text(store.t("ข้อมูลในเครื่อง", "On-device data"))
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(KinWhyTheme.foreground)
                    Spacer()
                    Text(store.t("\(store.meals.count) มื้อ", "\(store.meals.count) meals"))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(KinWhyTheme.mutedForeground)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 13)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(store.meals.isEmpty)

            if store.supabase.session != nil {
                Divider().padding(.leading, 54)

                Button {
                    KinWhyHaptics.warning()
                    confirmDeleteAccount = true
                } label: {
                    HStack(spacing: 12) {
                        LucideIcon("user", size: 15)
                            .foregroundStyle(KinWhyTheme.destructive)
                            .frame(width: 30, height: 30)
                            .background(RoundedRectangle(cornerRadius: KinWhyRadius.chip, style: .continuous).fill(KinWhyTheme.pillSurface))
                        Text(store.t("ลบบัญชี", "Delete account"))
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(KinWhyTheme.destructive)
                        Spacer()
                        if isDeletingAccount {
                            ProgressView()
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 13)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(isDeletingAccount)
                .accessibilityHint(store.t("ลบบัญชีและข้อมูลบนเซิร์ฟเวอร์อย่างถาวร", "Permanently deletes your account and cloud data."))
            }
        }
        .ceramicCard(cornerRadius: KinWhyRadius.hero, padding: 2)
    }

    private var medicalDisclaimer: some View {
        Text(store.t("ใช้ติดตามสัดส่วนอาหารทั่วไป ไม่ใช่คำแนะนำทางการแพทย์", "For general nutrition tracking only, not medical advice."))
            .font(.caption2)
            .foregroundStyle(KinWhyTheme.mutedForeground)
            .frame(maxWidth: .infinity)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 4)
    }

    private func settingsRow(icon: String, iconColor: Color, title: String, detail: String?) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.subheadline)
                .foregroundStyle(iconColor)
                .frame(width: 30, height: 30)
                .background(RoundedRectangle(cornerRadius: KinWhyRadius.chip, style: .continuous).fill(iconColor.opacity(0.12)))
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
    @State private var linkToRevoke: CaregiverLink? = nil

    var body: some View {
        Form {
            if store.supabase.session == nil {
                Section {
                    Text(store.t("กรุณาเข้าสู่ระบบในหน้าตั้งค่าก่อนใช้งานโหมดครอบครัว", "Please sign in from Settings to use Family mode."))
                        .font(.subheadline)
                        .foregroundStyle(KinWhyTheme.mutedForeground)
                }
            } else {
                Section(store.t("แชร์ให้ครอบครัว / แพทย์", "Share with family / doctor")) {
                    if let pending = store.pendingOutgoingInvite {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(store.t("รหัสเชิญที่รอใช้งาน", "Pending invite code"))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Text(pending.inviteCode)
                                    .font(.headline.monospaced())
                            }
                            Spacer()
                            Button {
                                UIPasteboard.general.string = pending.inviteCode
                                store.notify(store.t("คัดลอกรหัส \(pending.inviteCode) แล้ว", "Copied code \(pending.inviteCode)"))
                            } label: {
                                Image(systemName: "doc.on.doc")
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel(store.t("คัดลอกรหัสเชิญ", "Copy invite code"))
                        }
                    } else {
                        Button {
                            Task { await store.createInviteCode() }
                        } label: {
                            Label(store.t("สร้างรหัสเชิญ 6 หลัก", "Create 6-digit invite code"), systemImage: "person.badge.plus")
                        }
                    }
                }

                Section(store.t("เข้าร่วมเป็นผู้ดูแล", "Join as caregiver")) {
                    HStack {
                        TextField(store.t("กรอกรหัส 6 หลัก", "Enter 6-digit code"), text: $inviteInput)
                            .textInputAutocapitalization(.characters)
                            .autocorrectionDisabled()
                        Button(store.t("เข้าร่วม", "Join")) {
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
                    Section(store.t("รายการที่เชื่อมต่อ", "Connected links")) {
                        ForEach(Array(store.caregiverLinks.enumerated()), id: \.element.id) { idx, link in
                            let isPatient = link.patientId == store.supabase.session?.userId
                            if !isPatient && link.status == "active" {
                                NavigationLink {
                                    PatientProfileView(link: link, fallbackIndex: idx, showDismissButton: false)
                                } label: {
                                    VStack(alignment: .leading, spacing: 3) {
                                        HStack(spacing: 6) {
                                            Text(store.patientRealName(for: link, index: idx))
                                                .font(.subheadline.weight(.semibold))
                                            if let tag = store.patientNicknameTag(for: link.patientId) {
                                                Text(tag)
                                                    .kwFont(11, weight: .semibold)
                                                    .foregroundStyle(KinWhyTheme.primary)
                                                    .padding(.horizontal, 7)
                                                    .padding(.vertical, 2)
                                                    .background(Capsule().fill(KinWhyTheme.accent))
                                            }
                                        }
                                        Text(store.t("รหัส \(link.inviteCode) · แตะเพื่อดูสถิติและมื้ออาหาร", "Code \(link.inviteCode) · Tap to view stats & meals"))
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            } else {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(link.inviteCode)
                                            .font(.headline.monospaced())
                                        Text(
                                            isPatient
                                                ? store.t("คุณแชร์ข้อมูล · \(link.status)", "Sharing · \(link.status)")
                                                : store.t("คุณเป็นผู้ดูแล · \(link.status)", "Caregiver · \(link.status)")
                                        )
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Button {
                                        UIPasteboard.general.string = link.inviteCode
                                        store.notify(store.t("คัดลอกรหัสแล้ว", "Code copied"))
                                    } label: {
                                        Image(systemName: "doc.on.doc")
                                    }
                                    .buttonStyle(.borderless)
                                    .accessibilityLabel(store.t("คัดลอกรหัสเชิญ", "Copy invite code"))

                                    if isPatient {
                                        Button(role: .destructive) {
                                            linkToRevoke = link
                                        } label: {
                                            Image(systemName: "trash")
                                        }
                                        .buttonStyle(.borderless)
                                        .accessibilityLabel(store.t("ยกเลิกการเชื่อมต่อ", "Remove connection"))
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle(store.t("ครอบครัว / ผู้ดูแล", "Family / Caregivers"))
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog(
            linkToRevoke?.status == "active"
                ? store.t("ยกเลิกสิทธิ์ผู้ดูแลคนนี้?", "Revoke this caregiver's access?")
                : store.t("ยกเลิกรหัสเชิญนี้?", "Cancel this invite code?"),
            isPresented: Binding(
                get: { linkToRevoke != nil },
                set: { if !$0 { linkToRevoke = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button(store.t("ยืนยันการยกเลิก", "Confirm Revoke"), role: .destructive) {
                if let target = linkToRevoke {
                    linkToRevoke = nil
                    Task { await store.revokeInviteLink(target.id) }
                }
            }
            Button(store.t("ปิด", "Cancel"), role: .cancel) {
                linkToRevoke = nil
            }
        } message: {
            if linkToRevoke?.status == "active" {
                Text(store.t("ผู้ดูแลคนนี้จะไม่สามารถดูมื้ออาหารของคุณได้อีกต่อไป", "This caregiver will no longer be able to view your meals."))
            } else {
                Text(store.t("รหัสเชิญนี้จะไม่สามารถใช้งานได้อีก", "This invite code will no longer work."))
            }
        }
    }
}

// MARK: - IG-Style Patient Profile View (Read-Only Caregiver View)

struct PatientProfileView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    let link: CaregiverLink
    let fallbackIndex: Int
    var showDismissButton: Bool = true

    @State private var activeHighlight: FilterMode = .all
    @State private var activeTab: ProfileTab = .photos
    @State private var selectedMeal: StoredMeal? = nil
    @State private var showRenameAlert = false
    @State private var renameDraft = ""
    @Namespace private var tabNamespace

    private enum ProfileTab {
        case photos
        case overview
    }

    private enum FilterMode: String, CaseIterable, Identifiable {
        case all, balanced, veg, carb, protein, snack
        var id: String { rawValue }

        func title(_ lang: AppLanguage) -> String {
            switch self {
            case .all: return L10n.t("ทั้งหมด", "All", lang: lang)
            case .balanced: return L10n.t("ครบ 3 หมวด", "Balanced", lang: lang)
            case .veg: return L10n.t("เน้นผัก", "Veggies", lang: lang)
            case .carb: return L10n.t("เน้นแป้ง", "Carbs", lang: lang)
            case .protein: return L10n.t("โปรตีน", "Protein", lang: lang)
            case .snack: return L10n.t("ของว่าง", "Snacks", lang: lang)
            }
        }

        var icon: String {
            switch self {
            case .all: return "layout-grid"
            case .balanced: return "sparkles"
            case .veg: return "leaf"
            case .carb: return "wheat"
            case .protein: return "drumstick"
            case .snack: return "coffee"
            }
        }
    }

    private var displayName: String {
        store.displayName(for: link, index: fallbackIndex)
    }

    private var patientProfileId: ProfileId {
        store.patientProfileId(for: link.patientId)
    }

    private var allFoodMeals: [StoredMeal] {
        (store.patientMealsById[link.patientId] ?? [])
            .filter { $0.status == .done && $0.isFood }
            .sorted { $0.createdAt > $1.createdAt }
    }

    private var filteredMeals: [StoredMeal] {
        switch activeHighlight {
        case .all: return allFoodMeals
        case .balanced: return allFoodMeals.filter { $0.hasRatio && NutritionEngine.dominantGroup($0.ratio) == "balanced" }
        case .veg: return allFoodMeals.filter { $0.hasRatio && NutritionEngine.dominantGroup($0.ratio) == "veg" }
        case .carb: return allFoodMeals.filter { $0.hasRatio && NutritionEngine.dominantGroup($0.ratio) == "carb" }
        case .protein: return allFoodMeals.filter { $0.hasRatio && NutritionEngine.dominantGroup($0.ratio) == "protein" }
        case .snack: return allFoodMeals.filter { $0.mealType != .main_meal }
        }
    }

    private func computeHeaderStats() -> (lifetimeAvg: Int?, activeDays: Int) {
        let cal = Calendar.current
        let grouped = Dictionary(grouping: allFoodMeals) { cal.startOfDay(for: $0.createdAt) }
        var dayScores: [Int] = []
        for (_, dayMeals) in grouped {
            let scored = dayMeals.filter { $0.hasRatio }
            if let bal = NutritionEngine.dailyBalance(
                meals: scored.map { DailyMealInput(ratio: $0.ratio, weight: $0.mealWeight, mealType: $0.mealType) },
                profile: patientProfileId
            ) {
                dayScores.append(bal.score)
            }
        }
        let avg = dayScores.isEmpty ? nil : Int((Double(dayScores.reduce(0, +)) / Double(dayScores.count)).rounded())
        return (avg, grouped.keys.count)
    }

    var body: some View {
        let headerStats = computeHeaderStats()

        return NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 16) {
                    headerSection(lifetimeAvg: headerStats.lifetimeAvg, activeDays: headerStats.activeDays)
                        .padding(.horizontal, KinWhySpacing.screen)

                    highlightsRow

                    profileTabBar

                    if activeTab == .photos {
                        photoGrid(filteredMeals)
                    } else {
                        NutritionOverviewView(
                            meals: allFoodMeals,
                            profileId: patientProfileId,
                            reportTitle: displayName,
                            nicknameTag: store.patientNicknameTag(for: link.patientId)
                        )
                        .padding(.horizontal, KinWhySpacing.screen)
                    }
                }
                .padding(.top, 10)
                .padding(.bottom, 40)
            }
            .background(KinWhyBackdrop())
            .navigationTitle(displayName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if showDismissButton {
                    ToolbarItem(placement: .topBarLeading) {
                        Button {
                            dismiss()
                        } label: {
                            Image(systemName: "chevron.left")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(KinWhyTheme.foreground)
                                .frame(width: 34, height: 34)
                                .background(Circle().fill(KinWhyTheme.pillSurface))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(store.t("ปิด", "Close"))
                    }
                }
            }
            .refreshable {
                await store.refreshCaregiverLinks()
            }
            .alert(store.t("ตั้งชื่อเล่นช่วยจำ", "Set Nickname"), isPresented: $showRenameAlert) {
                TextField(store.t("เช่น คุณคิงคนไข้, แม่ที่บ้าน", "e.g. Mom, Dad"), text: $renameDraft)
                Button(store.t("บันทึก", "Save")) {
                    store.setPatientLabel(renameDraft, for: link.patientId)
                }
                Button(store.t("ยกเลิก", "Cancel"), role: .cancel) {}
            } message: {
                Text(store.t("จะแสดงเป็น #ชื่อเล่น เฉพาะในเครื่องของคุณ (ลบข้อความออกเพื่อล้างชื่อเล่น)", "Shown as #nickname on your device only (leave blank to clear)."))
            }
            .sheet(item: $selectedMeal) { meal in
                MealDetailView(meal: meal, isReadOnly: true, targetProfileId: patientProfileId)
                    .preferredColorScheme(store.themeMode.colorScheme)
            }
        }
        .preferredColorScheme(store.themeMode.colorScheme)
    }

    private func headerSection(lifetimeAvg: Int?, activeDays: Int) -> some View {
        HStack(spacing: 18) {
            ZStack {
                Circle()
                    .fill(KinWhyTheme.pillSurface)
                    .frame(width: 78, height: 78)
                Text(String(displayName.prefix(1)).uppercased())
                    .kwFont(30, weight: .bold)
                    .foregroundStyle(KinWhyTheme.primary)
            }

            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(displayName)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(KinWhyTheme.foreground)
                        .lineLimit(1)

                    HStack(spacing: 6) {
                        Button {
                            renameDraft = store.patientLabels[link.patientId] ?? ""
                            showRenameAlert = true
                        } label: {
                            if let tag = store.patientNicknameTag(for: link.patientId) {
                                Text(tag)
                                    .kwFont(11, weight: .bold)
                                    .foregroundStyle(KinWhyTheme.primary)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(Capsule().fill(KinWhyTheme.accent))
                            } else {
                                Text(store.t("+ ตั้งชื่อเล่น", "+ Nickname"))
                                    .kwFont(10.5, weight: .semibold)
                                    .foregroundStyle(KinWhyTheme.mutedForeground)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(Capsule().fill(KinWhyTheme.pillSurface))
                                    .overlay(Capsule().stroke(KinWhyTheme.border, lineWidth: 0.8))
                            }
                        }
                        .buttonStyle(.plain)

                        Text(store.t("รหัส \(link.inviteCode)", "Code \(link.inviteCode)"))
                            .kwFont(10, weight: .semibold, mono: .full)
                            .foregroundStyle(KinWhyTheme.mutedForeground)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(KinWhyTheme.pillSurface))
                    }
                }

                HStack(spacing: 0) {
                    statCol("\(allFoodMeals.count)", store.t("มื้อทั้งหมด", "Meals"))
                    statCol(lifetimeAvg.map { "\($0)%" } ?? "—", store.t("เฉลี่ยรวม", "Avg"))
                    statCol("\(activeDays)", store.t("วันที่บันทึก", "Days"))
                }
            }
        }
    }

    private func statCol(_ val: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(val)
                .kwFont(17, weight: .bold, mono: .digit)
                .foregroundStyle(KinWhyTheme.foreground)
            Text(label)
                .kwFont(11, weight: .medium)
                .foregroundStyle(KinWhyTheme.mutedForeground)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var profileTabBar: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                tabButton(.photos, icon: "layout-grid", label: store.t("รูปอาหาร", "Meals"))
                tabButton(.overview, icon: "bar-chart-2", label: store.t("ภาพรวม", "Overview"))
            }
            Divider()
        }
    }

    private func tabButton(_ tab: ProfileTab, icon: String, label: String) -> some View {
        let active = activeTab == tab
        return Button {
            withAnimation(KinWhyMotion.snappy) {
                activeTab = tab
            }
        } label: {
            VStack(spacing: 0) {
                LucideIcon(icon, size: 18)
                    .foregroundStyle(active ? KinWhyTheme.foreground : KinWhyTheme.mutedForeground.opacity(0.6))
                    .padding(.vertical, 10)

                ZStack {
                    Color.clear.frame(height: 1.8)
                    if active {
                        Rectangle()
                            .fill(KinWhyTheme.foreground)
                            .frame(width: 72, height: 1.8)
                            .matchedGeometryEffect(id: "patientTabUnderline", in: tabNamespace)
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private var highlightsRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 14) {
                ForEach(FilterMode.allCases) { item in
                    let active = activeHighlight == item
                    Button {
                        withAnimation(KinWhyMotion.snappy) {
                            activeHighlight = item
                        }
                    } label: {
                        VStack(spacing: 6) {
                            ZStack {
                                Circle()
                                    .stroke(active ? KinWhyTheme.primary : KinWhyTheme.border, lineWidth: active ? 2.2 : 1.2)
                                    .frame(width: 60, height: 60)
                                Circle()
                                    .fill(active ? KinWhyTheme.accent : KinWhyTheme.pillSurface)
                                    .frame(width: 52, height: 52)
                                LucideIcon(item.icon, size: 18)
                                    .foregroundStyle(active ? KinWhyTheme.primary : KinWhyTheme.mutedForeground)
                            }
                            Text(item.title(store.language))
                                .kwFont(11, weight: active ? .bold : .medium)
                                .foregroundStyle(active ? KinWhyTheme.foreground : KinWhyTheme.mutedForeground)
                                .lineLimit(1)
                        }
                        .frame(width: 64)
                    }
                    .buttonStyle(PressableStyle(scale: 0.92))
                }
            }
            .padding(.horizontal, 18)
        }
    }

    private func photoGrid(_ meals: [StoredMeal]) -> some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 2), count: 3)
        return Group {
            if meals.isEmpty {
                VStack(spacing: 8) {
                    Text(store.t("ยังไม่มีภาพอาหารในหมวดนี้", "No meals in this category"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(KinWhyTheme.foreground)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 44)
            } else {
                LazyVGrid(columns: columns, spacing: 2) {
                    ForEach(meals) { meal in
                        Button {
                            selectedMeal = meal
                        } label: {
                            Color.clear
                                .aspectRatio(1, contentMode: .fit)
                                .overlay {
                                    GeometryReader { geo in
                                        MealMediaImage(
                                            localFileName: meal.photoFileName,
                                            remotePath: meal.photoPath,
                                            contentMode: .fill,
                                            thumbnailSize: 280
                                        )
                                        .frame(width: geo.size.width, height: geo.size.height)
                                        .clipped()
                                    }
                                }
                                .clipped()
                                .overlay(alignment: .bottomLeading) {
                                    if meal.mealType != .main_meal {
                                        Text(store.t("รอง", "Snack"))
                                            .kwFont(9, weight: .bold)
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
}

// MARK: - Shared Nutrition Overview (Own Profile & Caregiver Patient View)

private struct NutritionOverviewView: View {
    @EnvironmentObject private var store: AppStore
    let meals: [StoredMeal]
    let profileId: ProfileId
    let reportTitle: String
    let nicknameTag: String?

    private struct DayPoint: Identifiable {
        let id: Date
        let label: String
        let score: Int?
        let mealCount: Int
    }

    private struct ClinicalInsight: Identifiable {
        let id = UUID()
        let icon: String
        let color: Color
        let text: String
    }

    private struct OverviewStats {
        let todayBalance: DailyBalanceResult?
        let todayMainCount: Int
        let todaySnackCount: Int
        let lastMealToday: Date?
        let lastMealOverall: Date?
        let last7Days: [DayPoint]
        let avgScore7d: Int?
        let goodDays7d: Int
        let loggedDays7d: Int
        let avgVeg7d: Int?
        let avgCarb7d: Int?
        let avgProt7d: Int?
        let mainLast7d: Int
        let snackLast7d: Int
        let scoredMeals7d: Int
        let balancedMeals7d: Int
        let eatingWindowText: String?
        let insights: [ClinicalInsight]
    }

    private static let hmFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "th_TH")
        f.dateFormat = "HH:mm"
        return f
    }()

    private func computeStats() -> OverviewStats {
        let lang = store.language
        let weekdays = L10n.weekdays(lang)
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let grouped = Dictionary(grouping: meals) { cal.startOfDay(for: $0.createdAt) }

        let todayMeals = grouped[today] ?? []
        let todayMain = todayMeals.filter { $0.mealWeight >= 0.8 }.count
        let todaySnack = todayMeals.count - todayMain
        let todayScored = todayMeals.filter { $0.hasRatio }
        let todayBal = NutritionEngine.dailyBalance(
            meals: todayScored.map { DailyMealInput(ratio: $0.ratio, weight: $0.mealWeight, mealType: $0.mealType) },
            profile: profileId,
            lang: lang
        )

        var last7Days: [DayPoint] = []
        var scores7d: [Int] = []
        var veg7d: [Double] = []
        var carb7d: [Double] = []
        var prot7d: [Double] = []
        var goodDays7d = 0
        var loggedDays7d = 0
        var meals7dCount = 0
        var main7d = 0
        var snack7d = 0
        var scoredMeals7d = 0
        var balancedMeals7d = 0
        var firstMealMinutes: [Int] = []
        var lastMealMinutes: [Int] = []

        for offset in (0..<7).reversed() {
            guard let day = cal.date(byAdding: .day, value: -offset, to: today) else { continue }
            let dayMeals = (grouped[day] ?? []).sorted { $0.createdAt < $1.createdAt }
            if !dayMeals.isEmpty {
                loggedDays7d += 1
                meals7dCount += dayMeals.count
                let mMain = dayMeals.filter { $0.mealWeight >= 0.8 }.count
                main7d += mMain
                snack7d += (dayMeals.count - mMain)

                if let first = dayMeals.first?.createdAt, let last = dayMeals.last?.createdAt {
                    let fc = cal.dateComponents([.hour, .minute], from: first)
                    let lc = cal.dateComponents([.hour, .minute], from: last)
                    firstMealMinutes.append((fc.hour ?? 0) * 60 + (fc.minute ?? 0))
                    lastMealMinutes.append((lc.hour ?? 0) * 60 + (lc.minute ?? 0))
                }
            }

            let scored = dayMeals.filter { $0.hasRatio }
            scoredMeals7d += scored.count
            balancedMeals7d += scored.filter { NutritionEngine.dominantGroup($0.ratio) == "balanced" }.count
            let bal = NutritionEngine.dailyBalance(
                meals: scored.map { DailyMealInput(ratio: $0.ratio, weight: $0.mealWeight, mealType: $0.mealType) },
                profile: profileId,
                lang: lang
            )
            if let bal {
                scores7d.append(bal.score)
                veg7d.append(bal.ratio.veg)
                carb7d.append(bal.ratio.carb)
                prot7d.append(bal.ratio.protein)
                if bal.score >= 70 { goodDays7d += 1 }
            }

            let wd = max(0, min(6, cal.component(.weekday, from: day) - 1))
            last7Days.append(DayPoint(
                id: day,
                label: weekdays[wd],
                score: bal?.score,
                mealCount: dayMeals.count
            ))
        }

        let avgScore7d = scores7d.isEmpty ? nil : Int((Double(scores7d.reduce(0, +)) / Double(scores7d.count)).rounded())
        let avgVeg7d = veg7d.isEmpty ? nil : Int((veg7d.reduce(0, +) / Double(veg7d.count)).rounded())
        let avgCarb7d = carb7d.isEmpty ? nil : Int((carb7d.reduce(0, +) / Double(carb7d.count)).rounded())
        let avgProt7d = prot7d.isEmpty ? nil : Int((prot7d.reduce(0, +) / Double(prot7d.count)).rounded())

        let eatingWindowText: String?
        if !firstMealMinutes.isEmpty, !lastMealMinutes.isEmpty {
            let avgFirst = Int((Double(firstMealMinutes.reduce(0, +)) / Double(firstMealMinutes.count)).rounded())
            let avgLast = Int((Double(lastMealMinutes.reduce(0, +)) / Double(lastMealMinutes.count)).rounded())
            eatingWindowText = String(format: "%02d:%02d – %02d:%02d", avgFirst / 60, avgFirst % 60, avgLast / 60, avgLast % 60)
        } else {
            eatingWindowText = nil
        }

        let target = NutritionEngine.getProfile(profileId).target
        var insights: [ClinicalInsight] = []
        if let carb = avgCarb7d, Double(carb) > target.carb + 8 {
            insights.append(ClinicalInsight(
                icon: "exclamationmark.triangle.fill",
                color: KinWhyTheme.carb,
                text: L10n.t(
                    "แป้งเฉลี่ย \(carb)% สูงกว่าเป้า (\(Int(target.carb))%) — ควรระวังน้ำตาลหลังมื้อ",
                    "Carbs averaged \(carb)% (target \(Int(target.carb))%) — ease up to steady blood sugar.",
                    lang: lang
                )
            ))
        }
        if let veg = avgVeg7d, Double(veg) < target.veg - 12 {
            insights.append(ClinicalInsight(
                icon: "leaf.fill",
                color: KinWhyTheme.ok,
                text: L10n.t(
                    "ผักเฉลี่ย \(veg)% ต่ำกว่าเป้า (\(Int(target.veg))%) — แนะนำเพิ่มผักใบเขียวในมื้อหลัก",
                    "Veggies averaged \(veg)% (target \(Int(target.veg))%) — add leafy greens to meals.",
                    lang: lang
                )
            ))
        }
        if let prot = avgProt7d, Double(prot) < target.protein - 8 {
            insights.append(ClinicalInsight(
                icon: "heart.text.square.fill",
                color: KinWhyTheme.protein,
                text: L10n.t(
                    "โปรตีนเฉลี่ย \(prot)% ต่ำกว่าเป้า — ควรได้รับโปรตีนเพียงพอทุกมื้อ",
                    "Protein averaged \(prot)% — aim for steady protein at every meal.",
                    lang: lang
                )
            ))
        }
        if meals7dCount > 0 && Double(snack7d) / Double(meals7dCount) >= 0.35 {
            insights.append(ClinicalInsight(
                icon: "cup.and.saucer.fill",
                color: KinWhyTheme.carb,
                text: L10n.t(
                    "ของว่าง \(snack7d) จาก \(meals7dCount) มื้อใน 7 วัน — ระวังน้ำตาลสะสมระหว่างมื้อ",
                    "\(snack7d) of \(meals7dCount) meals were snacks — watch added sugar.",
                    lang: lang
                )
            ))
        }
        if loggedDays7d > 0 && loggedDays7d <= 3 {
            insights.append(ClinicalInsight(
                icon: "calendar.badge.exclamationmark",
                color: KinWhyTheme.mutedForeground,
                text: L10n.t(
                    "บันทึก \(loggedDays7d)/7 วันล่าสุด — อาจลืมถ่ายบางมื้อหรือกินไม่ตรงเวลา",
                    "Logged \(loggedDays7d)/7 days — try capturing meals regularly.",
                    lang: lang
                )
            ))
        }
        if insights.isEmpty && (avgScore7d ?? 0) >= 70 {
            insights.append(ClinicalInsight(
                icon: "checkmark.seal.fill",
                color: KinWhyTheme.good,
                text: L10n.t(
                    "สัดส่วนอาหาร 7 วันล่าสุดสมดุลดีมาก รักษาระดับนี้ต่อเนื่อง",
                    "Well-balanced week — keep this rhythm going.",
                    lang: lang
                )
            ))
        }

        return OverviewStats(
            todayBalance: todayBal,
            todayMainCount: todayMain,
            todaySnackCount: todaySnack,
            lastMealToday: todayMeals.map(\.createdAt).max(),
            lastMealOverall: meals.first?.createdAt,
            last7Days: last7Days,
            avgScore7d: avgScore7d,
            goodDays7d: goodDays7d,
            loggedDays7d: loggedDays7d,
            avgVeg7d: avgVeg7d,
            avgCarb7d: avgCarb7d,
            avgProt7d: avgProt7d,
            mainLast7d: main7d,
            snackLast7d: snack7d,
            scoredMeals7d: scoredMeals7d,
            balancedMeals7d: balancedMeals7d,
            eatingWindowText: eatingWindowText,
            insights: Array(insights.prefix(3))
        )
    }

    var body: some View {
        let stats = computeStats()
        return VStack(spacing: 14) {
            todaySummaryCard(stats)

            if !stats.insights.isEmpty {
                clinicalInsightsCard(stats.insights)
            }

            sevenDayTrendCard(stats)

            macroTargetCard(stats)

            eatingPatternCard(stats)
        }
    }

    private func clinicalInsightsCard(_ insights: [ClinicalInsight]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(store.t("ข้อสังเกตสำคัญ 7 วัน", "7-Day Insights"))
                .font(.subheadline.weight(.bold))
                .foregroundStyle(KinWhyTheme.foreground)

            VStack(alignment: .leading, spacing: 9) {
                ForEach(insights) { item in
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: item.icon)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(item.color)
                            .frame(width: 20, alignment: .center)
                            .padding(.top, 1)

                        Text(item.text)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(KinWhyTheme.foreground.opacity(0.92))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .ceramicCard(cornerRadius: KinWhyRadius.card, padding: 16)
    }

    private func sevenDayTrendCard(_ stats: OverviewStats) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(store.t("แนวโน้ม 7 วัน", "7-Day Trend"))
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(KinWhyTheme.foreground)
                Spacer()
                Text(stats.avgScore7d.map { store.t("เฉลี่ย \($0)%", "Avg \($0)%") } ?? "—")
                    .font(.caption.weight(.bold).monospacedDigit())
                    .foregroundStyle(stats.avgScore7d.map { KinWhyTheme.scoreColor($0) } ?? KinWhyTheme.mutedForeground)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(KinWhyTheme.pillSurface))
            }

            HStack(alignment: .bottom, spacing: 8) {
                ForEach(stats.last7Days) { day in
                    VStack(spacing: 4) {
                        Text(day.score.map { "\($0)" } ?? "")
                            .kwFont(9, weight: .bold, mono: .digit)
                            .foregroundStyle(day.score.map { KinWhyTheme.scoreColor($0) } ?? .clear)
                            .frame(height: 12)

                        ZStack(alignment: .bottom) {
                            Capsule()
                                .fill(KinWhyTheme.surfaceTrack)
                                .frame(width: 14, height: 52)
                            if let score = day.score {
                                Capsule()
                                    .fill(KinWhyTheme.scoreColor(score))
                                    .frame(width: 14, height: max(8, 52 * min(1.0, max(0.0, Double(score) / 100.0))))
                            }
                        }

                        Text(day.label)
                            .kwFont(10.5, weight: .semibold)
                            .foregroundStyle(day.mealCount > 0 ? KinWhyTheme.foreground : KinWhyTheme.mutedForeground)
                    }
                    .frame(maxWidth: .infinity)
                }
            }

            Divider().overlay(KinWhyTheme.border)

            HStack {
                Text(store.t("ครบ 3 หมวด \(stats.balancedMeals7d)/\(stats.scoredMeals7d) มื้อ", "Balanced \(stats.balancedMeals7d)/\(stats.scoredMeals7d)"))
                    .font(.caption.weight(.medium).monospacedDigit())
                    .foregroundStyle(KinWhyTheme.foreground.opacity(0.9))
                Spacer()
                Text(store.t("สมดุลดี (≥70%) · \(stats.goodDays7d)/\(stats.loggedDays7d) วัน", "≥70% · \(stats.goodDays7d)/\(stats.loggedDays7d)d"))
                    .font(.caption.weight(.medium).monospacedDigit())
                    .foregroundStyle(KinWhyTheme.mutedForeground)
            }
        }
        .ceramicCard(cornerRadius: KinWhyRadius.card, padding: 16)
    }

    private func macroTargetCard(_ stats: OverviewStats) -> some View {
        let target = NutritionEngine.getProfile(profileId).target
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(store.t("สัดส่วนเฉลี่ย 7 วัน เทียบเป้า", "7-Day Balance"))
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(KinWhyTheme.foreground)
                Spacer()
                Text(NutritionEngine.getProfile(profileId).code)
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(KinWhyTheme.mutedForeground)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(KinWhyTheme.pillSurface))
            }

            if stats.avgScore7d != nil {
                VStack(spacing: 10) {
                    macroComparisonRow(label: store.t("ผัก", "Veg"), actual: stats.avgVeg7d ?? 0, target: target.veg, color: KinWhyTheme.veg, isCarb: false)
                    macroComparisonRow(label: store.t("แป้ง", "Carbs"), actual: stats.avgCarb7d ?? 0, target: target.carb, color: KinWhyTheme.carb, isCarb: true)
                    macroComparisonRow(label: store.t("โปรตีน", "Protein"), actual: stats.avgProt7d ?? 0, target: target.protein, color: KinWhyTheme.protein, isCarb: false)
                }
            } else {
                Text(store.t("ยังไม่มีข้อมูลย้อนหลัง 7 วัน", "No 7-day data yet"))
                    .font(.caption)
                    .foregroundStyle(KinWhyTheme.mutedForeground)
            }
        }
        .ceramicCard(cornerRadius: KinWhyRadius.card, padding: 16)
    }

    private func macroComparisonRow(label: String, actual: Int, target: Double, color: Color, isCarb: Bool) -> some View {
        let frac = target > 0 ? min(1.0, max(0.0, Double(actual) / target)) : 0
        let diff = Double(actual) - target
        let statusText: String
        let statusColor: Color
        if isCarb && diff > 8 {
            statusText = store.t("สูงกว่าเป้า", "High")
            statusColor = KinWhyTheme.carb
        } else if !isCarb && diff < -10 {
            statusText = store.t("ต่ำกว่าเป้า", "Low")
            statusColor = KinWhyTheme.ok
        } else if diff > 10 {
            statusText = store.t("มาก", "Extra")
            statusColor = KinWhyTheme.primary
        } else {
            statusText = store.t("พอดี", "Ideal")
            statusColor = KinWhyTheme.good
        }

        return HStack(spacing: 8) {
            Text(label)
                .font(.caption.weight(.semibold))
                .foregroundStyle(KinWhyTheme.mutedForeground)
                .frame(width: 48, alignment: .leading)
                .lineLimit(1)

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(KinWhyTheme.surfaceTrack)
                    Capsule()
                        .fill(color)
                        .frame(width: max(4, geo.size.width * frac))
                }
            }
            .frame(height: 7)

            Text("\(actual)%")
                .font(.caption.weight(.bold).monospacedDigit())
                .foregroundStyle(KinWhyTheme.foreground)
                .frame(width: 34, alignment: .trailing)

            Text(statusText)
                .kwFont(10, weight: .bold)
                .foregroundStyle(statusColor)
                .frame(width: 72, alignment: .trailing)
                .lineLimit(1)
        }
    }

    private func eatingPatternCard(_ stats: OverviewStats) -> some View {
        let mainPerDay = stats.loggedDays7d > 0
            ? String(format: "%.1f", Double(stats.mainLast7d) / Double(stats.loggedDays7d))
            : "—"

        return VStack(alignment: .leading, spacing: 12) {
            Text(store.t("รูปแบบการกิน 7 วัน", "Eating Rhythm"))
                .font(.subheadline.weight(.bold))
                .foregroundStyle(KinWhyTheme.foreground)

            HStack(spacing: 0) {
                patternCol(value: mainPerDay, label: store.t("มื้อหลัก/วัน", "Main/day"))
                Rectangle().fill(KinWhyTheme.border).frame(width: 1, height: 32)
                patternCol(value: store.t("\(stats.snackLast7d) ครั้ง", "\(stats.snackLast7d)x"), label: store.t("ของว่าง", "Snacks"))
                Rectangle().fill(KinWhyTheme.border).frame(width: 1, height: 32)
                patternCol(value: stats.eatingWindowText ?? "—", label: store.t("ช่วงเวลากิน", "Eating window"))
            }
        }
        .ceramicCard(cornerRadius: KinWhyRadius.card, padding: 16)
    }

    private func patternCol(value: String, label: String) -> some View {
        VStack(spacing: 3) {
            Text(value)
                .kwFont(13.5, weight: .bold, mono: .digit)
                .foregroundStyle(KinWhyTheme.foreground)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(label)
                .kwFont(10.5, weight: .medium)
                .foregroundStyle(KinWhyTheme.mutedForeground)
        }
        .frame(maxWidth: .infinity)
    }

    private func todaySummaryCard(_ stats: OverviewStats) -> some View {
        let lang = store.language
        let target = NutritionEngine.getProfile(profileId).target
        let badgeText: String = {
            if let last = stats.lastMealToday {
                return lang == .en
                    ? "Last meal \(L10n.hm(last))"
                    : "มื้อล่าสุด \(Self.hmFormatter.string(from: last))"
            }
            if let lastAny = stats.lastMealOverall {
                return "\(L10n.t("ล่าสุด", "Latest", lang: lang)) \(TodayView.shortDateTh(lastAny, lang: lang))"
            }
            return L10n.t("ยังไม่มีบันทึก", "No logs", lang: lang)
        }()

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(L10n.t("วันนี้", "Today", lang: lang))
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(KinWhyTheme.foreground)
                Spacer()
                Text(badgeText)
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(KinWhyTheme.mutedForeground)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(KinWhyTheme.pillSurface))
            }

            if let balance = stats.todayBalance {
                HStack(spacing: 16) {
                    ActivityRingsView(ratio: balance.ratio, target: target, score: balance.score, size: 96)

                    VStack(alignment: .leading, spacing: 5) {
                        Text(NutritionEngine.scoreWord(balance.score, lang: lang))
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(KinWhyTheme.foreground)
                        Text(L10n.t("มื้อหลัก \(stats.todayMainCount) · ของว่าง \(stats.todaySnackCount)", "Main \(stats.todayMainCount) · Snacks \(stats.todaySnackCount)", lang: lang))
                            .font(.caption.weight(.medium).monospacedDigit())
                            .foregroundStyle(KinWhyTheme.mutedForeground)
                        Text("\(L10n.t("ผัก", "Veg", lang: lang)) \(Int(balance.ratio.veg.rounded()))% · \(L10n.t("แป้ง", "Carbs", lang: lang)) \(Int(balance.ratio.carb.rounded()))% · \(L10n.t("โปรตีน", "Protein", lang: lang)) \(Int(balance.ratio.protein.rounded()))%")
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(KinWhyTheme.foreground.opacity(0.9))
                    }
                    Spacer(minLength: 0)
                }

                Divider().overlay(KinWhyTheme.border)

                Text(balance.nextMeal)
                    .font(.caption)
                    .foregroundStyle(KinWhyTheme.foreground.opacity(0.9))
            } else {
                HStack(spacing: 10) {
                    LucideIcon("utensils", size: 16)
                        .foregroundStyle(KinWhyTheme.mutedForeground)
                    Text(L10n.t("วันนี้ยังไม่มีบันทึกอาหาร", "No meals logged today", lang: lang))
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(KinWhyTheme.mutedForeground)
                    Spacer()
                }
                .padding(.vertical, 4)
            }
        }
        .ceramicCard(cornerRadius: KinWhyRadius.card, padding: 16)
    }
}
