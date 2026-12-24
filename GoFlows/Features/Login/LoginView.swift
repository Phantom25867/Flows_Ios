import AuthenticationServices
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
    /// Misafir girişi için kullanıcı adı veya isim (hesap ve internet gerekmez).
    @State private var guestName = ""
    @FocusState private var focused: Field?

    private enum Field { case name, email, password, guest }

    var body: some View {
        // Android'deki gibi: ortada kenarlıklı bir kart, içinde logo, başlık, Giriş/Kayıt seçici ve alanlar.
        ScrollView {
            // Kart tek ekrana sığsın diye logo, boşluklar ve düğme yükseklikleri küçük tutulur (Android 67a425c).
            VStack(spacing: 12) {
                VStack(spacing: 4) {
                    AppLogo(size: 64)
                        .padding(.bottom, 6)
                    Text(isRegister ? L("yeni_hesap_olustur") : L("hesabiniza_giris_yapin"))
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(GFColor.textPrimary)
                        .multilineTextAlignment(.center)
                    Text(L("bulut_finans_panelinize_erismek"))
                        .font(.system(size: 13))
                        .foregroundStyle(GFColor.textSecondary)
                        .multilineTextAlignment(.center)
                }

                modeSelector

                if !auth.isFirebaseConfigured {
                    Label("GoogleService-Info.plist", systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote.bold())
                        .foregroundStyle(GFColor.orange)
                        .padding(12)
                        .frame(maxWidth: .infinity)
                        .background(GFColor.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 12))
                }

                VStack(spacing: 10) {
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
                    .padding(12)
                    .background(GFColor.surface, in: RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(GFColor.divider))
                }

                if !isRegister {
                    HStack {
                        Spacer()
                        Button(L("sifremi_unuttum"), action: resetPassword)
                            .disabled(isLoading)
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
                            Text(isRegister ? L("hesap_olustur") : L("giris_yap_2")).font(.system(size: 15, weight: .bold))
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(GFColor.accent, in: RoundedRectangle(cornerRadius: 14))
                    .foregroundStyle(GFColor.onAccent)
                }
                .disabled(isLoading || !auth.isFirebaseConfigured)

                HStack(spacing: 10) {
                    Rectangle().fill(GFColor.divider).frame(height: 1)
                    Text(L("veya_alternatif_giris").trimmingCharacters(in: .whitespaces))
                        .font(.caption)
                        .foregroundStyle(GFColor.textSecondary)
                        .fixedSize()
                    Rectangle().fill(GFColor.divider).frame(height: 1)
                }

                Button(action: signInWithGoogle) {
                    HStack(spacing: 8) {
                        Text(verbatim: "G").font(.system(size: 16, weight: .heavy)).foregroundStyle(Color(hex: "#EA4335"))
                        Text(L("google_ile_giris")).font(.system(size: 14, weight: .semibold)).foregroundStyle(GFColor.textPrimary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 40)
                    .background(GFColor.surface, in: RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(GFColor.divider))
                }
                .disabled(isLoading || !auth.isFirebaseConfigured)

                // Apple ile giriş: Apple'ın kendi düğmesi (App Store kuralı 4.8; metni cihaz dilindedir).
                SignInWithAppleButton(.signIn) { request in
                    auth.prepareAppleRequest(request)
                } onCompletion: { result in
                    signInWithApple(result)
                }
                .signInWithAppleButtonStyle(.white)
                .frame(maxWidth: .infinity, minHeight: 40, maxHeight: 40)
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .disabled(isLoading || !auth.isFirebaseConfigured)
                .accessibilityLabel(L("apple_ile_giris"))

                guestSection
            }
            .padding(18)
            .background(GFColor.card, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).stroke(GFColor.divider))
            .padding(16)
            .frame(maxWidth: 520)
            .frame(maxWidth: .infinity)
        }
        .defaultScrollAnchor(.center)
        .scrollDismissesKeyboard(.interactively)
        .background(GFColor.background.ignoresSafeArea())
    }

    /// Misafir girişi (Android d1d791d): hesap ve internet gerekmez; veriler yalnızca bu cihazda tutulur.
    private var guestSection: some View {
        VStack(spacing: 8) {
            Text(L("misafir_aciklama"))
                .font(.system(size: 12))
                .foregroundStyle(GFColor.textSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
            field(L("misafir_ad_alani"), text: $guestName, icon: "person")
                .textContentType(.nickname)
                .focused($focused, equals: .guest)
                .submitLabel(.done)
                .onSubmit(continueAsGuest)
            Button(action: continueAsGuest) {
                Text(L("misafir_devam_et"))
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(GFColor.textPrimary)
                    .frame(maxWidth: .infinity, minHeight: 40)
                    .background(GFColor.surface, in: RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(GFColor.divider))
            }
            .disabled(isLoading || guestName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .padding(.top, 4)
    }

    private func continueAsGuest() {
        let name = guestName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, !isLoading else { return }
        focused = nil
        auth.startGuest(name: name)
    }

    private func field(_ title: String, text: Binding<String>, icon: String) -> some View {
        HStack {
            Image(systemName: icon).foregroundStyle(GFColor.textSecondary).frame(width: 22)
            TextField(title, text: text)
        }
        .padding(12)
        .background(GFColor.surface, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(GFColor.divider))
    }

    /// Giriş Yap / Yeni Hesap Oluştur seçici (Android'deki sekme seçici).
    private var modeSelector: some View {
        HStack(spacing: 0) {
            modeTab(L("giris_yap"), selected: !isRegister) { setRegister(false) }
            modeTab(L("yeni_hesap_olustur"), selected: isRegister) { setRegister(true) }
        }
        .padding(4)
        .frame(height: 40)
        .background(GFColor.surface, in: RoundedRectangle(cornerRadius: 14))
    }

    private func modeTab(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(selected ? GFColor.textPrimary : GFColor.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(selected ? GFColor.cardActive : Color.clear, in: RoundedRectangle(cornerRadius: 11))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }

    private func setRegister(_ value: Bool) {
        guard isRegister != value else { return }
        withAnimation(.easeInOut(duration: 0.2)) { isRegister = value }
        message = nil
    }

    private func show(_ text: String, error: Bool) {
        message = text
        isError = error
    }

    private func submit() {
        let trimmedEmail = email.trimmingCharacters(in: .whitespaces)
        guard !trimmedEmail.isEmpty, !password.isEmpty else { return show(L("lutfen_e_posta_ve"), error: true) }
        // Android'deki gibi girişte de denetlenir (Firebase şifreleri en az 6 karakterdir).
        if password.count < 6 { return show(L("sifre_en_az_6"), error: true) }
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
                auth.notice = isRegister ? L("hesabiniz_olusturuldu") : L("basariyla_giris_yapildi")
            } catch {
                show(isRegister ? AuthManager.errorMessage(error) : AuthManager.signInErrorMessage(error), error: true)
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
                auth.notice = L("basariyla_giris_yapildi")
            } catch {
                if !AuthManager.isGoogleCancelled(error) { show(AuthManager.errorMessage(error), error: true) }
            }
        }
    }

    /// Apple ile giriş: kullanıcı pencereyi kapatırsa sessiz, gerçek hatada mesaj (Google ile aynı).
    private func signInWithApple(_ result: Result<ASAuthorization, Error>) {
        focused = nil
        message = nil
        switch result {
        case .failure(let error):
            if !AuthManager.isUserCancelled(error) { show(AuthManager.errorMessage(error), error: true) }
        case .success(let authorization):
            isLoading = true
            Task {
                defer { isLoading = false }
                do {
                    let profile = try await auth.signInWithApple(authorization)
                    let prefs = UserDataStore.userDefaults(for: profile.uid)
                    if !profile.email.isEmpty { prefs.set(profile.email, forKey: "profile_email") }
                    if !profile.displayName.isEmpty { prefs.set(profile.displayName, forKey: "profile_name") }
                    auth.notice = L("basariyla_giris_yapildi")
                } catch {
                    if !AuthManager.isUserCancelled(error) { show(AuthManager.errorMessage(error), error: true) }
                }
            }
        }
    }

    private func resetPassword() {
        let trimmedEmail = email.trimmingCharacters(in: .whitespaces)
        guard !trimmedEmail.isEmpty else { return show(L("lutfen_once_e_posta"), error: true) }
        // Android'deki gibi istek sürerken ikinci dokunuş yeni bağlantı göndermez.
        guard !isLoading else { return }
        isLoading = true
        Task {
            defer { isLoading = false }
            do {
                try await auth.sendPasswordReset(email: trimmedEmail)
                show(L("sifre_sifirlama_baglantisi_adres", trimmedEmail), error: false)
            } catch {
                show(AuthManager.errorMessage(error), error: true)
            }
        }
    }
}
