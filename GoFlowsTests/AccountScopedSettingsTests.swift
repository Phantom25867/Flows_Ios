import XCTest
@testable import GoFlows

/// Fiyat paylaşım izni ve şehir hesaba bağlıdır: eski cihaz geneli değer bir kez oturumdaki hesaba taşınır,
/// sonra açılan hesap varsayılanla başlar.
final class AccountScopedSettingsTests: XCTestCase {
    private var suites: [String] = []

    private func defaults(_ name: String) -> UserDefaults {
        let suite = "goflows_test_\(name)_\(UUID().uuidString)"
        suites.append(suite)
        return UserDefaults(suiteName: suite)!
    }

    override func tearDown() {
        for suite in suites { UserDefaults(suiteName: suite)?.removePersistentDomain(forName: suite) }
        suites = []
        super.tearDown()
    }

    func testEskiCihazDegeriIlkHesabaTasinirIkinciHesapVarsayilanlaBaslar() {
        let device = defaults("device")
        device.set(true, forKey: "share_prices_enabled")
        device.set("İzmir", forKey: "price_city")
        let first = defaults("first")
        let second = defaults("second")

        let a = AppSettings.load(device, account: first)
        XCTAssertTrue(a.sharePrices)
        XCTAssertEqual(a.city, "İzmir")
        XCTAssertNil(device.object(forKey: "share_prices_enabled"))
        XCTAssertNil(device.object(forKey: "price_city"))

        let b = AppSettings.load(device, account: second)
        XCTAssertFalse(b.sharePrices)
        XCTAssertEqual(b.city, "")
        // İlk hesabın değeri yerinde kalır.
        XCTAssertTrue(AppSettings.load(device, account: first).sharePrices)
    }

    func testKaydetmeHesabaYazarCihazaYazmaz() {
        let device = defaults("device")
        let account = defaults("account")
        var s = AppSettings()
        s.sharePrices = true
        s.city = "Bursa"
        s.save(device, account: account)
        XCTAssertNil(device.object(forKey: "share_prices_enabled"))
        XCTAssertNil(device.object(forKey: "price_city"))
        let back = AppSettings.load(device, account: account)
        XCTAssertTrue(back.sharePrices)
        XCTAssertEqual(back.city, "Bursa")
    }

    func testHesaptaDegerVarsaEskiCihazDegeriEzmez() {
        let device = defaults("device")
        let account = defaults("account")
        account.set(false, forKey: "share_prices_enabled")
        device.set(true, forKey: "share_prices_enabled")
        XCTAssertFalse(AppSettings.load(device, account: account).sharePrices)
        XCTAssertNil(device.object(forKey: "share_prices_enabled"))
    }
}
