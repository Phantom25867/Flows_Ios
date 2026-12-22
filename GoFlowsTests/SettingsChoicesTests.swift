import XCTest
@testable import GoFlows

/// Ayarlar pencerelerinin kuralları (Android `SettingsScreen.kt` ile aynı sonuç).
final class SettingsChoicesTests: XCTestCase {
    func testYaklasanOdemeSecenegiSirasi() {
        XCTAssertEqual(SettingsChoices.horizonIndex(3), 0)
        XCTAssertEqual(SettingsChoices.horizonIndex(7), 1)
        XCTAssertEqual(SettingsChoices.horizonIndex(30), 2)
        // Listede olmayan değer: ortadaki seçenek.
        XCTAssertEqual(SettingsChoices.horizonIndex(14), 1)
    }

    func testDonemBaslangicGunu1Ile28Arasinda() {
        XCTAssertEqual(SettingsChoices.budgetStartDay(1), 1)
        XCTAssertEqual(SettingsChoices.budgetStartDay(15.4), 15)
        XCTAssertEqual(SettingsChoices.budgetStartDay(15.6), 16)
        XCTAssertEqual(SettingsChoices.budgetStartDay(0), 1)
        XCTAssertEqual(SettingsChoices.budgetStartDay(31), 28)
        XCTAssertEqual(SettingsChoices.budgetStartDay(.nan), 1)
    }

    func testProfilDuzenlemeBosAdKaydedilmez() {
        XCTAssertNil(SettingsChoices.profileEdit(name: "   ", email: "a@b.com"))
        let result = SettingsChoices.profileEdit(name: "  Ayşe Yılmaz ", email: " ayse@example.com \n")
        XCTAssertEqual(result?.name, "Ayşe Yılmaz")
        XCTAssertEqual(result?.email, "ayse@example.com")
        // E-posta boş bırakılabilir (yerel profil alanı).
        XCTAssertEqual(SettingsChoices.profileEdit(name: "Ali", email: "")?.email, "")
    }
}
