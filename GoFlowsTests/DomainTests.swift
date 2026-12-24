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
            "DKK", "THB", "ILS", "IDR", "AED", "TRY", "HUF", "CLP", "SAR", "PHP",
            "MYR", "COP", "PEN", "ARS", "CZK", "RON", "KZT", "UAH", "MOP", "GEL",
            "AZN",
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

    /// Dönem başlangıcı 15 iken 10 Ocak vadesi Aralık dönemindedir (15 Ara – 14 Oca); 28 Aralık'taki ödeme onu karşılar
    /// (Android `UpcomingPayments.compute(budgetStartDay:)` ve bütçe rezerviyle aynı).
    func testAylikOdemeButceDonemineGoreOdenmisSayilir() {
        let records = [monthly("kira", 10, millis(2026, 11, 10)), monthly("kira", 10, millis(2026, 12, 28))]
        let now = millis(2027, 1, 5)
        XCTAssertTrue(UpcomingPayments.compute(records: records, horizonDays: 7, nowMillis: now, calendar: calendar,
                                               budgetStartDay: 15).isEmpty)
        // Başlangıç günü 1 iken (takvim ayı) Ocak'ta ödeme yok: listelenir.
        XCTAssertEqual(compute(records, 7, now).first?.daysLeft, 5)
    }
}

final class MoneyTests: XCTestCase {
    func testTutarGirisiTurkceVeUluslararasiAyraclariCozer() {
        XCTAssertEqual(Money.parseInput("1.234,56"), 1234.56)
        XCTAssertEqual(Money.parseInput("1,234.56"), 1234.56)
        XCTAssertEqual(Money.parseInput("12,5"), 12.5)
        XCTAssertEqual(Money.parseInput("₺ 99"), 99)
        XCTAssertEqual(Money.parseInput("10.005", locale: AppCountry.USA.locale), 10.01)
        XCTAssertNil(Money.parseInput(""))
        XCTAssertNil(Money.parseInput("0"))
        XCTAssertEqual(Money.parseInput("0", allowZero: true), 0)
        XCTAssertNil(Money.parseInput("-5"))
        XCTAssertNil(Money.parseInput("abc"))
    }

    /// Android `MoneyInputTest` ile aynı kurallar: tek ayraç ülkenin ondalık ayracı değilse ve ardından
    /// tam 3 rakam geliyorsa binliktir.
    func testTutarGirisiUlkeninBinlikAyraciniOndalikSanmaz() {
        let tr = AppCountry.TURKEY.locale, us = AppCountry.USA.locale, uk = AppCountry.UK.locale
        let br = AppCountry.BRAZIL.locale, pl = AppCountry.POLAND.locale
        XCTAssertEqual(Money.parseInput("1.500", locale: tr), 1500)
        XCTAssertEqual(Money.parseInput("250.000", locale: tr), 250_000)
        XCTAssertEqual(Money.parseInput("1.234.567", locale: tr), 1_234_567)
        XCTAssertEqual(Money.parseInput("₺1.250", locale: tr), 1250)
        XCTAssertEqual(Money.parseInput("1,500", locale: tr), 1.5)
        XCTAssertEqual(Money.parseInput("12.5", locale: tr), 12.5)
        XCTAssertEqual(Money.parseInput("0.500", locale: tr), 0.5)
        XCTAssertEqual(Money.parseInput("1,500", locale: us), 1500)
        XCTAssertEqual(Money.parseInput("1.500", locale: us), 1.5)
        XCTAssertEqual(Money.parseInput("1,234,567", locale: us), 1_234_567)
        XCTAssertEqual(Money.parseInput("1,500", locale: uk), 1500)
        XCTAssertEqual(Money.parseInput("£1,234.56", locale: uk), 1234.56)
        XCTAssertEqual(Money.parseInput("$1,234.56", locale: us), 1234.56)
        XCTAssertEqual(Money.parseInput("R$ 1.234,56", locale: br), 1234.56)
        XCTAssertEqual(Money.parseInput("R$\u{00A0}1.500", locale: br), 1500)
        XCTAssertEqual(Money.parseInput("1,500", locale: br), 1.5)
        XCTAssertEqual(Money.parseInput("1\u{00A0}234,56\u{00A0}zł", locale: pl), 1234.56)
        XCTAssertEqual(Money.parseInput("1\u{202F}234,56 zł", locale: pl), 1234.56)
        XCTAssertEqual(Money.parseInput("12,5", locale: pl), 12.5)
        XCTAssertEqual(Money.parseInput("0,005", locale: tr), 0.01)
    }

    /// Hedef pazarlarda tutar biçimi: "R$ 1.234,56", "1 234,56 zł", "£1,234.56", "₺1.234,56".
    func testHedefPazarlardaParaBicimi() {
        MoneyPreferences.hidden = false
        func plain(_ text: String) -> String {
            text.replacingOccurrences(of: "\u{00A0}", with: " ").replacingOccurrences(of: "\u{202F}", with: " ")
        }
        let br = plain(Money.format(1234.56, currency: .BRL, locale: AppCountry.BRAZIL.locale))
        XCTAssertTrue(br.contains("R$") && br.contains("1.234,56"), br)
        let pl = plain(Money.format(12345.67, currency: .PLN, locale: AppCountry.POLAND.locale))
        XCTAssertTrue(pl.contains("12 345,67") && pl.hasSuffix("zł"), pl)
        let uk = Money.format(1234.56, currency: .GBP, locale: AppCountry.UK.locale)
        XCTAssertEqual(uk, "£1,234.56")
        // Düzenleme alanına yazılan metin yine aynı ülke kuralıyla geri okunur.
        for country in [AppCountry.TURKEY, .BRAZIL, .POLAND, .UK, .USA] {
            let text = Money.inputText(1500, locale: country.locale)
            XCTAssertEqual(Money.parseInput(text, locale: country.locale), 1500, "\(country) \(text)")
            let decimal = Money.inputText(1234.5, locale: country.locale)
            XCTAssertEqual(Money.parseInput(decimal, locale: country.locale), 1234.5, "\(country) \(decimal)")
        }
    }

    /// Kullanıcı bildirimi: "60.000,00" yazınca alan "60000,00" gösteriyordu. Alan artık binlik ayraçlı kalır.
    func testTutarAlaniBinlikAyraciniKorur() {
        let tr = AppCountry.TURKEY.locale, us = AppCountry.USA.locale
        XCTAssertEqual(Money.moneyInputText(60_000, currency: .TRY, locale: tr), "60.000,00")
        XCTAssertEqual(Money.parseInput("60.000,00", locale: tr), 60_000)
        XCTAssertEqual(Money.moneyInputText(Money.parseInput("60.000,00", locale: tr)!, currency: .TRY, locale: tr), "60.000,00")
        XCTAssertEqual(Money.moneyInputText(60_000, currency: .USD, locale: us), "60,000.00")
        XCTAssertEqual(Money.moneyInputText(60_000, currency: .JPY, locale: AppCountry.JAPAN.locale), "60,000")
        XCTAssertEqual(Money.inputText(60_000, locale: tr), "60.000")
        XCTAssertEqual(Money.inputText(1234.5, locale: tr), "1.234,5")
        XCTAssertEqual(Money.parseInput("60\u{2019}000.50", locale: AppCountry.SWITZERLAND.locale), 60_000.5)
        XCTAssertEqual(Money.parseInput("60\u{2007}000,50", locale: AppCountry.FRANCE.locale), 60_000.5)
    }

    /// Her ülke ve para biriminde alana yazılan metin aynı tutara geri okunur.
    func testTutarAlaniTumUlkelerdeGeriOkunur() {
        let values: [Double] = [0.5, 1, 12.34, 999, 1_000, 1_500, 60_000, 1_234_567.89, 999_999_999.99]
        for country in AppCountry.allCases {
            for currency in AppCurrency.allCases {
                for value in values {
                    let expected = Money.roundToCurrency(value, currency)
                    guard expected > 0 else { continue }
                    let text = Money.moneyInputText(value, currency: currency, locale: country.locale)
                    XCTAssertEqual(Money.parseInput(text, locale: country.locale), expected, "\(country) \(currency) \(text)")
                    let loose = Money.inputText(value, locale: country.locale)
                    XCTAssertEqual(Money.parseInput(loose, locale: country.locale), Money.round(value), "\(country) \(loose)")
                }
            }
        }
    }

    func testTutarParaBirimiHanesineYuvarlanir() {
        XCTAssertEqual(Money.roundToCurrency(10.005, .TRY), 10.01)
        XCTAssertEqual(Money.roundToCurrency(1234.5, .JPY), 1235)
        XCTAssertEqual(Money.roundToCurrency(0.4, .KRW), 0)
    }

    func testCsvTutariUlkeAyraciyla() {
        let tr = BackupCodec.csvFormat(locale: AppCountry.TURKEY.locale)
        XCTAssertEqual(tr.delimiter, ";")
        XCTAssertEqual(BackupCodec.csvAmount(60_000, decimal: tr.decimal), "60000,00")
        let us = BackupCodec.csvFormat(locale: AppCountry.USA.locale)
        XCTAssertEqual(us.delimiter, ",")
        XCTAssertEqual(BackupCodec.csvAmount(1234.5, decimal: us.decimal), "1234.50")
        XCTAssertEqual(BackupCodec.csv(header: ["a", "b"], rows: [["x,y", "1"]], delimiter: ","), "a,b\n\"x,y\",1\n")
    }

    /// İngilizce arayüzde tarih/saat biçimi cihaz bölgesine uyar (İngiltere "16 Dec", ABD "Dec 16").
    func testArayuzYereliBolgeyiKorur() {
        XCTAssertEqual(L10n.localeIdentifier(language: "en", region: "GB"), "en_GB")
        XCTAssertEqual(L10n.localeIdentifier(language: "en", region: "US"), "en_US")
        XCTAssertEqual(L10n.localeIdentifier(language: "en", region: nil), "en")
        XCTAssertEqual(L10n.localeIdentifier(language: "pt-BR", region: "PT"), "pt-BR")
        XCTAssertEqual(L10n.localeIdentifier(language: "pl", region: "PL"), "pl_PL")
        XCTAssertEqual(L10n.localeIdentifier(language: "tr", region: "TR"), "tr_TR")
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: L10n.localeIdentifier(language: "en", region: "GB"))
        formatter.setLocalizedDateFormatFromTemplate("dMMM")
        let date = DateComponents(calendar: Calendar(identifier: .gregorian), year: 2026, month: 12, day: 16, hour: 12).date!
        XCTAssertTrue(formatter.string(from: date).hasPrefix("16"), formatter.string(from: date))
    }

    func testHedefPazarUlkeleriVarsayilanBirimVeYerel() {
        XCTAssertEqual(AppCountry.BRAZIL.defaultCurrency, .BRL)
        XCTAssertEqual(AppCountry.BRAZIL.localeTag, "pt-BR")
        XCTAssertEqual(AppCountry.POLAND.defaultCurrency, .PLN)
        XCTAssertEqual(AppCountry.POLAND.localeTag, "pl-PL")
        XCTAssertEqual(AppCountry.UK.defaultCurrency, .GBP)
        XCTAssertEqual(AppCountry.UK.localeTag, "en-GB")
        XCTAssertEqual(AppCountry.USA.defaultCurrency, .USD)
        XCTAssertEqual(AppCountry.TURKEY.defaultCurrency, .TRY)
        XCTAssertEqual(AppCountry.deviceDefault(regionCode: "BR"), .BRAZIL)
        XCTAssertEqual(AppCountry.deviceDefault(regionCode: "PL"), .POLAND)
        XCTAssertEqual(AppCountry.deviceDefault(regionCode: "GB"), .UK)
        XCTAssertEqual(AppCountry.deviceDefault(regionCode: "US"), .USA)
        XCTAssertEqual(AppCountry.deviceDefault(regionCode: "TR"), .TURKEY)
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
        // Desteklenmeyen vitrin (İzlanda; Arjantin Aralık 2026'da desteklenen ülkelere eklendi) atlanır,
        // cihaz bölgesine düşülür.
        XCTAssertEqual(AppCountry.firstLaunchGuess(storefront: "ISL", regionCode: "JP"), .JAPAN)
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

    func testYeniUlkelerinBolgeKoduTekVeParaBirimiListede() {
        let regions = AppCountry.allCases.map(\.regionCode)
        XCTAssertEqual(regions.count, Set(regions).count)
        for country in AppCountry.allCases {
            XCTAssertEqual(country.regionCode.count, 2, "\(country)")
            XCTAssertTrue(AppCurrency.byUsage.contains(country.defaultCurrency), "\(country)")
            XCTAssertLessThanOrEqual(country.localeTag.count, 8, "\(country)")
        }
        XCTAssertEqual(AppCountry.fromRegion("BG")?.defaultCurrency, .EUR)
        XCTAssertEqual(AppCountry.fromRegion("ID")?.defaultCurrency, .IDR)
        XCTAssertEqual(AppCountry.fromStorefront("MAC"), .MACAU)
        XCTAssertEqual(AppCurrency.IDR.fractionDigits, 0)
        XCTAssertEqual(AppCurrency.CLP.fractionDigits, 0)
    }
}
