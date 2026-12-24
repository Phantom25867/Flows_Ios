import Foundation
import UserNotifications

/// Bütçe uyarıları ve ödeme hatırlatıcıları (Android `GoFlowsNotifications` + `ReminderWorker`).
/// iOS'ta arka plan işi yerine yerel bildirimler önceden takvime kurulur; veri veya ayar değişince yenilenir.
@MainActor
enum NotificationScheduler {
    private static let budgetMarksKey = "notified_budget_alerts"
    private static let paymentMarksKey = "notified_payment_reminders"
    private static let paymentPrefix = "pay|"
    private static let dailyPrefix = "daily|"
    /// Ödeme hatırlatıcısının gönderildiği saat.
    private static let reminderHour = 9

    static var center: UNUserNotificationCenter { .current() }

    /// Bildirim izni var mı? Açılışta izin penceresi gösterilmez (Android d18ba73); izin yalnızca Ayarlar'da
    /// bildirimler açılınca ya da "Bildirim izni kapalı" satırına dokununca istenir (`requestAccess`).
    static func isAuthorized() async -> Bool {
        switch await center.notificationSettings().authorizationStatus {
        case .authorized, .provisional, .ephemeral: return true
        default: return false
        }
    }

    /// İzin daha önce sorulmadıysa sorar ve sonucu döner. Daha önce reddedildiyse sistem bir daha sormaz:
    /// `nil` döner, çağıran iOS Ayarlar'ındaki bildirim sayfasını açar.
    static func requestAccess() async -> Bool? {
        switch await center.notificationSettings().authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            return true
        case .notDetermined:
            return (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
        default:
            return nil
        }
    }

    /// Veri veya ayar değişince çağrılır.
    static func update(store: FinanceStore) async {
        let settings = store.settings
        guard settings.budgetAlertsEnabled || settings.paymentRemindersEnabled || settings.dailyReminderEnabled else {
            await removePaymentRequests()
            await removeDailyRequests()
            return
        }
        guard await isAuthorized() else { return }
        if settings.budgetAlertsEnabled { postBudgetAlerts(store: store) }
        await schedulePaymentReminders(store: store, enabled: settings.paymentRemindersEnabled)
        await scheduleDailyReminders(store: store)
    }

    // MARK: Günlük hatırlatıcı

    private static func removeDailyRequests() async {
        let pending = await center.pendingNotificationRequests()
        center.removePendingNotificationRequests(withIdentifiers: pending.map(\.identifier).filter { $0.hasPrefix(dailyPrefix) })
    }

    /// Önümüzdeki günler için seçili saatte hatırlatıcı kurar; bugün kayıt girildiyse bugünkü atlanır
    /// (Android'de sunucu "bugün kayıt var mı" diye bakar; burada kayıt değişince takvim yenilenir).
    private static func scheduleDailyReminders(store: FinanceStore) async {
        await removeDailyRequests()
        // Yerine yeni bir yenileme başladıysa (ör. az önce kayıt eklendi) eski hesapla bugünkü kurulmasın.
        guard store.settings.dailyReminderEnabled, !Task.isCancelled else { return }
        let calendar = Calendar.current
        let now = Date()
        let todayStart = calendar.startOfDay(for: now).millis
        let hasRecordToday = store.transactions.contains { $0.timestampMillis >= todayStart && $0.timestampMillis <= now.millis }
        let dates = DailyReminderSchedule.fireDates(now: now, minutes: store.settings.dailyReminderMinutes,
                                                    hasRecordToday: hasRecordToday, calendar: calendar)
        for date in dates {
            let components = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
            let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
            post(id: dailyPrefix + String(calendar.startOfDay(for: date).millis), title: "Flows",
                 body: L("gunluk_hatirlatici_metin"), trigger: trigger)
        }
    }

    // MARK: Bütçe uyarıları

    private static func postBudgetAlerts(store: FinanceStore) {
        guard !store.categoryLimits.isEmpty || store.monthlyLimit > 0 else { return }
        let notified = Set(store.prefs.stringArray(forKey: budgetMarksKey) ?? [])
        let result = BudgetAlerts.evaluate(transactions: store.displayTransactions, limits: store.categoryLimits,
                                           monthlyLimit: store.monthlyLimit, period: BudgetPeriod.current, notified: notified)
        for alert in result.alerts {
            let label = alert.category?.label ?? L("aylik_toplam_butce")
            let title: String
            let body: String
            if alert.threshold == 100 {
                title = L("limiti_asildi", label)
                body = L("bu_donem_harcadin_limitin", Money.format(alert.spent, ignorePrivacy: true), Money.format(alert.limit, ignorePrivacy: true))
            } else {
                title = L("limitinin_80_ine_ulastin", label)
                body = L("kalan_limit", Money.format(alert.limit - alert.spent, ignorePrivacy: true), Money.format(alert.limit, ignorePrivacy: true))
            }
            post(id: "budget|" + alert.mark, title: title, body: body, trigger: nil)
        }
        if result.marks != notified { store.prefs.set(Array(result.marks), forKey: budgetMarksKey) }
    }

    /// Verileri sıfırlarken gönderilmiş uyarı kayıtları da silinir.
    static func clearBudgetMarks(store: FinanceStore) {
        store.prefs.removeObject(forKey: budgetMarksKey)
    }

    // MARK: Ödeme hatırlatıcıları

    private static func removePaymentRequests() async {
        let pending = await center.pendingNotificationRequests()
        center.removePendingNotificationRequests(withIdentifiers: pending.map(\.identifier).filter { $0.hasPrefix(paymentPrefix) })
    }

    /// Her yaklaşan ödeme için, vadeden "Yaklaşan Ödemeler" gün sayısı kadar önce saat 9'da bir bildirim kurulur;
    /// o an geçmişse hemen gönderilir. Gönderilen her vade bir kez bildirilir (Android ile aynı işaret biçimi).
    private static func schedulePaymentReminders(store: FinanceStore, enabled: Bool) async {
        await removePaymentRequests()
        guard enabled else { return }
        var notified = Set(store.prefs.stringArray(forKey: paymentMarksKey) ?? [])
        // Takvimden teslim edilmiş bildirimler de gönderilmiş sayılır.
        for delivered in await center.deliveredNotifications() where delivered.request.identifier.hasPrefix(paymentPrefix) {
            notified.insert(String(delivered.request.identifier.dropFirst(paymentPrefix.count)))
        }

        let calendar = Calendar.current
        let now = Date()
        let horizon = min(max(store.settings.storyHorizonDays, 0), 60)
        let upcoming = UpcomingPayments.compute(records: store.transactions.recurringRecords, horizonDays: 60,
                                                budgetStartDay: store.settings.budgetStartDay)
        for payment in upcoming {
            let marker = "\(payment.key)|\(payment.dueMillis)"
            if notified.contains(marker) { continue }
            let due = Date(millis: payment.dueMillis)
            let fireDay = calendar.date(byAdding: .day, value: -horizon, to: calendar.startOfDay(for: due)) ?? due
            let fireDate = calendar.date(bySettingHour: reminderHour, minute: 0, second: 0, of: fireDay) ?? fireDay
            let immediate = fireDate <= now
            let daysLeft = immediate ? payment.daysLeft
                : max(calendar.dateComponents([.day], from: calendar.startOfDay(for: fireDate), to: calendar.startOfDay(for: due)).day ?? 0, 0)
            let whenText: String
            switch daysLeft {
            case 0: whenText = L("bugun_2")
            case 1: whenText = L("yarin")
            default: whenText = LP("gun_sonra", daysLeft, daysLeft)
            }
            let currency = AppCurrency.fromCode(payment.currencyCode) ?? store.mainCurrency
            let body = L("tutarindaki_odemen", Money.format(payment.amount, currency: currency, ignorePrivacy: true), whenText)
            let trigger: UNNotificationTrigger
            if immediate {
                trigger = UNTimeIntervalNotificationTrigger(timeInterval: 2, repeats: false)
                notified.insert(marker)
            } else {
                trigger = UNCalendarNotificationTrigger(
                    dateMatching: calendar.dateComponents([.year, .month, .day, .hour, .minute], from: fireDate), repeats: false)
            }
            post(id: paymentPrefix + marker, title: L("yaklasan_odeme", TransactionTitle.shown(
                payment.title, categoryLabel: TransactionCategory.fromId(payment.categoryId)?.label ?? "")), body: body, trigger: trigger)
        }
        // Geçmiş vadelerin işaretleri tutulmaz; küme küçük kalır.
        let today = calendar.startOfDay(for: now).millis
        let kept = notified.filter { Int64($0.split(separator: "|").last ?? "").map { $0 >= today } ?? false }
        store.prefs.set(Array(kept), forKey: paymentMarksKey)
    }

    private static func post(id: String, title: String, body: String, trigger: UNNotificationTrigger?) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
    }
}

/// Uygulama açıkken de bildirimin üstte görünmesi için (bütçe uyarıları genelde uygulama içinde tetiklenir).
final class NotificationPresenter: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationPresenter()

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound])
    }
}
