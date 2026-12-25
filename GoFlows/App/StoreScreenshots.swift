#if DEBUG
import Foundation

/// App Store ekran görüntüleri için örnek veri. Yalnızca hata ayıklama derlemesinde vardır ve yalnızca
/// `-magaza_ekrani <ekran>` başlatma argümanı verilince çalışır (`.github/workflows/magaza-goruntuleri.yml`).
/// Misafir oturumu da argümanla açılır: `-guest_session_active YES`.
@MainActor
enum StoreScreenshots {
    /// Açılacak ekran; argüman yoksa nil.
    static var screen: String? { UserDefaults.standard.string(forKey: "magaza_ekrani") }

    static func prepare(_ store: FinanceStore) {
        guard screen != nil, GuestSession.isGuestUser(store.userId) else { return }
        let turkish = L10n.languageCode == "tr"
        if store.needsRegionSetup {
            store.completeRegionSetup(country: turkish ? .TURKEY : .USA, currency: turkish ? .TRY : .USD)
        }
        guard store.transactions.isEmpty else { return }
        store.profileName = turkish ? "Deniz Yılmaz" : "Alex Morgan"
        store.settings.autoRecordRecurring = false
        store.dashboardCards = store.dashboardCards.map { card in
            var card = card
            // Boş ya da ağ isteyen kartlar görüntüde yer kaplamasın.
            if [.family, .marketPrices, .investments].contains(card.type) { card.isVisible = false }
            return card
        }

        let currency = store.mainCurrency.code
        let main = AccountBalances.defaultAccountId
        store.saveAccount(id: main, name: turkish ? "Maaş hesabı" : "Checking", type: .BANK, currencyCode: currency,
                          openingBalance: turkish ? 24_500 : 1_850)
        store.saveAccount(id: nil, name: turkish ? "Nakit" : "Cash", type: .CASH, currencyCode: currency,
                          openingBalance: turkish ? 2_400 : 140)
        store.saveAccount(id: nil, name: turkish ? "Birikim" : "Savings", type: .SAVINGS, currencyCode: currency,
                          openingBalance: turkish ? 96_000 : 7_200)

        typealias Row = (tr: String, en: String, trAmount: Double, enAmount: Double, category: TransactionCategory,
                         method: PaymentMethod, daysAgo: Int)
        let rows: [Row] = [
            ("Haftalık market", "Weekly groceries", 1_845, 92.40, .DINING, .CREDIT_CARD, 0),
            ("Kahve", "Coffee", 165, 5.50, .DINING, .CREDIT_CARD, 0),
            ("Akaryakıt", "Gas", 1_620, 48.20, .TRANSPORT, .CREDIT_CARD, 1),
            ("Eczane", "Pharmacy", 385, 18.75, .HEALTH, .DEBIT_CARD, 2),
            ("Akşam yemeği", "Dinner out", 1_280, 64, .DINING, .CREDIT_CARD, 3),
            ("Kışlık mont", "Winter coat", 3_490, 129, .SHOPPING, .CREDIT_CARD, 5),
            ("Sinema", "Movie night", 520, 32, .LIFESTYLE, .CREDIT_CARD, 6),
            ("Haftalık market", "Weekly groceries", 1_710, 87.15, .DINING, .CREDIT_CARD, 7),
            ("Toplu taşıma kartı", "Transit pass", 600, 45, .TRANSPORT, .CASH, 9),
            ("Kitap", "Books", 430, 27.90, .LIFESTYLE, .CREDIT_CARD, 11),
            ("Haftalık market", "Weekly groceries", 1_930, 95.60, .DINING, .CREDIT_CARD, 14),
            ("Elektrik faturası", "Electric bill", 890, 74, .HOUSING, .DEBIT_CARD, 15),
            ("Spor salonu", "Gym", 1_100, 39, .HEALTH, .CREDIT_CARD, 17),
        ]
        let day: Int64 = 86_400_000
        let now = Int64.nowMillis
        // Bugünün kayıtları gelecekte görünmesin diye saat geriye doğru dağıtılır.
        for (index, row) in rows.enumerated() {
            store.upsert(TransactionItem(
                title: turkish ? row.tr : row.en, amount: turkish ? row.trAmount : row.enAmount, type: .EXPENSE,
                category: row.category, paymentMethod: row.method,
                timestampMillis: now - Int64(row.daysAgo) * day - Int64(index + 1) * 900_000,
                isAiScanned: index == 0, currencyCode: currency))
        }

        let calendar = Calendar.current
        func previousPeriod(_ back: Int, day: Int) -> Int64 {
            let month = calendar.date(byAdding: .month, value: -back, to: Date()) ?? Date()
            var parts = calendar.dateComponents([.year, .month], from: month)
            parts.day = day
            parts.hour = 10
            return Int64((calendar.date(from: parts) ?? month).timeIntervalSince1970 * 1000)
        }
        // Raporlardaki 6 aylık grafik için maaş, kira ve değişken giderler.
        let variable = turkish ? [15_200.0, 17_900, 14_300, 18_600, 16_100, 13_800] : [980.0, 1_120, 905, 1_240, 1_010, 870]
        for back in 0..<6 {
            store.upsert(TransactionItem(title: turkish ? "Maaş" : "Salary", amount: turkish ? 68_000 : 4_600, type: .INCOME,
                                         category: .SALARY, paymentMethod: .DEBIT_CARD,
                                         timestampMillis: previousPeriod(back, day: 1), currencyCode: currency))
            store.upsert(TransactionItem(title: turkish ? "Kira" : "Rent", amount: turkish ? 22_000 : 1_450, type: .EXPENSE,
                                         category: .HOUSING, paymentMethod: .DEBIT_CARD,
                                         timestampMillis: previousPeriod(back, day: 1) + 3_600_000, currencyCode: currency))
            if back > 0 {
                store.upsert(TransactionItem(title: turkish ? "Alışveriş" : "Shopping", amount: variable[back], type: .EXPENSE,
                                             category: .SHOPPING, timestampMillis: previousPeriod(back, day: 12),
                                             currencyCode: currency))
            }
        }
        // Yaklaşan ödemeler: önümüzdeki günlere denk gelen aylık tekrarlar.
        let upcoming: [(tr: String, en: String, trAmount: Double, enAmount: Double, category: TransactionCategory, inDays: Int)] = [
            ("İnternet", "Internet", 649, 55, .HOUSING, 2),
            ("Film ve dizi aboneliği", "Streaming", 229, 15.49, .SUBSCRIPTIONS, 4),
            ("Telefon faturası", "Phone plan", 420, 40, .HOUSING, 6),
        ]
        for row in upcoming {
            let due = calendar.date(byAdding: .day, value: row.inDays, to: Date()) ?? Date()
            let last = calendar.date(byAdding: .month, value: -1, to: due) ?? due
            store.upsert(TransactionItem(
                title: turkish ? row.tr : row.en, amount: turkish ? row.trAmount : row.enAmount, type: .EXPENSE,
                category: row.category, timestampMillis: Int64(last.timeIntervalSince1970 * 1000), isRecurring: true,
                recurringFrequency: .MONTHLY, recurringDayOfMonth: calendar.component(.day, from: due), currencyCode: currency))
        }

        let limits: [(TransactionCategory, Double, Double)] = [
            (.DINING, 9_000, 450), (.TRANSPORT, 3_500, 160), (.SHOPPING, 5_000, 200), (.LIFESTYLE, 2_000, 120),
        ]
        for (category, tr, en) in limits { store.setCategoryLimit(category, turkish ? tr : en) }
        store.setSavingsTarget(turkish ? 60_000 : 5_000)
        store.setSavingsCurrent(turkish ? 34_000 : 2_900)
        store.addSavingsContribution(turkish ? 4_500 : 300, fromBudget: true)
        store.dismissNotice()
    }
}
#endif
