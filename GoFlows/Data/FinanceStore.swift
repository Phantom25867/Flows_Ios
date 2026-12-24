import Foundation
import SwiftUI
import Observation
import SwiftData
import UIKit

/// Bir kullanıcının tüm finans verisini tutan ve kaydeden tek kaynak.
/// Android'de `GoFlowsMainScreen` içindeki Compose durumu + `TransactionViewModel` karşılığıdır.
/// İşlemler SwiftData'da, limitler/birikim/profil kullanıcının UserDefaults alanında saklanır.
@MainActor
@Observable
final class FinanceStore {
    let userId: String
    private let container: ModelContainer
    private let context: ModelContext
    let prefs: UserDefaults
    let rates = ExchangeRateRepository.shared
    let prices = PriceRepository.shared
    /// Firestore eşitlemesi (MainView açıkken çalışır; bkz. `startCloudSync`).
    @ObservationIgnored private(set) var cloud: CloudSync?
    /// Kopya varlık kimliği → asıl varlık kimliği (bkz. `AssetDedup`); bu oturumda görülenler.
    /// Stored property olduğu için extension'da değil sınıf gövdesinde durur (`applyCloudAssets` kullanır).
    @ObservationIgnored private var assetAliases: [String: String] = [:]
    /// Aile bütçesi (ortak alan); eşitlemeyle birlikte başlar ve durur (bkz. `startCloudSync`).
    private(set) var family: FamilyRepository?
    /// Ortak market fiyatları ve fiş tarama hakkı (Firestore'a yalnızca kullanılınca bağlanır).
    let marketPrices: MarketPriceRepository
    /// Buluta bir değişiklik yazılamadı veya bulut dinlenemedi; ana ekranda kapatılabilir uyarı gösterilir.
    /// Önceden hata yalnızca konsola yazılıyordu ve kullanıcı eşitlemenin durduğunu fark etmiyordu.
    var cloudSyncError = false
    /// Bu oturumda işlemlerin sunucu görüntüsü yerele uygulandı (otomatik tekrar kaydı bunu bekler).
    var autoRecordTransactionsReady = false
    /// Bütün cihazlarda silinen otomatik kayıtlar (`autoRecordDismissals`); nil = henüz okunmadı.
    var cloudDismissedAutoRecords: Set<String>?
    /// Otomatik tekrar kaydı bulut verisi gelmeden çalışmaz: yoksa başka cihazda silinmiş bir kayıt,
    /// bu cihazın eski verisinden yeniden üretilip buluta geri yazılırdı.
    var autoRecordReady: Bool { autoRecordTransactionsReady && cloudDismissedAutoRecords != nil }

    // MARK: Durum

    /// Saklanan (kendi para birimindeki) kayıtlar.
    private(set) var transactions: [TransactionItem] = []
    private(set) var accounts: [AccountRecord] = []
    private(set) var assets: [AssetRecord] = []
    private(set) var trades: [AssetTradeRecord] = []
    private(set) var subCategoriesByParent: [String: [SubCategoryRecord]] = [:]
    /// Kullanıcının eklediği kategoriler (ad = kullanıcının yazdığı metin).
    private(set) var customCategories: [CategoryRecord] = []

    var profileEmail: String { didSet { prefs.set(profileEmail, forKey: "profile_email") } }
    var profileName: String { didSet { prefs.set(profileName, forKey: "profile_name") } }
    /// Profil fotoğrafı (yalnızca cihazda, Android `profile_photo_path` gibi); yoksa baş harfler gösterilir.
    private(set) var profilePhoto: UIImage?
    /// Ana para birimi ayar metni ("₺ Türk Lirası (TRY)" biçimi, Android ile uyumlu).
    private(set) var currencySetting: String
    private(set) var countrySetting: String
    /// Bu kullanıcının bu cihazda bölgesel ayarı yoksa ilk açılışta ülke ve para birimi sorulur.
    /// Cevaplanmadan kapatılırsa bir sonraki açılışta yine sorulur.
    /// Bulut ayarlarının ilk sunucu yanıtı beklendi mi (bkz. `cloudSettingsSeen`); ilk açılış sorusu buna bağlı.
    private(set) var cloudSettingsChecked = false
    private(set) var needsRegionSetup: Bool {
        didSet { prefs.set(needsRegionSetup, forKey: Self.regionSetupPendingKey) }
    }
    /// İlk açılışta seçilen ülke ve para birimi; Ayarlar'daki listelerde en üstte gösterilir.
    var regionSetupCountry: AppCountry? { AppCountry.fromStorage(prefs.string(forKey: Self.regionSetupCountryKey)) }
    var regionSetupCurrency: AppCurrency? { AppCurrency.fromCode(prefs.string(forKey: Self.regionSetupCurrencyKey)) }

    static let regionSetupPendingKey = "region_setup_pending"
    static let regionSetupCountryKey = "region_setup_country"
    static let regionSetupCurrencyKey = "region_setup_currency"

    private(set) var categoryLimits: [TransactionCategory: Double] = [:]
    /// Web'de konan, telefonda düzenlenemeyen (özel kategori) limitler; buluta olduğu gibi geri yazılır.
    @ObservationIgnored private var foreignLimits: [String: Double] = [:]
    private(set) var savingsTarget: Double
    private(set) var savingsCurrent: Double
    /// Aylık toplam bütçe (telefon ve web'de konur); burada korunur ve buluta geri yazılır.
    private(set) var monthlyLimit: Double
    private(set) var savingsContributions: [SavingsContribution] = []
    /// Onay bekleyen ana para birimi değişikliği (bkz. `requestMainCurrency`); pencere bunu gösterir.
    var pendingCurrencyChange: AppCurrency?
    /// Ülke değişince önerilen para birimi için bekleyen ülke (Android `pendingCountrySuggestion`).
    var pendingCountrySuggestion: AppCountry?
    /// Ekranın altında kısa süre görünen bilgi; silmede "Geri Al" düğmesi taşır (Android snackbar).
    private(set) var notice: AppNotice?
    /// Geri alınabilecek son silme. Süre dolunca (`dismissNotice`) kesinleşir.
    @ObservationIgnored private var pendingUndo: [TransactionItem] = []
    var dashboardCards: [DashboardCardItem] { didSet { saveDashboardCards() } }

    var settings: AppSettings {
        didSet {
            settings.save(account: prefs)
            applyGlobalPreferences()
            if settings.sharedPart != oldValue.sharedPart || settings.city != oldValue.city { cloud?.localChanged() }
        }
    }

    // MARK: Kurulum

    init(userId: String) throws {
        self.userId = userId
        container = try UserDataStore.makeContainer(for: userId)
        context = ModelContext(container)
        prefs = UserDataStore.userDefaults(for: userId)
        marketPrices = MarketPriceRepository(uid: userId, prefs: prefs)

        let deviceCountry = AppCountry.deviceDefault()
        profileEmail = prefs.string(forKey: "profile_email") ?? ""
        profileName = prefs.string(forKey: "profile_name") ?? ""
        profilePhoto = ProfilePhotoStore.load(userId: userId)
        // Değer, aşağıda varsayılanlar kaydedilmeden önce okunur; mevcut kullanıcılara soru gelmez.
        needsRegionSetup = prefs.bool(forKey: Self.regionSetupPendingKey)
            || (prefs.string(forKey: "currency") == nil && prefs.string(forKey: "profile_country") == nil)
        currencySetting = prefs.string(forKey: "currency") ?? deviceCountry.defaultCurrency.displayLabel
        countrySetting = prefs.string(forKey: "profile_country") ?? deviceCountry.storageName
        savingsTarget = prefs.object(forKey: "savings_target") as? Double ?? 0
        savingsCurrent = prefs.object(forKey: "savings_current") as? Double ?? 0
        monthlyLimit = prefs.object(forKey: "monthly_limit") as? Double ?? 0
        settings = AppSettings.load(account: prefs)
        dashboardCards = Self.decodeDashboardCards(prefs.data(forKey: "dashboard_cards_json"))

        if profileName.isEmpty { profileName = profileEmail.components(separatedBy: "@").first ?? "" }
        prefs.set(needsRegionSetup, forKey: Self.regionSetupPendingKey)
        prefs.set(currencySetting, forKey: "currency")
        prefs.set(countrySetting, forKey: "profile_country")

        categoryLimits = Self.decodeLimits(prefs.string(forKey: "category_limits_json"))
        savingsContributions = Self.decode([SavingsContribution].self, prefs.data(forKey: "savings_contributions_json")) ?? []

        applyGlobalPreferences()
        seedCategoriesIfNeeded()
        ensureDefaultAccount()
        reload()
    }

    var mainCurrency: AppCurrency { AppCurrency.fromSetting(currencySetting) }
    var country: AppCountry { AppCountry.fromName(countrySetting) }

    /// Para biçimi, bakiye gizliliği ve bütçe dönemi gibi küresel tercihleri uygular.
    private func applyGlobalPreferences() {
        MoneyPreferences.main = mainCurrency
        MoneyPreferences.locale = country.locale
        MoneyPreferences.hidden = settings.hideBalances
        BudgetPeriod.startDay = settings.budgetStartDay
    }

    func refreshRates(force: Bool = false) async {
        rates.loadCached()
        await rates.refresh(force: force)
    }

    // MARK: Türetilmiş değerler

    /// Ana para birimine çevrilmiş gösterim kopyaları; tüm toplamlar bunlardan hesaplanır.
    var displayTransactions: [TransactionItem] {
        let main = mainCurrency
        let currentRates = rates.rates
        return transactions.map { $0.inMainCurrency(main, rates: currentRates) }
    }

    /// Kur olmadığı için ana birime çevrilemeyen kayıt sayısı.
    var unconvertedCount: Int {
        let main = mainCurrency.code
        let currentRates = rates.rates
        return transactions.filter {
            $0.currencyCode.caseInsensitiveCompare(main) != .orderedSame &&
            currentRates?.canConvert(from: $0.currencyCode, to: main) != true
        }.count
    }

    func snapshot(for period: YearMonth = BudgetPeriod.current) -> MonthBudgetSnapshot {
        BudgetMath.snapshot(transactions: displayTransactions, savingsContributions: savingsContributions, period: period)
    }

    var upcomingPayments: [UpcomingPayment] {
        UpcomingPayments.compute(records: displayTransactions.recurringRecords, horizonDays: settings.storyHorizonDays,
                                 budgetStartDay: settings.budgetStartDay)
    }

    var activeAccounts: [AccountRecord] { accounts.filter { !$0.isArchived } }

    func account(_ id: String?) -> AccountRecord? {
        guard let id else { return nil }
        return accounts.first { $0.id == id }
    }

    var accountBalances: [String: AccountBalance] {
        AccountBalances.compute(
            accounts: accounts.map { AccountInfo(id: $0.id, currencyCode: $0.currencyCode, openingBalance: $0.openingBalance) },
            // Yatırım alım/satımları yalnızca bakiyeyi etkiler; gelir/gider sayılmaz.
            movements: transactions.map(\.movement) + Portfolio.tradeMovements(
                trades.map(\.info),
                accountCurrencies: Dictionary(accounts.map { ($0.id, $0.currencyCode) }, uniquingKeysWith: { first, _ in first })
            ),
            rates: rates.rates
        )
    }

    var accountsTotal: (Double, Bool) {
        let infos = activeAccounts.map { AccountInfo(id: $0.id, currencyCode: $0.currencyCode, openingBalance: $0.openingBalance) }
        return AccountBalances.total(accounts: infos, balances: accountBalances, mainCurrency: mainCurrency.code, rates: rates.rates)
    }

    func subCategoryName(_ id: String?) -> String? {
        guard let id else { return nil }
        for list in subCategoriesByParent.values {
            if let sub = list.first(where: { $0.id == id }) { return sub.isCustom ? sub.nameKey : L(sub.nameKey) }
        }
        return nil
    }

    func subCategoryIcon(_ id: String?) -> String? {
        guard let id else { return nil }
        return subCategoriesByParent.values.lazy.compactMap { $0.first { $0.id == id } }.first?.iconName
    }

    /// Özel kategori renkleri: verilmezse yumuşak paletten sırayla seçilir (Android `CUSTOM_CATEGORY_COLORS`).
    static let customCategoryColors = ["#5FA8A0", "#C98B5E", "#7C93C9", "#B5799B", "#8BAA5E", "#C9A24E", "#6FA3C7", "#B98374"]

    func customCategories(of type: TransactionType) -> [CategoryRecord] {
        customCategories.filter { $0.type == type.rawValue }
    }

    func customCategory(_ id: String?) -> CategoryRecord? {
        guard let id else { return nil }
        return customCategories.first { $0.id == id }
    }

    /// Satırda gösterilecek kategori adı, simgesi ve rengi: özel kategori varsa onun, yoksa yerleşik kategorinin.
    /// Gösterilecek başlık: boş ya da yerleşik kategori adı olan başlık güncel dildeki kategori adıyla
    /// (özel kategoride kullanıcının verdiği adla) gösterilir (Android `displayTitle`).
    func displayTitle(_ item: TransactionItem) -> String {
        TransactionTitle.shown(item.title, categoryLabel: categoryDisplay(for: item).label)
    }

    func categoryDisplay(for item: TransactionItem) -> (label: String, symbol: String, color: Color) {
        if let custom = customCategory(item.categoryId) {
            return (custom.nameKey, MaterialSymbol.sf(custom.iconName), Color(hex: custom.colorHex))
        }
        return (item.category.label, item.category.symbol, item.category.color)
    }

    @discardableResult
    func createCustomCategory(type: TransactionType, name: String, iconName: String) -> String {
        let id = "custom_\(type.rawValue.lowercased())_" + UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        let all = (try? context.fetch(FetchDescriptor<CategoryRecord>())) ?? []
        let sortOrder = (all.filter { $0.type == type.rawValue }.map(\.sortOrder).max() ?? -1) + 1
        let colors = Self.customCategoryColors
        context.insert(CategoryRecord(id: id, type: type.rawValue, nameKey: name.trimmingCharacters(in: .whitespaces),
                                      iconName: iconName, colorHex: colors[((sortOrder % colors.count) + colors.count) % colors.count],
                                      isCustom: true, sortOrder: sortOrder))
        save()
        return id
    }

    @discardableResult
    func createCustomSubCategory(parentId: String, name: String, iconName: String) -> String {
        let id = "custom_sub_" + UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        let sortOrder = ((subCategoriesByParent[parentId] ?? []).map(\.sortOrder).max() ?? -1) + 1
        context.insert(SubCategoryRecord(id: id, parentCategoryId: parentId, nameKey: name.trimmingCharacters(in: .whitespaces),
                                         iconName: iconName, isCustom: true, sortOrder: sortOrder))
        save()
        return id
    }

    func renameCustomCategory(_ id: String, name: String, iconName: String) {
        guard let record = customCategory(id) else { return }
        record.nameKey = name.trimmingCharacters(in: .whitespaces)
        record.iconName = iconName
        save()
    }

    func renameCustomSubCategory(_ id: String, name: String, iconName: String) {
        guard let record = subCategoriesByParent.values.joined().first(where: { $0.id == id && $0.isCustom }) else { return }
        record.nameKey = name.trimmingCharacters(in: .whitespaces)
        record.iconName = iconName
        save()
    }

    /// Özel kategoriyi siler; kayıtları türüne uygun "Diğer" kategorisine taşır, alt kategorilerini de siler.
    func deleteCustomCategory(_ id: String) {
        guard let record = customCategory(id) else { return }
        let fallback = TransactionCategory.fallback(for: TransactionType(rawValue: record.type) ?? .EXPENSE)
        let rows = (try? context.fetch(FetchDescriptor<TransactionRecord>())) ?? []
        for row in rows where row.categoryId == id {
            row.categoryId = fallback.id
            row.subCategoryId = nil
        }
        for sub in subCategoriesByParent[id] ?? [] { context.delete(sub) }
        context.delete(record)
        save()
    }

    /// Alt kategori silinince ona bağlı kayıtların alt kategorisi boşalır (Android SET_NULL).
    func deleteCustomSubCategory(_ id: String) {
        guard let record = subCategoriesByParent.values.joined().first(where: { $0.id == id && $0.isCustom }) else { return }
        let rows = (try? context.fetch(FetchDescriptor<TransactionRecord>())) ?? []
        for row in rows where row.subCategoryId == id { row.subCategoryId = nil }
        context.delete(record)
        save()
    }

    /// Kategorinin alt kategorileri (sıralı).
    func subCategories(of category: TransactionCategory) -> [SubCategoryRecord] {
        subCategoriesByParent[category.id] ?? []
    }

    // MARK: İşlemler

    func reload() {
        let txDescriptor = FetchDescriptor<TransactionRecord>(sortBy: [SortDescriptor(\.timestamp, order: .reverse)])
        transactions = ((try? context.fetch(txDescriptor)) ?? []).map(\.item)
        accounts = (try? context.fetch(FetchDescriptor<AccountRecord>(sortBy: [SortDescriptor(\.sortOrder)]))) ?? []
        assets = (try? context.fetch(FetchDescriptor<AssetRecord>(sortBy: [SortDescriptor(\.sortOrder)]))) ?? []
        trades = (try? context.fetch(FetchDescriptor<AssetTradeRecord>(sortBy: [SortDescriptor(\.timestamp)]))) ?? []
        customCategories = ((try? context.fetch(FetchDescriptor<CategoryRecord>(sortBy: [SortDescriptor(\.sortOrder)]))) ?? [])
            .filter(\.isCustom)
        let subs = (try? context.fetch(FetchDescriptor<SubCategoryRecord>(sortBy: [SortDescriptor(\.sortOrder)]))) ?? []
        subCategoriesByParent = Dictionary(grouping: subs, by: \.parentCategoryId)
    }

    /// Kullanıcının kaydettiği işlem (Android `saveTransaction`): kurallar uygulanır, tekrar kapatıldıysa bağlı
    /// planın bütün kayıtlarında kapanır. Kural dışı kayıtta hiçbir şey yazılmaz.
    func saveTransaction(_ item: TransactionItem) {
        guard let prepared = TransactionRules.prepare(item, existing: transactions) else { return }
        if let stopped = prepared.stoppedRecurringId {
            let rows = (try? context.fetch(FetchDescriptor<TransactionRecord>())) ?? []
            for row in rows where row.recurringId == stopped {
                row.isRecurring = false
                row.recurringId = nil
            }
        }
        upsert(prepared.item)
    }

    /// Kaydın bir kopyasını bugünün tarihiyle ekler (Android `repeatTransactionNow`). Kopya tekrarlayan değildir.
    func repeatToday(_ item: TransactionItem) {
        var copy = original(of: item)
        copy.id = UUID().uuidString
        copy.timestampMillis = Int64(Date().timeIntervalSince1970 * 1000)
        copy.isRecurring = false
        copy.recurringId = nil
        upsert(copy)
        showNotice(L("bugune_tekrarlandi", displayTitle(item)))
    }

    /// Yeni kaydı ekler veya aynı kimlikli kaydı günceller. Gösterim kopyası değil, özgün kayıt verilmelidir.
    func upsert(_ item: TransactionItem) {
        var stored = item
        if let original = item.originalAmount {
            stored.amount = original
            stored.originalAmount = nil
        }
        let id = stored.id
        let descriptor = FetchDescriptor<TransactionRecord>(predicate: #Predicate { $0.id == id })
        if let existing = try? context.fetch(descriptor).first {
            existing.update(from: stored)
        } else {
            context.insert(TransactionRecord(item: stored))
        }
        save()
    }

    /// Hemen siler ve "Geri Al" düğmeli bilgi gösterir (Android `deleteTransactionWithUndo`).
    func deleteWithUndo(ids: Set<String>) {
        let removed = transactions.filter { ids.contains($0.id) }
        guard !removed.isEmpty else { return }
        dismissNotice()
        let all = (try? context.fetch(FetchDescriptor<TransactionRecord>())) ?? []
        for record in all where ids.contains(record.id) { context.delete(record) }
        save()
        pendingUndo = removed
        let text = removed.count == 1 ? L("silindi", displayTitle(removed[0])) : LP("islem_silindi", removed.count, removed.count)
        notice = AppNotice(text: text, canUndo: true)
    }

    /// Son silmeyi geri alır: özgün kayıtlar aynı kimlikleriyle geri eklenir.
    func undoDelete() {
        let items = pendingUndo
        pendingUndo = []
        notice = nil
        guard !items.isEmpty else { return }
        let existing = Set(transactions.map(\.id))
        for item in items where !existing.contains(item.id) { context.insert(TransactionRecord(item: item)) }
        save()
    }

    func showNotice(_ text: String) {
        dismissNotice()
        notice = AppNotice(text: text, canUndo: false)
    }

    /// Bilgi kapandı: geri alınmayan silme kesinleşir. Kendiliğinden işlenmiş bir tekrarlayan kayıt silindiyse
    /// aynı gün bir daha eklenmemesi için hatırlanır.
    func dismissNotice() {
        notice = nil
        let autoIds = pendingUndo.map(\.id).filter { $0.hasPrefix(RecurringAutoRecord.idPrefix) }
        pendingUndo = []
        guard !autoIds.isEmpty else { return }
        let merged = RecurringAutoRecord.mergeDismissed(dismissedAutoRecords, adding: autoIds)
        prefs.set(Array(merged), forKey: Self.dismissedAutoRecordsKey)
        // Diğer cihazlar da bilsin: yoksa onlar aynı günü yeniden üretip buluta geri yazar.
        cloud?.pushAutoRecordDismissals(autoIds)
    }

    private static let dismissedAutoRecordsKey = "dismissed_auto_records"

    /// Yalnızca bu cihazda hatırlanan silinmiş otomatik kayıtlar (bulut listesinden önceki sürümler dahil).
    var localDismissedAutoRecords: Set<String> { dismissedAutoRecords }

    private var dismissedAutoRecords: Set<String> {
        Set(prefs.stringArray(forKey: Self.dismissedAutoRecordsKey) ?? [])
    }

    /// Günü gelen tekrarlayan ödemeleri kendiliğinden ekler (Android `pendingRecurringOccurrences`);
    /// eklenen kayıt sayısını döndürür. Ayar kapalıysa hiçbir şey yapmaz.
    @discardableResult
    func autoRecordRecurring() -> Int {
        guard settings.autoRecordRecurring, autoRecordReady else { return 0 }
        let existing = Set(transactions.map(\.id))
        // "Geri Al" süresi dolmamış silmeler de sayılır; yoksa silinen kayıt o sırada yeniden üretilirdi.
        let dismissed = dismissedAutoRecords.union(cloudDismissedAutoRecords ?? []).union(pendingUndo.map(\.id))
        let pending = RecurringAutoRecord.pendingOccurrences(all: transactions, nowMillis: .nowMillis,
                                                             dismissedIds: dismissed)
            .filter { !existing.contains($0.id) }
        guard !pending.isEmpty else { return 0 }
        for item in pending {
            context.insert(TransactionRecord(item: item))
        }
        save()
        return pending.count
    }

    /// Gösterim kopyasından saklanan özgün kaydı bulur.
    func original(of item: TransactionItem) -> TransactionItem {
        transactions.first { $0.id == item.id } ?? item
    }

    // MARK: Hesaplar

    /// Kaydı (işlem, transfer veya yatırım işlemi) olan hesaplar: silinemez, yalnızca arşivlenebilir.
    var accountsWithRecords: Set<String> {
        var ids = Set<String>()
        for item in transactions {
            ids.insert(item.accountId)
            if let to = item.transferToAccountId { ids.insert(to) }
        }
        for trade in trades { if let id = trade.accountId { ids.insert(id) } }
        return ids
    }

    /// Yeni hesap ekler ya da var olanı günceller.
    func saveAccount(id: String?, name: String, type: AccountType, currencyCode: String, openingBalance: Double) {
        if let id, let existing = account(id) {
            // Ana hesabın adı boş saklanır; kullanıcı "Ana hesap" adını değiştirmediyse boş kalır.
            if !(id == AccountBalances.defaultAccountId && name == existing.displayName) { existing.name = name }
            existing.type = type.rawValue
            existing.currencyCode = currencyCode
            existing.openingBalance = openingBalance
            existing.colorHex = type.colorHex
        } else {
            let nextOrder = (accounts.map(\.sortOrder).max() ?? -1) + 1
            context.insert(AccountRecord(
                id: "acc_" + UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased(),
                name: name, type: type.rawValue, currencyCode: currencyCode, openingBalance: openingBalance,
                colorHex: type.colorHex, sortOrder: nextOrder
            ))
        }
        save()
    }

    func setArchived(_ id: String, _ archived: Bool) {
        guard id != AccountBalances.defaultAccountId, let account = account(id) else { return }
        account.isArchived = archived
        save()
    }

    /// Yalnızca kaydı olmayan, ana hesap dışındaki hesaplar silinir.
    func deleteAccount(_ id: String) {
        guard id != AccountBalances.defaultAccountId, !accountsWithRecords.contains(id), let account = account(id) else { return }
        context.delete(account)
        save()
    }

    // MARK: Yatırımlar

    var holdings: [Holding] {
        Portfolio.holdings(assets: assets.map(\.info), trades: trades.map(\.info), quotes: prices.quotes,
                           rates: rates.rates, mainCode: mainCurrency.code)
    }

    var portfolio: PortfolioSummary { Portfolio.summarize(holdings) }

    func assetRecord(_ id: String) -> AssetRecord? { assets.first { $0.id == id } }

    /// Varlıkların fiyatlarını yeniler (15 dakikadan eskiyse veya `force` ise).
    func refreshPrices(force: Bool = false) async {
        prices.loadCached()
        guard !assets.isEmpty else { return }
        await prices.refresh(assets.map { $0.priceRequest(fallbackCurrency: mainCurrency.code) }, force: force)
    }

    /// Alım/satımı kaydeder. Aynı kaynak + sembol + birimde varlık varsa ona eklenir (Android `saveTrade`).
    @discardableResult
    func saveTrade(asset draft: AssetDraft, side: TradeSide, quantity: Double, unitPrice: Double,
                   accountId: String?, cashAmount: Double?) -> String {
        let target: AssetRecord
        if let existing = assets.first(where: { $0.source == draft.source.rawValue && $0.symbol == draft.symbol && $0.currencyCode == draft.currencyCode }) {
            target = existing
        } else {
            target = AssetRecord(
                id: "ast_" + UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased(),
                kind: draft.kind.rawValue, source: draft.source.rawValue, symbol: draft.symbol, name: draft.name,
                unit: draft.unit.rawValue, currencyCode: draft.currencyCode,
                sortOrder: (assets.map(\.sortOrder).max() ?? -1) + 1
            )
            context.insert(target)
        }
        context.insert(AssetTradeRecord(
            id: "trd_" + UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased(),
            assetId: target.id, side: side.rawValue, quantity: quantity, unitPrice: unitPrice,
            timestamp: .nowMillis, accountId: accountId, cashAmount: cashAmount, note: ""
        ))
        save()
        return target.id
    }

    func deleteTrade(_ id: String) {
        guard let trade = trades.first(where: { $0.id == id }) else { return }
        context.delete(trade)
        save()
    }

    /// Varlığı ve tüm işlemlerini siler (Android'deki CASCADE).
    func deleteAsset(_ id: String) {
        for trade in trades where trade.assetId == id { context.delete(trade) }
        if let asset = assetRecord(id) { context.delete(asset) }
        save()
    }

    // MARK: Profil ve tercihler

    /// Çevrilecek para verisi var mı (Android `hasMoneyData`).
    private var hasMoneyData: Bool {
        !transactions.isEmpty || !categoryLimits.isEmpty || monthlyLimit > 0 || savingsTarget > 0 || savingsCurrent > 0
            || !savingsContributions.isEmpty || accounts.contains { $0.openingBalance != 0 }
    }

    /// Ana para birimi değişikliği ister (Android `requestMainCurrencyChange`). Henüz para verisi yoksa doğrudan
    /// geçilir ve boş hesaplar yeni birime taşınır; varsa kayıtların nasıl ele alınacağı pencerede sorulur.
    func requestMainCurrency(_ target: AppCurrency) {
        let old = mainCurrency
        guard target != old else { return }
        if !hasMoneyData {
            for account in accounts where account.currencyCode.caseInsensitiveCompare(old.code) == .orderedSame {
                account.currencyCode = target.code
            }
            storeMainCurrency(target)
            save()
            return
        }
        pendingCurrencyChange = target
        Task { await refreshRates() }
    }

    /// Bekleyen değişikliği uygular. Limitler ve birikim her zaman çevrilir; [convertRecords] ise eski ana birimdeki
    /// hesaplar ve kayıtları da bugünkü kurla kalıcı olarak yeni birime geçer.
    func applyMainCurrency(_ target: AppCurrency, convertRecords: Bool) {
        let old = mainCurrency
        pendingCurrencyChange = nil
        guard target != old, let currentRates = rates.rates,
              currentRates.canConvert(from: old.code, to: target.code) else { return }
        let change = MainCurrencyChange(from: old, to: target, rates: currentRates)
        categoryLimits = categoryLimits.mapValues(change.setting)
        // Web'de özel kategorilere konan limitler de ana birimdedir; çevrilmezse eski sayılar yeni birimde
        // buluta geri yazılırdı (ör. 1.000 ₺ limit 1.000 € olurdu).
        foreignLimits = foreignLimits.mapValues(change.setting)
        savingsTarget = change.setting(savingsTarget)
        savingsCurrent = change.setting(savingsCurrent)
        monthlyLimit = change.setting(monthlyLimit)
        savingsContributions = savingsContributions.map {
            SavingsContribution(id: $0.id, amount: change.setting($0.amount), timestampMillis: $0.timestampMillis,
                                fromBudget: $0.fromBudget)
        }
        prefs.set(Self.encodeLimits(categoryLimits), forKey: "category_limits_json")
        prefs.set(savingsTarget, forKey: "savings_target")
        prefs.set(savingsCurrent, forKey: "savings_current")
        prefs.set(monthlyLimit, forKey: "monthly_limit")
        prefs.set(try? JSONEncoder().encode(savingsContributions), forKey: "savings_contributions_json")

        if convertRecords {
            let moved = accounts.filter { change.isConverted(accountCurrency: $0.currencyCode) }
            let movedIds = Set(moved.map(\.id))
            for account in moved {
                account.currencyCode = target.code
                account.openingBalance = change.money(account.openingBalance) ?? account.openingBalance
            }
            for row in (try? context.fetch(FetchDescriptor<TransactionRecord>())) ?? [] {
                let item = row.item
                let converted = change.transaction(item, convertedAccounts: movedIds)
                if converted != item { row.update(from: converted) }
            }
            for trade in trades {
                guard let accountId = trade.accountId, movedIds.contains(accountId), let cash = trade.cashAmount else { continue }
                trade.cashAmount = change.money(cash) ?? cash
            }
        }
        storeMainCurrency(target)
        save()
        showNotice(L("ana_para_birimi_olarak", target.displayName(locale: L10n.locale), target.symbol))
    }

    private func storeMainCurrency(_ currency: AppCurrency) {
        currencySetting = currency.displayLabel
        prefs.set(currencySetting, forKey: "currency")
        applyGlobalPreferences()
    }

    /// Ayarlar'da ülke seçimi: ülkenin yaygın para birimi ana birimden farklıysa değiştirmek isteyip istemediği sorulur.
    func chooseCountry(_ country: AppCountry) {
        setCountry(country)
        if country.defaultCurrency != mainCurrency { pendingCountrySuggestion = country }
    }

    func setCountry(_ country: AppCountry) {
        countrySetting = country.storageName
        prefs.set(countrySetting, forKey: "profile_country")
        applyGlobalPreferences()
        cloud?.localChanged()
    }

    /// İlk açılış sorusunun cevabı: seçimler uygulanır ve Ayarlar'da en üstte gösterilmek üzere saklanır.
    func completeRegionSetup(country: AppCountry, currency: AppCurrency) {
        prefs.set(country.storageName, forKey: Self.regionSetupCountryKey)
        prefs.set(currency.code, forKey: Self.regionSetupCurrencyKey)
        needsRegionSetup = false
        setCountry(country)
        requestMainCurrency(currency)
    }

    /// Ayar belgesinin ilk sunucu yanıtı geldi (belge olsun olmasın) ya da beklemeye gerek yok (Android
    /// `onSettingsServerSeen`). İlk açılış sorusu ancak bundan sonra gösterilir ki hemen kapanmasın; bulutta
    /// ayar olsa da soru sorulur ve verilen cevap bulut ayarlarının yerine geçer.
    func cloudSettingsSeen() {
        if !cloudSettingsChecked { cloudSettingsChecked = true }
    }

    func setCategoryLimit(_ category: TransactionCategory, _ value: Double?) {
        guard category.canHaveLimit else { return }
        if let value, value > 0 { categoryLimits[category] = value } else { categoryLimits.removeValue(forKey: category) }
        prefs.set(Self.encodeLimits(categoryLimits), forKey: "category_limits_json")
        cloud?.localChanged()
    }

    /// Aylık toplam bütçe sınırı (Android `monthlyLimit`); 0 sınırı kaldırır.
    func setMonthlyLimit(_ value: Double) {
        guard value.isFinite else { return }
        monthlyLimit = max(value, 0)
        prefs.set(monthlyLimit, forKey: "monthly_limit")
        cloud?.localChanged()
    }

    func setSavingsTarget(_ value: Double) {
        savingsTarget = max(value, 0)
        prefs.set(savingsTarget, forKey: "savings_target")
        cloud?.localChanged()
    }

    func setSavingsCurrent(_ value: Double) {
        guard value.isFinite, value >= 0 else { return }
        savingsCurrent = value
        prefs.set(savingsCurrent, forKey: "savings_current")
        cloud?.localChanged()
    }

    /// Kumbaraya ekler; hedefi aşan kısım eklenmez (Android ile aynı). `fromBudget` false ise tutar harcanabilir
    /// bütçeden düşmez. Eklenen tutarı döndürür.
    @discardableResult
    func addSavingsContribution(_ amount: Double, fromBudget: Bool) -> Double {
        guard amount.isFinite, amount > 0 else { return 0 }
        let toAdd = min(amount, max(savingsTarget - savingsCurrent, 0))
        guard toAdd > 0 else { return 0 }
        savingsContributions.append(SavingsContribution(amount: toAdd, timestampMillis: .nowMillis, fromBudget: fromBudget))
        savingsCurrent = min(savingsCurrent + toAdd, savingsTarget)
        prefs.set(savingsCurrent, forKey: "savings_current")
        prefs.set(try? JSONEncoder().encode(savingsContributions), forKey: "savings_contributions_json")
        cloud?.localChanged()
        return toAdd
    }

    /// Tekrarlayan ödemenin bu dönemki taksitini "ödendi" olarak yeni kayıtla işler.
    func markRecurringPaid(_ template: TransactionItem) {
        var paid = original(of: template)
        paid.id = UUID().uuidString
        paid.timestampMillis = .nowMillis
        paid.recurringId = template.recurringKey
        upsert(paid)
    }

    /// Tüm işlemleri, hesapları ve kişisel verileri siler; yalnızca boş ana hesap kalır (Android `onClearAllData`).
    func resetAllData() {
        try? context.delete(model: TransactionRecord.self)
        try? context.delete(model: AssetTradeRecord.self)
        try? context.delete(model: AssetRecord.self)
        let others = (try? context.fetch(FetchDescriptor<AccountRecord>())) ?? []
        for account in others where account.id != AccountBalances.defaultAccountId { context.delete(account) }
        if let main = others.first(where: { $0.id == AccountBalances.defaultAccountId }) {
            main.name = ""
            main.type = AccountType.BANK.rawValue
            main.currencyCode = mainCurrency.code
            main.openingBalance = 0
            main.colorHex = "#10B981"
            main.sortOrder = 0
            main.isArchived = false
        }
        categoryLimits = [:]
        savingsContributions = []
        savingsTarget = 0
        savingsCurrent = 0
        monthlyLimit = 0
        for key in ["category_limits_json", "savings_contributions_json", "savings_target", "savings_current", "monthly_limit"] {
            prefs.removeObject(forKey: key)
        }
        // Telefondaki 1 aylık fiyat kaydı da silinir (paylaşılmış fiyatlar havuzda kalır).
        marketPrices.clearLocal()
        save()
    }

    // MARK: Yedekleme

    /// Android ile aynı biçimde tüm kullanıcı verisinin JSON yedeği.
    func makeBackup() -> String {
        let allCategories = (try? context.fetch(FetchDescriptor<CategoryRecord>(sortBy: [SortDescriptor(\.sortOrder)]))) ?? []
        // Özel kategoriler ve özel alt kategorisi olan yerleşik kategoriler yedeklenir.
        let categories: [BackupCategory] = allCategories.compactMap { category in
            let customSubs = (subCategoriesByParent[category.id] ?? []).filter(\.isCustom)
            guard category.isCustom || !customSubs.isEmpty else { return nil }
            return BackupCategory(id: category.id, type: TransactionType(rawValue: category.type) ?? .EXPENSE,
                                  name: category.nameKey, icon: category.iconName, color: category.colorHex,
                                  isCustom: category.isCustom, sortOrder: category.sortOrder,
                                  subs: customSubs.map { BackupSubCategory(id: $0.id, name: $0.nameKey, icon: $0.iconName, sortOrder: $0.sortOrder) })
        }
        var payload = BackupPayload()
        payload.transactions = transactions
        payload.categoryLimits = categoryLimits
        payload.savingsContributions = savingsContributions
        payload.savingsTarget = savingsTarget
        payload.savingsCurrent = savingsCurrent
        payload.monthlyLimit = monthlyLimit
        payload.mainCurrency = mainCurrency
        payload.accounts = accounts.map {
            BackupAccount(id: $0.id, name: $0.name, type: AccountType.fromStorage($0.type), currencyCode: $0.currencyCode,
                          openingBalance: $0.openingBalance, colorHex: $0.colorHex, sortOrder: $0.sortOrder,
                          isArchived: $0.isArchived, createdAt: $0.createdAt)
        }
        payload.assets = assets.map {
            BackupAsset(id: $0.id, kind: $0.kind, source: $0.source, symbol: $0.symbol, name: $0.name, unit: $0.unit,
                        currencyCode: $0.currencyCode, sortOrder: $0.sortOrder, createdAt: $0.createdAt)
        }
        payload.trades = trades.map {
            BackupTrade(id: $0.id, assetId: $0.assetId, side: $0.side, quantity: $0.quantity, unitPrice: $0.unitPrice,
                        timestamp: $0.timestamp, accountId: $0.accountId, cashAmount: $0.cashAmount, note: $0.note)
        }
        payload.customCategories = categories
        return BackupCodec.encode(payload)
    }

    /// Yedeği geri yükler (Android `onRestoreBackup`): yedekte bulunan bölümler mevcut verinin yerine geçer,
    /// bulunmayanlara dokunulmaz. Özel kategoriler yalnızca eksikse eklenir. Geçersiz dosyada false döner.
    @discardableResult
    func restoreBackup(_ raw: String) -> Bool {
        guard let payload = BackupCodec.decode(raw) else { return false }

        if let categories = payload.customCategories {
            let existingIds = Set(((try? context.fetch(FetchDescriptor<CategoryRecord>())) ?? []).map(\.id))
            let existingSubIds = Set(((try? context.fetch(FetchDescriptor<SubCategoryRecord>())) ?? []).map(\.id))
            for category in categories {
                if category.isCustom && !existingIds.contains(category.id) {
                    context.insert(CategoryRecord(id: category.id, type: category.type.rawValue, nameKey: category.name,
                                                  iconName: category.icon, colorHex: category.color, isCustom: true,
                                                  sortOrder: category.sortOrder))
                }
                for sub in category.subs where !existingSubIds.contains(sub.id) {
                    context.insert(SubCategoryRecord(id: sub.id, parentCategoryId: category.id, nameKey: sub.name,
                                                     iconName: sub.icon, isCustom: true, sortOrder: sub.sortOrder))
                }
            }
        }

        if let items = payload.transactions {
            try? context.delete(model: TransactionRecord.self)
            for item in items { context.insert(TransactionRecord(item: item)) }
        }

        if let restoredAccounts = payload.accounts {
            for account in (try? context.fetch(FetchDescriptor<AccountRecord>())) ?? [] { context.delete(account) }
            // Ana hesap yedekte yoksa (eski yedek) boş ana hesap eklenir.
            if !restoredAccounts.contains(where: { $0.id == AccountBalances.defaultAccountId }) {
                context.insert(AccountRecord(id: AccountBalances.defaultAccountId, name: "", type: AccountType.BANK.rawValue,
                                             currencyCode: (payload.mainCurrency ?? mainCurrency).code, openingBalance: 0,
                                             colorHex: "#10B981", sortOrder: 0))
            }
            for account in restoredAccounts {
                context.insert(AccountRecord(id: account.id, name: account.name, type: account.type.rawValue,
                                             currencyCode: account.currencyCode, openingBalance: account.openingBalance,
                                             colorHex: account.colorHex, sortOrder: account.sortOrder,
                                             isArchived: account.isArchived, createdAt: account.createdAt))
            }
        }

        if let restoredAssets = payload.assets {
            try? context.delete(model: AssetTradeRecord.self)
            try? context.delete(model: AssetRecord.self)
            let assetIds = Set(restoredAssets.map(\.id))
            for asset in restoredAssets {
                context.insert(AssetRecord(id: asset.id, kind: asset.kind, source: asset.source, symbol: asset.symbol,
                                           name: asset.name, unit: asset.unit, currencyCode: asset.currencyCode,
                                           sortOrder: asset.sortOrder, createdAt: asset.createdAt))
            }
            for trade in payload.trades ?? [] where assetIds.contains(trade.assetId) {
                context.insert(AssetTradeRecord(id: trade.id, assetId: trade.assetId, side: trade.side, quantity: trade.quantity,
                                                unitPrice: trade.unitPrice, timestamp: trade.timestamp, accountId: trade.accountId,
                                                cashAmount: trade.cashAmount, note: trade.note))
            }
        }

        if let limits = payload.categoryLimits {
            categoryLimits = limits
            prefs.set(Self.encodeLimits(categoryLimits), forKey: "category_limits_json")
        }
        if let contributions = payload.savingsContributions {
            savingsContributions = contributions
            prefs.set(try? JSONEncoder().encode(savingsContributions), forKey: "savings_contributions_json")
        }
        if let target = payload.savingsTarget {
            savingsTarget = target
            prefs.set(savingsTarget, forKey: "savings_target")
        }
        if let current = payload.savingsCurrent {
            savingsCurrent = current
            prefs.set(savingsCurrent, forKey: "savings_current")
        }
        if let limit = payload.monthlyLimit {
            monthlyLimit = limit
            prefs.set(monthlyLimit, forKey: "monthly_limit")
        }
        // Limitler ve birikim yedeğin ana biriminde olduğu için ana birim de ondan alınır (çevirmeden).
        if let currency = payload.mainCurrency {
            currencySetting = currency.displayLabel
            prefs.set(currencySetting, forKey: "currency")
            applyGlobalPreferences()
        }
        save()
        return true
    }

    /// İşlemlerin Excel uyumlu CSV dökümü.
    func makeCsv() -> String {
        // ISO tarih her dildeki Excel'de tarih olarak okunur; ayraçlar ülkenin Excel'ine göredir (Android ile aynı).
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        let format = BackupCodec.csvFormat(locale: MoneyPreferences.locale)
        let rows = transactions.map { item -> [String] in
            csvRow(for: item, formatter: formatter, decimal: format.decimal)
        }
        // Sütunlar Android ve web'deki CSV ile aynı sırada.
        let header: [String] = [
            L("tarih"), L("baslik"), L("kategori"), L("alt_kategori_adi"), L("tur"), L("tutar"),
            L("acc_currency"), L("acc_field"), L("odeme_yontemi"), L("tekrarlayan"), L("fam_tx_note")
        ]
        return BackupCodec.csv(header: header, rows: rows, delimiter: format.delimiter)
    }

    /// CSV'nin bir satırı. Swift derleyicisi uzun dizi ifadelerinde zorlandığı için adım adım kurulur.
    private func csvRow(for item: TransactionItem, formatter: DateFormatter, decimal: String) -> [String] {
        let typeLabel: String
        switch item.type {
        case .INCOME: typeLabel = L("gelir")
        case .EXPENSE: typeLabel = L("gider")
        case .TRANSFER: typeLabel = L("transfer")
        }
        var accountLabel = csvAccountName(item.accountId)
        if let target = item.transferToAccountId {
            accountLabel += " → " + csvAccountName(target)
        }
        let recurring = item.isRecurring ? item.recurringFrequency.rawValue : "-"
        var row: [String] = []
        row.append(formatter.string(from: item.date))
        row.append(displayTitle(item))
        row.append(categoryDisplay(for: item).label)
        row.append(subCategoryName(item.subCategoryId) ?? "")
        row.append(typeLabel)
        row.append(BackupCodec.csvAmount(item.amount, decimal: decimal))
        row.append(item.currencyCode)
        row.append(accountLabel)
        row.append(item.paymentMethod.label)
        row.append(recurring)
        row.append(item.note)
        return row
    }

    private func csvAccountName(_ id: String) -> String {
        account(id)?.displayName ?? id
    }

    // MARK: Yardımcılar

    private func save() {
        try? context.save()
        reload()
        cloud?.localChanged()
    }

    /// Yerleşik kategorileri ekler; var olanların simge, renk ve sırası güncellenir (Android `upsertCategories`).
    /// Yeni eklenen alt kategoriler (ör. "Diğer") mevcut kullanıcılara da gelir.
    private func seedCategoriesIfNeeded() {
        let categories = Dictionary(((try? context.fetch(FetchDescriptor<CategoryRecord>())) ?? []).map { ($0.id, $0) },
                                    uniquingKeysWith: { first, _ in first })
        let subs = Dictionary(((try? context.fetch(FetchDescriptor<SubCategoryRecord>())) ?? []).map { ($0.id, $0) },
                              uniquingKeysWith: { first, _ in first })
        for (index, seed) in DefaultCategories.seeds.enumerated() {
            if let existing = categories[seed.id] {
                existing.iconName = seed.icon
                existing.colorHex = seed.color
                existing.sortOrder = index
            } else {
                context.insert(CategoryRecord(id: seed.id, type: seed.type.rawValue, nameKey: seed.id,
                                              iconName: seed.icon, colorHex: seed.color, sortOrder: index))
            }
            for (subIndex, sub) in seed.subCategories.enumerated() {
                let id = "\(seed.id)_\(sub.key)"
                if let existing = subs[id] {
                    if !existing.isCustom { existing.iconName = sub.icon }
                } else {
                    context.insert(SubCategoryRecord(id: id, parentCategoryId: seed.id, nameKey: id,
                                                     iconName: sub.icon, sortOrder: subIndex))
                }
            }
        }
        try? context.save()
    }

    /// İlk açılışta ana para biriminde, silinemeyen "Ana hesap" oluşturulur.
    private func ensureDefaultAccount() {
        let id = AccountBalances.defaultAccountId
        let descriptor = FetchDescriptor<AccountRecord>(predicate: #Predicate { $0.id == id })
        if (try? context.fetch(descriptor).first) == nil {
            context.insert(AccountRecord(id: id, name: "", type: AccountType.BANK.rawValue,
                                         currencyCode: mainCurrency.code, openingBalance: 0,
                                         colorHex: "#10B981", sortOrder: 0))
            try? context.save()
        }
    }

    private func saveDashboardCards() {
        prefs.set(try? JSONEncoder().encode(dashboardCards), forKey: "dashboard_cards_json")
    }

    private static func decodeDashboardCards(_ data: Data?) -> [DashboardCardItem] {
        guard let saved = decode([DashboardCardItem].self, data), !saved.isEmpty else { return DashboardCardItem.defaults }
        // Sonradan eklenen kart türleri listenin sonuna eklenir.
        let missing = DashboardCardType.allCases.filter { type in !saved.contains { $0.type == type } }
        return saved + missing.map { DashboardCardItem(type: $0) }
    }

    /// Android ile aynı biçim: {"exp_dining": 1500.0, ...}
    private static func encodeLimits(_ limits: [TransactionCategory: Double]) -> String {
        let dict = Dictionary(uniqueKeysWithValues: limits.map { ($0.key.id, $0.value) })
        let data = (try? JSONSerialization.data(withJSONObject: dict)) ?? Data("{}".utf8)
        return String(data: data, encoding: .utf8) ?? "{}"
    }

    private static func decodeLimits(_ raw: String?) -> [TransactionCategory: Double] {
        guard let raw, let data = raw.data(using: .utf8),
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        var result: [TransactionCategory: Double] = [:]
        for (key, value) in dict {
            guard let category = TransactionCategory.fromLegacyName(key), category.canHaveLimit,
                  let number = (value as? NSNumber)?.doubleValue, number > 0 else { continue }
            result[category] = number
        }
        return result
    }

    private static func decode<T: Decodable>(_ type: T.Type, _ data: Data?) -> T? {
        guard let data else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }
}

// MARK: - Bulut eşitlemesi

/// Ayarların cihazlar arasında ortak olan kısmı (kilit, bakiye gizleme gibi cihaz ayarları hariç).
extension AppSettings {
    var sharedPart: [Int] {
        [budgetStartDay, storyHorizonDays, budgetAlertsEnabled ? 1 : 0, paymentRemindersEnabled ? 1 : 0, sharePrices ? 1 : 0]
    }
}

extension FinanceStore {
    /// Firestore eşitlemesini başlatır (Android `CloudSyncEffects` + `startCloudSync`).
    func startCloudSync() {
        guard cloud == nil else { return }
        let sync = CloudSync(uid: userId, store: self)
        cloud = sync
        sync.start()
        // Ailenin dinlenmesi ana ekran açıkken sürer (Android `family.start()`).
        let familyRepository = family ?? FamilyRepository(uid: userId, prefs: prefs)
        family = familyRepository
        familyRepository.start()
        // Fiş tarama hakkı da canlı dinlenir (ana sayfa kartı ve tarama öncesi kontrol).
        marketPrices.start()
    }

    func stopCloudSync() {
        cloud?.stop()
        cloud = nil
        family?.stop()
        marketPrices.stop()
        cloudSyncError = false
        autoRecordTransactionsReady = false
        cloudDismissedAutoRecords = nil
    }

    /// Aile ekranında üyenin görünen adı (profil adı, yoksa e-postanın @ öncesi).
    var familyMemberName: String {
        let name = profileName.trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? (profileEmail.components(separatedBy: "@").first ?? "") : name
    }

    // MARK: Yerel durumun bulut görünümü

    func cloudTransactions() -> [CloudTransaction] { transactions.map(CloudTransaction.init(item:)) }

    func cloudCategories() -> [CloudCategory] {
        customCategories.map {
            CloudCategory(id: $0.id, type: $0.type, name: $0.nameKey, iconName: $0.iconName, colorHex: $0.colorHex, sortOrder: $0.sortOrder)
        }
    }

    func cloudSubCategories() -> [CloudSubCategory] {
        subCategoriesByParent.values.joined().filter(\.isCustom).map {
            CloudSubCategory(id: $0.id, parentCategoryId: $0.parentCategoryId, name: $0.nameKey, iconName: $0.iconName, sortOrder: $0.sortOrder)
        }
    }

    func cloudAccounts() -> [CloudAccount] {
        accounts.map {
            CloudAccount(id: $0.id, name: $0.name, type: $0.type, currencyCode: $0.currencyCode, openingBalance: $0.openingBalance,
                         colorHex: $0.colorHex, sortOrder: $0.sortOrder, isArchived: $0.isArchived, createdAt: $0.createdAt)
        }
    }

    func cloudAssets() -> [CloudAsset] {
        assets.map {
            CloudAsset(id: $0.id, kind: $0.kind, source: $0.source, symbol: $0.symbol, name: $0.name, unit: $0.unit,
                       currencyCode: $0.currencyCode, sortOrder: $0.sortOrder, createdAt: $0.createdAt)
        }
    }

    func cloudTrades() -> [CloudTrade] {
        trades.map {
            CloudTrade(id: $0.id, assetId: $0.assetId, side: $0.side, quantity: $0.quantity, unitPrice: $0.unitPrice,
                       timestamp: $0.timestamp, accountId: $0.accountId, cashAmount: $0.cashAmount, note: $0.note)
        }
    }

    func cloudContributions() -> [CloudContribution] {
        savingsContributions.map {
            CloudContribution(id: $0.id, amount: $0.amount, timestamp: $0.timestampMillis, fromBudget: $0.fromBudget)
        }
    }

    func cloudBudget() -> CloudBudget {
        let limits = Dictionary(categoryLimits.map { ($0.key.id, $0.value) }, uniquingKeysWith: { first, _ in first })
        return CloudBudget(categoryLimits: foreignLimits.merging(limits) { _, local in local },
                    savingsTarget: savingsTarget, savingsCurrent: savingsCurrent, monthlyLimit: monthlyLimit)
    }

    func cloudSettings() -> CloudSettings {
        CloudSettings(mainCurrency: mainCurrency.code, country: country.localeTag,
                      budgetStartDay: settings.budgetStartDay, storyHorizonDays: settings.storyHorizonDays,
                      budgetAlertsEnabled: settings.budgetAlertsEnabled, paymentRemindersEnabled: settings.paymentRemindersEnabled,
                      sharePrices: settings.sharePrices, city: CloudSettings.cleanCity(settings.city))
    }

    // MARK: Buluttan gelen değişiklikleri uygulama
    // Her fonksiyon uygulayamadığı kayıtların kimliklerini döndürür (sonra yeniden denenir).

    func applyCloudTransactions(_ upserts: [CloudTransaction], deletes: [String]) -> Set<String> {
        let rows = (try? context.fetch(FetchDescriptor<TransactionRecord>())) ?? []
        let byId = Dictionary(rows.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for doc in upserts {
            if let existing = byId[doc.id] {
                // Fiş görseli yalnızca bu cihazdadır; korunur.
                existing.update(from: doc.item(receiptUri: existing.receiptUri))
            } else {
                context.insert(TransactionRecord(item: doc.item(receiptUri: nil)))
            }
        }
        for id in deletes { if let row = byId[id] { context.delete(row) } }
        save()
        return []
    }

    func applyCloudCategories(_ upserts: [CloudCategory], deletes: [String]) -> Set<String> {
        let all = (try? context.fetch(FetchDescriptor<CategoryRecord>())) ?? []
        let byId = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var skipped = Set<String>()
        for doc in upserts {
            if let existing = byId[doc.id] {
                // Yerleşik kategori kimliğiyle gelen özel kategori kabul edilmez.
                guard existing.isCustom else { skipped.insert(doc.id); continue }
                existing.type = doc.type
                existing.nameKey = doc.name
                existing.iconName = doc.iconName
                existing.colorHex = doc.colorHex
                existing.sortOrder = doc.sortOrder
            } else {
                context.insert(CategoryRecord(id: doc.id, type: doc.type, nameKey: doc.name, iconName: doc.iconName,
                                              colorHex: doc.colorHex, isCustom: true, sortOrder: doc.sortOrder))
            }
        }
        if !deletes.isEmpty {
            let rows = (try? context.fetch(FetchDescriptor<TransactionRecord>())) ?? []
            let subs = (try? context.fetch(FetchDescriptor<SubCategoryRecord>())) ?? []
            for id in deletes {
                guard let record = byId[id], record.isCustom else { continue }
                // Kayıtlar türüne uygun "Diğer" kategorisine taşınır (yerel silmeyle aynı).
                let fallback = TransactionCategory.fallback(for: TransactionType(rawValue: record.type) ?? .EXPENSE)
                for row in rows where row.categoryId == id {
                    row.categoryId = fallback.id
                    row.subCategoryId = nil
                }
                for sub in subs where sub.parentCategoryId == id { context.delete(sub) }
                context.delete(record)
            }
        }
        save()
        return skipped
    }

    func applyCloudSubCategories(_ upserts: [CloudSubCategory], deletes: [String]) -> Set<String> {
        let all = (try? context.fetch(FetchDescriptor<SubCategoryRecord>())) ?? []
        let byId = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let categoryIds = Set(((try? context.fetch(FetchDescriptor<CategoryRecord>())) ?? []).map(\.id))
        var skipped = Set<String>()
        for doc in upserts {
            // Üst kategorisi henüz gelmemişse sonra yeniden denenir.
            guard categoryIds.contains(doc.parentCategoryId) else { skipped.insert(doc.id); continue }
            if let existing = byId[doc.id] {
                guard existing.isCustom else { skipped.insert(doc.id); continue }
                existing.parentCategoryId = doc.parentCategoryId
                existing.nameKey = doc.name
                existing.iconName = doc.iconName
                existing.sortOrder = doc.sortOrder
            } else {
                context.insert(SubCategoryRecord(id: doc.id, parentCategoryId: doc.parentCategoryId, nameKey: doc.name,
                                                 iconName: doc.iconName, isCustom: true, sortOrder: doc.sortOrder))
            }
        }
        if !deletes.isEmpty {
            let rows = (try? context.fetch(FetchDescriptor<TransactionRecord>())) ?? []
            for id in deletes {
                guard let record = byId[id], record.isCustom else { continue }
                for row in rows where row.subCategoryId == id { row.subCategoryId = nil }
                context.delete(record)
            }
        }
        save()
        return skipped
    }

    func applyCloudAccounts(_ upserts: [CloudAccount], deletes: [String]) -> Set<String> {
        let all = (try? context.fetch(FetchDescriptor<AccountRecord>())) ?? []
        let byId = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for doc in upserts {
            let archived = doc.isArchived && doc.id != AccountBalances.defaultAccountId
            if let existing = byId[doc.id] {
                existing.name = doc.name
                existing.type = doc.type
                existing.currencyCode = doc.currencyCode
                existing.openingBalance = doc.openingBalance
                existing.colorHex = doc.colorHex
                existing.sortOrder = doc.sortOrder
                existing.isArchived = archived
                existing.createdAt = doc.createdAt
            } else {
                context.insert(AccountRecord(id: doc.id, name: doc.name, type: doc.type, currencyCode: doc.currencyCode,
                                             openingBalance: doc.openingBalance, colorHex: doc.colorHex, sortOrder: doc.sortOrder,
                                             isArchived: archived, createdAt: doc.createdAt))
            }
        }
        // Ana hesap hiçbir zaman silinmez.
        for id in deletes where id != AccountBalances.defaultAccountId {
            if let record = byId[id] { context.delete(record) }
        }
        save()
        return []
    }

    /// Buluttan gelen varlıklar. Aynı kaynak + sembol + birimde iki kimlik varsa (iki cihaz aynı varlığı
    /// ayrı ayrı eklediyse) bütün cihazlar aynı asılı seçer (`AssetDedup`): kopya buluttan geliyorsa
    /// atlanır ve alım/satımları asıla taşınır; kopya bu cihazdaysa asıl onun yerine geçer, kopyanın
    /// alım/satımları taşınır (ayna ardından kopyayı buluttan siler, taşınan işlemleri yazar).
    /// Buluttan silinen bir varlığın yerinde aynı anahtarlı başka varlık varsa işlemleri silinmez, ona
    /// taşınır: silinen bir kopyadır. Böylece kopya yüzünden hiçbir cihazda alım/satım silinmez.
    func applyCloudAssets(_ upserts: [CloudAsset], deletes: [String]) -> Set<String> {
        let all = (try? context.fetch(FetchDescriptor<AssetRecord>())) ?? []
        let allTrades = (try? context.fetch(FetchDescriptor<AssetTradeRecord>())) ?? []
        func key(_ source: String, _ symbol: String, _ currency: String) -> AssetDedup.Key {
            AssetDedup.Key(source: source, symbol: symbol, currencyCode: currency)
        }
        struct Candidate { let id: String; let key: AssetDedup.Key; let createdAt: Int64 }
        var candidates: [String: Candidate] = [:]
        for a in all { candidates[a.id] = Candidate(id: a.id, key: key(a.source, a.symbol, a.currencyCode), createdAt: a.createdAt) }
        for d in upserts { candidates[d.id] = Candidate(id: d.id, key: key(d.source, d.symbol, d.currencyCode), createdAt: d.createdAt) }
        let aliases = AssetDedup.aliases(Array(candidates.values), id: \.id, key: \.key, createdAt: \.createdAt)
        assetAliases.merge(aliases) { _, new in new }

        var byId = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var skipped = Set<String>()
        for doc in upserts {
            if aliases[doc.id] != nil {
                skipped.insert(doc.id)
                continue
            }
            // Bu cihazdaki kopya: işlemleri asıla taşınır, kopya silinir.
            for dup in byId.values where dup.id != doc.id && key(dup.source, dup.symbol, dup.currencyCode) == key(doc.source, doc.symbol, doc.currencyCode) {
                for trade in allTrades where trade.assetId == dup.id { trade.assetId = doc.id }
                byId[dup.id] = nil
                context.delete(dup)
            }
            if let existing = byId[doc.id] {
                existing.kind = doc.kind
                existing.source = doc.source
                existing.symbol = doc.symbol
                existing.name = doc.name
                existing.unit = doc.unit
                existing.currencyCode = doc.currencyCode
                existing.sortOrder = doc.sortOrder
                existing.createdAt = doc.createdAt
            } else {
                let record = AssetRecord(id: doc.id, kind: doc.kind, source: doc.source, symbol: doc.symbol, name: doc.name,
                                         unit: doc.unit, currencyCode: doc.currencyCode, sortOrder: doc.sortOrder, createdAt: doc.createdAt)
                context.insert(record)
                byId[doc.id] = record
            }
        }
        for id in deletes {
            guard let record = byId[id] else { continue }
            let recordKey = key(record.source, record.symbol, record.currencyCode)
            if let survivor = byId.values.first(where: { $0.id != id && key($0.source, $0.symbol, $0.currencyCode) == recordKey }) {
                for trade in allTrades where trade.assetId == id { trade.assetId = survivor.id }
            } else {
                for trade in allTrades where trade.assetId == id { context.delete(trade) }
            }
            byId[id] = nil
            context.delete(record)
        }
        save()
        return skipped
    }

    func applyCloudTrades(_ upserts: [CloudTrade], deletes: [String]) -> Set<String> {
        let all = (try? context.fetch(FetchDescriptor<AssetTradeRecord>())) ?? []
        let byId = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let assetIds = Set(((try? context.fetch(FetchDescriptor<AssetRecord>())) ?? []).map(\.id))
        var skipped = Set<String>()
        for incoming in upserts {
            var doc = incoming
            // Kopya varlığa bağlı alım/satım asıl varlığa taşınır; yerel hali buluttakinden farklı kaldığı
            // için ayna onu buluta da asıl varlık kimliğiyle yazar.
            if !assetIds.contains(doc.assetId), let canonical = assetAliases[doc.assetId], assetIds.contains(canonical) {
                doc.assetId = canonical
            }
            // Varlığı henüz gelmemişse sonra yeniden denenir.
            guard assetIds.contains(doc.assetId) else { skipped.insert(doc.id); continue }
            if let existing = byId[doc.id] {
                existing.assetId = doc.assetId
                existing.side = doc.side
                existing.quantity = doc.quantity
                existing.unitPrice = doc.unitPrice
                existing.timestamp = doc.timestamp
                existing.accountId = doc.accountId
                existing.cashAmount = doc.cashAmount
                existing.note = doc.note
            } else {
                context.insert(AssetTradeRecord(id: doc.id, assetId: doc.assetId, side: doc.side, quantity: doc.quantity,
                                                unitPrice: doc.unitPrice, timestamp: doc.timestamp, accountId: doc.accountId,
                                                cashAmount: doc.cashAmount, note: doc.note))
            }
        }
        for id in deletes { if let record = byId[id] { context.delete(record) } }
        save()
        return skipped
    }

    func applyCloudContributions(_ upserts: [CloudContribution], deletes: [String]) -> Set<String> {
        var list = savingsContributions.filter { !Set(deletes).contains($0.id) }
        for doc in upserts {
            let item = SavingsContribution(id: doc.id, amount: doc.amount, timestampMillis: doc.timestamp,
                                           fromBudget: doc.fromBudget)
            if let index = list.firstIndex(where: { $0.id == doc.id }) { list[index] = item } else { list.append(item) }
        }
        savingsContributions = list.sorted { $0.timestampMillis < $1.timestampMillis }
        prefs.set(try? JSONEncoder().encode(savingsContributions), forKey: "savings_contributions_json")
        return []
    }

    func applyCloudBudget(_ budget: CloudBudget) {
        let split = budget.splitLimits
        categoryLimits = split.editable
        foreignLimits = split.foreign
        savingsTarget = budget.savingsTarget
        savingsCurrent = budget.savingsCurrent
        monthlyLimit = budget.monthlyLimit
        prefs.set(monthlyLimit, forKey: "monthly_limit")
        prefs.set(Self.encodeLimits(categoryLimits), forKey: "category_limits_json")
        prefs.set(savingsTarget, forKey: "savings_target")
        prefs.set(savingsCurrent, forKey: "savings_current")
    }

    func applyCloudSettings(_ shared: CloudSettings) {
        // Ana birim çevrilmeden alınır: limitler ve birikim zaten bulutta yeni birimdedir.
        if let currency = AppCurrency.fromCode(shared.mainCurrency), currency != mainCurrency {
            currencySetting = currency.displayLabel
            prefs.set(currencySetting, forKey: "currency")
        }
        if let newCountry = AppCountry.allCases.first(where: { $0.localeTag == shared.country }), newCountry != country {
            countrySetting = newCountry.storageName
            prefs.set(countrySetting, forKey: "profile_country")
        }
        var next = settings
        next.budgetStartDay = shared.budgetStartDay
        next.storyHorizonDays = shared.storyHorizonDays
        next.budgetAlertsEnabled = shared.budgetAlertsEnabled
        next.paymentRemindersEnabled = shared.paymentRemindersEnabled
        next.sharePrices = shared.sharePrices
        next.city = shared.city ?? ""
        if next != settings { settings = next }
        applyGlobalPreferences()
    }

    // MARK: Hesap silme

    /// Bu kullanıcının yerel verisini (SwiftData dosyası ve UserDefaults alanı) siler.
    /// Yeni profil fotoğrafını kaydeder (nil fotoğrafı kaldırır). Başarılıysa true.
    @discardableResult
    func setProfilePhoto(_ image: UIImage?) -> Bool {
        guard let image else {
            ProfilePhotoStore.delete(userId: userId)
            profilePhoto = nil
            return true
        }
        guard let saved = ProfilePhotoStore.save(image, userId: userId) else { return false }
        profilePhoto = saved
        return true
    }

    func deleteLocalData() {
        stopCloudSync()
        ProfilePhotoStore.delete(userId: userId)
        profilePhoto = nil
        marketPrices.clearLocal()
        try? context.delete(model: TransactionRecord.self)
        try? context.delete(model: AssetTradeRecord.self)
        try? context.delete(model: AssetRecord.self)
        try? context.delete(model: AccountRecord.self)
        try? context.delete(model: SubCategoryRecord.self)
        try? context.delete(model: CategoryRecord.self)
        try? context.save()
        UserDataStore.deleteUserDefaults(for: userId)
    }
}

/// Ekranın altında kısa süre görünen bilgi satırı.
struct AppNotice: Identifiable, Equatable {
    let id = UUID()
    let text: String
    let canUndo: Bool
}
