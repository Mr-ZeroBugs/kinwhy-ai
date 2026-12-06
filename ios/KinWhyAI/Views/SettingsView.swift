import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var store: AppStore

    @State private var showAuthSheet = false
    @State private var confirmClearLocal = false

    private var profile: PlateProfile {
        NutritionEngine.getProfile(store.profileId)
    }

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("ตั้งค่า")
                            .font(.system(size: 32, weight: .bold, design: .rounded))
                            .foregroundStyle(KinWhyTheme.foreground)
                        Text("โปรไฟล์จาน บัญชี และระบบ")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(KinWhyTheme.mutedForeground)
                    }

                    accountCard

                    profileCard

                    groupedLinksCard
                }
                .padding(.horizontal, 20)
                .padding(.top, 14)
                .padding(.bottom, 108)
            }
            .background(KinWhyBackdrop())
            .navigationBarHidden(true)
            .sheet(isPresented: $showAuthSheet) {
                AuthSheetView()
            }
            .confirmationDialog("ลบประวัติมื้ออาหารทั้งหมดในเครื่อง?", isPresented: $confirmClearLocal, titleVisibility: .visible) {
                Button("ลบทั้งหมด", role: .destructive) {
                    store.clearLocalMeals()
                }
                Button("ยกเลิก", role: .cancel) {}
            }
        }
    }

    // MARK: - Account Card

    private var accountCard: some View {
        Button {
            showAuthSheet = true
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

    // MARK: - Profile Card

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

    // MARK: - Grouped Navigation Links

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
                    Image(systemName: "trash.fill")
                        .font(.subheadline)
                        .foregroundStyle(store.meals.isEmpty ? KinWhyTheme.mutedForeground : KinWhyTheme.destructive)
                        .frame(width: 30, height: 30)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.black.opacity(0.05)))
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

// MARK: - Sub-views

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
