import Foundation

/// Android ile aynı biçimde JSON yedek (`goflows_yedek.json`). İç alanlar Android'deki gibi
/// JSON metni olarak saklanır ("transactions_json": "[...]"), böylece iki platform birbirinin
/// yedeğini geri yükleyebilir. Saf Swift; Linux'ta da test edilir.
struct BackupAccount: Equatable {
    var id: String
    var name: String
    var type: AccountType
    var currencyCode: String
    var openingBalance: Double
    var colorHex: String
    var sortOrder: Int
    var isArchived: Bool
    var createdAt: Int64
}

struct BackupAsset: Equatable {
    var id: String
    var kind: String
    var source: String
    var symbol: String
    var name: String
    var unit: String
    var currencyCode: String
    var sortOrder: Int
    var createdAt: Int64
}

struct BackupTrade: Equatable {
    var id: String
    var assetId: String
    var side: String
    var quantity: Double
    var unitPrice: Double
    var timestamp: Int64
    var accountId: String?
    var cashAmount: Double?
    var note: String
}

struct BackupSubCategory: Equatable {
    var id: String
    var name: String
    var icon: String
    var sortOrder: Int
}

/// Özel kategori (ya da özel alt kategorisi olan yerleşik kategori).
struct BackupCategory: Equatable {
    var id: String
    var type: TransactionType
    var name: String
    var icon: String
    var color: String
    var isCustom: Bool
    var sortOrder: Int
    var subs: [BackupSubCategory]
}

struct BackupPayload: Equatable {
    /// Yedekte bulunmayan bölümler nil'dir; geri yüklemede mevcut veriye dokunulmaz.
    var transactions: [TransactionItem]?
    var categoryLimits: [TransactionCategory: Double]?
    var savingsContributions: [SavingsContribution]?
    var savingsTarget: Double?
    var savingsCurrent: Double?
    var monthlyLimit: Double?
    var mainCurrency: AppCurrency?
    var accounts: [BackupAccount]?
    var assets: [BackupAsset]?
    var trades: [BackupTrade]?
    var customCategories: [BackupCategory]?
}

enum BackupCodec {
    // MARK: Yazma

    static func encode(_ payload: BackupPayload) -> String {
        var root: [String: Any] = [:]
        if let items = payload.transactions { root["transactions_json"] = json(items.map(transactionObject)) }
        if let limits = payload.categoryLimits {
            // Android anahtarı enum adıdır ("DINING").
            var dict: [String: Any] = [:]
            for (category, amount) in limits where category.canHaveLimit && amount.isFinite && amount > 0 {
                dict[category.rawValue] = amount
            }
            root["category_limits_json"] = json(dict)
        }
        if let contributions = payload.savingsContributions {
            root["savings_contributions_json"] = json(contributions.map {
                ["id": $0.id, "amount": $0.amount, "timestampMillis": $0.timestampMillis, "fromBudget": $0.fromBudget] as [String: Any]
            })
        }
        if let value = payload.savingsTarget { root["savings_target"] = value }
        if let value = payload.savingsCurrent { root["savings_current"] = value }
        // 0 de yazılır: alan yoksa geri yüklemede mevcut limit kalır ve silinmiş limit geri gelirdi.
        if let value = payload.monthlyLimit { root["monthly_limit"] = value.isFinite ? max(value, 0) : 0 }
        if let currency = payload.mainCurrency { root["main_currency"] = currency.code }
        if let accounts = payload.accounts {
            root["accounts_json"] = json(accounts.map {
                ["id": $0.id, "name": $0.name, "type": $0.type.rawValue, "currencyCode": $0.currencyCode,
                 "openingBalance": $0.openingBalance, "colorHex": $0.colorHex, "sortOrder": $0.sortOrder,
                 "isArchived": $0.isArchived, "createdAt": $0.createdAt] as [String: Any]
            })
        }
        if let assets = payload.assets {
            let assetObjects: [[String: Any]] = assets.map {
                ["id": $0.id, "kind": $0.kind, "source": $0.source, "symbol": $0.symbol, "name": $0.name,
                 "unit": $0.unit, "currencyCode": $0.currencyCode, "sortOrder": $0.sortOrder, "createdAt": $0.createdAt]
            }
            let tradeObjects: [[String: Any]] = (payload.trades ?? []).map { trade in
                var obj: [String: Any] = ["id": trade.id, "assetId": trade.assetId, "side": trade.side, "quantity": trade.quantity,
                                          "unitPrice": trade.unitPrice, "timestamp": trade.timestamp, "note": trade.note]
                if let accountId = trade.accountId { obj["accountId"] = accountId }
                if let cash = trade.cashAmount { obj["cashAmount"] = cash }
                return obj
            }
            root["investments_json"] = json(["assets": assetObjects, "trades": tradeObjects])
        }
        if let categories = payload.customCategories {
            root["custom_categories_json"] = json(categories.map { category in
                ["id": category.id, "type": category.type.rawValue, "name": category.name, "icon": category.icon,
                 "color": category.color, "custom": category.isCustom, "sort": category.sortOrder,
                 "subs": category.subs.map { ["id": $0.id, "name": $0.name, "icon": $0.icon, "sort": $0.sortOrder] as [String: Any] }
                ] as [String: Any]
            })
        }
        return json(root, pretty: true)
    }

    private static func transactionObject(_ item: TransactionItem) -> [String: Any] {
        var obj: [String: Any] = [
            "id": item.id, "title": item.title, "amount": item.originalAmount ?? item.amount, "type": item.type.rawValue,
            "category": item.category.rawValue, "categoryId": item.categoryId,
            "subCategoryId": item.subCategoryId ?? NSNull(), "currencyCode": item.currencyCode,
            "accountId": item.accountId, "receiptUri": item.receiptUri ?? NSNull(),
            "paymentMethod": item.paymentMethod.rawValue, "timestampMillis": item.timestampMillis,
            "isAiScanned": item.isAiScanned, "isRecurring": item.isRecurring,
            "recurringFrequency": item.recurringFrequency.rawValue, "recurringDayOfWeek": item.recurringDayOfWeek,
            "recurringDayOfMonth": item.recurringDayOfMonth, "note": item.note,
            "recurringId": item.recurringId ?? NSNull(),
        ]
        if item.type == .TRANSFER {
            obj["transferToAccountId"] = item.transferToAccountId ?? NSNull()
            obj["transferToAmount"] = item.transferToAmount ?? NSNull()
        }
        return obj
    }

    private static func json(_ object: Any, pretty: Bool = false) -> String {
        var options: JSONSerialization.WritingOptions = [.sortedKeys]
        if pretty { options.insert(.prettyPrinted) }
        guard let data = try? JSONSerialization.data(withJSONObject: object, options: options) else { return "" }
        return String(data: data, encoding: .utf8) ?? ""
    }

    // MARK: Okuma

    /// Yedek dosyasını çözer; geçerli bir JSON nesnesi değilse nil döner.
    static func decode(_ raw: String) -> BackupPayload? {
        guard let root = parse(raw) as? [String: Any] else { return nil }
        // Hiçbir tanıdık alanı olmayan dosya yedek sayılmaz.
        let known = ["transactions_json", "category_limits_json", "savings_contributions_json", "savings_target",
                     "savings_current", "main_currency", "accounts_json", "investments_json", "custom_categories_json"]
        guard known.contains(where: { root[$0] != nil }), isWellFormed(root) else { return nil }

        var payload = BackupPayload()
        if let text = nonBlank(root["transactions_json"]) { payload.transactions = decodeTransactions(text) }
        if let text = nonBlank(root["category_limits_json"]) { payload.categoryLimits = decodeLimits(text) }
        if let text = nonBlank(root["savings_contributions_json"]) { payload.savingsContributions = decodeContributions(text) }
        payload.savingsTarget = money(root["savings_target"])
        payload.savingsCurrent = money(root["savings_current"])
        payload.monthlyLimit = money(root["monthly_limit"])
        payload.mainCurrency = AppCurrency.fromCode(root["main_currency"] as? String)
        if let text = nonBlank(root["accounts_json"]) { payload.accounts = decodeAccounts(text) }
        if let text = nonBlank(root["investments_json"]), let (assets, trades) = decodeInvestments(text) {
            payload.assets = assets
            payload.trades = trades
        }
        if let text = nonBlank(root["custom_categories_json"]) { payload.customCategories = decodeCategories(text) }
        return payload
    }

    /// Geri yüklemeden önce yapı denetimi (Android `BackupValidation`): bozuk bir bölüm ya da hiç okunabilir işlemi
    /// olmayan dolu bir liste varsa yedek reddedilir, mevcut veriye dokunulmaz.
    private static func isWellFormed(_ root: [String: Any]) -> Bool {
        let sections: [(key: String, isArray: Bool)] = [
            ("transactions_json", true), ("category_limits_json", false), ("savings_contributions_json", true),
            ("accounts_json", true), ("investments_json", false), ("custom_categories_json", true),
        ]
        for section in sections {
            guard let value = root[section.key] else { continue }
            guard let text = value as? String else { return false }
            // Boş bölüm "bu yedekte yok" demektir.
            if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { continue }
            guard let nested = parse(text) else { return false }
            if section.isArray {
                guard let array = nested as? [Any] else { return false }
                if section.key == "transactions_json", !array.isEmpty, !array.contains(where: isReadableTransaction) { return false }
            } else if !(nested is [String: Any]) {
                return false
            }
        }
        for key in ["savings_target", "savings_current"] {
            if let value = root[key], double(value) == nil { return false }
        }
        return true
    }

    /// Uygulamanın okuyabileceği bir işlem kaydı mı (tür ve pozitif tutar)?
    private static func isReadableTransaction(_ element: Any) -> Bool {
        guard let obj = element as? [String: Any], TransactionType(rawValue: obj["type"] as? String ?? "") != nil,
              let amount = double(obj["amount"]) else { return false }
        return amount > 0
    }

    private static func parse(_ text: String) -> Any? {
        guard let data = text.data(using: .utf8) else { return nil }
        return try? JSONSerialization.jsonObject(with: data)
    }

    private static func nonBlank(_ value: Any?) -> String? {
        guard let text = value as? String, !text.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        return text
    }

    private static func string(_ value: Any?) -> String? {
        guard let text = value as? String, !text.isEmpty, text != "null" else { return nil }
        return text
    }

    private static func double(_ value: Any?) -> Double? {
        if let number = value as? NSNumber { return number.doubleValue.isFinite ? number.doubleValue : nil }
        if let text = value as? String, let number = Double(text), number.isFinite { return number }
        return nil
    }

    private static func int64(_ value: Any?) -> Int64? {
        if let number = value as? NSNumber { return number.int64Value }
        if let text = value as? String { return Int64(text) }
        return nil
    }

    private static func bool(_ value: Any?) -> Bool {
        if let flag = value as? Bool { return flag }
        if let number = value as? NSNumber { return number.boolValue }
        return false
    }

    private static func money(_ value: Any?) -> Double? {
        guard let number = double(value), number >= 0 else { return nil }
        return number
    }

    /// Android `decodeTransactions` ile aynı kurallar: bozuk kayıtlar atlanır, yinelenen kimlikler tekilleşir.
    static func decodeTransactions(_ text: String) -> [TransactionItem] {
        guard let array = parse(text) as? [Any] else { return [] }
        var seen = Set<String>()
        var result: [TransactionItem] = []
        for element in array {
            guard let obj = element as? [String: Any],
                  let type = TransactionType(rawValue: obj["type"] as? String ?? ""),
                  let rawAmount = double(obj["amount"]), rawAmount > 0 else { continue }
            let amount = Money.round(rawAmount)
            let id = string(obj["id"]) ?? UUID().uuidString
            guard seen.insert(id).inserted else { continue }
            let category = TransactionCategory.fromLegacyName(obj["category"] as? String ?? "")
                .flatMap { $0.defaultType == type ? $0 : nil } ?? .fallback(for: type)
            let storedCategoryId = obj["categoryId"] as? String ?? ""
            // Özel kategori kimliği (custom_...) kaybolmasın.
            let categoryId = storedCategoryId.hasPrefix("custom_") ? storedCategoryId
                : (TransactionCategory.fromId(storedCategoryId)?.id ?? category.id)
            let isRecurring = bool(obj["isRecurring"])
            let isTransfer = type == .TRANSFER
            let title = (obj["title"] as? String ?? "").trimmingCharacters(in: .whitespaces)
            result.append(TransactionItem(
                id: id,
                title: title.isEmpty ? category.label : title,
                amount: amount,
                type: type,
                category: category,
                paymentMethod: PaymentMethod(rawValue: obj["paymentMethod"] as? String ?? "") ?? .CREDIT_CARD,
                timestampMillis: int64(obj["timestampMillis"]) ?? .nowMillis,
                isAiScanned: bool(obj["isAiScanned"]),
                isRecurring: isRecurring,
                recurringFrequency: RecurringFrequency(rawValue: obj["recurringFrequency"] as? String ?? "") ?? .MONTHLY,
                recurringDayOfWeek: min(max(Int(int64(obj["recurringDayOfWeek"]) ?? 1), 1), 7),
                recurringDayOfMonth: min(max(Int(int64(obj["recurringDayOfMonth"]) ?? 1), 1), 31),
                note: obj["note"] as? String ?? "",
                recurringId: isRecurring ? (string(obj["recurringId"]) ?? id) : nil,
                categoryId: categoryId,
                subCategoryId: string(obj["subCategoryId"]),
                currencyCode: obj["currencyCode"] as? String ?? "TRY",
                accountId: obj["accountId"] as? String ?? AccountBalances.defaultAccountId,
                receiptUri: string(obj["receiptUri"]),
                transferToAccountId: isTransfer ? string(obj["transferToAccountId"]) : nil,
                transferToAmount: isTransfer ? double(obj["transferToAmount"]).flatMap { $0 > 0 ? $0 : nil } : nil
            ))
        }
        return result
    }

    static func decodeLimits(_ text: String) -> [TransactionCategory: Double] {
        guard let dict = parse(text) as? [String: Any] else { return [:] }
        var result: [TransactionCategory: Double] = [:]
        for (key, value) in dict {
            guard let category = TransactionCategory.fromLegacyName(key), category.canHaveLimit,
                  let amount = double(value), amount > 0 else { continue }
            result[category] = max(result[category] ?? 0, amount)
        }
        return result
    }

    static func decodeContributions(_ text: String) -> [SavingsContribution] {
        guard let array = parse(text) as? [Any] else { return [] }
        var seen = Set<String>()
        return array.compactMap { element in
            guard let obj = element as? [String: Any], let amount = double(obj["amount"]), amount > 0 else { return nil }
            let id = string(obj["id"]) ?? UUID().uuidString
            guard seen.insert(id).inserted else { return nil }
            // Android `optBoolean("fromBudget", true)`: alanı olmayan eski yedekler bütçeden düşülmüş sayılır.
            return SavingsContribution(id: id, amount: Money.round(amount), timestampMillis: int64(obj["timestampMillis"]) ?? .nowMillis,
                                       fromBudget: (obj["fromBudget"] as? Bool) ?? true)
        }
    }

    static func decodeAccounts(_ text: String) -> [BackupAccount] {
        guard let array = parse(text) as? [Any] else { return [] }
        var seen = Set<String>()
        return array.enumerated().compactMap { index, element in
            guard let obj = element as? [String: Any], let id = string(obj["id"]),
                  let currency = AppCurrency.fromCode(obj["currencyCode"] as? String),
                  seen.insert(id).inserted else { return nil }
            let type = AccountType.fromStorage(obj["type"] as? String)
            let color = obj["colorHex"] as? String ?? ""
            return BackupAccount(id: id, name: obj["name"] as? String ?? "", type: type, currencyCode: currency.code,
                                 openingBalance: double(obj["openingBalance"]) ?? 0, colorHex: color.isEmpty ? type.colorHex : color,
                                 sortOrder: Int(int64(obj["sortOrder"]) ?? Int64(index)), isArchived: bool(obj["isArchived"]),
                                 createdAt: int64(obj["createdAt"]) ?? .nowMillis)
        }
    }

    static func decodeInvestments(_ text: String) -> ([BackupAsset], [BackupTrade])? {
        guard let root = parse(text) as? [String: Any] else { return nil }
        let assets: [BackupAsset] = (root["assets"] as? [Any] ?? []).compactMap { element in
            guard let obj = element as? [String: Any], let id = string(obj["id"]), let kind = obj["kind"] as? String,
                  let source = obj["source"] as? String, let symbol = obj["symbol"] as? String,
                  let currency = obj["currencyCode"] as? String else { return nil }
            return BackupAsset(id: id, kind: kind, source: source, symbol: symbol, name: obj["name"] as? String ?? "",
                               unit: obj["unit"] as? String ?? AssetUnit.PIECE.rawValue, currencyCode: currency,
                               sortOrder: Int(int64(obj["sortOrder"]) ?? 0), createdAt: int64(obj["createdAt"]) ?? 0)
        }
        let trades: [BackupTrade] = (root["trades"] as? [Any] ?? []).compactMap { element in
            guard let obj = element as? [String: Any], let id = string(obj["id"]), let assetId = obj["assetId"] as? String,
                  let side = obj["side"] as? String, let quantity = double(obj["quantity"]),
                  let unitPrice = double(obj["unitPrice"]) else { return nil }
            return BackupTrade(id: id, assetId: assetId, side: side, quantity: quantity, unitPrice: unitPrice,
                               timestamp: int64(obj["timestamp"]) ?? 0, accountId: string(obj["accountId"]),
                               cashAmount: double(obj["cashAmount"]), note: obj["note"] as? String ?? "")
        }
        return (assets, trades)
    }

    static func decodeCategories(_ text: String) -> [BackupCategory] {
        guard let array = parse(text) as? [Any] else { return [] }
        return array.compactMap { element in
            guard let obj = element as? [String: Any], let id = string(obj["id"]),
                  let type = TransactionType(rawValue: obj["type"] as? String ?? "") else { return nil }
            let subs: [BackupSubCategory] = (obj["subs"] as? [Any] ?? []).compactMap { sub in
                guard let subObj = sub as? [String: Any], let subId = string(subObj["id"]) else { return nil }
                return BackupSubCategory(id: subId, name: subObj["name"] as? String ?? "", icon: subObj["icon"] as? String ?? "category",
                                         sortOrder: Int(int64(subObj["sort"]) ?? 0))
            }
            return BackupCategory(id: id, type: type, name: obj["name"] as? String ?? "", icon: obj["icon"] as? String ?? "category",
                                  color: obj["color"] as? String ?? "#5FA8A0", isCustom: bool(obj["custom"]),
                                  sortOrder: Int(int64(obj["sort"]) ?? 0), subs: subs)
        }
    }

    // MARK: CSV

    /// Noktalı virgül ayraçlı, Excel uyumlu CSV (Android `buildTransactionsCsv`). Başlıklar ve etiketler çağırandan gelir.
    static func csv(header: [String], rows: [[String]], delimiter: Character = ";") -> String {
        func escape(_ value: String) -> String {
            value.contains(where: { $0 == delimiter || $0 == "\"" || $0 == "\n" || $0 == "\r" })
                ? "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : value
        }
        return ([header] + rows).map { $0.map(escape).joined(separator: String(delimiter)) }.joined(separator: "\n") + "\n"
    }

    /// Ülkenin Excel'inin okuduğu CSV biçimi (Android `CsvFormat.forLocale`):
    /// ondalık ayracı virgül olan ülkelerde ";" ve ",", diğerlerinde "," ve ".".
    static func csvFormat(locale: Locale) -> (delimiter: Character, decimal: String) {
        (locale.decimalSeparator ?? ".") == "," ? (";", ",") : (",", ".")
    }

    /// CSV tutarı: binlik ayraçsız, 2 hane, ülkenin ondalık ayracıyla ("60000,00" / "60000.00").
    static func csvAmount(_ value: Double, decimal: String) -> String {
        let safe = value.isFinite ? value : 0
        return String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), safe)
            .replacingOccurrences(of: ".", with: decimal)
    }
}
