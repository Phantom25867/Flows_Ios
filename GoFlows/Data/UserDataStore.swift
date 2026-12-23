import Foundation
import SwiftData

/// Her Firebase kullanıcısının yerel verisini ayırır (Android `UserDataStore`):
/// kendi UserDefaults alanı (`goflows_prefs_<uid>`) ve kendi SwiftData dosyası (`goflows_<uid>.store`).
/// Cihaz geneli ayarlar (`AppSettings`) kullanıcılar arasında ortaktır.
enum UserDataStore {
    static func userDefaults(for userId: String) -> UserDefaults {
        UserDefaults(suiteName: "goflows_prefs_\(sanitize(userId))") ?? .standard
    }

    static func storeURL(for userId: String) -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        if GuestSession.isGuestUser(userId) { return guestStoreURL(base: base) }
        return base.appendingPathComponent("goflows_\(sanitize(userId)).store")
    }

    /// Misafirin dosyaları (veritabanı, profil fotoğrafı). "Yalnızca bu cihazda" sözü verildiği için klasör
    /// iCloud/bilgisayar yedeğinden dışlanır (Android `backup_rules.xml`).
    static func guestDirectory() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let directory = base.appendingPathComponent("guest", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        excludeFromBackup(directory)
        return directory
    }

    /// Eski sürümün kök klasördeki misafir veritabanı yeni klasöre taşınır.
    private static func guestStoreURL(base: URL) -> URL {
        let name = "goflows_\(sanitize(GuestSession.userId)).store"
        let target = guestDirectory().appendingPathComponent(name)
        let manager = FileManager.default
        if !manager.fileExists(atPath: target.path), manager.fileExists(atPath: base.appendingPathComponent(name).path) {
            for suffix in ["-wal", "-shm", ""] {
                let old = base.appendingPathComponent(name + suffix)
                if manager.fileExists(atPath: old.path) { try? manager.moveItem(at: old, to: URL(fileURLWithPath: target.path + suffix)) }
            }
        }
        return target
    }

    /// Misafirin tercih dosyası da yedekten dışlanır. Sistem dosyayı yeniden yazınca işaret silinebildiği için
    /// uygulama her arka plana geçişte yeniden çağırır.
    static func excludeGuestDefaultsFromBackup() {
        let name = "goflows_prefs_\(sanitize(GuestSession.userId))"
        UserDefaults(suiteName: name)?.synchronize()
        let library = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
        let file = library.appendingPathComponent("Preferences/\(name).plist")
        if FileManager.default.fileExists(atPath: file.path) { excludeFromBackup(file) }
    }

    private static func excludeFromBackup(_ url: URL) {
        var target = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? target.setResourceValues(values)
    }

    static func makeContainer(for userId: String) throws -> ModelContainer {
        let schema = Schema(GoFlowsSchema.models)
        let config = ModelConfiguration(schema: schema, url: storeURL(for: userId))
        return try ModelContainer(for: schema, configurations: [config])
    }

    /// Hesap silinince kullanıcının UserDefaults alanını kaldırır (Android `deleteLocalData`).
    static func deleteUserDefaults(for userId: String) {
        let name = "goflows_prefs_\(sanitize(userId))"
        UserDefaults(suiteName: name)?.removePersistentDomain(forName: name)
    }

    /// Kullanıcı kimliğinden dosya adı için güvenli bir parça üretir.
    private static func sanitize(_ userId: String) -> String {
        String(userId.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? Character($0) : "_" })
    }
}

/// Cihaz geneli ayarlar (Android `SettingsPreferences` / `goflows_settings` DataStore).
/// İstisna: fiyat paylaşım izni ve şehir hesaba bağlıdır; kullanıcının kendi UserDefaults alanında tutulur
/// (`load(account:)` / `save(account:)`), böylece aynı cihazda açılan ikinci hesaba sorulmadan geçmez.
struct AppSettings: Equatable {
    var storyHorizonDays: Int = 7
    var biometricLockEnabled: Bool = false
    var hideBalances: Bool = false
    var budgetStartDay: Int = 1
    var lastBackupAtMillis: Int64 = 0
    var budgetAlertsEnabled: Bool = true
    var paymentRemindersEnabled: Bool = true
    /// Fişten fiyatları isimsiz ortak listeye paylaş (`settings/preferences.sharePrices`). Hesaba bağlı.
    var sharePrices: Bool = false
    /// Ürün aramasında ve paylaşılan fiyatlarda kullanılan şehir (`settings/preferences.city`); boşsa "". Hesaba bağlı.
    var city: String = ""
    /// Tekrarlayan ödemeler günü gelince kendiliğinden işlenir (Android `autoRecordRecurring`).
    var autoRecordRecurring: Bool = true
    /// Gün içinde kayıt girilmediyse seçilen saatte hatırlat (Android `dailyReminderEnabled`).
    var dailyReminderEnabled: Bool = true
    /// Hatırlatıcı saati, gün içindeki dakika (19:00–23:30, 15 dk adım).
    var dailyReminderMinutes: Int = DailyReminderSchedule.defaultMinutes

    private enum Keys {
        static let storyHorizonDays = "story_horizon_days"
        static let biometricLock = "biometric_lock_enabled"
        static let hideBalances = "hide_balances"
        static let budgetStartDay = "budget_start_day"
        static let lastBackupAt = "last_backup_at"
        static let budgetAlerts = "budget_alerts_enabled"
        static let paymentReminders = "payment_reminders_enabled"
        static let sharePrices = "share_prices_enabled"
        static let city = "price_city"
        static let autoRecordRecurring = "auto_record_recurring"
        static let dailyReminder = "daily_reminder_enabled"
        static let dailyReminderMinutes = "daily_reminder_minutes"
    }

    /// `account` verilirse hesaba bağlı alanlar (fiyat paylaşımı, şehir) oradan okunur; verilmezse varsayılan kalır.
    static func load(_ defaults: UserDefaults = .standard, account: UserDefaults? = nil) -> AppSettings {
        var s = AppSettings()
        if defaults.object(forKey: Keys.storyHorizonDays) != nil { s.storyHorizonDays = min(max(defaults.integer(forKey: Keys.storyHorizonDays), 3), 30) }
        s.biometricLockEnabled = defaults.bool(forKey: Keys.biometricLock)
        s.hideBalances = defaults.bool(forKey: Keys.hideBalances)
        if defaults.object(forKey: Keys.budgetStartDay) != nil { s.budgetStartDay = min(max(defaults.integer(forKey: Keys.budgetStartDay), 1), 28) }
        s.lastBackupAtMillis = Int64(defaults.double(forKey: Keys.lastBackupAt))
        if defaults.object(forKey: Keys.budgetAlerts) != nil { s.budgetAlertsEnabled = defaults.bool(forKey: Keys.budgetAlerts) }
        if defaults.object(forKey: Keys.paymentReminders) != nil { s.paymentRemindersEnabled = defaults.bool(forKey: Keys.paymentReminders) }
        if let account {
            migrateAccountKeys(from: defaults, to: account)
            s.sharePrices = account.bool(forKey: Keys.sharePrices)
            s.city = account.string(forKey: Keys.city) ?? ""
        }
        if defaults.object(forKey: Keys.autoRecordRecurring) != nil { s.autoRecordRecurring = defaults.bool(forKey: Keys.autoRecordRecurring) }
        if defaults.object(forKey: Keys.dailyReminder) != nil { s.dailyReminderEnabled = defaults.bool(forKey: Keys.dailyReminder) }
        if defaults.object(forKey: Keys.dailyReminderMinutes) != nil {
            s.dailyReminderMinutes = DailyReminderSchedule.normalize(defaults.integer(forKey: Keys.dailyReminderMinutes))
        }
        return s
    }

    func save(_ defaults: UserDefaults = .standard, account: UserDefaults? = nil) {
        defaults.set(min(max(storyHorizonDays, 3), 30), forKey: Keys.storyHorizonDays)
        defaults.set(biometricLockEnabled, forKey: Keys.biometricLock)
        defaults.set(hideBalances, forKey: Keys.hideBalances)
        defaults.set(min(max(budgetStartDay, 1), 28), forKey: Keys.budgetStartDay)
        defaults.set(Double(lastBackupAtMillis), forKey: Keys.lastBackupAt)
        defaults.set(budgetAlertsEnabled, forKey: Keys.budgetAlerts)
        defaults.set(paymentRemindersEnabled, forKey: Keys.paymentReminders)
        defaults.set(autoRecordRecurring, forKey: Keys.autoRecordRecurring)
        defaults.set(dailyReminderEnabled, forKey: Keys.dailyReminder)
        defaults.set(DailyReminderSchedule.normalize(dailyReminderMinutes), forKey: Keys.dailyReminderMinutes)
        if let account {
            account.set(sharePrices, forKey: Keys.sharePrices)
            account.set(city, forKey: Keys.city)
        }
    }

    /// Eski sürümlerde cihaz geneli tutulan paylaşım izni ve şehir, o an oturum açık olan hesaba bir kez taşınır
    /// ve cihazdan silinir; sonra açılan hesaplar varsayılanla (paylaşım kapalı, şehir boş) başlar.
    static func migrateAccountKeys(from device: UserDefaults, to account: UserDefaults) {
        guard device !== account else { return }
        for key in [Keys.sharePrices, Keys.city] {
            guard let value = device.object(forKey: key) else { continue }
            if account.object(forKey: key) == nil { account.set(value, forKey: key) }
            device.removeObject(forKey: key)
        }
    }
}

/// Genel Bakış kartları (Android `DashboardCardType`).
enum DashboardCardType: String, CaseIterable, Codable, Identifiable {
    case budget, savings, payments, accounts, investments, family, cards, limits, goals, marketPrices

    var id: String { rawValue }

    var title: String {
        switch self {
        case .budget: return L("butce")
        case .savings: return L("birikim")
        case .payments: return L("odemeler")
        case .accounts: return L("acc_title")
        case .investments: return L("inv_title")
        case .family: return L("fam_title")
        case .cards: return L("kartlarim")
        case .limits: return L("kategori_limitleri")
        case .goals: return L("finansal_hedefler")
        case .marketPrices: return L("products_title")
        }
    }

    var description: String {
        switch self {
        case .budget: return L("aylik_gelir_gider_ve")
        case .savings: return L("hedeflenen_birikim_ve_kumbara")
        case .payments: return L("yaklasan_faturalar_ve_sabit")
        case .accounts: return L("acc_card_desc")
        case .investments: return L("inv_card_desc")
        case .family: return L("fam_card_desc")
        case .cards: return L("bu_ay_kredi_kartiyla")
        case .limits: return L("market_yakit_ve_fatura")
        case .goals: return L("kisa_ve_uzun_vadeli")
        case .marketPrices: return L("ios_market_prices_card_desc")
        }
    }

    var defaultExpanded: Bool { self == .budget || self == .limits || self == .marketPrices }
    /// İlk açılışta tüm kartlar açık gelir; kullanıcının kayıtlı düzeni bunu ezmez.
    var defaultVisible: Bool { true }
}

struct DashboardCardItem: Codable, Equatable, Identifiable {
    var type: DashboardCardType
    var isExpanded: Bool
    var isVisible: Bool

    var id: String { type.rawValue }

    init(type: DashboardCardType) {
        self.type = type
        isExpanded = type.defaultExpanded
        isVisible = type.defaultVisible
    }

    static var defaults: [DashboardCardItem] { DashboardCardType.allCases.map { DashboardCardItem(type: $0) } }
}
