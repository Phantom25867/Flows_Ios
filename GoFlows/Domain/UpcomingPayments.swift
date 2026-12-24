import Foundation

/// Tekrarlayan gider hesabı için gereken asgari kayıt bilgisi (Android `RecurringRecord`).
struct RecurringRecord: Equatable {
    let key: String
    let title: String
    let amount: Double
    let currencyCode: String
    /// "DAILY", "WEEKLY" veya "MONTHLY"
    let frequency: String
    /// Calendar weekday (1 = Pazar … 7 = Cumartesi)
    let dayOfWeek: Int
    /// Ayın günü (1-31; kısa aylarda ayın son gününe çekilir)
    let dayOfMonth: Int
    let timestampMillis: Int64
    /// Yerleşik kategori kimliği; başlık boşsa gösterilecek kategori adını bulmak için.
    var categoryId: String = ""
}

struct UpcomingPayment: Equatable, Identifiable {
    let key: String
    let title: String
    let amount: Double
    let currencyCode: String
    let dueMillis: Int64
    /// 0 = bugün, 1 = yarın …
    let daysLeft: Int
    var categoryId: String = ""

    var id: String { key }
}

enum UpcomingPayments {
    /// Bugünden itibaren [horizonDays] gün içinde vadesi gelen ve henüz ödenmemiş tekrarlayan giderler
    /// (her plan için en yakın vade, tarihe göre sıralı).
    ///
    /// Ödendi sayma kuralı: aylıkta vadenin bütçe döneminde (başlangıç günü [budgetStartDay]), haftalıkta vadeden
    /// önceki 7 gün içinde, günlükte aynı gün aynı plana ait bir kayıt varsa. Dönem bütçe hesabıyla aynı olmalı ki
    /// "Yaklaşan ödemeler" ile bütçe rezervi çelişmesin (Android `UpcomingPayments.compute(budgetStartDay:)`).
    static func compute(
        records: [RecurringRecord],
        horizonDays: Int,
        nowMillis: Int64 = .nowMillis,
        calendar: Calendar = .current,
        budgetStartDay: Int = 1
    ) -> [UpcomingPayment] {
        let today = calendar.startOfDay(for: Date(millis: nowMillis))
        let horizon = min(max(horizonDays, 0), 60)
        let groups = Dictionary(grouping: records, by: { $0.key })

        return groups.compactMap { key, group -> UpcomingPayment? in
            guard let template = group.max(by: { $0.timestampMillis < $1.timestampMillis }),
                  let firstMillis = group.map(\.timestampMillis).min() else { return nil }
            let firstDay = calendar.startOfDay(for: Date(millis: firstMillis))
            let paidDays = group.map { calendar.startOfDay(for: Date(millis: $0.timestampMillis)) }

            for offset in 0...horizon {
                let day = calendar.date(byAdding: .day, value: offset, to: today)!
                guard day >= firstDay, isScheduled(template, day: day, calendar: calendar) else { continue }
                if isPaid(template.frequency, due: day, paidDays: paidDays, calendar: calendar, budgetStartDay: budgetStartDay) {
                    continue
                }
                return UpcomingPayment(
                    key: key, title: template.title, amount: template.amount,
                    currencyCode: template.currencyCode, dueMillis: day.millis, daysLeft: offset,
                    categoryId: template.categoryId
                )
            }
            return nil
        }.sorted { $0.dueMillis < $1.dueMillis }
    }

    private static func isScheduled(_ record: RecurringRecord, day: Date, calendar: Calendar) -> Bool {
        switch record.frequency {
        case "DAILY":
            return true
        case "WEEKLY":
            return calendar.component(.weekday, from: day) == min(max(record.dayOfWeek, 1), 7)
        default:
            let lastDay = calendar.range(of: .day, in: .month, for: day)?.count ?? 31
            return calendar.component(.day, from: day) == min(min(max(record.dayOfMonth, 1), 31), lastDay)
        }
    }

    private static func isPaid(_ frequency: String, due: Date, paidDays: [Date], calendar: Calendar, budgetStartDay: Int) -> Bool {
        switch frequency {
        case "DAILY":
            return paidDays.contains(due)
        case "WEEKLY":
            let windowStart = calendar.date(byAdding: .day, value: -6, to: due)!
            return paidDays.contains { $0 >= windowStart && $0 <= due }
        default:
            let duePeriod = periodKey(due, calendar: calendar, budgetStartDay: budgetStartDay)
            return paidDays.contains { periodKey($0, calendar: calendar, budgetStartDay: budgetStartDay) == duePeriod }
        }
    }

    /// Bütçe dönemi anahtarı: başlangıç gününden önceki günler bir önceki döneme aittir (bkz. `BudgetPeriod.yearMonth`).
    private static func periodKey(_ date: Date, calendar: Calendar, budgetStartDay: Int) -> Int {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        let monthIndex = (parts.year ?? 0) * 12 + (parts.month ?? 1) - 1
        return (parts.day ?? 1) < BudgetPeriod.clampStartDay(budgetStartDay) ? monthIndex - 1 : monthIndex
    }
}

extension Array where Element == TransactionItem {
    /// Tekrarlayan giderleri yaklaşan ödeme hesabının girdisine çevirir.
    var recurringRecords: [RecurringRecord] {
        filter { $0.type == .EXPENSE && $0.isRecurring }.map {
            RecurringRecord(
                key: $0.recurringKey, title: $0.title, amount: $0.amount, currencyCode: $0.currencyCode,
                frequency: $0.recurringFrequency.rawValue, dayOfWeek: $0.recurringDayOfWeek,
                dayOfMonth: $0.recurringDayOfMonth, timestampMillis: $0.timestampMillis,
                categoryId: $0.category.id
            )
        }
    }
}
