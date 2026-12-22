import XCTest
@testable import GoFlows

/// Üç platformun (Android, iOS, web) ortak bütçe test verisi: `Fixtures/budget-fixtures.json`.
/// Beklenen değerler Android semantiğidir; iOS farklı sonuç verirse iOS düzeltilir, dosya değiştirilmez.
/// Zamanlar yerel saat dizesidir ("yyyy-MM-dd HH:mm") ve testi çalıştıran makinenin saat diliminde yorumlanır.
final class BudgetFixturesTests: XCTestCase {
    private let tolerance = 0.005
    private let calendar: Calendar = {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .current
        return cal
    }()

    override func setUp() {
        super.setUp()
        BudgetPeriod.calendar = calendar
    }

    override func tearDown() {
        BudgetPeriod.startDay = 1
        BudgetPeriod.calendar = .current
        super.tearDown()
    }

    func testOrtakButceVerisiAndroidIleAyniSonucuVerir() throws {
        let cases = try loadCases()
        XCTAssertGreaterThanOrEqual(cases.count, 8)
        for item in cases {
            let name = item["name"] as? String ?? "?"
            let startDay = try XCTUnwrap(int(item["budgetStartDay"]), name)
            let now = try millis(item["now"], name)
            let horizon = int(item["horizonDays"]) ?? 0
            let transactions = try (item["transactions"] as? [[String: Any]] ?? []).map { try transaction($0, name) }
            let contributions = try (item["contributions"] as? [[String: Any]] ?? []).map { try contribution($0, name) }
            let expected = try XCTUnwrap(item["expected"] as? [String: Any], name)

            BudgetPeriod.startDay = startDay

            // Bütçe özeti (Android computeMonthBudgetSnapshot).
            let snap = try XCTUnwrap(expected["snapshot"] as? [String: Any], name)
            let s = BudgetMath.snapshot(transactions: transactions, savingsContributions: contributions,
                                        period: BudgetPeriod.yearMonth(of: now), nowMillis: now)
            assertMoney(s.income, snap["income"], "\(name) income")
            assertMoney(s.totalExpense, snap["expense"], "\(name) expense")
            XCTAssertEqual(s.unpaidRecurringCount, int(snap["unpaidCount"]), "\(name) unpaidCount")
            assertMoney(s.unpaidRecurringReserve, snap["unpaidReserve"], "\(name) unpaidReserve")
            assertMoney(s.savingsAllocated, snap["savingsFromBudget"], "\(name) savingsFromBudget")
            assertMoney(s.safeToSpend, snap["safeToSpend"], "\(name) safeToSpend")

            // Yaklaşan ödemeler (Android UpcomingPayments.compute).
            let upcoming = UpcomingPayments.compute(records: transactions.recurringRecords, horizonDays: horizon,
                                                    nowMillis: now, calendar: calendar, budgetStartDay: startDay)
            let expectedUpcoming = (expected["upcoming"] as? [[String: Any]] ?? []).map {
                "\($0["key"] as? String ?? "") \($0["due"] as? String ?? "")"
            }
            XCTAssertEqual(upcoming.map { "\($0.key) \(dayText($0.dueMillis))" }, expectedUpcoming, "\(name) upcoming")

            // Otomatik kayıtlar (Android pendingRecurringOccurrences); silinmiş liste boş.
            let auto = RecurringAutoRecord.pendingOccurrences(all: transactions, nowMillis: now, dismissedIds: [])
            let expectedAuto = (expected["autoRecordIds"] as? [String] ?? []).sorted()
            XCTAssertEqual(auto.map(\.id).sorted(), expectedAuto, "\(name) autoRecordIds")
        }
    }

    // MARK: Yardımcılar

    private func loadCases() throws -> [[String: Any]] {
        let data: Data
        if let url = Bundle(for: BudgetFixturesTests.self).url(forResource: "budget-fixtures", withExtension: "json") {
            data = try Data(contentsOf: url)
        } else {
            // Kaynak olarak pakete kopyalanmadıysa depodaki dosya okunur.
            let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
                .appendingPathComponent("Fixtures").appendingPathComponent("budget-fixtures.json")
            data = try Data(contentsOf: url)
        }
        let root = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        return try XCTUnwrap(root["cases"] as? [[String: Any]])
    }

    private func millis(_ value: Any?, _ name: String) throws -> Int64 {
        let text = try XCTUnwrap(value as? String, name)
        let parts = text.split(whereSeparator: { $0 == "-" || $0 == " " || $0 == ":" }).compactMap { Int($0) }
        XCTAssertEqual(parts.count, 5, "\(name): \(text)")
        guard parts.count == 5 else { return 0 }
        let date = try XCTUnwrap(calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2],
                                                                    hour: parts[3], minute: parts[4])), name)
        return date.millis
    }

    private func dayText(_ millis: Int64) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: Date(millis: millis))
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    private func transaction(_ d: [String: Any], _ name: String) throws -> TransactionItem {
        let type = try XCTUnwrap(TransactionType(rawValue: d["type"] as? String ?? ""), name)
        return TransactionItem(
            id: try XCTUnwrap(d["id"] as? String, name),
            title: d["id"] as? String ?? "",
            amount: double(d["amount"]) ?? 0,
            type: type,
            category: .fallback(for: type),
            timestampMillis: try millis(d["timestamp"], name),
            isRecurring: d["isRecurring"] as? Bool ?? false,
            recurringFrequency: RecurringFrequency(rawValue: d["recurringPeriod"] as? String ?? "") ?? .MONTHLY,
            recurringDayOfWeek: int(d["recurringDayOfWeek"]) ?? 1,
            recurringDayOfMonth: int(d["recurringDayOfMonth"]) ?? 1,
            recurringId: d["recurringId"] as? String,
            categoryId: d["categoryId"] as? String
        )
    }

    private func contribution(_ d: [String: Any], _ name: String) throws -> SavingsContribution {
        SavingsContribution(id: d["id"] as? String ?? UUID().uuidString, amount: double(d["amount"]) ?? 0,
                            timestampMillis: try millis(d["timestamp"], name),
                            fromBudget: d["fromBudget"] as? Bool ?? true)
    }

    private func double(_ value: Any?) -> Double? { (value as? NSNumber)?.doubleValue }
    private func int(_ value: Any?) -> Int? { (value as? NSNumber)?.intValue }

    private func assertMoney(_ actual: Double, _ expected: Any?, _ message: String,
                             file: StaticString = #filePath, line: UInt = #line) {
        guard let value = double(expected) else {
            XCTFail("\(message): beklenen değer yok", file: file, line: line)
            return
        }
        XCTAssertEqual(actual, value, accuracy: tolerance, message, file: file, line: line)
    }
}
