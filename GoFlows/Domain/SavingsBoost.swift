import Foundation

/// Birikim kartındaki önerilen "+tutar" (Android `savingsSuggestedBoost`; Bütçe ve Birikim ekranları ortak):
/// harcanabilir tutar 1000 ve üstüyse 500, değilse 250; harcanabilir tutarı ve hedefe kalanı aşmaz.
/// Harcanabilir tutar yoksa öneri 0'dır (düğme kapalı).
enum SavingsBoost {
    static func suggested(safeToSpend: Double, current: Double, target: Double) -> Double {
        guard safeToSpend > 0 else { return 0 }
        return min(safeToSpend >= 1000 ? 500 : 250, safeToSpend, max(target - current, 0))
    }
}
