import Foundation

/// Kendi kategorini ekleme sihirbazı (Android `TransactionEditorSheet` `categoryCreationStep` 1–4):
/// 1/4 ad → 2/4 simge → 3/4 alt kategori adı (istenirse "Atla / Sadece Kategori") → 4/4 alt kategori simgesi.
/// Saf durum makinesi; görünüm `CustomCategoryEditor`'dadır.
struct CategoryWizard: Equatable {
    enum Step: Int, CaseIterable {
        case name = 1, icon, subName, subIcon
    }

    /// Oluşturulacak kategori (ve varsa ilk alt kategori).
    struct Result: Equatable {
        let name: String
        let icon: String
        let subName: String?
        let subIcon: String?
    }

    /// Android'deki gibi simgeler "category" ile başlar.
    static let defaultIcon = "category"

    private(set) var step: Step = .name
    var name = ""
    private(set) var icon = CategoryWizard.defaultIcon
    var subName = ""
    private(set) var subIcon = CategoryWizard.defaultIcon

    private static func trimmed(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Adımın "İleri" / "Tamamla" düğmesi açık mı: ad adımlarında boş ad geçilmez, simge adımları her zaman geçilir.
    var canAdvance: Bool {
        switch step {
        case .name: return !Self.trimmed(name).isEmpty
        case .subName: return !Self.trimmed(subName).isEmpty
        case .icon, .subIcon: return true
        }
    }

    /// Sonraki adım; son adımda değişmez (orada "Tamamla & Kaydet" `result` ile kaydeder).
    mutating func next() {
        guard canAdvance, let following = Step(rawValue: step.rawValue + 1) else { return }
        step = following
    }

    /// Önceki adım. İlk adımda false döner: pencere kapanır (Android 1/4'te "Vazgeç").
    @discardableResult
    mutating func back() -> Bool {
        guard let previous = Step(rawValue: step.rawValue - 1) else { return false }
        step = previous
        return true
    }

    /// 2/4'te simgeye dokunmak simgeyi seçer ve alt kategori adına geçer; 4/4'te yalnızca seçer.
    mutating func pick(icon option: String) {
        switch step {
        case .icon:
            icon = option
            step = .subName
        case .subIcon:
            subIcon = option
        case .name, .subName:
            break
        }
    }

    /// Kaydedilecekler. [skipSubCategory] 3/4'teki "Atla / Sadece Kategori"dir: yalnızca kategori oluşturulur.
    /// Ad boşsa (ya da alt kategori adı istenip boşsa) nil.
    func result(skipSubCategory: Bool = false) -> Result? {
        let categoryName = Self.trimmed(name)
        guard !categoryName.isEmpty else { return nil }
        if skipSubCategory { return Result(name: categoryName, icon: icon, subName: nil, subIcon: nil) }
        let sub = Self.trimmed(subName)
        guard step == .subIcon, !sub.isEmpty else { return nil }
        return Result(name: categoryName, icon: icon, subName: sub, subIcon: subIcon)
    }
}
