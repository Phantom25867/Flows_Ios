import Foundation

/// Bütçe sınırı uyarıları (Android `GoFlowsMainScreen` içindeki LaunchedEffect): içinde bulunulan dönemde bir
/// kategori limitinin %80'ine ve %100'üne ulaşıldığında, her eşik için dönemde bir kez uyarı.
/// İşaretler "KATEGORİ|yıl-ay|eşik" biçimindedir (Android ile aynı).
enum BudgetAlerts {
    struct Alert: Equatable {
        /// `nil` ise uyarı aylık toplam bütçe içindir.
        let category: TransactionCategory?
        let threshold: Int
        let spent: Double
        let limit: Double
        let mark: String
    }

    static func periodTag(_ period: YearMonth) -> String { "\(period.year)-\(period.month)" }

    /// Dönem harcaması (Android `BudgetCalculations.periodSpending`). Kategori limitleri Bütçe ekranındaki gibi
    /// yalnızca yerleşik kategorilere sayılır: kendi kategorilerin harcaması "Diğer" limitine eklenmez.
    /// Toplam ise aylık sınır kartı gibi tüm giderleri kapsar. Bütçe ekranı, Genel Bakış ve bildirim bunu kullanır.
    struct PeriodSpending: Equatable {
        let byCategory: [TransactionCategory: Double]
        let total: Double
    }

    static func periodSpending(transactions: [TransactionItem], period: YearMonth) -> PeriodSpending {
        var byCategory: [TransactionCategory: Double] = [:]
        var total = 0.0
        for item in transactions where item.type == .EXPENSE && BudgetPeriod.yearMonth(of: item.timestampMillis) == period {
            total += item.amount
            if !item.isCustomCategory { byCategory[item.category, default: 0] += item.amount }
        }
        return PeriodSpending(byCategory: byCategory, total: total)
    }

    /// Gönderilecek uyarılar ve saklanacak yeni işaret kümesi. Önceki dönemlerin işaretleri atılır.
    static func evaluate(
        transactions: [TransactionItem],
        limits: [TransactionCategory: Double],
        monthlyLimit: Double = 0,
        period: YearMonth,
        notified: Set<String>
    ) -> (alerts: [Alert], marks: Set<String>) {
        let tag = periodTag(period)
        var marks = notified.filter { $0.contains("|\(tag)|") }
        let spending = periodSpending(transactions: transactions, period: period)
        let spentByCategory = spending.byCategory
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
        // Aylık toplam bütçe: aynı %80 ve %100 eşikleri, dönem başına birer kez.
        if monthlyLimit > 0 {
            let spent = spending.total
            let threshold = spent >= monthlyLimit ? 100 : (spent >= monthlyLimit * 0.8 ? 80 : 0)
            let mark = "TOTAL|\(tag)|\(threshold)"
            if threshold > 0, !marks.contains(mark) {
                alerts.append(Alert(category: nil, threshold: threshold, spent: spent, limit: monthlyLimit, mark: mark))
                marks.insert(mark)
                if threshold == 100 { marks.insert("TOTAL|\(tag)|80") }
            }
        }
        return (alerts, marks)
    }
}

extension TransactionItem {
    /// Kullanıcının kendi adıyla eklediği kategoriye ait kayıt (Android `isCustomCategory`): özel kategori kimlikleri
    /// "custom_" ile başlar. Bu kayıtlar yerleşik "Diğer" (GENERAL) kategorisiyle saklansa da o kategorinin
    /// limitine sayılmaz. Kategori silinmiş olsa da kimlik özel kalır.
    var isCustomCategory: Bool { categoryId.hasPrefix("custom_") }
}
