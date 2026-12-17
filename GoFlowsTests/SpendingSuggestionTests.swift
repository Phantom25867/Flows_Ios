import XCTest
@testable import GoFlows

// Android SpendingSuggestionsTest'in Swift karşılığı.
final class SpendingSuggestionTests: XCTestCase {
    private var cal: Calendar { Calendar.current }

    private func millis(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 10) -> Int64 {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: h))!.millis
    }

    /// Takvim ayı dönemleri (başlangıç günü 1).
    private func monthStart(_ t: Int64) -> Int64 {
        let c = cal.dateComponents([.year, .month], from: Date(millis: t))
        return cal.date(from: DateComponents(year: c.year, month: c.month, day: 1))!.millis
    }

    private func compute(
        expenses: [(Int64, Double)] = [],
        income: Double = 30_000,
        safeToSpend: Double = 20_000,
        variableExpense: Double = 5_000,
        savingsAllocated: Double = 0,
        remainingDays: Int = 10,
        target: Double = 0,
        current: Double = 0,
        now: Int64? = nil
    ) -> SpendingSuggestion {
        SpendingSuggestions.compute(
            variableExpenses: expenses, income: income, safeToSpend: safeToSpend,
            variableExpense: variableExpense, savingsAllocated: savingsAllocated,
            remainingDays: remainingDays, savingsTarget: target, savingsCurrent: current,
            nowMillis: now ?? millis(2026, 12, 17), calendar: cal, periodStartOf: monthStart
        )
    }

    func testHedefYoksaLimitlerHarcanabilirTutardanCikar() {
        let s = compute()
        XCTAssertEqual(s.goalNote, .noGoal)
        XCTAssertEqual(s.savingsReserve, 0, accuracy: 0.001)
        XCTAssertEqual(s.dailyLimit, 2_000, accuracy: 0.001)
        XCTAssertEqual(s.weeklyLimit, 14_000, accuracy: 0.001)
        XCTAssertEqual(s.periodBudget, 25_000, accuracy: 0.001)
    }

    func testBirikimHedefiGelirinYuzdeYirmisiniAyirir() {
        let s = compute(target: 60_000, current: 10_000)
        XCTAssertEqual(s.goalNote, .reserved)
        XCTAssertEqual(s.savingsReserve, 6_000, accuracy: 0.001)
        XCTAssertEqual(s.dailyLimit, 1_400, accuracy: 0.001)
        XCTAssertEqual(s.weekReference, 9_800, accuracy: 0.001)
        XCTAssertEqual(s.periodBudget, 19_000, accuracy: 0.001)
    }

    func testKatkiVeHedefeKalanTutarPayiSinirlar() {
        XCTAssertEqual(SpendingSuggestions.savingsReserve(income: 30_000, savingsAllocated: 4_000, savingsTarget: 60_000, savingsCurrent: 10_000), 2_000, accuracy: 0.001)
        XCTAssertEqual(SpendingSuggestions.savingsReserve(income: 30_000, savingsAllocated: 0, savingsTarget: 11_500, savingsCurrent: 10_000), 1_500, accuracy: 0.001)
        XCTAssertEqual(compute(savingsAllocated: 6_000, target: 60_000, current: 10_000).goalNote, .alreadySaved)
        XCTAssertEqual(compute(target: 5_000, current: 5_000).goalNote, .goalReached)
    }

    func testAyrilanPayHarcanabilirTutariAsamaz() {
        let s = compute(safeToSpend: 1_000, target: 60_000)
        XCTAssertEqual(s.savingsReserve, 1_000, accuracy: 0.001)
        XCTAssertEqual(s.spendable, 0, accuracy: 0.001)
        XCTAssertEqual(s.dailyLimit, 0, accuracy: 0.001)
    }

    func testGelirYoksaOneriSifirdir() {
        let s = compute(income: 0, safeToSpend: -2_000, target: 10_000)
        XCTAssertEqual(s.dailyLimit, 0, accuracy: 0.001)
        XCTAssertEqual(s.periodBudget, 0, accuracy: 0.001)
    }

    func testCubuklarGunlereHaftalaraVeDonemlereDagilir() {
        let now = millis(2026, 12, 17, 15)
        let expenses: [(Int64, Double)] = [
            (millis(2026, 12, 17, 9), 100),
            (millis(2026, 12, 16), 50),
            (millis(2026, 12, 10), 70),
            (millis(2026, 11, 3), 400),
            (millis(2026, 5, 3), 999)
        ]
        let s = compute(expenses: expenses, now: now)

        XCTAssertEqual(s.days.count, 7)
        XCTAssertEqual(s.days.last!.spent, 100, accuracy: 0.001)
        XCTAssertTrue(s.days.last!.isCurrent)
        XCTAssertEqual(s.days[5].spent, 50, accuracy: 0.001)
        XCTAssertEqual(s.days.reduce(0) { $0 + $1.spent }, 150, accuracy: 0.001)

        XCTAssertEqual(s.weeks.count, 5)
        XCTAssertEqual(s.weeks.last!.spent, 150, accuracy: 0.001)
        XCTAssertEqual(s.weeks[3].spent, 70, accuracy: 0.001)

        XCTAssertEqual(s.months.count, 6)
        XCTAssertEqual(s.months.last!.spent, 220, accuracy: 0.001)
        XCTAssertEqual(s.months[4].spent, 400, accuracy: 0.001)
        XCTAssertEqual(s.months.first!.startMillis, millis(2026, 7, 1, 0))
        XCTAssertEqual(s.months.reduce(0) { $0 + $1.spent }, 620, accuracy: 0.001)
    }
}
