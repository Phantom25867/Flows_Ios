import Foundation
import Observation
import FirebaseAuth
import FirebaseCore
import FirebaseFirestore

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
    private var handle: AuthStateDidChangeListenerHandle?

    /// GoogleService-Info.plist eklenmemişse Firebase başlatılamaz; giriş ekranı bunu gösterir.
    let isFirebaseConfigured: Bool

    init() {
        isFirebaseConfigured = FirebaseApp.app() != nil
        guard isFirebaseConfigured else { return }
        currentUserId = Auth.auth().currentUser?.uid
        handle = Auth.auth().addStateDidChangeListener { [weak self] _, user in
            Task { @MainActor in self?.currentUserId = user?.uid }
        }
    }

    var currentUser: User? { isFirebaseConfigured ? Auth.auth().currentUser : nil }

    func signIn(email: String, password: String) async throws -> UserProfile {
        let result = try await Auth.auth().signIn(withEmail: email.trimmingCharacters(in: .whitespaces), password: password)
        currentUserId = result.user.uid
        return syncProfileToFirestore(result.user, isNewUser: false)
    }

    func register(email: String, password: String, displayName: String) async throws -> UserProfile {
        let result = try await Auth.auth().createUser(withEmail: email.trimmingCharacters(in: .whitespaces), password: password)
        let name = displayName.trimmingCharacters(in: .whitespaces)
        if !name.isEmpty {
            // Ad, sonraki girişlerde de okunabilsin diye Firebase Auth profiline de yazılır.
            let change = result.user.createProfileChangeRequest()
            change.displayName = name
            try? await change.commitChanges()
        }
        currentUserId = result.user.uid
        return syncProfileToFirestore(result.user, isNewUser: true, customDisplayName: name)
    }

    func sendPasswordReset(email: String) async throws {
        try await Auth.auth().sendPasswordReset(withEmail: email.trimmingCharacters(in: .whitespaces))
    }

    /// Sunucudan token'ı zorla yenileyerek oturumun hâlâ geçerli olduğunu doğrular.
    func verifySessionOnServer() async -> Bool {
        guard let user = currentUser else { return false }
        do {
            _ = try await user.getIDTokenResult(forcingRefresh: true)
            return true
        } catch {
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
        currentUserId = nil
    }

    /// Firebase hatalarını kullanıcıya gösterilecek mesaja çevirir.
    static func errorMessage(_ error: Error) -> String {
        let nsError = error as NSError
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
