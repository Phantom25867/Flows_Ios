import XCTest
@testable import GoFlows

// Android `RecurringAutoRecordTest` karşılığı. Aylar 1 tabanlıdır (Aralık = 12).
final class RecurringAutoRecordTests: XCTestCase {
    override func setUp() {
        BudgetPeriod.startDay = 1
        BudgetPeriod.calendar = .current
    }

    private func at(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 10) -> Int64 {
        BudgetPeriod.calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h))!.millis
    }

    private func rent(_ ts: Int64, id: String = "rent") -> TransactionItem {
        TransactionItem(id: id, title: "Kira", amount: 1000, type: .EXPENSE, category: .HOUSING, timestampMillis: ts,
                        isRecurring: true, recurringFrequency: .MONTHLY, recurringDayOfMonth: 5, recurringId: "rent")
    }

    func testAylikOdemeGunundeIslenir() {
        let out = RecurringAutoRecord.pendingOccurrences(all: [rent(at(2026, 10, 5))], nowMillis: at(2026, 12, 16))
        XCTAssertEqual(out.count, 1)
        XCTAssertEqual(out.first?.id, "auto_rent_20261205")
        XCTAssertEqual(out.first?.timestampMillis, at(2026, 12, 5))
        XCTAssertEqual(out.first?.recurringId, "rent")
    }

    func testGunuGelmedenIslenmez() {
        XCTAssertTrue(RecurringAutoRecord.pendingOccurrences(all: [rent(at(2026, 10, 5))], nowMillis: at(2026, 12, 4)).isEmpty)
    }

    func testBuAyOdenmisseTekrarIslenmez() {
        let all = [rent(at(2026, 10, 5)), rent(at(2026, 12, 7), id: "manual")]
        XCTAssertTrue(RecurringAutoRecord.pendingOccurrences(all: all, nowMillis: at(2026, 12, 16)).isEmpty)
    }

    func testIlkAyPlaninKendisiSayilir() {
        XCTAssertTrue(RecurringAutoRecord.pendingOccurrences(all: [rent(at(2026, 12, 2))], nowMillis: at(2026, 12, 16)).isEmpty)
    }

    func testSilinenOtomatikKayitGeriGelmez() {
        let out = RecurringAutoRecord.pendingOccurrences(all: [rent(at(2026, 10, 5))], nowMillis: at(2026, 12, 16),
                                                         dismissedIds: ["auto_rent_20261205"])
        XCTAssertTrue(out.isEmpty)
    }

    func testHaftalikGecenHerGunuDoldurur() {
        // 1 Aralık 2026 Salı. Plan Pazartesi (2); 16 Aralık'a kadar 7 ve 14 Aralık.
        let plan = TransactionItem(id: "gym", title: "Spor", amount: 50, type: .EXPENSE, category: .HEALTH,
                                   timestampMillis: at(2026, 11, 2), isRecurring: true, recurringFrequency: .WEEKLY,
                                   recurringDayOfWeek: 2, recurringId: "gym")
        let out = RecurringAutoRecord.pendingOccurrences(all: [plan], nowMillis: at(2026, 12, 16))
        XCTAssertEqual(Set(out.map(\.id)), ["auto_gym_20261207", "auto_gym_20261214"])
    }

    /// Kimlikteki tarih kullanıcının takviminden (Budist: 2569) bağımsız Miladi tarihtir; Android ile aynı kimlik.
    func testKimlikMiladiTarihle() {
        let plan = rent(at(2026, 10, 5))
        let now = at(2026, 12, 16)
        var buddhist = Calendar(identifier: .buddhist)
        buddhist.timeZone = BudgetPeriod.calendar.timeZone
        BudgetPeriod.calendar = buddhist
        defer { BudgetPeriod.calendar = .current }
        XCTAssertEqual(RecurringAutoRecord.pendingOccurrences(all: [plan], nowMillis: now).map(\.id), ["auto_rent_20261205"])
    }

    func testDurdurulanPlanAtlanir() {
        var plan = rent(at(2026, 10, 5))
        plan.isRecurring = false
        plan.recurringId = nil
        XCTAssertTrue(RecurringAutoRecord.pendingOccurrences(all: [plan], nowMillis: at(2026, 12, 16)).isEmpty)
    }

    func testSilinenlerListesiSinirli() {
        let ids = (0..<500).map { String(format: "auto_x_2026%04d", $0) }
        let merged = RecurringAutoRecord.mergeDismissed([], adding: ids + ["baska"])
        XCTAssertEqual(merged.count, RecurringAutoRecord.maxDismissed)
        XCTAssertFalse(merged.contains("baska"))
        XCTAssertTrue(merged.contains("auto_x_20260499"))
    }
}
