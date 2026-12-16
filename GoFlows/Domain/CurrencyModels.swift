import Foundation

/// Uygulamanın desteklediği para birimleri (Android `AppCurrency` ile birebir).
/// [storageName] kayıtlı ayar metni için tutulur; ekranda `displayName(locale:)` kullanılır.
enum AppCurrency: String, CaseIterable, Identifiable, Codable {
    case TRY, USD, EUR, GBP, JPY, KRW, CHF, CAD, AUD, NZD, BRL, MXN, PLN, CZK, HUF, RON,
         SEK, NOK, DKK, INR, CNY, HKD, TWD, SGD, ZAR, AZN

    var id: String { rawValue }
    var code: String { rawValue }

    var symbol: String {
        switch self {
        case .TRY: return "₺"
        case .USD: return "$"
        case .EUR: return "€"
        case .GBP: return "£"
        case .JPY: return "¥"
        case .KRW: return "₩"
        case .CHF: return "CHF"
        case .CAD: return "C$"
        case .AUD: return "A$"
        case .NZD: return "NZ$"
        case .BRL: return "R$"
        case .MXN: return "MX$"
        case .PLN: return "zł"
        case .CZK: return "Kč"
        case .HUF: return "Ft"
        case .RON: return "lei"
        case .SEK: return "SEK"
        case .NOK: return "NOK"
        case .DKK: return "DKK"
        case .INR: return "₹"
        case .CNY: return "CN¥"
        case .HKD: return "HK$"
        case .TWD: return "NT$"
        case .SGD: return "S$"
        case .ZAR: return "R"
        case .AZN: return "₼"
        }
    }

    var storageName: String {
        switch self {
        case .TRY: return "Türk Lirası"
        case .USD: return "Amerikan Doları"
        case .EUR: return "Euro"
        case .GBP: return "İngiliz Sterlini"
        case .JPY: return "Japon Yeni"
        case .KRW: return "Güney Kore Wonu"
        case .CHF: return "İsviçre Frangı"
        case .CAD: return "Kanada Doları"
        case .AUD: return "Avustralya Doları"
        case .NZD: return "Yeni Zelanda Doları"
        case .BRL: return "Brezilya Reali"
        case .MXN: return "Meksika Pesosu"
        case .PLN: return "Polonya Zlotisi"
        case .CZK: return "Çek Korunası"
        case .HUF: return "Macar Forinti"
        case .RON: return "Rumen Leyi"
        case .SEK: return "İsveç Kronu"
        case .NOK: return "Norveç Kronu"
        case .DKK: return "Danimarka Kronu"
        case .INR: return "Hindistan Rupisi"
        case .CNY: return "Çin Yuanı"
        case .HKD: return "Hong Kong Doları"
        case .TWD: return "Yeni Tayvan Doları"
        case .SGD: return "Singapur Doları"
        case .ZAR: return "Güney Afrika Randı"
        case .AZN: return "Azerbaycan Manatı"
        }
    }

    var fractionDigits: Int {
        switch self {
        case .JPY, .KRW: return 0
        default: return 2
        }
    }

    /// Ayarlarda ve eski kayıtlarda kullanılan biçim: "₺ Türk Lirası (TRY)". Çevrilmez.
    var displayLabel: String { "\(symbol) \(storageName) (\(code))" }

    /// Para biriminin [locale] dilindeki adı ("Euro", "ユーロ", "Türk lirası").
    func displayName(locale: Locale) -> String {
        guard let name = locale.localizedString(forCurrencyCode: code),
              !name.isEmpty, name != code else { return storageName }
        return name.prefix(1).uppercased(with: locale) + name.dropFirst()
    }

    static func fromCode(_ code: String?) -> AppCurrency? {
        guard let code = code?.trimmingCharacters(in: .whitespaces).uppercased(), !code.isEmpty else { return nil }
        return AppCurrency(rawValue: code)
    }

    /// "₺ Türk Lirası (TRY)" gibi eski ayar metinlerinden de para birimini çözer.
    static func fromSetting(_ value: String?) -> AppCurrency {
        guard let value, !value.trimmingCharacters(in: .whitespaces).isEmpty else { return .TRY }
        if let range = value.range(of: #"\(([A-Za-z]{3})\)"#, options: .regularExpression) {
            let code = value[range].dropFirst().dropLast()
            if let currency = fromCode(String(code)) { return currency }
        }
        if let currency = fromCode(value) { return currency }
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        return allCases.first { trimmed.hasPrefix($0.symbol) } ?? .TRY
    }

    /// Seçim listelerindeki sıra: dünyada en çok kullanılandan en aza (BIS Üç Yıllık Anketi,
    /// Nisan 2025, döviz işlem hacmi payı). CZK, RON ve AZN ankette ayrı yer almadığı için sondadır.
    /// Android (`AppCurrency.byUsage`) ve web (`src/lib/currency.ts` CURRENCIES) aynı sırayı kullanır;
    /// değiştirirsen üçünü birlikte değiştir.
    static let byUsage: [AppCurrency] = [
        .USD, .EUR, .JPY, .GBP, .CNY, .CHF, .AUD, .CAD, .HKD, .SGD,
        .INR, .KRW, .SEK, .MXN, .NZD, .NOK, .TWD, .BRL, .ZAR, .PLN,
        .DKK, .TRY, .HUF, .CZK, .RON, .AZN,
    ]
}

/// Ülke tercihi: varsayılan para birimini ve sayı biçimini belirler (Android `AppCountry`).
enum AppCountry: String, CaseIterable, Identifiable, Codable {
    case TURKEY, USA, UK, IRELAND, CANADA, AUSTRALIA, NEW_ZEALAND, GERMANY, AUSTRIA, SWITZERLAND,
         FRANCE, BELGIUM, NETHERLANDS, ITALY, SPAIN, PORTUGAL, BRAZIL, MEXICO, POLAND, CZECHIA,
         HUNGARY, ROMANIA, GREECE, SWEDEN, NORWAY, DENMARK, FINLAND, JAPAN, SOUTH_KOREA, CHINA,
         HONG_KONG, TAIWAN, SINGAPORE, INDIA, SOUTH_AFRICA, AZERBAIJAN

    var id: String { rawValue }

    private var info: (storage: String, tag: String, currency: AppCurrency) {
        switch self {
        case .TURKEY: return ("Türkiye", "tr-TR", .TRY)
        case .USA: return ("Amerika Birleşik Devletleri", "en-US", .USD)
        case .UK: return ("İngiltere", "en-GB", .GBP)
        case .IRELAND: return ("İrlanda", "en-IE", .EUR)
        case .CANADA: return ("Kanada", "en-CA", .CAD)
        case .AUSTRALIA: return ("Avustralya", "en-AU", .AUD)
        case .NEW_ZEALAND: return ("Yeni Zelanda", "en-NZ", .NZD)
        case .GERMANY: return ("Almanya", "de-DE", .EUR)
        case .AUSTRIA: return ("Avusturya", "de-AT", .EUR)
        case .SWITZERLAND: return ("İsviçre", "de-CH", .CHF)
        case .FRANCE: return ("Fransa", "fr-FR", .EUR)
        case .BELGIUM: return ("Belçika", "fr-BE", .EUR)
        case .NETHERLANDS: return ("Hollanda", "nl-NL", .EUR)
        case .ITALY: return ("İtalya", "it-IT", .EUR)
        case .SPAIN: return ("İspanya", "es-ES", .EUR)
        case .PORTUGAL: return ("Portekiz", "pt-PT", .EUR)
        case .BRAZIL: return ("Brezilya", "pt-BR", .BRL)
        case .MEXICO: return ("Meksika", "es-MX", .MXN)
        case .POLAND: return ("Polonya", "pl-PL", .PLN)
        case .CZECHIA: return ("Çekya", "cs-CZ", .CZK)
        case .HUNGARY: return ("Macaristan", "hu-HU", .HUF)
        case .ROMANIA: return ("Romanya", "ro-RO", .RON)
        case .GREECE: return ("Yunanistan", "el-GR", .EUR)
        case .SWEDEN: return ("İsveç", "sv-SE", .SEK)
        case .NORWAY: return ("Norveç", "nb-NO", .NOK)
        case .DENMARK: return ("Danimarka", "da-DK", .DKK)
        case .FINLAND: return ("Finlandiya", "fi-FI", .EUR)
        case .JAPAN: return ("Japonya", "ja-JP", .JPY)
        case .SOUTH_KOREA: return ("Güney Kore", "ko-KR", .KRW)
        case .CHINA: return ("Çin", "zh-CN", .CNY)
        case .HONG_KONG: return ("Hong Kong", "zh-HK", .HKD)
        case .TAIWAN: return ("Tayvan", "zh-TW", .TWD)
        case .SINGAPORE: return ("Singapur", "en-SG", .SGD)
        case .INDIA: return ("Hindistan", "en-IN", .INR)
        case .SOUTH_AFRICA: return ("Güney Afrika", "en-ZA", .ZAR)
        case .AZERBAIJAN: return ("Azerbaycan", "az-AZ", .AZN)
        }
    }

    var storageName: String { info.storage }
    var localeTag: String { info.tag }
    var defaultCurrency: AppCurrency { info.currency }
    var locale: Locale { Locale(identifier: localeTag.replacingOccurrences(of: "-", with: "_")) }
    var regionCode: String { String(localeTag.split(separator: "-").last ?? "") }

    /// Ülkenin [locale] dilindeki adı ("Germany", "Deutschland", "ドイツ").
    func displayName(locale: Locale) -> String {
        locale.localizedString(forRegionCode: regionCode) ?? storageName
    }

    static func fromName(_ value: String?) -> AppCountry {
        let trimmed = value?.trimmingCharacters(in: .whitespaces) ?? ""
        return allCases.first { $0.storageName.compare(trimmed, options: .caseInsensitive) == .orderedSame } ?? .TURKEY
    }

    static func fromRegion(_ regionCode: String?) -> AppCountry? {
        guard let regionCode else { return nil }
        return allCases.first { $0.regionCode.caseInsensitiveCompare(regionCode) == .orderedSame }
    }

    /// Yeni kullanıcı için varsayılan ülke: cihaz bölgesi, desteklenmiyorsa ABD.
    static func deviceDefault(regionCode: String? = Locale.current.region?.identifier) -> AppCountry {
        fromRegion(regionCode) ?? .USA
    }

    static func sorted(for locale: Locale) -> [AppCountry] {
        allCases.sorted {
            $0.displayName(locale: locale).compare($1.displayName(locale: locale), locale: locale) == .orderedAscending
        }
    }
}

/// Tek bir baz para birimine göre kurlar: 1 [base] = rates[kod] birim.
/// Çapraz kur (örn. TRY → EUR) baz üzerinden hesaplanır.
struct ExchangeRates: Codable, Equatable {
    let base: String
    let rates: [String: Double]
    let updatedAtMillis: Int64

    private func rate(of code: String) -> Double? {
        if code.caseInsensitiveCompare(base) == .orderedSame { return 1.0 }
        guard let value = rates[code.uppercased()], value.isFinite, value > 0 else { return nil }
        return value
    }

    func canConvert(from: String, to: String) -> Bool {
        from.caseInsensitiveCompare(to) == .orderedSame || (rate(of: from) != nil && rate(of: to) != nil)
    }

    /// [amount] tutarını [from] biriminden [to] birimine çevirir; kur yoksa nil döner.
    func convert(_ amount: Double, from: String, to: String) -> Double? {
        if from.caseInsensitiveCompare(to) == .orderedSame { return amount }
        guard let fromRate = rate(of: from), let toRate = rate(of: to) else { return nil }
        return amount / fromRate * toRate
    }
}
