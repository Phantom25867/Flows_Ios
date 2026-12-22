import Foundation

/// Drive'daki bir yedek dosyası.
struct DriveBackupFile: Equatable, Identifiable {
    let id: String
    let name: String
    let modifiedAtMillis: Int64
    let sizeBytes: Int64
}

struct DriveApiError: Error {
    let code: Int
    let message: String
}

/// Google Drive REST v3 yardımcıları (Android `DriveApi` saf kısmı). Yalnızca "drive.file" yetkisi:
/// uygulama Drive'da sadece kendi oluşturduğu dosyaları görür. Yedekler görünür bir "Flows" klasörüne yazılır
/// (eski "GoFlows" klasörü ilk kullanımda yeniden adlandırılır; Android ile aynı).
enum DriveApi {
    static let scope = "https://www.googleapis.com/auth/drive.file"
    static let folderName = "Flows"
    /// Uygulamanın eski adıyla açılmış klasör.
    static let legacyFolderName = "GoFlows"
    static let folderMime = "application/vnd.google-apps.folder"
    static let api = "https://www.googleapis.com/drive/v3"
    static let upload = "https://www.googleapis.com/upload/drive/v3/files"

    /// Drive sorgu dizgisindeki tek tırnak ve ters bölüyü kaçırır.
    static func escapeQuery(_ value: String) -> String {
        value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "'", with: "\\'")
    }

    static func folderQuery(_ name: String = folderName) -> String {
        "name = '\(escapeQuery(name))' and mimeType = '\(folderMime)' and trashed = false and 'root' in parents"
    }

    static func backupsQuery(_ folderId: String) -> String {
        "'\(escapeQuery(folderId))' in parents and trashed = false and mimeType = 'application/json'"
    }

    private static func object(_ body: String) -> [String: Any]? {
        guard let data = body.data(using: .utf8) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    private static func files(_ body: String) -> [Any] { object(body)?["files"] as? [Any] ?? [] }

    /// "files" listesindeki ilk dosyanın kimliği.
    static func parseFirstId(_ body: String) -> String? { (files(body).first as? [String: Any])?["id"] as? String }

    /// Yedek listesinde en fazla bu kadar sayfa okunur (100 × 20 = 2000 dosya).
    static let maxListPages = 20

    /// Sonraki sayfanın belirteci; son sayfada ya da bozuk yanıtta nil.
    static func parseNextPageToken(_ body: String) -> String? { object(body)?["nextPageToken"] as? String }

    static func parseBackupList(_ body: String) -> [DriveBackupFile] {
        let list = files(body).compactMap { element -> DriveBackupFile? in
            guard let o = element as? [String: Any], let id = o["id"] as? String else { return nil }
            let size: Int64
            if let text = o["size"] as? String { size = Int64(text) ?? 0 }
            else if let number = o["size"] as? NSNumber { size = number.int64Value }
            else { size = 0 }
            return DriveBackupFile(id: id, name: o["name"] as? String ?? "",
                                   modifiedAtMillis: (o["modifiedTime"] as? String).flatMap(parseRfc3339) ?? 0, sizeBytes: size)
        }
        // En yeni önce (eşitlikte sıra korunur).
        return list.enumerated().sorted {
            $0.element.modifiedAtMillis != $1.element.modifiedAtMillis
                ? $0.element.modifiedAtMillis > $1.element.modifiedAtMillis : $0.offset < $1.offset
        }.map(\.element)
    }

    static func parseId(_ body: String) -> String? { object(body)?["id"] as? String }

    static func parseUserEmail(_ body: String) -> String? { (object(body)?["user"] as? [String: Any])?["emailAddress"] as? String }

    /// Drive hata gövdesindeki ileti ("error.message").
    static func parseErrorMessage(_ body: String) -> String? { (object(body)?["error"] as? [String: Any])?["message"] as? String }

    /// multipart/related yükleme gövdesi: önce JSON üst veri, sonra dosya içeriği.
    static func multipartBody(boundary: String, metadataJson: String, content: String, contentMime: String) -> Data {
        var text = "--\(boundary)\r\n"
        text += "Content-Type: application/json; charset=UTF-8\r\n\r\n"
        text += metadataJson + "\r\n"
        text += "--\(boundary)\r\n"
        text += "Content-Type: \(contentMime)\r\n\r\n"
        text += content + "\r\n"
        text += "--\(boundary)--\r\n"
        return Data(text.utf8)
    }

    static func fileMetadata(name: String, parentId: String?, mime: String) -> String {
        var text = "{\"name\":\(jsonString(name)),\"mimeType\":\(jsonString(mime))"
        if let parentId { text += ",\"parents\":[\(jsonString(parentId))]" }
        return text + "}"
    }

    /// Yalnızca adı değiştiren PATCH gövdesi.
    static func renameMetadata(name: String) -> String { "{\"name\":\(jsonString(name))}" }

    private static func jsonString(_ value: String) -> String {
        var out = "\""
        for scalar in value.unicodeScalars {
            switch scalar {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            case _ where scalar.value < 0x20: out += String(format: "\\u%04x", scalar.value)
            default: out.unicodeScalars.append(scalar)
            }
        }
        return out + "\""
    }

    private static func parseRfc3339(_ text: String) -> Int64? {
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let plain = ISO8601DateFormatter()
        guard let date = withFraction.date(from: text) ?? plain.date(from: text) else { return nil }
        return Int64((date.timeIntervalSince1970 * 1000).rounded())
    }

    /// Otomatik yedeklerin dosya adı öneki; yalnızca bunlar budanır, elle alınan yedekler silinmez (Android ile aynı).
    static let autoPrefix = "Flows-auto-"
    private static let legacyAutoPrefix = "GoFlows-auto-"

    static func isAutoBackup(_ name: String) -> Bool {
        name.hasPrefix(autoPrefix) || name.hasPrefix(legacyAutoPrefix)
    }

    /// Saklanacak sayının dışında kalan otomatik yedekler (en yeniler tutulur). Elle alınan yedekler hiç listeye girmez.
    static func autoBackupsToPrune(_ files: [DriveBackupFile], keep: Int) -> [DriveBackupFile] {
        Array(files.filter { isAutoBackup($0.name) }
            .sorted { $0.modifiedAtMillis > $1.modifiedAtMillis }
            .dropFirst(max(keep, 0)))
    }

    /// Dil bağımsız, sıralanabilir dosya adı: Flows-2026-12-14_11-20.json; otomatik yedekte Flows-auto-….json
    static func backupFileName(now: Date = Date(), timeZone: TimeZone = .current, automatic: Bool = false) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd_HH-mm"
        return (automatic ? autoPrefix : "Flows-") + formatter.string(from: now) + ".json"
    }

    /// URL sorgu değeri kodlama (boşluk %20).
    static func enc(_ value: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }
}
