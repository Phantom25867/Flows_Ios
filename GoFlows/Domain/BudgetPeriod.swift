import Foundation

/// Bütçe dönemi (yıl, ay). Ay 0 tabanlıdır (0 = Ocak), Android Calendar.MONTH ile aynı.
struct YearMonth: Hashable, Comparable, Codable {
    let year: Int
    let month: Int

    static func < (lhs: YearMonth, rhs: YearMonth) -> Bool {
        (lhs.year, lhs.month) < (rhs.year, rhs.month)
    }

    func shifted(by delta: Int) -> YearMonth {
        let total = year * 12 + month + delta
        let y = Int((Double(total) / 12).rounded(.down))
        return YearMonth(year: y, month: total - y * 12)
    }
}

/// Bütçe dönemi başlangıç günü (Ayarlar → Bütçe Dönem Başlangıcı, 1-28).
/// Örn. 15 seçiliyse "Aralık" dönemi 15 Aralık – 14 Ocak arasını kapsar.
enum BudgetPeriod {
    nonisolated(unsafe) static var startDay: Int = 1
    nonisolated(unsafe) static var calendar: Calendar = .current

    /// Başlangıç gününü 1-28 aralığına getirir.
    static func clampStartDay(_ day: Int) -> Int { min(max(day, 1), 28) }

    /// Bir anın ait olduğu bütçe dönemi. Başlangıç günü 1 ise takvim ayıyla aynıdır.
    static func yearMonth(of millis: Int64) -> YearMonth {
        yearMonth(of: millis, startDay: startDay)
    }

    /// [yearMonth(of:)] ile aynı, kişisel ayar yerine verilen başlangıç gününe göre (ör. ailenin ortak günü).
    static func yearMonth(of millis: Int64, startDay: Int) -> YearMonth {
        let comps = calendar.dateComponents([.year, .month, .day], from: Date(millis: millis))
        let ym = YearMonth(year: comps.year!, month: comps.month! - 1)
        return comps.day! < clampStartDay(startDay) ? ym.shifted(by: -1) : ym
    }

    static var current: YearMonth { yearMonth(of: .nowMillis) }

    /// Dönemin ilk gününün başlangıcı (00:00).
    static func startMillis(_ ym: YearMonth) -> Int64 {
        startMillis(ym, startDay: startDay)
    }

    static func startMillis(_ ym: YearMonth, startDay: Int) -> Int64 {
        let date = calendar.date(from: DateComponents(year: ym.year, month: ym.month + 1, day: clampStartDay(startDay)))!
        return date.millis
    }

    /// Dönemin gün sayısı.
    static func lengthDays(_ ym: YearMonth) -> Int {
        let days = Double(startMillis(ym.shifted(by: 1)) - startMillis(ym)) / 86_400_000.0
        return max(Int(days.rounded()), 1)
    }

    /// Bir anın kendi dönemi içindeki gün sırası (1'den başlar).
    static func dayIndex(of millis: Int64) -> Int {
        let ym = yearMonth(of: millis)
        let days = Double(startOfDay(millis) - startMillis(ym)) / 86_400_000.0
        return Int(days.rounded()) + 1
    }

    static func startOfDay(_ millis: Int64) -> Int64 {
        calendar.startOfDay(for: Date(millis: millis)).millis
    }

    /// Başlangıç günü 1 değilse dönemin tarih aralığı, ör. "15 Ara – 14 Oca"; aksi halde nil.
    static func rangeText(_ ym: YearMonth, locale: Locale = L10n.locale) -> String? {
        rangeText(ym, startDay: startDay, locale: locale)
    }

    static func rangeText(_ ym: YearMonth, startDay: Int, locale: Locale = L10n.locale) -> String? {
        let day = clampStartDay(startDay)
        guard day > 1 else { return nil }
        let start = Date(millis: startMillis(ym, startDay: day))
        let end = calendar.date(byAdding: .day, value: -1, to: Date(millis: startMillis(ym.shifted(by: 1), startDay: day)))!
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.setLocalizedDateFormatFromTemplate("dMMM")
        return "\(formatter.string(from: start)) – \(formatter.string(from: end))"
    }

    /// "Aralık 2026", "December 2026", "2026年12月".
    static func title(_ ym: YearMonth, locale: Locale = L10n.locale) -> String {
        let date = calendar.date(from: DateComponents(year: ym.year, month: ym.month + 1, day: 1, hour: 12))!
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.setLocalizedDateFormatFromTemplate("MMMMy")
        let text = formatter.string(from: date)
        return text.prefix(1).uppercased(with: locale) + text.dropFirst()
    }
}

/// Bütçe ekranı ile Genel Bakış kartlarının ortak kullandığı aylık bütçe özeti.
struct MonthBudgetSnapshot: Equatable {
    let income: Double
    let fixedExpense: Double
    let variableExpense: Double
    let unpaidRecurringReserve: Double
    let unpaidRecurringCount: Int
    let savingsAllocated: Double
    let safeToSpend: Double
    let daysInMonth: Int
    let elapsedDays: Int
    let remainingDays: Int
    let dailySafeLimit: Double

    var totalExpense: Double { fixedExpense + variableExpense }
}

/// Birikim eklemesi. `fromBudget` true ise tutar harcanabilir bütçeden düşer, false ise bütçe dışından
/// biriktirilmiştir (Android `SavingsContribution`). Alanı olmayan eski kayıtlar true sayılır.
struct SavingsContribution: Codable, Equatable, Identifiable {
    var id: String = UUID().uuidString
    let amount: Double
    let timestampMillis: Int64
    var fromBudget: Bool = true

    private enum CodingKeys: String, CodingKey { case id, amount, timestampMillis, fromBudget }
}

extension SavingsContribution {
    /// Sentezlenen çözücü eksik alanda hata verirdi; alanı olmayan eski yerel kayıtlar kaybolmasın.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        amount = try c.decode(Double.self, forKey: .amount)
        timestampMillis = try c.decode(Int64.self, forKey: .timestampMillis)
        fromBudget = try c.decodeIfPresent(Bool.self, forKey: .fromBudget) ?? true
    }
}

enum BudgetMath {
    static func snapshot(
        transactions: [TransactionItem],
        savingsContributions: [SavingsContribution],
        period ym: YearMonth,
        nowMillis: Int64 = .nowMillis
    ) -> MonthBudgetSnapshot {
        let isCurrent = BudgetPeriod.yearMonth(of: nowMillis) == ym
        let monthTx = transactions.filter { BudgetPeriod.yearMonth(of: $0.timestampMillis) == ym }
        let monthExpenses = monthTx.filter { $0.type == .EXPENSE }

        let income = monthTx.filter { $0.type == .INCOME }.reduce(0) { $0 + $1.amount }
        let fixedExpense = monthExpenses.filter { $0.isRecurring }.reduce(0) { $0 + $1.amount }
        let variableExpense = monthExpenses.filter { !$0.isRecurring }.reduce(0) { $0 + $1.amount }

        // Bu ay henüz ödenmemiş tekrarlayan ödemeler harcanabilir tutardan önceden ayrılır.
        var unpaidCount = 0
        var unpaidReserve = 0.0
        if isCurrent {
            var paidCounts: [String: Int] = [:]
            for item in monthExpenses where item.isRecurring { paidCounts[item.recurringKey, default: 0] += 1 }
            var seen = Set<String>()
            let templates = transactions
                .filter { $0.type == .EXPENSE && $0.isRecurring }
                .sorted { $0.timestampMillis > $1.timestampMillis }
                .filter { seen.insert($0.recurringKey).inserted }
            let starts = planStarts(transactions)
            for template in templates {
                let expected = expectedOccurrences(template, in: ym, planStartMillis: starts[template.recurringKey])
                let unpaid = max(expected - (paidCounts[template.recurringKey] ?? 0), 0)
                unpaidCount += unpaid
                unpaidReserve += Double(unpaid) * template.amount
            }
        }

        // Yalnızca bütçeden düşülen birikimler harcanabilir tutarı azaltır (Android ile aynı).
        let savingsAllocated = savingsContributions
            .filter { $0.fromBudget && BudgetPeriod.yearMonth(of: $0.timestampMillis) == ym }
            .reduce(0) { $0 + $1.amount }
        let safeToSpend = income - fixedExpense - variableExpense - unpaidReserve - savingsAllocated

        let days = BudgetPeriod.lengthDays(ym)
        let elapsed = isCurrent ? min(max(BudgetPeriod.dayIndex(of: nowMillis), 1), days) : days
        let remaining = isCurrent ? max(days - elapsed + 1, 1) : 1
        let daily = (isCurrent && safeToSpend > 0) ? safeToSpend / Double(remaining) : 0

        return MonthBudgetSnapshot(
            income: income, fixedExpense: fixedExpense, variableExpense: variableExpense,
            unpaidRecurringReserve: unpaidReserve, unpaidRecurringCount: unpaidCount,
            savingsAllocated: savingsAllocated, safeToSpend: safeToSpend,
            daysInMonth: days, elapsedDays: elapsed, remainingDays: remaining, dailySafeLimit: daily
        )
    }

    /// Her tekrar planının başlangıcı: planın en eski kaydının zamanı (Android `recurringPlanStarts`).
    static func planStarts(_ transactions: [TransactionItem]) -> [String: Int64] {
        var starts: [String: Int64] = [:]
        for item in transactions where item.isRecurring {
            starts[item.recurringKey] = min(starts[item.recurringKey] ?? item.timestampMillis, item.timestampMillis)
        }
        return starts
    }

    /// Bir şablonun seçilen bütçe döneminde kaç kez planlandığı. `planStartMillis` planın ilk kaydının zamanıdır;
    /// şablon (en yeni kayıt) yalnızca sıklık ve tutar için kullanılır.
    static func expectedOccurrences(_ item: TransactionItem, in ym: YearMonth, planStartMillis: Int64? = nil) -> Int {
        guard item.isRecurring else { return 0 }
        let planStart = planStartMillis ?? item.timestampMillis
        let cal = BudgetPeriod.calendar
        let dayCount = BudgetPeriod.lengthDays(ym)
        let start = BudgetPeriod.yearMonth(of: planStart)
        let isStartPeriod = ym == start
        // Plan oluşturulmadan önceki dönemlere ödeme öngörüsü yazma.
        if ym < start { return 0 }

        let firstDay = isStartPeriod ? min(max(BudgetPeriod.dayIndex(of: planStart), 1), dayCount) : 1
        let periodStart = Date(millis: BudgetPeriod.startMillis(ym))
        switch item.recurringFrequency {
        case .DAILY:
            return max(dayCount - firstDay + 1, 1)
        case .WEEKLY:
            let scheduled = min(max(item.recurringDayOfWeek, 1), 7)
            let occurrences = (firstDay...max(firstDay, dayCount)).filter { index in
                guard index <= dayCount else { return false }
                let day = cal.date(byAdding: .day, value: index - 1, to: periodStart)!
                return cal.component(.weekday, from: day) == scheduled
            }.count
            // İlk kayıt, seçilen gün farklı olsa bile gerçek bir başlangıç ödemesidir.
            let startIsScheduled = cal.component(.weekday, from: Date(millis: planStart)) == scheduled
            return max(occurrences + ((isStartPeriod && !startIsScheduled) ? 1 : 0), 1)
        case .MONTHLY:
            return 1
        }
    }
}
