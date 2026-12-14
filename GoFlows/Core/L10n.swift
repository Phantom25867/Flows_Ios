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
    static var locale: Locale {
        Locale(identifier: languageCode)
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
