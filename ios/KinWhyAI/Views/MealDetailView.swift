import SwiftUI

struct MealDetailView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    let meal: StoredMeal
    var isReadOnly: Bool = false
    var targetProfileId: ProfileId? = nil
    @State private var showOverlay = true
    @State private var confirmDelete = false

    private var currentMeal: StoredMeal {
        store.meals.first(where: { $0.id == meal.id }) ?? meal
    }

    private var profile: PlateProfile {
        NutritionEngine.getProfile(targetProfileId ?? store.profileId)
    }

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(spacing: 18) {
                    Color.clear
                        .frame(maxWidth: .infinity)
                        .frame(height: 280)
                        .overlay {
                            GeometryReader { geo in
                                ZStack {
                                    MealMediaImage(
                                        localFileName: currentMeal.photoFileName,
                                        remotePath: currentMeal.photoPath,
                                        contentMode: .fill
                                    )
                                    .frame(width: geo.size.width, height: geo.size.height)
                                    .clipped()

                                    if showOverlay && (currentMeal.overlayFileName != nil || currentMeal.overlayPath != nil) {
                                        MealMediaImage(
                                            localFileName: currentMeal.overlayFileName,
                                            remotePath: currentMeal.overlayPath,
                                            contentMode: .fill
                                        )
                                        .frame(width: geo.size.width, height: geo.size.height)
                                        .clipped()
                                        .opacity(0.65)
                                    }
                                }
                            }
                        }
                        .overlay(alignment: .bottomTrailing) {
                            if currentMeal.overlayFileName != nil || currentMeal.overlayPath != nil {
                                Button {
                                    withAnimation(KinWhyMotion.fade) {
                                        showOverlay.toggle()
                                    }
                                } label: {
                                    HStack(spacing: 6) {
                                        LucideIcon("layers", size: 13)
                                        Text(showOverlay ? store.t("ซ่อนสีแยกส่วน", "Hide overlay") : store.t("แสดงสีแยกส่วน", "Show overlay"))
                                    }
                                    .font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                                    .background(Capsule().fill(.ultraThinMaterial))
                                    .foregroundStyle(.white)
                                }
                                .padding(14)
                            }
                        }
                        .clipShape(RoundedRectangle(cornerRadius: KinWhyRadius.card, style: .continuous))

                    if currentMeal.status == .analyzing {
                        HStack(spacing: 12) {
                            ProgressView()
                            Text(store.t("กำลังวิเคราะห์จานอาหาร...", "Analyzing plate..."))
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(KinWhyTheme.foreground)
                            Spacer()
                        }
                        .glassPanel()
                    } else if currentMeal.status == .error {
                        VStack(alignment: .leading, spacing: 12) {
                            Text(currentMeal.error ?? store.t("วิเคราะห์ไม่สำเร็จ", "Analysis failed"))
                                .font(.subheadline)
                                .foregroundStyle(KinWhyTheme.destructive)
                            Button(store.t("ลองวิเคราะห์อีกครั้ง", "Retry analysis")) {
                                Task { await store.reanalyzeMeal(currentMeal) }
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(KinWhyTheme.primary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .glassPanel()
                    } else if !currentMeal.isFood {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(store.t("ไม่พบอาหารในภาพนี้", "No food detected"))
                                .font(.headline.weight(.bold))
                                .foregroundStyle(KinWhyTheme.foreground)
                            Text(store.t("ลองถ่ายใหม่ให้เห็นทั้งจานจากมุมสูงเล็กน้อย", "Try taking a slightly higher angle showing the whole plate."))
                                .font(.caption)
                                .foregroundStyle(KinWhyTheme.mutedForeground)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .glassPanel()
                    } else {
                        VStack(spacing: 16) {
                            HStack(spacing: 14) {
                                PlateChartView(ratio: currentMeal.ratio, size: 64)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(currentMeal.hasRatio
                                        ? NutritionEngine.plateSummaryTitle(currentMeal.ratio, lang: store.language)
                                        : store.t("ผลไม้ / เครื่องดื่ม", "Fruit / Drink"))
                                        .font(.title3.weight(.bold))
                                        .foregroundStyle(KinWhyTheme.foreground)
                                    let viaLabel = currentMeal.via == .local
                                        ? store.t("ออฟไลน์ (ในเครื่อง)", "Offline (On-Device)")
                                        : "Cloud AI"
                                    Text("\(store.t("โปรไฟล์", "Profile")) \(profile.code) · \(viaLabel)")
                                        .font(.caption)
                                        .foregroundStyle(KinWhyTheme.mutedForeground)
                                }
                                Spacer()
                            }

                            ShareBarsView(ratio: currentMeal.ratio, target: profile.target, lang: store.language)

                            if !isReadOnly {
                                HStack(spacing: 6) {
                                    typePill(store.t("มื้อหลัก", "Main meal"), type: .main_meal)
                                    typePill(store.t("ของว่าง", "Snack"), type: .snack)
                                }
                                .padding(4)
                                .background(Capsule().fill(KinWhyTheme.pillSurface))
                            }
                        }
                        .glassPanel()

                        let displayTips: [String] = {
                            if store.language == .en && currentMeal.isFood && currentMeal.hasRatio {
                                let reading = PlateReading(
                                    foodCoverage: 1,
                                    liquidCoverage: 0,
                                    fruitPct: 0,
                                    ratio: currentMeal.ratio,
                                    score: NutritionEngine.scoreRatio(currentMeal.ratio, profile: profile.id),
                                    profile: profile.id,
                                    target: profile.target
                                )
                                return NutritionEngine.advice(for: reading, profile: profile.id, lang: .en)
                            }
                            return currentMeal.advice ?? []
                        }()

                        if !displayTips.isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack(spacing: 6) {
                                    LucideIcon("sparkles", size: 13)
                                    Text(store.t("คำแนะนำ", "Tips"))
                                }
                                .font(.caption.weight(.bold))
                                .foregroundStyle(KinWhyTheme.primary)
                                ForEach(displayTips, id: \.self) { tip in
                                    Text(tip)
                                        .font(.caption)
                                        .foregroundStyle(KinWhyTheme.foreground)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .ceramicCard()
                        }

                        let detectedItems: [DetectedItem] = {
                            if let areas = currentMeal.classAreas, !areas.isEmpty {
                                return NutritionEngine.detectedItems(from: areas, lang: store.language)
                            }
                            if let items = currentMeal.detected, !items.isEmpty {
                                if store.language == .en {
                                    let thToEn = Dictionary(uniqueKeysWithValues: NutritionEngine.classNamesTh.compactMap { key, thVal in
                                        NutritionEngine.classNamesEn[key].map { (thVal, $0) }
                                    })
                                    return items.map { DetectedItem(name: thToEn[$0.name] ?? $0.name, pct: $0.pct) }
                                }
                                return items
                            }
                            return []
                        }()

                        if !detectedItems.isEmpty {
                            VStack(alignment: .leading, spacing: 10) {
                                Text(store.t("องค์ประกอบที่พบ", "Detected items"))
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(KinWhyTheme.mutedForeground)
                                ForEach(detectedItems) { item in
                                    HStack {
                                        Text(item.name)
                                            .font(.subheadline)
                                            .foregroundStyle(KinWhyTheme.foreground)
                                        Spacer()
                                        Text("\(String(format: "%.1f", item.pct))%")
                                            .font(.subheadline.weight(.semibold).monospacedDigit())
                                            .foregroundStyle(KinWhyTheme.mutedForeground)
                                    }
                                }
                            }
                            .ceramicCard()
                        }
                    }

                    if !isReadOnly {
                        Button(role: .destructive) {
                            confirmDelete = true
                        } label: {
                            Text(store.t("ลบมื้อนี้", "Delete meal"))
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 14)
                        }
                        .ceramicCard(cornerRadius: KinWhyRadius.card, padding: 2)
                    }

                    Text(store.t("ผลวิเคราะห์เป็นการประเมินโดย AI จากภาพถ่าย เพื่อช่วยติดตามสัดส่วนอาหารทั่วไป ไม่ใช่คำแนะนำทางการแพทย์", "AI analysis estimates plate proportions from photos for general nutrition tracking and is not medical advice."))
                        .font(.caption2)
                        .foregroundStyle(KinWhyTheme.mutedForeground)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, 8)
                }
                .padding(.horizontal, KinWhySpacing.screen)
                .padding(.vertical, 16)
            }
            .background(KinWhyBackdrop())
            .navigationTitle(store.t("ผลวิเคราะห์", "Analysis"))
            .navigationBarTitleDisplayMode(.inline)
            .confirmationDialog(store.t("ลบมื้ออาหารนี้?", "Delete this meal?"), isPresented: $confirmDelete, titleVisibility: .visible) {
                Button(store.t("ลบมื้อนี้", "Delete meal"), role: .destructive) {
                    Task {
                        await store.deleteMeal(currentMeal)
                        dismiss()
                    }
                }
                Button(store.t("ยกเลิก", "Cancel"), role: .cancel) {}
            } message: {
                Text(store.t("รูปและผลวิเคราะห์ของมื้อนี้จะถูกลบออกจากเครื่องและคลาวด์", "This photo and analysis will be deleted from your device and cloud."))
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(store.t("เสร็จ", "Done")) {
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
    }

    private func typePill(_ title: String, type: MealType) -> some View {
        let isSelected = (type == .main_meal && currentMeal.mealType == .main_meal)
            || (type != .main_meal && currentMeal.mealType != .main_meal)
        return Button {
            Task { await store.toggleMealType(currentMeal, nextType: type) }
        } label: {
            Text(title)
                .font(.caption.weight(.semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background(Capsule().fill(isSelected ? KinWhyTheme.selectedPillSurface : .clear))
                .foregroundStyle(isSelected ? KinWhyTheme.primary : KinWhyTheme.mutedForeground)
        }
        .buttonStyle(.plain)
    }
}
