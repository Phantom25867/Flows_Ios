import Foundation

/// "Kredi Kartı Harcaması" kartının ve ekranının listesi (Android `CreditCardSpendingScreen`): içinde bulunulan
/// bütçe döneminde kredi kartıyla yapılan giderler, en yeni üstte. Gelir ve transferler girmez.
enum CreditCardSpending {
    static func expenses(_ transactions: [TransactionItem], period: YearMonth) -> [TransactionItem] {
        transactions
            .filter {
                $0.type == .EXPENSE && $0.paymentMethod == .CREDIT_CARD
                    && BudgetPeriod.yearMonth(of: $0.timestampMillis) == period
            }
            .sorted { $0.timestampMillis > $1.timestampMillis }
    }

    static func total(_ transactions: [TransactionItem], period: YearMonth) -> Double {
        expenses(transactions, period: period).reduce(0) { $0 + $1.amount }
    }
}
