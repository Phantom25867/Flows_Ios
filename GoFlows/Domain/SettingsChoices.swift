import Foundation

/// Ayarlar pencerelerinin saf kuralları (Android `SettingsScreen.kt`: `ProfileEditDialog`, `BudgetCategoryDialog`,
/// yaklaşan ödemeler `SingleChoiceDialog`). UI'dan ayrı tutulur ki test edilebilsin.
enum SettingsChoices {
    /// Yaklaşan ödemeler penceresindeki seçenekler (gün): 3 gün, 7 gün, tüm ay.
    static let horizonOptions = [3, 7, 30]

    /// Seçili seçeneğin sırası; kayıtlı değer listede yoksa Android gibi ortadaki (7 gün) seçili görünür.
    static func horizonIndex(_ days: Int) -> Int {
        horizonOptions.firstIndex(of: days) ?? 1
    }

    /// Bütçe dönemi başlangıç günü 1–28 arasıdır (her ayda bulunan gün); kaydırıcı değeri en yakın güne yuvarlanır.
    static func budgetStartDay(_ value: Double) -> Int {
        guard value.isFinite else { return 1 }
        return min(max(Int(value.rounded()), 1), 28)
    }

    /// Profil düzenleme: ad ve e-posta baştaki/sondaki boşluklardan arındırılır; ad boşsa kaydedilmez (nil).
    static func profileEdit(name: String, email: String) -> (name: String, email: String)? {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else { return nil }
        return (trimmedName, email.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}
