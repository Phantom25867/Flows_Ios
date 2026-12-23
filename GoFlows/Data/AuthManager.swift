import Foundation
import Observation
import FirebaseAuth
import FirebaseCore
import FirebaseFirestore
import GoogleSignIn
import UIKit

struct UserProfile: Equatable {
    var uid: String = ""
    var email: String = ""
    var displayName: String = ""
    var isEmailVerified: Bool = false
}

/// Firebase Auth sarmalayıcısı (Android `AuthUserManager`): e-posta/şifre ile giriş, kayıt,
/// şifre sıfırlama ve Firestore `users/{uid}` belgesi.
@MainActor
@Observable
final class AuthManager {
    private(set) var currentUserId: String?
    /// Misafir oturumu açık mı (bkz. `GuestSession`). Firebase oturumu varsa dikkate alınmaz.
    private(set) var guestActive = GuestSession.isActive
    /// Oturumdaki hesap şifreyle açılmış ve e-postası henüz doğrulanmamış (bkz. `isVerificationPending`):
    /// uygulamaya girilmez, doğrulama ekranı gösterilir.
    private(set) var verificationPending = false
    /// Kısa bilgi satırı (Android Toast): giriş, kayıt ve hesap silme sonrası. `RootView` gösterir ve temizler;
    /// giriş ekranı ana ekrana geçerken (ya da tersi) kaybolmasın diye burada tutulur.
    var notice: String?
    private var handle: AuthStateDidChangeListenerHandle?

    /// GoogleService-Info.plist eklenmemişse Firebase başlatılamaz; giriş ekranı bunu gösterir.
    let isFirebaseConfigured: Bool

    init() {
        isFirebaseConfigured = FirebaseApp.app() != nil
        guard isFirebaseConfigured else { return }
        setUser(Auth.auth().currentUser)
        handle = Auth.auth().addStateDidChangeListener { [weak self] _, user in
            let uid = user?.uid
            let pending = AuthManager.isVerificationPending(user)
            Task { @MainActor in
                self?.currentUserId = uid
                self?.verificationPending = pending
            }
        }
    }

    /// Oturumdaki kullanıcıyı ve doğrulama durumunu birlikte günceller.
    private func setUser(_ user: User?) {
        currentUserId = user?.uid
        verificationPending = Self.isVerificationPending(user)
    }

    /// E-posta/şifreyle açılmış ama adresi doğrulanmamış hesap (Android `isVerificationPending`).
    /// Google hesapları Google tarafından doğrulanmış sayılır, bu kontrole girmez; misafir oturumu hiç girmez.
    nonisolated static func isVerificationPending(_ user: User?) -> Bool {
        guard let user else { return false }
        return user.providerData.contains { $0.providerID == "password" } && !user.isEmailVerified
    }

    /// Hesabı sunucudan yeniden okur; adres doğrulandıysa true döner ve doğrulama kapısı kalkar.
    /// Ağ yoksa hata fırlatır (Android `refreshEmailVerified`).
    func refreshEmailVerified() async throws -> Bool {
        guard let user = currentUser else { return false }
        try await user.reload()
        let refreshed = Auth.auth().currentUser
        let verified = refreshed?.isEmailVerified == true
        if verified { setUser(refreshed) }
        return verified
    }

    /// Doğrulama bağlantısını yeniden gönderir; Firebase kendi hız sınırını uygular (Android `resendVerificationEmail`).
    func resendVerificationEmail() async throws {
        guard let user = currentUser else { throw GoogleAuthError.notSignedIn }
        try await user.sendEmailVerification()
    }

    var currentUser: User? { isFirebaseConfigured ? Auth.auth().currentUser : nil }

    /// Ana ekranın kullanıcı kimliği: Firebase oturumu, yoksa açık misafir oturumu.
    var effectiveUserId: String? { currentUserId ?? (guestActive ? GuestSession.userId : nil) }

    /// Hesapsız misafir modu (bulut, aile ve hesap işlemleri yok).
    var isGuest: Bool { currentUserId == nil && guestActive }

    /// Misafir girişi (Android `onGuestLogin`): yalnızca isimle, hesap ve internet gerekmez.
    func startGuest(name: String) {
        GuestSession.start(name: name)
        guestActive = true
    }

    /// Hesapla giriş yapılınca misafir oturumu kapanır (misafirin verisi cihazda kalır).
    private func endGuest() {
        GuestSession.end()
        guestActive = false
    }

    func signIn(email: String, password: String) async throws -> UserProfile {
        let result = try await Auth.auth().signIn(withEmail: email.trimmingCharacters(in: .whitespaces), password: password)
        endGuest()
        setUser(result.user)
        return syncProfileToFirestore(result.user, isNewUser: false)
    }

    func register(email: String, password: String, displayName: String) async throws -> UserProfile {
        let result = try await Auth.auth().createUser(withEmail: email.trimmingCharacters(in: .whitespaces), password: password)
        // Doğrulama e-postası: adresin gerçekten kullanıcıya ait olduğunu gösterir. Gönderilemezse kayıt bozulmaz.
        try? await result.user.sendEmailVerification()
        let name = displayName.trimmingCharacters(in: .whitespaces)
        if !name.isEmpty {
            // Ad, sonraki girişlerde de okunabilsin diye Firebase Auth profiline de yazılır.
            let change = result.user.createProfileChangeRequest()
            change.displayName = name
            try? await change.commitChanges()
        }
        endGuest()
        setUser(result.user)
        return syncProfileToFirestore(result.user, isNewUser: true, customDisplayName: name)
    }

    // MARK: Google ile giriş

    /// Google hesabı seçtirip kimlik jetonunu döndürür. GoogleService-Info.plist'teki iOS istemcisi kullanılır.
    private func googleCredential() async throws -> AuthCredential {
        if GIDSignIn.sharedInstance.configuration == nil {
            guard let clientID = FirebaseApp.app()?.options.clientID else { throw GoogleAuthError.notConfigured }
            GIDSignIn.sharedInstance.configuration = GIDConfiguration(clientID: clientID)
        }
        guard let presenter = Self.topViewController() else { throw GoogleAuthError.notConfigured }
        let result = try await GIDSignIn.sharedInstance.signIn(withPresenting: presenter)
        guard let idToken = result.user.idToken?.tokenString else { throw GoogleAuthError.missingToken }
        return GoogleAuthProvider.credential(withIDToken: idToken, accessToken: result.user.accessToken.tokenString)
    }

    /// Google ile giriş (Android `signInWithGoogle`); yeni kullanıcıysa profil belgesi oluşturulur.
    func signInWithGoogle() async throws -> UserProfile {
        let credential = try await googleCredential()
        let result = try await Auth.auth().signIn(with: credential)
        endGuest()
        setUser(result.user)
        return syncProfileToFirestore(result.user, isNewUser: result.additionalUserInfo?.isNewUser ?? false)
    }

    // MARK: Hesap silme

    /// Hesap şifreyle mi açıldı? (Değilse yeniden doğrulama Google ile yapılır.)
    var usesPassword: Bool {
        guard let user = currentUser else { return true }
        let providers = user.providerData.map(\.providerID)
        return providers.contains("password") || !providers.contains("google.com")
    }

    /// Hesap silmeden önce Firebase yakın zamanda giriş ister.
    func reauthenticate(password: String?) async throws {
        guard let user = currentUser else { throw GoogleAuthError.notSignedIn }
        let credential: AuthCredential
        if let password {
            credential = EmailAuthProvider.credential(withEmail: user.email ?? "", password: password)
        } else {
            credential = try await googleCredential()
        }
        _ = try await user.reauthenticate(with: credential)
    }

    /// Firebase kullanıcısını siler ve oturumu kapatır (bulut verisi önce silinmiş olmalı).
    func deleteCurrentUser() async throws {
        guard let user = currentUser else { throw GoogleAuthError.notSignedIn }
        try await user.delete()
        if GIDSignIn.sharedInstance.currentUser != nil { GIDSignIn.sharedInstance.signOut() }
        notice = L("hesap_silindi")
        setUser(nil)
    }

    static func isGoogleCancelled(_ error: Error) -> Bool {
        let nsError = error as NSError
        return nsError.domain == GIDSignInError.errorDomain && nsError.code == GIDSignInError.Code.canceled.rawValue
    }

    private static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        var top = scene?.windows.first { $0.isKeyWindow }?.rootViewController
        while let presented = top?.presentedViewController { top = presented }
        return top
    }

    /// Şifre sıfırlama bağlantısı (Android `sendPasswordReset`). Kayıtlı olmayan (ya da kapatılmış) adrese de
    /// aynı "bağlantı gönderildi" yanıtı verilir: ekran bir e-postanın kayıtlı olup olmadığını ele vermesin.
    func sendPasswordReset(email: String) async throws {
        do {
            try await Auth.auth().sendPasswordReset(withEmail: email.trimmingCharacters(in: .whitespaces))
        } catch {
            guard Self.isInvalidUser(error) else { throw error }
        }
    }

    /// Sunucudan token'ı zorla yenileyerek oturumun hâlâ geçerli olduğunu doğrular. Yalnızca hesap silinmiş ya da
    /// oturum geçersizse çıkış yapılır; internet yokken kullanıcı oturumdan atılmaz.
    func verifySessionOnServer() async -> Bool {
        guard let user = currentUser else { return false }
        do {
            _ = try await user.getIDTokenResult(forcingRefresh: true)
            return true
        } catch {
            guard Self.isInvalidUser(error) else { return true }
            signOut()
            return false
        }
    }

    /// users/{uid} belgesini oluşturur veya son giriş zamanını günceller. Yazma beklenmez;
    /// Firestore çevrimdışıyken yerel önbelleğe yazar ve bağlantı gelince eşitler.
    @discardableResult
    func syncProfileToFirestore(_ user: User, isNewUser: Bool, customDisplayName: String = "") -> UserProfile {
        let name = customDisplayName.isEmpty ? (user.displayName ?? "") : customDisplayName
        var data: [String: Any] = [
            "uid": user.uid,
            "email": user.email ?? "",
            "displayName": name,
            "lastLoginAt": FieldValue.serverTimestamp()
        ]
        if isNewUser { data["createdAt"] = FieldValue.serverTimestamp() }
        Firestore.firestore().collection("users").document(user.uid).setData(data, merge: true)
        return UserProfile(uid: user.uid, email: user.email ?? "", displayName: name, isEmailVerified: user.isEmailVerified)
    }

    func signOut() {
        if isFirebaseConfigured { try? Auth.auth().signOut() }
        setUser(nil)
        endGuest()
    }

    /// Hesap yok, kapatılmış ya da oturumu geçersiz kılınmış (Android `FirebaseAuthInvalidUserException`).
    private static func isInvalidUser(_ error: Error) -> Bool {
        let nsError = error as NSError
        guard nsError.domain == "FIRAuthErrorDomain", let code = AuthErrorCode(rawValue: nsError.code) else { return false }
        switch code {
        case .userNotFound, .userDisabled, .userTokenExpired, .invalidUserToken: return true
        default: return false
        }
    }

    /// Giriş hatası mesajı. Hesap yokken ve şifre yanlışken aynı mesajı verir ki ekran bir e-postanın
    /// kayıtlı olup olmadığını ele vermesin.
    static func signInErrorMessage(_ error: Error) -> String {
        isInvalidUser(error) ? L("e_posta_veya_sifre") : errorMessage(error)
    }

    /// Firebase hatalarını kullanıcıya gösterilecek mesaja çevirir.
    static func errorMessage(_ error: Error) -> String {
        if let googleError = error as? GoogleAuthError {
            switch googleError {
            case .notConfigured: return L("google_giris_yapilandirilmadi")
            case .notSignedIn: return L("kullanici_bilgisi_alinamadi")
            case .missingToken: return L("google_giris_basarisiz")
            }
        }
        let nsError = error as NSError
        if nsError.domain == GIDSignInError.errorDomain { return L("google_giris_basarisiz") }
        guard nsError.domain == "FIRAuthErrorDomain", let code = AuthErrorCode(rawValue: nsError.code) else {
            return error.localizedDescription.isEmpty ? L("beklenmeyen_bir_hata_olustu") : error.localizedDescription
        }
        switch code {
        case .weakPassword: return L("sifre_cok_zayif_en")
        case .emailAlreadyInUse: return L("bu_e_posta_adresiyle")
        case .userNotFound, .userDisabled: return L("bu_e_posta_adresine")
        case .wrongPassword, .invalidCredential, .invalidEmail: return L("e_posta_veya_sifre")
        case .networkError: return L("internet_baglantisi_yok_lutfen")
        case .tooManyRequests: return L("cok_fazla_deneme_yapildi")
        default: return error.localizedDescription
        }
    }
}

enum GoogleAuthError: Error, Equatable {
    case notConfigured, missingToken, notSignedIn
}
