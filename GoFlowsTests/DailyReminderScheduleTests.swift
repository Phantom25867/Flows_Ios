import XCTest
@testable import GoFlows

// Android `DailyReminderScheduleTest` karşılığı ve iOS'taki yerel takvim kuralları.
final class DailyReminderScheduleTests: XCTestCase {
    private let calendar = Calendar(identifier: .gregorian)

    private func date(_ d: Int, _ h: Int, _ m: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: d, hour: h, minute: m))!
    }

    func testSecenekler19ile2330Arasinda() {
        XCTAssertEqual(DailyReminderSchedule.options.first, 19 * 60)
        XCTAssertEqual(DailyReminderSchedule.options.last, 23 * 60 + 30)
        XCTAssertEqual(DailyReminderSchedule.options.count, 19)
    }

    func testNormalizeAsagiYuvarlarVeSinirlar() {
        XCTAssertEqual(DailyReminderSchedule.normalize(21 * 60 + 40), 21 * 60 + 30)
        XCTAssertEqual(DailyReminderSchedule.normalize(8 * 60), 19 * 60)
        XCTAssertEqual(DailyReminderSchedule.normalize(23 * 60 + 59), 23 * 60 + 30)
    }

    func testBicim() {
        XCTAssertEqual(DailyReminderSchedule.format(1290), "21:30")
        XCTAssertEqual(DailyReminderSchedule.format(19 * 60), "19:00")
    }

    func testBugunKayitVarsaBugunAtlanir() {
        let dates = DailyReminderSchedule.fireDates(now: date(18, 10), minutes: 1290, hasRecordToday: true, calendar: calendar)
        XCTAssertEqual(dates.first, date(19, 21, 30))
        XCTAssertEqual(dates.count, DailyReminderSchedule.daysAhead - 1)
    }

    func testKayitYoksaBugunDeKurulur() {
        let dates = DailyReminderSchedule.fireDates(now: date(18, 10), minutes: 1290, hasRecordToday: false, calendar: calendar)
        XCTAssertEqual(dates.first, date(18, 21, 30))
        XCTAssertEqual(dates.count, DailyReminderSchedule.daysAhead)
    }

    func testSaatGectiyseBugunAtlanir() {
        let dates = DailyReminderSchedule.fireDates(now: date(18, 22), minutes: 1290, hasRecordToday: false, calendar: calendar)
        XCTAssertEqual(dates.first, date(19, 21, 30))
    }
}
