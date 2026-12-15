import SwiftUI

/// E-posta/şifre ile giriş ve kayıt ekranı (Android `LoginScreen`).
struct LoginView: View {
    let auth: AuthManager

    @State private var isRegister = false
    @State private var name = ""
    @State private var email = ""
    @State private var password = ""
    @State private var showPassword = false
    @State private var isLoading = false
    @State private var message: String?
    @State private var isError = false
    @FocusState private var focused: Field?

    private enum Field { case name, email, password }

    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                VStack(spacing: 12) {
                    AppLogo(size: 72)
                    Text(isRegister ? L("yeni_hesap_olustur") : L("hesabiniza_giris_yapin"))
                        .font(.title2.bold())
                        .foregroundStyle(GFColor.textPrimary)
                    Text(L("bulut_finans_panelinize_erismek"))
                        .font(.subheadline)
                        .foregroundStyle(GFColor.textSecondary)
                        .multilineTextAlignment(.center)
                }
                .padding(.top, 48)

                if !auth.isFirebaseConfigured {
                    Label("GoogleService-Info.plist", systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote.bold())
                        .foregroundStyle(GFColor.orange)
                        .padding(12)
                        .frame(maxWidth: .infinity)
                        .background(GFColor.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 12))
                }

                VStack(spacing: 14) {
                    if isRegister {
                        field(L("ad_soyad"), text: $name, icon: "person")
                            .textContentType(.name)
                            .focused($focused, equals: .name)
                            .submitLabel(.next)
                            .onSubmit { focused = .email }
                    }
                    field(L("e_posta_adresi"), text: $email, icon: "envelope")
                        .textContentType(.emailAddress)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($focused, equals: .email)
                        .submitLabel(.next)
                        .onSubmit { focused = .password }

                    HStack {
                        Image(systemName: "lock").foregroundStyle(GFColor.textSecondary).frame(width: 22)
                        Group {
                            if showPassword {
                                TextField(L("sifre"), text: $password)
                            } else {
                                SecureField(L("sifre"), text: $password)
                            }
                        }
                        .textContentType(isRegister ? .newPassword : .password)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($focused, equals: .password)
                        .submitLabel(.go)
                        .onSubmit(submit)
                        Button {
                            showPassword.toggle()
                        } label: {
                            Image(systemName: showPassword ? "eye.slash" : "eye")
                                .foregroundStyle(GFColor.textSecondary)
                        }
                        .accessibilityLabel(showPassword ? L("sifreyi_gizle") : L("sifreyi_goster"))
                    }
                    .padding(14)
                    .background(GFColor.surface, in: RoundedRectangle(cornerRadius: 14))
                }

                if !isRegister {
                    HStack {
                        Spacer()
                        Button(L("sifremi_unuttum"), action: resetPassword)
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(GFColor.accent)
                    }
                }

                if let message {
                    Text(message)
                        .font(.footnote)
                        .foregroundStyle(isError ? GFColor.red : GFColor.green)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                }

                Button(action: submit) {
                    ZStack {
                        if isLoading {
                            ProgressView().tint(GFColor.onAccent)
                        } else {
                            Text(isRegister ? L("hesap_olustur") : L("giris_yap_2")).font(.headline)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .background(GFColor.accent, in: RoundedRectangle(cornerRadius: 14))
                    .foregroundStyle(GFColor.onAccent)
                }
                .disabled(isLoading || !auth.isFirebaseConfigured)

                Button {
                    withAnimation { isRegister.toggle() }
                    message = nil
                } label: {
                    Text(isRegister ? L("giris_yap") : L("yeni_hesap_olustur"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(GFColor.textMuted)
                }

                HStack(spacing: 10) {
                    Rectangle().fill(GFColor.divider).frame(height: 1)
                    Text(L("veya_alternatif_giris").trimmingCharacters(in: .whitespaces))
                        .font(.caption)
                        .foregroundStyle(GFColor.textSecondary)
                        .fixedSize()
                    Rectangle().fill(GFColor.divider).frame(height: 1)
                }

                Button(action: signInWithGoogle) {
                    HStack(spacing: 10) {
                        Text(verbatim: "G").font(.headline.bold())
                        Text(L("google_ile_giris")).font(.headline)
                    }
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .background(GFColor.surface, in: RoundedRectangle(cornerRadius: 14))
                    .foregroundStyle(GFColor.textPrimary)
                }
                .disabled(isLoading || !auth.isFirebaseConfigured)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 32)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(GFColor.background.ignoresSafeArea())
    }

    private func field(_ title: String, text: Binding<String>, icon: String) -> some View {
        HStack {
            Image(systemName: icon).foregroundStyle(GFColor.textSecondary).frame(width: 22)
            TextField(title, text: text)
        }
        .padding(14)
        .background(GFColor.surface, in: RoundedRectangle(cornerRadius: 14))
    }

    private func show(_ text: String, error: Bool) {
        message = text
        isError = error
    }

    private func submit() {
        let trimmedEmail = email.trimmingCharacters(in: .whitespaces)
        guard !trimmedEmail.isEmpty, !password.isEmpty else { return show(L("lutfen_e_posta_ve"), error: true) }
        if isRegister && password.count < 6 { return show(L("sifre_en_az_6"), error: true) }
        focused = nil
        isLoading = true
        Task {
            defer { isLoading = false }
            do {
                let profile: UserProfile
                if isRegister {
                    profile = try await auth.register(email: trimmedEmail, password: password, displayName: name)
                } else {
                    profile = try await auth.signIn(email: trimmedEmail, password: password)
                }
                // Ana ekran profil bilgisini kullanıcının kendi tercihlerinden okur.
                let prefs = UserDataStore.userDefaults(for: profile.uid)
                prefs.set(profile.email, forKey: "profile_email")
                if !profile.displayName.isEmpty { prefs.set(profile.displayName, forKey: "profile_name") }
            } catch {
                show(AuthManager.errorMessage(error), error: true)
            }
        }
    }

    /// Google ile giriş (Android `LoginScreen` Google düğmesi).
    private func signInWithGoogle() {
        focused = nil
        message = nil
        isLoading = true
        Task {
            defer { isLoading = false }
            do {
                let profile = try await auth.signInWithGoogle()
                let prefs = UserDataStore.userDefaults(for: profile.uid)
                if !profile.email.isEmpty { prefs.set(profile.email, forKey: "profile_email") }
                if !profile.displayName.isEmpty { prefs.set(profile.displayName, forKey: "profile_name") }
            } catch {
                if !AuthManager.isGoogleCancelled(error) { show(AuthManager.errorMessage(error), error: true) }
            }
        }
    }

    private func resetPassword() {
        let trimmedEmail = email.trimmingCharacters(in: .whitespaces)
        guard !trimmedEmail.isEmpty else { return show(L("lutfen_once_e_posta"), error: true) }
        Task {
            do {
                try await auth.sendPasswordReset(email: trimmedEmail)
                show(L("sifre_sifirlama_baglantisi_adres", trimmedEmail), error: false)
            } catch {
                show(AuthManager.errorMessage(error), error: true)
            }
        }
    }
}
