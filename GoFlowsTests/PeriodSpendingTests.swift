import XCTest
@testable import GoFlows

/// Dönem harcaması (Android `PeriodSpendingTest` karşılığı): kendi kategorilerin harcaması "Diğer" limitine
/// sayılmaz, aylık toplama sayılır. Bütçe uyarıları da aynı kuralla çalışır.
final class PeriodSpendingTests: XCTestCase {
    private let period = YearMonth(year: 2026, month: 2) // Mart 2026 (ay 0 tabanlı)

    override func setUp() {
        super.setUp()
        BudgetPeriod.startDay = 1
    }

    private func at(_ year: Int, _ month: Int, _ day: Int) -> Int64 {
        BudgetPeriod.calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))!.millis
    }

    private func tx(_ amount: Double, _ category: TransactionCategory = .GENERAL, categoryId: String? = nil,
                    type: TransactionType = .EXPENSE, time: Int64? = nil) -> TransactionItem {
        TransactionItem(title: "x", amount: amount, type: type, category: category,
                        timestampMillis: time ?? at(2026, 3, 10), categoryId: categoryId ?? category.id)
    }

    func testKendiKategorilerDigerLimitineSayilmazAmaToplamaSayilir() {
        let s = BudgetAlerts.periodSpending(transactions: [
            tx(100),
            tx(250, categoryId: "custom_expense_coffee"),
            tx(40, .DINING),
        ], period: period)
        XCTAssertEqual(s.byCategory[.GENERAL] ?? 0, 100, accuracy: 0.001)
        XCTAssertEqual(s.byCategory[.DINING] ?? 0, 40, accuracy: 0.001)
        XCTAssertEqual(s.total, 390, accuracy: 0.001)
    }

    func testYalnizcaDonemGiderleriSayilir() {
        let s = BudgetAlerts.periodSpending(transactions: [
            tx(100, .DINING),
            tx(900, .SALARY, type: .INCOME),
            tx(70, .DINING, time: at(2026, 2, 27)),
        ], period: period)
        XCTAssertEqual(s.byCategory[.DINING] ?? 0, 100, accuracy: 0.001)
        XCTAssertNil(s.byCategory[.SALARY])
        XCTAssertEqual(s.total, 100, accuracy: 0.001)
    }

    func testOzelKategoriKimligiOnekleTaninir() {
        XCTAssertTrue(tx(1, categoryId: "custom_expense_abc").isCustomCategory)
        XCTAssertFalse(tx(1, .GENERAL).isCustomCategory)
        XCTAssertFalse(tx(1, .DINING).isCustomCategory)
    }

    func testKendiKategoriHarcamasiDigerUyarisiVermezToplamUyarisiVerir() {
        let items = [tx(100), tx(900, categoryId: "custom_expense_coffee")]
        let result = BudgetAlerts.evaluate(transactions: items, limits: [.GENERAL: 500], monthlyLimit: 1000,
                                           period: period, notified: [])
        XCTAssertEqual(result.alerts.map(\.mark), ["TOTAL|2026-2|100"])
        XCTAssertEqual(result.alerts.first?.spent ?? 0, 1000, accuracy: 0.001)
    }
}
