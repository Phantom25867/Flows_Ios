import Foundation

/// Bütçe sınırı uyarıları (Android `GoFlowsMainScreen` içindeki LaunchedEffect): içinde bulunulan dönemde bir
/// kategori limitinin %80'ine ve %100'üne ulaşıldığında, her eşik için dönemde bir kez uyarı.
/// Aylık toplam bütçe (`monthlyLimit`) için de aynı eşikler geçerlidir; işareti "TOTAL|yıl-ay|eşik".
/// İşaretler "KATEGORİ|yıl-ay|eşik" biçimindedir (Android ile aynı).
enum BudgetAlerts {
    struct Alert: Equatable {
        /// nil: aylık toplam bütçe uyarısı.
        let category: TransactionCategory?
        let threshold: Int
        let spent: Double
        let limit: Double
        let mark: String
    }

    static func periodTag(_ period: YearMonth) -> String { "\(period.year)-\(period.month)" }

    /// Gönderilecek uyarılar ve saklanacak yeni işaret kümesi. Önceki dönemlerin işaretleri atılır.
    static func evaluate(
        transactions: [TransactionItem],
        limits: [TransactionCategory: Double],
        period: YearMonth,
        notified: Set<String>,
        monthlyLimit: Double = 0
    ) -> (alerts: [Alert], marks: Set<String>) {
        let tag = periodTag(period)
        var marks = notified.filter { $0.contains("|\(tag)|") }
        var spentByCategory: [TransactionCategory: Double] = [:]
        for item in transactions where item.type == .EXPENSE && BudgetPeriod.yearMonth(of: item.timestampMillis) == period {
            spentByCategory[item.category, default: 0] += item.amount
        }
        var alerts: [Alert] = []
        for (category, limit) in limits.sorted(by: { $0.key.id < $1.key.id }) where limit > 0 {
            let spent = spentByCategory[category] ?? 0
            let threshold: Int
            if spent >= limit { threshold = 100 } else if spent >= limit * 0.8 { threshold = 80 } else { continue }
            let mark = "\(category.rawValue)|\(tag)|\(threshold)"
            if marks.contains(mark) { continue }
            alerts.append(Alert(category: category, threshold: threshold, spent: spent, limit: limit, mark: mark))
            marks.insert(mark)
            // %100 uyarısı gittiyse sonradan %80 uyarısı gönderilmez.
            if threshold == 100 { marks.insert("\(category.rawValue)|\(tag)|80") }
        }
        // Aylık toplam bütçe: dönemdeki bütün giderler, aynı %80 ve %100 eşikleri, dönem başına birer kez.
        if monthlyLimit > 0 {
            let totalSpent = spentByCategory.values.reduce(0, +)
            let threshold = totalSpent >= monthlyLimit ? 100 : (totalSpent >= monthlyLimit * 0.8 ? 80 : 0)
            let mark = "TOTAL|\(tag)|\(threshold)"
            if threshold > 0 && !marks.contains(mark) {
                alerts.append(Alert(category: nil, threshold: threshold, spent: totalSpent, limit: monthlyLimit, mark: mark))
                marks.insert(mark)
                if threshold == 100 { marks.insert("TOTAL|\(tag)|80") }
            }
        }
        return (alerts, marks)
    }
}
