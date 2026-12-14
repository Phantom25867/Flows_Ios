import Foundation

/// Yatırım (altın, gümüş, hisse, kripto) modeli ve portföy hesapları (Android `Investments.kt`).
/// Saf Swift tutulur ki Linux'ta da `swift test` ile doğrulanabilsin.
enum AssetKind: String, CaseIterable, Codable {
    case GOLD, SILVER, STOCK, CRYPTO

    static func fromStorage(_ value: String?) -> AssetKind { AssetKind(rawValue: value ?? "") ?? .STOCK }
}

/// Fiyatın alındığı kaynak; saklama adı enum adıdır.
enum PriceSource: String, CaseIterable, Codable {
    /// altinkaynak.com açık JSON akışı (Türkiye: gram, çeyrek, yarım, tam ...; TRY).
    case ALTINKAYNAK
    /// gold-api.com: ons altın/gümüş, istenen para biriminde.
    case GOLD_API
    /// Yahoo Finance grafik uç noktası: hisse, fon, ETF (hissenin kendi biriminde).
    /// Resmî olmayan bir kaynaktır; değiştirilebilsin diye bu enum'un arkasında tutulur.
    case YAHOO
    /// CoinGecko: kripto paralar, istenen para biriminde.
    case COINGECKO

    static func fromStorage(_ value: String?) -> PriceSource? { PriceSource(rawValue: value ?? "") }
}

/// Birim: gram, ons, adet (sikke/hisse) veya kripto birimi.
enum AssetUnit: String, CaseIterable, Codable {
    case GRAM, OUNCE, PIECE, SHARE, COIN

    static func fromStorage(_ value: String?) -> AssetUnit { AssetUnit(rawValue: value ?? "") ?? .PIECE }
}

/// Bir kaynaktan gelen güncel fiyat. `price` değerleme fiyatıdır (kuyumcuda alış); `ask` alım fiyatıdır (varsa).
struct Quote: Equatable, Codable, Sendable {
    var price: Double
    var currency: String
    var updatedAtMillis: Int64
    var changePercent: Double? = nil
    var ask: Double? = nil
}

enum TradeSide: String, Codable {
    case BUY, SELL

    static func fromStorage(_ value: String?) -> TradeSide { value == TradeSide.SELL.rawValue ? .SELL : .BUY }
}

struct TradeInfo: Equatable {
    let side: TradeSide
    let quantity: Double
    let unitPrice: Double
    let timestamp: Int64
}

/// Pozisyon: eldeki miktar, ortalama maliyet ve gerçekleşen kâr/zarar.
/// Ortalama maliyet yöntemi: satış ortalama maliyeti değiştirmez, kâr/zararı gerçekleştirir.
struct Position: Equatable {
    let quantity: Double
    let averageCost: Double
    let realizedProfit: Double

    /// Çok küçük artıklar (ör. 0,1 + 0,2 − 0,3) sıfır sayılır.
    static let epsilon = 1e-9

    var costBasis: Double { quantity * averageCost }
    func marketValue(_ price: Double) -> Double { quantity * price }
    func unrealizedProfit(_ price: Double) -> Double { marketValue(price) - costBasis }
    /// Maliyete göre kâr/zarar yüzdesi; maliyet yoksa nil.
    func unrealizedPercent(_ price: Double) -> Double? {
        costBasis > 0 ? unrealizedProfit(price) / costBasis * 100 : nil
    }

    static func of(_ trades: [TradeInfo]) -> Position {
        var quantity = 0.0
        var cost = 0.0
        var realized = 0.0
        // Kotlin sortedBy kararlıdır; aynı zamandaki işlemler giriş sırasını korur.
        let ordered = trades.enumerated().sorted { ($0.element.timestamp, $0.offset) < ($1.element.timestamp, $1.offset) }.map(\.element)
        for trade in ordered {
            guard trade.quantity.isFinite, trade.quantity > 0, trade.unitPrice.isFinite else { continue }
            switch trade.side {
            case .BUY:
                quantity += trade.quantity
                cost += trade.quantity * trade.unitPrice
            case .SELL:
                let sold = min(trade.quantity, quantity)
                guard sold > 0 else { continue }
                let average = quantity > 0 ? cost / quantity : 0
                realized += sold * (trade.unitPrice - average)
                quantity -= sold
                cost -= sold * average
                if quantity < epsilon {
                    quantity = 0
                    cost = 0
                }
            }
        }
        return Position(quantity: quantity, averageCost: quantity > 0 ? cost / quantity : 0, realizedProfit: realized)
    }
}

/// Seçilebilir hazır altın/gümüş ürünü. `code` kaynağın kodudur (altinkaynak "C" = çeyrek, gold-api "XAU").
/// `perUnitFactor` kaynak fiyatını ürün birimine çevirir (ons → gram için 1/31,1035).
struct MetalProduct: Equatable, Identifiable {
    let id: String
    let kind: AssetKind
    let source: PriceSource
    let code: String
    let unit: AssetUnit
    let nameKey: String
    var perUnitFactor: Double = 1
}

enum MetalCatalog {
    static let gramsPerTroyOunce = 31.1034768

    /// Türkiye: kuyumcu fiyatları (altinkaynak.com), TRY.
    private static let turkey: [MetalProduct] = [
        MetalProduct(id: "tr_gram", kind: .GOLD, source: .ALTINKAYNAK, code: "GA", unit: .GRAM, nameKey: "metal_gold_gram"),
        MetalProduct(id: "tr_quarter", kind: .GOLD, source: .ALTINKAYNAK, code: "C", unit: .PIECE, nameKey: "metal_gold_quarter"),
        MetalProduct(id: "tr_half", kind: .GOLD, source: .ALTINKAYNAK, code: "Y", unit: .PIECE, nameKey: "metal_gold_half"),
        MetalProduct(id: "tr_full", kind: .GOLD, source: .ALTINKAYNAK, code: "T", unit: .PIECE, nameKey: "metal_gold_full"),
        MetalProduct(id: "tr_ata", kind: .GOLD, source: .ALTINKAYNAK, code: "PA", unit: .PIECE, nameKey: "metal_gold_ata"),
        MetalProduct(id: "tr_ata5", kind: .GOLD, source: .ALTINKAYNAK, code: "A5", unit: .PIECE, nameKey: "metal_gold_ata5"),
        MetalProduct(id: "tr_gremse", kind: .GOLD, source: .ALTINKAYNAK, code: "G", unit: .PIECE, nameKey: "metal_gold_gremse"),
        MetalProduct(id: "tr_22k", kind: .GOLD, source: .ALTINKAYNAK, code: "PB", unit: .GRAM, nameKey: "metal_gold_22k"),
        MetalProduct(id: "tr_18k", kind: .GOLD, source: .ALTINKAYNAK, code: "18", unit: .GRAM, nameKey: "metal_gold_18k"),
        MetalProduct(id: "tr_14k", kind: .GOLD, source: .ALTINKAYNAK, code: "14", unit: .GRAM, nameKey: "metal_gold_14k"),
        MetalProduct(id: "tr_silver_gram", kind: .SILVER, source: .ALTINKAYNAK, code: "AG_T", unit: .GRAM, nameKey: "metal_silver_gram"),
    ]

    /// Dünya geneli: ons fiyatı (gold-api.com) kullanıcının para biriminde; gram = ons / 31,1035.
    private static let global: [MetalProduct] = [
        MetalProduct(id: "xau_gram", kind: .GOLD, source: .GOLD_API, code: "XAU", unit: .GRAM, nameKey: "metal_gold_gram", perUnitFactor: 1 / gramsPerTroyOunce),
        MetalProduct(id: "xau_ounce", kind: .GOLD, source: .GOLD_API, code: "XAU", unit: .OUNCE, nameKey: "metal_gold_ounce"),
        MetalProduct(id: "xag_gram", kind: .SILVER, source: .GOLD_API, code: "XAG", unit: .GRAM, nameKey: "metal_silver_gram", perUnitFactor: 1 / gramsPerTroyOunce),
        MetalProduct(id: "xag_ounce", kind: .SILVER, source: .GOLD_API, code: "XAG", unit: .OUNCE, nameKey: "metal_silver_ounce"),
    ]

    /// Ülkeye göre ürün listesi: Türkiye'de kuyumcu ürünleri önce, ardından ons fiyatları.
    static func forCountry(_ country: AppCountry) -> [MetalProduct] {
        country == .TURKEY ? turkey + global.filter { $0.unit == .OUNCE } : global
    }

    static func byId(_ id: String) -> MetalProduct? { (turkey + global).first { $0.id == id } }
}

/// Hisse aramasında ülkenin borsasına öncelik vermek için Yahoo sembol sonekleri. Boş sonek ABD borsalarıdır.
enum StockMarkets {
    static func suffixes(for country: AppCountry) -> [String] {
        switch country {
        case .TURKEY: return [".IS"]
        case .USA: return [""]
        case .UK: return [".L"]
        case .IRELAND: return [".IR", ".L"]
        case .CANADA: return [".TO", ".V"]
        case .AUSTRALIA: return [".AX"]
        case .NEW_ZEALAND: return [".NZ"]
        case .GERMANY: return [".DE", ".F"]
        case .AUSTRIA: return [".VI"]
        case .SWITZERLAND: return [".SW"]
        case .FRANCE: return [".PA"]
        case .BELGIUM: return [".BR"]
        case .NETHERLANDS: return [".AS"]
        case .ITALY: return [".MI"]
        case .SPAIN: return [".MC"]
        case .PORTUGAL: return [".LS"]
        case .BRAZIL: return [".SA"]
        case .MEXICO: return [".MX"]
        case .POLAND: return [".WA"]
        case .CZECHIA: return [".PR"]
        case .HUNGARY: return [".BD"]
        case .ROMANIA: return [".RO"]
        case .GREECE: return [".AT"]
        case .SWEDEN: return [".ST"]
        case .NORWAY: return [".OL"]
        case .DENMARK: return [".CO"]
        case .FINLAND: return [".HE"]
        case .JAPAN: return [".T"]
        case .SOUTH_KOREA: return [".KS", ".KQ"]
        case .CHINA: return [".SS", ".SZ"]
        case .HONG_KONG: return [".HK"]
        case .TAIWAN: return [".TW", ".TWO"]
        case .SINGAPORE: return [".SI"]
        case .INDIA: return [".NS", ".BO"]
        case .SOUTH_AFRICA: return [".JO"]
        default: return []
        }
    }

    /// Sembol ülkenin borsasında mı? ("" soneki noktasız ABD sembolü demektir.)
    static func isLocal(_ symbol: String, country: AppCountry) -> Bool {
        suffixes(for: country).contains { suffix in
            suffix.isEmpty ? !symbol.contains(".") : symbol.uppercased().hasSuffix(suffix.uppercased())
        }
    }

    /// Arama sonuçlarını sıralar: önce ülkenin borsası, sonra kaynağın sırası korunur.
    static func rank<T>(_ results: [T], country: AppCountry, symbol: (T) -> String) -> [T] {
        results.enumerated()
            .sorted { lhs, rhs in
                let l = isLocal(symbol(lhs.element), country: country) ? 0 : 1
                let r = isLocal(symbol(rhs.element), country: country) ? 0 : 1
                return (l, lhs.offset) < (r, rhs.offset)
            }
            .map(\.element)
    }
}

/// Varlığın fiyat kaynağındaki sembolü ve kaynak fiyatını varlık birimine çeviren çarpan.
struct PriceKey: Equatable {
    let source: PriceSource
    let symbol: String
    let factor: Double
}

/// Fiyatı istenen varlık. `currency` yalnızca gold-api ve CoinGecko için anlamlıdır.
struct PriceRequest: Hashable {
    let source: PriceSource
    let symbol: String
    let currency: String
}

enum InvestmentValuation {
    /// Katalog ürünlerinde (altın/gümüş) kaynak kodu ürün kimliğinden gelir; diğerlerinde sembolün kendisidir.
    static func priceKey(source: PriceSource, symbol: String) -> PriceKey {
        if let product = MetalCatalog.byId(symbol) {
            return PriceKey(source: product.source, symbol: product.code, factor: product.perUnitFactor)
        }
        return PriceKey(source: source, symbol: symbol, factor: 1)
    }

    /// Varlığın bir biriminin `currency` cinsinden değeri. `useAsk` alım ekranında kuyumcunun satış fiyatını önermek içindir.
    static func unitPrice(
        quote: Quote?,
        factor: Double,
        currency: String,
        useAsk: Bool = false,
        convert: (Double, String, String) -> Double?
    ) -> Double? {
        guard let quote else { return nil }
        let raw = (useAsk ? quote.ask ?? quote.price : quote.price) * factor
        return convert(raw, quote.currency, currency)
    }
}

/// Fiyat önbelleğindeki anahtar: altın/kripto için sembol, istenen para birimiyle birlikte saklanır ("GOLD_API:XAU/TRY").
enum QuoteKey {
    static func make(_ source: PriceSource, _ symbol: String, currency: String? = nil) -> String {
        if let currency, source == .GOLD_API || source == .COINGECKO {
            return "\(source.rawValue):\(symbol)/\(currency.uppercased())"
        }
        return "\(source.rawValue):\(symbol)"
    }

    /// Altın/kripto fiyatını `currency` cinsinden (yoksa USD) bulur; hisse kendi birimindedir.
    static func lookup(_ quotes: [String: Quote], source: PriceSource, symbol: String, currency: String) -> Quote? {
        quotes[make(source, symbol, currency: currency)]
            ?? quotes[make(source, symbol, currency: "USD")]
            ?? quotes[make(source, symbol)]
    }
}

// MARK: - Portföy

/// Portföy hesabına giren varlık bilgisi (SwiftData kaydından bağımsız).
struct AssetInfo: Equatable {
    let id: String
    let kind: AssetKind
    let source: PriceSource
    let symbol: String
    let currencyCode: String
}

struct TradeRecordInfo: Equatable {
    let id: String
    let assetId: String
    let side: TradeSide
    let quantity: Double
    let unitPrice: Double
    let timestamp: Int64
    let accountId: String?
    let cashAmount: Double?
}

/// Ekranda gösterilen varlık: pozisyon, güncel birim fiyat (varlık biriminde) ve ana birimdeki değer.
struct Holding: Equatable {
    let asset: AssetInfo
    let trades: [TradeRecordInfo]
    let position: Position
    let unitPrice: Double?
    let changePercent: Double?
    let updatedAt: Int64?
    let valueMain: Double?
    let profitMain: Double?

    var value: Double? { unitPrice.map { position.marketValue($0) } }
    var profit: Double? { unitPrice.map { position.unrealizedProfit($0) } }
    var profitPercent: Double? { unitPrice.flatMap { position.unrealizedPercent($0) } }
    var isOpen: Bool { position.quantity > 0 }
}

/// Portföy özeti (ana birimde). `approximate`: bazı varlıkların fiyatı veya kuru yok.
struct PortfolioSummary: Equatable {
    let total: Double
    let profit: Double
    let cost: Double
    let count: Int
    let approximate: Bool

    var profitPercent: Double? { cost > 0 ? profit / cost * 100 : nil }
    static let empty = PortfolioSummary(total: 0, profit: 0, cost: 0, count: 0, approximate: false)
}

enum Portfolio {
    static func converter(_ rates: ExchangeRates?) -> (Double, String, String) -> Double? {
        { amount, from, to in
            from.caseInsensitiveCompare(to) == .orderedSame ? amount : rates?.convert(amount, from: from, to: to)
        }
    }

    static func quote(for asset: AssetInfo, currency: String, quotes: [String: Quote]) -> Quote? {
        let key = InvestmentValuation.priceKey(source: asset.source, symbol: asset.symbol)
        return QuoteKey.lookup(quotes, source: key.source, symbol: key.symbol, currency: currency)
    }

    static func unitPrice(for asset: AssetInfo, currency: String, quotes: [String: Quote], rates: ExchangeRates?, useAsk: Bool = false) -> Double? {
        guard !currency.isEmpty else { return nil }
        let key = InvestmentValuation.priceKey(source: asset.source, symbol: asset.symbol)
        return InvestmentValuation.unitPrice(quote: quote(for: asset, currency: currency, quotes: quotes), factor: key.factor,
                                             currency: currency, useAsk: useAsk, convert: converter(rates))
    }

    static func holdings(assets: [AssetInfo], trades: [TradeRecordInfo], quotes: [String: Quote],
                         rates: ExchangeRates?, mainCode: String) -> [Holding] {
        let byAsset = Dictionary(grouping: trades, by: \.assetId)
        let convert = converter(rates)
        return assets.map { asset in
            let assetTrades = (byAsset[asset.id] ?? []).sorted { $0.timestamp < $1.timestamp }
            let position = Position.of(assetTrades.map {
                TradeInfo(side: $0.side, quantity: $0.quantity, unitPrice: $0.unitPrice, timestamp: $0.timestamp)
            })
            let currentQuote = quote(for: asset, currency: asset.currencyCode, quotes: quotes)
            let price = unitPrice(for: asset, currency: asset.currencyCode, quotes: quotes, rates: rates)
            return Holding(
                asset: asset,
                trades: assetTrades,
                position: position,
                unitPrice: price,
                changePercent: currentQuote?.changePercent,
                updatedAt: currentQuote?.updatedAtMillis,
                valueMain: price.flatMap { convert(position.marketValue($0), asset.currencyCode, mainCode) },
                profitMain: price.flatMap { convert(position.unrealizedProfit($0), asset.currencyCode, mainCode) }
            )
        }
    }

    static func summarize(_ holdings: [Holding]) -> PortfolioSummary {
        let open = holdings.filter(\.isOpen)
        var total = 0.0
        var profit = 0.0
        var approximate = false
        for holding in open {
            if holding.valueMain == nil || holding.profitMain == nil { approximate = true }
            total += holding.valueMain ?? 0
            profit += holding.profitMain ?? 0
        }
        return PortfolioSummary(total: total, profit: profit, cost: total - profit, count: open.count, approximate: approximate)
    }

    /// Alım/satımların hesap bakiyelerine etkisi: alım hesaptan çıkar, satış hesaba girer.
    /// Yalnızca bakiye hesabında kullanılır; bütçe ve raporlarda gelir/gider sayılmaz.
    static func tradeMovements(_ trades: [TradeRecordInfo], accountCurrencies: [String: String]) -> [AccountMovement] {
        trades.compactMap { trade in
            guard let accountId = trade.accountId, let cash = trade.cashAmount,
                  let currency = accountCurrencies[accountId] else { return nil }
            return AccountMovement(accountId: accountId, type: trade.side == .SELL ? .INCOME : .EXPENSE,
                                   amount: cash, currencyCode: currency)
        }
    }
}

// MARK: - Fiyat kaynağı yanıtları

/// Arama sonucu (hisse veya kripto).
struct AssetSearchResult: Equatable, Identifiable, Sendable {
    let symbol: String
    let name: String
    var exchange: String = ""
    var type: String = ""
    var id: String { symbol }
}

/// Fiyat kaynaklarının yanıtlarını çözer (Android `PriceParsers`). Bozuk yanıtta boş sonuç döner.
enum PriceParsers {
    private static func json(_ data: Data) -> Any? { try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) }

    private static func number(_ value: Any?) -> Double? {
        guard let n = value as? NSNumber else { return nil }
        let d = n.doubleValue
        return d.isFinite ? d : nil
    }

    private static func int64(_ value: Any?) -> Int64? { (value as? NSNumber)?.int64Value }

    /// Türkçe biçimli sayı: binlik ayırıcı nokta, ondalık virgül ("6.152" = 6152, "17.228,71" = 17228,71).
    static func parseTurkishNumber(_ raw: String?) -> Double? {
        guard let text = raw?.trimmingCharacters(in: .whitespaces), !text.isEmpty else { return nil }
        let normalized = text.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: ".")
        guard let value = Double(normalized), value.isFinite, value > 0 else { return nil }
        return value
    }

    /// altinkaynak.com /public/Gold: [{"Alis":"6.152","Satis":"6.234","Kod":"GA",...}]. "XAUUSD" USD, diğerleri TRY.
    static func altinkaynak(_ data: Data, now: Int64) -> [String: Quote] {
        guard let array = json(data) as? [Any] else { return [:] }
        var result: [String: Quote] = [:]
        for item in array {
            guard let obj = item as? [String: Any],
                  let code = (obj["Kod"] as? String)?.trimmingCharacters(in: .whitespaces), !code.isEmpty,
                  let bid = parseTurkishNumber(obj["Alis"] as? String) else { continue }
            result[code] = Quote(price: bid, currency: code == "XAUUSD" ? "USD" : "TRY", updatedAtMillis: now,
                                 ask: parseTurkishNumber(obj["Satis"] as? String))
        }
        return result
    }

    /// gold-api.com /price/XAU/EUR: {"currency":"EUR","price":3457.16,"symbol":"XAU"}
    static func goldApi(_ data: Data, now: Int64) -> Quote? {
        guard let obj = json(data) as? [String: Any],
              let price = number(obj["price"]), price > 0,
              let currency = (obj["currency"] as? String)?.uppercased() else { return nil }
        return Quote(price: price, currency: currency, updatedAtMillis: now)
    }

    /// CoinGecko /simple/price: {"bitcoin":{"try":2453049,"try_24h_change":0.34,"usd":47938}}
    /// İlk bulunan tercih edilen birim kullanılır (`currencies` sırasıyla).
    static func coinGeckoPrices(_ data: Data, currencies: [String], now: Int64) -> [String: Quote] {
        guard let root = json(data) as? [String: Any] else { return [:] }
        var result: [String: Quote] = [:]
        for (id, value) in root {
            guard let obj = value as? [String: Any] else { continue }
            for currency in currencies {
                let key = currency.lowercased()
                guard let price = number(obj[key]), price > 0 else { continue }
                result[id] = Quote(price: price, currency: currency.uppercased(), updatedAtMillis: now,
                                   changePercent: number(obj["\(key)_24h_change"]))
                break
            }
        }
        return result
    }

    /// CoinGecko /search?query=: {"coins":[{"id":"solana","name":"Solana","symbol":"SOL"}]}
    static func coinGeckoSearch(_ data: Data) -> [AssetSearchResult] {
        guard let root = json(data) as? [String: Any], let coins = root["coins"] as? [Any] else { return [] }
        return coins.compactMap { item in
            guard let obj = item as? [String: Any], let id = obj["id"] as? String else { return nil }
            return AssetSearchResult(symbol: id, name: obj["name"] as? String ?? id,
                                     exchange: (obj["symbol"] as? String)?.uppercased() ?? "", type: "CRYPTO")
        }
    }

    /// Yahoo /v8/finance/chart/{sembol}: {"chart":{"result":[{"meta":{"currency":"TRY","regularMarketPrice":334.0,...}}]}}
    /// Değişim yüzdesi meta'da yoksa önceki kapanıştan hesaplanır. GBp/ZAc ana birime çevrilir.
    static func yahooChart(_ data: Data, now: Int64) -> Quote? {
        guard let root = json(data) as? [String: Any],
              let chart = root["chart"] as? [String: Any],
              let results = chart["result"] as? [Any],
              let first = results.first as? [String: Any],
              let meta = first["meta"] as? [String: Any],
              let price = number(meta["regularMarketPrice"]), price > 0,
              let rawCurrency = meta["currency"] as? String else { return nil }
        let currency: String
        let divisor: Double
        switch rawCurrency {
        case "GBp", "GBX": (currency, divisor) = ("GBP", 100)
        case "ZAc", "ZAC": (currency, divisor) = ("ZAR", 100)
        default: (currency, divisor) = (rawCurrency.uppercased(), 1)
        }
        let previous = number(meta["chartPreviousClose"]) ?? number(meta["previousClose"])
        var change = number(meta["regularMarketChangePercent"])
        if change == nil, let previous, previous > 0 { change = (price - previous) / previous * 100 }
        let time = int64(meta["regularMarketTime"]).map { $0 * 1000 } ?? now
        return Quote(price: price / divisor, currency: currency, updatedAtMillis: min(time, now), changePercent: change)
    }

    /// Yahoo /v1/finance/search: {"quotes":[{"symbol":"THYAO.IS","shortname":"...","exchange":"IST","quoteType":"EQUITY"}]}
    static func yahooSearch(_ data: Data) -> [AssetSearchResult] {
        guard let root = json(data) as? [String: Any], let quotes = root["quotes"] as? [Any] else { return [] }
        let allowed: Set<String> = ["EQUITY", "ETF", "MUTUALFUND", "INDEX"]
        return quotes.compactMap { item in
            guard let obj = item as? [String: Any], let symbol = obj["symbol"] as? String else { return nil }
            let type = obj["quoteType"] as? String ?? ""
            guard allowed.contains(type) else { return nil }
            let name = (obj["longname"] as? String ?? obj["shortname"] as? String ?? symbol).trimmingCharacters(in: .whitespaces)
            return AssetSearchResult(symbol: symbol, name: name,
                                     exchange: obj["exchDisp"] as? String ?? obj["exchange"] as? String ?? "", type: type)
        }
    }
}

extension AssetUnit {
    /// Miktar alanında birimin gösterimi (kripto biriminde boş).
    var labelKey: String? {
        switch self {
        case .GRAM: return "inv_unit_gram"
        case .OUNCE: return "inv_unit_ounce"
        case .PIECE, .SHARE: return "inv_unit_piece"
        case .COIN: return nil
        }
    }
}

/// Miktar/fiyat girişi: virgül veya nokta ondalık; 8 ondalığa kadar (kripto için). Sıfır ve eksi kabul edilmez.
func parseDecimalInput(_ raw: String) -> Double? {
    let cleaned = raw.trimmingCharacters(in: .whitespaces)
        .replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "\u{00A0}", with: "")
    guard !cleaned.isEmpty else { return nil }
    let normalized: String
    if cleaned.contains(","), cleaned.contains(".") {
        let lastComma = cleaned.range(of: ",", options: .backwards)!.lowerBound
        let lastDot = cleaned.range(of: ".", options: .backwards)!.lowerBound
        normalized = lastComma > lastDot
            ? cleaned.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: ".")
            : cleaned.replacingOccurrences(of: ",", with: "")
    } else {
        normalized = cleaned.replacingOccurrences(of: ",", with: ".")
    }
    guard normalized.allSatisfy({ $0.isNumber || $0 == "." }), normalized.filter({ $0 == "." }).count <= 1,
          let decimal = Decimal(string: normalized, locale: Locale(identifier: "en_US_POSIX")), decimal > 0 else { return nil }
    var value = decimal
    var rounded = Decimal()
    NSDecimalRound(&rounded, &value, 8, .plain)
    // NSDecimalNumber.doubleValue küçük sayılarda kayıp verir; metin üzerinden çevrilir.
    guard let result = Double(rounded.description) else { return nil }
    return result.isFinite && result > 0 ? result : nil
}

/// Kaydedilmemiş (ya da kaydedilmiş) varlığın tanımı: ekleme ekranında seçilir, ilk alımla saklanır.
struct AssetDraft: Equatable, Identifiable {
    var id: String { "\(source.rawValue):\(symbol):\(currencyCode)" }
    let kind: AssetKind
    let source: PriceSource
    let symbol: String
    /// Altın ürünlerinde boştur (ad arayüz dilinde çözülür); hisse/kriptoda kaynaktan gelen addır.
    let name: String
    let unit: AssetUnit
    /// Hissede ilk fiyatla öğrenilene kadar boş olabilir (THYAO.IS → TRY, AAPL → USD).
    var currencyCode: String

    var info: AssetInfo { AssetInfo(id: id, kind: kind, source: source, symbol: symbol, currencyCode: currencyCode) }

    func priceRequest(fallbackCurrency: String) -> PriceRequest {
        let key = InvestmentValuation.priceKey(source: source, symbol: symbol)
        return PriceRequest(source: key.source, symbol: key.symbol, currency: currencyCode.isEmpty ? fallbackCurrency : currencyCode)
    }

    /// Katalog ürünü: kuyumcu fiyatları TRY, ons fiyatları kullanıcının ana biriminde istenir.
    static func metal(_ product: MetalProduct, mainCode: String) -> AssetDraft {
        AssetDraft(kind: product.kind, source: product.source, symbol: product.id, name: "", unit: product.unit,
                   currencyCode: product.source == .ALTINKAYNAK ? "TRY" : mainCode)
    }

    static func stock(_ result: AssetSearchResult) -> AssetDraft {
        AssetDraft(kind: .STOCK, source: .YAHOO, symbol: result.symbol, name: result.name, unit: .SHARE, currencyCode: "")
    }

    static func crypto(_ result: AssetSearchResult, mainCode: String) -> AssetDraft {
        AssetDraft(kind: .CRYPTO, source: .COINGECKO, symbol: result.symbol, name: result.name, unit: .COIN, currencyCode: mainCode)
    }

    /// Arama kutusu boşken gösterilen yaygın kripto paralar.
    static let popularCrypto: [AssetSearchResult] = [
        AssetSearchResult(symbol: "bitcoin", name: "Bitcoin", exchange: "BTC"),
        AssetSearchResult(symbol: "ethereum", name: "Ethereum", exchange: "ETH"),
        AssetSearchResult(symbol: "tether", name: "Tether", exchange: "USDT"),
        AssetSearchResult(symbol: "binancecoin", name: "BNB", exchange: "BNB"),
        AssetSearchResult(symbol: "solana", name: "Solana", exchange: "SOL"),
        AssetSearchResult(symbol: "ripple", name: "XRP", exchange: "XRP"),
        AssetSearchResult(symbol: "cardano", name: "Cardano", exchange: "ADA"),
        AssetSearchResult(symbol: "dogecoin", name: "Dogecoin", exchange: "DOGE"),
    ]
}
