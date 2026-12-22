import XCTest
#if canImport(UIKit)
import UIKit
#endif
@testable import GoFlows

/// Kayıt kuralları, ana para birimi çevrimi ve fiyat girişi (Android karşılıklarıyla aynı davranış).
final class TransactionRulesTests: XCTestCase {
    private let rates = ExchangeRates(base: "USD", rates: ["TRY": 40, "EUR": 0.8, "JPY": 160], updatedAtMillis: 0)

    private func item(_ id: String, amount: Double = 100, recurring: Bool = false, recurringId: String? = nil,
                      currency: String = "TRY", account: String = "default") -> TransactionItem {
        TransactionItem(id: id, title: "Kira", amount: amount, type: .EXPENSE, category: .HOUSING,
                        isRecurring: recurring, recurringId: recurringId, currencyCode: currency, accountId: account)
    }

    func testTekrariKapatmakBagliPlaniSonlandirir() {
        let old = item("a", recurring: true, recurringId: "plan")
        var edited = old
        edited.isRecurring = false
        let prepared = TransactionRules.prepare(edited, existing: [old])
        XCTAssertEqual(prepared?.stoppedRecurringId, "plan")
        XCTAssertNil(prepared?.item.recurringId)
    }

    func testYeniTekrarlayanKayitKendiKimligiyleBaslar() {
        let prepared = TransactionRules.prepare(item("a", recurring: true), existing: [])
        XCTAssertEqual(prepared?.item.recurringId, "a")
        XCTAssertNil(prepared?.stoppedRecurringId)
    }

    func testGecersizKayitYazilmaz() {
        XCTAssertNil(TransactionRules.prepare(item("a", amount: 0.001), existing: []))
        var transfer = item("t")
        transfer.type = .TRANSFER
        transfer.transferToAccountId = "default"
        XCTAssertNil(TransactionRules.prepare(transfer, existing: []))
        transfer.transferToAccountId = "euro"
        let prepared = TransactionRules.prepare(transfer, existing: [])
        XCTAssertEqual(prepared?.item.transferToAmount, 100)
        XCTAssertEqual(prepared?.item.category, .TRANSFER)
        XCTAssertEqual(prepared?.item.categoryId, "transfer")
    }

    func testAnaBirimHesaplarindakiKayitlarCevrilirDovizHesabiKalir() {
        let change = MainCurrencyChange(from: .TRY, to: .EUR, rates: rates)
        let converted = change.transaction(item("a", amount: 1000), convertedAccounts: ["default"])
        XCTAssertEqual(converted.amount, 20)
        XCTAssertEqual(converted.currencyCode, "EUR")
        let foreign = item("b", amount: 50, currency: "USD", account: "dolar")
        XCTAssertEqual(change.transaction(foreign, convertedAccounts: ["default"]), foreign)
    }

    func testTransferinIkiUcuAyriCevrilir() {
        let change = MainCurrencyChange(from: .TRY, to: .EUR, rates: rates)
        var transfer = item("t", amount: 10, currency: "USD", account: "dolar")
        transfer.type = .TRANSFER
        transfer.transferToAccountId = "default"
        transfer.transferToAmount = 400
        let converted = change.transaction(transfer, convertedAccounts: ["default"])
        XCTAssertEqual(converted.amount, 10)
        XCTAssertEqual(converted.currencyCode, "USD")
        XCTAssertEqual(converted.transferToAmount, 8)
    }

    func testLimitlerYuvarlanmadanCevrilir() throws {
        let there = MainCurrencyChange(from: .TRY, to: .JPY, rates: rates)
        let back = MainCurrencyChange(from: .JPY, to: .TRY, rates: rates)
        XCTAssertEqual(back.setting(there.setting(2500.33)), 2500.33, accuracy: 0.000001)
        // Kayıtlar yeni birimin hanesine yuvarlanır.
        XCTAssertEqual(try XCTUnwrap(there.money(2500.33)), 10001)
    }

    func testBirimFiyatBinlikAyraciniTanir() {
        let tr = Locale(identifier: "tr_TR"), us = Locale(identifier: "en_US")
        XCTAssertEqual(Money.parsePriceInput("60.000", locale: tr), 60000)
        XCTAssertEqual(Money.parsePriceInput("1,500", locale: us), 1500)
        XCTAssertEqual(Money.parsePriceInput("2.450,75", locale: tr), 2450.75)
        XCTAssertEqual(Money.parsePriceInput("0,00012345", locale: tr), 0.00012345)
        XCTAssertEqual(Money.parsePriceInput("0.00012345", locale: us), 0.00012345)
        XCTAssertEqual(Money.parsePriceInput("1,5", locale: tr), 1.5)
        XCTAssertNil(Money.parsePriceInput("abc", locale: tr))
    }

    func testTutardaParaBirimiKoduVeSembolleriAtilir() {
        let us = Locale(identifier: "en_US"), pl = Locale(identifier: "pl_PL")
        XCTAssertEqual(Money.parseInput("100 PLN", locale: pl), 100)
        XCTAssertEqual(Money.parseInput("12,50 zl", locale: pl), 12.5)
        XCTAssertEqual(Money.parseInput("$12.50", locale: us), 12.5)
        XCTAssertEqual(Money.parseInput("₹99", locale: us), 99)
        XCTAssertNil(Money.parseInput("R$", locale: us))
    }

    #if canImport(UIKit)
    func testKategoriSimgeleriSistemdeVar() {
        let missing = MaterialSymbol.allSymbols.filter { UIImage(systemName: $0) == nil }
        XCTAssertEqual(missing.sorted(), [])
    }
    #endif
}
