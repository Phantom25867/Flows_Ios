import Foundation

/// Çeviri yardımcıları. Anahtarlar Android'deki string kaynaklarıyla aynıdır
/// (tools/i18n/<dil>.tsv → <dil>.lproj/Localizable.strings).
///
/// Android'deki `txt(R.string.x, args)` karşılığı `L("x", args...)`,
/// `txtPlural(R.plurals.x, count, args)` karşılığı `LP("x", count, args...)`.
enum L10n {
    /// Uygulamanın o an kullandığı dil (Bundle'ın seçtiği yerelleştirme).
    static var languageCode: String {
        Bundle.main.preferredLocalizations.first ?? "en"
    }

    /// Tarih ve yüzde biçimleri için arayüz dilinin yereli.
    /// Bölgesiz dillerde ("en") cihaz bölgesi eklenir: İngiltere'de "en_GB" ("16 Dec", 24 saat);
    /// yalnızca "en" kullanılsaydı ABD biçimi ("Dec 16", 12 saat) gösterilirdi. "pt-BR" zaten bölgelidir.
    static var locale: Locale {
        Locale(identifier: localeIdentifier(language: languageCode, region: Locale.current.region?.identifier))
    }

    private static let availableLocaleIdentifiers = Set(Locale.availableIdentifiers)

    /// Dil + bölge birleşimi biliniyorsa onu ("en"+"GB" → "en_GB"), bilinmiyorsa ya da dil zaten bölgeliyse dili döndürür.
    static func localeIdentifier(language: String, region: String?) -> String {
        guard !language.contains("-"), !language.contains("_"), let region, !region.isEmpty else { return language }
        let candidate = "\(language)_\(region)"
        return availableLocaleIdentifiers.contains(candidate) ? candidate : language
    }

    static func string(_ key: String) -> String {
        NSLocalizedString(key, tableName: nil, bundle: .main, value: key, comment: "")
    }

    static func format(_ key: String, _ args: [String]) -> String {
        let pattern = string(key)
        // Argümansız metinlerdeki "%80" gibi ifadeler biçimlendirilmez (Android getString ile aynı).
        guard !args.isEmpty else { return pattern }
        return String(format: pattern, locale: locale, arguments: args.map { NSString(string: $0) })
    }

    /// Dilin çoğul kategorisi (CLDR kurallarının uygulamada kullanılan dillere indirgenmiş hâli).
    static func pluralCategory(_ count: Int, language: String = languageCode) -> String {
        let n = abs(count)
        switch String(language.prefix(2)) {
        case "ja", "ko":
            return "other"
        case "fr", "pt":
            return n <= 1 ? "one" : "other"
        case "pl":
            if n == 1 { return "one" }
            let mod10 = n % 10, mod100 = n % 100
            if (2...4).contains(mod10) && !(12...14).contains(mod100) { return "few" }
            return "many"
        default:
            return n == 1 ? "one" : "other"
        }
    }

    static func plural(_ key: String, _ count: Int, _ args: [String]) -> String {
        let category = pluralCategory(count)
        let candidates = ["\(key)#\(category)", "\(key)#other", "\(key)#many", "\(key)#one"]
        let resolvedKey = candidates.first { string($0) != $0 } ?? "\(key)#other"
        // Android'de olduğu gibi argüman verilmezse sayı ilk argümandır.
        let finalArgs: [String] = args.isEmpty ? ["\(count)"] : args
        return format(resolvedKey, finalArgs)
    }
}

/// `txt(R.string.key, args)` karşılığı. Tüm belirteçler `%1$@` olduğu için argümanlar metne çevrilir.
func L(_ key: String, _ args: Any...) -> String {
    L10n.format(key, args.map { "\($0)" })
}

/// `txtPlural(R.plurals.key, count, args)` karşılığı.
func LP(_ key: String, _ count: Int, _ args: Any...) -> String {
    L10n.plural(key, count, args.map { "\($0)" })
}
