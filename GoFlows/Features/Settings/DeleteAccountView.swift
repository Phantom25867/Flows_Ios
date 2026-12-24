import SwiftUI

/// Hesabı silme (Android `DeleteAccountDialog`): yeniden doğrulama (şifre, Google ya da Apple), aileden çıkma,
/// buluttaki bütün verinin silinmesi, Firebase kullanıcısının silinmesi ve bu cihazdaki verinin temizlenmesi.
/// App Store kuralı gereği hesap uygulamanın içinden silinebilmelidir.
struct DeleteAccountView: View {
    let store: FinanceStore
    let auth: AuthManager
    /// Silme bittiğinde çağrılır (ayarlar kapanır ve giriş ekranına dönülür).
    let onDeleted: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var password = ""
    @State private var busy = false
    @State private var error: String?

    private var usesPassword: Bool { auth.usesPassword }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(L("hesabi_sil_uyari"))
                        .font(.subheadline)
                        .foregroundStyle(GFColor.textPrimary)
                }
                Section {
                    if usesPassword {
                        SecureField(L("hesap_silme_sifre"), text: $password)
                            .textContentType(.password)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    } else {
                        Text(L(auth.reauthMethod == .apple ? "hesap_silme_apple" : "hesap_silme_google"))
                            .font(.footnote)
                            .foregroundStyle(GFColor.textSecondary)
                    }
                    if let error {
                        Text(error).font(.footnote).foregroundStyle(GFColor.red)
                    }
                }
                Section {
                    Button(role: .destructive, action: deleteAccount) {
                        HStack {
                            Text(L("kalici_olarak_sil")).bold()
                            Spacer()
                            if busy { ProgressView() }
                        }
                    }
                    .disabled(busy || (usesPassword && password.isEmpty))
                }
            }
            .navigationTitle(L("hesabi_sil"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L("vazgec")) { dismiss() }.disabled(busy)
                }
            }
            .interactiveDismissDisabled(busy)
        }
    }

    private func deleteAccount() {
        busy = true
        error = nil
        let uid = store.userId
        Task {
            defer { busy = false }
            // 1) Firebase yakın zamanda giriş ister.
            do {
                try await auth.reauthenticate(password: usesPassword ? password : nil)
            } catch {
                if !AuthManager.isUserCancelled(error) { self.error = AuthManager.errorMessage(error) }
                return
            }
            // 2) Eşitleme durdurulur ki silinen veri geri yazılmasın; sonra bulut ve kullanıcı silinir.
            store.stopCloudSync()
            do {
                // Kişisel veriden önce aileden çıkılır: tek üyeyse aile silinir, yöneticiyse yöneticilik
                // en eski diğer üyeye devredilir (docs/veri-modeli.md → "Aile ve hesap silme").
                let family = store.family ?? FamilyRepository(uid: uid, prefs: store.prefs)
                try await family.leaveAllForAccountDeletion()
                try await CloudSync.deleteAllUserData(uid: uid)
                try await auth.deleteCurrentUser()
            } catch {
                // Eşitleme yeniden başlatılmaz: kısmen silinmiş bulut, yerel veriyi de silmesin.
                // Kullanıcı tekrar denediğinde silme kaldığı yerden sürer.
                self.error = L("hesap_silinemedi")
                return
            }
            // 3) Bu cihazdaki veri temizlenir.
            store.deleteLocalData()
            dismiss()
            onDeleted()
        }
    }
}
