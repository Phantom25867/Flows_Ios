import XCTest
@testable import GoFlows

/// Birikim katkısının "bütçeden düşülsün mü" seçimi (Android `SavingsBudgetTest` karşılığı) ve
/// buluttaki isteğe bağlı `fromBudget` alanı.
final class SavingsFromBudgetTests: XCTestCase {

    func testYalnizcaButcedenDusulenKatkilarHarcanabiliriAzaltir() {
        let period = YearMonth(year: 2026, month: 5)
        let ts = BudgetPeriod.calendar.date(from: DateComponents(year: 2026, month: 6, day: 10, hour: 12))!.millis
        let items = [TransactionItem(title: "Maaş", amount: 1000, type: .INCOME, category: .SALARY, timestampMillis: ts)]
        let contributions = [
            SavingsContribution(amount: 100, timestampMillis: ts, fromBudget: true),
            SavingsContribution(amount: 200, timestampMillis: ts, fromBudget: false),
        ]
        let s = BudgetMath.snapshot(transactions: items, savingsContributions: contributions, period: period, nowMillis: ts)
        XCTAssertEqual(s.savingsAllocated, 100)
        XCTAssertEqual(s.safeToSpend, 900)
    }

    func testVarsayilanButcedenDuser() {
        XCTAssertTrue(SavingsContribution(amount: 50, timestampMillis: 1).fromBudget)
    }

    func testAlaniOlmayanEskiYerelKayitCozulurVeButcedenDusulmusSayilir() throws {
        let legacy = #"[{"id":"c1","amount":100.0,"timestampMillis":1}]"#.data(using: .utf8)!
        let decoded = try JSONDecoder().decode([SavingsContribution].self, from: legacy)
        XCTAssertEqual(decoded, [SavingsContribution(id: "c1", amount: 100, timestampMillis: 1, fromBudget: true)])

        let item = SavingsContribution(id: "c2", amount: 5, timestampMillis: 2, fromBudget: false)
        let roundTrip = try JSONDecoder().decode(SavingsContribution.self, from: JSONEncoder().encode(item))
        XCTAssertEqual(roundTrip, item)
    }

    func testBulutBelgesiAlaniYazarYoksaTrueOkur() {
        let doc = CloudContribution(id: "c", amount: 10, timestamp: 5, fromBudget: false)
        let map = doc.toMap()
        XCTAssertEqual(map["fromBudget"] as? Bool, false)
        XCTAssertEqual(CloudContribution.from(id: "c", map), doc)

        // Eski sürümün yazdığı belge: alan yok -> true.
        let legacy: [String: Any] = ["id": "c", "amount": 10.0, "timestamp": Int64(5), "updatedBy": "android"]
        XCTAssertEqual(CloudContribution.from(id: "c", legacy)?.fromBudget, true)
        // Alanı olmayan eski belge, true taşıyan yerel kopyayla aynı sayılır; boşuna yeniden yazılmaz.
        XCTAssertTrue(CloudContribution(id: "c", amount: 10, timestamp: 5).sameInCloud(CloudContribution.from(id: "c", legacy)!))
    }

    func testYedekAlaniTasirEskiYedekTrueOkunur() {
        var payload = BackupPayload()
        payload.savingsContributions = [SavingsContribution(id: "c", amount: 10, timestampMillis: 3, fromBudget: false)]
        XCTAssertEqual(BackupCodec.decode(BackupCodec.encode(payload))?.savingsContributions?.first?.fromBudget, false)

        let old = BackupCodec.decodeContributions(#"[{"id":"c1","amount":100.0,"timestampMillis":1}]"#)
        XCTAssertEqual(old.first?.fromBudget, true)
        let android = BackupCodec.decodeContributions(#"[{"id":"c1","amount":100.0,"timestampMillis":1,"fromBudget":false}]"#)
        XCTAssertEqual(android.first?.fromBudget, false)
    }
}
