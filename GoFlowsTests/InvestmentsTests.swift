import XCTest
@testable import GoFlows

// Android `InvestmentsTest` testlerinin Swift karşılıkları.

final class InvestmentsTests: XCTestCase {
    private let now: Int64 = 1_800_000_000_000

    private func data(_ text: String) -> Data { Data(text.utf8) }

    func testTurkceSayiBicimiCozulur() {
        XCTAssertEqual(PriceParsers.parseTurkishNumber("6.152"), 6152)
        XCTAssertEqual(PriceParsers.parseTurkishNumber("3.071.850"), 3_071_850)
        XCTAssertEqual(PriceParsers.parseTurkishNumber("17.228,71")!, 17_228.71, accuracy: 0.001)
        XCTAssertEqual(PriceParsers.parseTurkishNumber("67,49")!, 67.49, accuracy: 0.001)
        XCTAssertNil(PriceParsers.parseTurkishNumber(""))
    }

    func testAltinkaynakYanitiAlisVeSatisIleCozulur() {
        let raw = """
        [{"Alis":"6.152","Satis":"6.234","Kod":"GA","Aciklama":"Gram Altın "},
         {"Alis":"10.037","Satis":"10.320","Kod":"C","Aciklama":"Çeyrek"},
         {"Alis":"3.720,43","Satis":"3.720,43","Kod":"XAUUSD","Aciklama":"ONS"},
         {"Alis":"","Satis":"1","Kod":"BOZUK"}]
        """
        let quotes = PriceParsers.altinkaynak(data(raw), now: now)
        XCTAssertEqual(quotes["GA"]?.price, 6152)
        XCTAssertEqual(quotes["GA"]?.ask, 6234)
        XCTAssertEqual(quotes["C"]?.currency, "TRY")
        XCTAssertEqual(quotes["XAUUSD"]?.currency, "USD")
        XCTAssertEqual(quotes["XAUUSD"]!.price, 3720.43, accuracy: 0.001)
        XCTAssertNil(quotes["BOZUK"])
    }

    func testBozukYanitBosSonucVerir() {
        XCTAssertTrue(PriceParsers.altinkaynak(data("<html>"), now: now).isEmpty)
        XCTAssertNil(PriceParsers.goldApi(data("{}"), now: now))
        XCTAssertNil(PriceParsers.yahooChart(data(#"{"chart":{"result":null}}"#), now: now))
    }

    func testGoldApiIstenenBirimdeOnsFiyatiVerir() {
        let quote = PriceParsers.goldApi(data(#"{"currency":"EUR","price":3457.16,"symbol":"XAU"}"#), now: now)!
        XCTAssertEqual(quote.currency, "EUR")
        XCTAssertEqual(quote.price, 3457.16, accuracy: 0.001)
    }

    func testCoinGeckoTercihEdilenBirimiVeDegisimiAlir() {
        let raw = #"{"bitcoin":{"try":2453049,"try_24h_change":0.35,"usd":47938},"ethereum":{"usd":1475.86}}"#
        let quotes = PriceParsers.coinGeckoPrices(data(raw), currencies: ["TRY", "USD"], now: now)
        XCTAssertEqual(quotes["bitcoin"]?.currency, "TRY")
        XCTAssertEqual(quotes["bitcoin"]!.changePercent!, 0.35, accuracy: 0.0001)
        XCTAssertEqual(quotes["ethereum"]?.currency, "USD")
    }

    func testYahooGrafikYanitiVeLondraPenisiCozulur() {
        let ist = PriceParsers.yahooChart(data(#"{"chart":{"result":[{"meta":{"currency":"TRY","symbol":"THYAO.IS","regularMarketPrice":334.0,"chartPreviousClose":330.0,"regularMarketTime":1797001793}}]}}"#), now: now)!
        XCTAssertEqual(ist.currency, "TRY")
        XCTAssertEqual(ist.price, 334)
        XCTAssertEqual(ist.changePercent!, 1.2121, accuracy: 0.001)
        XCTAssertEqual(ist.updatedAtMillis, 1_797_001_793_000)

        let lon = PriceParsers.yahooChart(data(#"{"chart":{"result":[{"meta":{"currency":"GBp","regularMarketPrice":115.5,"regularMarketChangePercent":3.68}}]}}"#), now: now)!
        XCTAssertEqual(lon.currency, "GBP")
        XCTAssertEqual(lon.price, 1.155, accuracy: 0.0001)
        XCTAssertEqual(lon.changePercent!, 3.68, accuracy: 0.0001)
    }

    func testYahooAramasiYalnizMenkulKiymetleriDondurur() {
        let raw = """
        {"quotes":[
         {"symbol":"THYAO.IS","shortname":"TURK HAVA YOLLARI","exchange":"IST","quoteType":"EQUITY"},
         {"symbol":"TRY=X","shortname":"USD/TRY","quoteType":"CURRENCY"},
         {"symbol":"TKHVY","shortname":"Turk Hava Yollari AO","exchange":"PNK","quoteType":"EQUITY"}]}
        """
        XCTAssertEqual(PriceParsers.yahooSearch(data(raw)).map(\.symbol), ["THYAO.IS", "TKHVY"])
    }

    func testAramaUlkeninBorsasiniOneAlir() {
        let symbols = ["TU5A.F", "TKHVY", "THYAO.IS"]
        XCTAssertEqual(StockMarkets.rank(symbols, country: .TURKEY) { $0 }.first, "THYAO.IS")
        XCTAssertEqual(StockMarkets.rank(symbols, country: .USA) { $0 }.first, "TKHVY")
        XCTAssertEqual(StockMarkets.rank(symbols, country: .GERMANY) { $0 }.first, "TU5A.F")
    }

    func testOrtalamaMaliyetVeGerceklesenKarHesaplanir() {
        let position = Position.of([
            TradeInfo(side: .BUY, quantity: 10, unitPrice: 100, timestamp: 1),
            TradeInfo(side: .BUY, quantity: 10, unitPrice: 200, timestamp: 2),
            TradeInfo(side: .SELL, quantity: 5, unitPrice: 300, timestamp: 3),
        ])
        XCTAssertEqual(position.quantity, 15, accuracy: 1e-9)
        XCTAssertEqual(position.averageCost, 150, accuracy: 1e-9)
        XCTAssertEqual(position.realizedProfit, 750, accuracy: 1e-9)
        XCTAssertEqual(position.unrealizedProfit(200), 750, accuracy: 1e-9)
        XCTAssertEqual(position.unrealizedPercent(200)!, 33.333, accuracy: 0.001)
    }

    func testEldekindenFazlaSatisSinirlanirVePozisyonKapanir() {
        let position = Position.of([
            TradeInfo(side: .BUY, quantity: 0.1, unitPrice: 50, timestamp: 1),
            TradeInfo(side: .BUY, quantity: 0.2, unitPrice: 50, timestamp: 2),
            TradeInfo(side: .SELL, quantity: 0.3, unitPrice: 60, timestamp: 3),
            TradeInfo(side: .SELL, quantity: 1.0, unitPrice: 60, timestamp: 4),
        ])
        XCTAssertEqual(position.quantity, 0)
        XCTAssertEqual(position.realizedProfit, 3, accuracy: 1e-9)
        XCTAssertNil(position.unrealizedPercent(70))
    }

    func testAltinKataloguUlkeyeGoreDegisir() {
        let turkey = MetalCatalog.forCountry(.TURKEY)
        XCTAssertTrue(turkey.contains { $0.code == "C" && $0.source == .ALTINKAYNAK })
        let germany = MetalCatalog.forCountry(.GERMANY)
        XCTAssertTrue(germany.allSatisfy { $0.source == .GOLD_API })
        let gram = germany.first { $0.id == "xau_gram" }!
        XCTAssertEqual(31.1034768 * gram.perUnitFactor, 1, accuracy: 1e-9)
    }

    func testOnbellekGidisDonusKorunur() throws {
        let quotes = ["YAHOO:AAPL": Quote(price: 338.65, currency: "USD", updatedAtMillis: now, changePercent: 1.2),
                      "ALTINKAYNAK:C": Quote(price: 10037, currency: "TRY", updatedAtMillis: now, ask: 10320)]
        let decoded = try JSONDecoder().decode([String: Quote].self, from: JSONEncoder().encode(quotes))
        XCTAssertEqual(decoded, quotes)
    }

    func testKatalogUrunuKaynakKodunaVeCarpanaCevrilir() {
        XCTAssertEqual(InvestmentValuation.priceKey(source: .ALTINKAYNAK, symbol: "tr_quarter"),
                       PriceKey(source: .ALTINKAYNAK, symbol: "C", factor: 1))
        XCTAssertEqual(InvestmentValuation.priceKey(source: .YAHOO, symbol: "AAPL"),
                       PriceKey(source: .YAHOO, symbol: "AAPL", factor: 1))
    }

    func testBirimFiyatKurVeCarpanlaHesaplanir() {
        let ounce = Quote(price: 3110.34768, currency: "USD", updatedAtMillis: now)
        let convert: (Double, String, String) -> Double? = { amount, from, to in
            if from == to { return amount }
            if from == "USD" && to == "TRY" { return amount * 40 }
            return nil
        }
        let gram = InvestmentValuation.unitPrice(quote: ounce, factor: 1 / MetalCatalog.gramsPerTroyOunce, currency: "TRY", convert: convert)!
        XCTAssertEqual(gram, 4000, accuracy: 1e-6)
        XCTAssertNil(InvestmentValuation.unitPrice(quote: ounce, factor: 1, currency: "EUR", convert: convert))
        let coin = Quote(price: 10037, currency: "TRY", updatedAtMillis: now, ask: 10320)
        XCTAssertEqual(InvestmentValuation.unitPrice(quote: coin, factor: 1, currency: "TRY", useAsk: true, convert: convert), 10320)
    }

    func testPortfoyOzetiVeHesapHareketleri() {
        let asset = AssetInfo(id: "a1", kind: .GOLD, source: .ALTINKAYNAK, symbol: "tr_quarter", currencyCode: "TRY")
        let trades = [
            TradeRecordInfo(id: "t1", assetId: "a1", side: .BUY, quantity: 2, unitPrice: 9000, timestamp: 1, accountId: "default", cashAmount: 18000),
            TradeRecordInfo(id: "t2", assetId: "a1", side: .SELL, quantity: 1, unitPrice: 11000, timestamp: 2, accountId: "default", cashAmount: 11000),
        ]
        let quotes = ["ALTINKAYNAK:C": Quote(price: 10000, currency: "TRY", updatedAtMillis: now, ask: 10300)]
        let holdings = Portfolio.holdings(assets: [asset], trades: trades, quotes: quotes, rates: nil, mainCode: "TRY")
        let summary = Portfolio.summarize(holdings)
        XCTAssertEqual(summary.total, 10000)
        XCTAssertEqual(summary.profit, 1000)
        XCTAssertEqual(summary.count, 1)
        XCTAssertFalse(summary.approximate)

        // Kur yoksa ana birim USD iken değer tahminidir.
        XCTAssertTrue(Portfolio.summarize(Portfolio.holdings(assets: [asset], trades: trades, quotes: quotes, rates: nil, mainCode: "USD")).approximate)

        let movements = Portfolio.tradeMovements(trades, accountCurrencies: ["default": "TRY"])
        XCTAssertEqual(movements.map(\.type), [.EXPENSE, .INCOME])
        XCTAssertEqual(movements.map(\.amount), [18000, 11000])
    }

    func testOndalikGirisiCozulur() {
        XCTAssertEqual(parseDecimalInput("0,00351234"), 0.00351234)
        XCTAssertEqual(parseDecimalInput("1.250,5"), 1250.5)
        XCTAssertEqual(parseDecimalInput("1,250.5"), 1250.5)
        XCTAssertEqual(parseDecimalInput("12.5"), 12.5)
        XCTAssertNil(parseDecimalInput("0"))
        XCTAssertNil(parseDecimalInput("-3"))
        XCTAssertNil(parseDecimalInput("abc"))
    }

    func testMiktarGirisiTutarAlanininYerelKuraliylaCozulur() {
        let tr = Locale(identifier: "tr_TR")
        let us = Locale(identifier: "en_US")
        // Ondalık ayracı virgül olan yerelde nokta + tam 3 rakam binliktir.
        XCTAssertEqual(parseDecimalInput("1.000", locale: tr), 1000)
        XCTAssertEqual(parseDecimalInput("12.500", locale: tr), 12500)
        XCTAssertEqual(parseDecimalInput("1.5", locale: tr), 1.5)
        XCTAssertEqual(parseDecimalInput("0.001", locale: tr), 0.001)
        XCTAssertEqual(parseDecimalInput("1,000", locale: tr), 1)
        XCTAssertEqual(parseDecimalInput("1.000", locale: us), 1)
        XCTAssertEqual(parseDecimalInput("1,000", locale: us), 1000)
        // Kripto miktarı: 8 ondalığa kadar korunur, fazlası yuvarlanır.
        XCTAssertEqual(parseDecimalInput("0,12345678", locale: tr), 0.12345678)
        XCTAssertEqual(parseDecimalInput("0.12345678", locale: us), 0.12345678)
        XCTAssertEqual(parseDecimalInput("0,123456789", locale: tr), 0.12345679)
        XCTAssertNil(parseDecimalInput("0,000000001", locale: tr))
        XCTAssertNil(parseDecimalInput("0", locale: tr))
        XCTAssertNil(parseDecimalInput("", locale: us))
    }
}
