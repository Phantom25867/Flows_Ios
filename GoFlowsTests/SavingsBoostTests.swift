import XCTest
@testable import GoFlows

/// Önerilen birikim tutarı (Android `savingsSuggestedBoost` ile aynı sonuç).
final class SavingsBoostTests: XCTestCase {
    func testHarcanabilirTutaraGore250Ya500() {
        XCTAssertEqual(SavingsBoost.suggested(safeToSpend: 5000, current: 0, target: 10_000), 500)
        XCTAssertEqual(SavingsBoost.suggested(safeToSpend: 1000, current: 0, target: 10_000), 500)
        XCTAssertEqual(SavingsBoost.suggested(safeToSpend: 999, current: 0, target: 10_000), 250)
    }

    func testHarcanabiliriVeHedefeKalaniAsmaz() {
        XCTAssertEqual(SavingsBoost.suggested(safeToSpend: 120, current: 0, target: 10_000), 120)
        XCTAssertEqual(SavingsBoost.suggested(safeToSpend: 5000, current: 9_900, target: 10_000), 100)
        XCTAssertEqual(SavingsBoost.suggested(safeToSpend: 5000, current: 10_000, target: 10_000), 0)
        XCTAssertEqual(SavingsBoost.suggested(safeToSpend: 5000, current: 0, target: 0), 0)
    }

    func testHarcanabilirYoksaOneriYok() {
        XCTAssertEqual(SavingsBoost.suggested(safeToSpend: 0, current: 0, target: 10_000), 0)
        XCTAssertEqual(SavingsBoost.suggested(safeToSpend: -50, current: 0, target: 10_000), 0)
    }
}
