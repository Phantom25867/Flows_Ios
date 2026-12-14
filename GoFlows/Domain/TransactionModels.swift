import Foundation

/// İşlem türü. Saklama adı Android ile aynıdır ("EXPENSE", "INCOME", "TRANSFER").
enum TransactionType: String, CaseIterable, Codable {
    case EXPENSE, INCOME, TRANSFER
}

enum RecurringFrequency: String, CaseIterable, Codable {
    case DAILY, WEEKLY, MONTHLY

    var label: String {
        switch self {
        case .DAILY: return L("gunluk")
        case .WEEKLY: return L("haftalik")
        case .MONTHLY: return L("aylik")
        }
    }
}

enum PaymentMethod: String, CaseIterable, Codable {
    case CREDIT_CARD, DEBIT_CARD, CASH

    var label: String {
        switch self {
        case .CREDIT_CARD: return L("kredi_karti")
        case .DEBIT_CARD: return L("banka_karti")
        case .CASH: return L("nakit")
        }
    }

    /// SF Symbols adı.
    var symbol: String {
        switch self {
        case .CREDIT_CARD: return "creditcard"
        case .DEBIT_CARD: return "building.columns"
        case .CASH: return "banknote"
        }
    }
}

/// Ana kategoriler (Android `TransactionCategory`). [id] veritabanındaki kategori kimliğidir.
enum TransactionCategory: String, CaseIterable, Codable, Identifiable {
    case DINING, HOUSING, TRANSPORT, SHOPPING, SUBSCRIPTIONS, HEALTH, LIFESTYLE, FINANCE, FAMILY, GENERAL,
         SALARY, BUSINESS, INVESTMENTS, RENTAL, DIGITAL, BENEFITS, OTHER_INCOME, TRANSFER

    var id: String {
        switch self {
        case .DINING: return "exp_dining"
        case .HOUSING: return "exp_housing"
        case .TRANSPORT: return "exp_transport"
        case .SHOPPING: return "exp_shopping"
        case .SUBSCRIPTIONS: return "exp_subscriptions"
        case .HEALTH: return "exp_health"
        case .LIFESTYLE: return "exp_lifestyle"
        case .FINANCE: return "exp_finance"
        case .FAMILY: return "exp_family"
        case .GENERAL: return "exp_general"
        case .SALARY: return "inc_salary"
        case .BUSINESS: return "inc_business"
        case .INVESTMENTS: return "inc_investments"
        case .RENTAL: return "inc_rental"
        case .DIGITAL: return "inc_digital"
        case .BENEFITS: return "inc_benefits"
        case .OTHER_INCOME: return "inc_other"
        case .TRANSFER: return "transfer"
        }
    }

    /// Material ikon adı (DefaultCategories ile aynı); arayüzde SF Symbol'e çevrilir.
    var iconName: String {
        DefaultCategories.seed(for: id)?.icon ?? "more_horiz"
    }

    var colorHex: String {
        DefaultCategories.seed(for: id)?.color ?? "#84918D"
    }

    var defaultType: TransactionType {
        switch self {
        case .DINING, .HOUSING, .TRANSPORT, .SHOPPING, .SUBSCRIPTIONS, .HEALTH, .LIFESTYLE, .FINANCE, .FAMILY, .GENERAL:
            return .EXPENSE
        case .TRANSFER:
            return .TRANSFER
        default:
            return .INCOME
        }
    }

    var label: String { L(id) }

    var canHaveLimit: Bool { defaultType == .EXPENSE }

    static func fromId(_ id: String?) -> TransactionCategory? {
        guard let id else { return nil }
        return allCases.first { $0.id == id || $0.rawValue == id }
    }

    /// Eski sürümlerin kategori adlarını yeni kategorilere eşler (JSON yedeği içe aktarımı için).
    static func fromLegacyName(_ name: String) -> TransactionCategory? {
        if let category = fromId(name) { return category }
        switch name {
        case "GROCERY", "DINING", "FOOD_AND_DINING": return .DINING
        case "FUEL", "TRANSPORT_AND_VEHICLE": return .TRANSPORT
        case "BILLS", "RENT", "HOME_AND_LIVING": return .HOUSING
        case "SHOPPING", "SHOPPING_AND_PERSONAL": return .SHOPPING
        case "HEALTH": return .HEALTH
        case "SUBSCRIPTIONS": return .SUBSCRIPTIONS
        case "ENTERTAINMENT_AND_SOCIAL", "HOLIDAY_AND_TRAVEL": return .LIFESTYLE
        case "FINANCIAL_EXPENSES", "SAVINGS_AND_INVESTMENTS": return .FINANCE
        case "FAMILY_AND_CHILDREN", "EDUCATION_AND_DEVELOPMENT", "GIFTS_AND_DONATIONS": return .FAMILY
        case "OTHER_EXPENSES": return .GENERAL
        case "SALARY": return .SALARY
        case "EXTRA_INCOME": return .OTHER_INCOME
        default: return nil
        }
    }

    /// Kategorisi çözülemeyen kayıt için türüne uygun varsayılan kategori.
    /// Kategorisi çözülemeyen kayıt (ör. kullanıcının eklediği özel kategori) için türüne uygun "Diğer".
    /// Böylece bütçe/rapor toplamlarında özel kategoriler Yemek ya da Maaş'a karışmaz (Android `fallbackCategory`).
    static func fallback(for type: TransactionType) -> TransactionCategory {
        switch type {
        case .INCOME: return .OTHER_INCOME
        case .EXPENSE: return .GENERAL
        case .TRANSFER: return .TRANSFER
        }
    }

    static func selectable(for type: TransactionType) -> [TransactionCategory] {
        allCases.filter { $0.defaultType == type }
    }
}

/// Arayüzde kullanılan işlem modeli (Android `TransactionItem`).
/// Tutar, kaydın kendi para birimindedir ([currencyCode]). Gösterim kopyalarında
/// [amount] ana birime çevrilmiştir ve özgün tutar [originalAmount]'tadır; bu kopyalar saklanmaz.
struct TransactionItem: Identifiable, Equatable, Codable {
    var id: String = UUID().uuidString
    var title: String
    var amount: Double
    var type: TransactionType
    var category: TransactionCategory
    var paymentMethod: PaymentMethod = .CREDIT_CARD
    var timestampMillis: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    var isAiScanned: Bool = false
    var isRecurring: Bool = false
    var recurringFrequency: RecurringFrequency = .MONTHLY
    /// Calendar weekday (1 = Pazar … 7 = Cumartesi), Android Calendar.DAY_OF_WEEK ile aynı.
    var recurringDayOfWeek: Int = 1
    var recurringDayOfMonth: Int = 1
    var note: String = ""
    var recurringId: String? = nil
    var categoryId: String
    var subCategoryId: String? = nil
    var currencyCode: String = "TRY"
    var accountId: String = AccountBalances.defaultAccountId
    var receiptUri: String? = nil
    var transferToAccountId: String? = nil
    var transferToAmount: Double? = nil
    var originalAmount: Double? = nil

    init(
        id: String = UUID().uuidString,
        title: String,
        amount: Double,
        type: TransactionType,
        category: TransactionCategory,
        paymentMethod: PaymentMethod = .CREDIT_CARD,
        timestampMillis: Int64 = Int64(Date().timeIntervalSince1970 * 1000),
        isAiScanned: Bool = false,
        isRecurring: Bool = false,
        recurringFrequency: RecurringFrequency = .MONTHLY,
        recurringDayOfWeek: Int = 1,
        recurringDayOfMonth: Int = 1,
        note: String = "",
        recurringId: String? = nil,
        categoryId: String? = nil,
        subCategoryId: String? = nil,
        currencyCode: String = "TRY",
        accountId: String = AccountBalances.defaultAccountId,
        receiptUri: String? = nil,
        transferToAccountId: String? = nil,
        transferToAmount: Double? = nil,
        originalAmount: Double? = nil
    ) {
        self.id = id
        self.title = title
        self.amount = amount
        self.type = type
        self.category = category
        self.paymentMethod = paymentMethod
        self.timestampMillis = timestampMillis
        self.isAiScanned = isAiScanned
        self.isRecurring = isRecurring
        self.recurringFrequency = recurringFrequency
        self.recurringDayOfWeek = recurringDayOfWeek
        self.recurringDayOfMonth = recurringDayOfMonth
        self.note = note
        self.recurringId = recurringId
        self.categoryId = categoryId ?? category.id
        self.subCategoryId = subCategoryId
        self.currencyCode = currencyCode
        self.accountId = accountId
        self.receiptUri = receiptUri
        self.transferToAccountId = transferToAccountId
        self.transferToAmount = transferToAmount
        self.originalAmount = originalAmount
    }

    var date: Date { Date(timeIntervalSince1970: TimeInterval(timestampMillis) / 1000) }

    /// Tekrarlayan ödeme planının anahtarı.
    var recurringKey: String {
        if let recurringId, !recurringId.isEmpty { return recurringId }
        return id
    }

    /// Kaydın ana para birimindeki görünüm kopyası. Kur yoksa kayıt olduğu gibi döner.
    func inMainCurrency(_ main: AppCurrency, rates: ExchangeRates?) -> TransactionItem {
        if currencyCode.caseInsensitiveCompare(main.code) == .orderedSame { return self }
        guard let converted = rates?.convert(amount, from: currencyCode, to: main.code) else { return self }
        var copy = self
        copy.amount = converted
        copy.originalAmount = amount
        return copy
    }

    /// Kaydın hesap bakiyelerine etkisi.
    var movement: AccountMovement {
        AccountMovement(
            accountId: accountId,
            type: type,
            amount: originalAmount ?? amount,
            currencyCode: currencyCode,
            toAccountId: transferToAccountId,
            toAmount: transferToAmount
        )
    }
}

extension Int64 {
    static var nowMillis: Int64 { Int64(Date().timeIntervalSince1970 * 1000) }
}

extension Date {
    var millis: Int64 { Int64(timeIntervalSince1970 * 1000) }
    init(millis: Int64) { self.init(timeIntervalSince1970: TimeInterval(millis) / 1000) }
}
