import FirebaseCore
import Foundation
import GoogleSignIn
import UIKit

/// Google Drive yedeğinin iOS tarafı (Android `DriveBackup`): Google ile oturum (yalnızca drive.file yetkisi)
/// ve Drive REST çağrıları. Erişim jetonu saklanmaz; her işlemden önce Google Sign-In'den taze jeton alınır.
/// Bağlı hesabın e-postası ve son Drive yedeği zamanı kullanıcının kendi tercihlerinde tutulur.
@MainActor
enum DriveBackup {
    private static let emailKey = "drive_account_email"
    private static let lastBackupKey = "drive_last_backup_at"
    private static let autoKey = "drive_auto_backup"
    private static let autoNeedsConsentKey = "drive_auto_needs_consent"
    /// Otomatik yedeklemede Drive'da tutulan en fazla otomatik yedek sayısı (Android `AUTO_KEEP`).
    static let autoKeep = 7
    /// Son yedek (elle alınan dahil) bundan yeniyse otomatik yedek atlanır.
    private static let autoMinGapMillis: Int64 = 20 * 60 * 60 * 1000

    static func isAutoEnabled(_ prefs: UserDefaults) -> Bool { prefs.bool(forKey: autoKey) }

    static func setAutoEnabled(_ prefs: UserDefaults, _ enabled: Bool) {
        prefs.set(enabled, forKey: autoKey)
        prefs.removeObject(forKey: autoNeedsConsentKey)
    }

    /// Otomatik yedek, kullanıcının Google'a yeniden izin vermesini beklediği için alınamadı.
    static func autoNeedsConsent(_ prefs: UserDefaults) -> Bool { prefs.bool(forKey: autoNeedsConsentKey) }

    /// Uygulama açılınca çağrılır: otomatik yedek açık, Drive bağlı ve son yedek 20 saatten eskiyse sessizce
    /// yedek alır (iOS'ta Android'deki gibi arka plan işi yerine). İzin gerekiyorsa Ayarlar'da uyarı çıkar.
    static func runAutoBackupIfDue(prefs: UserDefaults, makeJson: () -> String) async {
        guard isAutoEnabled(prefs), connectedEmail(prefs) != nil else { return }
        let sinceLast = Int64.nowMillis - lastBackupAt(prefs)
        if sinceLast >= 0 && sinceLast < autoMinGapMillis { return }
        do {
            _ = try await backup(prefs: prefs, json: makeJson(), automatic: true)
        } catch let error as DriveApiError where error.code == 401 || error.code == 403 {
            prefs.set(true, forKey: autoNeedsConsentKey)
        } catch let error where isNetworkError(error) {
            // Ağ yoksa bir sonraki açılışta yeniden denenir.
        } catch {
            // Oturum geri yüklenemedi (ör. izin geri alındı): ekran gösterilemediği için kullanıcı uyarılır.
            prefs.set(true, forKey: autoNeedsConsentKey)
        }
    }

    static func connectedEmail(_ prefs: UserDefaults) -> String? {
        let email = prefs.string(forKey: emailKey)
        return (email?.isEmpty ?? true) ? nil : email
    }

    static func lastBackupAt(_ prefs: UserDefaults) -> Int64 { Int64(prefs.double(forKey: lastBackupKey)) }

    /// GoogleService-Info.plist'teki iOS OAuth istemcisiyle yapılandırır.
    private static func configure() -> Bool {
        if GIDSignIn.sharedInstance.configuration != nil { return true }
        guard let clientID = FirebaseApp.app()?.options.clientID else { return false }
        GIDSignIn.sharedInstance.configuration = GIDConfiguration(clientID: clientID)
        return true
    }

    /// Hesap seçimi ve izin ekranı; başarıda bağlanan hesabın e-postasını kaydedip döndürür.
    static func connect(prefs: UserDefaults, hint: String?) async throws -> String {
        guard configure(), let presenter = topViewController() else { throw DriveApiError(code: -1, message: "not configured") }
        let result = try await GIDSignIn.sharedInstance.signIn(withPresenting: presenter, hint: hint, additionalScopes: [DriveApi.scope])
        let user = result.user
        if !(user.grantedScopes ?? []).contains(DriveApi.scope) {
            throw DriveApiError(code: 403, message: "scope not granted")
        }
        let email = user.profile?.email ?? ""
        prefs.set(email, forKey: emailKey)
        prefs.removeObject(forKey: autoNeedsConsentKey)
        return email
    }

    /// Geçerli erişim jetonu; gerekirse oturum sessizce geri yüklenir ve jeton yenilenir.
    private static func token() async throws -> String {
        guard configure() else { throw DriveApiError(code: -1, message: "not configured") }
        let user: GIDGoogleUser
        if let current = GIDSignIn.sharedInstance.currentUser {
            user = current
        } else {
            user = try await GIDSignIn.sharedInstance.restorePreviousSignIn()
        }
        let refreshed = try await user.refreshTokensIfNeeded()
        return refreshed.accessToken.tokenString
    }

    /// Yedeği yükler. Otomatik yedekte ardından en yeni `autoKeep` otomatik yedek dışındakiler silinir;
    /// budama başarısız olsa da yedek alınmış sayılır (bir sonraki çalışmada yeniden denenir).
    static func backup(prefs: UserDefaults, json: String, automatic: Bool = false) async throws -> DriveBackupFile {
        let token = try await token()
        let folder = try await ensureFolder(token)
        let file = try await upload(token, folderId: folder, fileName: DriveApi.backupFileName(automatic: automatic), content: json)
        if automatic {
            if let files = try? await listFiles(token, folder: folder) {
                for old in DriveApi.autoBackupsToPrune(files, keep: autoKeep) {
                    _ = try? await request(token, "DELETE", "\(DriveApi.api)/files/\(DriveApi.enc(old.id))")
                }
            }
        }
        prefs.set(Double(Int64.nowMillis), forKey: lastBackupKey)
        prefs.removeObject(forKey: autoNeedsConsentKey)
        return file
    }

    /// Aile kayıtlarının CSV'sini Drive'daki Flows klasörüne yükler (yedek değildir: `text/csv` olduğu için
    /// yedek listesinde görünmez). Drive bağlı değilse önce Google hesap seçimi ve izin ekranı açılır.
    /// Dışarıya paylaşım izni ve kullanıcı onayı çağıran tarafta (aile ekranı) alınır.
    static func uploadCsv(prefs: UserDefaults, hint: String?, fileName: String, content: String) async throws -> DriveBackupFile {
        if connectedEmail(prefs) == nil {
            _ = try await connect(prefs: prefs, hint: hint)
        }
        let token = try await token()
        let folder = try await ensureFolder(token)
        return try await upload(token, folderId: folder, fileName: fileName, content: content, mime: "text/csv")
    }

    static func listBackups() async throws -> [DriveBackupFile] {
        let token = try await token()
        let folder = try await ensureFolder(token)
        return try await listFiles(token, folder: folder)
    }

    /// Klasördeki bütün yedekler (sayfa sayfa). Tek sayfa yetmez: elle alınan yedekler hiç silinmediği için
    /// klasör büyür ve budama eski otomatik yedekleri hiç görmezdi (Android ffac012).
    private static func listFiles(_ token: String, folder: String) async throws -> [DriveBackupFile] {
        let base = "\(DriveApi.api)/files?spaces=drive&pageSize=100&orderBy=\(DriveApi.enc("modifiedTime desc"))"
            + "&fields=\(DriveApi.enc("nextPageToken,files(id,name,modifiedTime,size)"))&q=\(DriveApi.enc(DriveApi.backupsQuery(folder)))"
        var all: [DriveBackupFile] = []
        var pageToken: String?
        var pages = 0
        repeat {
            let query = base + (pageToken.map { "&pageToken=\(DriveApi.enc($0))" } ?? "")
            let body = try await request(token, "GET", query)
            all += DriveApi.parseBackupList(body)
            pageToken = DriveApi.parseNextPageToken(body)
            pages += 1
        } while pageToken != nil && pages < DriveApi.maxListPages
        return all
    }

    static func download(_ fileId: String) async throws -> String {
        let token = try await token()
        return try await request(token, "GET", "\(DriveApi.api)/files/\(DriveApi.enc(fileId))?alt=media")
    }

    /// Google'daki izni geri alır (başarısız olsa da) ve yerel bağlantı bilgisini siler.
    static func disconnect(prefs: UserDefaults) async {
        if configure() { try? await GIDSignIn.sharedInstance.disconnect() }
        prefs.removeObject(forKey: emailKey)
        prefs.removeObject(forKey: lastBackupKey)
        prefs.removeObject(forKey: autoKey)
        prefs.removeObject(forKey: autoNeedsConsentKey)
    }

    // MARK: - REST

    /// "Flows" klasörünü bulur, yoksa oluşturur. Eski adla ("GoFlows") açılmış klasör varsa yeni klasör
    /// açılmaz, o klasör yeniden adlandırılır; böylece önceki yedekler listede kalır (Android `ensureFolder`).
    private static func ensureFolder(_ token: String) async throws -> String {
        if let found = try await findFolder(token, DriveApi.folderName) { return found }
        if let legacy = try await findFolder(token, DriveApi.legacyFolderName) {
            // Ad değiştirilemezse de (ör. geçici ağ hatası) eski klasör kullanılmaya devam eder.
            _ = try? await request(token, "PATCH", "\(DriveApi.api)/files/\(DriveApi.enc(legacy))?fields=id",
                                   body: Data(DriveApi.renameMetadata(name: DriveApi.folderName).utf8),
                                   contentType: "application/json; charset=UTF-8")
            return legacy
        }
        let created = try await request(token, "POST", "\(DriveApi.api)/files?fields=id",
                                        body: Data(DriveApi.fileMetadata(name: DriveApi.folderName, parentId: nil, mime: DriveApi.folderMime).utf8),
                                        contentType: "application/json; charset=UTF-8")
        guard let id = DriveApi.parseId(created) else { throw DriveApiError(code: -1, message: "folder id missing") }
        return id
    }

    private static func findFolder(_ token: String, _ name: String) async throws -> String? {
        DriveApi.parseFirstId(try await request(
            token, "GET", "\(DriveApi.api)/files?spaces=drive&fields=\(DriveApi.enc("files(id)"))&q=\(DriveApi.enc(DriveApi.folderQuery(name)))"))
    }

    private static func upload(_ token: String, folderId: String, fileName: String, content: String,
                               mime: String = "application/json") async throws -> DriveBackupFile {
        let boundary = "goflows-\(UUID().uuidString)"
        let body = DriveApi.multipartBody(boundary: boundary,
                                          metadataJson: DriveApi.fileMetadata(name: fileName, parentId: folderId, mime: mime),
                                          content: content, contentMime: "\(mime); charset=UTF-8")
        let response = try await request(token, "POST", "\(DriveApi.upload)?uploadType=multipart&fields=\(DriveApi.enc("id,name,modifiedTime,size"))",
                                         body: body, contentType: "multipart/related; boundary=\(boundary)")
        guard let file = DriveApi.parseBackupList("{\"files\":[\(response)]}").first else {
            throw DriveApiError(code: -1, message: "upload response missing id")
        }
        return file
    }

    private static func request(_ token: String, _ method: String, _ url: String, body: Data? = nil, contentType: String? = nil) async throws -> String {
        guard let url = URL(string: url) else { throw DriveApiError(code: -1, message: "bad url") }
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.httpMethod = method
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            request.httpBody = body
            request.setValue(contentType ?? "application/octet-stream", forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        let text = String(decoding: data, as: UTF8.self)
        let code = (response as? HTTPURLResponse)?.statusCode ?? -1
        guard (200..<300).contains(code) else { throw DriveApiError(code: code, message: DriveApi.parseErrorMessage(text) ?? "HTTP \(code)") }
        return text
    }

    private static func topViewController() -> UIViewController? {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive } ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        var top = scene?.windows.first { $0.isKeyWindow }?.rootViewController
        while let presented = top?.presentedViewController { top = presented }
        return top
    }

    /// Ağ hatası mı (Android: drive_ag_hatasi), yoksa bağlantı/izin hatası mı (drive_baglanti_hatasi)?
    static func isNetworkError(_ error: Error) -> Bool { (error as NSError).domain == NSURLErrorDomain }

    /// Kullanıcı Google penceresini kapattıysa sessiz kalınır.
    static func isCancelled(_ error: Error) -> Bool {
        let nsError = error as NSError
        return nsError.domain == GIDSignInError.errorDomain && nsError.code == GIDSignInError.Code.canceled.rawValue
    }
}
