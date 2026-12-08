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
                                        Text(showOverlay ? "ซ่อนสีแยกส่วน" : "แสดงสีแยกส่วน")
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
                            Text("กำลังวิเคราะห์จานอาหาร...")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(KinWhyTheme.foreground)
                            Spacer()
                        }
                        .glassPanel()
                    } else if currentMeal.status == .error {
                        VStack(alignment: .leading, spacing: 12) {
                            Text(currentMeal.error ?? "วิเคราะห์ไม่สำเร็จ")
                                .font(.subheadline)
                                .foregroundStyle(KinWhyTheme.destructive)
                            Button("ลองวิเคราะห์อีกครั้ง") {
                                Task { await store.reanalyzeMeal(currentMeal) }
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(KinWhyTheme.primary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .glassPanel()
                    } else if !currentMeal.isFood {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("ไม่พบอาหารในภาพนี้")
                                .font(.headline.weight(.bold))
                                .foregroundStyle(KinWhyTheme.foreground)
                            Text("ลองถ่ายใหม่ให้เห็นทั้งจานจากมุมสูงเล็กน้อย")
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
                                    Text(currentMeal.hasRatio ? NutritionEngine.plateSummaryTitle(currentMeal.ratio) : "ผลไม้ / เครื่องดื่ม")
                                        .font(.title3.weight(.bold))
                                        .foregroundStyle(KinWhyTheme.foreground)
                                    Text("โปรไฟล์ \(profile.code) · \(currentMeal.via == .local ? "ออฟไลน์ (ในเครื่อง)" : "Cloud AI")")
                                        .font(.caption)
                                        .foregroundStyle(KinWhyTheme.mutedForeground)
                                }
                                Spacer()
                            }

                            ShareBarsView(ratio: currentMeal.ratio, target: profile.target)

                            if !isReadOnly {
                                HStack(spacing: 6) {
                                    typePill("มื้อหลัก", type: .main_meal)
                                    typePill("ของว่าง", type: .snack)
                                }
                                .padding(4)
                                .background(Capsule().fill(KinWhyTheme.pillSurface))
                            }
                        }
                        .glassPanel()

                        if let tips = currentMeal.advice, !tips.isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack(spacing: 6) {
                                    LucideIcon("sparkles", size: 13)
                                    Text("คำแนะนำ")
                                }
                                .font(.caption.weight(.bold))
                                .foregroundStyle(KinWhyTheme.primary)
                                ForEach(tips, id: \.self) { tip in
                                    Text(tip)
                                        .font(.caption)
                                        .foregroundStyle(KinWhyTheme.foreground)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .ceramicCard()
                        }

                        let detectedItems: [DetectedItem] = {
                            if let items = currentMeal.detected, !items.isEmpty {
                                return items
                            }
                            if let areas = currentMeal.classAreas, !areas.isEmpty {
                                return NutritionEngine.detectedItems(from: areas)
                            }
                            return []
                        }()

                        if !detectedItems.isEmpty {
                            VStack(alignment: .leading, spacing: 10) {
                                Text("องค์ประกอบที่พบ")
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
                            Text("ลบมื้อนี้")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 14)
                        }
                        .ceramicCard(cornerRadius: KinWhyRadius.card, padding: 2)
                    }

                    Text("ผลวิเคราะห์เป็นการประเมินโดย AI จากภาพถ่าย เพื่อช่วยติดตามสัดส่วนอาหารทั่วไป ไม่ใช่คำแนะนำทางการแพทย์")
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
            .navigationTitle("ผลวิเคราะห์")
            .navigationBarTitleDisplayMode(.inline)
            .confirmationDialog("ลบมื้ออาหารนี้?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("ลบมื้อนี้", role: .destructive) {
                    Task {
                        await store.deleteMeal(currentMeal)
                        dismiss()
                    }
                }
                Button("ยกเลิก", role: .cancel) {}
            } message: {
                Text("รูปและผลวิเคราะห์ของมื้อนี้จะถูกลบออกจากเครื่องและคลาวด์")
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("เสร็จ") {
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
