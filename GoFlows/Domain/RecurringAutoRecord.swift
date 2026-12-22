import Foundation

/// Tekrarlayan kayıtların otomatik işlenmesi (Android `RecurringAutoRecord.kt`).
///
/// Her tekrar planı (aynı `recurringKey`'e sahip kayıtlar) için bu bütçe döneminde bugüne
/// kadar gelmiş ödeme günleri bulunur. O günlerin sayısı dönemde zaten kayıtlı olan
/// (elle "ödendi" işaretlenenler dahil) kayıtlardan fazlaysa eksikler eklenir.
///
/// Kimlikler gün bazında sabittir ("auto_<plan>_<yyyyMMdd>"): iki cihaz aynı günü
/// birbirinden habersiz eklese de bulutta tek kayıt olur. Kullanıcının sildiği otomatik
/// kayıtlar `dismissedIds` ile bir daha eklenmez.
enum RecurringAutoRecord {
    static let idPrefix = "auto_"
    /// Silinen otomatik kayıt listesi sınırsız büyümesin diye tutulan en fazla kimlik.
    static let maxDismissed = 400

    static func pendingOccurrences(all: [TransactionItem], nowMillis: Int64,
                                   dismissedIds: Set<String> = []) -> [TransactionItem] {
        let period = BudgetPeriod.yearMonth(of: nowMillis)
        let today = BudgetPeriod.startOfDay(nowMillis)
        let periodStart = BudgetPeriod.startMillis(period)
        let periodDays = BudgetPeriod.lengthDays(period)
        var result: [TransactionItem] = []

        let groups = Dictionary(grouping: all.filter { $0.isRecurring && $0.type != .TRANSFER }, by: \.recurringKey)
        for key in groups.keys.sorted() {
            guard let records = groups[key],
                  let template = records.max(by: { $0.timestampMillis < $1.timestampMillis }),
                  let firstMillis = records.map(\.timestampMillis).min() else { continue }
            let planStart = BudgetPeriod.startOfDay(firstMillis)
            let inPeriod = records.filter { BudgetPeriod.yearMonth(of: $0.timestampMillis) == period }
            let due = dueDaysInPeriod(template: template, planStart: planStart, periodStart: periodStart,
                                      periodDays: periodDays, today: today)
            var missing = due.count - inPeriod.count
            guard missing > 0 else { continue }
            let recordedDays = Set(inPeriod.map { BudgetPeriod.startOfDay($0.timestampMillis) })
            for day in due.sorted(by: >) {
                if missing <= 0 { break }
                if recordedDays.contains(day) { continue }
                let id = idPrefix + key + "_" + dayStamp(day)
                missing -= 1
                if dismissedIds.contains(id) { continue }
                var copy = template
                copy.id = id
                copy.timestampMillis = day + timeOfDay(template.timestampMillis)
                copy.recurringId = key
                copy.isAiScanned = false
                copy.receiptUri = nil
                copy.originalAmount = nil
                result.append(copy)
            }
        }
        return result
    }

    /// Planın bu dönemde bugüne (dahil) kadar gelmiş ödeme günleri (gün başı).
    static func dueDaysInPeriod(template: TransactionItem, planStart: Int64, periodStart: Int64,
                                periodDays: Int, today: Int64) -> [Int64] {
        let calendar = BudgetPeriod.calendar
        let startDate = Date(millis: periodStart)
        let days: [Int64] = (0..<periodDays).compactMap { index in
            calendar.date(byAdding: .day, value: index, to: startDate)?.millis
        }.filter { $0 >= planStart && $0 <= today }
        guard !days.isEmpty else { return [] }

        // Planın başladığı gün her zaman ilk ödemedir (kaydın kendisi).
        let startsThisPeriod = planStart >= periodStart
        let scheduled: [Int64]
        switch template.recurringFrequency {
        case .DAILY:
            scheduled = days
        case .WEEKLY:
            let dow = min(max(template.recurringDayOfWeek, 1), 7)
            scheduled = days.filter { calendar.component(.weekday, from: Date(millis: $0)) == dow }
        case .MONTHLY:
            if startsThisPeriod {
                scheduled = []
            } else {
                scheduled = Array(days.filter { day in
                    let date = Date(millis: day)
                    let maxDay = calendar.range(of: .day, in: .month, for: date)?.count ?? 31
                    let wanted = min(max(template.recurringDayOfMonth, 1), maxDay)
                    return calendar.component(.day, from: date) == wanted
                }.prefix(1))
            }
        }
        if startsThisPeriod && !scheduled.contains(planStart) { return [planStart] + scheduled }
        return scheduled
    }

    /// Silinen otomatik kimlikleri ekler; gün damgasına göre sıralı son `maxDismissed` tanesi tutulur.
    static func mergeDismissed(_ existing: Set<String>, adding ids: [String]) -> Set<String> {
        let merged = existing.union(ids.filter { $0.hasPrefix(idPrefix) })
        let sorted = merged.sorted { suffix($0) < suffix($1) }
        return Set(sorted.suffix(maxDismissed))
    }

    private static func suffix(_ id: String) -> Substring {
        id.split(separator: "_").last ?? Substring(id)
    }

    /// Kimlik bütün cihazlarda (Android, web) aynı olmalı: kullanıcının takvimi Budist ya da Japon olsa da Miladi tarih
    /// yazılır (yoksa "auto_x_25691205" gibi farklı kimlikler aynı günü iki kez kaydederdi).
    private static func dayStamp(_ day: Int64) -> String {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = BudgetPeriod.calendar.timeZone
        let c = gregorian.dateComponents([.year, .month, .day], from: Date(millis: day))
        return String(format: "%04d%02d%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    private static func timeOfDay(_ millis: Int64) -> Int64 {
        millis - BudgetPeriod.startOfDay(millis)
    }
}
