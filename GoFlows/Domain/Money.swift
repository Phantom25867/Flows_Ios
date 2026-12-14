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
        let decimal = NSDecimalNumber(value: value)
        let handler = NSDecimalNumberHandler(
            roundingMode: .plain, scale: Int16(fractionDigits),
            raiseOnExactness: false, raiseOnOverflow: false, raiseOnUnderflow: false, raiseOnDivideByZero: false
        )
        return decimal.rounding(accordingToBehavior: handler).doubleValue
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

    /// Düzenleme alanına yazılacak tutar metni (binlik ayraçsız, gereksiz sıfırlar atılmış).
    static func inputText(_ value: Double, locale: Locale = MoneyPreferences.locale) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.locale = locale
        formatter.usesGroupingSeparator = false
        formatter.minimumFractionDigits = 0
        formatter.maximumFractionDigits = 2
        formatter.roundingMode = .halfUp
        return formatter.string(from: NSNumber(value: value.isFinite ? value : 0)) ?? "\(value)"
    }

    /// Tutar girişinde Türkçe ve uluslararası ondalık ayraçlarını güvenli biçimde çözer.
    static func parseInput(_ raw: String, allowZero: Bool = false) -> Double? {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        for token in ["₺", "\u{00A0}", " "] { cleaned = cleaned.replacingOccurrences(of: token, with: "") }
        if cleaned.isEmpty { return nil }

        let normalized: String
        let lastComma = cleaned.lastIndex(of: ",")
        let lastDot = cleaned.lastIndex(of: ".")
        if let comma = lastComma, let dot = lastDot {
            normalized = comma > dot
                ? cleaned.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: ".")
                : cleaned.replacingOccurrences(of: ",", with: "")
        } else if lastComma != nil {
            normalized = cleaned.replacingOccurrences(of: ",", with: ".")
        } else {
            normalized = cleaned
        }

        // Yalnızca rakam ve tek nokta kabul edilir (Kotlin toBigDecimalOrNull ile aynı katılık).
        guard normalized.range(of: #"^[0-9]*\.?[0-9]+$|^[0-9]+\.$"#, options: .regularExpression) != nil,
              let value = Decimal(string: normalized, locale: Locale(identifier: "en_US_POSIX")) else { return nil }
        if value < 0 || (!allowZero && value == 0) { return nil }
        // Yuvarlama ondalık sayı üzerinde yapılır (10.005 → 10.01); Double'a çevirip yuvarlamak 10.00 verir.
        let handler = NSDecimalNumberHandler(
            roundingMode: .plain, scale: 2,
            raiseOnExactness: false, raiseOnOverflow: false, raiseOnUnderflow: false, raiseOnDivideByZero: false
        )
        let rounded = NSDecimalNumber(decimal: value).rounding(accordingToBehavior: handler).doubleValue
        guard rounded.isFinite, allowZero || rounded > 0 else { return nil }
        return rounded
    }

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
