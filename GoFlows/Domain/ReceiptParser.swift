import Foundation

// Fiş metni ayrıştırıcısı (Android `ReceiptOcr.kt` saf kısmının birebir karşılığı).
// Toplam, KDV, indirim, depozito, kalemler, para birimi, mağaza adı ve kategori çıkarılır.
// Saf Swift: Linux'ta `swift test` ile doğrulanır. Konumlar Android'deki gibi UTF-16 birimleriyle hesaplanır.

// MARK: - Veri modelleri

/// Metin tanımanın tek satırı (koordinatlı).
struct OcrLine: Equatable {
    var text: String
    var left = 0
    var top = 0
    var right = 0
    var bottom = 0

    var width: Int { right - left }
    var height: Int { bottom - top }
    var centerY: Float { Float(top + bottom) / 2 }
}

/// Aynı yatay hizadaki satır parçalarının birleşimi.
struct OcrRow {
    let cells: [OcrLine]
    let text: String
    let left: Int
    let top: Int
    let right: Int
    let bottom: Int

    init(cells: [OcrLine]) {
        self.cells = cells
        text = cells.map { $0.text.trimmed }.joined(separator: " ").trimmed
        left = cells.map(\.left).min() ?? 0
        top = cells.map(\.top).min() ?? 0
        right = cells.map(\.right).max() ?? 0
        bottom = cells.map(\.bottom).max() ?? 0
    }

    var height: Int { bottom - top }
    var centerY: Float { Float(top + bottom) / 2 }
}

struct ReceiptItem: Equatable {
    var name: String
    var amount: Double
    var quantity: Double?
    var unitPrice: Double?
    var isDeposit = false
    /// Ortak fiyat listesi için boy/miktar bilgisini koruyan ad ("SÜT 1 LT", "YUMURTA 10LU").
    var priceLabel: String? = nil
}

enum ValidationStatus {
    case exactMatch, totalFoundPartialItems, needsReview
}

struct CurrencyInfo: Equatable {
    let code: String
    let symbol: String
    let fractionDigits: Int
    /// false: fişte para birimi bulunamadı, bölgenin para birimi kullanıldı.
    var detected = true
}

struct ReceiptScanResult {
    let merchantName: String
    let currencyCode: String
    let currencySymbol: String
    let items: [ReceiptItem]
    let totalAmount: Double?
    let calculatedItemsSum: Double
    let taxAmount: Double
    let discountAmount: Double
    let validationStatus: ValidationStatus
    let suggestedCategory: TransactionCategory
    var paymentMethod: PaymentMethod = .CREDIT_CARD
    var rawText = ""
    /// Bilinen market zincirinin kimliği ("bim", "a101"…); ortak fiyat listesinde kullanılır. Bilinmiyorsa nil.
    var chainId: String? = nil
    /// false: fişte para birimi bulunamadı, [currencyCode] bölgenin para birimidir.
    var currencyDetected = true
    /// false: mağaza adı okunamadı, [merchantName] kategori adıdır.
    var merchantDetected = true
    /// false: ödeme yöntemi fişte yazmıyor, [paymentMethod] varsayılandır.
    var paymentMethodDetected = true

    var title: String { merchantName }
    var amount: Double? { totalAmount }
    var category: TransactionCategory { suggestedCategory }
}

// MARK: - Yazı sistemi

/// Metin tanıma için öncelikli yazı sistemi: önce arayüz dili, sonra ülke / para birimi.
enum ReceiptScript {
    case latin, japanese, korean, chinese

    static func choose(_ language: String?, _ region: String?, _ currencyCode: String? = nil) -> ReceiptScript {
        switch language?.split(whereSeparator: { $0 == "-" || $0 == "_" }).first?.lowercased() {
        case "ja": return .japanese
        case "ko": return .korean
        case "zh": return .chinese
        default: break
        }
        let upperRegion = region?.uppercased()
        if upperRegion == "JP" || currencyCode == "JPY" { return .japanese }
        if upperRegion == "KR" || currencyCode == "KRW" { return .korean }
        if ["CN", "TW", "HK", "MO"].contains(upperRegion ?? "") || ["CNY", "TWD", "HKD", "MOP"].contains(currencyCode ?? "") {
            return .chinese
        }
        return .latin
    }
}

// MARK: - Karakter ve metin yardımcıları (UTF-16, Kotlin Char karşılığı)

private extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    var units: [unichar] { Array(utf16) }
    var length: Int { utf16.count }
}

private enum Chars {
    static func scalar(_ unit: unichar) -> Unicode.Scalar? { Unicode.Scalar(UInt32(unit)) }

    static func isLetter(_ unit: unichar) -> Bool {
        guard let s = scalar(unit) else { return false }
        return CharacterSet.letters.contains(s)
    }

    static func isDigit(_ unit: unichar) -> Bool {
        guard let s = scalar(unit) else { return false }
        return s.properties.numericType == .decimal
    }

    static func isWhitespace(_ unit: unichar) -> Bool {
        guard let s = scalar(unit) else { return false }
        return s.properties.isWhitespace
    }

    static func isCjk(_ unit: unichar) -> Bool {
        switch unit {
        case 0x3040...0x30FF, 0x31F0...0x31FF, 0xFF66...0xFF9F,
             0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF, 0x2E80...0x2FDF, 0x3005, 0x3007,
             0x1100...0x11FF, 0x3130...0x318F, 0xAC00...0xD7AF:
            return true
        default:
            return false
        }
    }

    static func string(_ units: ArraySlice<unichar>) -> String { String(utf16CodeUnits: Array(units), count: units.count) }
}

private func regex(_ pattern: String) -> NSRegularExpression { try! NSRegularExpression(pattern: pattern) }

private func matches(_ regex: NSRegularExpression, _ text: String, from: Int = 0) -> [NSTextCheckingResult] {
    let length = text.length
    guard from <= length else { return [] }
    return regex.matches(in: text, options: .withTransparentBounds, range: NSRange(location: from, length: length - from))
}

private func containsMatch(_ regex: NSRegularExpression, _ text: String) -> Bool {
    regex.firstMatch(in: text, range: NSRange(location: 0, length: text.length)) != nil
}

private func replace(_ regex: NSRegularExpression, _ text: String, with template: String) -> String {
    regex.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: text.length), withTemplate: template)
}

private func substring(_ text: String, _ from: Int, _ to: Int) -> String {
    (text as NSString).substring(with: NSRange(location: from, length: max(0, to - from)))
}

/// `uppercase(Locale.ROOT)` + Türkçe İ/ı → I.
private func normalizeForMatch(_ value: String) -> String {
    value.uppercased(with: Locale(identifier: "en_US_POSIX"))
        .replacingOccurrences(of: "İ", with: "I")
        .replacingOccurrences(of: "ı", with: "I")
}

/// Harf sınırına göre arama (`containsToken`).
private func containsToken(_ haystack: String, _ token: String) -> Bool {
    containsBounded(normalizeForMatch(haystack), normalizeForMatch(token))
}

/// Önceden normalleştirilmiş metinde, iki yanı harf olmayan [needle] geçiyor mu?
private func containsBounded(_ haystack: String, _ needle: String) -> Bool {
    let text = haystack as NSString
    let needleLength = needle.length
    guard needleLength > 0 else { return false }
    var search = NSRange(location: 0, length: text.length)
    while true {
        let found = text.range(of: needle, options: .literal, range: search)
        guard found.location != NSNotFound else { return false }
        let index = found.location
        let beforeOk = index == 0 || !Chars.isLetter(text.character(at: index - 1))
        let after = index + needleLength
        let afterOk = after >= text.length || !Chars.isLetter(text.character(at: after))
        if beforeOk && afterOk { return true }
        guard index + 1 < text.length else { return false }
        search = NSRange(location: index + 1, length: text.length - index - 1)
    }
}

/// Kotlin `maxByOrNull`: eşitlikte ilk eleman.
private func firstMax<T>(_ list: [T], by key: (T) -> Float) -> T? {
    var best: T?
    var bestKey = -Float.infinity
    for element in list {
        let value = key(element)
        if best == nil || value > bestKey { best = element; bestKey = value }
    }
    return best
}

/// Kararlı sıralama (Kotlin `sortedBy` gibi).
private func stableSorted<T>(_ list: [T], by less: (T, T) -> Bool) -> [T] {
    list.enumerated().sorted { lhs, rhs in
        if less(lhs.element, rhs.element) { return true }
        if less(rhs.element, lhs.element) { return false }
        return lhs.offset < rhs.offset
    }.map(\.element)
}

// MARK: - Para birimi

/// ISO kodları, yaygın semboller ve yerel para birimiyle fişin para birimini bulur (Android `CurrencyDetector`).
enum CurrencyDetector {
    private static let symbolAliases: [(String, String)] = stableSorted([
        ("FCFA", "XOF"), ("CFA", "XOF"), ("GH₵", "GHS"), ("Mex$", "MXN"), ("MX$", "MXN"), ("US$", "USD"),
        ("AU$", "AUD"), ("CN¥", "CNY"), ("RMB", "CNY"), ("ΕΥΡΩ", "EUR"), ("Rs.", "INR"), ("Rs", "INR"),
        ("￥", "JPY"), ("元", "CNY"), ("R$", "BRL"), ("CA$", "CAD"), ("C$", "CAD"), ("A$", "AUD"),
        ("NZ$", "NZD"), ("HK$", "HKD"), ("S$", "SGD"), ("NT$", "TWD"), ("KSh", "KES"), ("Ksh", "KES"),
        ("₺", "TRY"), ("円", "JPY"), ("원", "KRW"), ("TL", "TRY"), ("€", "EUR"), ("£", "GBP"),
        ("¥", "JPY"), ("₩", "KRW"), ("₹", "INR"), ("₽", "RUB"), ("₴", "UAH"), ("₦", "NGN"),
        ("₵", "GHS"), ("₨", "PKR"), ("₱", "PHP"), ("฿", "THB"), ("₪", "ILS"), ("₫", "VND"),
        ("Rp", "IDR"), ("RM", "MYR"), ("zł", "PLN"), ("Kč", "CZK"), ("Ft", "HUF"), ("лв", "BGN"),
        ("₡", "CRC"), ("₲", "PYG"), ("₸", "KZT"), ("₼", "AZN"), ("₾", "GEL"), ("₭", "LAK"),
        ("៛", "KHR"), ("₮", "MNT"), ("؋", "AFN"), ("৳", "BDT"), ("﷼", "SAR"), ("د.إ", "AED"),
        ("lei", "RON"), ("CHF", "CHF"), ("Fr.", "CHF"), ("DH", "MAD"), ("R", "ZAR"), ("$", "USD"),
        ("kr", "SEK"),
    ]) { $0.0.length > $1.0.length }

    /// Gündelik kelimeyle ya da kısaltmayla çakışan işaretler ("Lei 12.741/2012" kanunu, "R. Augusta" adresi,
    /// "TRY OUR APP"): yalnızca bir tutara bitişikse ve diğer tüm işaretlerden sonra denenir (Android `WEAK_MARKERS`).
    private static let weakMarkers: [String] = ["LEI", "R", "ALL", "TOP", "CUP", "PEN", "BOB", "MOP", "SOS", "MAD", "TRY", "BAM", "GEL", "RS", "RS."]

    /// Artık kullanılmayan ya da fon/maden kodları: Macar fişlerinde aksanı düşen "ÁFA" eski Afgan parası AFA,
    /// İsviçre vergi numarası "CHE-123.456.789 MWST" WIR fonu CHE sanılır.
    private static let ignoredIsoCodes: Set<String> = [
        "ADP", "AFA", "ATS", "AYM", "AZM", "BEF", "BGL", "BOV", "BYB", "BYR", "CHE", "CHW", "CLF",
        "COU", "CSD", "CUC", "CYP", "DEM", "EEK", "ESP", "FIM", "FRF", "GHC", "GRD", "GWP", "HRK",
        "IEP", "ITL", "LTL", "LUF", "LVL", "MGF", "MRO", "MTL", "MXV", "MZM", "NLG", "PTE", "ROL",
        "RUR", "SDD", "SIT", "SKK", "SLL", "SRG", "STD", "TMM", "TPE", "TRL", "USN", "USS", "UYI",
        "VEB", "VEF", "XAD", "XAG", "XAU", "XBA", "XBB", "XBC", "XBD", "XDR", "XFO", "XFU", "XPD",
        "XPT", "XSU", "XTS", "XUA", "XXX", "YUM", "ZMK", "ZWD", "ZWL", "ZWN", "ZWR",
    ]

    // Arjantin, Şili ve Kolombiya fişlerinde "$" yerel pesonun işaretidir.
    private static let dollarCodes: Set<String> = ["USD", "CAD", "AUD", "NZD", "HKD", "SGD", "MXN", "TWD", "ARS", "CLP", "COP"]
    private static let kroneCodes: Set<String> = ["SEK", "NOK", "DKK", "ISK"]

    /// Güncel ISO 4217 kodları (Java `Currency.getAvailableCurrencies`).
    private static let isoCodes: [String] = Locale.commonISOCurrencyCodes.filter { $0.count == 3 }.sorted()

    /// ISO 4217 varsayılan ondalık basamakları (2 olmayanlar).
    private static let fractionOverrides: [String: Int] = [
        "BIF": 0, "CLP": 0, "DJF": 0, "GNF": 0, "ISK": 0, "JPY": 0, "KMF": 0, "KRW": 0, "PYG": 0, "RWF": 0,
        "UGX": 0, "UYI": 0, "VND": 0, "VUV": 0, "XAF": 0, "XOF": 0, "XPF": 0,
        "BHD": 3, "IQD": 3, "JOD": 3, "KWD": 3, "LYD": 3, "OMR": 3, "TND": 3,
        "CLF": 4, "UYW": 4,
    ]

    static func fractionDigits(_ code: String) -> Int { fractionOverrides[code] ?? 2 }

    static func detect(_ text: String, locale: Locale) -> CurrencyInfo {
        let normalized = normalizeForMatch(text)
        for code in isoCodes where !weakMarkers.contains(code) && !ignoredIsoCodes.contains(code)
            && containsToken(normalized, code) && !onlyAsAbbreviation(normalized, code) {
            return info(code, locale: locale, symbol: nil)
        }
        for (alias, code) in symbolAliases where !weakMarkers.contains(normalizeForMatch(alias)) && containsToken(normalized, alias) {
            switch normalizeForMatch(alias) {
            case "$":
                if let local = localeCurrency(locale), dollarCodes.contains(local) { return info(local, locale: locale, symbol: "$") }
                return info("USD", locale: locale, symbol: "$")
            case "KR":
                if let local = localeCurrency(locale), kroneCodes.contains(local) { return info(local, locale: locale, symbol: alias) }
                return info("SEK", locale: locale, symbol: alias)
            case "¥", "￥":
                if let local = localeCurrency(locale), ["JPY", "CNY"].contains(local) { return info(local, locale: locale, symbol: alias) }
                return info("JPY", locale: locale, symbol: alias)
            case "元":
                // "元" Çin, Tayvan ve Hong Kong fişlerinde yerel paranın birimidir.
                if let local = localeCurrency(locale), ["CNY", "TWD", "HKD", "MOP"].contains(local) { return info(local, locale: locale, symbol: alias) }
                return info("CNY", locale: locale, symbol: alias)
            default:
                return info(code, locale: locale, symbol: alias)
            }
        }
        // Zayıf işaretler en son ve yalnızca bir tutara bitişikse.
        for marker in weakMarkers where isNextToAmount(normalized, marker) {
            let alias = symbolAliases.first { normalizeForMatch($0.0) == marker }
            let code = isoCodes.contains(marker) ? marker : (alias?.1 ?? marker)
            return info(code, locale: locale, symbol: alias?.0)
        }
        var fallback = info(localeCurrency(locale) ?? "USD", locale: locale, symbol: nil)
        fallback.detected = false
        return fallback
    }

    /// [marker] ondalıklı bir tutarın hemen önünde ("LEI 45,90", "Rs. 665.00") ya da arkasında ("45,90 LEI") mı?
    private static func isNextToAmount(_ normalizedText: String, _ marker: String) -> Bool {
        let token = NSRegularExpression.escapedPattern(for: marker)
        // Aynı satırda olmalı: satır sonunu aşan boşluk sayılmaz.
        let after = regex(#"(?<!\p{L})"# + token + #"(?!\p{L})[ \t:.]*[0-9]+(?:[.,' ][0-9]{3})*[.,][0-9]{1,2}(?![0-9])"#)
        let before = regex(#"(?<![0-9])[0-9]+(?:[.,' ][0-9]{3})*[.,][0-9]{1,2}[ \t]*"# + token + #"(?!\p{L})"#)
        return containsMatch(after, normalizedText) || containsMatch(before, normalizedText)
    }

    private static func info(_ code: String, locale: Locale, symbol: String?) -> CurrencyInfo {
        CurrencyInfo(code: code, symbol: symbol ?? currencySymbol(code, locale: locale), fractionDigits: fractionDigits(code))
    }

    private static func currencySymbol(_ code: String, locale: Locale) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.locale = locale
        formatter.currencyCode = code
        return formatter.currencySymbol ?? code
    }

    /// Kod yalnızca noktalı kısaltma olarak mı geçiyor? Türk fişlerinin adres satırındaki
    /// "EBUZER CAD. NO:10" (cadde) Kanada doları sanılıyordu.
    private static func onlyAsAbbreviation(_ normalizedText: String, _ code: String) -> Bool {
        let pattern = regex(#"(?<!\p{L})"# + NSRegularExpression.escapedPattern(for: code) + #"(?!\p{L})"#)
        let found = matches(pattern, normalizedText)
        guard !found.isEmpty else { return false }
        let units = normalizedText.units
        let dot: unichar = 0x2E
        return found.allSatisfy { match in
            let after = NSMaxRange(match.range)
            return after < units.count && units[after] == dot
        }
    }

    private static func localeCurrency(_ locale: Locale) -> String? {
        #if canImport(Darwin)
        guard let code = locale.currency?.identifier, code.count == 3 else { return nil }
        #else
        // Linux'taki `swift test` için (eski Foundation'da `Locale.currency` olmayabilir).
        guard let code = locale.currencyCode, code.count == 3 else { return nil }
        #endif
        return code
    }
}

// MARK: - Sayılar ve tutarlar

// İlk seçenek Hint "lakh" gruplamasıdır ("1,23,456.00").
private let numberToken = regex(#"(?<![0-9])(?:[0-9]{1,2}(?:,[0-9]{2})+,[0-9]{3}(?:\.[0-9]{1,2})?|[0-9]{1,3}(?:[.,'’ ][0-9]{3})+(?:[.,][0-9]{1,3})?|[0-9]+[.,][0-9]{1,3}|[0-9]+)(?![0-9])"#)
private let dateOrTime = regex(#"(?<![0-9])(?:[0-9]{1,4}[./-][0-9]{1,2}[./-][0-9]{1,4}|[0-9]{1,2}:[0-9]{2}(?::[0-9]{2})?)(?![0-9])"#)
private let ambiguousNumericToken = regex(#"(?<![A-Za-z0-9])(?=[A-Za-z0-9.,]*[0-9])[0-9OoSsBbIl|.,]+(?![A-Za-z0-9])"#)
private let ambiguousDigitRepair: [Character: Character] = ["O": "0", "o": "0", "S": "5", "s": "5", "B": "8", "b": "8", "I": "1", "l": "1", "|": "1"]

private let unitWords: Set<String> = ["X", "×", "ADET", "AD", "KG", "GR", "G", "STK", "PC", "PCS", "PCE",
                                      "L", "LT", "ML", "CL", "MG", "KGM", "M", "M2", "PK", "PAKET", "KUTU"]
private let noisePreviousWords: Set<String> = [
    "FIS", "FIŞ", "NO", "NR", "TARIH", "TARİH", "DATE", "SAAT",
    "TIME", "TEL", "PHONE", "VKN", "TCKN", "MERSIS", "MERSİS", "STORE",
    "MAGAZA", "MAĞAZA", "KASA", "POS", "BARKOD", "BARCODE", "REF", "FATURA",
    "INVOICE", "CNPJ", "CPF", "IE", "COO", "CCF", "NIP", "REGON",
    "ABN", "ACN", "GSTIN", "UEN", "SIRET", "SIREN", "CIF", "NIF",
    "NIPC", "RFC", "IČO", "ICO", "DIČ", "DIC", "CVR", "AFM",
    "ΑΦΜ", "VÖEN", "VOEN", "UID", "ORGNR", "KVK", "TUNNUS", "ADÓSZÁM",
    "ADOSZAM",
]

private let currencyMarkerTokens: [String] = stableSorted([
    "₺", "€", "£", "$", "¥", "₩", "₹", "₽", "₴", "₦", "₵", "₨",
    "₱", "฿", "₪", "₫", "₡", "₲", "₸", "₼", "₾", "₭", "៛", "₮",
    "؋", "৳", "﷼", "د.إ", "FCFA", "CFA", "GH₵", "Mex$", "R$", "CA$", "C$", "A$",
    "NZ$", "HK$", "S$", "NT$", "KSh", "Ksh", "TL", "Rp", "RM", "zł", "Kč", "Ft",
    "лв", "lei", "CHF", "Fr.", "DH", "R", "kr", "TRY", "EUR", "USD", "GBP", "CHF",
    "XOF", "XAF", "XPF", "NGN", "KES", "ZAR", "MAD", "EGP", "GHS", "JPY", "KRW", "INR",
    "RUB", "UAH", "PLN", "CZK", "SEK", "NOK", "DKK", "BRL", "MXN", "AUD", "CAD", "NZD",
    "HKD", "SGD", "SAR", "AED", "MX$", "US$", "AU$", "CN¥", "RMB", "Rs.", "Rs", "￥",
    "円", "元", "원", "ΕΥΡΩ", "ILS", "PHP", "THB", "IDR", "MYR", "VND", "RON", "HUF",
    "BGN", "TND", "KWD", "BHD", "OMR", "JOD", "PKR", "LKR", "NPR", "BDT", "TWD", "CNY",
    "ARS", "CLP", "COP", "PEN", "UYU", "CRC", "PYG", "KZT", "AZN", "GEL", "MNT", "AFN",
    "KHR", "LAK", "MMK", "ETB", "TZS", "UGX", "XCD", "BBD", "JMD", "TTD", "DOP", "HTG",
    "CUP", "BOB", "VES", "GYD", "SRD",
]) { $0.length > $1.length }

private let currencyMarkerPattern = currencyMarkerTokens.map { NSRegularExpression.escapedPattern(for: $0) }.joined(separator: "|")
// \p{L}: Türkçe harfler de harf sayılır; yoksa "PEYNİR 145,00"daki "R" para birimi (ZAR) sanılır.
private let currencyPrefixRegex = regex(#"(?i)(?<!\p{L})(?:"# + currencyMarkerPattern + #")\s*$"#)
private let currencySuffixRegex = regex(#"(?i)^\s*(?:"# + currencyMarkerPattern + #")(?!\p{L})"#)

/// Binlik ayırıcı olarak kullanılan bölünmez / dar / ince boşluklar (fr, cs, sv, fi…).
private let spaceVariants = regex(#"[\u00A0\u2007\u2009\u202F]"#)

/// Önde yazılan KDV oranı ("KDV %20 209,00"): oran ile tutar boşluklu binlik gibi birleşmesin.
/// Sayıdan sonra gelen yüzde ("DPH 21 % 2 100,00") maskelenmez.
private let leadingPercent = regex(#"(?<![0-9])(?<![0-9] )%\s?[0-9]{1,2}(?:[.,][0-9]{1,2})?(?![0-9])"#)

private func blankOut(_ regex: NSRegularExpression, _ text: String) -> String {
    let mutable = NSMutableString(string: text)
    for match in matches(regex, text).reversed() {
        mutable.replaceCharacters(in: match.range, with: String(repeating: " ", count: match.range.length))
    }
    return mutable as String
}

private func maskNoise(_ text: String) -> String {
    let withoutNbsp = replace(spaceVariants, text, with: " ")
    return blankOut(dateOrTime, blankOut(leadingPercent, withoutNbsp))
}

/// Tutarı ondalık basamağa yuvarlar. Yarı değerler yukarı yuvarlanır (Android `HALF_UP`, uygulamanın geri kalanı gibi);
/// çift sayıya yuvarlama 0,125 gibi tutarları 0,12 yapardı.
func roundMoney(_ value: Double, _ fractionDigits: Int) -> Double {
    guard value.isFinite else { return 0 }
    return Money.round(value, fractionDigits: min(max(fractionDigits, 0), 4))
}

/// Para biriminin ondalık basamağına göre binlik/ondalık ayıracını çözer.
func parseReceiptAmount(_ raw: String, fractionDigits: Int) -> Double? {
    var token = replace(spaceVariants, raw.trimmed, with: "")
    for removed in [" ", "'", "’"] { token = token.replacingOccurrences(of: removed, with: "") }
    guard !token.isEmpty else { return nil }
    if token.hasSuffix(".-") || token.hasSuffix(",-") { token.removeLast(2) }
    token = token.trimmingCharacters(in: CharacterSet(charactersIn: ".,"))
    guard !token.isEmpty, token.allSatisfy({ ($0.isASCII && $0.isNumber) || $0 == "." || $0 == "," }) else { return nil }

    let chars = Array(token)
    let lastDot = chars.lastIndex(of: ".") ?? -1
    let lastComma = chars.lastIndex(of: ",") ?? -1
    let separatorIndex = max(lastDot, lastComma)
    if separatorIndex < 0 { return Double(token) }

    let separator = chars[separatorIndex]
    let occurrences = chars.filter { $0 == separator }.count
    let digitsAfter = chars.count - separatorIndex - 1
    let digits = min(max(fractionDigits, 0), 4)

    let useAsDecimal: Bool
    if lastDot >= 0 && lastComma >= 0 { useAsDecimal = true }
    else if occurrences > 1 { useAsDecimal = false }
    else if digits <= 0 { useAsDecimal = digitsAfter != 3 }
    else if digitsAfter == digits { useAsDecimal = true }
    else if digitsAfter == 3 { useAsDecimal = false }
    else { useAsDecimal = (1...digits).contains(digitsAfter) }

    let normalized: String
    if useAsDecimal {
        let integerPart = String(chars[..<separatorIndex]).filter { $0 != "." && $0 != "," }
        let fractionPart = String(chars[(separatorIndex + 1)...]).filter { $0 != "." && $0 != "," }
        normalized = "\(integerPart).\(fractionPart)"
    } else {
        normalized = token.filter { $0 != "." && $0 != "," }
    }
    guard let value = Double(normalized), value.isFinite else { return nil }
    return value
}

private func parseLooseDecimal(_ raw: String) -> Double? {
    Double(raw.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "\u{00A0}", with: "").replacingOccurrences(of: ",", with: "."))
}

private func previousWordBefore(_ units: [unichar], _ startIndex: Int) -> String {
    let skip = Set("*#:;.-".utf16)
    var index = startIndex - 1
    while index >= 0 && (Chars.isWhitespace(units[index]) || skip.contains(units[index])) { index -= 1 }
    let end = index + 1
    while index >= 0 && Chars.isLetter(units[index]) { index -= 1 }
    guard end > index + 1 else { return "" }
    return normalizeForMatch(Chars.string(units[(index + 1)..<end]))
}

private func nextWordAfter(_ units: [unichar], _ endIndex: Int) -> String {
    let skip = Set("*#:;".utf16)
    var index = endIndex
    while index < units.count && (Chars.isWhitespace(units[index]) || skip.contains(units[index])) { index += 1 }
    let start = index
    while index < units.count && (Chars.isLetter(units[index]) || units[index] == 0x00D7) { index += 1 }
    guard index > start else { return "" }
    return normalizeForMatch(Chars.string(units[start..<index]))
}

private func nextNonSpaceChar(_ units: [unichar], _ endIndex: Int) -> unichar? {
    var index = endIndex
    while index < units.count && Chars.isWhitespace(units[index]) { index += 1 }
    return index < units.count ? units[index] : nil
}

private func hasCurrencyMarker(_ text: String, _ start: Int, _ end: Int) -> Bool {
    let before = substring(text, max(0, start - 14), start)
    let after = substring(text, end, min(text.length, end + 14))
    return containsMatch(currencyPrefixRegex, before) || containsMatch(currencySuffixRegex, after)
}

private func detectSign(_ units: [unichar], _ start: Int, _ end: Int) -> Int {
    let minus: unichar = 0x2D, unicodeMinus: unichar = 0x2212
    var before = start - 1
    while before >= 0 && Chars.isWhitespace(units[before]) { before -= 1 }
    if before >= 0 && [minus, unicodeMinus, 0x28].contains(units[before]) { return -1 }
    var after = end
    while after < units.count && Chars.isWhitespace(units[after]) { after += 1 }
    if after < units.count && [minus, unicodeMinus, 0x29].contains(units[after]) { return -1 }
    return 1
}

private struct MoneyToken {
    let value: Double
    let signedValue: Double
    let start: Int
    let end: Int
    let rightX: Float
    let explicitCurrency: Bool
}

private func extractMoneyTokens(_ row: OcrRow, _ currency: CurrencyInfo, allowPlainIntegers: Bool) -> [MoneyToken] {
    var tokens: [MoneyToken] = []
    for cell in row.cells {
        let text = maskNoise(cell.text)
        guard !text.trimmed.isEmpty else { continue }
        let units = text.units
        for match in matches(numberToken, text) {
            let raw = substring(text, match.range.location, NSMaxRange(match.range)).trimmed
            guard !raw.isEmpty else { continue }
            let start = match.range.location
            let end = NSMaxRange(match.range)

            let percent: unichar = 0x25
            if start > 0 && units[start - 1] == percent { continue }
            if nextNonSpaceChar(units, end) == percent { continue }
            if noisePreviousWords.contains(previousWordBefore(units, start)) { continue }
            if unitWords.contains(nextWordAfter(units, end)) { continue }

            let explicit = hasCurrencyMarker(text, start, end)
            let isPlainInteger = !raw.contains { $0 == "." || $0 == "," || $0 == "'" || $0 == "’" || $0 == " " }
            if isPlainInteger && raw.count > 6 { continue }
            if isPlainInteger && !explicit && !allowPlainIntegers { continue }

            guard let value = parseReceiptAmount(raw, fractionDigits: currency.fractionDigits),
                  value.isFinite, abs(value) <= 1_000_000_000 else { continue }
            let sign = detectSign(units, start, end)
            let rightX = Float(cell.left) + Float(end) / Float(max(1, cell.text.length)) * Float(cell.width)
            tokens.append(MoneyToken(value: value, signedValue: sign < 0 ? -value : value, start: start, end: end,
                                     rightX: rightX, explicitCurrency: explicit))
        }
    }
    return tokens
}

// MARK: - Anahtar kelimeler

/// Karşılaştırmaya hazır anahtar kelime: büyük harf, aksansız; CJK ise sınır aranmaz.
private struct Keyword {
    let needle: String
    let cjk: Bool
}

private func keywords(_ list: [String]) -> [Keyword] {
    list.map { word in
        let needle = normalizeKeyword(word)
        return Keyword(needle: needle, cjk: needle.utf16.contains(where: Chars.isCjk))
    }
}

// Listeler Android `ReceiptOcr.kt` ile birebir aynıdır.
private let totalPositiveKeywords = keywords([
    "GENEL TOPLAM", "GENEL TPLM", "TOPLAM TUTAR", "TOPLAM ÖDEME", "TOPLAM ODEME", "ÖDENECEK TUTAR", "ODENECEK TUTAR", "ÖDENEN TUTAR",
    "ODENEN TUTAR", "ÖDENECEK", "ODENECEK", "ÖDENEN", "ODENEN", "TOPLAMI", "TOPLEM", "TOPLM",
    "TPLM", "TOPLAM", "SUMME", "GESAMTBETRAG", "GESAMT", "ENDSUMME", "ZU ZAHLEN", "TOTAL TTC",
    "TOTAL DUE", "TOTAL AMOUNT", "TOTAL PAID", "AMOUNT DUE", "BALANCE DUE", "GRAND TOTAL", "MONTANT TOTAL", "TOTAL A PAGAR",
    "NET A PAYER", "TOTALE COMPLESSIVO", "TOTAL", "TOTALE", "IMPORTE TOTAL", "IMPORTE", "VALOR TOTAL", "VALOR A PAGAR",
    "TOTAL A PAGAR", "DO ZAPŁATY", "DO ZAPLATY", "RAZEM", "SUMA", "合計", "お会計", "お買上計",
    "합계", "총액", "결제금액", "받을금액", "INVOICE TOTAL", "TOTAL PAYABLE", "AMOUNT PAYABLE", "NET PAYABLE",
    "RECHNUNGSBETRAG", "ZAHLBETRAG", "GESAMTSUMME", "ENDBETRAG", "MONTANT TTC", "A PAYER", "MONTANT DU", "TOTAAL",
    "TE BETALEN", "TOTAALBEDRAG", "EINDTOTAAL", "TOTALE FATTURA", "TOTALE DOCUMENTO", "TOTALE DA PAGARE", "TOTAL FACTURA", "TOTAL COMPRA",
    "NALEŻNOŚĆ", "CELKEM", "K ÚHRADĚ", "K PLATBĚ", "FIZETENDŐ", "ÖSSZESEN", "VÉGÖSSZEG", "DE PLATĂ",
    "ΣΥΝΟΛΟ", "ΓΕΝΙΚΟ ΣΥΝΟΛΟ", "ΠΛΗΡΩΤΕΟ", "SYNOLO", "SINOLO", "PLIROTEO", "TOTALT", "ATT BETALA",
    "SUMMA", "SUM", "Å BETALE", "I ALT", "AT BETALE", "YHTEENSÄ", "MAKSETTAVA", "LOPPUSUMMA",
    "合计", "总计", "總計", "应付", "應付", "应收", "應收", "实付",
    "實付", "总金额", "總金額", "請求金額", "お支払金額", "청구금액", "총합계", "CƏMİ",
    "YEKUN", "ÖDƏNİLƏCƏK",
])

private let totalHardMaskKeywords = keywords([
    "TOPLAM KDV", "TOPKDV", "TOP KDV", "ARA TOPLAM", "SUBTOTAL", "SUB-TOTAL", "SUB TOTAL", "ZWISCHENSUMME",
    "SOUS-TOTAL", "SOUS TOTAL", "MATRAH", "KDV", "VAT", "SALES TAX", "TAX", "MWST",
    "TVA", "IVA", "GST", "HST", "PST", "NETTO", "BRUTTO", "HT",
    "PARA ÜSTÜ", "PARA USTU", "CHANGE", "RÜCKGELD", "RUCKGELD", "RENDU", "NAKİT", "NAKIT",
    "CASH", "KREDİ KARTI", "KREDI KARTI", "CREDIT CARD", "DEBIT CARD", "BANKA KARTI", "VISA", "MASTERCARD",
    "AMEX", "CARD", "TAX ID", "VKN", "TCKN", "PTU", "SUBTOTALE", "PODSUMA",
    "TROCO", "DINHEIRO", "CARTÃO", "CARTAO", "PIX", "QTD", "QTDE", "QUANTIDADE",
    "TRIBUTOS", "RESZTA", "GOTÓWKA", "GOTOWKA", "KARTA", "SPRZEDAŻ", "SPRZEDAZ", "RESTO",
    "CONTANTE", "CONTANTI", "PAGAMENTO", "IMPORTO PAGATO", "BANCOMAT", "CARTA DI CREDITO", "CARTA DI DEBITO", "NON RISCOSSO",
    "小計", "消費税", "内税", "外税", "お預り", "お釣り", "소계", "부가세",
    "거스름돈", "SUBTOTAAL", "BTW", "EXCL", "EXKL", "MOMS", "MVA", "ALV",
    "VEROTON", "DPH", "ZÁKLAD", "MEZISOUČET", "ÁFA", "RÉSZÖSSZESEN", "ΦΠΑ", "FPA",
    "ΜΕΡΙΚΟ ΣΥΝΟΛΟ", "ΚΑΘΑΡΗ", "ƏDV", "CGST", "SGST", "IGST", "UTGST", "CESS",
    "NET TOTAL", "TAXABLE", "IMPONIBILE", "IMPONIBLE", "MELLANSUMMA", "DELSUM", "VÄLISUMMA", "小计",
    "対象", "税额", "稅額", "税金", "增值税", "공급가액", "과세", "QTY",
    "TOTAL ITEMS", "SAVINGS", "YOU SAVED", "DEBIT", "PIN", "WISSELGELD", "CONTANT", "BANCONTACT",
    "CB", "ESPECES", "CARTE BANCAIRE", "PAIEMENT", "EFECTIVO", "CAMBIO", "TARJETA", "ENTREGADO",
    "MULTIBANCO", "NUMERARIO", "KORT", "BANKKORT", "KONTANT", "VÄXEL", "VEKSEL", "DANKORT",
    "BYTTEPENGE", "KORTTI", "PANKKIKORTTI", "KÄTEINEN", "VAIHTORAHA", "PLATBA", "HOTOVOST", "VRÁCENO",
    "KÉSZPÉNZ", "KÁRTYA", "BANKKÁRTYA", "VISSZAJÁRÓ", "NUMERAR", "REST", "ΜΕΤΡΗΤΑ", "ΚΑΡΤΑ",
    "ΡΕΣΤΑ", "EFTPOS", "NETS", "PAYNOW", "TENDERED", "UPI", "TWINT", "KARTE",
    "GEG.", "GEGEBEN", "BAR EUR", "BAR CHF", "BARGELD", "EC-KARTE", "GIROCARD", "KARTENZAHLUNG",
    "NAĞD", "NAĞDSIZ", "QALIQ", "现金", "現金", "实收", "實收", "找零",
    "找贖", "微信", "支付宝", "八達通", "OCTOPUS", "信用卡", "刷卡", "카드",
    "현금", "승인",
])

private let taxKeywords = keywords([
    "TOPLAM KDV", "TOPKDV", "TOP KDV", "KDV", "VAT", "SALES TAX", "TAX", "MWST",
    "TVA", "IVA", "GST", "HST", "PST", "UST", "PTU", "TRIBUTOS",
    "消費税", "内税", "外税", "부가세", "BTW", "MOMS", "MVA", "ALV",
    "DPH", "ÁFA", "ΦΠΑ", "FPA", "ƏDV", "CGST", "SGST", "IGST",
    "UTGST", "CESS", "IEPS", "税额", "稅額", "税金", "增值税",
])

private let subtotalKeywords = keywords([
    "ARA TOPLAM", "SUBTOTAL", "SUB-TOTAL", "SUB TOTAL", "ZWISCHENSUMME", "SOUS-TOTAL", "SOUS TOTAL", "SUBTOTALE",
    "PODSUMA", "SPRZEDAŻ OPODATKOWANA", "SPRZEDAZ OPODATKOWANA", "SPRZEDAŻ OPOD", "SPRZEDAZ OPOD", "小計", "소계", "SUBTOTAAL",
    "NETTOBETRAG", "NETTOSUMME", "IMPONIBILE", "BASE IMPONIBLE", "BASE TRIBUTÁVEL", "MEZISOUČET", "ZÁKLAD DANĚ", "RÉSZÖSSZESEN",
    "NETTÓ ÖSSZESEN", "ΜΕΡΙΚΟ ΣΥΝΟΛΟ", "ΚΑΘΑΡΗ ΑΞΙΑ", "MELLANSUMMA", "DELSUM", "VÄLISUMMA", "VEROTON", "TAXABLE VALUE",
    "TAXABLE AMOUNT", "NET TOTAL", "TOTAL HT", "MONTANT HT", "TOTAL FĂRĂ TVA", "WARTOŚĆ NETTO", "EXCL", "EXKL",
    "EXCLUDING", "小计", "対象", "공급가액", "과세물품",
])

private let discountKeywords = keywords([
    "İNDİRİM", "INDIRIM", "DISCOUNT", "RABATT", "REMISE", "REBATE", "PROMOSYON", "CASHBACK",
    "DESCUENTO", "SCONTO", "DESCONTO", "DESCONTOS", "RABAT", "OPUST", "値引", "割引",
    "할인", "KORTING", "ALENNUS", "SLEVA", "KEDVEZMÉNY", "REDUCERE", "ΕΚΠΤΩΣΗ", "AHORRO",
    "SAVINGS", "YOU SAVED", "优惠", "優惠", "折扣", "ENDİRİM",
])

private let paymentKeywords = keywords([
    "NAKİT", "NAKIT", "CASH", "KREDİ KARTI", "KREDI KARTI", "CREDIT CARD", "KART", "SATIŞ TUTARI",
    "SATIS TUTARI", "ONAY KODU", "PROVİZYON", "PROVIZYON", "DEBIT CARD", "BANKA KARTI", "VISA", "MASTERCARD",
    "AMEX", "PARA ÜSTÜ", "PARA USTU", "CHANGE", "RÜCKGELD", "RUCKGELD", "RENDU", "CARD",
    "DINHEIRO", "TROCO", "CARTÃO", "CARTAO", "PIX", "GOTÓWKA", "GOTOWKA", "RESZTA",
    "KARTA", "RESTO", "CONTANTE", "CONTANTI", "PAGAMENTO", "IMPORTO PAGATO", "BANCOMAT", "CARTA DI CREDITO",
    "CARTA DI DEBITO", "NON RISCOSSO", "お預り", "お釣り", "クレジット", "DEBIT", "PIN", "WISSELGELD",
    "CONTANT", "BANCONTACT", "CB", "ESPECES", "CARTE BANCAIRE", "PAIEMENT", "EFECTIVO", "CAMBIO",
    "TARJETA", "ENTREGADO", "MULTIBANCO", "NUMERARIO", "MB WAY", "KORT", "BANKKORT", "KONTANT",
    "VÄXEL", "VEKSEL", "DANKORT", "BYTTEPENGE", "KORTTI", "PANKKIKORTTI", "KÄTEINEN", "VAIHTORAHA",
    "PLATBA", "HOTOVOST", "VRÁCENO", "KÉSZPÉNZ", "KÁRTYA", "BANKKÁRTYA", "VISSZAJÁRÓ", "NUMERAR",
    "REST", "ΜΕΤΡΗΤΑ", "ΚΑΡΤΑ", "ΡΕΣΤΑ", "EFTPOS", "NETS", "PAYNOW", "TENDERED",
    "UPI", "TWINT", "KARTE", "GEG.", "GEGEBEN", "BAR EUR", "BAR CHF", "BARGELD",
    "EC-KARTE", "GIROCARD", "KARTENZAHLUNG", "NAĞD", "NAĞDSIZ", "QALIQ", "现金", "現金",
    "实收", "實收", "找零", "找贖", "微信", "支付宝", "八達通", "OCTOPUS",
    "信用卡", "刷卡", "카드", "현금", "승인",
])

private let depositKeywords = keywords([
    "PFAND", "LEERGUT", "CONSIGNE", "DEPOZİTO", "DEPOZITO", "DEPOSIT", "STATIEGELD", "PANT",
    "PANTTI", "ZÁLOHA", "BETÉTDÍJ", "KAUCJA", "SGR", "CRV",
])

private let headerKeywords = keywords([
    "RECEIPT", "INVOICE", "FİŞ", "FIS", "TARİH", "TARIH", "DATE", "SAAT",
    "TIME", "MERSİS", "MERSIS", "VKN", "TCKN", "TEL", "PHONE", "CASHIER",
    "KASİYER", "KASIYER", "STORE", "MAĞAZA", "MAGAZA", "ADDRESS", "ADRES", "WELCOME",
    "THANK YOU", "WWW", "HTTP", "FATURA NO", "CNPJ", "CPF", "CUPOM", "NIP",
    "REGON", "PARAGON", "PARTITA IVA", "CODICE FISCALE", "DOCUMENTO COMMERCIALE", "SCONTRINO", "HOŞGELDİNİZ", "HOSGELDINIZ",
    "HOŞ GELDİNİZ", "HOS GELDINIZ", "İYİ GÜNLER", "IYI GUNLER", "TEŞEKKÜR", "TESEKKUR", "TEŞEKKÜRLER", "TESEKKURLER",
    "SATIŞ FİŞİ", "SATIS FISI", "BİLGİ FİŞİ", "BILGI FISI", "E-ARŞİV", "E-ARSIV", "Z NO", "EKÜ",
    "EKU", "V.D", "V.NO", "VERGİ DAİRESİ", "VERGI DAIRESI", "PUAN", "MONEY", "PARAF",
    "BONUS", "RECHNUNG", "RECHNUNGSNUMMER", "RECHNUNGSDATUM", "KUNDENNUMMER", "FACTURE", "FACTUUR", "FACTUURNUMMER",
    "FATTURA", "FACTURA", "FAKTURA", "SZÁMLA", "FACTURĂ", "LASKU", "ΤΙΜΟΛΟΓΙΟ", "ΑΠΟΔΕΙΞΗ",
    "BON FISCAL", "ÚČTENKA", "KVITTO", "KVITTERING", "KUITTI", "請求書", "领收", "发票",
    "發票", "영수증", "거래명세서", "收银员", "收銀員", "QƏBZ",
])

private let taxIdKeywords = keywords([
    "ABN", "ACN", "GSTIN", "GST NO", "GST REG", "VAT NO", "VAT REG", "TVA BE",
    "TVA INTRA", "N° TVA", "SIRET", "SIREN", "BTW NR", "BTW-NR", "KVK", "UID",
    "UST-ID", "UST-IDNR", "STEUERNUMMER", "STEUER-NR", "MWST-NR", "PARTITA IVA", "P.IVA", "CIF",
    "NIF", "NIPC", "CUI:", "CUI RO", "C.U.I", "COD FISCAL", "RFC", "IČO",
    "DIČ", "ADÓSZÁM", "ORG.NR", "ORGNR", "ORG NR", "FORETAKSREGISTERET", "MVA-NR", "CVR",
    "SE-NR", "Y-TUNNUS", "ΑΦΜ", "AFM", "ΔΟΥ", "VÖEN", "TAX ID", "UEN",
    "登録番号", "사업자번호", "사업자등록번호", "统一社会信用代码", "税号", "統一編號",
])

private let roundingKeywords = keywords([
    "ROUNDING", "RUNDUNG", "AFRONDING", "AFRUNDING", "ÖRESAVRUNDNING", "ÖRESUTJÄMNING", "AVRUNDING", "PYÖRISTYS",
    "ZAOKROUHLENÍ", "KEREKÍTÉS", "ARRONDI", "ARREDONDAMENTO", "ARROTONDAMENTO", "REDONDEO", "端数",
])

private let percentRegex = regex(#"%\s*[0-9]{1,2}"#)
private let unitTokenRegex = regex(#"(?i)(?<![\p{L}\p{N}])(?:ADET|AD|KG|GR|G|STK|PC|PCS|PCE|L|LT|ML|CL|MG|KGM|M2|PK|PAKET|KUTU)(?![\p{L}\p{N}])"#)
private let loneXRegex = regex(#"(?i)(?<![A-Za-z])[x×](?![A-Za-z])"#)
private let currencyNameRegex = regex(#"(?i)(?<!\p{L})(?:"# + currencyMarkerPattern + #")(?!\p{L})"#)
private let quantityValueRegex = regex(#"(?i)(?<![0-9])([0-9]+(?:[.,][0-9]+)?)\s*(?:[x×]|ADET\b|AD\b|KG\b|GR\b|STK\b|PC\b|PCS\b|PCE\b|L\b|LT\b|ML\b|CL\b|MG\b|KGM\b)"#)
private let bracketRegex = regex(#"[*#:;()\[\]{}]+"#)
private let whitespaceRegex = regex(#"\s+"#)

/// Bilinen mağaza: OCR'nin karıştırdığı yazımlar, görünen ad ve (marketse) ortak fiyat listesindeki zincir kimliği.
private struct KnownMerchant {
    let tokens: [String]
    let name: String
    var chainId: String? = nil
}

private let knownMerchants: [KnownMerchant] = [
    KnownMerchant(tokens: ["ŞOK", "SOK", "S0K", "ŞOK MARKETLER", "SOK MARKETLER"], name: "Şok Market", chainId: "sok"),
    KnownMerchant(tokens: ["BİM", "BIM", "B1M", "BİRLEŞİK MAĞAZALAR", "BIRLESIK MAGAZALAR"], name: "BİM Market", chainId: "bim"),
    KnownMerchant(tokens: ["A1O1", "A101", "4101", "A 101", "YENİ MAĞAZACILIK", "YENI MAGAZACILIK"], name: "A101", chainId: "a101"),
    // Macrocenter Migros'a ait ama fiyatları ayrıdır.
    KnownMerchant(tokens: ["MACROCENTER", "MACRO CENTER"], name: "Macrocenter", chainId: "macrocenter"),
    KnownMerchant(tokens: ["MİGROS", "MIGROS", "M1GROS", "41R0S", "MİGROS JET", "MIGROS JET"], name: "Migros", chainId: "migros"),
    // CarrefourSA yalnızca Türkiye'deki ortaklıktır; diğer ülkelerin fişlerinde "CARREFOUR" yazar.
    KnownMerchant(tokens: ["CARREFOURSA", "CARREFOUR SA", "CARREFOUR SABANCI"], name: "CarrefourSA", chainId: "carrefoursa"),
    KnownMerchant(tokens: ["CARREFOUR"], name: "Carrefour", chainId: "carrefour"),
    KnownMerchant(tokens: ["ESSELUNGA"], name: "Esselunga", chainId: "esselunga"),
    KnownMerchant(tokens: ["CONAD"], name: "Conad", chainId: "conad"),
    KnownMerchant(tokens: ["EUROSPIN"], name: "Eurospin", chainId: "eurospin"),
    KnownMerchant(tokens: ["IPERCOOP", "COOP"], name: "Coop", chainId: "coop"),
    KnownMerchant(tokens: ["FİLE MARKET", "FILE MARKET", "FİLE", "FILE"], name: "File Market", chainId: "file"),
    KnownMerchant(tokens: ["TARIM KREDİ", "TARIM KREDI"], name: "Tarım Kredi", chainId: "tarim-kredi"),
    KnownMerchant(tokens: ["HAKMAR"], name: "Hakmar", chainId: "hakmar"),
    KnownMerchant(tokens: ["BİZİM TOPTAN", "BIZIM TOPTAN"], name: "Bizim Toptan", chainId: "bizim-toptan"),
    KnownMerchant(tokens: ["METRO GROSMARKET", "METRO GROSMARKET"], name: "Metro", chainId: "metro"),
    KnownMerchant(tokens: ["ONUR MARKET"], name: "Onur Market", chainId: "onur"),
    KnownMerchant(tokens: ["MOPAŞ", "MOPAS"], name: "Mopaş", chainId: "mopas"),
    KnownMerchant(tokens: ["OPET"], name: "Opet"),
    KnownMerchant(tokens: ["SHELL"], name: "Shell"),
    KnownMerchant(tokens: ["PETROL OFİSİ", "PETROL OFISI"], name: "Petrol Ofisi"),
    KnownMerchant(tokens: ["WALMART"], name: "Walmart", chainId: "walmart"),
    KnownMerchant(tokens: ["TARGET"], name: "Target", chainId: "target"),
    KnownMerchant(tokens: ["TESCO"], name: "Tesco", chainId: "tesco"),
    KnownMerchant(tokens: ["ALDI"], name: "Aldi", chainId: "aldi"),
    KnownMerchant(tokens: ["LIDL"], name: "Lidl", chainId: "lidl"),
    KnownMerchant(tokens: ["COSTCO"], name: "Costco", chainId: "costco"),
    KnownMerchant(tokens: ["STARBUCKS"], name: "Starbucks"),
    KnownMerchant(tokens: ["BURGER KING"], name: "Burger King"),
    KnownMerchant(tokens: ["MCDONALD"], name: "McDonald's"),
    KnownMerchant(tokens: ["KFC"], name: "KFC"),
    KnownMerchant(tokens: ["DOMINO"], name: "Domino's"),
    KnownMerchant(tokens: ["DECATHLON"], name: "Decathlon"),
    KnownMerchant(tokens: ["TRENDYOL"], name: "Trendyol"),
    KnownMerchant(tokens: ["HEPSİBURADA", "HEPSIBURADA"], name: "Hepsiburada"),
    KnownMerchant(tokens: ["GETİR", "GETIR"], name: "Getir"),
    KnownMerchant(tokens: ["YEMEKSEPETİ", "YEMEKSEPETI"], name: "Yemeksepeti"),
    // Diğer ülkelerin büyük zincirleri: ilk satır tüzel unvan, büyük harfli logo ya da şube adı
    // olduğunda ad buradan gelir. Ortak fiyat listesi yalnızca Türkiye zincirleri için kurulu
    // olduğundan bunlara zincir kimliği verilmez.
    KnownMerchant(tokens: ["ALBERT HEIJN"], name: "Albert Heijn"),
    KnownMerchant(tokens: ["ALBERT ČESKÁ REPUBLIKA", "ALBERT CESKA REPUBLIKA", "ALBERT HYPERMARKET", "ALBERT SUPERMARKET"], name: "Albert"),
    KnownMerchant(tokens: ["REWE"], name: "REWE"),
    KnownMerchant(tokens: ["EDEKA"], name: "EDEKA"),
    KnownMerchant(tokens: ["KAUFLAND"], name: "Kaufland"),
    KnownMerchant(tokens: ["BILLA"], name: "Billa"),
    KnownMerchant(tokens: ["SPAR"], name: "Spar"),
    KnownMerchant(tokens: ["DELHAIZE"], name: "Delhaize"),
    KnownMerchant(tokens: ["E.LECLERC", "E LECLERC", "LECLERC"], name: "E.Leclerc"),
    KnownMerchant(tokens: ["AUCHAN"], name: "Auchan"),
    KnownMerchant(tokens: ["MERCADONA"], name: "Mercadona"),
    KnownMerchant(tokens: ["PINGO DOCE"], name: "Pingo Doce"),
    KnownMerchant(tokens: ["OXXO"], name: "OXXO"),
    KnownMerchant(tokens: ["BIEDRONKA"], name: "Biedronka"),
    KnownMerchant(tokens: ["ŻABKA", "ZABKA"], name: "Żabka"),
    KnownMerchant(tokens: ["SAINSBURY'S", "SAINSBURYS"], name: "Sainsbury's"),
    KnownMerchant(tokens: ["WOOLWORTHS"], name: "Woolworths"),
    KnownMerchant(tokens: ["PAK'NSAVE", "PAKNSAVE", "PAK N SAVE"], name: "PAK'nSAVE"),
    KnownMerchant(tokens: ["FAIRPRICE"], name: "FairPrice"),
    KnownMerchant(tokens: ["DMART", "D-MART", "D MART"], name: "DMart"),
    KnownMerchant(tokens: ["PICK N PAY", "PICKNPAY"], name: "Pick n Pay"),
    KnownMerchant(tokens: ["SHOPRITE"], name: "Shoprite"),
    KnownMerchant(tokens: ["ICA SUPERMARKET", "ICA KVANTUM", "ICA MAXI", "ICA NÄRA"], name: "ICA"),
    KnownMerchant(tokens: ["REMA 1000"], name: "Rema 1000"),
    KnownMerchant(tokens: ["PRISMA"], name: "Prisma"),
    KnownMerchant(tokens: ["ΑΒ ΒΑΣΙΛΟΠΟΥΛΟΣ", "ΒΑΣΙΛΟΠΟΥΛΟΣ", "AB VASSILOPOULOS"], name: "AB Vassilopoulos"),
    KnownMerchant(tokens: ["ΣΚΛΑΒΕΝΙΤΗΣ", "SKLAVENITIS"], name: "Sklavenitis"),
    KnownMerchant(tokens: ["GS25"], name: "GS25"),
    KnownMerchant(tokens: ["WELLCOME", "惠康"], name: "Wellcome"),
    KnownMerchant(tokens: ["PARKNSHOP", "百佳"], name: "PARKnSHOP"),
    KnownMerchant(tokens: ["BRAVO SUPERMARKET"], name: "Bravo"),
]

/// Ortak fiyat listesindeki Türkiye zincirleri: başka para birimli fişte (İsviçre Migros'u) kimlik verilmez.
private let turkishChainIds: Set<String> = [
    "sok", "bim", "a101", "macrocenter", "migros", "carrefoursa", "file", "tarim-kredi", "hakmar",
    "bizim-toptan", "metro", "onur", "mopas",
]

// ICU'da büyük/küçük harf duyarsızlığı Unicode'a göredir (Kotlin'deki (?iu) karşılığı).
private let legalSuffixRegex = regex(#"(?i)(?<![\p{L}\p{N}])(?:T\.A\.Ş\.?|A\.Ş\.?|LTD\.?|ŞTİ\.?|STİ\.?|TİC\.?|TIC\.?|A\.S\.?|STI\.?|MAGAZACILIK|MAĞAZACILIK|ANONİM|ANONIM|ŞİRKETİ|SİRKETİ|SIRKETI|LİMİTED|LIMITED|SAN\.?|VE|INC\.?|CORP\.?|LLC|GMBH|S\.P\.A\.?|S\.R\.L\.?|SRL|S\.A\.|"# +
    // de/ch/at, fr, nl/be, es, pt-BR, mx, pl, cs, hu, el, sv/nb/da, fi, en (in/za/au), az
    #"AG|KG|OHG|E\.K\.|SARL|SAS|EURL|B\.V\.?|BV|N\.V\.?|NV|BVBA|S\.L\.U?\.?|SL|LTDA\.?|S\.A\. DE C\.V\.|SA DE CV|DE C\.V\.|"# +
    #"SP\. Z O\.O\.?|SP\.Z O\.O\.?|S\.R\.O\.?|SPOL\.|V\.O\.S\.|KFT\.?|ZRT\.?|NYRT\.?|BT\.?|Α\.Ε\.?|A\.E\.|Ε\.Π\.Ε\.?|"# +
    #"AB|ASA|AS|A/S|APS|OY|OYJ|PTY|PVT|PLC|MMC|ASC)(?![\p{L}\p{N}])"#)

// Japonca, Korece ve Çince şirket türleri ada bitişik yazılır; kelime sınırı aranmaz.
private let cjkLegalSuffixRegex = regex(#"株式会社|有限会社|合同会社|\(株\)|（株）|㈱|\(有\)|（有）|\(주\)|（주）|㈜|주식회사|股份有限公司|有限责任公司|有限責任公司|有限公司"#)

/// Latin ve Yunan harflerindeki aksanları atar ("NET À PAYER" → "NET A PAYER", "ΣΎΝΟΛΟ" → "ΣΥΝΟΛΟ").
/// Kana ve Hangul'a dokunulmaz; "Ł", "Ø", "Ə" gibi ayrışmayan harfler kalır (Android `foldDiacritics`).
private func foldDiacritics(_ value: String) -> String {
    guard value.unicodeScalars.contains(where: { !$0.isASCII }) else { return value }
    var scalars = String.UnicodeScalarView()
    var foldable = false
    for scalar in value.decomposedStringWithCanonicalMapping.unicodeScalars {
        if scalar.properties.generalCategory == .nonspacingMark {
            if foldable { continue }
        } else {
            switch scalar.value {
            // Latin ve Yunan blokları (Kotlin UnicodeScript.LATIN / GREEK karşılığı)
            case 0x41...0x5A, 0x61...0x7A, 0xC0...0x24F, 0x1E00...0x1EFF, 0x2C60...0x2C7F, 0xA720...0xA7FF,
                 0x370...0x3FF, 0x1F00...0x1FFF:
                foldable = true
            default:
                foldable = false
            }
        }
        scalars.append(scalar)
    }
    return String(scalars).precomposedStringWithCanonicalMapping
}

/// Anahtar kelime karşılaştırması için: büyük harf + aksansız.
private func normalizeKeyword(_ value: String) -> String { foldDiacritics(normalizeForMatch(value)) }

private func containsAnyKeyword(_ text: String, _ keywords: [Keyword]) -> Bool {
    let haystack = normalizeKeyword(text)
    return keywords.contains { keyword in
        guard !keyword.needle.isEmpty else { return false }
        // CJK metinlerde kelime boşluğu yoktur ("合計金額"); sınır kontrolü yapılmaz.
        if keyword.cjk { return haystack.contains(keyword.needle) }
        return containsBounded(haystack, keyword.needle)
    }
}

// Türk fişlerindeki kısaltma "TOP *45,00" yalnızca satır başındaysa toplamdır; "Tip Top Bread" ürün adıdır.
private let turkishTopPrefix = regex(#"^[^\p{L}0-9]*TOP(?!\p{L})"#)

private func isTaxRow(_ text: String) -> Bool { containsAnyKeyword(text, taxKeywords) }
private func isSubtotalRow(_ text: String) -> Bool { containsAnyKeyword(text, subtotalKeywords) }
private func isDiscountRow(_ text: String) -> Bool { containsAnyKeyword(text, discountKeywords) }
private func isPaymentRow(_ text: String) -> Bool { containsAnyKeyword(text, paymentKeywords) }
private func isDepositRow(_ text: String) -> Bool { containsAnyKeyword(text, depositKeywords) }
private func isTaxIdRow(_ text: String) -> Bool { containsAnyKeyword(text, taxIdKeywords) }
private func isRoundingRow(_ text: String) -> Bool { containsAnyKeyword(text, roundingKeywords) }
private func isHeaderRow(_ text: String) -> Bool { containsAnyKeyword(text, headerKeywords) || isTaxIdRow(text) }
// İndirim toplamı ("TOPLAM İNDİRİM", "Total savings") ve vergi numarası satırı toplam değildir.
private func isTotalRow(_ text: String) -> Bool {
    (containsAnyKeyword(text, totalPositiveKeywords) || containsMatch(turkishTopPrefix, normalizeForMatch(text)))
        && !containsAnyKeyword(text, totalHardMaskKeywords) && !isDiscountRow(text) && !isTaxIdRow(text)
}
private func isNonItemRow(_ text: String) -> Bool {
    isTotalRow(text) || isTaxRow(text) || isSubtotalRow(text) || isDiscountRow(text) || isPaymentRow(text)
        || isHeaderRow(text) || isRoundingRow(text)
}

// MARK: - Satırlar, toplam, kalemler

private func groupIntoRows(_ lines: [OcrLine]) -> [OcrRow] {
    guard !lines.isEmpty else { return [] }
    let sorted = stableSorted(lines) { $0.centerY != $1.centerY ? $0.centerY < $1.centerY : $0.left < $1.left }
    var groups: [[OcrLine]] = []
    for line in sorted {
        // Tolerans içindeki gruplardan dikeyde en yakını seçilir: sık basılmış fişte bir tutar üstteki satıra kaymaz.
        var bestIndex: Int?
        var bestDistance = Float.greatestFiniteMagnitude
        for (index, group) in groups.enumerated() {
            let reference = group[0]
            let tolerance = max(6, Float(max(reference.height, line.height)) * 0.6)
            let distance = abs(reference.centerY - line.centerY)
            if distance <= tolerance && distance < bestDistance {
                bestIndex = index
                bestDistance = distance
            }
        }
        if let index = bestIndex {
            groups[index].append(line)
        } else {
            groups.append([line])
        }
    }
    return stableSorted(groups.map { OcrRow(cells: stableSorted($0) { $0.left < $1.left }) }) { $0.top < $1.top }
}

private let strongTotalKeywords = keywords([
    "GENEL TOPLAM", "GRAND TOTAL", "ZU ZAHLEN", "AMOUNT DUE", "BALANCE DUE", "TOTAL TTC", "NET A PAYER", "GESAMTBETRAG",
    "VALOR A PAGAR", "TOTAL A PAGAR", "DO ZAPŁATY", "DO ZAPLATY", "TOTALE COMPLESSIVO",
    "INVOICE TOTAL", "TOTAL PAYABLE", "AMOUNT PAYABLE", "NET PAYABLE", "RECHNUNGSBETRAG",
    "ZAHLBETRAG", "MONTANT TTC", "A PAYER", "TE BETALEN", "TOTALE FATTURA", "TOTALE DA PAGARE",
    "IMPORTE TOTAL", "K ÚHRADĚ", "FIZETENDŐ", "DE PLATĂ", "ΠΛΗΡΩΤΕΟ", "ΓΕΝΙΚΟ ΣΥΝΟΛΟ",
    "ATT BETALA", "Å BETALE", "AT BETALE", "MAKSETTAVA", "請求金額", "청구금액",
    "应付", "應付", "应收", "應收", "ÖDƏNİLƏCƏK",
])
private let mediumTotalKeywords = keywords([
    "TOPLAM", "TOP", "TOTAL", "SUMME", "GESAMT", "TOTALE", "IMPORTE", "ÖDENECEK", "ODENECEK", "SUMA", "RAZEM",
    "TOTAAL", "TOTALT", "SUMMA", "I ALT", "YHTEENSÄ", "CELKEM", "ÖSSZESEN", "ΣΥΝΟΛΟ", "SYNOLO",
    "合计", "总计", "總計", "合計", "합계", "CƏMİ", "YEKUN",
])
private let taxTotalKeywords = keywords([
    "TOPLAM", "TOTAL", "SUMME", "GESAMT", "SUMA", "TOTAAL", "CELKEM", "ÖSSZESEN", "I ALT", "YHTEENSÄ", "ΣΥΝΟΛΟ", "CƏMİ",
])

private func totalKeywordScore(_ text: String) -> Float {
    if containsAnyKeyword(text, strongTotalKeywords) { return 30 }
    if containsAnyKeyword(text, mediumTotalKeywords) { return 20 }
    return 10
}

private struct TotalCandidate {
    let amount: Double
    let score: Float
}

/// Toplamın tutarlılık denetimi için fişten okunan diğer bilgiler.
private struct TotalEvidence {
    let items: [ReceiptItem]
    let tax: Double
    let discount: Double
    /// Kart / nakit satırlarındaki tutarlar (para üstü hariç).
    let payments: [Double]

    var itemsSum: Double { items.reduce(0) { $0 + $1.amount } }

    /// Kalemler toplamıyla (KDV ve indirim dahil ya da hariç) uyuşuyor mu?
    func matchesItems(_ amount: Double) -> Bool {
        guard !items.isEmpty else { return false }
        let sum = itemsSum
        return [sum, sum + tax, sum - discount, sum - discount + tax].contains { amountsMatch($0, amount) }
    }

    /// KDV tutarına eşit ya da ondan küçük bir tutar fiş toplamı olamaz ("TOPKDV *36,50" kayması).
    /// (En pahalı kalemle karşılaştırılmaz: OCR fazladan fiyat benzeri satır okuyabilir.)
    func isImplausible(_ amount: Double) -> Bool {
        guard tax > 0, !matchesItems(amount) else { return false }
        return amountsMatch(amount, tax) || amount < tax
    }
}

private let changeKeywords = keywords([
    "PARA ÜSTÜ", "PARA USTU", "CHANGE", "RÜCKGELD", "RUCKGELD", "RENDU", "TROCO", "RESZTA", "RESTO", "CAMBIO",
    "WISSELGELD", "VÄXEL", "VEKSEL", "BYTTEPENGE", "VAIHTORAHA", "VRÁCENO", "VISSZAJÁRÓ", "REST", "ΡΕΣΤΑ",
    "QALIQ", "找零", "找贖", "お釣り", "거스름돈",
])

private func paymentAmounts(_ rows: [OcrRow], _ currency: CurrencyInfo) -> [Double] {
    rows.filter { isPaymentRow($0.text) && !containsAnyKeyword($0.text, changeKeywords) && !isHeaderRow($0.text) }
        .compactMap { lastTokenValue($0, currency) }
        .filter { $0 > 0 }
}

private func findTotalCandidate(_ rows: [OcrRow], _ currency: CurrencyInfo, _ evidence: TotalEvidence) -> TotalCandidate? {
    guard !rows.isEmpty else { return nil }
    let pageTop = rows.map(\.top).min()!
    let pageBottom = rows.map(\.bottom).max()!
    let pageHeight = Float(max(1, pageBottom - pageTop))
    let maxHeight = Float(max(1, rows.map(\.height).max()!))
    var best: TotalCandidate?

    for (index, row) in rows.enumerated() where isTotalRow(row.text) {
        var token = firstMax(extractMoneyTokens(row, currency, allowPlainIntegers: true)) { $0.rightX }
        if token == nil, index + 1 < rows.count, !isNonItemRow(rows[index + 1].text) {
            token = firstMax(extractMoneyTokens(rows[index + 1], currency, allowPlainIntegers: true)) { $0.rightX }
        }
        guard let token else { continue }
        let positionScore = min(max((row.centerY - Float(pageTop)) / pageHeight, 0), 1) * 100
        let heightScore = min(max(Float(row.height) / maxHeight, 0), 1) * 30
        let amount = abs(token.signedValue)
        let amountScore = Float(min(amount, 1_000_000) / 1_000_000 * 2)
        // Kalemler ya da kart/nakit tutarıyla uyuşan aday öne geçer; KDV'ye eşit ya da kalemden küçük olan geri düşer.
        var evidenceScore: Float = 0
        if evidence.matchesItems(amount) { evidenceScore += 40 }
        if evidence.payments.contains(where: { amountsMatch($0, amount) }) { evidenceScore += 25 }
        if evidence.isImplausible(amount) { evidenceScore -= 200 }
        let score = positionScore + heightScore + totalKeywordScore(row.text) + amountScore + evidenceScore
        if best == nil || score > best!.score { best = TotalCandidate(amount: amount, score: score) }
    }
    guard let found = best, evidence.isImplausible(found.amount) else { return best }
    // Toplam satırı yalnızca olanaksız bir tutar verdiyse: kalemlerle uyuşan kart/nakit tutarı, yoksa kalemler toplamı.
    if let payment = evidence.payments.last(where: { evidence.matchesItems($0) && !evidence.isImplausible($0) }) {
        return TotalCandidate(amount: payment, score: found.score)
    }
    if let payment = evidence.payments.max(), !evidence.isImplausible(payment) {
        return TotalCandidate(amount: payment, score: found.score)
    }
    return evidence.items.isEmpty ? best : nil
}

private func lastTokenValue(_ row: OcrRow, _ currency: CurrencyInfo) -> Double? {
    firstMax(extractMoneyTokens(row, currency, allowPlainIntegers: true)) { $0.rightX }.map { abs($0.signedValue) }
}

private func extractTaxAmount(_ rows: [OcrRow], _ currency: CurrencyInfo) -> Double {
    // Başlık ve vergi numarası satırları ("Faktura VAT nr FV/12/2026", "Org.nr … MVA") vergi tutarı değildir.
    let taxRows = rows.filter { isTaxRow($0.text) && !isSubtotalRow($0.text) && !isDiscountRow($0.text) && !isHeaderRow($0.text) }
    guard !taxRows.isEmpty else { return 0 }
    if let totalTaxRow = taxRows.last(where: { containsAnyKeyword($0.text, taxTotalKeywords) }),
       let value = lastTokenValue(totalTaxRow, currency) {
        return roundMoney(value, currency.fractionDigits)
    }
    let values = taxRows.compactMap { lastTokenValue($0, currency) }.filter { $0 > 0 }
    return roundMoney(values.reduce(0, +), currency.fractionDigits)
}

private func extractDiscountAmount(_ rows: [OcrRow], _ currency: CurrencyInfo) -> Double {
    let values = rows.filter { isDiscountRow($0.text) }.compactMap { lastTokenValue($0, currency) }.filter { $0 > 0 }
    return roundMoney(values.reduce(0, +), currency.fractionDigits)
}

private func extractQuantity(_ text: String) -> Double? {
    guard let match = quantityValueRegex.firstMatch(in: text, range: NSRange(location: 0, length: text.length)) else { return nil }
    return parseLooseDecimal((text as NSString).substring(with: match.range(at: 1)))
}

private func extractUnitPrice(_ tokens: [MoneyToken], _ lineToken: MoneyToken) -> Double? {
    let candidates = tokens.filter { $0.start != lineToken.start || $0.rightX != lineToken.rightX }
        .filter { abs($0.value - lineToken.value) > 0.0001 && $0.value > 0 }
    return firstMax(candidates) { $0.rightX }?.value
}

private func cleanItemName(_ text: String) -> String {
    var name = text
    for pattern in [percentRegex, currencyNameRegex, numberToken, unitTokenRegex, loneXRegex, bracketRegex] {
        name = replace(pattern, name, with: " ")
    }
    name = replace(whitespaceRegex, name, with: " ").trimmingCharacters(in: CharacterSet(charactersIn: " -.,/"))
    let units = name.units
    return units.count > 48 ? Chars.string(units[0..<48]) : name
}

// "1,250 KG X 39,90" gibi miktar × birim fiyat parçası
private let quantityTimesPriceRegex = regex(#"(?i)(?<![0-9])[0-9]+(?:[.,][0-9]+)?\s*(?:KG|GR|ADET|AD|LT|L)?\s*[x×]\s*[0-9]+(?:[.,][0-9]+)?"#)
// Kuruşlu tutar ("*1.049,00", "45,00 TL")
private let priceWithDecimalsRegex = regex(#"(?<![0-9])[0-9]{1,3}(?:[.,'’][0-9]{3})*[.,][0-9]{2}(?![0-9])"#)

/// Fiş satırından ortak fiyat listesine yazılacak ürün adı: KDV oranı, tutarlar, miktar × fiyat ve
/// işaretler çıkar; boy/miktar ("1 LT", "10LU", "500 GR") kalır, çünkü fiyatı onlar belirler.
func priceListName(_ text: String) -> String {
    var name = text
    for pattern in [percentRegex, quantityTimesPriceRegex, priceWithDecimalsRegex, currencyNameRegex, bracketRegex] {
        name = replace(pattern, name, with: " ")
    }
    name = replace(whitespaceRegex, name, with: " ").trimmingCharacters(in: CharacterSet(charactersIn: " -.,/"))
    let units = name.units
    return units.count > 60 ? Chars.string(units[0..<60]) : name
}

private func looksLikeProductName(_ name: String) -> Bool {
    guard name.length >= 2 else { return false }
    return name.utf16.filter(Chars.isLetter).count >= 2
}

private func extractItems(_ rows: [OcrRow], _ currency: CurrencyInfo) -> (items: [ReceiptItem], negativeDiscount: Double) {
    var items: [ReceiptItem] = []
    var pendingName: String?
    var pendingLabel: String?
    var negativeDiscount = 0.0

    for row in rows {
        let text = row.text
        if text.trimmed.isEmpty { continue }
        if isNonItemRow(text) { pendingName = nil; continue }

        let tokens = extractMoneyTokens(row, currency, allowPlainIntegers: false)
        let cleaned = cleanItemName(text)
        guard let lineToken = firstMax(tokens, by: { $0.rightX }) else {
            if looksLikeProductName(cleaned) {
                pendingName = cleaned
                pendingLabel = priceListName(text)
            }
            continue
        }
        let amount = roundMoney(lineToken.signedValue, currency.fractionDigits)
        if amount < 0 && !isDepositRow(text) {
            negativeDiscount += abs(amount)
            pendingName = nil
            continue
        }
        let ownName: String? = looksLikeProductName(cleaned) ? cleaned : nil
        guard let name = ownName ?? pendingName else {
            pendingName = nil
            continue
        }
        let label = ownName != nil ? priceListName(text) : pendingLabel
        items.append(ReceiptItem(name: name, amount: amount, quantity: extractQuantity(text),
                                 unitPrice: extractUnitPrice(tokens, lineToken), isDeposit: isDepositRow(text),
                                 priceLabel: label.flatMap { looksLikeProductName($0) ? $0 : nil }))
        pendingName = nil
    }
    return (items, roundMoney(negativeDiscount, currency.fractionDigits))
}

private let amountTolerance = 0.02
private func amountsMatch(_ first: Double, _ second: Double) -> Bool { abs(first - second) <= amountTolerance }

/// Toplamı veren kalem alt kümesi (ortada buluşma; en çok 32 kalem).
private func findSubset(_ items: [ReceiptItem], _ target: Double) -> [ReceiptItem]? {
    guard !items.isEmpty, items.count <= 32 else { return nil }
    let values = items.map(\.amount)
    let size = values.count
    let half = size / 2

    func buildSubsets(_ start: Int, _ end: Int) -> [(Double, Int)] {
        let count = end - start
        return (0..<(1 << count)).map { mask in
            var sum = 0.0
            for bit in 0..<count where mask & (1 << bit) != 0 { sum += values[start + bit] }
            return (sum, mask)
        }
    }

    func lowerBound(_ list: [(Double, Int)], _ key: Double) -> Int {
        var low = 0, high = list.count
        while low < high {
            let middle = (low + high) / 2
            if list[middle].0 < key { low = middle + 1 } else { high = middle }
        }
        return low
    }

    let left = buildSubsets(0, half)
    let right = stableSorted(buildSubsets(half, size)) { $0.0 < $1.0 }
    for (leftSum, leftMask) in left {
        let startIndex = lowerBound(right, target - leftSum)
        for offset in -4...4 {
            let rightIndex = startIndex + offset
            guard right.indices.contains(rightIndex) else { continue }
            let rightPair = right[rightIndex]
            guard amountsMatch(leftSum + rightPair.0, target) else { continue }
            var subset: [ReceiptItem] = []
            for bit in 0..<half where leftMask & (1 << bit) != 0 { subset.append(items[bit]) }
            for bit in 0..<(size - half) where rightPair.1 & (1 << bit) != 0 { subset.append(items[half + bit]) }
            if !subset.isEmpty { return subset }
        }
    }
    return nil
}

/// Tek kalemdeki olası OCR rakam karışıklığını (0↔8, 1↔7, 5↔6…) toplamla eşleşecek biçimde düzeltir.
private func repairSingleItemAmount(_ items: [ReceiptItem], _ target: Double, _ fractionDigits: Int) -> [ReceiptItem]? {
    guard !items.isEmpty else { return nil }
    let replacements: [Character: [Character]] = ["0": ["8", "6"], "1": ["7"], "5": ["6"], "6": ["5"], "7": ["1"], "8": ["0"], "9": ["0"]]
    let currentSum = items.reduce(0) { $0 + $1.amount }

    for (index, item) in items.enumerated() {
        let formatted = Array(String(format: "%.\(min(max(fractionDigits, 0), 4))f", locale: Locale(identifier: "en_US_POSIX"), abs(item.amount)))
        var variants: [Double] = []
        for position in formatted.indices {
            guard let alternatives = replacements[formatted[position]] else { continue }
            for alternative in alternatives {
                var candidate = formatted
                candidate[position] = alternative
                if let value = Double(String(candidate)), value > 0, !variants.contains(value) { variants.append(value) }
            }
        }
        for variant in variants {
            let newAmount = item.amount < 0 ? -variant : variant
            guard amountsMatch(currentSum - item.amount + newAmount, target) else { continue }
            var copy = items
            copy[index].amount = newAmount
            return copy
        }
    }
    return nil
}

private struct ReceiptResolution {
    let totalAmount: Double?
    let calculatedItemsSum: Double
    let validationStatus: ValidationStatus
    let items: [ReceiptItem]
}

private func resolveTotal(_ totalAmount: Double?, _ items: [ReceiptItem], tax: Double, discount: Double, _ currency: CurrencyInfo) -> ReceiptResolution {
    let digits = currency.fractionDigits
    let normalizedItems = items.map { item -> ReceiptItem in
        var copy = item
        copy.amount = roundMoney(item.amount, digits)
        return copy
    }
    let itemsSum = roundMoney(normalizedItems.reduce(0) { $0 + $1.amount }, digits)

    guard let totalAmount else {
        return ReceiptResolution(totalAmount: normalizedItems.isEmpty ? nil : itemsSum, calculatedItemsSum: itemsSum,
                                 validationStatus: .needsReview, items: normalizedItems)
    }
    let target = roundMoney(abs(totalAmount), digits)

    if amountsMatch(itemsSum, target) || amountsMatch(itemsSum + tax, target)
        || amountsMatch(itemsSum - discount, target) || amountsMatch(itemsSum - discount + tax, target) {
        return ReceiptResolution(totalAmount: target, calculatedItemsSum: itemsSum, validationStatus: .exactMatch, items: normalizedItems)
    }
    for subsetTarget in [target, target + discount, target - tax, target + discount - tax]
    where findSubset(normalizedItems, subsetTarget) != nil {
        return ReceiptResolution(totalAmount: target, calculatedItemsSum: itemsSum, validationStatus: .totalFoundPartialItems,
                                 items: normalizedItems)
    }
    if let repaired = repairSingleItemAmount(normalizedItems, target, digits) {
        return ReceiptResolution(totalAmount: target, calculatedItemsSum: roundMoney(repaired.reduce(0) { $0 + $1.amount }, digits),
                                 validationStatus: .exactMatch, items: repaired)
    }
    return ReceiptResolution(totalAmount: target, calculatedItemsSum: itemsSum, validationStatus: .needsReview, items: normalizedItems)
}

private func repairNumericTokens(_ lines: [OcrLine]) -> [OcrLine] {
    lines.map { line in
        let mutable = NSMutableString(string: line.text)
        for match in matches(ambiguousNumericToken, line.text).reversed() {
            let value = mutable.substring(with: match.range)
            mutable.replaceCharacters(in: match.range, with: String(value.map { ambiguousDigitRepair[$0] ?? $0 }))
        }
        var copy = line
        copy.text = mutable as String
        return copy
    }
}

private func rawTextToLines(_ rawText: String) -> [OcrLine] {
    rawText.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        .components(separatedBy: "\n")
        .map(\.trimmed)
        .filter { !$0.isEmpty }
        .enumerated()
        .map { index, text in OcrLine(text: text, left: 0, top: index * 24, right: max(1, text.length) * 10, bottom: index * 24 + 24) }
}

// MARK: - Mağaza, kategori, ödeme yöntemi

private func detectKnownMerchantEntry(_ text: String) -> KnownMerchant? {
    let normalized = normalizeForMatch(text)
    // "www.a101.com.tr" gibi adreslerde nokta/eğik çizgi kelime sınırı sayılır.
    let spaced = normalized.replacingOccurrences(of: ".", with: " ").replacingOccurrences(of: "/", with: " ")
    if let exact = knownMerchants.first(where: { entry in
        entry.tokens.contains { containsToken(normalized, $0) || containsToken(spaced, $0) }
    }) {
        return exact
    }
    // OCR harf karıştırırsa ("BIN BIRLESIK MROAZALAR") uzun adlar harf benzerliğiyle eşleşir.
    let words = normalizeKeyword(spaced).split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
    guard !words.isEmpty else { return nil }
    return knownMerchants.first { entry in
        entry.tokens.contains { fuzzyContains(words, normalizeKeyword($0)) }
    }
}

/// Fuzzy eşleşme için en kısa ad (harf); kısa adlar ("BİM", "ŞOK") başka kelimelerle karışmasın diye yalnızca tam eşleşir.
private let fuzzyMinimumLength = 7

/// Satırdaki ardışık kelimelerden biri adla en çok her 6 harfte 1 harf farkla uyuşuyor mu?
private func fuzzyContains(_ words: [String], _ token: String) -> Bool {
    let tokenWords = token.split(separator: " ")
    let target = Array(tokenWords.joined())
    guard target.count >= fuzzyMinimumLength, !tokenWords.isEmpty else { return false }
    let allowed = max(1, target.count / 6)
    // OCR boşluğu yutabilir ya da ekleyebilir: bir kelime az/çok pencereler de denenir.
    for size in max(1, tokenWords.count - 1)...(tokenWords.count + 1) where size <= words.count {
        for start in 0...(words.count - size) {
            // Rakama dönüşmüş harfler ("MACR0CENTER") fark sayılmaz.
            let candidate = Array(String(words[start..<(start + size)].joined().map { lookalikeLetters[$0] ?? $0 }))
            if abs(candidate.count - target.count) > allowed { continue }
            if editDistance(candidate, target, limit: allowed) <= allowed { return true }
        }
    }
    return false
}

private let lookalikeLetters: [Character: Character] = ["0": "O", "1": "I", "5": "S", "8": "B", "4": "A", "6": "G"]

/// Levenshtein uzaklığı; `limit` aşılınca erken biter.
private func editDistance(_ a: [Character], _ b: [Character], limit: Int) -> Int {
    if a.isEmpty { return b.count }
    if b.isEmpty { return a.count }
    var previous = Array(0...b.count)
    for i in 1...a.count {
        var current = [i] + Array(repeating: 0, count: b.count)
        var rowMin = i
        for j in 1...b.count {
            current[j] = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
            rowMin = min(rowMin, current[j])
        }
        if rowMin > limit { return rowMin }
        previous = current
    }
    return previous[b.count]
}

private func detectKnownMerchant(_ text: String) -> String? { detectKnownMerchantEntry(text)?.name }

/// Fiş metninde bilinen bir market zinciri varsa kimliğini döndürür ("bim", "migros"…).
func detectMarketChainId(_ text: String) -> String? {
    for line in text.components(separatedBy: "\n") {
        if let id = detectKnownMerchantEntry(line)?.chainId { return id }
    }
    return nil
}

private let turkishLetters = regex("[ÇĞİÖŞÜçğıöşü]")

private func cleanMerchantName(_ rawName: String) -> String {
    let withoutSuffix = replace(legalSuffixRegex, replace(cjkLegalSuffixRegex, rawName, with: " "), with: " ")
    let cleaned = replace(whitespaceRegex, withoutSuffix, with: " ")
        .split(separator: " ")
        .filter { word in word.contains { $0.isLetter || $0.isNumber } }
        .joined(separator: " ")
        .trimmingCharacters(in: CharacterSet(charactersIn: " -.,/"))
    guard !cleaned.isEmpty else { return "" }
    // Türkçe harf varsa Türkçe büyük/küçük harf kuralı: "GIDA" → "Gıda", "ŞTİ" → "Şti" (kök yerelle "i̇" bozuk çıkar).
    let caseLocale = containsMatch(turkishLetters, cleaned) ? Locale(identifier: "tr_TR") : Locale(identifier: "en_US_POSIX")
    return cleaned.split(separator: " ").map { word -> String in
        let lower = word.lowercased(with: caseLocale)
        guard let first = lower.first else { return lower }
        let head = String(first)
        return (head.uppercased(with: caseLocale) != head ? head.uppercased(with: caseLocale) : head) + lower.dropFirst()
    }.joined(separator: " ")
}

private func extractMerchant(_ rows: [OcrRow], _ currency: CurrencyInfo, _ category: TransactionCategory) -> String {
    // Önce bilinen zincirler: başlıkta logo/karşılama satırı, adres ya da "A101" gibi rakamlı ad olabilir,
    // alt bilgide de web adresi ("www.a101.com.tr") yazar.
    if let known = (Array(rows.prefix(12)) + Array(rows.suffix(8))).lazy.compactMap({ detectKnownMerchant($0.text) }).first {
        return known
    }
    for row in rows.prefix(8) {
        let text = row.text.trimmed
        let length = text.length
        if length < 3 || isNonItemRow(text) { continue }
        if !extractMoneyTokens(row, currency, allowPlainIntegers: false).isEmpty { continue }
        if text.utf16.filter(Chars.isDigit).count > length / 2 { continue }
        if text.utf16.filter(Chars.isLetter).count < 2 { continue }
        let cleaned = cleanMerchantName(text)
        if !cleaned.trimmed.isEmpty { return cleaned }
    }
    return category.label
}

private func detectReceiptCategory(_ text: String) -> TransactionCategory {
    let normalized = normalizeForMatch(text)
    func any(_ words: [String]) -> Bool { words.contains { normalized.contains(normalizeForMatch($0)) } }
    let grocery = ["GROCERY", "SUPERMARKET", "SÜPERMARKET", "MARKET", "WALMART", "TARGET",
                   "TESCO", "ALDI", "LIDL", "COSTCO", "KROGER", "CARREFOUR", "SPAR",
                   "MERCADONA", "MIGROS", "MİGROS", "BIM", "BİM", "A101", "SOK", "ŞOK",
                   "GIDA", "FOOD", "SEKER", "ŞEKER",
                   "BIEDRONKA", "ŻABKA", "ZABKA", "STOKROTKA", "LEWIATAN", "SPOŻYWCZ", "SPOZYWCZ",
                   "ESSELUNGA", "CONAD", "EUROSPIN", "COOP", "SUPERMERCATO", "IPERMERCATO", "ALIMENTARI"]
    let fuel = ["GAS", "FUEL", "PETROL", "SHELL", "BP", "EXXON", "MOBIL", "CHEVRON",
                "OPET", "AKARYAKIT", "BENZIN", "BENZİN", "DIESEL", "MOTORIN", "LPG",
                "STATION", "ISTASYON", "İSTASYON", "ORLEN", "PALIWO", "PALIWA",
                "CARBURANT", "GASOLIO", "TAMOIL", "DISTRIBUTORE"]
    let bills = ["UTILITY", "ELECTRIC", "WATER", "POWER", "ENERGY", "BILL", "FATURA",
                 "TELEKOM", "INTERNET", "PHONE", "MOBILE", "ELEKTRIK", "DOGALGAZ", "SU FATURASI", "BOLLETTA"]
    let dining = ["RESTAURANT", "DINING", "CAFE", "COFFEE", "BISTRO", "STARBUCKS",
                  "MCDONALD", "BURGER KING", "KFC", "SUBWAY", "DOMINO", "PIZZA", "PUB",
                  "BAR", "BAKERY", "RESTORAN", "LOKANTA", "KAHVE", "YEMEK",
                  "RISTORANTE", "TRATTORIA", "OSTERIA", "PASTICCERIA", "GELATERIA"]
    let rent = ["RENT", "DUES", "LEASE", "HOUSING", "APARTMENT", "PROPERTY", "KIRA", "AIDAT", "AFFITTO", "CONDOMINIO"]
    if any(grocery) { return .DINING }
    if any(fuel) { return .TRANSPORT }
    if any(bills) { return .HOUSING }
    if any(dining) { return .DINING }
    if any(rent) { return .HOUSING }
    return .GENERAL
}

// Kısa ya da başka kelimenin içinde geçebilen işaretler ("PIN" ⊂ "SHOPPING") kelime olarak aranır.
private let cashWords = keywords([
    "KONTANT", "ESPÈCES", "ESPECES", "NUMERAR", "NUMERÁRIO", "HOTOVOST", "KÉSZPÉNZ", "KÄTEINEN",
    "ΜΕΤΡΗΤΑ", "NAĞD", "现金", "現金", "현금",
])
private let debitWords = keywords([
    "PIN", "BANCONTACT", "DANKORT", "BANKKORT", "PANKKIKORTTI", "MULTIBANCO", "EFTPOS", "NETS",
    "MAESTRO", "BANKKÁRTYA", "KARTA DEBETOWA", "TARJETA DE DÉBITO",
])

/// Fişte nakit ya da banka kartı açıkça yazıyorsa onu, yazmıyorsa nil döner (Android `detectPaymentMethodOrNull`).
private func detectPaymentMethodOrNull(_ text: String) -> PaymentMethod? {
    let normalized = normalizeForMatch(text)
    func any(_ words: [String]) -> Bool { words.contains { normalized.contains(normalizeForMatch($0)) } }
    if any(["CASH", "NAKİT", "NAKIT", "EFEKTIV", "ESPECIES", "EFECTIVO", "CONTANT", "PEŞİN", "PESIN", "DINHEIRO", "GOTÓWKA", "GOTOWKA"]) { return .CASH }
    if containsAnyKeyword(text, cashWords) { return .CASH }
    if any(["DEBIT", "DÉBITO", "BANKA KARTI", "BANK CARD", "EC-KARTE", "CARTE BANCAIRE", "GIROCARD", "DEBETOWA", "BANCOMAT"]) { return .DEBIT_CARD }
    if containsAnyKeyword(text, debitWords) { return .DEBIT_CARD }
    if any(["KREDİ KARTI", "KREDI KARTI", "CREDIT CARD", "KREDİ KART", "KREDI KART"]) { return .CREDIT_CARD }
    return nil
}

// MARK: - Ayrıştırıcı

/// Ham fiş metnini veya koordinatlı satırları çözümler (Android `ReceiptTextAnalyzer`).
struct ReceiptTextAnalyzer {
    /// Para birimi bulunamazsa bu bölgenin para birimi kullanılır.
    var locale = Locale(identifier: "en_US")

    func analyze(_ rawText: String) -> ReceiptScanResult { analyze(lines: rawTextToLines(rawText)) }

    func analyze(lines: [OcrLine]) -> ReceiptScanResult {
        let cleanedLines = lines.filter { !$0.text.trimmed.isEmpty }
        let primary = analyzeInternal(cleanedLines)
        if primary.validationStatus == .exactMatch { return primary }

        let repairedLines = repairNumericTokens(cleanedLines)
        if repairedLines == cleanedLines { return primary }

        let secondary = analyzeInternal(repairedLines)
        if secondary.validationStatus == .exactMatch { return secondary }
        if primary.totalAmount == nil && secondary.totalAmount != nil { return secondary }
        if primary.validationStatus == .needsReview && secondary.validationStatus == .totalFoundPartialItems { return secondary }
        return primary
    }

    private func analyzeInternal(_ lines: [OcrLine]) -> ReceiptScanResult {
        let rows = groupIntoRows(lines)
        let rawText = lines.map { $0.text.trimmed }.joined(separator: "\n")
        let fullText = rows.map(\.text).joined(separator: "\n")
        let currency = CurrencyDetector.detect(fullText, locale: locale)

        let extraction = extractItems(rows, currency)
        let taxAmount = extractTaxAmount(rows, currency)
        let discountAmount = roundMoney(extractDiscountAmount(rows, currency) + extraction.negativeDiscount, currency.fractionDigits)
        let evidence = TotalEvidence(items: extraction.items, tax: taxAmount, discount: discountAmount,
                                     payments: paymentAmounts(rows, currency))
        let totalCandidate = findTotalCandidate(rows, currency, evidence)
        let resolution = resolveTotal(totalCandidate?.amount, extraction.items, tax: taxAmount, discount: discountAmount, currency)

        let category = detectReceiptCategory(fullText + "\n" + rawText)
        let merchantName = extractMerchant(rows, currency, category)
        return ReceiptScanResult(
            merchantName: merchantName,
            currencyCode: currency.code,
            currencySymbol: currency.symbol,
            items: resolution.items,
            totalAmount: resolution.totalAmount,
            calculatedItemsSum: resolution.calculatedItemsSum,
            taxAmount: taxAmount,
            discountAmount: discountAmount,
            validationStatus: resolution.validationStatus,
            suggestedCategory: category,
            paymentMethod: detectPaymentMethodOrNull(fullText) ?? .CREDIT_CARD,
            rawText: rawText,
            chainId: knownMerchants.first { $0.name == merchantName }?.chainId
                .flatMap { id -> String? in
                    // Başka para birimli fişte (İsviçre Migros'u) Türkiye zincir kimliği verilmez.
                    turkishChainIds.contains(id) && currency.detected && currency.code != "TRY" ? nil : id
                },
            currencyDetected: currency.detected,
            merchantDetected: merchantName != category.label,
            paymentMethodDetected: detectPaymentMethodOrNull(fullText) != nil
        )
    }
}

/// Ham metni varsayılan bölgeyle ayrıştırır (Android `parseReceiptText`).
func parseReceiptText(_ rawText: String) -> ReceiptScanResult { ReceiptTextAnalyzer().analyze(rawText) }

// MARK: - Eğik fotoğraf düzeltmesi
// (Ayrı dosya yerine burada: yeni dosya Xcode projesine ancak xcodegen ile girer.)


/// Metin tanımanın döndürdüğü bir satırın dört köşesi (sol üst kökenli piksel).
struct OcrQuad: Equatable {
    struct Point: Equatable {
        var x: Double
        var y: Double
    }

    var text: String
    var topLeft: Point
    var topRight: Point
    var bottomRight: Point
    var bottomLeft: Point
}

/// Eğik çekilmiş fiş fotoğrafında satırları düzleştirir. Fiş birkaç derece eğikse sağdaki tutar
/// soldaki etiketten aşağıda/yukarıda kalır ve "TOPLAM" satırı üstteki "TOPKDV" tutarını alabilir.
/// Satırların ortak eğimi bulunur, tüm köşeler ters yönde döndürülür ve eksenlere hizalı kutular üretilir.
enum OcrDeskew {
    /// Bu açının (radyan) altındaki eğim düzeltilmez (~0,3°).
    static let minimumAngle = 0.005
    /// Bundan büyük eğim satır eğimi sayılmaz (dik yazı, logo; ~20°).
    static let maximumAngle = 0.35

    /// Satırların ortak eğimi: genişliği yüksekliğinin iki katından fazla olan satırların ağırlıklı ortancası.
    static func skewAngle(_ quads: [OcrQuad]) -> Double {
        var samples: [(angle: Double, weight: Double)] = []
        for quad in quads {
            let dx = (quad.topRight.x - quad.topLeft.x + quad.bottomRight.x - quad.bottomLeft.x) / 2
            let dy = (quad.topRight.y - quad.topLeft.y + quad.bottomRight.y - quad.bottomLeft.y) / 2
            let length = (dx * dx + dy * dy).squareRoot()
            let height = hypot(quad.bottomLeft.x - quad.topLeft.x, quad.bottomLeft.y - quad.topLeft.y)
            guard dx > 0, length > 2 * max(height, 1) else { continue }
            let angle = atan2(dy, dx)
            if abs(angle) <= maximumAngle { samples.append((angle, length)) }
        }
        guard !samples.isEmpty else { return 0 }
        let sorted = samples.sorted { $0.angle < $1.angle }
        let half = sorted.reduce(0) { $0 + $1.weight } / 2
        var running = 0.0
        for sample in sorted {
            running += sample.weight
            if running >= half { return sample.angle }
        }
        return sorted.last!.angle
    }

    /// Eğimi düzeltilmiş, eksenlere hizalı satırlar.
    static func lines(_ quads: [OcrQuad]) -> [OcrLine] {
        let angle = skewAngle(quads)
        let rotate = abs(angle) >= minimumAngle
        let cosA = cos(-angle)
        let sinA = sin(-angle)
        func turn(_ p: OcrQuad.Point) -> OcrQuad.Point {
            rotate ? OcrQuad.Point(x: p.x * cosA - p.y * sinA, y: p.x * sinA + p.y * cosA) : p
        }
        let boxes = quads.map { quad -> (String, Double, Double, Double, Double) in
            let points = [quad.topLeft, quad.topRight, quad.bottomRight, quad.bottomLeft].map(turn)
            return (quad.text, points.map(\.x).min()!, points.map(\.y).min()!, points.map(\.x).max()!, points.map(\.y).max()!)
        }
        // Döndürme sonrası koordinatlar eksiye düşebilir; sayfa sol üst köşeye kaydırılır.
        let originX = min(0, boxes.map(\.1).min() ?? 0)
        let originY = min(0, boxes.map(\.2).min() ?? 0)
        return boxes.map { text, left, top, right, bottom in
            OcrLine(text: text,
                    left: Int((left - originX).rounded()), top: Int((top - originY).rounded()),
                    right: Int((right - originX).rounded()), bottom: Int((bottom - originY).rounded()))
        }
    }
}

// MARK: - Ürün türleri

/// Fiş kalemlerinden alınan ürünlerin türü ("SÜT 1 LT TAM YAĞLI" → süt, "MARLBORO TOUCH" → sigara).
/// Anahtar sözcükler 10 dilde ve yaygın markalarla aranır; görünen ad uygulama dilinde
/// `ios_product_<tür>` çevirisinden gelir. Sıra önemlidir: "MEYVE SUYU" sudan, "TEREYAĞ" sütten önce bakılır.
enum ReceiptProducts {
    private static let kinds: [(kind: String, keywords: [Keyword])] = [
        ("cigarettes", keywords([
            "SİGARA", "TÜTÜN", "CIGARETTE", "CIGARETTES", "CIGS", "TOBACCO", "ZIGARETTEN", "ZIGARETTE", "TABAK",
            "CIGARRILLOS", "TABACO", "TABAC", "SIGARETTE", "TABACCO", "PAPIEROSY", "TYTOŃ", "CIGARRO", "CIGARROS",
            "MARLBORO", "PARLIAMENT", "CAMEL", "WINSTON", "CHESTERFIELD", "LUCKY STRIKE", "ROTHMANS", "MURATTI",
            "PALL MALL", "DAVIDOFF", "VICEROY", "GAULOISES", "MEVIUS", "IQOS", "HEETS", "TEREA",
            "タバコ", "たばこ", "煙草", "담배",
        ])),
        ("juice", keywords([
            "MEYVE SUYU", "PORTAKAL SUYU", "VİŞNE SUYU", "ŞALGAM", "NEKTAR", "JUICE", "SAFT", "APFELSAFT", "ORANGENSAFT", "MULTIVITAMINSAFT", "FRUCHTSAFT", "ZUMO", "JUGO", "JUS",
            "SUCCO", "SUCO", "NECTAR", "ジュース", "주스",
        ])),
        ("water", keywords([
            "SU", "MADEN SUYU", "MEMBA SUYU", "WATER", "WASSER", "MINERALWASSER", "AGUA", "EAU", "ACQUA", "WODA",
            "ÁGUA", "AQUA", "ミネラルウォーター", "天然水", "생수",
        ])),
        ("soft_drink", keywords([
            "KOLA", "COLA", "GAZOZ", "MEŞRUBAT", "ICE TEA", "LİMONATA", "FANTA", "SPRITE", "PEPSI", "SCHWEPPES",
            "LIMONADE", "REFRESCO", "BIBITA", "NAPÓJ", "REFRIGERANTE", "GUARANÁ", "ENERJİ İÇECEĞİ", "RED BULL",
            "コーラ", "콜라", "사이다",
        ])),
        ("beer", keywords(["BİRA", "BEER", "BIER", "CERVEZA", "BIÈRE", "BIRRA", "PIWO", "CERVEJA", "EFES", "TUBORG", "ビール", "맥주"])),
        ("wine", keywords(["ŞARAP", "WINE", "WEIN", "VINO", "VIN", "WINO", "VINHO", "ワイン", "와인"])),
        ("coffee", keywords([
            "KAHVE", "NESCAFE", "COFFEE", "KAFFEE", "CAFFÈ", "CAFÉ MOÍDO", "KAWA", "ESPRESSO", "コーヒー", "커피",
        ])),
        ("tea", keywords(["ÇAY", "TEA", "TEE", "HERBATA", "CHÁ", "お茶", "緑茶", "紅茶", "녹차"])),
        ("chocolate", keywords([
            "ÇİKOLATA", "GOFRET", "CHOCOLATE", "SCHOKOLADE", "CHOCOLAT", "CIOCCOLATO", "CZEKOLADA", "NUTELLA",
            "チョコ", "초콜릿",
        ])),
        ("snacks", keywords([
            "CİPS", "KRAKER", "BİSKÜVİ", "CHIPS", "CRISPS", "COOKIES", "BISCUITS", "KEKSE", "PATATAS FRITAS",
            "PATATINE", "BISCOTTI", "CHIPSY", "CIASTKA", "BOLACHA", "BISCOITO", "ポテトチップス", "スナック", "과자",
        ])),
        ("butter", keywords(["TEREYAĞ", "TEREYAĞI", "MARGARİN", "BUTTER", "MANTEQUILLA", "BEURRE", "BURRO", "MASŁO", "MANTEIGA", "バター", "버터"])),
        ("cheese", keywords([
            "PEYNİR", "KAŞAR", "LOR", "CHEESE", "KÄSE", "QUESO", "FROMAGE", "FORMAGGIO", "MOZZARELLA", "SER",
            "QUEIJO", "チーズ", "치즈",
        ])),
        ("yogurt", keywords(["YOĞURT", "AYRAN", "KEFİR", "YOGURT", "YOGHURT", "JOGHURT", "YOGUR", "YAOURT", "JOGURT", "IOGURTE", "ヨーグルト", "요거트", "요구르트"])),
        ("milk", keywords([
            "SÜT", "MILK", "MILCH", "VOLLMILCH", "H-MILCH", "FRISCHMILCH", "LECHE", "LAIT", "LATTE INTERO", "LATTE PS", "MLEKO", "LEITE",
            "牛乳", "ミルク", "우유",
        ])),
        ("eggs", keywords(["YUMURTA", "EGG", "EGGS", "EIER", "HUEVOS", "OEUFS", "ŒUFS", "UOVA", "JAJA", "OVOS", "卵", "계란", "달걀"])),
        ("bread", keywords([
            "EKMEK", "SİMİT", "LAVAŞ", "BREAD", "BROT", "BRÖTCHEN", "VOLLKORNBROT", "TOASTBROT", "MISCHBROT", "PAN", "BAGUETTE", "PAIN", "PANE", "CHLEB",
            "BUŁKA", "PÃO", "パン", "식빵", "빵",
        ])),
        ("chicken", keywords(["TAVUK", "PİLİÇ", "CHICKEN", "HÄHNCHEN", "HUHN", "POLLO", "POULET", "KURCZAK", "FRANGO", "鶏", "닭"])),
        ("meat", keywords([
            "KIYMA", "KUŞBAŞI", "DANA", "KUZU", "BİFTEK", "SUCUK", "SALAM", "SOSİS", "MEAT", "BEEF", "PORK",
            "STEAK", "MINCE", "FLEISCH", "HACKFLEISCH", "WURST", "CARNE", "TERNERA", "VIANDE", "BOEUF", "BŒUF",
            "MIĘSO", "WOŁOWINA", "KIEŁBASA", "肉", "牛肉", "豚肉", "고기", "소고기", "돼지고기",
        ])),
        ("vegetables", keywords([
            "SEBZE", "DOMATES", "PATATES", "SOĞAN", "SALATALIK", "BİBER", "HAVUÇ", "MARUL", "VEGETABLES", "TOMATO",
            "TOMATOES", "POTATO", "POTATOES", "ONION", "ONIONS", "CUCUMBER", "CARROT", "CARROTS", "LETTUCE", "GEMÜSE",
            "TOMATEN", "KARTOFFELN", "ZWIEBELN", "GURKE", "VERDURAS", "TOMATE", "TOMATES", "PATATAS", "CEBOLLA",
            "LÉGUMES", "POMMES DE TERRE", "OIGNONS", "CAROTTES", "VERDURA", "POMODORI", "PATATE", "CIPOLLE",
            "WARZYWA", "POMIDORY", "ZIEMNIAKI", "CEBULA", "LEGUMES", "BATATA", "CEBOLA", "野菜", "トマト",
            "じゃがいも", "玉ねぎ", "채소", "토마토", "감자", "양파",
        ])),
        ("fruit", keywords([
            "MEYVE", "ELMA", "MUZ", "PORTAKAL", "MANDALİNA", "ÜZÜM", "ÇİLEK", "LİMON", "FRUIT", "APPLE", "APPLES",
            "BANANA", "BANANAS", "ORANGES", "GRAPES", "STRAWBERRIES", "OBST", "APFEL", "ÄPFEL", "BANANEN",
            "FRUTA", "FRUTAS", "MANZANA", "MANZANAS", "PLÁTANO", "NARANJAS", "FRUITS", "POMME", "POMMES", "BANANE",
            "FRUTTA", "MELE", "OWOCE", "JABŁKA", "BANANY", "MAÇÃ", "MAÇÃS", "果物", "りんご", "バナナ", "과일", "사과", "바나나",
        ])),
        ("rice", keywords(["PİRİNÇ", "BULGUR", "RICE", "REIS", "ARROZ", "RIZ", "RISO", "RYŻ", "米", "쌀"])),
        ("pasta", keywords([
            "MAKARNA", "ERİŞTE", "SPAGHETTI", "SPAGETTI", "PENNE", "FUSILLI", "NOODLES", "NUDELN", "FIDEOS", "PÂTES",
            "MAKARON", "MACARRÃO", "MIOJO", "パスタ", "うどん", "라면", "국수",
        ])),
        ("sugar", keywords(["ŞEKER", "SUGAR", "ZUCKER", "AZÚCAR", "SUCRE", "ZUCCHERO", "CUKIER", "AÇÚCAR", "砂糖", "설탕"])),
        ("oil", keywords([
            "ZEYTİNYAĞI", "ZEYTİNYAĞ", "AYÇİÇEK YAĞI", "SIVI YAĞ", "OLIVE OIL", "COOKING OIL", "SUNFLOWER OIL",
            "SPEISEÖL", "OLIVENÖL", "SONNENBLUMENÖL", "ACEITE", "HUILE", "OLIO", "OLEJ", "AZEITE", "ÓLEO",
            "サラダ油", "식용유",
        ])),
        ("detergent", keywords([
            "DETERJAN", "ÇAMAŞIR SUYU", "BULAŞIK", "SABUN", "ŞAMPUAN", "DETERGENT", "SOAP", "SHAMPOO",
            "WASCHMITTEL", "SPÜLMITTEL", "SEIFE", "DETERGENTE", "JABÓN", "LESSIVE", "SAVON", "DETERSIVO", "SAPONE",
            "PROSZEK DO PRANIA", "MYDŁO", "SABÃO", "洗剤", "세제",
        ])),
        ("toilet_paper", keywords([
            "TUVALET KAĞIDI", "KAĞIT HAVLU", "PEÇETE", "TOILET PAPER", "PAPER TOWEL", "TOILETTENPAPIER",
            "PAPEL HIGIÉNICO", "PAPIER TOILETTE", "CARTA IGIENICA", "PAPIER TOALETOWY", "PAPEL HIGIÊNICO",
            "トイレットペーパー", "화장지", "휴지",
        ])),
        ("diapers", keywords(["BEBEK BEZİ", "DIAPERS", "NAPPIES", "WINDELN", "PAÑALES", "COUCHES", "PANNOLINI", "PIELUCHY", "FRALDAS", "おむつ", "기저귀"])),
        ("bag", keywords(["POŞET", "POSETI", "TORBA", "BAG", "CARRIER BAG", "TÜTE", "TRAGETASCHE", "BOLSA", "SAC", "SACCHETTO", "REKLAMÓWKA", "SACOLA", "レジ袋", "봉투"])),
        ("fuel", keywords([
            "BENZİN", "MOTORİN", "DİZEL", "LPG", "OTOGAZ", "KURŞUNSUZ", "GASOLINE", "PETROL", "DIESEL", "UNLEADED",
            "BENZIN", "SUPER E10", "GASOLINA", "GASÓLEO", "ESSENCE", "GAZOLE", "SANS PLOMB", "BENZINA", "GASOLIO",
            "PALIWO", "ETANOL", "ガソリン", "軽油", "휘발유", "경유",
        ])),
    ]

    /// Tüm türler (her biri için `ios_product_<tür>` çevirisi bulunur).
    static var allKinds: [String] { kinds.map(\.kind) }

    /// Ürün adının türü; tanınmazsa nil.
    static func kind(of name: String) -> String? {
        kinds.first { containsAnyKeyword(name, $0.keywords) }?.kind
    }

    /// Alınan ürünlerin kısa listesi ("Süt, Ekmek, Sigara"): tanınan ürün türün adıyla, tanınmayan okunduğu
    /// gibi (düzgün büyük/küçük harfle) yazılır; aynı adlar bir kez geçer, `limit`'ten fazlası "+N" olur.
    static func summary(_ items: [ReceiptItem], limit: Int = 8, displayName: (String) -> String) -> String {
        var names: [String] = []
        var seen = Set<String>()
        for item in items where item.amount > 0 {
            let name = kind(of: item.name).map(displayName) ?? cleanMerchantName(item.name)
            let key = normalizeKeyword(name)
            guard !name.isEmpty, seen.insert(key).inserted else { continue }
            names.append(name)
        }
        guard names.count > limit else { return names.joined(separator: ", ") }
        return names.prefix(limit).joined(separator: ", ") + " +\(names.count - limit)"
    }
}
