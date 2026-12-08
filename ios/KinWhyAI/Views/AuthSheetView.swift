import SwiftUI

struct AuthSheetView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss

    @State private var isSignUp = false
    @State private var email = ""
    @State private var password = ""
    @State private var showPassword = false
    @State private var isLoading = false
    @State private var isGoogleLoading = false
    @State private var showAddAccountForm = false
    @State private var switchingUserId: String? = nil
    @State private var errorMsg: String?
    @State private var infoMsg: String?
    @State private var showEditNameAlert = false
    @State private var nameDraft = ""
    @State private var showNameOnboarding = false
    @State private var onboardingName = ""
    @State private var isSavingOnboarding = false

    @FocusState private var focusedField: AuthField?
    @FocusState private var onboardingFocused: Bool

    private enum AuthField {
        case email
        case password
    }

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(spacing: 18) {
                    if showNameOnboarding {
                        nameOnboardingView
                    } else if let session = store.supabase.session, !showAddAccountForm {
                        accountSwitcherView(activeSession: session)
                    } else {
                        loginFormView
                    }
                }
                .padding(.horizontal, 22)
                .padding(.top, 8)
                .padding(.bottom, 32)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(KinWhyBackdrop())
            .navigationTitle(!showNameOnboarding && store.supabase.session != nil && !showAddAccountForm ? "สลับบัญชี" : "")
            .navigationBarTitleDisplayMode(.inline)
            .alert("เปลี่ยนชื่อแสดงผล", isPresented: $showEditNameAlert) {
                TextField("เช่น คุณสมชาย, แม่แดง", text: $nameDraft)
                Button("บันทึก") {
                    Task { await store.updateMyDisplayName(nameDraft) }
                }
                Button("ยกเลิก", role: .cancel) {}
            } message: {
                Text("ชื่อนี้จะแสดงบนโปรไฟล์ของคุณและให้ครอบครัว/ผู้ดูแลเห็น")
            }
            .toolbar {
                if showAddAccountForm && store.supabase.session != nil && !showNameOnboarding {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("ย้อนกลับ") {
                            withAnimation(KinWhyMotion.snappy) {
                                showAddAccountForm = false
                                errorMsg = nil
                                infoMsg = nil
                            }
                        }
                    }
                }
                if !showNameOnboarding {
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
        }
        .preferredColorScheme(store.themeMode.colorScheme)
    }

    // MARK: - First-Time Name Onboarding

    private var nameOnboardingView: some View {
        VStack(spacing: 22) {
            VStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: KinWhyRadius.card, style: .continuous)
                        .fill(KinWhyTheme.pillSurface)
                        .frame(width: 68, height: 68)
                    LucideIcon("user", size: 28)
                        .foregroundStyle(KinWhyTheme.foreground)
                }

                Text("ตั้งชื่อของคุณ")
                    .kwFont(24, weight: .bold)
                    .foregroundStyle(KinWhyTheme.foreground)

                Text("ใช้เป็นชื่อบัญชีและชื่อแสดงผลให้ครอบครัวเห็น\n(เปลี่ยนชื่อแสดงผลได้ภายหลังในตั้งค่า)")
                    .font(.caption)
                    .foregroundStyle(KinWhyTheme.mutedForeground)
                    .multilineTextAlignment(.center)
                    .lineSpacing(2)
            }
            .padding(.top, 16)

            VStack(spacing: 14) {
                TextField("เช่น คุณสมชาย, แม่แดง", text: $onboardingName)
                    .textInputAutocapitalization(.words)
                    .submitLabel(.done)
                    .focused($onboardingFocused)
                    .onSubmit {
                        if !onboardingName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Task { await saveOnboardingName(onboardingName) }
                        }
                    }
                    .font(.subheadline)
                    .padding(.horizontal, 14)
                    .frame(height: 50)
                    .background(RoundedRectangle(cornerRadius: KinWhyRadius.chip, style: .continuous).fill(KinWhyTheme.pillSurface))
                    .overlay(
                        RoundedRectangle(cornerRadius: KinWhyRadius.chip, style: .continuous)
                            .stroke(onboardingFocused ? KinWhyTheme.primary : KinWhyTheme.border, lineWidth: onboardingFocused ? 1.4 : 1)
                    )

                Button {
                    Task { await saveOnboardingName(onboardingName) }
                } label: {
                    HStack {
                        if isSavingOnboarding {
                            ProgressView().tint(KinWhyTheme.primaryButtonForeground)
                        } else {
                            Text("เริ่มต้นใช้งาน")
                                .font(.subheadline.weight(.bold))
                        }
                    }
                    .foregroundStyle(KinWhyTheme.primaryButtonForeground)
                    .frame(maxWidth: .infinity)
                    .frame(height: 50)
                    .background(Capsule(style: .continuous).fill(KinWhyTheme.primary))
                    .opacity(onboardingName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.5 : 1.0)
                }
                .buttonStyle(PressableStyle(scale: 0.97))
                .disabled(isSavingOnboarding || onboardingName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

                Button("ข้ามไปก่อน") {
                    Task { await saveOnboardingName("") }
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(KinWhyTheme.mutedForeground)
                .padding(.top, 2)
                .disabled(isSavingOnboarding)
            }
            .ceramicCard(cornerRadius: KinWhyRadius.hero, padding: 18)
        }
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                onboardingFocused = true
            }
        }
    }

    private func saveOnboardingName(_ name: String) async {
        isSavingOnboarding = true
        await store.completeInitialNameSetup(name)
        isSavingOnboarding = false
        showNameOnboarding = false
        dismiss()
    }

    // MARK: - Instagram-Style 1-Tap Account Switcher

    private func accountSwitcherView(activeSession: SupabaseSession) -> some View {
        let accounts = store.supabase.savedSessions.isEmpty ? [activeSession] : store.supabase.savedSessions

        return VStack(spacing: 16) {
            // Saved Accounts List (1-tap switch + Add account)
            VStack(spacing: 0) {
                ForEach(Array(accounts.enumerated()), id: \.element.userId) { idx, acc in
                    let isActive = acc.userId == activeSession.userId
                    let isSwitchingThis = switchingUserId == acc.userId
                    let name = store.savedAccountDisplayName(for: acc)
                    let initial = name.first.map { String($0).uppercased() } ?? "K"

                    Button {
                        if !isActive {
                            Task { await performAccountSwitch(to: acc) }
                        }
                    } label: {
                        HStack(spacing: 12) {
                            Text(initial)
                                .font(.headline.weight(.bold))
                                .foregroundStyle(isActive ? KinWhyTheme.primaryButtonForeground : KinWhyTheme.foreground)
                                .frame(width: 44, height: 44)
                                .background(
                                    Circle().fill(isActive ? KinWhyTheme.primary : KinWhyTheme.pillSurface)
                                )
                                .overlay(
                                    Circle().stroke(isActive ? KinWhyTheme.primary.opacity(0.3) : KinWhyTheme.border, lineWidth: 1)
                                )

                            VStack(alignment: .leading, spacing: 2) {
                                Text(name)
                                    .font(.subheadline.weight(isActive ? .bold : .semibold))
                                    .foregroundStyle(KinWhyTheme.foreground)
                                    .lineLimit(1)
                                Text(acc.email)
                                    .font(.caption)
                                    .foregroundStyle(KinWhyTheme.mutedForeground)
                                    .lineLimit(1)
                            }

                            Spacer()

                            if isSwitchingThis {
                                ProgressView()
                                    .scaleEffect(0.85)
                            } else if isActive {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.system(size: 22))
                                    .foregroundStyle(KinWhyTheme.primary)
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(switchingUserId != nil)

                    Divider().padding(.leading, 70)
                }

                // + Add Account Row
                Button {
                    withAnimation(KinWhyMotion.snappy) {
                        email = ""
                        password = ""
                        isSignUp = false
                        errorMsg = nil
                        infoMsg = nil
                        showAddAccountForm = true
                    }
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "plus")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(KinWhyTheme.foreground)
                            .frame(width: 44, height: 44)
                            .background(Circle().fill(KinWhyTheme.pillSurface))
                            .overlay(Circle().stroke(KinWhyTheme.border, lineWidth: 1))

                        Text("เพิ่มบัญชี KinWhy")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(KinWhyTheme.foreground)

                        Spacer()
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(switchingUserId != nil)
            }
            .ceramicCard(cornerRadius: KinWhyRadius.hero, padding: 6)

            // Active Account Info & Actions
            VStack(spacing: 0) {
                Button {
                    nameDraft = store.myDisplayName.isEmpty ? store.currentUserDisplayName : store.myDisplayName
                    showEditNameAlert = true
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "pencil")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(KinWhyTheme.foreground)
                            .frame(width: 32, height: 32)
                            .background(RoundedRectangle(cornerRadius: KinWhyRadius.chip, style: .continuous).fill(KinWhyTheme.pillSurface))

                        VStack(alignment: .leading, spacing: 2) {
                            Text("เปลี่ยนชื่อแสดงผล")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(KinWhyTheme.foreground)
                            Text("โปรไฟล์ \(NutritionEngine.getProfile(store.profileId).code) · ดูแล \(store.followedPatients.count) คน")
                                .font(.caption)
                                .foregroundStyle(KinWhyTheme.mutedForeground)
                        }

                        Spacer()

                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(KinWhyTheme.mutedForeground.opacity(0.6))
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Divider().padding(.leading, 58)

                Button(role: .destructive) {
                    Task { await signOutActiveAndFallback() }
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "rectangle.portrait.and.arrow.right")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(KinWhyTheme.destructive)
                            .frame(width: 32, height: 32)
                            .background(RoundedRectangle(cornerRadius: KinWhyRadius.chip, style: .continuous).fill(KinWhyTheme.destructive.opacity(0.10)))

                        Text("ออกจากระบบบัญชีนี้")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(KinWhyTheme.destructive)

                        Spacer()
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .ceramicCard(cornerRadius: KinWhyRadius.card, padding: 4)
            .disabled(switchingUserId != nil)
        }
        .padding(.top, 4)
    }

    // MARK: - Editorial Liquid Glass Login / Sign-Up View

    private var loginFormView: some View {
        VStack(alignment: .leading, spacing: 26) {
            VStack(alignment: .leading, spacing: 6) {
                Text(isSignUp ? "สร้างบัญชี KinWhy" : "ยินดีต้อนรับกลับ")
                    .kwFont(30, weight: .bold)
                    .foregroundStyle(KinWhyTheme.foreground)

                Text(isSignUp ? "เริ่มต้นดูแลโภชนาการของคุณและครอบครัว" : "ดูแลมื้ออาหารของคุณและคนที่คุณรัก")
                    .font(.subheadline)
                    .foregroundStyle(KinWhyTheme.mutedForeground)
            }
            .padding(.top, 28)

            if store.supabaseURL.isEmpty || store.supabaseAnonKey.isEmpty {
                bannerRow(
                    icon: "exclamationmark.triangle.fill",
                    text: "ยังไม่ได้ตั้งค่า Supabase ใน Secrets.xcconfig",
                    tint: KinWhyTheme.ok
                )
            }

            VStack(spacing: 14) {
                HStack(spacing: 12) {
                    Image(systemName: "envelope.fill")
                        .font(.subheadline)
                        .foregroundStyle(focusedField == .email ? KinWhyTheme.primary : KinWhyTheme.mutedForeground)
                        .frame(width: 20)
                    TextField("อีเมลของคุณ", text: $email)
                        .keyboardType(.emailAddress)
                        .textContentType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.next)
                        .focused($focusedField, equals: .email)
                        .onSubmit { focusedField = .password }
                        .font(.subheadline)
                }
                .padding(.horizontal, 18)
                .frame(height: 54)
                .background(
                    Capsule(style: .continuous)
                        .fill(.ultraThinMaterial)
                        .overlay(Capsule(style: .continuous).fill(KinWhyTheme.pillSurface))
                )
                .overlay(
                    Capsule(style: .continuous)
                        .stroke(focusedField == .email ? KinWhyTheme.primary : KinWhyTheme.border, lineWidth: focusedField == .email ? 1.4 : 1)
                )

                HStack(spacing: 12) {
                    Image(systemName: "lock.fill")
                        .font(.subheadline)
                        .foregroundStyle(focusedField == .password ? KinWhyTheme.primary : KinWhyTheme.mutedForeground)
                        .frame(width: 20)
                    Group {
                        if showPassword {
                            TextField("รหัสผ่าน", text: $password)
                        } else {
                            SecureField("รหัสผ่าน", text: $password)
                        }
                    }
                    .textContentType(isSignUp ? .newPassword : .password)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.go)
                    .focused($focusedField, equals: .password)
                    .onSubmit {
                        if !email.isEmpty && !password.isEmpty {
                            Task { await submitEmail() }
                        }
                    }
                    .font(.subheadline)

                    Button {
                        showPassword.toggle()
                    } label: {
                        Image(systemName: showPassword ? "eye.slash.fill" : "eye.fill")
                            .font(.caption)
                            .foregroundStyle(KinWhyTheme.mutedForeground)
                            .frame(width: 28, height: 28)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(showPassword ? "ซ่อนรหัสผ่าน" : "แสดงรหัสผ่าน")
                }
                .padding(.horizontal, 18)
                .frame(height: 54)
                .background(
                    Capsule(style: .continuous)
                        .fill(.ultraThinMaterial)
                        .overlay(Capsule(style: .continuous).fill(KinWhyTheme.pillSurface))
                )
                .overlay(
                    Capsule(style: .continuous)
                        .stroke(focusedField == .password ? KinWhyTheme.primary : KinWhyTheme.border, lineWidth: focusedField == .password ? 1.4 : 1)
                )
            }

            if let errorMsg {
                bannerRow(icon: "exclamationmark.circle.fill", text: errorMsg, tint: KinWhyTheme.destructive)
            }

            if let infoMsg {
                bannerRow(icon: "checkmark.circle.fill", text: infoMsg, tint: KinWhyTheme.good)
            }

            Button {
                focusedField = nil
                Task { await submitEmail() }
            } label: {
                HStack {
                    if isLoading {
                        ProgressView().tint(KinWhyTheme.primaryButtonForeground)
                    } else {
                        Text(isSignUp ? "สร้างบัญชีใหม่" : "เข้าสู่ระบบ")
                            .font(.subheadline.weight(.bold))
                    }
                }
                .foregroundStyle(KinWhyTheme.primaryButtonForeground)
                .frame(maxWidth: .infinity)
                .frame(height: 54)
                .background(Capsule(style: .continuous).fill(KinWhyTheme.primary))
                .opacity((email.isEmpty || password.isEmpty) ? 0.45 : 1.0)
            }
            .buttonStyle(PressableStyle(scale: 0.97))
            .disabled(isLoading || isGoogleLoading || email.isEmpty || password.isEmpty)

            HStack(spacing: 12) {
                Rectangle().fill(KinWhyTheme.border).frame(height: 1)
                Text("หรือ")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(KinWhyTheme.mutedForeground)
                Rectangle().fill(KinWhyTheme.border).frame(height: 1)
            }

            Button {
                Task { await signInGoogle() }
            } label: {
                HStack(spacing: 10) {
                    if isGoogleLoading {
                        ProgressView()
                            .tint(KinWhyTheme.foreground)
                    } else {
                        GoogleGMark()
                            .frame(width: 20, height: 20)
                        Text("ดำเนินการต่อด้วย Google")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(KinWhyTheme.foreground)
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: 54)
                .background(
                    Capsule(style: .continuous)
                        .fill(.ultraThinMaterial)
                        .overlay(Capsule(style: .continuous).fill(KinWhyTheme.pillSurface))
                )
                .overlay(Capsule(style: .continuous).stroke(KinWhyTheme.border, lineWidth: 1))
            }
            .buttonStyle(PressableStyle(scale: 0.97))
            .disabled(isGoogleLoading || isLoading)
            .accessibilityLabel("เข้าสู่ระบบด้วย Google")

            HStack(spacing: 5) {
                Spacer()
                Text(isSignUp ? "มีบัญชีอยู่แล้ว?" : "ยังไม่มีบัญชี?")
                    .font(.caption)
                    .foregroundStyle(KinWhyTheme.mutedForeground)
                Button(isSignUp ? "เข้าสู่ระบบ" : "สมัครสมาชิก") {
                    withAnimation(KinWhyMotion.snappy) {
                        isSignUp.toggle()
                        errorMsg = nil
                        infoMsg = nil
                    }
                }
                .font(.caption.weight(.bold))
                .foregroundStyle(KinWhyTheme.foreground)
                Spacer()
            }
            .padding(.top, 4)
        }
    }

    private func bannerRow(icon: String, text: String, tint: Color) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon)
                .font(.caption.weight(.semibold))
                .foregroundStyle(tint)
                .padding(.top, 1)
            Text(text)
                .font(.caption)
                .foregroundStyle(tint)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: KinWhyRadius.chip, style: .continuous).fill(tint.opacity(0.10)))
    }

    // MARK: - Actions

    private func performAccountSwitch(to account: SupabaseSession) async {
        switchingUserId = account.userId
        errorMsg = nil
        infoMsg = nil
        let ok = await store.switchToAccount(account)
        switchingUserId = nil
        if ok {
            dismiss()
        } else {
            email = account.email
            password = ""
            isSignUp = false
            infoMsg = "เซสชันหมดอายุ กรุณาเข้าสู่ระบบอีกครั้ง"
            showAddAccountForm = true
        }
    }

    private func signOutActiveAndFallback() async {
        await store.handleSignOut()
        if let next = store.supabase.savedSessions.first {
            _ = await store.switchToAccount(next)
            dismiss()
        } else {
            store.notify("ออกจากระบบแล้ว")
            dismiss()
        }
    }

    private func signInGoogle() async {
        isGoogleLoading = true
        errorMsg = nil
        infoMsg = nil
        defer { isGoogleLoading = false }

        do {
            try await store.supabase.signInWithGoogle(url: store.supabaseURL, anonKey: store.supabaseAnonKey)
            await store.refreshMyProfile()
            await store.refreshMeals()
            await store.refreshCaregiverLinks()
            showAddAccountForm = false
            if store.needsInitialNameSetup {
                onboardingName = ""
                withAnimation(KinWhyMotion.snappy) {
                    showNameOnboarding = true
                }
            } else {
                store.notify("เข้าสู่ระบบด้วย Google แล้ว")
                dismiss()
            }
        } catch let err as SupabaseError {
            if case .cancelled = err { return }
            errorMsg = err.localizedDescription
        } catch {
            errorMsg = error.localizedDescription
        }
    }

    private func submitEmail() async {
        isLoading = true
        errorMsg = nil
        infoMsg = nil
        defer { isLoading = false }

        do {
            if isSignUp {
                let signedInNow = try await store.supabase.signUp(
                    email: email,
                    password: password,
                    url: store.supabaseURL,
                    anonKey: store.supabaseAnonKey
                )
                if signedInNow {
                    await store.refreshMyProfile()
                    await store.refreshMeals()
                    await store.refreshCaregiverLinks()
                    showAddAccountForm = false
                    if store.needsInitialNameSetup {
                        onboardingName = ""
                        withAnimation(KinWhyMotion.snappy) {
                            showNameOnboarding = true
                        }
                    } else {
                        store.notify("สมัครและเข้าสู่ระบบแล้ว")
                        dismiss()
                    }
                } else {
                    infoMsg = "ส่งอีเมลยืนยันไปแล้ว กรุณาเช็กกล่องข้อความแล้วกลับมาเข้าสู่ระบบ"
                }
            } else {
                try await store.supabase.signIn(
                    email: email,
                    password: password,
                    url: store.supabaseURL,
                    anonKey: store.supabaseAnonKey
                )
                await store.refreshMyProfile()
                await store.refreshMeals()
                await store.refreshCaregiverLinks()
                showAddAccountForm = false
                if store.needsInitialNameSetup {
                    onboardingName = ""
                    withAnimation(KinWhyMotion.snappy) {
                        showNameOnboarding = true
                    }
                } else {
                    store.notify("เข้าสู่ระบบแล้ว")
                    dismiss()
                }
            }
        } catch {
            errorMsg = error.localizedDescription
        }
    }
}

private struct GoogleGMark: View {
    var body: some View {
        ZStack {
            Circle()
                .trim(from: 0.08, to: 0.30)
                .stroke(Color(hex: 0x4285F4), style: StrokeStyle(lineWidth: 3.4, lineCap: .butt))
            Circle()
                .trim(from: 0.30, to: 0.56)
                .stroke(Color(hex: 0x34A853), style: StrokeStyle(lineWidth: 3.4, lineCap: .butt))
            Circle()
                .trim(from: 0.56, to: 0.72)
                .stroke(Color(hex: 0xFBBC05), style: StrokeStyle(lineWidth: 3.4, lineCap: .butt))
            Circle()
                .trim(from: 0.72, to: 0.96)
                .stroke(Color(hex: 0xEA4335), style: StrokeStyle(lineWidth: 3.4, lineCap: .butt))
            Rectangle()
                .fill(Color(hex: 0x4285F4))
                .frame(width: 8, height: 3.2)
                .offset(x: 4)
        }
        .rotationEffect(.degrees(-12))
    }
}
