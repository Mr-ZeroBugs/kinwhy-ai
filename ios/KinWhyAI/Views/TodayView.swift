import SwiftUI

struct TodayView: View {
    @EnvironmentObject private var store: AppStore
    @Binding var openSettingsRequested: Bool
    let onTriggerCapture: () -> Void

    @State private var showAuthSheet = false

    private struct SlotInfo: Identifiable {
        let id: String
        let label: String
        let icon: String
        let meal: StoredMeal?
    }

    private struct Snapshot {
        let todays: [StoredMeal]
        let balance: DailyBalanceResult?
        let mainCount: Int
        let snackCount: Int
        let slots: [SlotInfo]
    }

    private var currentProfile: PlateProfile {
        NutritionEngine.getProfile(store.profileId)
    }

    /// Computed once per render and passed down, instead of re-filtering meals in every subview.
    private func makeSnapshot() -> Snapshot {
        let cal = Calendar.current
        let start = cal.startOfDay(for: Date())
        let todays = store.meals.filter { $0.createdAt >= start }
        let scored = todays.filter { $0.status == .done && $0.isFood && $0.hasRatio }
        let balance = NutritionEngine.dailyBalance(
            meals: scored.map { DailyMealInput(ratio: $0.ratio, weight: $0.mealWeight, mealType: $0.mealType) },
            profile: store.profileId
        )
        let main = scored.filter { $0.mealWeight >= 0.8 }.count

        let defs: [(String, String, String, Int, Int)] = [
            ("morning", "เช้า", "sunrise.fill", 0, 11),
            ("lunch", "กลางวัน", "sun.max.fill", 11, 16),
            ("dinner", "เย็น", "moon.stars.fill", 16, 24)
        ]
        let slots = defs.map { id, label, icon, fromH, toH -> SlotInfo in
            let hit = todays.first { m in
                let h = cal.component(.hour, from: m.createdAt)
                return h >= fromH && h < toH
            }
            return SlotInfo(id: id, label: label, icon: icon, meal: hit)
        }
        return Snapshot(todays: todays, balance: balance, mainCount: main, snackCount: scored.count - main, slots: slots)
    }

    var body: some View {
        let snap = makeSnapshot()

        return NavigationStack {
            ScrollView(showsIndicators: false) {
                LazyVStack(spacing: 20) {
                    headerBar
                        .staggeredAppear(0)

                    if store.ble.state != .disconnected {
                        bleStatusPill
                            .staggeredAppear(1)
                    }

                    heroCard(snap)
                        .staggeredAppear(1)

                    weekCard
                        .staggeredAppear(2)

                    mealSlotsGrid(snap)
                        .staggeredAppear(3)

                    if !snap.todays.isEmpty {
                        todaysMealsSection(snap)
                            .staggeredAppear(4)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 14)
                .padding(.bottom, 120)
            }
            .background(KinWhyBackdrop())
            .navigationBarHidden(true)
            .refreshable {
                await store.refreshMeals()
            }
            .sheet(isPresented: $showAuthSheet) {
                AuthSheetView()
            }
        }
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text("วันนี้")
                    .font(.system(size: 32, weight: .bold, design: .rounded))
                    .foregroundStyle(KinWhyTheme.foreground)
                Text(Self.fullDateTh(Date()))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(KinWhyTheme.mutedForeground)
            }

            Spacer()

            Button {
                showAuthSheet = true
            } label: {
                if let session = store.supabase.session {
                    Text(String(session.email.prefix(1)).uppercased())
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(width: 38, height: 38)
                        .background(Circle().fill(KinWhyTheme.primary))
                        .overlay(Circle().stroke(Color.white.opacity(0.9), lineWidth: 1.5))
                        .shadow(color: .black.opacity(0.08), radius: 8, x: 0, y: 3)
                } else {
                    Image(systemName: "person.crop.circle.fill")
                        .font(.system(size: 28))
                        .foregroundStyle(KinWhyTheme.primary.opacity(0.88))
                        .frame(width: 40, height: 40)
                        .background(Circle().fill(.ultraThinMaterial))
                        .overlay(Circle().stroke(KinWhyTheme.specularStroke, lineWidth: 1))
                }
            }
            .buttonStyle(PressableStyle(scale: 0.9))
            .accessibilityLabel("บัญชีผู้ใช้")
        }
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
                .foregroundStyle(.white)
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

        return VStack(spacing: 18) {
            ZStack(alignment: .topTrailing) {
                ActivityRingsView(
                    ratio: displayRatio,
                    target: currentProfile.target,
                    score: balance?.score,
                    size: 184
                )
                .frame(maxWidth: .infinity)
                .padding(.top, 6)

                if let balance {
                    let summaryText = NutritionEngine.formatCaregiverSummary(
                        dateText: Self.fullDateTh(Date()),
                        balance: balance,
                        mainCount: mainCount,
                        snackCount: snackCount,
                        profile: store.profileId
                    )
                    HStack(spacing: 8) {
                        Button {
                            UIPasteboard.general.string = summaryText
                            store.notify("คัดลอกสรุปส่ง LINE แล้ว")
                        } label: {
                            Image(systemName: "doc.on.doc")
                                .font(.caption.weight(.semibold))
                                .frame(width: 34, height: 34)
                                .background(Circle().fill(Color.white.opacity(0.7)))
                                .foregroundStyle(KinWhyTheme.foreground)
                        }
                        .buttonStyle(.plain)

                        ShareLink(item: summaryText) {
                            Image(systemName: "square.and.arrow.up")
                                .font(.caption.weight(.semibold))
                                .frame(width: 34, height: 34)
                                .background(Circle().fill(KinWhyTheme.primary))
                                .foregroundStyle(.white)
                        }
                    }
                }
            }

            if let balance {
                Text(NutritionEngine.scoreWord(balance.score))
                    .font(.headline.weight(.bold))
                    .foregroundStyle(KinWhyTheme.foreground)
            } else {
                Text("พร้อมบันทึกมื้อแรก")
                    .font(.headline.weight(.bold))
                    .foregroundStyle(KinWhyTheme.foreground)
            }

            HStack(spacing: 10) {
                macroChip("ผัก", actual: balance?.ratio.veg, target: currentProfile.target.veg, color: KinWhyTheme.veg)
                macroChip("แป้ง", actual: balance?.ratio.carb, target: currentProfile.target.carb, color: KinWhyTheme.carb)
                macroChip("โปรตีน", actual: balance?.ratio.protein, target: currentProfile.target.protein, color: KinWhyTheme.protein)
            }

            if let balance {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "sparkles")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(KinWhyTheme.primary)
                        .padding(.top, 2)
                    Text(balance.nextMeal)
                        .font(.caption)
                        .foregroundStyle(KinWhyTheme.foreground)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(KinWhyTheme.accent)
                )
            }
        }
        .glassPanel()
    }

    private func macroChip(_ label: String, actual: Double?, target: Double, color: Color) -> some View {
        VStack(spacing: 4) {
            HStack(spacing: 5) {
                Circle().fill(color).frame(width: 7, height: 7)
                Text(label)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(KinWhyTheme.mutedForeground)
            }
            Text("\(Int((actual ?? target).rounded()))%")
                .font(.subheadline.weight(.bold).monospacedDigit())
                .foregroundStyle(actual == nil ? KinWhyTheme.mutedForeground.opacity(0.7) : KinWhyTheme.foreground)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.white.opacity(0.62))
        )
    }

    // MARK: - Week Strip

    private var weekCard: some View {
        WeekStripView()
            .padding(.vertical, 4)
            .ceramicCard(cornerRadius: 24, padding: 14)
    }

    // MARK: - 3 Meal Slots (single glass card)

    private func mealSlotsGrid(_ snap: Snapshot) -> some View {
        HStack(spacing: 0) {
            ForEach(Array(snap.slots.enumerated()), id: \.element.id) { idx, slot in
                slotButton(slot)
                    .frame(maxWidth: .infinity)

                if idx < snap.slots.count - 1 {
                    Capsule()
                        .fill(KinWhyTheme.border)
                        .frame(width: 1, height: 56)
                }
            }
        }
        .padding(.vertical, 6)
        .ceramicCard(cornerRadius: 26, padding: 12)
    }

    private func slotButton(_ slot: SlotInfo) -> some View {
        let tint = slotTint(slot.id)
        return Button {
            if let meal = slot.meal {
                store.selectedMealForDetail = meal
            } else {
                onTriggerCapture()
            }
        } label: {
            VStack(spacing: 9) {
                ZStack {
                    if let meal = slot.meal {
                        let sc = meal.status == .done && meal.isFood && meal.hasRatio
                            ? NutritionEngine.scoreRatio(meal.ratio, profile: store.profileId)
                            : nil
                        MealMediaImage(localFileName: meal.photoFileName, remotePath: meal.photoPath)
                            .frame(width: 58, height: 58)
                            .clipShape(Circle())
                        Circle()
                            .stroke(sc.map { KinWhyTheme.scoreColor($0) } ?? tint, lineWidth: 3)
                            .frame(width: 66, height: 66)
                        if let sc {
                            Text("\(sc)")
                                .font(.system(size: 10, weight: .bold, design: .rounded).monospacedDigit())
                                .foregroundStyle(.white)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(KinWhyTheme.scoreColor(sc)))
                                .offset(y: 30)
                        }
                    } else {
                        Circle()
                            .fill(tint.opacity(0.12))
                            .frame(width: 58, height: 58)
                        Circle()
                            .stroke(tint.opacity(0.35), style: StrokeStyle(lineWidth: 1.5, dash: [3, 4]))
                            .frame(width: 66, height: 66)
                        Image(systemName: slot.icon)
                            .font(.system(size: 22, weight: .semibold))
                            .foregroundStyle(tint)
                    }
                }
                .frame(height: 72)

                Text(slot.label)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(slot.meal == nil ? KinWhyTheme.mutedForeground : KinWhyTheme.foreground)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle(scale: 0.92))
    }

    private func slotTint(_ id: String) -> Color {
        switch id {
        case "morning": return Color(hex: 0xF08A4B)
        case "lunch": return Color(hex: 0x2E9BD6)
        default: return Color(hex: 0x7C6FE0)
        }
    }

    // MARK: - Today's Meals List

    private func todaysMealsSection(_ snap: Snapshot) -> some View {
        let todays = snap.todays
        return VStack(alignment: .leading, spacing: 10) {
            Text("มื้อวันนี้")
                .font(.caption.weight(.semibold))
                .foregroundStyle(KinWhyTheme.mutedForeground)
                .padding(.horizontal, 4)

            VStack(spacing: 0) {
                ForEach(Array(todays.enumerated()), id: \.element.id) { index, meal in
                    let sc = meal.status == .done && meal.isFood && meal.hasRatio
                        ? NutritionEngine.scoreRatio(meal.ratio, profile: store.profileId)
                        : nil

                    Button {
                        store.selectedMealForDetail = meal
                    } label: {
                        HStack(spacing: 12) {
                            MealMediaImage(localFileName: meal.photoFileName, remotePath: meal.photoPath)
                                .frame(width: 50, height: 50)
                                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))

                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text(mealTitle(meal, score: sc))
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

                                Text(mealTimeText(meal))
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(KinWhyTheme.mutedForeground)
                            }

                            Spacer()

                            if let sc {
                                ScoreRingView(score: sc, size: 38)
                            } else if meal.status == .analyzing {
                                ProgressView()
                            }

                            Image(systemName: "chevron.right")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(KinWhyTheme.mutedForeground.opacity(0.6))
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PressableStyle(scale: 0.98))
                    .contextMenu {
                        Button("ตั้งเป็นมื้อหลัก (1.0×)") {
                            Task { await store.toggleMealType(meal, nextType: .main_meal) }
                        }
                        Button("ตั้งเป็นของว่าง (0.35×)") {
                            Task { await store.toggleMealType(meal, nextType: .snack) }
                        }
                        Button("ลบมื้อนี้", role: .destructive) {
                            Task { await store.deleteMeal(meal) }
                        }
                    }

                    if index < todays.count - 1 {
                        Divider()
                            .padding(.leading, 76)
                    }
                }
            }
            .ceramicCard(cornerRadius: 24, padding: 2)
        }
    }

    private func mealTitle(_ meal: StoredMeal, score: Int?) -> String {
        switch meal.status {
        case .analyzing: return "กำลังวิเคราะห์..."
        case .error: return "วิเคราะห์ไม่สำเร็จ"
        case .done:
            if !meal.isFood { return "ไม่พบอาหาร" }
            if let name = meal.name, !name.isEmpty { return name }
            if let score { return NutritionEngine.scoreWord(score) }
            return "ผลไม้ / เครื่องดื่ม"
        }
    }

    private func mealTimeText(_ meal: StoredMeal) -> String {
        let df = DateFormatter()
        df.dateFormat = "HH:mm น."
        return df.string(from: meal.createdAt)
    }

    static func shortDateTh(_ date: Date) -> String {
        let months = ["ม.ค.", "ก.พ.", "มี.ค.", "เม.ย.", "พ.ค.", "มิ.ย.", "ก.ค.", "ส.ค.", "ก.ย.", "ต.ค.", "พ.ย.", "ธ.ค."]
        let comps = Calendar.current.dateComponents([.day, .month], from: date)
        return "\(comps.day ?? 1) \(months[(comps.month ?? 1) - 1])"
    }

    static func fullDateTh(_ date: Date) -> String {
        let months = ["มกราคม", "กุมภาพันธ์", "มีนาคม", "เมษายน", "พฤษภาคม", "มิถุนายน", "กรกฎาคม", "สิงหาคม", "กันยายน", "ตุลาคม", "พฤศจิกายน", "ธันวาคม"]
        let comps = Calendar.current.dateComponents([.day, .month, .year], from: date)
        return "\(comps.day ?? 1) \(months[(comps.month ?? 1) - 1]) \((comps.year ?? 2026) + 543)"
    }
}
