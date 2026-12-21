import Foundation

/// Misafir (hesapsız, çevrimdışı) oturum (Android `GuestSession`). Cihaz başına tek bir misafir vardır;
/// verileri `userId` kimliğiyle yerelde tutulur (kendi UserDefaults alanı ve SwiftData dosyası), bulut yoktur.
/// Firebase kimliğiyle çakışmasın diye bu değer bir Firebase uid'i olamaz.
enum GuestSession {
    static let userId = "guest"

    private static let activeKey = "guest_session_active"

    static func isGuestUser(_ userId: String?) -> Bool { userId == Self.userId }

    /// Misafir oturumu açık mı (uygulama yeniden açıldığında girişi atlamak için). Cihaz geneli ayardır.
    static var isActive: Bool { UserDefaults.standard.bool(forKey: activeKey) }

    static func start(name: String) {
        UserDataStore.userDefaults(for: userId).set(name.trimmingCharacters(in: .whitespacesAndNewlines), forKey: "profile_name")
        UserDefaults.standard.set(true, forKey: activeKey)
    }

    /// Oturumu kapatır; misafirin verileri cihazda kalır.
    static func end() {
        UserDefaults.standard.set(false, forKey: activeKey)
    }
}
