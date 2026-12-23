import Foundation
import Observation

/// Çeviri yardımcıları. Anahtarlar Android'deki string kaynaklarıyla aynıdır
/// (tools/i18n/<dil>.tsv → <dil>.lproj/Localizable.strings).
///
/// Android'deki `txt(R.string.x, args)` karşılığı `L("x", args...)`,
/// `txtPlural(R.plurals.x, count, args)` karşılığı `LP("x", count, args...)`.
enum L10n {
    /// Uygulamanın o an kullandığı dil: uygulama içinde seçilen dil, yoksa Bundle'ın seçtiği yerelleştirme.
    static var languageCode: String {
        LanguageState.shared.selected ?? Bundle.main.preferredLocalizations.first ?? "en"
    }

    /// Tarih ve yüzde biçimleri için arayüz dilinin yereli.
    /// Bölgesiz dillerde ("en") cihaz bölgesi eklenir: İngiltere'de "en_GB" ("16 Dec", 24 saat);
    /// yalnızca "en" kullanılsaydı ABD biçimi ("Dec 16", 12 saat) gösterilirdi. "pt-BR" zaten bölgelidir.
    static var locale: Locale {
        Locale(identifier: localeIdentifier(language: languageCode, region: Locale.current.region?.identifier))
    }

    /// Ses tanıma yereli. SFSpeechRecognizer "zh-Hans" gibi yalnızca yazı sistemli etiketleri tanımaz;
    /// Çince için bölgeli yerel verilir (zh_CN, zh_TW, Hong Kong ve Makao'da zh_HK), diğer dillerde `locale`.
    static var speechLocale: Locale {
        speechLocale(language: languageCode, region: Locale.current.region?.identifier)
    }

    static func speechLocale(language: String, region: String?) -> Locale {
        guard language.lowercased().hasPrefix("zh") else {
            return Locale(identifier: localeIdentifier(language: language, region: region))
        }
        let upperRegion = region?.uppercased() ?? ""
        if language.contains("Hant") {
            return Locale(identifier: ["HK", "MO"].contains(upperRegion) ? "zh_HK" : "zh_TW")
        }
        return Locale(identifier: "zh_CN")
    }

    private static let availableLocaleIdentifiers = Set(Locale.availableIdentifiers)

    /// Dil + bölge birleşimi biliniyorsa onu ("en"+"GB" → "en_GB"), bilinmiyorsa ya da dil zaten bölgeliyse dili döndürür.
    static func localeIdentifier(language: String, region: String?) -> String {
        guard !language.contains("-"), !language.contains("_"), let region, !region.isEmpty else { return language }
        let candidate = "\(language)_\(region)"
        return availableLocaleIdentifiers.contains(candidate) ? candidate : language
    }

    static func string(_ key: String) -> String {
        NSLocalizedString(key, tableName: nil, bundle: LanguageState.shared.bundle, value: key, comment: "")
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
        case "ja", "ko", "zh":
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

/// Uygulama içinden seçilen dil (Android "Uygulama Dili"). Boşsa cihaz dili kullanılır.
/// @Observable olduğu için `L()` okuyan görünümler dil değişince yeniden çizilir.
@Observable
final class LanguageState {
    static let shared = LanguageState()

    private static let key = "app_language"
    /// Uygulamadaki yerelleştirmeler (Resources/<dil>.lproj).
    static let supported = ["tr", "en", "de", "es", "fr", "it", "ja", "ko", "pl", "pt-BR", "zh-Hans", "zh-Hant", "nl"]

    /// Seçili dil kodu; nil ise cihaz dili.
    private(set) var selected: String?
    /// Metinlerin okunduğu paket: seçili dilin .lproj klasörü ya da ana paket.
    private(set) var bundle: Bundle = .main

    private init() {
        apply(UserDefaults.standard.string(forKey: Self.key))
    }

    /// nil ya da boş metin cihaz diline döner. Sistem metinleri (tarih seçici vb.) için AppleLanguages da
    /// ayarlanır; bunlar uygulama yeniden açılınca seçili dile geçer.
    func select(_ code: String?) {
        let value = (code?.isEmpty ?? true) ? nil : code
        let defaults = UserDefaults.standard
        if let value {
            defaults.set(value, forKey: Self.key)
            defaults.set([value], forKey: "AppleLanguages")
        } else {
            defaults.removeObject(forKey: Self.key)
            defaults.removeObject(forKey: "AppleLanguages")
        }
        apply(value)
    }

    private func apply(_ code: String?) {
        guard let code, Self.supported.contains(code),
              let path = Bundle.main.path(forResource: code, ofType: "lproj"),
              let languageBundle = Bundle(path: path) else {
            selected = nil
            bundle = .main
            return
        }
        selected = code
        bundle = languageBundle
    }

    /// Dilin kendi dilindeki adı ("Türkçe", "Deutsch").
    static func nativeName(_ code: String) -> String {
        let locale = Locale(identifier: code)
        return locale.localizedString(forIdentifier: code)?.capitalized(with: locale) ?? code
    }

    /// Cihaz dilinin arayüz dilindeki adı ("Cihaz dili (Türkçe)" satırı için).
    static var deviceLanguageName: String {
        let device = Locale.preferredLanguages.first ?? "en"
        return L10n.locale.localizedString(forIdentifier: device)?.capitalized(with: L10n.locale) ?? device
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
