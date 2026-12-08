import SwiftUI

struct DeviceView: View {
    @EnvironmentObject private var store: AppStore
    @Binding var openCameraSheetRequested: Bool

    @State private var isCreatingInvite = false
    @State private var showFollowSheet = false
    @State private var showCameraSheet = false
    @State private var showAuthSheet = false
    @State private var selectedPatient: PatientTarget? = nil
    @State private var linkToRevoke: CaregiverLink? = nil

    init(openCameraSheetRequested: Binding<Bool> = .constant(false)) {
        self._openCameraSheetRequested = openCameraSheetRequested
    }

    private static let hmFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()

    private struct PatientTarget: Identifiable {
        let id: String
        let link: CaregiverLink
        let index: Int
    }

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 20) {
                    headerSection

                    if store.ble.state != .disconnected {
                        liveCameraPill
                    }

                    if store.supabase.session == nil {
                        signedOutPrompt
                    } else {
                        followingList
                        Divider().overlay(KinWhyTheme.border)
                        inviteCodeStrip

                        if !store.activeOutgoingCaregivers.isEmpty {
                            Divider().overlay(KinWhyTheme.border)
                            activeCaregiversList
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 14)
                .padding(.bottom, 120)
            }
            .background(KinWhyBackdrop())
            .navigationBarHidden(true)
            .refreshable {
                await store.refreshCaregiverLinks()
            }
            .sheet(isPresented: $showAuthSheet) {
                AuthSheetView()
            }
            .sheet(isPresented: $showFollowSheet) {
                FollowByCodeSheet()
                    .presentationDetents([.medium])
                    .presentationDragIndicator(.visible)
            }
            .sheet(isPresented: $showCameraSheet) {
                PendantCameraSheet()
                    .presentationDetents([.medium])
                    .presentationDragIndicator(.visible)
            }
            .sheet(item: $selectedPatient) { target in
                PatientProfileView(link: target.link, fallbackIndex: target.index)
            }
            .onChange(of: openCameraSheetRequested) { _, requested in
                if requested {
                    showCameraSheet = true
                    openCameraSheetRequested = false
                }
            }
            .onAppear {
                if openCameraSheetRequested {
                    showCameraSheet = true
                    openCameraSheetRequested = false
                }
            }
            .confirmationDialog(
                linkToRevoke?.status == "active" ? "ยกเลิกสิทธิ์ผู้ดูแลคนนี้?" : "ยกเลิกรหัสเชิญนี้?",
                isPresented: Binding(
                    get: { linkToRevoke != nil },
                    set: { if !$0 { linkToRevoke = nil } }
                ),
                titleVisibility: .visible
            ) {
                Button("ยืนยันการยกเลิก", role: .destructive) {
                    if let target = linkToRevoke {
                        linkToRevoke = nil
                        Task { await store.revokeInviteLink(target.id) }
                    }
                }
                Button("ปิด", role: .cancel) {
                    linkToRevoke = nil
                }
            } message: {
                if linkToRevoke?.status == "active" {
                    Text("ผู้ดูแลคนนี้จะไม่สามารถดูมื้ออาหารของคุณได้อีกต่อไป")
                } else {
                    Text("รหัสเชิญนี้จะไม่สามารถใช้งานได้อีก")
                }
            }
        }
    }

    // MARK: - Header (+ Menu for Follow & Pendant Camera)

    private var headerSection: some View {
        HStack(alignment: .center) {
            Text("การดูแล")
                .kwFont(30, weight: .bold)
                .foregroundStyle(KinWhyTheme.foreground)

            Spacer()

            Menu {
                if store.supabase.session != nil {
                    Button {
                        showFollowSheet = true
                    } label: {
                        Label("ติดตามด้วยรหัส 6 หลัก", systemImage: "person.badge.plus")
                    }
                }

                Button {
                    showCameraSheet = true
                } label: {
                    Label("เชื่อมกล้องห้อยคอ (BLE)", systemImage: "dot.radiowaves.left.and.right")
                }
            } label: {
                LucideIcon("plus", size: 17)
                    .foregroundStyle(KinWhyTheme.foreground)
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(KinWhyTheme.pillSurface))
            }
            .accessibilityLabel("เพิ่มผู้ติดตามหรือเชื่อมกล้อง")
        }
    }

    // MARK: - Live BLE Status Strip (visible only when connected/scanning)

    private var liveCameraPill: some View {
        Button {
            showCameraSheet = true
        } label: {
            HStack(spacing: 10) {
                Circle()
                    .fill(store.ble.state.isLive ? KinWhyTheme.good : KinWhyTheme.carb)
                    .frame(width: 7, height: 7)
                Text(store.ble.connectedDeviceName ?? "กล้องห้อยคอ BLE")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(KinWhyTheme.foreground)
                Text("· \(store.ble.state.labelTh)")
                    .font(.caption)
                    .foregroundStyle(KinWhyTheme.mutedForeground)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(KinWhyTheme.mutedForeground.opacity(0.6))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(Capsule().fill(KinWhyTheme.pillSurface))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Signed Out

    private var signedOutPrompt: some View {
        HStack(spacing: 12) {
            Image(systemName: "person.2.fill")
                .font(.subheadline)
                .foregroundStyle(KinWhyTheme.mutedForeground)
                .frame(width: 44, height: 44)
                .background(Circle().fill(KinWhyTheme.pillSurface))

            VStack(alignment: .leading, spacing: 2) {
                Text("ครอบครัว & ผู้ดูแล")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(KinWhyTheme.foreground)
                Text("เข้าสู่ระบบเพื่อติดตามและแชร์")
                    .font(.caption)
                    .foregroundStyle(KinWhyTheme.mutedForeground)
            }

            Spacer()

            Button("เข้าสู่ระบบ") {
                showAuthSheet = true
            }
            .font(.caption.weight(.bold))
            .foregroundStyle(KinWhyTheme.primaryButtonForeground)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Capsule().fill(KinWhyTheme.primary))
            .buttonStyle(PressableStyle(scale: 0.95))
        }
    }

    // MARK: - Block 1: Following List (IG People Style)

    private var followingList: some View {
        let followed = store.followedPatients
        return VStack(alignment: .leading, spacing: 12) {
            Text("กำลังติดตาม")
                .font(.caption.weight(.semibold))
                .foregroundStyle(KinWhyTheme.mutedForeground)

            if followed.isEmpty {
                Button {
                    showFollowSheet = true
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "plus")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(KinWhyTheme.foreground)
                            .frame(width: 44, height: 44)
                            .background(Circle().fill(KinWhyTheme.pillSurface))

                        VStack(alignment: .leading, spacing: 2) {
                            Text("ติดตามผู้สูงอายุ / คนไข้")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(KinWhyTheme.foreground)
                            Text("กรอกรหัส 6 หลักจากอีกเครื่อง")
                                .font(.caption)
                                .foregroundStyle(KinWhyTheme.mutedForeground)
                        }

                        Spacer()

                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(KinWhyTheme.mutedForeground.opacity(0.6))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else {
                VStack(spacing: 12) {
                    let todayStart = Calendar.current.startOfDay(for: Date())
                    ForEach(Array(followed.enumerated()), id: \.element.id) { idx, link in
                        let realName = store.patientRealName(for: link, index: idx)
                        let tag = store.patientNicknameTag(for: link.patientId)
                        let initial = realName.first.map { String($0).uppercased() } ?? "K"
                        let foodMeals = (store.patientMealsById[link.patientId] ?? [])
                            .filter { $0.status == .done && $0.isFood }
                            .sorted { $0.createdAt > $1.createdAt }
                        let todayMeals = foodMeals.filter { $0.createdAt >= todayStart }
                        let todayScored = todayMeals.filter { $0.hasRatio }
                        let todayBalance = NutritionEngine.dailyBalance(
                            meals: todayScored.map { DailyMealInput(ratio: $0.ratio, weight: $0.mealWeight, mealType: $0.mealType) },
                            profile: store.patientProfileId(for: link.patientId)
                        )
                        let statusSubtitle = todayMeals.first.map {
                            "ล่าสุด \(Self.hmFormatter.string(from: $0.createdAt)) น."
                        } ?? "วันนี้ยังไม่บันทึก"

                        Button {
                            selectedPatient = PatientTarget(id: link.id, link: link, index: idx)
                        } label: {
                            HStack(spacing: 12) {
                                Text(initial)
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(KinWhyTheme.primaryButtonForeground)
                                    .frame(width: 44, height: 44)
                                    .background(Circle().fill(KinWhyTheme.primary))

                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 6) {
                                        Text(realName)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(KinWhyTheme.foreground)
                                            .lineLimit(1)
                                        if let tag {
                                            Text(tag)
                                                .font(.caption2.weight(.semibold))
                                                .foregroundStyle(KinWhyTheme.brand)
                                                .lineLimit(1)
                                        }
                                    }
                                    Text(statusSubtitle)
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(KinWhyTheme.mutedForeground)
                                        .lineLimit(1)
                                }

                                Spacer()

                                if let bal = todayBalance {
                                    Text("\(bal.score)")
                                        .font(.caption.weight(.bold).monospacedDigit())
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 4)
                                        .background(Capsule().fill(KinWhyTheme.scoreColor(bal.score)))
                                }

                                Image(systemName: "chevron.right")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(KinWhyTheme.mutedForeground.opacity(0.6))
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    // MARK: - Block 2: Compact Invite Strip

    private var inviteCodeStrip: some View {
        let pending = store.pendingOutgoingInvite
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("รหัสเชิญของคุณ")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(KinWhyTheme.mutedForeground)

                if let pending {
                    Text(Self.formatInviteCode(pending.inviteCode))
                        .font(.title3.weight(.bold).monospaced())
                        .foregroundStyle(KinWhyTheme.foreground)
                        .tracking(2)
                } else {
                    Text("ให้ครอบครัวหรือแพทย์กรอก")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(KinWhyTheme.foreground)
                }
            }

            Spacer()

            if let pending {
                HStack(spacing: 8) {
                    Button {
                        UIPasteboard.general.string = pending.inviteCode
                        store.notify("คัดลอกรหัส \(pending.inviteCode) แล้ว")
                    } label: {
                        Image(systemName: "doc.on.doc")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(KinWhyTheme.foreground)
                            .frame(width: 34, height: 34)
                            .background(Circle().fill(KinWhyTheme.pillSurface))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("คัดลอกรหัสเชิญ")

                    ShareLink(item: "รหัสเชิญติดตามอาหาร KinWhy AI ของฉัน: \(pending.inviteCode)") {
                        Image(systemName: "square.and.arrow.up")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(KinWhyTheme.primaryButtonForeground)
                            .frame(width: 34, height: 34)
                            .background(Circle().fill(KinWhyTheme.primary))
                    }

                    Button(role: .destructive) {
                        linkToRevoke = pending
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(KinWhyTheme.mutedForeground)
                            .frame(width: 34, height: 34)
                            .background(Circle().fill(KinWhyTheme.pillSurface))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("ยกเลิกรหัสนี้")
                }
            } else {
                Button {
                    Task {
                        isCreatingInvite = true
                        await store.createInviteCode()
                        isCreatingInvite = false
                    }
                } label: {
                    Group {
                        if isCreatingInvite {
                            ProgressView().scaleEffect(0.8)
                        } else {
                            Text("สร้างรหัส")
                                .font(.caption.weight(.bold))
                        }
                    }
                    .foregroundStyle(KinWhyTheme.foreground)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(Capsule().fill(KinWhyTheme.pillSurface))
                }
                .buttonStyle(PressableStyle(scale: 0.95))
                .disabled(isCreatingInvite)
            }
        }
    }

    private var activeCaregiversList: some View {
        let active = store.activeOutgoingCaregivers
        return VStack(alignment: .leading, spacing: 10) {
            Text("ผู้ที่ติดตามคุณ (\(active.count))")
                .font(.caption.weight(.semibold))
                .foregroundStyle(KinWhyTheme.mutedForeground)

            ForEach(Array(active.enumerated()), id: \.element.id) { idx, link in
                HStack(spacing: 12) {
                    let caregiverName = store.caregiverDisplayName(for: link, index: idx)
                    let initial = caregiverName.first.map { String($0).uppercased() } ?? "K"

                    Text(initial)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(KinWhyTheme.foreground)
                        .frame(width: 34, height: 34)
                        .background(Circle().fill(KinWhyTheme.pillSurface))

                    VStack(alignment: .leading, spacing: 2) {
                        Text(caregiverName)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(KinWhyTheme.foreground)
                        Text("รหัส \(link.inviteCode)")
                            .font(.caption2.monospaced())
                            .foregroundStyle(KinWhyTheme.mutedForeground)
                    }

                    Spacer()

                    Button("ยกเลิก", role: .destructive) {
                        linkToRevoke = link
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(KinWhyTheme.destructive)
                }
            }
        }
    }

    private static func formatInviteCode(_ code: String) -> String {
        let clean = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard clean.count == 6 else { return clean }
        let mid = clean.index(clean.startIndex, offsetBy: 3)
        return "\(clean[..<mid]) \(clean[mid...])"
    }
}

// MARK: - Sheet 1: Follow by 6-Digit Code

struct FollowByCodeSheet: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    var onRequireAuth: (() -> Void)? = nil

    @State private var inviteInput = ""
    @State private var nicknameInput = ""
    @State private var isSubmitting = false
    @FocusState private var codeFocused: Bool

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                if store.supabase.session == nil {
                    Text("กรุณาเข้าสู่ระบบก่อนใช้รหัส 6 หลักติดตามผู้ที่ดูแล")
                        .font(.subheadline)
                        .foregroundStyle(KinWhyTheme.mutedForeground)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    Button("เข้าสู่ระบบ") {
                        dismiss()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                            onRequireAuth?()
                        }
                    }
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(KinWhyTheme.primaryButtonForeground)
                    .frame(maxWidth: .infinity)
                    .frame(height: 50)
                    .background(Capsule().fill(KinWhyTheme.primary))
                    .buttonStyle(PressableStyle(scale: 0.97))

                    Spacer()
                } else {
                    Text("กรอกรหัส 6 หลักที่สร้างจากเครื่องผู้สูงอายุเพื่อเริ่มติดตามมื้ออาหาร")
                        .font(.caption)
                        .foregroundStyle(KinWhyTheme.mutedForeground)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    TextField("รหัสเชิญ 6 หลัก", text: $inviteInput)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .focused($codeFocused)
                        .kwFont(18, weight: .semibold, mono: .full)
                        .padding(.horizontal, 16)
                        .frame(height: 52)
                        .background(RoundedRectangle(cornerRadius: KinWhyRadius.chip, style: .continuous).fill(KinWhyTheme.background))
                        .overlay(RoundedRectangle(cornerRadius: KinWhyRadius.chip, style: .continuous).stroke(codeFocused ? KinWhyTheme.primary : KinWhyTheme.border, lineWidth: codeFocused ? 1.4 : 1))

                    TextField("ชื่อเล่นช่วยจำ (ไม่บังคับ เช่น คุณคิงคนไข้)", text: $nicknameInput)
                        .font(.subheadline)
                        .padding(.horizontal, 16)
                        .frame(height: 50)
                        .background(RoundedRectangle(cornerRadius: KinWhyRadius.chip, style: .continuous).fill(KinWhyTheme.background))
                        .overlay(RoundedRectangle(cornerRadius: KinWhyRadius.chip, style: .continuous).stroke(KinWhyTheme.border, lineWidth: 1))

                    Button {
                        Task { await submit() }
                    } label: {
                        HStack {
                            if isSubmitting {
                                ProgressView().tint(KinWhyTheme.primaryButtonForeground)
                            } else {
                                Text("ติดตาม")
                                    .font(.subheadline.weight(.bold))
                            }
                        }
                        .foregroundStyle(KinWhyTheme.primaryButtonForeground)
                        .frame(maxWidth: .infinity)
                        .frame(height: 50)
                        .background(Capsule().fill(KinWhyTheme.primary))
                        .opacity(inviteInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.5 : 1.0)
                    }
                    .buttonStyle(PressableStyle(scale: 0.97))
                    .disabled(isSubmitting || inviteInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                    Spacer()
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .background(KinWhyBackdrop())
            .navigationTitle("ติดตามผู้ที่ดูแล")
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
                    .accessibilityLabel("ปิด")
                }
            }
            .onAppear {
                guard store.supabase.session != nil else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    codeFocused = true
                }
            }
        }
        .preferredColorScheme(store.themeMode.colorScheme)
    }

    private func submit() async {
        let cleanCode = inviteInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanCode.isEmpty else { return }
        isSubmitting = true
        let ok = await store.acceptInviteCode(cleanCode)
        isSubmitting = false
        if ok {
            let nick = nicknameInput.trimmingCharacters(in: .whitespacesAndNewlines)
            if !nick.isEmpty,
               let hit = store.followedPatients.first(where: {
                   $0.inviteCode.caseInsensitiveCompare(cleanCode) == .orderedSame
               }) {
                store.setPatientLabel(nick, for: hit.patientId)
            }
            dismiss()
        }
    }
}

// MARK: - Sheet 2: BLE Pendant Camera Pairing (from + Menu)

private struct PendantCameraSheet: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(spacing: 16) {
                    Text("สำหรับผู้สูงอายุ · ผู้ป่วย — เชื่อมต่อกล้องห้อยคอผ่าน Bluetooth LE")
                        .font(.caption)
                        .foregroundStyle(KinWhyTheme.mutedForeground)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    HStack(spacing: 12) {
                        ZStack {
                            Circle()
                                .fill(KinWhyTheme.pillSurface)
                                .frame(width: 46, height: 46)
                            LucideIcon(store.ble.state.isLive ? "camera" : "radio", size: 20)
                                .foregroundStyle(store.ble.state.isLive ? KinWhyTheme.brand : KinWhyTheme.foreground)
                        }

                        VStack(alignment: .leading, spacing: 2) {
                            Text(store.ble.connectedDeviceName ?? "KinWhy Cam BLE")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(KinWhyTheme.foreground)
                            if store.ble.state == .receiving {
                                Text("กำลังรับภาพ \(store.ble.receivedBytes / 1024) KB")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(KinWhyTheme.brand)
                            } else {
                                Text(store.ble.state.labelTh)
                                    .font(.caption)
                                    .foregroundStyle(KinWhyTheme.mutedForeground)
                            }
                        }
                        Spacer()
                    }
                    .ceramicCard(cornerRadius: KinWhyRadius.card, padding: 14)

                    if let err = store.ble.lastError {
                        Text(err)
                            .font(.caption)
                            .foregroundStyle(KinWhyTheme.destructive)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    if store.ble.state.isLive {
                        HStack(spacing: 10) {
                            Button("ถ่ายภาพ") {
                                store.ble.triggerRemoteCapture()
                            }
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(KinWhyTheme.primaryButtonForeground)
                            .frame(maxWidth: .infinity)
                            .frame(height: 48)
                            .background(Capsule().fill(KinWhyTheme.primary))
                            .buttonStyle(PressableStyle(scale: 0.97))

                            Button("ตัดเชื่อมต่อ") {
                                store.ble.disconnect()
                            }
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(KinWhyTheme.foreground)
                            .padding(.horizontal, 18)
                            .frame(height: 48)
                            .background(Capsule().fill(KinWhyTheme.pillSurface))
                            .buttonStyle(PressableStyle(scale: 0.97))
                        }
                    } else {
                        Button {
                            if store.ble.state == .scanning {
                                store.ble.stopScan()
                            } else {
                                store.ble.startScan()
                            }
                        } label: {
                            Text(store.ble.state == .scanning ? "หยุดค้นหา" : "ค้นหากล้องห้อยคอ")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(KinWhyTheme.primaryButtonForeground)
                                .frame(maxWidth: .infinity)
                                .frame(height: 48)
                                .background(Capsule().fill(KinWhyTheme.primary))
                        }
                        .buttonStyle(PressableStyle(scale: 0.97))
                    }

                    if !store.ble.discoveredDevices.isEmpty && !store.ble.state.isLive {
                        VStack(spacing: 0) {
                            ForEach(Array(store.ble.discoveredDevices.enumerated()), id: \.element.id) { idx, cam in
                                Button {
                                    store.ble.connect(to: cam)
                                } label: {
                                    HStack {
                                        Text(cam.name)
                                            .font(.subheadline.weight(.medium))
                                            .foregroundStyle(KinWhyTheme.foreground)
                                        Spacer()
                                        Text("เชื่อมต่อ")
                                            .font(.caption.weight(.bold))
                                            .foregroundStyle(KinWhyTheme.foreground)
                                    }
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 12)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)

                                if idx < store.ble.discoveredDevices.count - 1 {
                                    Divider()
                                }
                            }
                        }
                        .ceramicCard(cornerRadius: KinWhyRadius.card, padding: 4)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 12)
                .padding(.bottom, 24)
            }
            .background(KinWhyBackdrop())
            .navigationTitle("กล้องห้อยคอ")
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
                    .accessibilityLabel("ปิด")
                }
            }
        }
        .preferredColorScheme(store.themeMode.colorScheme)
    }
}
