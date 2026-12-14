import Foundation
import SwiftData

// Android Room tablolarının SwiftData karşılıkları. Her Firebase kullanıcısının kendi
// veritabanı dosyası vardır (bkz. UserDataStore). Alan adları ve saklama metinleri
// Android ile aynı tutulur ki JSON yedeği iki platform arasında taşınabilsin.

@Model
final class CategoryRecord {
    @Attribute(.unique) var id: String
    var type: String
    var nameKey: String
    var iconName: String
    var colorHex: String
    var isCustom: Bool
    var sortOrder: Int

    init(id: String, type: String, nameKey: String, iconName: String, colorHex: String, isCustom: Bool = false, sortOrder: Int) {
        self.id = id
        self.type = type
        self.nameKey = nameKey
        self.iconName = iconName
        self.colorHex = colorHex
        self.isCustom = isCustom
        self.sortOrder = sortOrder
    }
}

@Model
final class SubCategoryRecord {
    @Attribute(.unique) var id: String
    var parentCategoryId: String
    var nameKey: String
    var iconName: String
    var isCustom: Bool
    var sortOrder: Int

    init(id: String, parentCategoryId: String, nameKey: String, iconName: String, isCustom: Bool = false, sortOrder: Int) {
        self.id = id
        self.parentCategoryId = parentCategoryId
        self.nameKey = nameKey
        self.iconName = iconName
        self.isCustom = isCustom
        self.sortOrder = sortOrder
    }
}

@Model
final class TransactionRecord {
    @Attribute(.unique) var id: String
    var title: String
    var amount: Double
    var currencyCode: String
    var type: String
    var categoryId: String
    var subCategoryId: String?
    var accountId: String
    var timestamp: Int64
    var note: String
    var isRecurring: Bool
    var recurringPeriod: String?
    var receiptUri: String?
    var paymentMethod: String
    var isAiScanned: Bool
    var recurringDayOfWeek: Int
    var recurringDayOfMonth: Int
    var recurringId: String?
    var transferToAccountId: String?
    var transferToAmount: Double?

    init(item: TransactionItem) {
        id = item.id
        title = item.title
        amount = item.amount
        currencyCode = item.currencyCode
        type = item.type.rawValue
        categoryId = item.categoryId
        subCategoryId = item.subCategoryId
        accountId = item.accountId
        timestamp = item.timestampMillis
        note = item.note
        isRecurring = item.isRecurring
        recurringPeriod = item.isRecurring ? item.recurringFrequency.rawValue : nil
        receiptUri = item.receiptUri
        paymentMethod = item.paymentMethod.rawValue
        isAiScanned = item.isAiScanned
        recurringDayOfWeek = item.recurringDayOfWeek
        recurringDayOfMonth = item.recurringDayOfMonth
        recurringId = item.recurringId
        transferToAccountId = item.type == .TRANSFER ? item.transferToAccountId : nil
        transferToAmount = item.type == .TRANSFER ? item.transferToAmount : nil
    }

    func update(from item: TransactionItem) {
        title = item.title
        amount = item.amount
        currencyCode = item.currencyCode
        type = item.type.rawValue
        categoryId = item.categoryId
        subCategoryId = item.subCategoryId
        accountId = item.accountId
        timestamp = item.timestampMillis
        note = item.note
        isRecurring = item.isRecurring
        recurringPeriod = item.isRecurring ? item.recurringFrequency.rawValue : nil
        receiptUri = item.receiptUri
        paymentMethod = item.paymentMethod.rawValue
        isAiScanned = item.isAiScanned
        recurringDayOfWeek = item.recurringDayOfWeek
        recurringDayOfMonth = item.recurringDayOfMonth
        recurringId = item.recurringId
        transferToAccountId = item.type == .TRANSFER ? item.transferToAccountId : nil
        transferToAmount = item.type == .TRANSFER ? item.transferToAmount : nil
    }

    var item: TransactionItem {
        let txType = TransactionType(rawValue: type) ?? .EXPENSE
        let category = TransactionCategory.fromId(categoryId).flatMap { $0.defaultType == txType ? $0 : nil }
            ?? .fallback(for: txType)
        return TransactionItem(
            id: id,
            title: title,
            amount: amount,
            type: txType,
            category: category,
            paymentMethod: PaymentMethod(rawValue: paymentMethod) ?? .CREDIT_CARD,
            timestampMillis: timestamp,
            isAiScanned: isAiScanned,
            isRecurring: isRecurring,
            recurringFrequency: RecurringFrequency(rawValue: recurringPeriod ?? "MONTHLY") ?? .MONTHLY,
            recurringDayOfWeek: recurringDayOfWeek,
            recurringDayOfMonth: recurringDayOfMonth,
            note: note,
            recurringId: recurringId,
            categoryId: categoryId,
            subCategoryId: subCategoryId,
            currencyCode: currencyCode,
            accountId: accountId,
            receiptUri: receiptUri,
            transferToAccountId: txType == .TRANSFER ? transferToAccountId : nil,
            transferToAmount: txType == .TRANSFER ? transferToAmount : nil
        )
    }
}

/// Para tutulan yer: nakit, banka, kredi kartı, birikim. [name] boşsa "Ana hesap" gösterilir.
@Model
final class AccountRecord {
    @Attribute(.unique) var id: String
    var name: String
    var type: String
    var currencyCode: String
    var openingBalance: Double
    var colorHex: String
    var sortOrder: Int
    var isArchived: Bool
    var createdAt: Int64

    init(id: String, name: String, type: String, currencyCode: String, openingBalance: Double,
         colorHex: String, sortOrder: Int, isArchived: Bool = false, createdAt: Int64 = .nowMillis) {
        self.id = id
        self.name = name
        self.type = type
        self.currencyCode = currencyCode
        self.openingBalance = openingBalance
        self.colorHex = colorHex
        self.sortOrder = sortOrder
        self.isArchived = isArchived
        self.createdAt = createdAt
    }

    var displayName: String { name.trimmingCharacters(in: .whitespaces).isEmpty ? L("acc_default_name") : name }
}

/// Takip edilen yatırım varlığı (altın, gümüş, hisse, kripto). Aşama 3'te kullanılacak.
@Model
final class AssetRecord {
    @Attribute(.unique) var id: String
    var kind: String
    var source: String
    var symbol: String
    var name: String
    var unit: String
    var currencyCode: String
    var sortOrder: Int
    var createdAt: Int64

    init(id: String, kind: String, source: String, symbol: String, name: String, unit: String,
         currencyCode: String, sortOrder: Int, createdAt: Int64 = .nowMillis) {
        self.id = id
        self.kind = kind
        self.source = source
        self.symbol = symbol
        self.name = name
        self.unit = unit
        self.currencyCode = currencyCode
        self.sortOrder = sortOrder
        self.createdAt = createdAt
    }
}

@Model
final class AssetTradeRecord {
    @Attribute(.unique) var id: String
    var assetId: String
    var side: String
    var quantity: Double
    var unitPrice: Double
    var timestamp: Int64
    var accountId: String?
    var cashAmount: Double?
    var note: String

    init(id: String, assetId: String, side: String, quantity: Double, unitPrice: Double, timestamp: Int64,
         accountId: String?, cashAmount: Double?, note: String) {
        self.id = id
        self.assetId = assetId
        self.side = side
        self.quantity = quantity
        self.unitPrice = unitPrice
        self.timestamp = timestamp
        self.accountId = accountId
        self.cashAmount = cashAmount
        self.note = note
    }
}

enum GoFlowsSchema {
    static let models: [any PersistentModel.Type] = [
        CategoryRecord.self, SubCategoryRecord.self, TransactionRecord.self,
        AccountRecord.self, AssetRecord.self, AssetTradeRecord.self
    ]
}
