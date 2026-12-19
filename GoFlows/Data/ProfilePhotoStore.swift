import ImageIO
import UIKit

/// Profil fotoğrafını cihazda saklar (Android `profile_avatar_*.jpg` + `profile_photo_path` karşılığı).
/// Android'de olduğu gibi fotoğraf yalnızca bu cihazda durur; buluta ve aile alanına gitmez.
/// Kayıtta yalnızca dosya adı tutulur: iOS'ta uygulama klasörünün yolu güncellemelerde değişebilir.
enum ProfilePhotoStore {
    /// Kaydedilen fotoğrafın uzun kenarı (piksel). Üst çubukta ve Ayarlar'da küçük daire olarak gösterilir.
    static let maxDimension: CGFloat = 512

    private static var directory: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("profile_photos", isDirectory: true)
    }

    private static func prefix(for userId: String) -> String {
        "profile_avatar_\(UserDataStore.sanitize(userId))_"
    }

    /// Fotoğrafı küçültüp JPEG olarak kaydeder, kullanıcının eski fotoğraflarını siler ve dosya adını döndürür.
    static func save(_ image: UIImage, userId: String) -> String? {
        guard let directory, let data = resized(image).jpegData(compressionQuality: 0.85) else { return nil }
        let name = prefix(for: userId) + "\(Int(Date().timeIntervalSince1970 * 1000)).jpg"
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: directory.appendingPathComponent(name), options: .atomic)
        } catch {
            return nil
        }
        deleteAll(userId: userId, keeping: name)
        return name
    }

    static func load(_ name: String?) -> UIImage? {
        guard let name, !name.isEmpty, let directory else { return nil }
        let file = (name as NSString).lastPathComponent
        guard !file.isEmpty else { return nil }
        return UIImage(contentsOfFile: directory.appendingPathComponent(file).path)
    }

    /// Kullanıcının bu cihazdaki profil fotoğraflarını siler (`keeping` verilen dosya hariç).
    static func deleteAll(userId: String, keeping keep: String? = nil) {
        guard let directory,
              let files = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else { return }
        let userPrefix = prefix(for: userId)
        for file in files where file.hasPrefix(userPrefix) && file != keep {
            try? FileManager.default.removeItem(at: directory.appendingPathComponent(file))
        }
    }

    /// Galeriden gelen veriyi doğrudan küçük boyutta açar; çok büyük fotoğraflar belleği şişirmez.
    static func image(from data: Data) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return UIImage(data: data) }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxDimension,
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return UIImage(data: data)
        }
        return UIImage(cgImage: cgImage)
    }

    /// Uzun kenarı `maxDimension`'a indirir; çizim, kamera fotoğrafının yönünü de düzeltir.
    static func resized(_ image: UIImage) -> UIImage {
        let size = image.size
        guard size.width > 0, size.height > 0 else { return image }
        let scale = min(1, maxDimension / max(size.width, size.height))
        let target = CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
    }
}
