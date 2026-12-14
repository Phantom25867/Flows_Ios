import Foundation
import Observation

/// Günlük döviz kurlarını indirir, cihazda saklar ve gözlemlenebilir durum olarak sunar.
/// Kaynak: ExchangeRate-API'nin anahtarsız açık uç noktası. İstekte kullanıcı bilgisi gönderilmez.
@MainActor
@Observable
final class ExchangeRateRepository {
    static let shared = ExchangeRateRepository()
    static let sourceName = "ExchangeRate-API"

    private static let endpoint = URL(string: "https://open.er-api.com/v6/latest/USD")!
    private static let cacheKey = "goflows_rates.rates_json"
    private static let maxAgeMillis: Int64 = 12 * 60 * 60 * 1000

    /// Son bilinen kurlar; hiç indirilemediyse nil.
    private(set) var rates: ExchangeRates?
    private(set) var isRefreshing = false
    /// Son yenileme denemesi başarısız olduysa true (eski kurlar kullanılmaya devam eder).
    private(set) var lastRefreshFailed = false

    private init() {}

    func loadCached() {
        guard rates == nil, let data = UserDefaults.standard.data(forKey: Self.cacheKey) else { return }
        rates = try? JSONDecoder().decode(ExchangeRates.self, from: data)
    }

    var isStale: Bool {
        guard let rates else { return true }
        return Int64.nowMillis - rates.updatedAtMillis > Self.maxAgeMillis
    }

    /// Kurlar eskiyse (veya [force] ise) indirir. Başarılıysa true döner.
    @discardableResult
    func refresh(force: Bool = false) async -> Bool {
        loadCached()
        if !force && !isStale { return true }
        if isRefreshing { return false }
        isRefreshing = true
        defer { isRefreshing = false }
        do {
            var request = URLRequest(url: Self.endpoint, timeoutInterval: 10)
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
                throw URLError(.badServerResponse)
            }
            let parsed = try Self.parse(data, fetchedAt: .nowMillis)
            UserDefaults.standard.set(try JSONEncoder().encode(parsed), forKey: Self.cacheKey)
            rates = parsed
            lastRefreshFailed = false
            return true
        } catch {
            lastRefreshFailed = true
            return false
        }
    }

    /// Sunucu yanıtı: {"result":"success","base_code":"USD","rates":{...}}
    nonisolated static func parse(_ data: Data, fetchedAt: Int64) throws -> ExchangeRates {
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw URLError(.cannotParseResponse)
        }
        if let result = json["result"] as? String, result != "success" { throw URLError(.cannotParseResponse) }
        let base = (json["base_code"] as? String) ?? (json["base"] as? String) ?? "USD"
        let raw = json["rates"] as? [String: Any] ?? [:]
        var rates: [String: Double] = [:]
        for (key, value) in raw {
            if let number = (value as? NSNumber)?.doubleValue, number.isFinite, number > 0 {
                rates[key.uppercased()] = number
            }
        }
        return ExchangeRates(base: base.uppercased(), rates: rates, updatedAtMillis: fetchedAt)
    }
}
