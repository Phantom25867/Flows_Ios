import Foundation
import SwiftUI
import Observation
import SwiftData

/// Bir kullanıcının tüm finans verisini tutan ve kaydeden tek kaynak.
/// Android'de `GoFlowsMainScreen` içindeki Compose durumu + `TransactionViewModel` karşılığıdır.
/// İşlemler SwiftData'da, limitler/birikim/profil kullanıcının UserDefaults alanında saklanır.
@MainActor
@Observable
final class FinanceStore {
    let userId: String
    private let container: ModelContainer
    private let context: ModelContext
    private let prefs: UserDefaults
    let rates = ExchangeRateRepository.shared
    let prices = PriceRepository.shared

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
    /// Ana para birimi ayar metni ("₺ Türk Lirası (TRY)" biçimi, Android ile uyumlu).
    private(set) var currencySetting: String
    private(set) var countrySetting: String

    private(set) var categoryLimits: [TransactionCategory: Double] = [:]
    private(set) var savingsTarget: Double
    private(set) var savingsCurrent: Double
    private(set) var savingsContributions: [SavingsContribution] = []
    var dashboardCards: [DashboardCardItem] { didSet { saveDashboardCards() } }

    var settings: AppSettings {
        didSet {
            settings.save()
            applyGlobalPreferences()
        }
    }

    // MARK: Kurulum

    init(userId: String) throws {
        self.userId = userId
        container = try UserDataStore.makeContainer(for: userId)
        context = ModelContext(container)
        prefs = UserDataStore.userDefaults(for: userId)

        let deviceCountry = AppCountry.deviceDefault()
        profileEmail = prefs.string(forKey: "profile_email") ?? ""
        profileName = prefs.string(forKey: "profile_name") ?? ""
        currencySetting = prefs.string(forKey: "currency") ?? deviceCountry.defaultCurrency.displayLabel
        countrySetting = prefs.string(forKey: "profile_country") ?? deviceCountry.storageName
        savingsTarget = prefs.object(forKey: "savings_target") as? Double ?? 0
        savingsCurrent = prefs.object(forKey: "savings_current") as? Double ?? 0
        settings = AppSettings.load()
        dashboardCards = Self.decodeDashboardCards(prefs.data(forKey: "dashboard_cards_json"))

        if profileName.isEmpty { profileName = profileEmail.components(separatedBy: "@").first ?? "" }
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
        UpcomingPayments.compute(records: displayTransactions.recurringRecords, horizonDays: settings.storyHorizonDays)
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

    func delete(ids: Set<String>) {
        guard !ids.isEmpty else { return }
        let all = (try? context.fetch(FetchDescriptor<TransactionRecord>())) ?? []
        for record in all where ids.contains(record.id) { context.delete(record) }
        save()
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

    /// Ana para birimini değiştirir. Limitler ve birikim ana birimde tutulduğu için kurla çevrilir
    /// (Android `MainCurrencyChangeDialog` davranışı). Kayıtlar kendi biriminde kalır.
    func setMainCurrency(_ currency: AppCurrency) {
        let old = mainCurrency
        guard old != currency else { return }
        if let currentRates = rates.rates, currentRates.canConvert(from: old.code, to: currency.code) {
            func convert(_ value: Double) -> Double {
                Money.round(currentRates.convert(value, from: old.code, to: currency.code) ?? value, fractionDigits: currency.fractionDigits)
            }
            categoryLimits = categoryLimits.mapValues(convert)
            savingsTarget = convert(savingsTarget)
            savingsCurrent = convert(savingsCurrent)
            savingsContributions = savingsContributions.map {
                SavingsContribution(id: $0.id, amount: convert($0.amount), timestampMillis: $0.timestampMillis)
            }
            prefs.set(Self.encodeLimits(categoryLimits), forKey: "category_limits_json")
            prefs.set(savingsTarget, forKey: "savings_target")
            prefs.set(savingsCurrent, forKey: "savings_current")
            prefs.set(try? JSONEncoder().encode(savingsContributions), forKey: "savings_contributions_json")
        }
        currencySetting = currency.displayLabel
        prefs.set(currencySetting, forKey: "currency")
        applyGlobalPreferences()
    }

    func setCountry(_ country: AppCountry) {
        countrySetting = country.storageName
        prefs.set(countrySetting, forKey: "profile_country")
        applyGlobalPreferences()
    }

    func setCategoryLimit(_ category: TransactionCategory, _ value: Double?) {
        guard category.canHaveLimit else { return }
        if let value, value > 0 { categoryLimits[category] = value } else { categoryLimits.removeValue(forKey: category) }
        prefs.set(Self.encodeLimits(categoryLimits), forKey: "category_limits_json")
    }

    func setSavingsTarget(_ value: Double) {
        savingsTarget = max(value, 0)
        prefs.set(savingsTarget, forKey: "savings_target")
    }

    func setSavingsCurrent(_ value: Double) {
        guard value.isFinite, value >= 0 else { return }
        savingsCurrent = value
        prefs.set(savingsCurrent, forKey: "savings_current")
    }

    /// Kumbaraya ekler; hedefi aşan kısım eklenmez (Android ile aynı). Eklenen tutarı döndürür.
    @discardableResult
    func addSavingsContribution(_ amount: Double) -> Double {
        guard amount.isFinite, amount > 0 else { return 0 }
        let toAdd = min(amount, max(savingsTarget - savingsCurrent, 0))
        guard toAdd > 0 else { return 0 }
        savingsContributions.append(SavingsContribution(amount: toAdd, timestampMillis: .nowMillis))
        savingsCurrent = min(savingsCurrent + toAdd, savingsTarget)
        prefs.set(savingsCurrent, forKey: "savings_current")
        prefs.set(try? JSONEncoder().encode(savingsContributions), forKey: "savings_contributions_json")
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

    /// Tüm işlemleri, hesapları (ana hesap hariç) ve kişisel verileri siler.
    func resetAllData() {
        try? context.delete(model: TransactionRecord.self)
        try? context.delete(model: AssetTradeRecord.self)
        try? context.delete(model: AssetRecord.self)
        let others = (try? context.fetch(FetchDescriptor<AccountRecord>())) ?? []
        for account in others where account.id != AccountBalances.defaultAccountId { context.delete(account) }
        categoryLimits = [:]
        savingsContributions = []
        savingsTarget = 0
        savingsCurrent = 0
        for key in ["category_limits_json", "savings_contributions_json", "savings_target", "savings_current"] {
            prefs.removeObject(forKey: key)
        }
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
        let formatter = DateFormatter()
        formatter.locale = L10n.locale
        formatter.dateFormat = "dd.MM.yyyy HH:mm"
        let rows = transactions.map { item -> [String] in
            let typeLabel: String
            switch item.type {
            case .INCOME: typeLabel = L("gelir")
            case .EXPENSE: typeLabel = L("gider")
            case .TRANSFER: typeLabel = L("transfer")
            }
            return [formatter.string(from: item.date), item.title, categoryDisplay(for: item).label, typeLabel,
                    String(item.amount).replacingOccurrences(of: ".", with: ","), item.paymentMethod.label,
                    item.isRecurring ? item.recurringFrequency.rawValue : "-"]
        }
        return BackupCodec.csv(header: [L("tarih"), L("baslik"), L("kategori"), L("tur"), L("tutar"), L("odeme_yontemi"), L("tekrarlayan")],
                               rows: rows)
    }

    // MARK: Yardımcılar

    private func save() {
        try? context.save()
        reload()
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
