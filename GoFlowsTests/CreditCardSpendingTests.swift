import XCTest
@testable import GoFlows

/// Kredi kartı harcamaları ekranının listesi (Android `CreditCardSpendingScreen` süzgeci).
final class CreditCardSpendingTests: XCTestCase {
    private let period = YearMonth(year: 2026, month: 11) // Aralık 2026 (ay 0 tabanlı)

    override func setUp() {
        super.setUp()
        BudgetPeriod.startDay = 1
    }

    private func at(_ day: Int, month: Int = 12) -> Int64 {
        BudgetPeriod.calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: 12))!.millis
    }

    private func tx(_ title: String, _ amount: Double, type: TransactionType = .EXPENSE,
                    method: PaymentMethod = .CREDIT_CARD, time: Int64) -> TransactionItem {
        TransactionItem(title: title, amount: amount, type: type, category: type == .INCOME ? .SALARY : .SHOPPING,
                        paymentMethod: method, timestampMillis: time)
    }

    func testYalnizcaDonemdekiKrediKartiGiderleriEnYeniUstte() {
        let items = [
            tx("eski", 10, time: at(5)),
            tx("yeni", 20, time: at(20)),
            tx("nakit", 30, method: .CASH, time: at(10)),
            tx("banka", 40, method: .DEBIT_CARD, time: at(11)),
            tx("maaş", 50, type: .INCOME, time: at(12)),
            tx("geçen ay", 60, time: at(28, month: 11)),
        ]
        XCTAssertEqual(CreditCardSpending.expenses(items, period: period).map(\.title), ["yeni", "eski"])
        XCTAssertEqual(CreditCardSpending.total(items, period: period), 30, accuracy: 0.001)
    }

    func testHarcamaYoksaBosListe() {
        XCTAssertTrue(CreditCardSpending.expenses([], period: period).isEmpty)
        XCTAssertEqual(CreditCardSpending.total([], period: period), 0)
    }
}
