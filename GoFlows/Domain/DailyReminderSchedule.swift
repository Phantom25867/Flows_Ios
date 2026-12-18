import Foundation

/// Günlük hatırlatıcının saat kuralları (Android `DailyReminderSchedule`).
///
/// Saatler gün içindeki dakika olarak tutulur (ör. 21:30 = 1290); seçilebilir saatler 19:00–23:30 arasında
/// 15 dakikalık adımlardır. Android'de gönderim sunucudadır (FCM); iOS'ta yerel bildirimler önceden kurulur:
/// bugün kayıt girildiyse bugünkü atlanır.
enum DailyReminderSchedule {
    static let minMinutes = 19 * 60
    static let maxMinutes = 23 * 60 + 30
    static let stepMinutes = 15
    static let defaultMinutes = 21 * 60 + 30
    /// Önceden kurulan gün sayısı; uygulama her açıldığında yenilenir.
    static let daysAhead = 7

    /// Seçilebilir tüm saatler (dakika olarak), artan sırada.
    static let options: [Int] = Array(stride(from: minMinutes, through: maxMinutes, by: stepMinutes))

    /// Kayıtlı bir değeri geçerli bir seçeneğe getirir (aralık ya da adım dışıysa aşağı yuvarlar).
    static func normalize(_ minutes: Int) -> Int {
        let clamped = min(max(minutes, minMinutes), maxMinutes)
        return minMinutes + ((clamped - minMinutes) / stepMinutes) * stepMinutes
    }

    /// 1290 → "21:30".
    static func format(_ minutes: Int) -> String {
        String(format: "%02d:%02d", minutes / 60, minutes % 60)
    }

    /// Bildirimlerin gönderileceği anlar: bugünden başlayarak `daysAhead` gün, seçili saatte.
    /// Bugün kayıt girildiyse ya da saat geçtiyse bugünkü atlanır.
    static func fireDates(now: Date, minutes: Int, hasRecordToday: Bool, calendar: Calendar = .current) -> [Date] {
        let m = normalize(minutes)
        let today = calendar.startOfDay(for: now)
        return (0..<daysAhead).compactMap { offset -> Date? in
            if offset == 0 && hasRecordToday { return nil }
            guard let day = calendar.date(byAdding: .day, value: offset, to: today),
                  let fire = calendar.date(bySettingHour: m / 60, minute: m % 60, second: 0, of: day),
                  fire > now else { return nil }
            return fire
        }
    }
}
