import UIKit

/// Profil fotoğrafını cihazda saklar (Android `copyUriToProfileFile` / `profile_photo_path` karşılığı).
/// Android'deki gibi yalnızca yereldir; buluta ve yedeğe girmez. Her kullanıcının kendi dosyası vardır.
enum ProfilePhotoStore {
    /// Kaydedilen fotoğrafın en uzun kenarı; avatar en çok 52 pt gösterildiği için yeterli.
    private static let maxPixelSize: CGFloat = 512

    private static func directory(for userId: String) -> URL? {
        // Misafirin fotoğrafı yedekten dışlanan klasörde tutulur (Android `avatars/guest`).
        if GuestSession.isGuestUser(userId) { return UserDataStore.guestDirectory() }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("profile", isDirectory: true)
    }

    private static func fileURL(for userId: String) -> URL? {
        // Kullanıcı kimliği dosya adında güvenli olsun diye harf/rakam dışı karakterler atılır.
        let safe = userId.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }
        let name = safe.isEmpty ? "local" : String(safe)
        return directory(for: userId)?.appendingPathComponent("profile_avatar_\(name).jpg")
    }

    static func load(userId: String) -> UIImage? {
        guard let url = fileURL(for: userId) else { return nil }
        return UIImage(contentsOfFile: url.path)
    }

    /// Fotoğrafı küçültüp JPEG olarak kaydeder; kaydedilen görseli döndürür, başarısızsa nil.
    static func save(_ image: UIImage, userId: String) -> UIImage? {
        guard let directory = directory(for: userId), let url = fileURL(for: userId) else { return nil }
        let scaled = downscaled(image)
        guard let data = scaled.jpegData(compressionQuality: 0.85) else { return nil }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
            return scaled
        } catch {
            return nil
        }
    }

    static func delete(userId: String) {
        guard let url = fileURL(for: userId) else { return }
        try? FileManager.default.removeItem(at: url)
    }

    /// Yönü düzeltilmiş (kameradan gelen EXIF dönüşü uygulanmış), en çok `maxPixelSize` boyutunda kopya.
    private static func downscaled(_ image: UIImage) -> UIImage {
        let size = image.size
        let longest = max(size.width, size.height)
        let ratio = longest > maxPixelSize ? maxPixelSize / longest : 1
        let target = CGSize(width: (size.width * ratio).rounded(), height: (size.height * ratio).rounded())
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
    }
}
