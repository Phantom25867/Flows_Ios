import Foundation

/// Uygulamanın desteklediği para birimleri (Android `AppCurrency` ile birebir).
/// [storageName] kayıtlı ayar metni için tutulur; ekranda `displayName(locale:)` kullanılır.
enum AppCurrency: String, CaseIterable, Identifiable, Codable {
    case TRY, USD, EUR, GBP, JPY, KRW, CHF, CAD, AUD, NZD, BRL, MXN, PLN, CZK, HUF, RON,
         SEK, NOK, DKK, INR, CNY, HKD, TWD, SGD, ZAR, AZN,
         // Aralık 2026'da eklenenler (Android ile aynı sıra).
         AED, SAR, ILS, THB, MYR, IDR, PHP, ARS, CLP, COP, PEN, MOP, KZT, UAH, GEL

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
        case .AED: return "AED"
        case .SAR: return "SAR"
        case .ILS: return "₪"
        case .THB: return "฿"
        case .MYR: return "RM"
        case .IDR: return "Rp"
        case .PHP: return "₱"
        case .ARS: return "ARS"
        case .CLP: return "CLP"
        case .COP: return "COP"
        case .PEN: return "S/"
        case .MOP: return "MOP$"
        case .KZT: return "₸"
        case .UAH: return "₴"
        case .GEL: return "₾"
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
        case .AED: return "BAE Dirhemi"
        case .SAR: return "Suudi Riyali"
        case .ILS: return "İsrail Şekeli"
        case .THB: return "Tayland Bahtı"
        case .MYR: return "Malezya Ringgiti"
        case .IDR: return "Endonezya Rupiahı"
        case .PHP: return "Filipin Pesosu"
        case .ARS: return "Arjantin Pesosu"
        case .CLP: return "Şili Pesosu"
        case .COP: return "Kolombiya Pesosu"
        case .PEN: return "Peru Solü"
        case .MOP: return "Makao Patakası"
        case .KZT: return "Kazakistan Tengesi"
        case .UAH: return "Ukrayna Grivnası"
        case .GEL: return "Gürcistan Larisi"
        }
    }

    var fractionDigits: Int {
        switch self {
        case .JPY, .KRW, .IDR, .CLP, .COP: return 0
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
    /// Nisan 2025, döviz işlem hacmi payı). Ankette ayrı yer almayan ya da payı çok küçük olanlar
    /// (CZK, RON, KZT, UAH, MOP, GEL, AZN) sondadır.
    /// Android (`AppCurrency.byUsage`) ve web (`src/lib/currency.ts` CURRENCIES) aynı sırayı kullanır;
    /// değiştirirsen üçünü birlikte değiştir.
    static let byUsage: [AppCurrency] = [
        .USD, .EUR, .JPY, .GBP, .CNY, .CHF, .AUD, .CAD, .HKD, .SGD,
        .INR, .KRW, .SEK, .MXN, .NZD, .NOK, .TWD, .BRL, .ZAR, .PLN,
        .DKK, .THB, .ILS, .IDR, .AED, .TRY, .HUF, .CLP, .SAR, .PHP,
        .MYR, .COP, .PEN, .ARS, .CZK, .RON, .KZT, .UAH, .MOP, .GEL,
        .AZN,
    ]
}

/// Ülke tercihi: varsayılan para birimini ve sayı biçimini belirler (Android `AppCountry`).
enum AppCountry: String, CaseIterable, Identifiable, Codable {
    case TURKEY, USA, UK, IRELAND, CANADA, AUSTRALIA, NEW_ZEALAND, GERMANY, AUSTRIA, SWITZERLAND,
         FRANCE, BELGIUM, NETHERLANDS, ITALY, SPAIN, PORTUGAL, BRAZIL, MEXICO, POLAND, CZECHIA,
         HUNGARY, ROMANIA, GREECE, SWEDEN, NORWAY, DENMARK, FINLAND, JAPAN, SOUTH_KOREA, CHINA,
         HONG_KONG, TAIWAN, SINGAPORE, INDIA, SOUTH_AFRICA, AZERBAIJAN,
         // Aralık 2026'da eklenenler (Android ile aynı sıra; storageName kayıtlı ayar değeridir).
         LUXEMBOURG, SLOVAKIA, SLOVENIA, CROATIA, ESTONIA, LATVIA, LITHUANIA, CYPRUS, MALTA, BULGARIA,
         ARGENTINA, CHILE, COLOMBIA, PERU, UAE, SAUDI_ARABIA, ISRAEL, THAILAND, MALAYSIA, INDONESIA, PHILIPPINES, MACAU, KAZAKHSTAN, UKRAINE, GEORGIA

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
        case .LUXEMBOURG: return ("Lüksemburg", "fr-LU", .EUR)
        case .SLOVAKIA: return ("Slovakya", "sk-SK", .EUR)
        case .SLOVENIA: return ("Slovenya", "sl-SI", .EUR)
        case .CROATIA: return ("Hırvatistan", "hr-HR", .EUR)
        case .ESTONIA: return ("Estonya", "et-EE", .EUR)
        case .LATVIA: return ("Letonya", "lv-LV", .EUR)
        case .LITHUANIA: return ("Litvanya", "lt-LT", .EUR)
        case .CYPRUS: return ("Kıbrıs", "el-CY", .EUR)
        case .MALTA: return ("Malta", "en-MT", .EUR)
        case .BULGARIA: return ("Bulgaristan", "bg-BG", .EUR)
        case .ARGENTINA: return ("Arjantin", "es-AR", .ARS)
        case .CHILE: return ("Şili", "es-CL", .CLP)
        case .COLOMBIA: return ("Kolombiya", "es-CO", .COP)
        case .PERU: return ("Peru", "es-PE", .PEN)
        case .UAE: return ("Birleşik Arap Emirlikleri", "en-AE", .AED)
        case .SAUDI_ARABIA: return ("Suudi Arabistan", "en-SA", .SAR)
        case .ISRAEL: return ("İsrail", "en-IL", .ILS)
        case .THAILAND: return ("Tayland", "th-TH", .THB)
        case .MALAYSIA: return ("Malezya", "ms-MY", .MYR)
        case .INDONESIA: return ("Endonezya", "id-ID", .IDR)
        case .PHILIPPINES: return ("Filipinler", "en-PH", .PHP)
        case .MACAU: return ("Makao", "zh-MO", .MOP)
        case .KAZAKHSTAN: return ("Kazakistan", "kk-KZ", .KZT)
        case .UKRAINE: return ("Ukrayna", "uk-UA", .UAH)
        case .GEORGIA: return ("Gürcistan", "ka-GE", .GEL)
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

    /// Kayıtlı ülke adına uyan ülke; bilinmiyorsa nil (varsayılana düşmez).
    static func fromStorage(_ value: String?) -> AppCountry? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespaces), !trimmed.isEmpty else { return nil }
        return allCases.first { $0.storageName.compare(trimmed, options: .caseInsensitive) == .orderedSame }
    }

    /// App Store vitrininin ISO 3166-1 alfa-3 kodu ("TUR") -> ülke; desteklenmiyorsa nil.
    static func fromStorefront(_ alpha3: String?) -> AppCountry? {
        guard let code = alpha3?.uppercased(), let alpha2 = storefrontCodes[code] else { return nil }
        return fromRegion(alpha2)
    }

    private static let storefrontCodes: [String: String] = [
        "TUR": "TR", "USA": "US", "GBR": "GB", "IRL": "IE", "CAN": "CA", "AUS": "AU", "NZL": "NZ",
        "DEU": "DE", "AUT": "AT", "CHE": "CH", "FRA": "FR", "BEL": "BE", "NLD": "NL", "ITA": "IT",
        "ESP": "ES", "PRT": "PT", "BRA": "BR", "MEX": "MX", "POL": "PL", "CZE": "CZ", "HUN": "HU",
        "ROU": "RO", "GRC": "GR", "SWE": "SE", "NOR": "NO", "DNK": "DK", "FIN": "FI", "JPN": "JP",
        "KOR": "KR", "CHN": "CN", "HKG": "HK", "TWN": "TW", "SGP": "SG", "IND": "IN", "ZAF": "ZA",
        "AZE": "AZ",
        "LUX": "LU", "SVK": "SK", "SVN": "SI", "HRV": "HR", "EST": "EE", "LVA": "LV", "LTU": "LT", "CYP": "CY", "MLT": "MT", "BGR": "BG", "ARG": "AR", "CHL": "CL", "COL": "CO",
        "PER": "PE", "ARE": "AE", "SAU": "SA", "ISR": "IL", "THA": "TH", "MYS": "MY", "IDN": "ID", "PHL": "PH", "MAC": "MO", "KAZ": "KZ", "UKR": "UA", "GEO": "GE"
    ]

    /// Ülkenin App Store vitrin kodu (testlerde eşlemenin eksiksizliği için).
    static func storefrontCode(for country: AppCountry) -> String? {
        storefrontCodes.first { $0.value == country.regionCode }?.key
    }

    /// İlk açılış sorusunda önce seçili gelecek ülke: uygulamanın indirildiği App Store ülkesi,
    /// desteklenmiyorsa cihaz bölgesi, o da desteklenmiyorsa ABD (Android `firstLaunchGuess`).
    static func firstLaunchGuess(storefront alpha3: String?, regionCode: String?) -> AppCountry {
        fromStorefront(alpha3) ?? fromRegion(regionCode) ?? .USA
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

extension AppCurrency {
    /// Seçim listesi: [pinned] (ilk açılışta seçilen) en üstte, kalanı kullanım sırasıyla.
    static func pickerOrder(pinned: AppCurrency?) -> [AppCurrency] { byUsage.pinnedFirst(pinned) }
}

extension Array where Element: Equatable {
    /// [pinned] listede varsa en başa alınır; kalanların sırası korunur.
    func pinnedFirst(_ pinned: Element?) -> [Element] {
        guard let pinned, contains(pinned) else { return self }
        return [pinned] + filter { $0 != pinned }
    }
}
