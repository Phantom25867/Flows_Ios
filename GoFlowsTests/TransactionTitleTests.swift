import XCTest
@testable import GoFlows

/// Başlık gösterimi (Android `TransactionTitleTest`): açıklama boşsa ya da eski bir kayıtta yerleşik kategori adının
/// herhangi bir dildeki karşılığıyla birebir aynıysa güncel dildeki kategori adı gösterilir; kullanıcının metni korunur.
final class TransactionTitleTests: XCTestCase {
    private let builtIn: Set<String> = ["Salary", "Maaş", "Food & Dining", "Beslenme"]

    func testBosBaslikKategoriAdiniGosterir() {
        XCTAssertEqual(TransactionTitle.shown("", categoryLabel: "Maaş", builtInNames: builtIn), "Maaş")
        XCTAssertEqual(TransactionTitle.shown("   ", categoryLabel: "Maaş", builtInNames: builtIn), "Maaş")
    }

    func testEskiIngilizceKategoriAdiGuncelDildeGosterilir() {
        XCTAssertEqual(TransactionTitle.shown("Food & Dining", categoryLabel: "Beslenme", builtInNames: builtIn), "Beslenme")
        XCTAssertEqual(TransactionTitle.shown("Salary", categoryLabel: "Maaş", builtInNames: builtIn), "Maaş")
    }

    func testKullanicininMetniOlduguGibiKalir() {
        XCTAssertEqual(TransactionTitle.shown(" Market alışverişi ", categoryLabel: "Beslenme", builtInNames: builtIn),
                       "Market alışverişi")
        XCTAssertEqual(TransactionTitle.shown("Salary bonusu", categoryLabel: "Maaş", builtInNames: builtIn), "Salary bonusu")
    }

    func testDuzenleyiciYerlesikAdiBosGosterir() {
        XCTAssertEqual(TransactionTitle.editable("Food & Dining", builtInNames: builtIn), "")
        XCTAssertEqual(TransactionTitle.editable("  ", builtInNames: builtIn), "")
        XCTAssertEqual(TransactionTitle.editable("Market", builtInNames: builtIn), "Market")
    }

    func testYerlesikAdlarUygulamaninDillerindenToplanir() {
        // Uygulama paketindeki çevirilerden: Türkçe ve İngilizce maaş kategorisi adı birlikte bulunur.
        let all = BuiltInCategoryNames.all
        guard !all.isEmpty else { return } // Linux'ta paket çevirisi yoktur.
        XCTAssertTrue(all.contains(TransactionCategory.SALARY.label))
        XCTAssertGreaterThanOrEqual(all.count, TransactionCategory.allCases.count)
    }

    func testBosBaslikKaydedilirkenBosKalir() {
        let item = TransactionItem(id: "a", title: "  ", amount: 100, type: .INCOME, category: .SALARY)
        let prepared = TransactionRules.prepare(item, existing: [])
        XCTAssertEqual(prepared?.item.title, "")
    }
}
