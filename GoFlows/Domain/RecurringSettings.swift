import Foundation

/// Düzenleyicideki "Tekrarlama ayarları" penceresinin kuralları (Android `TransactionEditorSheet`,
/// tekrar kutucuğuna uzun basınca açılan pencere). Saf; görünüm `RecurringSettingsSheet`'tedir.
enum RecurringSettings {
    /// Pencerenin taslağı: açılırken düzenleyicinin o anki değerlerinden doldurulur.
    struct Draft: Equatable {
        var frequency: RecurringFrequency
        var dayOfWeek: Int
        var dayOfMonth: Int
        /// Yalnızca yerleşik kategori seçilebilir (özel kategoride türün "Diğer"i gelir).
        var category: TransactionCategory
        var paymentMethod: PaymentMethod

        /// Günler seçicinin aralığına sıkıştırılır (Android `coerceIn`): hafta günü 1–7 (Pazar 1), ay günü 1–31.
        init(frequency: RecurringFrequency, dayOfWeek: Int, dayOfMonth: Int,
             category: TransactionCategory, paymentMethod: PaymentMethod) {
            self.frequency = frequency
            self.dayOfWeek = min(max(dayOfWeek, 1), 7)
            self.dayOfMonth = min(max(dayOfMonth, 1), 31)
            self.category = category
            self.paymentMethod = paymentMethod
        }
    }

    /// Düzenleyicinin kategori seçimi.
    struct Selection: Equatable {
        var categoryId: String
        var subCategoryId: String?
    }

    /// "Uygula"dan sonraki kategori seçimi: kategori yalnızca pencerede değiştirildiyse güncellenir
    /// (alt kategori boşalır); aksi hâlde seçili özel kategori ve alt kategori korunur.
    /// - Parameter currentCategory: düzenleyicinin bütçede kullandığı yerleşik kategori (özel kategoride "Diğer").
    static func selection(after draft: Draft, current: Selection, currentCategory: TransactionCategory) -> Selection {
        guard draft.category != currentCategory else { return current }
        return Selection(categoryId: draft.category.id, subCategoryId: nil)
    }

    /// Penceredeki kategori listesi: türün yerleşik kategorileri, çok kullanılan önce, eşitlikte tanım sırası
    /// (Android `compareByDescending { categoryUsage } thenBy ordinal`).
    static func categoryOptions(for type: TransactionType, usage: [TransactionCategory: Int]) -> [TransactionCategory] {
        TransactionCategory.selectable(for: type).enumerated().sorted { a, b in
            let aUse = usage[a.element] ?? 0, bUse = usage[b.element] ?? 0
            return aUse != bUse ? aUse > bUse : a.offset < b.offset
        }.map(\.element)
    }
}
