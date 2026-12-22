import XCTest
@testable import GoFlows

// JSON yedeğin Android biçimiyle uyumu.

final class BackupTests: XCTestCase {
    func testAndroidYedegiCozulur() {
        // Android'in ürettiği yapı: iç alanlar JSON metni olarak saklanır.
        let transactions = #"[{"id":"t1","title":"Migros","amount":250.5,"type":"EXPENSE","category":"DINING","categoryId":"exp_dining","subCategoryId":"exp_dining_groceries","currencyCode":"TRY","accountId":"default","receiptUri":null,"paymentMethod":"DEBIT_CARD","timestampMillis":1765000000000,"isAiScanned":false,"isRecurring":false,"recurringFrequency":"MONTHLY","recurringDayOfWeek":1,"recurringDayOfMonth":1,"note":"","recurringId":null},{"id":"t1","title":"Yinelenen","amount":1,"type":"EXPENSE","category":"DINING"},{"id":"t2","title":"","amount":40,"type":"EXPENSE","category":"GENERAL","categoryId":"custom_expense_abc"},{"id":"t3","title":"Transfer","amount":100,"type":"TRANSFER","category":"TRANSFER","categoryId":"transfer","accountId":"default","transferToAccountId":"acc_2","transferToAmount":2.5},{"id":"bad","amount":-5,"type":"EXPENSE"}]"#
        let root: [String: Any] = [
            "transactions_json": transactions,
            "category_limits_json": #"{"DINING":1500.0,"SALARY":10}"#,
            "savings_contributions_json": #"[{"id":"c1","amount":100.0,"timestampMillis":1}]"#,
            "savings_target": 5000.0,
            "savings_current": 100.0,
            "main_currency": "EUR",
            "accounts_json": ##"[{"id":"default","name":"","type":"BANK","currencyCode":"TRY","openingBalance":0,"colorHex":"#10B981","sortOrder":0,"isArchived":false,"createdAt":1},{"id":"acc_2","name":"Kart","type":"CREDIT_CARD","currencyCode":"EUR","openingBalance":-300,"sortOrder":1,"isArchived":false,"createdAt":2}]"##,
            "investments_json": #"{"assets":[{"id":"ast_1","kind":"GOLD","source":"ALTINKAYNAK","symbol":"tr_quarter","name":"","unit":"PIECE","currencyCode":"TRY","sortOrder":0,"createdAt":1}],"trades":[{"id":"trd_1","assetId":"ast_1","side":"BUY","quantity":2,"unitPrice":9000,"timestamp":5,"note":"","accountId":"default","cashAmount":18000}]}"#,
            "custom_categories_json": ##"[{"id":"custom_expense_abc","type":"EXPENSE","name":"Kahve","icon":"coffee","color":"#5FA8A0","custom":true,"sort":20,"subs":[{"id":"custom_sub_1","name":"Starbucks","icon":"coffee","sort":0}]}]"##,
        ]
        let raw = String(data: try! JSONSerialization.data(withJSONObject: root), encoding: .utf8)!
        let payload = BackupCodec.decode(raw)!

        XCTAssertEqual(payload.transactions?.map(\.id), ["t1", "t2", "t3"])
        XCTAssertEqual(payload.transactions?[0].subCategoryId, "exp_dining_groceries")
        XCTAssertEqual(payload.transactions?[0].paymentMethod, .DEBIT_CARD)
        XCTAssertEqual(payload.transactions?[1].categoryId, "custom_expense_abc")
        XCTAssertEqual(payload.transactions?[1].category, .GENERAL)
        XCTAssertEqual(payload.transactions?[2].transferToAmount, 2.5)
        XCTAssertEqual(payload.categoryLimits, [.DINING: 1500])
        XCTAssertEqual(payload.savingsContributions?.count, 1)
        XCTAssertEqual(payload.savingsTarget, 5000)
        XCTAssertEqual(payload.mainCurrency, .EUR)
        XCTAssertEqual(payload.accounts?.map(\.id), ["default", "acc_2"])
        XCTAssertEqual(payload.accounts?[1].colorHex, AccountType.CREDIT_CARD.colorHex)
        XCTAssertEqual(payload.assets?.first?.symbol, "tr_quarter")
        XCTAssertEqual(payload.trades?.first?.cashAmount, 18000)
        XCTAssertEqual(payload.customCategories?.first?.subs.first?.name, "Starbucks")
    }

    func testYazilanYedekGeriOkununcaAyniKalir() {
        var payload = BackupPayload()
        payload.transactions = [
            TransactionItem(id: "a", title: "Kira", amount: 19250, type: .EXPENSE, category: .HOUSING, timestampMillis: 10,
                            isRecurring: true, recurringDayOfMonth: 5, recurringId: "a", categoryId: "exp_housing", currencyCode: "TRY"),
            TransactionItem(id: "b", title: "Maaş", amount: 50000, type: .INCOME, category: .SALARY, timestampMillis: 20,
                            categoryId: "inc_salary", currencyCode: "TRY"),
        ]
        payload.categoryLimits = [.HOUSING: 20000]
        payload.savingsContributions = [SavingsContribution(id: "c", amount: 10, timestampMillis: 3)]
        payload.savingsTarget = 1000
        payload.savingsCurrent = 10
        payload.monthlyLimit = 0
        payload.mainCurrency = .TRY
        payload.accounts = [BackupAccount(id: "default", name: "", type: .BANK, currencyCode: "TRY", openingBalance: 0,
                                          colorHex: "#10B981", sortOrder: 0, isArchived: false, createdAt: 1)]
        payload.assets = []
        payload.trades = []
        payload.customCategories = []
        XCTAssertEqual(BackupCodec.decode(BackupCodec.encode(payload)), payload)
    }

    func testYedekOlmayanDosyaReddedilir() {
        XCTAssertNil(BackupCodec.decode("[1,2,3]"))
        XCTAssertNil(BackupCodec.decode(#"{"foo":1}"#))
        XCTAssertNil(BackupCodec.decode("bozuk"))
    }

    func testBozukBolumMevcutVeriyiSilmesinDiyeReddedilir() {
        XCTAssertNil(BackupCodec.decode(#"{"transactions_json":"[{bozuk"}"#))
        XCTAssertNil(BackupCodec.decode(#"{"transactions_json":"{}"}"#))
        XCTAssertNil(BackupCodec.decode(#"{"transactions_json":[]}"#))
        XCTAssertNil(BackupCodec.decode(#"{"transactions_json":"[{\"type\":\"EXPENSE\",\"amount\":-1}]"}"#))
        XCTAssertNil(BackupCodec.decode(#"{"accounts_json":"{}"}"#))
        XCTAssertNil(BackupCodec.decode(#"{"savings_target":"abc"}"#))
        XCTAssertEqual(BackupCodec.decode(#"{"transactions_json":"[]"}"#)?.transactions, [])
        // Boş bölüm "bu yedekte yok" demektir; aylık limit yoksa dokunulmaz.
        let partial = BackupCodec.decode(#"{"transactions_json":"","main_currency":"TRY"}"#)
        XCTAssertNotNil(partial)
        XCTAssertNil(partial?.transactions)
        XCTAssertNil(partial?.monthlyLimit)
    }

    func testAylikLimitSifirOlsaDaYazilir() {
        var payload = BackupPayload()
        payload.mainCurrency = .TRY
        payload.monthlyLimit = 0
        XCTAssertEqual(BackupCodec.decode(BackupCodec.encode(payload))?.monthlyLimit, 0)
        payload.monthlyLimit = 25000
        XCTAssertEqual(BackupCodec.decode(BackupCodec.encode(payload))?.monthlyLimit, 25000)
    }

    func testYariDegerlerYukariYuvarlanir() {
        XCTAssertEqual(roundMoney(0.125, 2), 0.13)
        XCTAssertEqual(roundMoney(2.5, 0), 3)
        XCTAssertEqual(roundMoney(1.005, 2), 1.01)
        XCTAssertEqual(roundMoney(-0.125, 2), -0.13)
        XCTAssertEqual(Money.round(1.005), 1.01)
        XCTAssertEqual(Money.round(1e-9), 0)
        XCTAssertEqual(Money.round(1.5e20), 1.5e20)
    }

    func testCsvAyraclariKacisliYazilir() {
        let csv = BackupCodec.csv(header: ["Tarih", "Başlık"], rows: [["01.01.2026", "Kahve; çay"], ["02.01.2026", #"A "B""#]])
        XCTAssertEqual(csv, "Tarih;Başlık\n01.01.2026;\"Kahve; çay\"\n02.01.2026;\"A \"\"B\"\"\"\n")
    }
}

final class BudgetAlertsTests: XCTestCase {
    private let period = YearMonth(year: 2026, month: 11)

    private func expense(_ amount: Double, _ category: TransactionCategory) -> TransactionItem {
        // Dönemin ortasında bir gün (Europe/Istanbul).
        var components = DateComponents()
        components.year = 2026; components.month = 12; components.day = 15; components.hour = 12
        let millis = Calendar.current.date(from: components)!.millis
        return TransactionItem(title: "x", amount: amount, type: .EXPENSE, category: category, timestampMillis: millis, categoryId: category.id)
    }

    func testEsiklerDonemdeBirKezUyarir() {
        BudgetPeriod.startDay = 1
        let limits: [TransactionCategory: Double] = [.DINING: 1000, .HOUSING: 500]
        let first = BudgetAlerts.evaluate(transactions: [expense(850, .DINING), expense(100, .HOUSING)], limits: limits,
                                          period: period, notified: ["DINING|2026-10|80"])
        XCTAssertEqual(first.alerts.map(\.mark), ["DINING|2026-11|80"])
        XCTAssertFalse(first.marks.contains("DINING|2026-10|80"))

        let second = BudgetAlerts.evaluate(transactions: [expense(1200, .DINING)], limits: limits, period: period, notified: first.marks)
        XCTAssertEqual(second.alerts.map(\.threshold), [100])

        let third = BudgetAlerts.evaluate(transactions: [expense(1300, .DINING)], limits: limits, period: period, notified: second.marks)
        XCTAssertTrue(third.alerts.isEmpty)
    }

    func testDogrudanAsimdaYalnizYuzdeYuzUyarisiGider() {
        BudgetPeriod.startDay = 1
        let result = BudgetAlerts.evaluate(transactions: [expense(600, .HOUSING)], limits: [.HOUSING: 500], period: period, notified: [])
        XCTAssertEqual(result.alerts.map(\.threshold), [100])
        XCTAssertTrue(result.marks.contains("HOUSING|2026-11|80"))
    }

    func testAylikToplamButceDeAyniEsiklerleUyarir() {
        BudgetPeriod.startDay = 1
        let items = [expense(500, .HOUSING), expense(350, .DINING)]
        let first = BudgetAlerts.evaluate(transactions: items, limits: [:], monthlyLimit: 1000, period: period, notified: [])
        XCTAssertEqual(first.alerts.map(\.mark), ["TOTAL|2026-11|80"])
        XCTAssertNil(first.alerts[0].category)
        XCTAssertEqual(first.alerts[0].spent, 850)

        let more = items + [expense(200, .DINING)]
        let second = BudgetAlerts.evaluate(transactions: more, limits: [:], monthlyLimit: 1000, period: period, notified: first.marks)
        XCTAssertEqual(second.alerts.map(\.threshold), [100])
        XCTAssertTrue(BudgetAlerts.evaluate(transactions: more, limits: [:], monthlyLimit: 1000, period: period,
                                            notified: second.marks).alerts.isEmpty)
    }
}

final class RecurringPlanStartTests: XCTestCase {
    /// Plan iki dönem önce başladıysa, bu dönemin ortasında yazılan son kayıt öngörüyü düşürmez.
    func testOngoruPlaninIlkKaydindanBaslar() {
        BudgetPeriod.startDay = 1
        func date(_ month: Int, _ day: Int) -> Int64 {
            Calendar.current.date(from: DateComponents(year: 2026, month: month, day: day, hour: 12))!.millis
        }
        func daily(_ id: String, _ millis: Int64) -> TransactionItem {
            TransactionItem(id: id, title: "Kahve", amount: 10, type: .EXPENSE, category: .DINING, timestampMillis: millis,
                            isRecurring: true, recurringFrequency: .DAILY, recurringId: "plan")
        }
        let first = daily("a", date(10, 5)), latest = daily("b", date(12, 20))
        let period = BudgetPeriod.yearMonth(of: latest.timestampMillis)
        let starts = BudgetMath.planStarts([latest, first])
        XCTAssertEqual(starts["plan"], first.timestampMillis)
        XCTAssertEqual(BudgetMath.expectedOccurrences(latest, in: period, planStartMillis: starts["plan"]), 31)
        XCTAssertEqual(BudgetMath.expectedOccurrences(latest, in: period), 12)
    }
}
