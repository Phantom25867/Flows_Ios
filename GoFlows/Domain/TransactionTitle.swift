import Foundation

/// İşlem başlığının gösterimi (Android `shownTitle` / `editableTitle`, Flows_Android #56).
///
/// Eski sürümler açıklaması boş bırakılan işlemlere kategori adını o anki dilde yazıyordu ("Salary");
/// dil değişince bu başlıklar eski dilde kalıyordu. Artık boş başlık boş kaydedilir; gösterilirken boş başlık
/// ya da herhangi bir dildeki yerleşik kategori adıyla birebir aynı başlık güncel dildeki kategori adıyla
/// gösterilir. Veri değiştirilmez.
enum TransactionTitle {
    /// Gösterilecek başlık: boşsa ya da yerleşik bir kategori adıysa `categoryLabel`, değilse kullanıcının metni.
    static func shown(_ title: String, categoryLabel: String,
                      builtInNames: Set<String> = BuiltInCategoryNames.all) -> String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty || builtInNames.contains(trimmed) ? categoryLabel : trimmed
    }

    /// Düzenleyicinin başlık alanına girecek değer: yerleşik kategori adı kullanıcının yazdığı metin değildir.
    static func editable(_ title: String, builtInNames: Set<String> = BuiltInCategoryNames.all) -> String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty || builtInNames.contains(trimmed) ? "" : trimmed
    }
}

/// Yerleşik kategori adlarının uygulamadaki her dildeki karşılıkları (`<dil>.lproj/Localizable.strings`).
/// Tüm diller birlikte toplandığı için dil değişince yeniden hesaplanması gerekmez.
enum BuiltInCategoryNames {
    static let all: Set<String> = {
        var result = Set<String>()
        let keys = TransactionCategory.allCases.map(\.id)
        let main = Bundle.main
        for localization in main.localizations {
            guard let path = main.path(forResource: localization, ofType: "lproj"),
                  let bundle = Bundle(path: path) else { continue }
            for key in keys {
                let text = bundle.localizedString(forKey: key, value: key, table: nil)
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty && text != key { result.insert(text) }
            }
        }
        return result
    }()
}

extension TransactionItem {
    /// Yerleşik kategorinin güncel dildeki adıyla gösterilecek başlık (özel kategori için `FinanceStore.displayTitle`).
    var displayTitle: String { TransactionTitle.shown(title, categoryLabel: category.label) }
}
