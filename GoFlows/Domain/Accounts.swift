import Foundation

/// Hesap türleri. Saklama adı enum adıdır (Android ile aynı).
enum AccountType: String, CaseIterable, Codable {
    case CASH, BANK, CREDIT_CARD, SAVINGS

    static func fromStorage(_ value: String?) -> AccountType {
        AccountType(rawValue: value ?? "") ?? .BANK
    }

    var colorHex: String {
        switch self {
        case .CASH: return "#10B981"
        case .BANK: return "#38BDF8"
        case .CREDIT_CARD: return "#F59E0B"
        case .SAVINGS: return "#A78BFA"
        }
    }
}

struct AccountInfo: Equatable {
    let id: String
    let currencyCode: String
    let openingBalance: Double
}

/// Bir işlemin hesaplara etkisi. Transferde [amount] kaynak hesaptan çıkan,
/// [toAmount] hedef hesaba giren tutardır (hedef biriminde).
struct AccountMovement: Equatable {
    let accountId: String
    let type: TransactionType
    let amount: Double
    let currencyCode: String
    var toAccountId: String? = nil
    var toAmount: Double? = nil
}

/// Hesabın kendi para birimindeki bakiyesi; [approximate] kur eksikliğinden tahmini olduğunu söyler.
struct AccountBalance: Equatable {
    let balance: Double
    var approximate: Bool = false
}

enum AccountBalances {
    /// Uygulamanın ilk (ve silinemeyen) hesabı; eski kayıtların tümü buna bağlıdır.
    static let defaultAccountId = "default"

    /// Her hesabın bakiyesi: açılış bakiyesi + gelirler − giderler ± transferler.
    static func compute(
        accounts: [AccountInfo],
        movements: [AccountMovement],
        rates: ExchangeRates?
    ) -> [String: AccountBalance] {
        let byId = Dictionary(uniqueKeysWithValues: accounts.map { ($0.id, $0) })
        var totals = Dictionary(uniqueKeysWithValues: accounts.map { ($0.id, $0.openingBalance) })
        var approximate = Set<String>()

        func add(_ accountId: String, _ amount: Double, _ currencyCode: String) {
            guard let account = byId[accountId] else { return }
            let converted = convert(amount, from: currencyCode, to: account.currencyCode, rates: rates)
            if converted == nil { approximate.insert(accountId) }
            totals[accountId, default: 0] += converted ?? amount
        }

        for move in movements where move.amount.isFinite {
            switch move.type {
            case .INCOME:
                add(move.accountId, move.amount, move.currencyCode)
            case .EXPENSE:
                add(move.accountId, -move.amount, move.currencyCode)
            case .TRANSFER:
                add(move.accountId, -move.amount, move.currencyCode)
                guard let targetId = move.toAccountId, let target = byId[targetId] else { continue }
                if let received = move.toAmount, received.isFinite {
                    totals[target.id, default: 0] += received
                } else {
                    add(target.id, move.amount, move.currencyCode)
                }
            }
        }
        var result: [String: AccountBalance] = [:]
        for (id, value) in totals {
            result[id] = AccountBalance(balance: value, approximate: approximate.contains(id))
        }
        return result
    }

    /// Hesap bakiyelerinin [mainCurrency] cinsinden toplamı; çevrilemeyen hesap varsa ikinci değer true.
    static func total(
        accounts: [AccountInfo],
        balances: [String: AccountBalance],
        mainCurrency: String,
        rates: ExchangeRates?
    ) -> (Double, Bool) {
        var sum = 0.0
        var approximate = false
        for account in accounts {
            guard let balance = balances[account.id] else { continue }
            if balance.approximate { approximate = true }
            let converted = convert(balance.balance, from: account.currencyCode, to: mainCurrency, rates: rates)
            if converted == nil { approximate = true }
            sum += converted ?? balance.balance
        }
        return (sum, approximate)
    }

    /// Transferde karşı tarafa geçen tutarın önerisi (hedef birimin ondalık sayısına yuvarlanmış).
    static func suggestTransferAmount(
        _ amount: Double,
        fromCurrency: String,
        toCurrency: String,
        rates: ExchangeRates?,
        fractionDigits: Int = 2
    ) -> Double? {
        guard let converted = convert(amount, from: fromCurrency, to: toCurrency, rates: rates) else { return nil }
        return Money.round(converted, fractionDigits: fractionDigits)
    }

    private static func convert(_ amount: Double, from: String, to: String, rates: ExchangeRates?) -> Double? {
        if from.caseInsensitiveCompare(to) == .orderedSame { return amount }
        return rates?.convert(amount, from: from, to: to)
    }
}
