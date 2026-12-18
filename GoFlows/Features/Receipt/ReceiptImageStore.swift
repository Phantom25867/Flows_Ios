import UIKit

/// Taranan fiş fotoğraflarını cihazda saklar (Android `persistReceiptPhoto` karşılığı).
/// Kayıtta yalnızca dosya adı tutulur: iOS'ta uygulama klasörünün yolu güncellemelerde değişebilir.
/// Fotoğraf buluta ve aile alanına gitmez; başka cihazdan gelen bir ad burada bulunmazsa görsel gösterilmez.
enum ReceiptImageStore {
    private static var directory: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("receipts", isDirectory: true)
    }

    /// Fotoğrafı JPEG olarak kaydeder ve kayda yazılacak dosya adını döndürür; başarısızsa nil.
    static func save(_ image: UIImage, id: String) -> String? {
        guard let directory, let data = image.jpegData(compressionQuality: 0.8) else { return nil }
        let name = "receipt_\(id).jpg"
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: directory.appendingPathComponent(name), options: .atomic)
            return name
        } catch {
            return nil
        }
    }

    /// Kayıttaki fiş görselini yükler (Android yolundan gelmiş olsa da yalnızca dosya adına bakılır).
    static func load(_ receiptUri: String?) -> UIImage? {
        guard let receiptUri, !receiptUri.isEmpty, let directory else { return nil }
        let name = (receiptUri as NSString).lastPathComponent
        guard !name.isEmpty else { return nil }
        return UIImage(contentsOfFile: directory.appendingPathComponent(name).path)
    }
}
