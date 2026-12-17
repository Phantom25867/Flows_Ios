import XCTest
@testable import GoFlows

/// Aile bütçesinin saf modelleri (Android `FamilyModelsTest` karşılığı).
final class FamilyModelsTests: XCTestCase {

    private let household = FamilyModels.Household(
        id: "h1",
        name: "Evimiz",
        ownerUid: "anne",
        memberUids: ["anne", "baba", "cocuk"],
        memberNames: ["anne": "Ayşe", "baba": "Mehmet", "cocuk": ""],
        mainCurrency: "TRY",
        joinCode: nil,
        createdAt: 1_000
    )

    private var calendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Europe/Istanbul")!
        return cal
    }

    /// Ay 0 tabanlı (11 = Aralık), uygulamadaki `YearMonth` ile aynı.
    private func millis(_ year: Int, _ month: Int, _ day: Int) -> Int64 {
        calendar.date(from: DateComponents(year: year, month: month + 1, day: day, hour: 12))!.millis
    }

    private func calendarMonth(_ ms: Int64) -> YearMonth {
        let comps = calendar.dateComponents([.year, .month], from: Date(millis: ms))
        return YearMonth(year: comps.year!, month: comps.month! - 1)
    }

    private let december = YearMonth(year: 2026, month: 11)

    private func tx(_ id: String, _ amount: Double, by: String, type: TransactionType = .EXPENSE,
                    category: String = "exp_dining", currency: String = "TRY",
                    timestamp: Int64? = nil) -> FamilyModels.FamilyTransaction {
        let item = TransactionItem(
            id: id, title: "Kayıt \(id)", amount: amount, type: type,
            category: TransactionCategory.fromId(category) ?? .fallback(for: type),
            paymentMethod: .CASH, timestampMillis: timestamp ?? millis(2026, 11, 10),
            categoryId: category, currencyCode: currency, accountId: "family"
        )
        return FamilyModels.FamilyTransaction(item: item, createdBy: by)
    }

    // MARK: Davet kodu

    func testDavetKoduKuralAlfabesiVeUzunlugu() {
        for _ in 0..<500 {
            let code = FamilyModels.generateInviteCode()
            XCTAssertEqual(code.count, 6)
            XCTAssertTrue(FamilyModels.isValidInviteCode(code), code)
            XCTAssertFalse(code.contains { "01OIL".contains($0) }, code)
        }
    }

    func testDavetAlfabesiGuvenlikKuraliylaAyni() {
        let candidates = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
        let allowed = candidates.filter {
            String($0).range(of: "^[A-HJKMNP-Z2-9]$", options: .regularExpression) != nil
        }
        XCTAssertEqual(String(allowed), String(FamilyModels.inviteAlphabet))
    }

    func testYazilanKodSadelesirVeDogrulanir() {
        XCTAssertEqual(FamilyModels.normalizeInviteCode(" abc-234 "), "ABC234")
        XCTAssertTrue(FamilyModels.isValidInviteCode(FamilyModels.normalizeInviteCode("abc 234")))
        XCTAssertFalse(FamilyModels.isValidInviteCode("ABC10O"))
        XCTAssertFalse(FamilyModels.isValidInviteCode("ABC23"))
    }

    func testDavetYediGunIcindeBitiyorVeIkiYonluDonusuyor() {
        let now: Int64 = 1_700_000_000_000
        let invite = FamilyModels.newInvite(code: "ABC234", householdId: "h1", createdBy: "anne", now: now)
        XCTAssertLessThanOrEqual(invite.expiresAt - now, 7 * 24 * 60 * 60 * 1000)
        XCTAssertTrue(invite.isValid(now: now))
        XCTAssertFalse(invite.isValid(now: invite.expiresAt))
        let map = FamilyModels.inviteToMap(invite)
        XCTAssertEqual(Set(map.keys), ["code", "householdId", "createdBy", "createdAt", "expiresAt"])
        XCTAssertEqual(FamilyModels.invite(code: "ABC234", map), invite)
        XCTAssertNil(FamilyModels.invite(code: "ABC234", ["householdId": "h1"]))
    }

    // MARK: Aile belgesi

    func testYeniAiledeKuranTekUyeVeYonetici() {
        let map = FamilyModels.newHouseholdMap(id: "h1", name: "  Evimiz  ", ownerUid: "anne", ownerName: "Ayşe",
                                               mainCurrency: "eur", createdAt: 5)
        XCTAssertEqual(map["name"] as? String, "Evimiz")
        XCTAssertEqual(map["memberUids"] as? [String], ["anne"])
        XCTAssertEqual(map["memberNames"] as? [String: String], ["anne": "Ayşe"])
        XCTAssertEqual(map["mainCurrency"] as? String, "EUR")
        XCTAssertEqual(map["updatedBy"] as? String, "ios")
        XCTAssertNil(map["joinCode"])
        let parsed = FamilyModels.household(id: "h1", map)
        XCTAssertNotNil(parsed)
        XCTAssertTrue(parsed!.isOwner("anne"))
        XCTAssertEqual(parsed!.mainCurrency, "EUR")
        XCTAssertEqual(parsed!.createdAt, 5)
    }

    func testBozukAileBelgeleriAtlanir() {
        XCTAssertNil(FamilyModels.household(id: "h1", ["name": "Ev", "ownerUid": "a"]))
        XCTAssertNil(FamilyModels.household(id: "h1", ["ownerUid": "a", "memberUids": ["a"]]))
    }

    func testYoneticiHalefiEnEskiUyeVeEskiUyeAdiGizlenir() {
        XCTAssertEqual(household.successor(for: "anne"), "baba")
        XCTAssertEqual(household.successor(for: "baba"), "anne")
        var single = household
        single.memberUids = ["anne"]
        XCTAssertNil(single.successor(for: "anne"))
        XCTAssertEqual(household.nameOf("anne"), "Ayşe")
        XCTAssertNil(household.nameOf("cocuk"))
        XCTAssertNil(household.nameOf("eski"))
        XCTAssertFalse(household.isFull)
        var full = household
        full.memberUids = (1...6).map { "u\($0)" }
        XCTAssertTrue(full.isFull)
    }

    func testDonemBaslangicGunuOkunurVeYoksaKisiselGunKullanilir() {
        var map = FamilyModels.newHouseholdMap(id: "h1", name: "Ev", ownerUid: "anne", ownerName: "Ayşe",
                                               mainCurrency: "TRY", createdAt: 5, periodStartDay: 31)
        XCTAssertEqual(map["periodStartDay"] as? Int, 28)
        XCTAssertEqual(FamilyModels.household(id: "h1", map)?.periodStartDay, 28)
        map["periodStartDay"] = NSNumber(value: 15)
        XCTAssertEqual(FamilyModels.household(id: "h1", map)?.effectivePeriodStartDay(personal: 1), 15)
        let invalid: [Any] = [0, 29, "15", NSNull()]
        for bad in invalid {
            map["periodStartDay"] = bad
            XCTAssertNil(FamilyModels.household(id: "h1", map)?.periodStartDay, "\(bad)")
        }
        map.removeValue(forKey: "periodStartDay")
        let old = FamilyModels.household(id: "h1", map)
        XCTAssertNil(old?.periodStartDay)
        XCTAssertEqual(old?.effectivePeriodStartDay(personal: 10), 10)
        XCTAssertNil(FamilyModels.newHouseholdMap(id: "h1", name: "Ev", ownerUid: "anne", ownerName: "Ayşe",
                                                  mainCurrency: "TRY", createdAt: 5)["periodStartDay"])
        XCTAssertEqual(FamilyModels.periodStartDayUpdate(0)["periodStartDay"] as? Int, 1)
    }

    func testKaydiYalnizcaEkleyenYaDaYoneticiDuzenler() {
        let byBaba = tx("t1", 10, by: "baba")
        XCTAssertTrue(household.canEdit(byBaba, by: "baba"))
        XCTAssertTrue(household.canEdit(byBaba, by: "anne")) // yönetici
        XCTAssertFalse(household.canEdit(byBaba, by: "cocuk"))
        XCTAssertFalse(household.canEdit(tx("t2", 10, by: "eski"), by: "baba"))
    }

    // MARK: İşlemler

    func testAileIslemiEkleyeniVeAileHesabiniTasir() {
        let map = FamilyModels.transactionToMap(tx("t1", 100, by: "baba"))
        XCTAssertEqual(map["createdBy"] as? String, "baba")
        XCTAssertEqual(map["accountId"] as? String, "family")
        XCTAssertEqual(map["updatedBy"] as? String, "ios")
        XCTAssertTrue(map["transferToAccountId"] is NSNull)
        XCTAssertTrue(map["subCategoryId"] is NSNull)
        let back = FamilyModels.transaction(id: "t1", map)
        XCTAssertEqual(back?.createdBy, "baba")
        XCTAssertEqual(back?.item.amount, 100)
        XCTAssertEqual(back?.item.accountId, "family")
    }

    func testTransferVeOzelKategorilerAileKurallarinaGetirilir() {
        let custom = tx("t2", 50, by: "anne", category: "my_custom")
        XCTAssertEqual(FamilyModels.transactionToMap(custom)["categoryId"] as? String, "exp_general")
        let income = tx("t3", 50, by: "anne", type: .INCOME, category: "exp_dining")
        XCTAssertEqual(FamilyModels.transactionToMap(income)["categoryId"] as? String, "inc_other")
        var transfer = tx("t4", 50, by: "anne", type: .TRANSFER, category: "transfer")
        transfer.item.transferToAccountId = "acc_usd"
        transfer.item.transferToAmount = 2
        let map = FamilyModels.transactionToMap(transfer)
        XCTAssertEqual(map["type"] as? String, "EXPENSE")
        XCTAssertEqual(map["categoryId"] as? String, "exp_general")
        XCTAssertTrue(map["transferToAmount"] is NSNull)
    }

    func testAileyeDeEkleKopyasiYeniKimlikVeAileKurallariyla() {
        var personal = TransactionItem(
            id: "kisisel", title: "Market", amount: 250, type: .EXPENSE, category: .DINING,
            paymentMethod: .DEBIT_CARD, timestampMillis: 1_234, isAiScanned: true, isRecurring: true,
            recurringFrequency: .WEEKLY, recurringDayOfWeek: 3, recurringDayOfMonth: 9, note: "not",
            recurringId: "plan", categoryId: "exp_dining", subCategoryId: "exp_dining_groceries",
            currencyCode: "EUR", accountId: "acc_bank", receiptUri: "file://fis.jpg"
        )
        let copy = FamilyModels.familyCopy(of: personal, id: "yeni")!
        XCTAssertEqual(copy.id, "yeni")
        XCTAssertEqual(copy.title, "Market")
        XCTAssertEqual(copy.amount, 250)
        XCTAssertEqual(copy.currencyCode, "EUR")
        XCTAssertEqual(copy.type, .EXPENSE)
        XCTAssertEqual(copy.timestampMillis, 1_234)
        XCTAssertEqual(copy.note, "not")
        XCTAssertEqual(copy.paymentMethod, .DEBIT_CARD)
        XCTAssertEqual(copy.accountId, "family")
        XCTAssertEqual(copy.categoryId, "exp_dining")
        XCTAssertEqual(copy.subCategoryId, "exp_dining_groceries")
        XCTAssertFalse(copy.isRecurring)
        XCTAssertNil(copy.recurringId)
        XCTAssertFalse(copy.isAiScanned)
        XCTAssertNil(copy.receiptUri)
        XCTAssertNil(copy.transferToAccountId)
        XCTAssertNotEqual(FamilyModels.familyCopy(of: personal)?.id, personal.id)

        let map = FamilyModels.transactionToMap(.init(item: copy, createdBy: "baba"))
        XCTAssertEqual(map["subCategoryId"] as? String, "exp_dining_groceries")
        XCTAssertEqual(map["isRecurring"] as? Bool, false)
        XCTAssertTrue(map["recurringPeriod"] is NSNull)
        XCTAssertTrue(map["recurringId"] is NSNull)

        // Özel alt kategori ya da başka kategorinin alt kategorisi taşınmaz.
        personal.subCategoryId = "custom_sub_abc"
        XCTAssertNil(FamilyModels.familyCopy(of: personal)?.subCategoryId)
        personal.subCategoryId = "exp_housing_dues"
        XCTAssertNil(FamilyModels.familyCopy(of: personal)?.subCategoryId)

        // Özel kategori: giderde "exp_general", gelirde "inc_other", alt kategori boş.
        personal.categoryId = "custom_expense_x"
        personal.subCategoryId = "custom_sub_abc"
        XCTAssertEqual(FamilyModels.familyCopy(of: personal)?.categoryId, "exp_general")
        XCTAssertNil(FamilyModels.familyCopy(of: personal)?.subCategoryId)
        personal.type = .INCOME
        personal.categoryId = "custom_income_y"
        XCTAssertEqual(FamilyModels.familyCopy(of: personal)?.categoryId, "inc_other")

        personal.type = .TRANSFER
        XCTAssertNil(FamilyModels.familyCopy(of: personal))
    }

    func testTransferBelgeleriOkunurkenAtlanir() {
        var map = FamilyModels.transactionToMap(tx("t5", 10, by: "anne"))
        map["type"] = "TRANSFER"
        XCTAssertNil(FamilyModels.transaction(id: "t5", map))
    }

    func testYerlesikKategoriListeleriUygulamaylaAyni() {
        XCTAssertEqual(TransactionCategory.selectable(for: .EXPENSE).map(\.id), FamilyModels.expenseCategoryIds)
        XCTAssertEqual(TransactionCategory.selectable(for: .INCOME).map(\.id), FamilyModels.incomeCategoryIds)
    }

    // MARK: Limitler

    func testAileLimitleriYalnizcaGiderVeSifirBirikim() {
        let map = FamilyModels.budgetToMap(["exp_dining": 3000, "inc_salary": 5, "x": 1, "exp_health": 0])
        XCTAssertEqual(map["categoryLimits"] as? [String: Double], ["exp_dining": 3000])
        XCTAssertEqual(map["savingsTarget"] as? Double, 0)
        XCTAssertEqual(map["savingsCurrent"] as? Double, 0)
        XCTAssertEqual(FamilyModels.limits(from: map), ["exp_dining": 3000])
        XCTAssertTrue(FamilyModels.limits(from: nil).isEmpty)
    }

    // MARK: Özet

    func testOzetDonemToplamlariniUyeVeKategoriyeGoreAileBirimindeVerir() {
        let rates = ExchangeRates(base: "USD", rates: ["TRY": 40, "EUR": 0.5], updatedAtMillis: 0)
        let transactions = [
            tx("a", 400, by: "anne"),
            tx("b", 10, by: "baba", category: "exp_transport", currency: "USD"),
            tx("c", 1000, by: "anne", type: .INCOME, category: "inc_salary"),
            tx("d", 99, by: "anne", timestamp: millis(2026, 10, 10)),
            tx("e", 50, by: "eski", category: "exp_transport"),
            tx("f", 5, by: "baba", currency: "XXX")
        ]
        let s = FamilyModels.summarize(transactions: transactions, household: household,
                                       limits: ["exp_dining": 500, "exp_health": 200], rates: rates,
                                       period: december, periodOf: calendarMonth)
        XCTAssertEqual(s.currency, "TRY")
        XCTAssertEqual(s.expense, 400 + 400 + 50, accuracy: 1e-9)
        XCTAssertEqual(s.income, 1000, accuracy: 1e-9)
        XCTAssertEqual(s.unconvertedCount, 1)

        XCTAssertEqual(s.members.map(\.uid), ["anne", "baba", "cocuk", "eski"])
        XCTAssertEqual(s.members[0].expense, 400, accuracy: 1e-9)
        XCTAssertEqual(s.members[0].income, 1000, accuracy: 1e-9)
        XCTAssertEqual(s.members[1].expense, 400, accuracy: 1e-9)
        XCTAssertEqual(s.members[2].expense, 0, accuracy: 1e-9)
        XCTAssertFalse(s.members[3].isCurrentMember)
        XCTAssertNil(s.members[3].name)

        let byId = Dictionary(uniqueKeysWithValues: s.categories.map { ($0.categoryId, $0) })
        XCTAssertEqual(byId["exp_transport"]!.spent, 450, accuracy: 1e-9)
        XCTAssertNil(byId["exp_transport"]!.limit)
        XCTAssertEqual(byId["exp_dining"]!.spent, 400, accuracy: 1e-9)
        XCTAssertEqual(byId["exp_dining"]!.ratio!, 0.8, accuracy: 1e-9)
        XCTAssertEqual(byId["exp_health"]!.spent, 0, accuracy: 1e-9)
        XCTAssertEqual(s.categories.first?.categoryId, "exp_transport")
        XCTAssertEqual(s.categories.last?.categoryId, "exp_health")
        XCTAssertEqual(s.totalLimit, 700, accuracy: 1e-9)
    }

    func testKursuzOzetteYabanciKayitlarCevrilemedenSayilir() {
        let s = FamilyModels.summarize(transactions: [tx("a", 10, by: "anne", currency: "EUR"), tx("b", 20, by: "anne")],
                                       household: household, limits: [:], rates: nil,
                                       period: december, periodOf: calendarMonth)
        XCTAssertEqual(s.expense, 20, accuracy: 1e-9)
        XCTAssertEqual(s.unconvertedCount, 1)
        XCTAssertTrue(s.categories.allSatisfy { $0.limit == nil })
    }
}
