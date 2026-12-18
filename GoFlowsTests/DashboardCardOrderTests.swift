import XCTest
@testable import GoFlows

// Genel Bakış kart sıralaması (Android `moveCard` / `fillGaps` davranışı).
final class DashboardCardOrderTests: XCTestCase {
    /// Büyük harf geniş kart, küçük harf dar kart.
    private func wide(_ s: String) -> Bool { s == s.uppercased() }

    private func move(_ cards: [String], _ from: String, _ to: String) -> [String] {
        DashboardCardOrder.fillGaps(
            DashboardCardOrder.move(cards, from: cards.firstIndex(of: from)!, to: cards.firstIndex(of: to)!, isExpanded: wide),
            isExpanded: wide)
    }

    func testAyniGenislikteYerDegistirir() {
        XCTAssertEqual(move(["a", "b", "c", "d"], "a", "d"), ["d", "b", "c", "a"])
        XCTAssertEqual(move(["A", "b", "c", "B"], "B", "A"), ["B", "b", "c", "A"])
    }

    func testDarKartGenisinYerineGecer() {
        // Dar kart aşağıdaki geniş kartın üstüne: geniş kart dar kartın satırına çıkar.
        XCTAssertEqual(move(["a", "b", "A"], "a", "A"), ["A", "a", "b"])
    }

    func testGenisKartYukariTasinir() {
        XCTAssertEqual(move(["a", "b", "A"], "A", "b"), ["A", "a", "b"])
    }

    func testSatirAraligi() {
        let cards = ["a", "b", "A", "c"]
        XCTAssertEqual(DashboardCardOrder.rowRange(cards, 1, isExpanded: wide), 0...1)
        XCTAssertEqual(DashboardCardOrder.rowRange(cards, 2, isExpanded: wide), 2...2)
        XCTAssertEqual(DashboardCardOrder.rowRange(cards, 3, isExpanded: wide), 3...3)
    }

    func testBosluklarDoldurulur() {
        XCTAssertEqual(DashboardCardOrder.fillGaps(["a", "A", "b"], isExpanded: wide), ["a", "b", "A"])
        XCTAssertEqual(DashboardCardOrder.fillGaps(["A", "a", "B"], isExpanded: wide), ["A", "a", "B"])
    }
}
