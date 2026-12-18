import Foundation

/// Ana ekrandaki harcama önerisi kartının hesabı: birikim hedefine göre ayarlanmış günlük, haftalık
/// ve dönemlik limitler ile çubuk grafiklerin verisi. Android `data/budget/SpendingSuggestions.kt`
/// ve web `src/lib/suggestion.ts` ile aynı kurallar.

/// Grafikteki bir çubuk: [startMillis, endMillis) aralığındaki değişken harcamalar.
struct SpendingBar: Equatable {
    let startMillis: Int64
    let endMillis: Int64
    let spent: Double
    /// Bugünü içeren çubuk.
    let isCurrent: Bool
}

/// Öneri satırında birikim hedefi için gösterilecek durum.
enum SavingsGoalNote: Equatable { case noGoal, goalReached, reserved, alreadySaved }

struct SpendingSuggestion: Equatable {
    /// Bu dönem birikim hedefi için harcanabilir tutardan ayrıca ayrılan pay.
    let savingsReserve: Double
    let goalNote: SavingsGoalNote
    /// Dönem sonuna kadar harcanabilir tutar (birikim payı düşülmüş, en az 0).
    let spendable: Double
    let dailyLimit: Double
    /// Önümüzdeki min(7, kalan gün) için harcanabilir tutar.
    let weeklyLimit: Double
    /// Haftalık çubukların çizgisi: tam bir hafta için öneri (günlük × 7).
    let weekReference: Double
    /// Aylık çubukların çizgisi: dönemin değişken harcama bütçesi (harcanan + kalan).
    let periodBudget: Double
    let days: [SpendingBar]
    let weeks: [SpendingBar]
    let months: [SpendingBar]
}

enum SpendingSuggestions {
    /// Birikim hedefi varken dönem gelirinin en çok bu kadarı birikime ayrılır (50/30/20 kuralının birikim payı).
    static let savingsShare = 0.20
    static let dayBars = 7
    static let weekBars = 5
    static let monthBars = 6

    /// Birikim hedefi için bu dönem ek olarak ayrılacak tutar: gelirin %20'si, bu dönem kumbaraya
    /// zaten konan katkılar düşülerek; hedefe kalan tutarı aşmaz.
    static func savingsReserve(income: Double, savingsAllocated: Double, savingsTarget: Double, savingsCurrent: Double) -> Double {
        guard savingsTarget > 0, income > 0 else { return 0 }
        let leftToGoal = savingsTarget - savingsCurrent
        guard leftToGoal > 0 else { return 0 }
        return max(min(income * savingsShare - savingsAllocated, leftToGoal), 0)
    }

    static func goalNote(savingsTarget: Double, savingsCurrent: Double, reserve: Double) -> SavingsGoalNote {
        if savingsTarget <= 0 { return .noGoal }
        if savingsCurrent >= savingsTarget { return .goalReached }
        return reserve > 0 ? .reserved : .alreadySaved
    }

    /// - Parameters:
    ///   - variableExpenses: değişken (tekrarlamayan) giderler: zaman ve ana para birimindeki tutar.
    ///   - safeToSpend: bütçe özetindeki harcanabilir tutar.
    ///   - periodStartOf: bir anın ait olduğu bütçe döneminin başlangıcı (00:00).
    static func compute(
        variableExpenses: [(Int64, Double)],
        income: Double,
        safeToSpend: Double,
        variableExpense: Double,
        savingsAllocated: Double,
        remainingDays: Int,
        savingsTarget: Double,
        savingsCurrent: Double,
        nowMillis: Int64,
        calendar: Calendar = BudgetPeriod.calendar,
        periodStartOf: (Int64) -> Int64
    ) -> SpendingSuggestion {
        let rawReserve = savingsReserve(income: income, savingsAllocated: savingsAllocated,
                                        savingsTarget: savingsTarget, savingsCurrent: savingsCurrent)
        // Harcanabilir tutardan fazlası ayrılamaz.
        let reserve = min(rawReserve, max(safeToSpend, 0))
        let days = max(remainingDays, 1)
        let spendable = max(safeToSpend - reserve, 0)
        let daily = income > 0 ? spendable / Double(days) : 0
        let periodBudget = income > 0 ? max(variableExpense + safeToSpend - reserve, 0) : 0

        func addDays(_ millis: Int64, _ n: Int) -> Int64 {
            calendar.date(byAdding: .day, value: n, to: Date(millis: millis))!.millis
        }
        func bar(_ start: Int64, _ end: Int64, _ isCurrent: Bool) -> SpendingBar {
            let spent = variableExpenses.filter { $0.0 >= start && $0.0 < end }.reduce(0) { $0 + $1.1 }
            return SpendingBar(startMillis: start, endMillis: end, spent: spent, isCurrent: isCurrent)
        }

        let todayStart = calendar.startOfDay(for: Date(millis: nowMillis)).millis
        let tomorrowStart = addDays(todayStart, 1)
        let dayList = (0..<dayBars).reversed().map { back -> SpendingBar in
            let start = addDays(todayStart, -back)
            return bar(start, addDays(start, 1), back == 0)
        }
        let weekList = (0..<weekBars).reversed().map { back -> SpendingBar in
            let end = addDays(tomorrowStart, -7 * back)
            return bar(addDays(end, -7), end, back == 0)
        }
        var starts: [Int64] = []
        var start = periodStartOf(nowMillis)
        for _ in 0..<monthBars {
            starts.insert(start, at: 0)
            start = periodStartOf(addDays(start, -1))
        }
        let monthList = starts.indices.map { i -> SpendingBar in
            let end = i + 1 < starts.count ? starts[i + 1] : Int64.max
            return bar(starts[i], end, i == starts.count - 1)
        }

        return SpendingSuggestion(
            savingsReserve: reserve,
            goalNote: goalNote(savingsTarget: savingsTarget, savingsCurrent: savingsCurrent, reserve: rawReserve),
            spendable: income > 0 ? spendable : 0,
            dailyLimit: daily,
            weeklyLimit: daily * Double(min(7, days)),
            weekReference: daily * 7,
            periodBudget: periodBudget,
            days: dayList,
            weeks: weekList,
            months: monthList
        )
    }
}
