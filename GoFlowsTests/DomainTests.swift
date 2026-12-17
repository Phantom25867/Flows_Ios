import XCTest
@testable import GoFlows

// Android'deki JVM birim testlerinin (CurrencyModelsTest, AccountBalancesTest, UpcomingPaymentsTest)
// Swift karşılıkları ve iOS'a özgü yardımcıların testleri.

final class CurrencyModelsTests: XCTestCase {
    // 1 USD = 0.92 EUR = 34.5 TRY
    private let rates = ExchangeRates(base: "USD", rates: ["EUR": 0.92, "TRY": 34.5, "USD": 1.0], updatedAtMillis: 0)

    func testAyniParaBirimindeTutarDegismez() {
        XCTAssertEqual(rates.convert(19250, from: "TRY", to: "TRY"), 19250)
    }

    func testBazParaBirimindenCevirir() {
        XCTAssertEqual(rates.convert(1, from: "USD", to: "TRY")!, 34.5, accuracy: 1e-9)
    }

    func testCaprazKurlaTRYdenEURyaCevirir() {
        XCTAssertEqual(rates.convert(34.5, from: "TRY", to: "EUR")!, 0.92, accuracy: 1e-9)
    }

    func testBilinmeyenParaBirimindeNilDoner() {
        XCTAssertNil(rates.convert(10, from: "TRY", to: "GBP"))
        XCTAssertFalse(rates.canConvert(from: "TRY", to: "GBP"))
        XCTAssertTrue(rates.canConvert(from: "TRY", to: "EUR"))
    }

    func testEskiAyarMetnindenParaBiriminiCozer() {
        XCTAssertEqual(AppCurrency.fromSetting("€ Euro (EUR)"), .EUR)
        XCTAssertEqual(AppCurrency.fromSetting("₺ Türk Lirası (TRY)"), .TRY)
        XCTAssertEqual(AppCurrency.fromSetting("USD"), .USD)
        XCTAssertEqual(AppCurrency.fromSetting(nil), .TRY)
        XCTAssertEqual(AppCurrency.fromSetting("bilinmeyen"), .TRY)
    }

    func testUlkeVarsayilanParaBirimiVeBilinmeyenUlke() {
        XCTAssertEqual(AppCountry.fromName("Almanya").defaultCurrency, .EUR)
        XCTAssertEqual(AppCountry.fromName("Atlantis"), .TURKEY)
        XCTAssertEqual(AppCountry.deviceDefault(regionCode: "DE"), .GERMANY)
        XCTAssertEqual(AppCountry.deviceDefault(regionCode: "XX"), .USA)
    }

    func testSecimListesiEnCokKullanilandanEnAzaSiralidir() {
        // Android (AppCurrency.byUsage) ve web (CURRENCIES) ile aynı sıra.
        XCTAssertEqual(AppCurrency.byUsage.map(\.code), [
            "USD", "EUR", "JPY", "GBP", "CNY", "CHF", "AUD", "CAD", "HKD", "SGD",
            "INR", "KRW", "SEK", "MXN", "NZD", "NOK", "TWD", "BRL", "ZAR", "PLN",
            "DKK", "TRY", "HUF", "CZK", "RON", "AZN",
        ])
        // Her para birimi listede bir kez yer alır; yeni eklenen unutulmaz.
        XCTAssertEqual(Set(AppCurrency.byUsage), Set(AppCurrency.allCases))
        XCTAssertEqual(AppCurrency.byUsage.count, AppCurrency.allCases.count)
    }
}

final class AccountBalancesTests: XCTestCase {
    // 1 USD = 35 TRY = 0,9 EUR
    private let rates = ExchangeRates(base: "USD", rates: ["TRY": 35, "EUR": 0.9], updatedAtMillis: 0)
    private let tl = AccountInfo(id: "default", currencyCode: "TRY", openingBalance: 1000)
    private let eur = AccountInfo(id: "eur", currencyCode: "EUR", openingBalance: 0)

    func testGelirVeGiderAcilisBakiyesineEklenir() {
        let b = AccountBalances.compute(accounts: [tl], movements: [
            AccountMovement(accountId: "default", type: .INCOME, amount: 500, currencyCode: "TRY"),
            AccountMovement(accountId: "default", type: .EXPENSE, amount: 200, currencyCode: "TRY")
        ], rates: rates)
        XCTAssertEqual(b["default"]!.balance, 1300, accuracy: 0.001)
        XCTAssertFalse(b["default"]!.approximate)
    }

    func testDovizAlimiTransferiIkiHesabiDaGunceller() {
        let b = AccountBalances.compute(accounts: [tl, eur], movements: [
            AccountMovement(accountId: "default", type: .TRANSFER, amount: 700, currencyCode: "TRY", toAccountId: "eur", toAmount: 18)
        ], rates: rates)
        XCTAssertEqual(b["default"]!.balance, 300, accuracy: 0.001)
        XCTAssertEqual(b["eur"]!.balance, 18, accuracy: 0.001)
    }

    func testHesapBirimiDisindakiHarcamaKurlaCevrilir() {
        let b = AccountBalances.compute(accounts: [tl], movements: [
            AccountMovement(accountId: "default", type: .EXPENSE, amount: 10, currencyCode: "USD")
        ], rates: rates)
        XCTAssertEqual(b["default"]!.balance, 650, accuracy: 0.001)
    }

    func testKurYoksaBakiyeTahminiIsaretlenir() {
        let b = AccountBalances.compute(accounts: [tl], movements: [
            AccountMovement(accountId: "default", type: .EXPENSE, amount: 10, currencyCode: "USD")
        ], rates: nil)
        XCTAssertTrue(b["default"]!.approximate)
    }

    func testHedefTutariOlmayanTransferKurlaHesaplanir() {
        let b = AccountBalances.compute(accounts: [tl, eur], movements: [
            AccountMovement(accountId: "default", type: .TRANSFER, amount: 350, currencyCode: "TRY", toAccountId: "eur", toAmount: nil)
        ], rates: rates)
        XCTAssertEqual(b["eur"]!.balance, 9, accuracy: 0.001)
    }

    func testBilinmeyenHesabaAitKayitYokSayilir() {
        let b = AccountBalances.compute(accounts: [tl], movements: [
            AccountMovement(accountId: "silinmis", type: .INCOME, amount: 99, currencyCode: "TRY")
        ], rates: rates)
        XCTAssertEqual(b["default"]!.balance, 1000, accuracy: 0.001)
    }

    func testToplamAnaParaBirimineCevrilir() {
        let accounts = [tl, AccountInfo(id: "eur", currencyCode: "EUR", openingBalance: 90)]
        let balances = AccountBalances.compute(accounts: accounts, movements: [], rates: rates)
        let (total, approximate) = AccountBalances.total(accounts: accounts, balances: balances, mainCurrency: "TRY", rates: rates)
        XCTAssertEqual(total, 4500, accuracy: 0.001)
        XCTAssertFalse(approximate)
    }

    func testTransferTutariOnerisiHedefBirimeYuvarlanir() {
        XCTAssertEqual(AccountBalances.suggestTransferAmount(1111, fromCurrency: "TRY", toCurrency: "EUR", rates: rates)!, 28.57, accuracy: 0.0001)
        XCTAssertEqual(AccountBalances.suggestTransferAmount(100, fromCurrency: "TRY", toCurrency: "TRY", rates: nil), 100)
        XCTAssertNil(AccountBalances.suggestTransferAmount(100, fromCurrency: "TRY", toCurrency: "EUR", rates: nil))
    }
}

final class UpcomingPaymentsTests: XCTestCase {
    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Istanbul")!
        return c
    }()

    /// Ay 1 tabanlı (1 = Ocak).
    private func millis(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 10) -> Int64 {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h))!.millis
    }

    private func monthly(_ key: String, _ day: Int, _ paidAt: Int64) -> RecurringRecord {
        RecurringRecord(key: key, title: key, amount: 1000, currencyCode: "TRY", frequency: "MONTHLY",
                        dayOfWeek: 1, dayOfMonth: day, timestampMillis: paidAt)
    }

    private func compute(_ records: [RecurringRecord], _ horizon: Int, _ now: Int64) -> [UpcomingPayment] {
        UpcomingPayments.compute(records: records, horizonDays: horizon, nowMillis: now, calendar: calendar)
    }

    func testAylikOdemeUfukIcindeyseListelenir() {
        let result = compute([monthly("kira", 15, millis(2026, 11, 15))], 7, millis(2026, 12, 13))
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result.first?.daysLeft, 2)
    }

    func testBuAyOdenmisAylikOdemeListelenmez() {
        let records = [monthly("kira", 15, millis(2026, 11, 15)), monthly("kira", 15, millis(2026, 12, 12))]
        XCTAssertTrue(compute(records, 7, millis(2026, 12, 13)).isEmpty)
    }

    func testUfukDisindakiOdemeListelenmez() {
        let records = [monthly("fatura", 20, millis(2026, 11, 20))]
        XCTAssertTrue(compute(records, 7, millis(2026, 12, 1)).isEmpty)
        XCTAssertEqual(compute(records, 30, millis(2026, 12, 1)).count, 1)
    }

    func testKisaAyda31GunluOdemeAyinSonGuneCekilir() {
        let result = compute([monthly("abonelik", 31, millis(2027, 1, 31))], 7, millis(2027, 2, 25))
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result.first?.daysLeft, 3)
    }

    func testHaftalikOdemeSon7GundeOdendiyseListelenmez() {
        let weekly = RecurringRecord(key: "spor", title: "Spor", amount: 200, currencyCode: "TRY", frequency: "WEEKLY",
                                     dayOfWeek: 3, dayOfMonth: 1, timestampMillis: millis(2026, 12, 1)) // 3 = Salı
        let now = millis(2026, 12, 13) // Pazar
        let result = compute([weekly], 7, now)
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result.first?.daysLeft, 2) // 15 Aralık Salı

        let paid = RecurringRecord(key: "spor", title: "Spor", amount: 200, currencyCode: "TRY", frequency: "WEEKLY",
                                   dayOfWeek: 3, dayOfMonth: 1, timestampMillis: millis(2026, 12, 14))
        XCTAssertTrue(compute([weekly, paid], 7, now).isEmpty)
    }

    func testSonuclarVadeyeGoreSiralanir() {
        let records = [monthly("b", 16, millis(2026, 11, 16)), monthly("a", 12, millis(2026, 11, 12))]
        XCTAssertEqual(compute(records, 7, millis(2026, 12, 10)).map(\.key), ["a", "b"])
    }
}

final class MoneyTests: XCTestCase {
    func testTutarGirisiTurkceVeUluslararasiAyraclariCozer() {
        XCTAssertEqual(Money.parseInput("1.234,56"), 1234.56)
        XCTAssertEqual(Money.parseInput("1,234.56"), 1234.56)
        XCTAssertEqual(Money.parseInput("12,5"), 12.5)
        XCTAssertEqual(Money.parseInput("₺ 99"), 99)
        XCTAssertEqual(Money.parseInput("10.005"), 10.01)
        XCTAssertNil(Money.parseInput(""))
        XCTAssertNil(Money.parseInput("0"))
        XCTAssertEqual(Money.parseInput("0", allowZero: true), 0)
        XCTAssertNil(Money.parseInput("-5"))
        XCTAssertNil(Money.parseInput("abc"))
    }

    func testParaBicimiUlkeKuralinaUyar() {
        MoneyPreferences.hidden = false
        let tr = Money.format(1234.56, currency: .TRY, locale: AppCountry.TURKEY.locale)
        XCTAssertTrue(tr.contains("1.234,56"), tr)
        let us = Money.format(1234.56, currency: .USD, locale: AppCountry.USA.locale)
        XCTAssertTrue(us.contains("1,234.56"), us)
        XCTAssertTrue(Money.format(1500, currency: .JPY, locale: AppCountry.JAPAN.locale).contains("1,500"))
    }

    func testBakiyeGizliyseMaskelenir() {
        MoneyPreferences.hidden = true
        defer { MoneyPreferences.hidden = false }
        XCTAssertEqual(Money.format(10), "•••••")
    }

    func testAramaAnahtariTurkceKarakterleriSadelestirir() {
        XCTAssertEqual("Doğalgaz İŞ".searchKey, "dogalgaz is")
    }
}

final class LocalizationTests: XCTestCase {
    func testCogulKategorileri() {
        XCTAssertEqual(L10n.pluralCategory(1, language: "tr"), "one")
        XCTAssertEqual(L10n.pluralCategory(3, language: "en"), "other")
        XCTAssertEqual(L10n.pluralCategory(0, language: "fr"), "one")
        XCTAssertEqual(L10n.pluralCategory(3, language: "pl"), "few")
        XCTAssertEqual(L10n.pluralCategory(12, language: "pl"), "many")
        XCTAssertEqual(L10n.pluralCategory(22, language: "pl"), "few")
        XCTAssertEqual(L10n.pluralCategory(1, language: "ja"), "other")
    }
}

final class BudgetTests: XCTestCase {
    override func tearDown() {
        BudgetPeriod.startDay = 1
    }

    func testBaslangicGunuDonemiKaydirir() {
        BudgetPeriod.startDay = 15
        let cal = BudgetPeriod.calendar
        let dec10 = cal.date(from: DateComponents(year: 2026, month: 12, day: 10, hour: 12))!.millis
        let dec20 = cal.date(from: DateComponents(year: 2026, month: 12, day: 20, hour: 12))!.millis
        XCTAssertEqual(BudgetPeriod.yearMonth(of: dec10), YearMonth(year: 2026, month: 10)) // Kasım dönemi
        XCTAssertEqual(BudgetPeriod.yearMonth(of: dec20), YearMonth(year: 2026, month: 11)) // Aralık dönemi
        XCTAssertEqual(YearMonth(year: 2026, month: 0).shifted(by: -1), YearMonth(year: 2025, month: 11))
    }

    func testVerilenBaslangicGunuKisiselAyardanBagimsiz() {
        BudgetPeriod.startDay = 1
        let cal = BudgetPeriod.calendar
        let dec10 = cal.date(from: DateComponents(year: 2026, month: 12, day: 10, hour: 12))!.millis
        XCTAssertEqual(BudgetPeriod.yearMonth(of: dec10), YearMonth(year: 2026, month: 11))
        XCTAssertEqual(BudgetPeriod.yearMonth(of: dec10, startDay: 15), YearMonth(year: 2026, month: 10))
        XCTAssertEqual(BudgetPeriod.yearMonth(of: dec10, startDay: 40), YearMonth(year: 2026, month: 10)) // 28'e sıkışır
        XCTAssertNil(BudgetPeriod.rangeText(YearMonth(year: 2026, month: 11)))
        XCTAssertNotNil(BudgetPeriod.rangeText(YearMonth(year: 2026, month: 11), startDay: 15))
        XCTAssertEqual(BudgetPeriod.startMillis(YearMonth(year: 2026, month: 11), startDay: 15),
                       cal.date(from: DateComponents(year: 2026, month: 12, day: 15))!.millis)
    }

    func testGuvenliHarcamaTutariTransferleriSaymaz() {
        let period = YearMonth(year: 2026, month: 5)
        let ts = BudgetPeriod.calendar.date(from: DateComponents(year: 2026, month: 6, day: 10, hour: 12))!.millis
        let items = [
            TransactionItem(title: "Maaş", amount: 10000, type: .INCOME, category: .SALARY, timestampMillis: ts),
            TransactionItem(title: "Market", amount: 2500, type: .EXPENSE, category: .DINING, timestampMillis: ts),
            TransactionItem(title: "Transfer", amount: 3000, type: .TRANSFER, category: .TRANSFER, timestampMillis: ts)
        ]
        let s = BudgetMath.snapshot(transactions: items, savingsContributions: [], period: period, nowMillis: ts)
        XCTAssertEqual(s.income, 10000)
        XCTAssertEqual(s.totalExpense, 2500)
        XCTAssertEqual(s.safeToSpend, 7500)
        XCTAssertGreaterThan(s.dailySafeLimit, 0)
    }

    func testIlkAcilistaUlkeAppStoreSonraCihazBolgesindenTahminEdilir() {
        XCTAssertEqual(AppCountry.firstLaunchGuess(storefront: "DEU", regionCode: "TR"), .GERMANY)
        XCTAssertEqual(AppCountry.firstLaunchGuess(storefront: "tur", regionCode: "US"), .TURKEY)
        // Desteklenmeyen vitrin (Arjantin) atlanır, cihaz bölgesine düşülür.
        XCTAssertEqual(AppCountry.firstLaunchGuess(storefront: "ARG", regionCode: "JP"), .JAPAN)
        XCTAssertEqual(AppCountry.firstLaunchGuess(storefront: nil, regionCode: nil), .USA)
        // Her desteklenen ülkenin vitrin kodu var.
        for country in AppCountry.allCases {
            let alpha3 = AppCountry.storefrontCode(for: country)
            XCTAssertNotNil(alpha3, "\(country)")
            XCTAssertEqual(AppCountry.fromStorefront(alpha3), country)
        }
    }

    func testIlkSecimListedeEnUsteAlinirKalaniSirasiniKorur() {
        let order = AppCurrency.pickerOrder(pinned: .TRY)
        XCTAssertEqual(order.first, .TRY)
        XCTAssertEqual(Array(order.dropFirst()), AppCurrency.byUsage.filter { $0 != .TRY })
        XCTAssertEqual(AppCurrency.pickerOrder(pinned: nil), AppCurrency.byUsage)
        XCTAssertEqual([1, 2, 3].pinnedFirst(3), [3, 1, 2])
        XCTAssertEqual([1, 2, 3].pinnedFirst(9), [1, 2, 3])
        XCTAssertEqual(AppCountry.fromStorage(AppCountry.TURKEY.storageName), .TURKEY)
        XCTAssertNil(AppCountry.fromStorage("Narnia"))
    }
}
