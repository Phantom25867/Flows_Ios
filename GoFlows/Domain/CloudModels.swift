import Foundation

// Firestore belgeleri ile yerel modeller arasındaki saf dönüşümler (Android `CloudModels.kt`).
// Firebase bağımlılığı yoktur; alan adları ve sınırlar Flows_Web deposundaki
// `docs/veri-modeli.md` ve `firestore.rules` ile birebir aynıdır. `updatedAt` (sunucu zaman
// damgası) burada değil, yazım sırasında `CloudSync` ekler.

/// Buluta yazılan ve buluttan okunan bir belge. [normalized], buluta gidip gelmiş halidir;
/// karşılaştırmalar bunun üzerinden yapılır ki yuvarlanan alanlar yazım döngüsü yaratmasın.
protocol CloudDocument: Equatable {
    var id: String { get }
    func toMap() -> [String: Any]
    static func from(id: String, _ d: [String: Any]) -> Self?
}

extension CloudDocument {
    var normalized: Self { Self.from(id: id, toMap()) ?? self }
    func sameInCloud(_ other: Self) -> Bool { normalized == other.normalized }
}

enum CloudModels {
    static let source = "ios"
    /// Uzak işlemi bekleyen ama henüz gelmemiş özel kategori için geçici ad; buluta yazılmaz.
    static let placeholderName = "…"
    static let maxMoney = 999_999_999_999.0

    static let paymentMethods: Set<String> = ["CREDIT_CARD", "DEBIT_CARD", "CASH"]
    static let recurringPeriods: Set<String> = ["DAILY", "WEEKLY", "MONTHLY"]
    static let accountTypes: Set<String> = ["CASH", "BANK", "CREDIT_CARD", "SAVINGS"]
    static let assetKinds: Set<String> = ["GOLD", "SILVER", "STOCK", "CRYPTO"]
    static let priceSources: Set<String> = ["ALTINKAYNAK", "GOLD_API", "YAHOO", "COINGECKO"]
    static let tradeSides: Set<String> = ["BUY", "SELL"]

    // MARK: Okuma yardımcıları (Firestore sayıları NSNumber olarak gelir)

    static func double(_ value: Any?) -> Double? {
        switch value {
        case let v as Double: return v.isFinite ? v : nil
        case let v as Int: return Double(v)
        case let v as Int64: return Double(v)
        case let v as NSNumber: return v.doubleValue.isFinite ? v.doubleValue : nil
        default: return nil
        }
    }

    static func int64(_ value: Any?) -> Int64? {
        switch value {
        case let v as Int64: return v
        case let v as Int: return Int64(v)
        // Int64(v) aralık dışı ondalıkta çöker (bozuk ya da elle yazılmış belge); Android `toLong()` gibi doyurulur.
        case let v as Double: return v.isFinite ? (Int64(exactly: v.rounded(.towardZero)) ?? (v > 0 ? .max : .min)) : nil
        case let v as NSNumber: return v.int64Value
        default: return nil
        }
    }

    static func int(_ value: Any?) -> Int? { int64(value).map { Int(clamping: $0) } }

    static func bool(_ value: Any?) -> Bool? { value as? Bool }

    static func string(_ value: Any?) -> String? { value as? String }

    static func nonEmpty(_ value: Any?) -> String? {
        guard let s = value as? String, !s.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        return s
    }

    static func currency(_ value: String, fallback: String = "TRY") -> String {
        let upper = value.uppercased()
        return upper.count == 3 && upper.allSatisfy({ $0.isASCII && $0.isLetter }) ? upper : fallback
    }

    static func isColorHex(_ value: String) -> Bool {
        value.range(of: "^#([0-9A-Fa-f]{6}|[0-9A-Fa-f]{8})$", options: .regularExpression) != nil
    }

    static func money(_ value: Double) -> Double { value.isFinite ? min(max(value, 0), maxMoney) : 0 }

    static func signedMoney(_ value: Double) -> Double { value.isFinite ? min(max(value, -maxMoney), maxMoney) : 0 }

    /// NSNull ve nil değerleri Firestore için NSNull yapar (Swift sözlüğünde nil saklanamaz).
    static func orNull(_ value: Any?) -> Any { value ?? NSNull() }
}

// MARK: İşlem

struct CloudTransaction: CloudDocument {
    var id: String
    var title: String
    var amount: Double
    var currencyCode: String
    var type: String
    var categoryId: String
    var subCategoryId: String?
    var accountId: String
    var timestamp: Int64
    var note: String
    var paymentMethod: String
    var isAiScanned: Bool
    var isRecurring: Bool
    var recurringPeriod: String?
    var recurringDayOfWeek: Int
    var recurringDayOfMonth: Int
    var recurringId: String?
    var transferToAccountId: String?
    var transferToAmount: Double?

    init(id: String, title: String, amount: Double, currencyCode: String, type: String, categoryId: String,
         subCategoryId: String?, accountId: String, timestamp: Int64, note: String, paymentMethod: String,
         isAiScanned: Bool, isRecurring: Bool, recurringPeriod: String?, recurringDayOfWeek: Int,
         recurringDayOfMonth: Int, recurringId: String?, transferToAccountId: String?, transferToAmount: Double?) {
        self.id = id
        self.title = title
        self.amount = amount
        self.currencyCode = currencyCode
        self.type = type
        self.categoryId = categoryId
        self.subCategoryId = subCategoryId
        self.accountId = accountId
        self.timestamp = timestamp
        self.note = note
        self.paymentMethod = paymentMethod
        self.isAiScanned = isAiScanned
        self.isRecurring = isRecurring
        self.recurringPeriod = recurringPeriod
        self.recurringDayOfWeek = recurringDayOfWeek
        self.recurringDayOfMonth = recurringDayOfMonth
        self.recurringId = recurringId
        self.transferToAccountId = transferToAccountId
        self.transferToAmount = transferToAmount
    }

    /// Yerel kayıttan (gösterim kopyası değil, özgün kayıt) bulut belgesi.
    init(item: TransactionItem) {
        let isTransfer = item.type == .TRANSFER
        self.init(
            id: item.id, title: item.title, amount: item.amount, currencyCode: item.currencyCode,
            type: item.type.rawValue, categoryId: item.categoryId, subCategoryId: item.subCategoryId,
            accountId: item.accountId, timestamp: item.timestampMillis, note: item.note,
            paymentMethod: item.paymentMethod.rawValue, isAiScanned: item.isAiScanned, isRecurring: item.isRecurring,
            recurringPeriod: item.isRecurring ? item.recurringFrequency.rawValue : nil,
            recurringDayOfWeek: item.recurringDayOfWeek, recurringDayOfMonth: item.recurringDayOfMonth,
            recurringId: item.recurringId,
            transferToAccountId: isTransfer ? item.transferToAccountId : nil,
            transferToAmount: isTransfer ? item.transferToAmount : nil
        )
    }

    /// Uygulamanın kayıt modeline çevirir; [receiptUri] bu cihazdaki fiş görselini korumak içindir.
    func item(receiptUri: String?) -> TransactionItem {
        let txType = TransactionType(rawValue: type) ?? .EXPENSE
        let category = TransactionCategory.fromId(categoryId).flatMap { $0.defaultType == txType ? $0 : nil }
            ?? .fallback(for: txType)
        return TransactionItem(
            id: id, title: title, amount: amount, type: txType, category: category,
            paymentMethod: PaymentMethod(rawValue: paymentMethod) ?? .CREDIT_CARD,
            timestampMillis: timestamp, isAiScanned: isAiScanned, isRecurring: isRecurring,
            recurringFrequency: RecurringFrequency(rawValue: recurringPeriod ?? "MONTHLY") ?? .MONTHLY,
            recurringDayOfWeek: recurringDayOfWeek, recurringDayOfMonth: recurringDayOfMonth,
            note: note, recurringId: recurringId, categoryId: categoryId, subCategoryId: subCategoryId,
            currencyCode: currencyCode, accountId: accountId, receiptUri: receiptUri,
            transferToAccountId: txType == .TRANSFER ? transferToAccountId : nil,
            transferToAmount: txType == .TRANSFER ? transferToAmount : nil
        )
    }

    func toMap() -> [String: Any] {
        let isTransfer = type == "TRANSFER"
        let period: String? = isRecurring ? (recurringPeriod.flatMap { CloudModels.recurringPeriods.contains($0) ? $0 : nil } ?? "MONTHLY") : nil
        let target: String? = isTransfer ? ((transferToAccountId?.isEmpty == false) ? transferToAccountId : AccountBalances.defaultAccountId) : nil
        let targetAmount: Double? = isTransfer ? CloudModels.money(transferToAmount ?? amount) : nil
        return [
            "id": id,
            "title": String(title.prefix(200)),
            "amount": CloudModels.money(amount),
            "currencyCode": CloudModels.currency(currencyCode),
            "type": type,
            "categoryId": categoryId,
            "subCategoryId": CloudModels.orNull(subCategoryId),
            "accountId": accountId.isEmpty ? AccountBalances.defaultAccountId : accountId,
            "timestamp": max(timestamp, 0),
            "note": String(note.prefix(2000)),
            "paymentMethod": CloudModels.paymentMethods.contains(paymentMethod) ? paymentMethod : "CREDIT_CARD",
            "isAiScanned": isAiScanned,
            "isRecurring": isRecurring,
            "recurringPeriod": CloudModels.orNull(period),
            "recurringDayOfWeek": min(max(recurringDayOfWeek, 1), 7),
            "recurringDayOfMonth": min(max(recurringDayOfMonth, 1), 31),
            "recurringId": CloudModels.orNull(recurringId),
            "transferToAccountId": CloudModels.orNull(target),
            "transferToAmount": CloudModels.orNull(targetAmount),
            "updatedBy": CloudModels.source
        ]
    }

    static func from(id: String, _ d: [String: Any]) -> CloudTransaction? {
        guard let type = CloudModels.string(d["type"]), ["EXPENSE", "INCOME", "TRANSFER"].contains(type),
              let amount = CloudModels.double(d["amount"]),
              let categoryId = CloudModels.nonEmpty(d["categoryId"]),
              let timestamp = CloudModels.int64(d["timestamp"]) else { return nil }
        let isRecurring = CloudModels.bool(d["isRecurring"]) ?? false
        let isTransfer = type == "TRANSFER"
        let period = CloudModels.string(d["recurringPeriod"]).flatMap { CloudModels.recurringPeriods.contains($0) ? $0 : nil }
        let payment = CloudModels.string(d["paymentMethod"]).flatMap { CloudModels.paymentMethods.contains($0) ? $0 : nil }
        return CloudTransaction(
            id: id,
            title: CloudModels.string(d["title"]) ?? "",
            amount: amount,
            currencyCode: (CloudModels.string(d["currencyCode"]) ?? "TRY").uppercased(),
            type: type,
            categoryId: categoryId,
            subCategoryId: CloudModels.string(d["subCategoryId"]),
            accountId: CloudModels.nonEmpty(d["accountId"]) ?? AccountBalances.defaultAccountId,
            timestamp: timestamp,
            note: CloudModels.string(d["note"]) ?? "",
            paymentMethod: payment ?? "CREDIT_CARD",
            isAiScanned: CloudModels.bool(d["isAiScanned"]) ?? false,
            isRecurring: isRecurring,
            recurringPeriod: isRecurring ? (period ?? "MONTHLY") : nil,
            recurringDayOfWeek: min(max(CloudModels.int(d["recurringDayOfWeek"]) ?? 1, 1), 7),
            recurringDayOfMonth: min(max(CloudModels.int(d["recurringDayOfMonth"]) ?? 1, 1), 31),
            recurringId: CloudModels.string(d["recurringId"]),
            transferToAccountId: isTransfer ? CloudModels.nonEmpty(d["transferToAccountId"]) : nil,
            transferToAmount: isTransfer ? CloudModels.double(d["transferToAmount"]) : nil
        )
    }
}

// MARK: Özel kategoriler

struct CloudCategory: CloudDocument {
    var id: String
    var type: String
    var name: String
    var iconName: String
    var colorHex: String
    var sortOrder: Int

    func toMap() -> [String: Any] {
        let trimmed = String(name.trimmingCharacters(in: .whitespaces).prefix(60))
        return [
            "id": id,
            "type": type,
            "name": trimmed.isEmpty ? "?" : trimmed,
            "iconName": iconName.isEmpty ? "category" : String(iconName.prefix(64)),
            "colorHex": CloudModels.isColorHex(colorHex) ? colorHex : "#FF10B981",
            "sortOrder": sortOrder,
            "updatedBy": CloudModels.source
        ]
    }

    static func from(id: String, _ d: [String: Any]) -> CloudCategory? {
        guard let type = CloudModels.string(d["type"]), ["EXPENSE", "INCOME", "TRANSFER"].contains(type),
              let name = CloudModels.nonEmpty(d["name"]) else { return nil }
        return CloudCategory(id: id, type: type, name: name,
                             iconName: CloudModels.string(d["iconName"]) ?? "category",
                             colorHex: CloudModels.string(d["colorHex"]) ?? "#FF10B981",
                             sortOrder: CloudModels.int(d["sortOrder"]) ?? 999)
    }
}

struct CloudSubCategory: CloudDocument {
    var id: String
    var parentCategoryId: String
    var name: String
    var iconName: String
    var sortOrder: Int

    func toMap() -> [String: Any] {
        let trimmed = String(name.trimmingCharacters(in: .whitespaces).prefix(60))
        return [
            "id": id,
            "parentCategoryId": parentCategoryId,
            "name": trimmed.isEmpty ? "?" : trimmed,
            "iconName": iconName.isEmpty ? "category" : String(iconName.prefix(64)),
            "sortOrder": sortOrder,
            "updatedBy": CloudModels.source
        ]
    }

    static func from(id: String, _ d: [String: Any]) -> CloudSubCategory? {
        guard let parent = CloudModels.nonEmpty(d["parentCategoryId"]), let name = CloudModels.nonEmpty(d["name"]) else { return nil }
        return CloudSubCategory(id: id, parentCategoryId: parent, name: name,
                                iconName: CloudModels.string(d["iconName"]) ?? "category",
                                sortOrder: CloudModels.int(d["sortOrder"]) ?? 999)
    }
}

// MARK: Hesaplar

struct CloudAccount: CloudDocument {
    var id: String
    var name: String
    var type: String
    var currencyCode: String
    var openingBalance: Double
    var colorHex: String
    var sortOrder: Int
    var isArchived: Bool
    var createdAt: Int64

    func toMap() -> [String: Any] {
        [
            "id": id,
            "name": String(name.prefix(60)),
            "type": CloudModels.accountTypes.contains(type) ? type : "BANK",
            "currencyCode": CloudModels.currency(currencyCode),
            "openingBalance": CloudModels.signedMoney(openingBalance),
            "colorHex": CloudModels.isColorHex(colorHex) ? colorHex : "#10B981",
            "sortOrder": sortOrder,
            // Varsayılan hesap arşivlenemez (kurallar da reddeder).
            "isArchived": isArchived && id != AccountBalances.defaultAccountId,
            "createdAt": max(createdAt, 0),
            "updatedBy": CloudModels.source
        ]
    }

    static func from(id: String, _ d: [String: Any]) -> CloudAccount? {
        guard let code = CloudModels.string(d["currencyCode"]), CloudModels.currency(code, fallback: "") == code else { return nil }
        return CloudAccount(
            id: id,
            name: CloudModels.string(d["name"]) ?? "",
            type: CloudModels.string(d["type"]).flatMap { CloudModels.accountTypes.contains($0) ? $0 : nil } ?? "BANK",
            currencyCode: code,
            openingBalance: CloudModels.double(d["openingBalance"]) ?? 0,
            colorHex: CloudModels.string(d["colorHex"]) ?? "#10B981",
            sortOrder: CloudModels.int(d["sortOrder"]) ?? 0,
            isArchived: CloudModels.bool(d["isArchived"]) ?? false,
            createdAt: CloudModels.int64(d["createdAt"]) ?? 0
        )
    }
}

// MARK: Yatırımlar

struct CloudAsset: CloudDocument {
    var id: String
    var kind: String
    var source: String
    var symbol: String
    var name: String
    var unit: String
    var currencyCode: String
    var sortOrder: Int
    var createdAt: Int64

    func toMap() -> [String: Any] {
        [
            "id": id,
            "kind": CloudModels.assetKinds.contains(kind) ? kind : "STOCK",
            "source": CloudModels.priceSources.contains(source) ? source : "YAHOO",
            "symbol": String(symbol.prefix(64)),
            "name": String(name.prefix(200)),
            "unit": unit.isEmpty ? "PIECE" : String(unit.prefix(16)),
            "currencyCode": CloudModels.currency(currencyCode),
            "sortOrder": sortOrder,
            "createdAt": max(createdAt, 0),
            "updatedBy": CloudModels.source
        ]
    }

    static func from(id: String, _ d: [String: Any]) -> CloudAsset? {
        guard let kind = CloudModels.string(d["kind"]), CloudModels.assetKinds.contains(kind),
              let source = CloudModels.string(d["source"]), CloudModels.priceSources.contains(source),
              let symbol = CloudModels.nonEmpty(d["symbol"]),
              let code = CloudModels.string(d["currencyCode"]), CloudModels.currency(code, fallback: "") == code else { return nil }
        return CloudAsset(id: id, kind: kind, source: source, symbol: symbol,
                          name: CloudModels.string(d["name"]) ?? "",
                          unit: CloudModels.nonEmpty(d["unit"]) ?? "PIECE",
                          currencyCode: code,
                          sortOrder: CloudModels.int(d["sortOrder"]) ?? 0,
                          createdAt: CloudModels.int64(d["createdAt"]) ?? 0)
    }
}

struct CloudTrade: CloudDocument {
    var id: String
    var assetId: String
    var side: String
    var quantity: Double
    var unitPrice: Double
    var timestamp: Int64
    var accountId: String?
    var cashAmount: Double?
    var note: String

    func toMap() -> [String: Any] {
        [
            "id": id,
            "assetId": assetId,
            "side": CloudModels.tradeSides.contains(side) ? side : "BUY",
            "quantity": CloudModels.money(quantity),
            "unitPrice": CloudModels.money(unitPrice),
            "timestamp": max(timestamp, 0),
            "accountId": CloudModels.orNull((accountId?.isEmpty ?? true) ? nil : accountId),
            "cashAmount": CloudModels.orNull(cashAmount.map(CloudModels.money)),
            "note": String(note.prefix(2000)),
            "updatedBy": CloudModels.source
        ]
    }

    static func from(id: String, _ d: [String: Any]) -> CloudTrade? {
        guard let assetId = CloudModels.nonEmpty(d["assetId"]),
              let side = CloudModels.string(d["side"]), CloudModels.tradeSides.contains(side),
              let quantity = CloudModels.double(d["quantity"]), quantity > 0,
              let unitPrice = CloudModels.double(d["unitPrice"]),
              let timestamp = CloudModels.int64(d["timestamp"]) else { return nil }
        return CloudTrade(id: id, assetId: assetId, side: side, quantity: quantity, unitPrice: unitPrice,
                          timestamp: timestamp, accountId: CloudModels.nonEmpty(d["accountId"]),
                          cashAmount: CloudModels.double(d["cashAmount"]), note: CloudModels.string(d["note"]) ?? "")
    }
}

// MARK: Birikim katkısı

struct CloudContribution: CloudDocument {
    var id: String
    var amount: Double
    var timestamp: Int64
    /// İsteğe bağlı `fromBudget`; alan yoksa (eski veri, eski sürüm) true sayılır.
    var fromBudget: Bool = true

    func toMap() -> [String: Any] {
        ["id": id, "amount": CloudModels.money(amount), "timestamp": max(timestamp, 0), "fromBudget": fromBudget,
         "updatedBy": CloudModels.source]
    }

    static func from(id: String, _ d: [String: Any]) -> CloudContribution? {
        guard let amount = CloudModels.double(d["amount"]), amount >= 0,
              let ts = CloudModels.int64(d["timestamp"]) else { return nil }
        return CloudContribution(id: id, amount: amount, timestamp: ts, fromBudget: CloudModels.bool(d["fromBudget"]) ?? true)
    }
}

// MARK: Bütçe ve ortak ayarlar (tek belge)

/// `budget/current`: limitler kategori kimliğiyle (`exp_dining`), tutarlar ana para biriminde.
struct CloudBudget: Equatable {
    var categoryLimits: [String: Double]
    var savingsTarget: Double
    var savingsCurrent: Double
    /// Dönemin tamamı için toplam harcama sınırı; 0 ise yok. Telefon ve web'de konur.
    var monthlyLimit: Double = 0

    /// Telefonda düzenlenebilen limitler ve telefonda limit konamayan (web'deki özel ya da bilinmeyen) kategorilerin
    /// limitleri. İkinciler gösterilmez ama saklanıp geri yazılır; yoksa her yerel değişiklik onları buluttan silerdi
    /// (Android `foreignLimits`).
    var splitLimits: (editable: [TransactionCategory: Double], foreign: [String: Double]) {
        var editable: [TransactionCategory: Double] = [:]
        var foreign: [String: Double] = [:]
        for (id, amount) in categoryLimits {
            if let category = TransactionCategory.fromId(id), category.canHaveLimit {
                if amount > 0 { editable[category] = amount }
            } else {
                foreign[id] = amount
            }
        }
        return (editable, foreign)
    }

    var isEmpty: Bool { categoryLimits.isEmpty && savingsTarget == 0 && savingsCurrent == 0 && monthlyLimit == 0 }

    func toMap() -> [String: Any] {
        var map: [String: Any] = [
            "categoryLimits": categoryLimits.filter { $0.value.isFinite && $0.value > 0 }.mapValues(CloudModels.money),
            "savingsTarget": CloudModels.money(savingsTarget),
            "savingsCurrent": CloudModels.money(savingsCurrent),
            "updatedBy": CloudModels.source
        ]
        // Yalnızca konduysa yazılır; yazılmazsa başka cihazda konan sınır silinmiş olurdu.
        if monthlyLimit.isFinite && monthlyLimit > 0 { map["monthlyLimit"] = CloudModels.money(monthlyLimit) }
        return map
    }

    private var writtenLimits: [String: Double] {
        categoryLimits.filter { $0.value.isFinite && $0.value > 0 }.mapValues(CloudModels.money)
    }

    private var writtenMonthlyLimit: Double? {
        monthlyLimit.isFinite && monthlyLimit > 0 ? CloudModels.money(monthlyLimit) : nil
    }

    /// [previous] (bilinen bulut değeri) → bu değer arasında değişen alanlar, Firestore `updateData` için
    /// alan yolu → değer biçiminde (Android `budgetPatch`). Limitler tek tek yazılır
    /// (`categoryLimits.exp_dining`); kaldırılan limit ve sıfırlanan aylık sınır `CloudFieldDelete`
    /// olur. Böylece çevrimdışı yapılan bir değişiklik başka cihazda değişen alanları ezmez.
    /// Değişiklik yoksa boş sözlük; güvenle yazılamayan bir anahtar varsa nil (tam belge yazılmalı).
    func patch(from previous: CloudBudget) -> [String: Any]? {
        let before = previous.writtenLimits
        let after = writtenLimits
        var patch: [String: Any] = [:]
        for key in Set(before.keys).union(after.keys).sorted() where after[key] != before[key] {
            guard CloudModels.isFieldKey(key) else { return nil }
            if let value = after[key] { patch["categoryLimits.\(key)"] = value } else { patch["categoryLimits.\(key)"] = CloudFieldDelete.marker }
        }
        if CloudModels.money(savingsTarget) != CloudModels.money(previous.savingsTarget) {
            patch["savingsTarget"] = CloudModels.money(savingsTarget)
        }
        if CloudModels.money(savingsCurrent) != CloudModels.money(previous.savingsCurrent) {
            patch["savingsCurrent"] = CloudModels.money(savingsCurrent)
        }
        if writtenMonthlyLimit != previous.writtenMonthlyLimit {
            if let value = writtenMonthlyLimit { patch["monthlyLimit"] = value } else { patch["monthlyLimit"] = CloudFieldDelete.marker }
        }
        if !patch.isEmpty { patch["updatedBy"] = CloudModels.source }
        return patch
    }

    /// Üç yönlü birleştirme: yalnızca yerelde ([local]) değişen alanlar (limit başına) korunur,
    /// gerisi buluttan ([remote]) alınır (Android `mergeBudget`).
    static func merged(previous: CloudBudget, remote: CloudBudget, local: CloudBudget) -> CloudBudget {
        func pick<V: Equatable>(_ p: V, _ r: V, _ l: V) -> V { l != p ? l : r }
        var limits: [String: Double] = [:]
        let keys = Set(previous.categoryLimits.keys).union(remote.categoryLimits.keys).union(local.categoryLimits.keys)
        for key in keys {
            if let value = pick(previous.categoryLimits[key], remote.categoryLimits[key], local.categoryLimits[key]) {
                limits[key] = value
            }
        }
        return CloudBudget(categoryLimits: limits,
                           savingsTarget: pick(previous.savingsTarget, remote.savingsTarget, local.savingsTarget),
                           savingsCurrent: pick(previous.savingsCurrent, remote.savingsCurrent, local.savingsCurrent),
                           monthlyLimit: pick(previous.monthlyLimit, remote.monthlyLimit, local.monthlyLimit))
    }

    static func from(_ d: [String: Any]) -> CloudBudget {
        var limits: [String: Double] = [:]
        for (key, value) in (d["categoryLimits"] as? [String: Any]) ?? [:] {
            if let amount = CloudModels.double(value), amount > 0 { limits[key] = amount }
        }
        return CloudBudget(categoryLimits: limits,
                           savingsTarget: CloudModels.double(d["savingsTarget"]).map { max($0, 0) } ?? 0,
                           savingsCurrent: CloudModels.double(d["savingsCurrent"]).map { max($0, 0) } ?? 0,
                           monthlyLimit: CloudModels.double(d["monthlyLimit"]).map { max($0, 0) } ?? 0)
    }
}

/// `settings/preferences`: cihazlar arasında ortak ayarlar. [country] ülkenin dil etiketidir (`tr-TR`).
struct CloudSettings: Equatable {
    var mainCurrency: String
    var country: String
    var budgetStartDay: Int
    var storyHorizonDays: Int
    var budgetAlertsEnabled: Bool
    var paymentRemindersEnabled: Bool
    /// Fişten fiyatları isimsiz ortak listeye paylaşma onayı (yoksa false).
    var sharePrices: Bool = false
    /// Ürün aramasında ve paylaşılan fiyatlarda kullanılan şehir (görünen ad, en çok 40); boşsa nil.
    var city: String? = nil

    func toMap() -> [String: Any] {
        var map: [String: Any] = [
            "mainCurrency": CloudModels.currency(mainCurrency),
            "country": String(country.prefix(8)),
            "budgetStartDay": min(max(budgetStartDay, 1), 28),
            "storyHorizonDays": min(max(storyHorizonDays, 3), 30),
            "budgetAlertsEnabled": budgetAlertsEnabled,
            "paymentRemindersEnabled": paymentRemindersEnabled,
            "sharePrices": sharePrices,
            "updatedBy": CloudModels.source
        ]
        // Boş şehir null yazılır (kurallar: string ≤ 40 ya da null).
        if let city = Self.cleanCity(city) {
            map["city"] = city
        } else {
            map["city"] = NSNull()
        }
        return map
    }

    /// [previous] → bu değer arasında değişen ayarlar (merge ile yazılır; Android `settingsPatch`).
    /// Değişiklik yoksa boş sözlük. Bir cihazın ayar değişikliği başka cihazda değişen ayarları ezmez.
    func patch(from previous: CloudSettings) -> [String: Any] {
        let full = toMap()
        var patch: [String: Any] = [:]
        if CloudModels.currency(mainCurrency) != CloudModels.currency(previous.mainCurrency) { patch["mainCurrency"] = full["mainCurrency"] }
        if String(country.prefix(8)) != String(previous.country.prefix(8)) { patch["country"] = full["country"] }
        if budgetStartDay != previous.budgetStartDay { patch["budgetStartDay"] = full["budgetStartDay"] }
        if storyHorizonDays != previous.storyHorizonDays { patch["storyHorizonDays"] = full["storyHorizonDays"] }
        if budgetAlertsEnabled != previous.budgetAlertsEnabled { patch["budgetAlertsEnabled"] = budgetAlertsEnabled }
        if paymentRemindersEnabled != previous.paymentRemindersEnabled { patch["paymentRemindersEnabled"] = paymentRemindersEnabled }
        if sharePrices != previous.sharePrices { patch["sharePrices"] = sharePrices }
        if Self.cleanCity(city) != Self.cleanCity(previous.city) { patch["city"] = full["city"] }
        if !patch.isEmpty { patch["updatedBy"] = CloudModels.source }
        return patch
    }

    /// Üç yönlü ayar birleştirmesi: yalnızca yerelde değişen ayarlar korunur (Android `mergeSettings`).
    static func merged(previous: CloudSettings, remote: CloudSettings, local: CloudSettings) -> CloudSettings {
        func pick<V: Equatable>(_ p: V, _ r: V, _ l: V) -> V { l != p ? l : r }
        return CloudSettings(
            mainCurrency: pick(previous.mainCurrency, remote.mainCurrency, local.mainCurrency),
            country: pick(previous.country, remote.country, local.country),
            budgetStartDay: pick(previous.budgetStartDay, remote.budgetStartDay, local.budgetStartDay),
            storyHorizonDays: pick(previous.storyHorizonDays, remote.storyHorizonDays, local.storyHorizonDays),
            budgetAlertsEnabled: pick(previous.budgetAlertsEnabled, remote.budgetAlertsEnabled, local.budgetAlertsEnabled),
            paymentRemindersEnabled: pick(previous.paymentRemindersEnabled, remote.paymentRemindersEnabled, local.paymentRemindersEnabled),
            sharePrices: pick(previous.sharePrices, remote.sharePrices, local.sharePrices),
            city: pick(previous.city, remote.city, local.city)
        )
    }

    /// Şehir metni: kırpılmış, en çok 40 karakter; boşsa nil.
    static func cleanCity(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return String(trimmed.prefix(40)).trimmingCharacters(in: .whitespaces)
    }

    /// Eksik alanlar [fallback] değerlerinden alınır (web ayarları kısmen yazabilir).
    static func from(_ d: [String: Any], fallback: CloudSettings) -> CloudSettings {
        let currency = CloudModels.string(d["mainCurrency"]).flatMap { CloudModels.currency($0, fallback: "") == $0 ? $0 : nil }
        return CloudSettings(
            mainCurrency: currency ?? fallback.mainCurrency,
            country: CloudModels.nonEmpty(d["country"]) ?? fallback.country,
            budgetStartDay: CloudModels.int(d["budgetStartDay"]).map { min(max($0, 1), 28) } ?? fallback.budgetStartDay,
            storyHorizonDays: CloudModels.int(d["storyHorizonDays"]).map { min(max($0, 3), 30) } ?? fallback.storyHorizonDays,
            budgetAlertsEnabled: CloudModels.bool(d["budgetAlertsEnabled"]) ?? fallback.budgetAlertsEnabled,
            paymentRemindersEnabled: CloudModels.bool(d["paymentRemindersEnabled"]) ?? fallback.paymentRemindersEnabled,
            sharePrices: CloudModels.bool(d["sharePrices"]) ?? fallback.sharePrices,
            // Alan hiç yoksa (eski istemci) yerel değer kalır; null ise şehir boştur.
            city: d.keys.contains("city") ? cleanCity(d["city"] as? String) : fallback.city
        )
    }
}

/// Yamada alanın silineceğini belirtir; `CloudSync` bunu `FieldValue.delete()` yapar.
enum CloudFieldDelete { case marker }

extension CloudModels {
    /// Belge alan yolunda güvenle kullanılabilen anahtar (yerleşik kimlik ya da UUID).
    static func isFieldKey(_ key: String) -> Bool {
        !key.isEmpty && key.count <= 128 && key.range(of: "^[A-Za-z0-9_-]+$", options: .regularExpression) != nil
    }

    // MARK: Silinen otomatik tekrar kayıtları (`autoRecordDismissals/{id}`)

    /// Bütün cihazlarda silinen otomatik kayıt kimliği (`auto_<plan>_<yyyyMMdd>`); kurallarla aynı sınır.
    static func isDismissalId(_ id: String) -> Bool {
        id.hasPrefix(RecurringAutoRecord.idPrefix) && id.count <= 300 && !id.contains("/")
    }

    static func dismissalMap(_ id: String) -> [String: Any] { ["id": id, "updatedBy": source] }

    /// Saklama süresi dolmuş kimlikler: sondaki gün damgası [keepDays] günden eskiyse (Android `staleDismissals`).
    static func staleDismissals(_ ids: [String], todayStamp: Int, keepDays: Int = 70) -> [String] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let today = DateComponents(year: todayStamp / 10000, month: (todayStamp / 100) % 100, day: todayStamp % 100)
        guard let date = calendar.date(from: today), let limitDate = calendar.date(byAdding: .day, value: -keepDays, to: date) else { return [] }
        let c = calendar.dateComponents([.year, .month, .day], from: limitDate)
        let limit = (c.year ?? 0) * 10000 + (c.month ?? 0) * 100 + (c.day ?? 0)
        return ids.filter { id in
            guard let stamp = id.split(separator: "_").last.flatMap({ Int($0) }) else { return false }
            return stamp < limit
        }
    }
}
