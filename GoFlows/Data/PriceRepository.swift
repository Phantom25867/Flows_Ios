import Foundation
import Observation

/// Yatırım fiyatlarını ücretsiz, anahtarsız kaynaklardan indirir ve cihazda saklar (Android `PriceRepository`):
/// altinkaynak.com (Türkiye kuyumcu fiyatları), gold-api.com (ons), CoinGecko (kripto), Yahoo Finance (hisse, fon, ETF).
/// İsteklerde kullanıcıya ait bilgi gönderilmez; yalnızca sembol ve para birimi gider.
@MainActor
@Observable
final class PriceRepository {
    static let shared = PriceRepository()
    static let sourcesText = "Altınkaynak · gold-api.com · CoinGecko · Yahoo Finance"

    private static let cacheKey = "goflows_prices.quotes_json"
    private static let maxAgeMillis: Int64 = 15 * 60 * 1000

    /// "KAYNAK:SEMBOL" (altın/kripto için "KAYNAK:SEMBOL/BİRİM") anahtarlı fiyatlar.
    private(set) var quotes: [String: Quote] = [:]
    private(set) var isRefreshing = false
    /// Son yenilemede en az bir kaynak başarısız olduysa true (eski fiyatlar kullanılır).
    private(set) var lastRefreshFailed = false
    private(set) var lastRefreshMillis: Int64 = 0

    private var cacheLoaded = false
    private var running: Task<Bool, Never>?

    private init() {}

    func loadCached() {
        guard !cacheLoaded else { return }
        cacheLoaded = true
        guard let data = UserDefaults.standard.data(forKey: Self.cacheKey),
              let decoded = try? JSONDecoder().decode([String: Quote].self, from: data) else { return }
        quotes.merge(decoded) { current, _ in current }
    }

    func quote(source: PriceSource, symbol: String, currency: String) -> Quote? {
        QuoteKey.lookup(quotes, source: source, symbol: symbol, currency: currency)
    }

    /// Fiyatları yeniler. `force` değilse son 15 dakikada alınmış fiyatlar tekrar indirilmez.
    /// Kaynaklar paralel sorgulanır; biri başarısız olsa da diğerleri güncellenir.
    @discardableResult
    func refresh(_ requests: [PriceRequest], force: Bool = false) async -> Bool {
        // Aynı anda tek yenileme çalışır (Android'deki Mutex).
        // Önceki yenileme bitene kadar beklenir; ardından (önbellek tazeyse) yeni istek hızla döner.
        let previous = running
        let task = Task {
            _ = await previous?.value
            return await performRefresh(requests, force: force)
        }
        running = task
        let result = await task.value
        if running == task { running = nil }
        return result
    }

    private func performRefresh(_ requests: [PriceRequest], force: Bool) async -> Bool {
        loadCached()
        guard !requests.isEmpty else { return true }
        let now = Int64.nowMillis
        let pending = Array(Set(requests)).filter { request in
            // Birimi desteklenmeyen kaynakta USD fiyatı da geçerli sayılır (kurla çevrilir).
            guard !force, let quote = quote(source: request.source, symbol: request.symbol, currency: request.currency) else { return true }
            return now - quote.updatedAtMillis > Self.maxAgeMillis || quote.updatedAtMillis > now
        }
        guard !pending.isEmpty else { return true }
        isRefreshing = true
        defer { isRefreshing = false }

        // altinkaynak ve Yahoo birimden bağımsızdır; gold-api ve CoinGecko birim başına sorgulanır.
        struct Group: Hashable { let source: PriceSource; let currency: String }
        let groups = Dictionary(grouping: pending) { request in
            Group(source: request.source,
                  currency: request.source == .GOLD_API || request.source == .COINGECKO ? request.currency.uppercased() : "USD")
        }
        let results = await withTaskGroup(of: [String: Quote]?.self) { group in
            for (key, items) in groups {
                let symbols = Array(Set(items.map(\.symbol))).sorted()
                group.addTask { try? await Self.fetch(key.source, symbols: symbols, currency: key.currency, now: now) }
            }
            var collected: [[String: Quote]?] = []
            for await result in group { collected.append(result) }
            return collected
        }
        var allOk = true
        for result in results {
            if let result { quotes.merge(result) { _, new in new } } else { allOk = false }
        }
        if let data = try? JSONEncoder().encode(quotes) { UserDefaults.standard.set(data, forKey: Self.cacheKey) }
        lastRefreshMillis = now
        lastRefreshFailed = !allOk
        return allOk
    }

    private nonisolated static func fetch(_ source: PriceSource, symbols: [String], currency: String, now: Int64) async throws -> [String: Quote] {
        switch source {
        case .ALTINKAYNAK:
            let all = PriceParsers.altinkaynak(try await download("https://static.altinkaynak.com/public/Gold"), now: now)
            if all.isEmpty { throw URLError(.cannotParseResponse) }
            // Tüm kodlar saklanır: katalog yeni bir ürün seçtiğinde fiyat hazır olur.
            return Dictionary(uniqueKeysWithValues: all.map { (QuoteKey.make(.ALTINKAYNAK, $0.key), $0.value) })
        case .GOLD_API:
            var result: [String: Quote] = [:]
            for metal in symbols {
                // gold-api her birimi desteklemez (ör. TRY → 404); o zaman USD fiyatı alınır ve kurla çevrilir.
                var quote: Quote?
                if let data = try? await download("https://api.gold-api.com/price/\(enc(metal))/\(enc(currency.uppercased()))") {
                    quote = PriceParsers.goldApi(data, now: now)
                }
                if quote == nil, let data = try? await download("https://api.gold-api.com/price/\(enc(metal))") {
                    quote = PriceParsers.goldApi(data, now: now)
                }
                if let quote { result[QuoteKey.make(.GOLD_API, metal, currency: quote.currency)] = quote }
            }
            if result.isEmpty { throw URLError(.cannotParseResponse) }
            return result
        case .COINGECKO:
            var vs = [currency.lowercased()]
            if !vs.contains("usd") { vs.append("usd") }
            let url = "https://api.coingecko.com/api/v3/simple/price?ids=\(enc(symbols.joined(separator: ",")))"
                + "&vs_currencies=\(enc(vs.joined(separator: ",")))&include_24hr_change=true"
            let parsed = PriceParsers.coinGeckoPrices(try await download(url), currencies: vs, now: now)
            return Dictionary(uniqueKeysWithValues: parsed.map { (QuoteKey.make(.COINGECKO, $0.key, currency: $0.value.currency), $0.value) })
        case .YAHOO:
            var result: [String: Quote] = [:]
            for symbol in symbols {
                guard let data = try? await download("https://query1.finance.yahoo.com/v8/finance/chart/\(enc(symbol))?range=1d&interval=1d"),
                      var quote = PriceParsers.yahooChart(data, now: now) else { continue }
                quote.updatedAtMillis = now
                result[QuoteKey.make(.YAHOO, symbol)] = quote
            }
            if result.isEmpty && !symbols.isEmpty { throw URLError(.cannotParseResponse) }
            return result
        }
    }

    /// Hisse/fon arama (Yahoo).
    nonisolated static func searchStocks(_ query: String) async throws -> [AssetSearchResult] {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return [] }
        return PriceParsers.yahooSearch(try await download(
            "https://query1.finance.yahoo.com/v1/finance/search?q=\(enc(trimmed))&quotesCount=15&newsCount=0"))
    }

    /// Kripto arama (CoinGecko).
    nonisolated static func searchCrypto(_ query: String) async throws -> [AssetSearchResult] {
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return [] }
        return Array(PriceParsers.coinGeckoSearch(try await download(
            "https://api.coingecko.com/api/v3/search?query=\(enc(trimmed))")).prefix(15))
    }

    private nonisolated static func enc(_ value: String) -> String {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&=?+/,#")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }

    private nonisolated static func download(_ url: String) async throws -> Data {
        guard let url = URL(string: url) else { throw URLError(.badURL) }
        var request = URLRequest(url: url, timeoutInterval: 10)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        // Yahoo tarayıcı olmayan istemcileri reddedebildiği için genel bir tarayıcı kimliği kullanılır.
        request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148",
                         forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        return data
    }
}
