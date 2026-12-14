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
                        deviceStatusCard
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
                    .presentationDetents([.medium, .large])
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

    // MARK: - Header (+ Menu for Follow & Pendant Camera)

    private var headerSection: some View {
        HStack(alignment: .center) {
            Text(store.t("การดูแล", "Care"))
                .kwFont(30, weight: .bold)
                .foregroundStyle(KinWhyTheme.foreground)

            Spacer()

            Menu {
                if store.supabase.session != nil {
                    Button {
                        showFollowSheet = true
                    } label: {
                        Label(store.t("ติดตามด้วยรหัส 6 หลัก", "Follow with 6-digit code"), systemImage: "person.badge.plus")
                    }
                }

                Button {
                    showCameraSheet = true
                } label: {
                    Label(store.t("เชื่อมกล้องห้อยคอ (BLE)", "Pair Pendant Camera (BLE)"), systemImage: "dot.radiowaves.left.and.right")
                }
            } label: {
                LucideIcon("plus", size: 17)
                    .foregroundStyle(KinWhyTheme.foreground)
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(KinWhyTheme.pillSurface))
            }
            .accessibilityLabel(store.t("เพิ่มผู้ติดตามหรือเชื่อมกล้อง", "Add person or pair camera"))
        }
    }

    // MARK: - Always-Visible BLE Status Card

    private var deviceStatusCard: some View {
        let ble = store.ble
        let isLive = ble.state.isLive
        let isSearching = ble.state == .scanning || ble.state == .connecting

        return HStack(spacing: 12) {
            Button {
                showCameraSheet = true
            } label: {
                HStack(spacing: 12) {
                    Circle()
                        .fill(
                            isLive
                                ? KinWhyTheme.good.opacity(0.15)
                                : (isSearching ? KinWhyTheme.ok.opacity(0.15) : KinWhyTheme.pillSurface)
                        )
                        .frame(width: 44, height: 44)
                        .overlay(
                            LucideIcon(isLive ? "camera" : "radio", size: 19)
                                .foregroundStyle(
                                    isLive
                                        ? KinWhyTheme.good
                                        : (isSearching ? KinWhyTheme.ok : KinWhyTheme.foreground)
                                )
                        )
                        .overlay(alignment: .bottomTrailing) {
                            if isLive {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 8, weight: .bold))
                                    .foregroundStyle(.white)
                                    .frame(width: 16, height: 16)
                                    .background(Circle().fill(KinWhyTheme.good))
                                    .overlay(Circle().stroke(KinWhyTheme.background, lineWidth: 2))
                                    .offset(x: 2, y: 2)
                            }
                        }

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(isLive ? (ble.connectedDeviceName ?? "KinWhy Cam BLE") : store.t("กล้องห้อยคอ BLE", "Pendant Camera BLE"))
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(KinWhyTheme.foreground)
                                .lineLimit(1)

                            if ble.state == .connected {
                                HStack(spacing: 4) {
                                    Circle()
                                        .fill(KinWhyTheme.good)
                                        .frame(width: 6, height: 6)
                                    Text(store.t("เชื่อมต่อแล้ว", "Connected"))
                                        .kwFont(10, weight: .bold)
                                }
                                .foregroundStyle(KinWhyTheme.good)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Capsule().fill(KinWhyTheme.good.opacity(0.15)))
                            } else if ble.state == .receiving {
                                Text(store.t("กำลังรับภาพ \(ble.receivedBytes / 1024) KB", "Receiving \(ble.receivedBytes / 1024) KB"))
                                    .kwFont(10, weight: .bold, mono: .digit)
                                    .foregroundStyle(KinWhyTheme.brand)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(Capsule().fill(KinWhyTheme.brand.opacity(0.15)))
                            }
                        }

                        Text(deviceCardSubtitle(for: ble.state))
                            .font(.caption)
                            .foregroundStyle(KinWhyTheme.mutedForeground)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isLive {
                Button {
                    KinWhyHaptics.tap()
                    ble.triggerRemoteCapture()
                } label: {
                    Text(store.t("ถ่ายภาพ", "Capture"))
                        .font(.caption.weight(.bold))
                        .foregroundStyle(KinWhyTheme.primaryButtonForeground)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Capsule().fill(KinWhyTheme.primary))
                }
                .buttonStyle(PressableStyle(scale: 0.95))
                .disabled(ble.state == .receiving)
                .opacity(ble.state == .receiving ? 0.5 : 1)
            } else {
                Button {
                    showCameraSheet = true
                } label: {
                    HStack(spacing: 4) {
                        Text(isSearching ? store.t("กำลังหา...", "Searching...") : store.t("เชื่อมต่อ", "Connect"))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(KinWhyTheme.foreground)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(Capsule().fill(KinWhyTheme.pillSurface))
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(KinWhyTheme.mutedForeground.opacity(0.6))
                    }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: KinWhyRadius.card, style: .continuous)
                .fill(
                    isLive
                        ? KinWhyTheme.good.opacity(0.08)
                        : (isSearching ? KinWhyTheme.ok.opacity(0.08) : KinWhyTheme.ceramicSurface)
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: KinWhyRadius.card, style: .continuous)
                .strokeBorder(
                    isLive
                        ? KinWhyTheme.good.opacity(0.35)
                        : (isSearching ? KinWhyTheme.ok.opacity(0.35) : KinWhyTheme.border),
                    lineWidth: (isLive || isSearching) ? 1 : 0.5
                )
        )
    }

    private func deviceCardSubtitle(for state: BLEConnectionState) -> String {
        switch state {
        case .connected: return store.t("พร้อมรับภาพอัตโนมัติ · Bluetooth LE", "Ready for auto-capture · Bluetooth LE")
        case .receiving: return store.t("กำลังส่งภาพเข้าสู่แอป...", "Transferring photo to app...")
        case .scanning: return store.t("กำลังค้นหากล้อง...", "Searching for camera...")
        case .connecting: return store.t("กำลังเชื่อมต่อ...", "Connecting...")
        case .bluetoothOff: return store.t("กรุณาเปิด Bluetooth บน iPhone", "Please turn on Bluetooth on iPhone")
        case .unauthorized: return store.t("ยังไม่ได้รับสิทธิ์ Bluetooth", "Bluetooth permission required")
        case .disconnected: return store.t("ยังไม่ได้เชื่อมต่อ", "Not connected")
        }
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
                Text(store.t("ครอบครัว & ผู้ดูแล", "Family & Caregivers"))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(KinWhyTheme.foreground)
                Text(store.t("เข้าสู่ระบบเพื่อติดตามและแชร์", "Sign in to follow & share"))
                    .font(.caption)
                    .foregroundStyle(KinWhyTheme.mutedForeground)
            }

            Spacer()

            Button(store.t("เข้าสู่ระบบ", "Sign In")) {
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
            Text(store.t("กำลังติดตาม", "Following"))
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
                            Text(store.t("ติดตามผู้สูงอายุ / คนไข้", "Follow senior / patient"))
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(KinWhyTheme.foreground)
                            Text(store.t("กรอกรหัส 6 หลักจากอีกเครื่อง", "Enter 6-digit code from their device"))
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
                            profile: store.patientProfileId(for: link.patientId),
                            lang: store.language
                        )
                        let statusSubtitle = todayMeals.first.map {
                            store.language == .en
                                ? "Latest \(L10n.hm($0.createdAt))"
                                : "ล่าสุด \(Self.hmFormatter.string(from: $0.createdAt)) น."
                        } ?? store.t("วันนี้ยังไม่บันทึก", "No meals today")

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
                                    Text("\(bal.score)%")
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
                Text(store.t("รหัสเชิญของคุณ", "Your invite code"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(KinWhyTheme.mutedForeground)

                if let pending {
                    Text(Self.formatInviteCode(pending.inviteCode))
                        .font(.title3.weight(.bold).monospaced())
                        .foregroundStyle(KinWhyTheme.foreground)
                        .tracking(2)
                } else {
                    Text(store.t("ให้ครอบครัวหรือแพทย์กรอก", "Share with family or doctor"))
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(KinWhyTheme.foreground)
                }
            }

            Spacer()

            if let pending {
                HStack(spacing: 8) {
                    Button {
                        UIPasteboard.general.string = pending.inviteCode
                        store.notify(store.t("คัดลอกรหัส \(pending.inviteCode) แล้ว", "Copied code \(pending.inviteCode)"))
                    } label: {
                        Image(systemName: "doc.on.doc")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(KinWhyTheme.foreground)
                            .frame(width: 34, height: 34)
                            .background(Circle().fill(KinWhyTheme.pillSurface))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(store.t("คัดลอกรหัสเชิญ", "Copy invite code"))

                    ShareLink(item: store.t("รหัสเชิญติดตามอาหาร KinWhy AI ของฉัน: \(pending.inviteCode)", "My KinWhy AI meal-tracking invite code: \(pending.inviteCode)")) {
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
                    .accessibilityLabel(store.t("ยกเลิกรหัสนี้", "Cancel this code"))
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
                            Text(store.t("สร้างรหัส", "Create code"))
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
            Text(store.t("ผู้ที่ติดตามคุณ (\(active.count))", "Following you (\(active.count))"))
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
                        Text(store.t("รหัส \(link.inviteCode)", "Code \(link.inviteCode)"))
                            .font(.caption2.monospaced())
                            .foregroundStyle(KinWhyTheme.mutedForeground)
                    }

                    Spacer()

                    Button(store.t("ยกเลิก", "Remove"), role: .destructive) {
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
                    Text(store.t("กรุณาเข้าสู่ระบบก่อนใช้รหัส 6 หลักติดตามผู้ที่ดูแล", "Please sign in before using a 6-digit code to follow someone."))
                        .font(.subheadline)
                        .foregroundStyle(KinWhyTheme.mutedForeground)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    Button(store.t("เข้าสู่ระบบ", "Sign In")) {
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
                    Text(store.t("กรอกรหัส 6 หลักที่สร้างจากเครื่องผู้สูงอายุเพื่อเริ่มติดตามมื้ออาหาร", "Enter the 6-digit code generated on their device to follow their meals."))
                        .font(.caption)
                        .foregroundStyle(KinWhyTheme.mutedForeground)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    TextField(store.t("รหัสเชิญ 6 หลัก", "6-digit invite code"), text: $inviteInput)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .focused($codeFocused)
                        .kwFont(18, weight: .semibold, mono: .full)
                        .padding(.horizontal, 16)
                        .frame(height: 52)
                        .background(RoundedRectangle(cornerRadius: KinWhyRadius.chip, style: .continuous).fill(KinWhyTheme.background))
                        .overlay(RoundedRectangle(cornerRadius: KinWhyRadius.chip, style: .continuous).stroke(codeFocused ? KinWhyTheme.primary : KinWhyTheme.border, lineWidth: codeFocused ? 1.4 : 1))

                    TextField(store.t("ชื่อเล่นช่วยจำ (ไม่บังคับ เช่น คุณคิงคนไข้)", "Nickname (optional, e.g. Mom)"), text: $nicknameInput)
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
                                Text(store.t("ติดตาม", "Follow"))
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
            .navigationTitle(store.t("ติดตามผู้ที่ดูแล", "Follow Someone"))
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
                    .accessibilityLabel(store.t("ปิด", "Close"))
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
    @State private var pulseActive = false

    private var ble: BLECameraManager { store.ble }
    private var isLive: Bool { ble.state.isLive }
    private var isSearching: Bool { ble.state == .scanning || ble.state == .connecting }

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(spacing: 16) {
                    heroStatusCard

                    if let guidance = bluetoothGuidance {
                        calloutCard(guidance, isError: ble.lastError != nil || ble.state == .unauthorized)
                    }

                    actionButtons

                    if !ble.discoveredDevices.isEmpty && !isLive {
                        discoveredDevicesCard
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 12)
                .padding(.bottom, 28)
            }
            .background(KinWhyBackdrop())
            .navigationTitle(store.t("กล้องห้อยคอ", "Pendant Camera"))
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
                    .accessibilityLabel(store.t("ปิด", "Close"))
                }
            }
            .onAppear { pulseActive = true }
            .onDisappear {
                if ble.state == .scanning {
                    ble.stopScan()
                }
            }
        }
        .preferredColorScheme(store.themeMode.colorScheme)
    }

    private var heroStatusCard: some View {
        VStack(spacing: 12) {
            ZStack {
                if isSearching {
                    Circle()
                        .stroke(KinWhyTheme.ok.opacity(0.35), lineWidth: 2)
                        .frame(width: 84, height: 84)
                        .scaleEffect(pulseActive ? 1.15 : 0.92)
                        .opacity(pulseActive ? 0.15 : 0.75)
                        .animation(.easeOut(duration: 1.3).repeatForever(autoreverses: false), value: pulseActive)
                } else if isLive {
                    Circle()
                        .fill(KinWhyTheme.good.opacity(0.12))
                        .frame(width: 84, height: 84)
                }

                Circle()
                    .fill(
                        isLive
                            ? KinWhyTheme.good.opacity(0.16)
                            : (isSearching ? KinWhyTheme.ok.opacity(0.15) : KinWhyTheme.pillSurface)
                    )
                    .frame(width: 72, height: 72)
                    .overlay(
                        LucideIcon(isLive ? "camera" : "radio", size: 28)
                            .foregroundStyle(
                                isLive
                                    ? KinWhyTheme.good
                                    : (isSearching ? KinWhyTheme.ok : KinWhyTheme.foreground)
                            )
                    )
                    .overlay(alignment: .bottomTrailing) {
                        if isLive {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 22))
                                .foregroundStyle(KinWhyTheme.good)
                                .background(Circle().fill(KinWhyTheme.background).padding(2))
                                .offset(x: 2, y: 2)
                        }
                    }
            }
            .frame(height: 84)

            Text(ble.connectedDeviceName ?? "KinWhy Cam BLE")
                .kwFont(16, weight: .bold)
                .foregroundStyle(KinWhyTheme.foreground)

            statusBadge

            if ble.state == .receiving {
                ProgressView()
                    .tint(KinWhyTheme.brand)
                    .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(20)
        .background(
            RoundedRectangle(cornerRadius: KinWhyRadius.hero, style: .continuous)
                .fill(isLive ? KinWhyTheme.good.opacity(0.06) : KinWhyTheme.ceramicSurface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: KinWhyRadius.hero, style: .continuous)
                .strokeBorder(isLive ? KinWhyTheme.good.opacity(0.30) : KinWhyTheme.border, lineWidth: isLive ? 1 : 0.5)
        )
    }

    @ViewBuilder
    private var statusBadge: some View {
        switch ble.state {
        case .connected:
            HStack(spacing: 6) {
                Circle().fill(KinWhyTheme.good).frame(width: 7, height: 7)
                Image(systemName: "checkmark").font(.system(size: 10, weight: .bold))
                Text(store.t("เชื่อมต่อแล้ว", "Connected")).font(.caption.weight(.bold))
            }
            .foregroundStyle(KinWhyTheme.good)
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(Capsule().fill(KinWhyTheme.good.opacity(0.15)))
        case .receiving:
            HStack(spacing: 6) {
                ProgressView().scaleEffect(0.7).tint(KinWhyTheme.brand)
                Text(store.t("กำลังรับภาพ \(ble.receivedBytes / 1024) KB", "Receiving \(ble.receivedBytes / 1024) KB"))
                    .font(.caption.weight(.bold).monospacedDigit())
            }
            .foregroundStyle(KinWhyTheme.brand)
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(Capsule().fill(KinWhyTheme.brand.opacity(0.15)))
        case .scanning:
            HStack(spacing: 6) {
                ProgressView().scaleEffect(0.7).tint(KinWhyTheme.ok)
                Text(store.t("กำลังค้นหากล้อง...", "Scanning for camera...")).font(.caption.weight(.bold))
            }
            .foregroundStyle(KinWhyTheme.ok)
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(Capsule().fill(KinWhyTheme.ok.opacity(0.15)))
        case .connecting:
            HStack(spacing: 6) {
                ProgressView().scaleEffect(0.7).tint(KinWhyTheme.ok)
                Text(store.t("กำลังเชื่อมต่อ...", "Connecting...")).font(.caption.weight(.bold))
            }
            .foregroundStyle(KinWhyTheme.ok)
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(Capsule().fill(KinWhyTheme.ok.opacity(0.15)))
        case .bluetoothOff, .unauthorized:
            Text(ble.state.label(store.language))
                .font(.caption.weight(.bold))
                .foregroundStyle(KinWhyTheme.destructive)
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(Capsule().fill(KinWhyTheme.destructive.opacity(0.14)))
        case .disconnected:
            Text(store.t("ยังไม่ได้เชื่อมต่อ", "Not connected"))
                .font(.caption.weight(.semibold))
                .foregroundStyle(KinWhyTheme.mutedForeground)
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(Capsule().fill(KinWhyTheme.pillSurface))
        }
    }

    private var bluetoothGuidance: String? {
        if let err = ble.lastError, !err.isEmpty { return err }
        if ble.state == .bluetoothOff { return store.t("กรุณาเปิด Bluetooth แล้วลองค้นหาอีกครั้ง", "Turn on Bluetooth and try scanning again.") }
        if ble.state == .unauthorized { return store.t("ไปที่ การตั้งค่า > KinWhy AI > เปิดสิทธิ์ Bluetooth", "Go to Settings > KinWhy AI > Allow Bluetooth.") }
        return nil
    }

    private func calloutCard(_ text: String, isError: Bool) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(isError ? KinWhyTheme.destructive : KinWhyTheme.mutedForeground)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(isError ? KinWhyTheme.destructive.opacity(0.10) : KinWhyTheme.pillSurface)
            )
    }

    @ViewBuilder
    private var actionButtons: some View {
        if isLive {
            HStack(spacing: 10) {
                Button {
                    KinWhyHaptics.tap()
                    ble.triggerRemoteCapture()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "camera.fill")
                            .font(.caption)
                        Text(ble.state == .receiving ? store.t("กำลังรับภาพ...", "Receiving...") : store.t("ถ่ายภาพ", "Capture"))
                    }
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(KinWhyTheme.primaryButtonForeground)
                    .frame(maxWidth: .infinity)
                    .frame(height: 48)
                    .background(Capsule().fill(KinWhyTheme.primary))
                }
                .buttonStyle(PressableStyle(scale: 0.97))
                .disabled(ble.state == .receiving)
                .opacity(ble.state == .receiving ? 0.55 : 1)

                Button(store.t("ตัดเชื่อมต่อ", "Disconnect")) {
                    ble.disconnect()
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
                if ble.state == .scanning {
                    ble.stopScan()
                } else if ble.state == .connecting {
                    ble.disconnect()
                } else {
                    ble.startScan()
                }
            } label: {
                HStack(spacing: 8) {
                    if ble.state == .connecting {
                        ProgressView().scaleEffect(0.8).tint(KinWhyTheme.primaryButtonForeground)
                    }
                    Text(
                        ble.state == .scanning
                            ? store.t("หยุดค้นหา", "Stop scanning")
                            : (ble.state == .connecting ? store.t("ยกเลิกการเชื่อมต่อ", "Cancel connecting") : store.t("ค้นหากล้องห้อยคอ", "Search for camera"))
                    )
                }
                .font(.subheadline.weight(.bold))
                .foregroundStyle(KinWhyTheme.primaryButtonForeground)
                .frame(maxWidth: .infinity)
                .frame(height: 48)
                .background(Capsule().fill(KinWhyTheme.primary))
            }
            .buttonStyle(PressableStyle(scale: 0.97))
        }
    }

    private var discoveredDevicesCard: some View {
        VStack(spacing: 0) {
            ForEach(Array(ble.discoveredDevices.enumerated()), id: \.element.id) { idx, cam in
                Button {
                    ble.connect(to: cam)
                } label: {
                    HStack(spacing: 10) {
                        Text(cam.name)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(KinWhyTheme.foreground)
                        Spacer()
                        Text(store.t("เชื่อมต่อ", "Connect"))
                            .font(.caption.weight(.bold))
                            .foregroundStyle(KinWhyTheme.foreground)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(Capsule().fill(KinWhyTheme.pillSurface))
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if idx < ble.discoveredDevices.count - 1 {
                    Divider()
                }
            }
        }
        .ceramicCard(cornerRadius: KinWhyRadius.card, padding: 6)
    }
}
