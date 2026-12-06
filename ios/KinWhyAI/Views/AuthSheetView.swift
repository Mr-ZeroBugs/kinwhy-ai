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
    @State private var errorMsg: String?
    @State private var infoMsg: String?

    @Namespace private var modeNamespace

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(spacing: 22) {
                    if let session = store.supabase.session {
                        signedInCard(session)
                    } else {
                        brandHeader
                        googleButton
                        emailDivider
                        emailAuthCard
                    }
                }
                .padding(.horizontal, 22)
                .padding(.top, 12)
                .padding(.bottom, 32)
            }
            .background(KinWhyBackdrop())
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
                            .background(Circle().fill(.ultraThinMaterial))
                            .overlay(Circle().stroke(KinWhyTheme.specularStroke, lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: - Brand Header

    private var brandHeader: some View {
        VStack(spacing: 10) {
            ZStack {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [Color(hex: 0x27A96A), KinWhyTheme.primary],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 64, height: 64)
                    .shadow(color: KinWhyTheme.primary.opacity(0.28), radius: 14, x: 0, y: 6)
                Image(systemName: "leaf.fill")
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundStyle(.white)
            }

            Text("KinWhy AI")
                .font(.system(size: 26, weight: .bold, design: .rounded))
                .foregroundStyle(KinWhyTheme.foreground)

            Text("เข้าสู่ระบบเพื่อซิงก์รูปและประวัติมื้ออาหาร")
                .font(.caption)
                .foregroundStyle(KinWhyTheme.mutedForeground)
        }
        .padding(.top, 4)
    }

    // MARK: - Google Sign-In

    private var googleButton: some View {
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
                }
                Text("ดำเนินการต่อด้วย Google")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(KinWhyTheme.foreground)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(KinWhyTheme.pillSurface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .stroke(KinWhyTheme.specularStroke, lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.06), radius: 12, x: 0, y: 4)
        }
        .buttonStyle(PressableStyle(scale: 0.97))
        .disabled(isGoogleLoading || isLoading)
    }

    private var emailDivider: some View {
        HStack(spacing: 12) {
            Rectangle().fill(KinWhyTheme.border).frame(height: 1)
            Text("หรือใช้อีเมล")
                .font(.caption2.weight(.medium))
                .foregroundStyle(KinWhyTheme.mutedForeground)
            Rectangle().fill(KinWhyTheme.border).frame(height: 1)
        }
    }

    // MARK: - Email Auth Card

    private var emailAuthCard: some View {
        VStack(spacing: 16) {
            // Mode Switcher
            HStack(spacing: 4) {
                modePill("เข้าสู่ระบบ", active: !isSignUp) {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                        isSignUp = false
                        errorMsg = nil
                        infoMsg = nil
                    }
                }
                modePill("สมัครสมาชิก", active: isSignUp) {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                        isSignUp = true
                        errorMsg = nil
                        infoMsg = nil
                    }
                }
            }
            .padding(4)
            .background(Capsule().fill(KinWhyTheme.pillSurface))

            if store.supabaseURL.isEmpty || store.supabaseAnonKey.isEmpty {
                Text("ยังไม่ได้ฝังค่า Supabase ใน Secrets.xcconfig")
                    .font(.caption)
                    .foregroundStyle(KinWhyTheme.ok)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            // Email field
            HStack(spacing: 10) {
                Image(systemName: "envelope.fill")
                    .font(.subheadline)
                    .foregroundStyle(KinWhyTheme.mutedForeground)
                    .frame(width: 20)
                TextField("อีเมล", text: $email)
                    .keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .font(.subheadline)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 13)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(KinWhyTheme.pillSurface))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(KinWhyTheme.border, lineWidth: 1))

            // Password field
            HStack(spacing: 10) {
                Image(systemName: "lock.fill")
                    .font(.subheadline)
                    .foregroundStyle(KinWhyTheme.mutedForeground)
                    .frame(width: 20)
                Group {
                    if showPassword {
                        TextField("รหัสผ่าน", text: $password)
                    } else {
                        SecureField("รหัสผ่าน", text: $password)
                    }
                }
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .font(.subheadline)

                Button {
                    showPassword.toggle()
                } label: {
                    Image(systemName: showPassword ? "eye.slash.fill" : "eye.fill")
                        .font(.caption)
                        .foregroundStyle(KinWhyTheme.mutedForeground)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 13)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(KinWhyTheme.pillSurface))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(KinWhyTheme.border, lineWidth: 1))

            if let errorMsg {
                Text(errorMsg)
                    .font(.caption)
                    .foregroundStyle(KinWhyTheme.destructive)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            if let infoMsg {
                Text(infoMsg)
                    .font(.caption)
                    .foregroundStyle(KinWhyTheme.good)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            Button {
                Task { await submitEmail() }
            } label: {
                HStack {
                    if isLoading {
                        ProgressView().tint(.white)
                    } else {
                        Text(isSignUp ? "สร้างบัญชีใหม่" : "เข้าสู่ระบบ")
                            .font(.subheadline.weight(.bold))
                    }
                }
                .foregroundStyle(.black)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(
                    Capsule(style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color(hex: 0x27A96A), KinWhyTheme.primary],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                )
                .opacity((email.isEmpty || password.isEmpty) ? 0.5 : 1.0)
            }
            .buttonStyle(PressableStyle(scale: 0.97))
            .disabled(isLoading || isGoogleLoading || email.isEmpty || password.isEmpty)
        }
        .glassPanel(cornerRadius: 26, padding: 18)
    }

    private func modePill(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption.weight(.semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background {
                    if active {
                        Capsule()
                            .fill(Color.white.opacity(0.18))
                            .shadow(color: .black.opacity(0.2), radius: 4, x: 0, y: 2)
                            .matchedGeometryEffect(id: "authModePill", in: modeNamespace)
                    }
                }
                .foregroundStyle(active ? KinWhyTheme.primary : KinWhyTheme.mutedForeground)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Signed In Card

    private func signedInCard(_ session: SupabaseSession) -> some View {
        VStack(spacing: 18) {
            Text(String(session.email.prefix(1)).uppercased())
                .font(.system(size: 30, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .frame(width: 72, height: 72)
                .background(Circle().fill(KinWhyTheme.primary))
                .shadow(color: KinWhyTheme.primary.opacity(0.28), radius: 12, x: 0, y: 5)

            VStack(spacing: 4) {
                Text(session.email)
                    .font(.headline.weight(.bold))
                    .foregroundStyle(KinWhyTheme.foreground)
                Label("ซิงก์ข้อมูลคลาวด์เปิดอยู่", systemImage: "checkmark.icloud.fill")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(KinWhyTheme.good)
            }

            Button(role: .destructive) {
                Task {
                    await store.supabase.signOut(url: store.supabaseURL, anonKey: store.supabaseAnonKey)
                    await store.refreshMeals()
                    await store.refreshCaregiverLinks()
                    store.notify("ออกจากระบบแล้ว")
                    dismiss()
                }
            } label: {
                Text("ออกจากระบบ")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 13)
                    .background(Capsule().fill(KinWhyTheme.pillSurface))
            }
            .buttonStyle(PressableStyle(scale: 0.97))
        }
        .frame(maxWidth: .infinity)
        .glassPanel(cornerRadius: 28, padding: 24)
        .padding(.top, 20)
    }

    // MARK: - Actions

    private func signInGoogle() async {
        isGoogleLoading = true
        errorMsg = nil
        infoMsg = nil
        defer { isGoogleLoading = false }

        do {
            try await store.supabase.signInWithGoogle(url: store.supabaseURL, anonKey: store.supabaseAnonKey)
            await store.refreshMeals()
            await store.refreshCaregiverLinks()
            store.notify("เข้าสู่ระบบด้วย Google แล้ว")
            dismiss()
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
                    await store.refreshMeals()
                    await store.refreshCaregiverLinks()
                    store.notify("สมัครและเข้าสู่ระบบแล้ว")
                    dismiss()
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
                await store.refreshMeals()
                await store.refreshCaregiverLinks()
                store.notify("เข้าสู่ระบบแล้ว")
                dismiss()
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
