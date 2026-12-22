import Foundation

/// Ana para birimi, sayı biçimi ve bakiye gizliliği tercihleri (Android `CurrencyPreference` +
/// `BalancePrivacy`). Ayarlar değişince FinanceStore günceller; ekranlar store'u izlediği için yeniden çizilir.
enum MoneyPreferences {
    nonisolated(unsafe) static var main: AppCurrency = .TRY
    /// Ondalık ve binlik ayracı ülke tercihinden gelir (Türkiye: 1.234,56 · ABD: 1,234.56).
    nonisolated(unsafe) static var locale: Locale = AppCountry.TURKEY.locale
    /// "Bakiyeleri gizle" açıkken tüm tutarlar maskelenir.
    nonisolated(unsafe) static var hidden: Bool = false
}

enum Money {
    static func round(_ value: Double, fractionDigits: Int = 2) -> Double {
        guard value.isFinite else { return value }
        // Tutarın yazılı hâli yuvarlanır (Android `BigDecimal.valueOf`); ikili gösterim 1,005 gibi yarıları aşağı çekerdi.
        let decimal = NSDecimalNumber(string: "\(value)", locale: Locale(identifier: "en_US_POSIX"))
        let handler = NSDecimalNumberHandler(
            roundingMode: .plain, scale: Int16(fractionDigits),
            raiseOnExactness: false, raiseOnOverflow: false, raiseOnUnderflow: false, raiseOnDivideByZero: false
        )
        return nearestDouble(decimal.rounding(accordingToBehavior: handler))
    }

    /// `NSDecimalNumber.doubleValue` son basamakta sapabilir (6,98 → 6,9799…); metinden okumak en yakın değeri verir.
    private static func nearestDouble(_ number: NSDecimalNumber) -> Double {
        Double(number.stringValue) ?? number.doubleValue
    }

    /// Tutarı para birimi sembolüyle, seçili ülkenin biçim kurallarına göre yazar
    /// ("₺1.234,56", "1.234,56 €", "$1,234.56"). İşaret yazılmaz (mutlak değer).
    static func format(
        _ amount: Double,
        showDecimals: Bool = true,
        currency: AppCurrency = MoneyPreferences.main,
        locale: Locale = MoneyPreferences.locale,
        ignorePrivacy: Bool = false
    ) -> String {
        if MoneyPreferences.hidden && !ignorePrivacy { return "•••••" }
        let safe = amount.isFinite ? abs(amount) : 0
        let digits = showDecimals ? currency.fractionDigits : 0
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.locale = locale
        formatter.currencySymbol = currency.symbol
        formatter.minimumFractionDigits = digits
        formatter.maximumFractionDigits = digits
        formatter.roundingMode = .halfUp
        return formatter.string(from: NSNumber(value: safe)) ?? "\(currency.symbol)\(safe)"
    }

    /// İşaretli tutar: gelir "+", gider "-".
    static func signed(_ amount: Double, type: TransactionType, showDecimals: Bool = true) -> String {
        let prefix = type == .INCOME ? "+" : "-"
        return prefix + format(amount, showDecimals: showDecimals)
    }

    /// Net tutar: pozitifse "+", negatifse "-".
    static func net(_ value: Double) -> String {
        let prefix = value > 0 ? "+" : (value < 0 ? "-" : "")
        return prefix + format(value)
    }

    /// Kaydın kendi para birimindeki tutarı (ör. € ana birimken "₺19.250,00").
    static func original(_ item: TransactionItem, showDecimals: Bool = true) -> String {
        format(item.originalAmount ?? item.amount, showDecimals: showDecimals,
               currency: AppCurrency.fromCode(item.currencyCode) ?? MoneyPreferences.main)
    }

    /// Kaydın kendi birimindeki tutarı işaretiyle yazar; transfer işaretsizdir.
    static func signedOriginal(_ item: TransactionItem) -> String {
        let sign: String
        switch item.type {
        case .INCOME: sign = "+"
        case .EXPENSE: sign = "-"
        case .TRANSFER: sign = ""
        }
        return sign + original(item)
    }

    /// Düzenleme alanına yazılacak tutar metni: ülkenin binlik ayracıyla, gereksiz sıfırlar atılmış
    /// (Türkiye: "60.000" · "1.234,5"; ABD: "60,000"). [parseInput] bu metni aynı değere geri çözer.
    static func inputText(_ value: Double, locale: Locale = MoneyPreferences.locale) -> String {
        inputFormatter(locale: locale, minimumFractionDigits: 0, maximumFractionDigits: 2)
            .string(from: NSNumber(value: value.isFinite ? abs(value) : 0)) ?? "\(value)"
    }

    /// Para tutarı alanının metni: binlik ayraçlı ve para biriminin ondalık hanesi kadar
    /// (Türkiye + ₺: "60.000,00"; ABD + $: "60,000.00"; ¥: "60,000"). Alan bırakılınca bu biçime getirilir.
    static func moneyInputText(
        _ value: Double,
        currency: AppCurrency = MoneyPreferences.main,
        locale: Locale = MoneyPreferences.locale
    ) -> String {
        let digits = currency.fractionDigits
        return inputFormatter(locale: locale, minimumFractionDigits: digits, maximumFractionDigits: digits)
            .string(from: NSNumber(value: value.isFinite ? abs(value) : 0)) ?? "\(value)"
    }

    /// Girilen tutarı para biriminin hane sayısına yuvarlar (¥ ve ₩ tam sayı, diğerleri 2 hane).
    static func roundToCurrency(_ value: Double, _ currency: AppCurrency) -> Double {
        round(value, fractionDigits: currency.fractionDigits)
    }

    private static func inputFormatter(locale: Locale, minimumFractionDigits: Int, maximumFractionDigits: Int) -> NumberFormatter {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.locale = locale
        formatter.usesGroupingSeparator = true
        formatter.minimumFractionDigits = minimumFractionDigits
        formatter.maximumFractionDigits = maximumFractionDigits
        formatter.roundingMode = .halfUp
        return formatter
    }

    /// Tutar girişinde Türkçe ve uluslararası ondalık/binlik ayraçlarını güvenli biçimde çözer
    /// (Android `parseMoneyInput` ile aynı kurallar):
    /// - İki ayraç birlikteyse sonda olan ondalıktır ("1.234,56", "1,234.56").
    /// - Tek tür ayraç birden çok kez geçiyorsa binliktir ("1.234.567").
    /// - Tek ayraç bir kez geçiyorsa: [locale]'in ondalık ayracıysa ondalıktır. Değilse ve ardından tam 3 rakam,
    ///   önünde 1–3 rakam varsa binliktir; Türkiye/Brezilya'da "1.500" → 1500, ABD/İngiltere'de "1,500" → 1500.
    ///   Aksi hâlde ondalıktır ("12.5" → 12,5).
    /// Para birimi sembolleri ve kodları ("R$", "zł", "£", "100 PLN") ile boşluk türleri (NBSP, dar NBSP) yok sayılır.
    static func parseInput(_ raw: String, allowZero: Bool = false, locale: Locale = MoneyPreferences.locale) -> Double? {
        guard let value = decimal(from: stripMarks(raw), locale: locale) else { return nil }
        if value < 0 || (!allowZero && value == 0) { return nil }
        // Yuvarlama ondalık sayı üzerinde yapılır (10.005 → 10.01); Double'a çevirip yuvarlamak 10.00 verir.
        let handler = NSDecimalNumberHandler(
            roundingMode: .plain, scale: 2,
            raiseOnExactness: false, raiseOnOverflow: false, raiseOnUnderflow: false, raiseOnDivideByZero: false
        )
        let rounded = nearestDouble(NSDecimalNumber(decimal: value).rounding(accordingToBehavior: handler))
        guard rounded.isFinite, allowZero || rounded > 0 else { return nil }
        return rounded
    }

    /// Birim fiyat girişi (Android `parsePriceInput`): tutar alanı gibi ülkenin binlik ayracını tanır
    /// (Türkiye "60.000" → 60000), kripto fiyatları için 8 ondalığa kadar korur.
    static func parsePriceInput(_ raw: String, locale: Locale = MoneyPreferences.locale) -> Double? {
        guard let value = decimal(from: stripSpacing(raw), locale: locale), value > 0 else { return nil }
        let handler = NSDecimalNumberHandler(
            roundingMode: .plain, scale: 8,
            raiseOnExactness: false, raiseOnOverflow: false, raiseOnUnderflow: false, raiseOnDivideByZero: false
        )
        let rounded = nearestDouble(NSDecimalNumber(decimal: value).rounding(accordingToBehavior: handler))
        return rounded.isFinite && rounded > 0 ? rounded : nil
    }

    /// Ayraçları çözülmüş metnin ondalık değeri; sayı değilse nil.
    private static func decimal(from cleaned: String, locale: Locale) -> Decimal? {
        guard !cleaned.isEmpty else { return nil }
        let normalized = normalizeSeparators(cleaned, locale: locale)
        // Yalnızca rakam ve tek nokta kabul edilir (Kotlin toBigDecimalOrNull ile aynı katılık).
        guard normalized.range(of: #"^[0-9]*\.?[0-9]+$|^[0-9]+\.$"#, options: .regularExpression) != nil else { return nil }
        return Decimal(string: normalized, locale: Locale(identifier: "en_US_POSIX"))
    }

    /// "1.234,56", "1,234.56", "60.000" gibi metni nokta ondalıklı sade sayıya çevirir (kurallar: `parseInput`).
    private static func normalizeSeparators(_ cleaned: String, locale: Locale) -> String {
        let lastComma = cleaned.lastIndex(of: ",")
        let lastDot = cleaned.lastIndex(of: ".")
        if let comma = lastComma, let dot = lastDot {
            return comma > dot
                ? cleaned.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: ".")
                : cleaned.replacingOccurrences(of: ",", with: "")
        }
        guard lastComma != nil || lastDot != nil else { return cleaned }
        let separator: Character = lastComma != nil ? "," : "."
        let decimalSeparator = locale.decimalSeparator ?? "."
        let parts = cleaned.split(separator: separator, omittingEmptySubsequences: false)
        let integerPart = String(parts.first ?? "")
        let fractionPart = String(parts.last ?? "")
        let isGrouping = parts.count > 2 ||
            (String(separator) != decimalSeparator &&
             fractionPart.count == 3 && fractionPart.allSatisfy { $0.isASCII && $0.isNumber } &&
             integerPart.range(of: #"^[1-9][0-9]{0,2}$"#, options: .regularExpression) != nil)
        return cleaned.replacingOccurrences(of: String(separator), with: isGrouping ? "" : ".")
    }

    /// Para birimi işaretlerini ve boşlukları atar.
    private static func stripMarks(_ raw: String) -> String {
        let withoutMarks = raw.replacingOccurrences(of: currencyMarks, with: "", options: [.regularExpression, .caseInsensitive])
        return stripSpacing(withoutMarks)
    }

    /// Binlik ayracı olarak kullanılan boşluk ve kesme işaretlerini atar (İsviçre: 60’000.00).
    private static func stripSpacing(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines).filter { !spacing.contains($0) }
    }

    private static let spacing: Set<Character> = ["\u{00A0}", "\u{202F}", "\u{2009}", "\u{2007}", " ", "'", "\u{2019}"]

    /// Bütün sembol ve kodlar; uzun işaretler önce denenir ki "R$" içindeki "$" ayrı kalmasın.
    private static let currencyMarks: String = {
        let marks = Set(AppCurrency.allCases.flatMap { [$0.symbol, $0.code] } + ["TL", "zl"])
        let sorted = marks.sorted { $0.count != $1.count ? $0.count > $1.count : $0 < $1 }
        return sorted.map { NSRegularExpression.escapedPattern(for: $0) }.joined(separator: "|") + #"|\p{Sc}"#
    }()

    /// Yüzdeyi arayüz dilinin kuralıyla yazar: tr "%42", en "42%", fr "42 %".
    static func percent(_ value: Int) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .percent
        formatter.locale = L10n.locale
        return formatter.string(from: NSNumber(value: Double(value) / 100)) ?? "\(value)%"
    }
}

extension String {
    /// Arama anahtarı: Türkçe'ye uygun küçük harf ve sadeleştirilmiş karakterler ("Doğalgaz" → "dogalgaz").
    var searchKey: String {
        lowercased(with: Locale(identifier: "tr_TR"))
            .replacingOccurrences(of: "ı", with: "i")
            .replacingOccurrences(of: "ş", with: "s")
            .replacingOccurrences(of: "ğ", with: "g")
            .replacingOccurrences(of: "ü", with: "u")
            .replacingOccurrences(of: "ö", with: "o")
            .replacingOccurrences(of: "ç", with: "c")
            .trimmingCharacters(in: .whitespaces)
    }
}
