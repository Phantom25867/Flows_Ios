import AuthenticationServices
import CryptoKit
import FirebaseAuth
import Foundation
import UIKit

/// Apple ile giriş yardımcıları (Firebase "apple.com" sağlayıcısı).
///
/// Akış: rastgele bir nonce üretilir, SHA-256 özeti Apple isteğine konur; Apple'ın döndürdüğü kimlik jetonu
/// ham nonce ile Firebase'e verilir. Ad ve e-posta yalnızca ilk girişte gelir. Hesap silinirken Apple'daki
/// erişim, yeniden doğrulamada alınan yetki koduyla geri alınır (App Store kuralı 5.1.1(v)).
enum AppleSignIn {
    /// Apple girişinin sonucu: Firebase kimliği, iptal için yetki kodu ve (ilk girişte) ad.
    struct Outcome {
        let credential: AuthCredential
        let authorizationCode: String?
        let fullName: PersonNameComponents?
    }

    enum Failure: Error { case missingToken }

    /// Kriptografik olarak güvenli rastgele nonce.
    static func randomNonce(length: Int = 32) -> String {
        let charset = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVXYZabcdefghijklmnopqrstuvwxyz-._")
        var bytes = [UInt8](repeating: 0, count: length)
        let status = SecRandomCopyBytes(kSecRandomDefault, length, &bytes)
        if status != errSecSuccess {
            return (0..<length).map { _ in String(charset.randomElement()!) }.joined()
        }
        return String(bytes.map { charset[Int($0) % charset.count] })
    }

    static func sha256(_ input: String) -> String {
        SHA256.hash(data: Data(input.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// Apple isteğini hazırlar (ad ve e-posta istenir, nonce özeti konur).
    static func configure(_ request: ASAuthorizationAppleIDRequest, nonce: String) {
        request.requestedScopes = [.fullName, .email]
        request.nonce = sha256(nonce)
    }

    /// Apple yanıtından Firebase kimliği üretir.
    static func outcome(from authorization: ASAuthorization, nonce: String) throws -> Outcome {
        guard let apple = authorization.credential as? ASAuthorizationAppleIDCredential,
              let tokenData = apple.identityToken,
              let idToken = String(data: tokenData, encoding: .utf8) else { throw Failure.missingToken }
        let credential = OAuthProvider.appleCredential(withIDToken: idToken, rawNonce: nonce, fullName: apple.fullName)
        let code = apple.authorizationCode.flatMap { String(data: $0, encoding: .utf8) }
        return Outcome(credential: credential, authorizationCode: code, fullName: apple.fullName)
    }

    /// Kullanıcı Apple penceresini kendisi kapattı mı (hata gösterilmez).
    static func isCancelled(_ error: Error) -> Bool {
        let nsError = error as NSError
        return nsError.domain == ASAuthorizationError.errorDomain && nsError.code == ASAuthorizationError.Code.canceled.rawValue
    }

    static func isAppleError(_ error: Error) -> Bool {
        error is Failure || (error as NSError).domain == ASAuthorizationError.errorDomain
    }
}

/// Apple penceresini koddan açar (hesap silmede yeniden doğrulama için; giriş ekranı sistem düğmesini kullanır).
final class AppleAuthorizationRunner: NSObject, ASAuthorizationControllerDelegate, ASAuthorizationControllerPresentationContextProviding {
    private var continuation: CheckedContinuation<AppleSignIn.Outcome, Error>?
    private var nonce = ""
    private let anchor: ASPresentationAnchor

    init(anchor: ASPresentationAnchor) {
        self.anchor = anchor
    }

    @MainActor
    func run() async throws -> AppleSignIn.Outcome {
        nonce = AppleSignIn.randomNonce()
        let request = ASAuthorizationAppleIDProvider().createRequest()
        AppleSignIn.configure(request, nonce: nonce)
        let controller = ASAuthorizationController(authorizationRequests: [request])
        controller.delegate = self
        controller.presentationContextProvider = self
        return try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            controller.performRequests()
        }
    }

    func authorizationController(controller: ASAuthorizationController, didCompleteWithAuthorization authorization: ASAuthorization) {
        do {
            continuation?.resume(returning: try AppleSignIn.outcome(from: authorization, nonce: nonce))
        } catch {
            continuation?.resume(throwing: error)
        }
        continuation = nil
    }

    func authorizationController(controller: ASAuthorizationController, didCompleteWithError error: Error) {
        continuation?.resume(throwing: error)
        continuation = nil
    }

    func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor {
        anchor
    }
}
