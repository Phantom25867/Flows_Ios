import SwiftUI

/// E-postası doğrulanmamış hesabın ekranı (Android `VerifyEmailScreen`): uygulamanın geri kalanına bu ekrandan
/// geçilmez. Adres doğrulanınca `AuthManager.verificationPending` kalkar ve `RootView` ana ekrana geçer;
/// "Başka hesapla giriş yap" oturumu kapatıp giriş ekranına döner.
struct VerifyEmailView: View {
    let auth: AuthManager

    /// Yeniden gönderme arasındaki bekleme (saniye, Android ile aynı).
    private static let resendCooldown = 60

    @State private var busy = false
    @State private var message: String?
    @State private var cooldown = 0

    private var email: String { auth.currentUser?.email ?? "" }

    var body: some View {
        GeometryReader { geo in
            ScrollView {
                content
                    .padding(.horizontal, 28)
                    .padding(.vertical, 24)
                    .frame(maxWidth: 520)
                    .frame(maxWidth: .infinity, minHeight: geo.size.height)
            }
        }
        .background(GFColor.background.ignoresSafeArea())
        // Açılışta bir kez sessizce kontrol: bağlantıya başka bir cihazda tıklanmış olabilir.
        .task { _ = try? await auth.refreshEmailVerified() }
        .task(id: cooldown) {
            guard cooldown > 0 else { return }
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
            cooldown -= 1
        }
    }

    private var content: some View {
        VStack(spacing: 0) {
            Image(systemName: "envelope.fill")
                .font(.system(size: 48))
                .foregroundStyle(GFColor.accent)
                .frame(width: 56, height: 56)
                .accessibilityHidden(true)
            Text(L("verify_baslik"))
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(GFColor.textPrimary)
                .multilineTextAlignment(.center)
                .padding(.top, 16)
                .accessibilityAddTraits(.isHeader)
            Text(L("verify_aciklama", email))
                .font(.system(size: 14))
                .foregroundStyle(GFColor.textSecondary)
                .multilineTextAlignment(.center)
                .padding(.top, 10)
            Text(L("verify_spam"))
                .font(.system(size: 12))
                .foregroundStyle(GFColor.textSecondary)
                .multilineTextAlignment(.center)
                .padding(.top, 6)

            if let message {
                Text(message)
                    .font(.system(size: 13))
                    .foregroundStyle(GFColor.textPrimary)
                    .multilineTextAlignment(.center)
                    .padding(.top, 24)
            }

            Button(action: checkVerified) {
                ZStack {
                    if busy {
                        ProgressView().tint(GFColor.onAccent)
                    } else {
                        Text(L("verify_devam")).font(.system(size: 15, weight: .bold))
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(GFColor.accent, in: RoundedRectangle(cornerRadius: 14))
                .foregroundStyle(GFColor.onAccent)
            }
            .disabled(busy)
            .padding(.top, message == nil ? 24 : 12)

            Button(action: resend) {
                Text(cooldown > 0 ? L("verify_bekle", cooldown) : L("verify_yeniden_gonder"))
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(GFColor.textPrimary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(GFColor.surface, in: RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(GFColor.divider))
            }
            .disabled(busy || cooldown > 0)
            .opacity(busy || cooldown > 0 ? 0.6 : 1)
            .padding(.top, 10)

            Button(L("verify_cikis")) { auth.signOut() }
                .font(.system(size: 14))
                .foregroundStyle(GFColor.textSecondary)
                .disabled(busy)
                .padding(.top, 8)
                .frame(minHeight: 44)
        }
    }

    /// "Doğruladım, devam et": hesabı sunucudan yeniden okur; doğrulandıysa kapı kalkar.
    private func checkVerified() {
        busy = true
        message = nil
        Task {
            defer { busy = false }
            do {
                let verified = try await auth.refreshEmailVerified()
                if !verified { message = L("verify_henuz_degil") }
            } catch {
                message = AuthManager.errorMessage(error)
            }
        }
    }

    private func resend() {
        busy = true
        message = nil
        Task {
            defer { busy = false }
            do {
                try await auth.resendVerificationEmail()
                cooldown = Self.resendCooldown
                message = L("verify_gonderildi")
            } catch {
                message = AuthManager.errorMessage(error)
            }
        }
    }
}
