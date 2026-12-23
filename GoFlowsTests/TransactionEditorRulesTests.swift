import XCTest
@testable import GoFlows

/// Düzenleyicinin tekrarlama ayarları penceresi ve kategori ekleme sihirbazı (Android `TransactionEditorSheet`).
final class TransactionEditorRulesTests: XCTestCase {
    // MARK: Tekrarlama ayarları

    func testTaslakGunleriAraligaSikistirir() {
        let draft = RecurringSettings.Draft(frequency: .WEEKLY, dayOfWeek: 9, dayOfMonth: 0,
                                            category: .DINING, paymentMethod: .CASH)
        XCTAssertEqual(draft.dayOfWeek, 7)
        XCTAssertEqual(draft.dayOfMonth, 1)
    }

    func testKategoriDegismediyseOzelKategoriVeAltKategoriKorunur() {
        let current = RecurringSettings.Selection(categoryId: "custom_expense_abc", subCategoryId: "custom_sub_1")
        // Özel kategoride düzenleyicinin yerleşik kategorisi "Diğer"dir; taslak da onunla açılır.
        let draft = RecurringSettings.Draft(frequency: .MONTHLY, dayOfWeek: 2, dayOfMonth: 15,
                                            category: .GENERAL, paymentMethod: .CREDIT_CARD)
        XCTAssertEqual(RecurringSettings.selection(after: draft, current: current, currentCategory: .GENERAL), current)
    }

    func testPenceredeKategoriDegisirseAltKategoriBosalir() {
        let current = RecurringSettings.Selection(categoryId: "exp_dining", subCategoryId: "exp_dining_market")
        let draft = RecurringSettings.Draft(frequency: .MONTHLY, dayOfWeek: 2, dayOfMonth: 15,
                                            category: .HOUSING, paymentMethod: .CREDIT_CARD)
        XCTAssertEqual(RecurringSettings.selection(after: draft, current: current, currentCategory: .DINING),
                       RecurringSettings.Selection(categoryId: TransactionCategory.HOUSING.id, subCategoryId: nil))
    }

    func testKategoriSecenekleriKullanimaGoreSonraTanimSirasina() {
        let options = RecurringSettings.categoryOptions(for: .EXPENSE, usage: [.HEALTH: 3, .HOUSING: 3, .DINING: 1])
        XCTAssertEqual(Array(options.prefix(3)), [.HOUSING, .HEALTH, .DINING])
        XCTAssertEqual(Set(options), Set(TransactionCategory.selectable(for: .EXPENSE)))
        XCTAssertFalse(options.contains(.SALARY))
    }

    // MARK: Kategori ekleme sihirbazı

    func testBosAdlaIlerlenmez() {
        var wizard = CategoryWizard()
        wizard.name = "   "
        XCTAssertFalse(wizard.canAdvance)
        wizard.next()
        XCTAssertEqual(wizard.step, .name)
        XCTAssertFalse(wizard.back(), "1/4'te geri pencereyi kapatır")
    }

    func testDortAdimdaKategoriVeAltKategori() {
        var wizard = CategoryWizard()
        wizard.name = " Evcil hayvan "
        wizard.next()
        XCTAssertEqual(wizard.step, .icon)
        wizard.pick(icon: "pets")
        XCTAssertEqual(wizard.step, .subName, "2/4'te simgeye dokunmak sonraki adıma geçer")
        XCTAssertNil(wizard.result(), "alt kategori adı girilmeden tamamlanmaz")
        wizard.subName = "Mama"
        wizard.next()
        XCTAssertEqual(wizard.step, .subIcon)
        wizard.pick(icon: "restaurant")
        XCTAssertEqual(wizard.step, .subIcon, "4/4'te simge yalnızca seçilir")
        XCTAssertEqual(wizard.result(),
                       CategoryWizard.Result(name: "Evcil hayvan", icon: "pets", subName: "Mama", subIcon: "restaurant"))
    }

    func testAtlaYalnizcaKategoriOlusturur() {
        var wizard = CategoryWizard()
        wizard.name = "Hobi"
        wizard.next()
        wizard.next()
        XCTAssertEqual(wizard.step, .subName)
        XCTAssertEqual(wizard.result(skipSubCategory: true),
                       CategoryWizard.Result(name: "Hobi", icon: CategoryWizard.defaultIcon, subName: nil, subIcon: nil))
    }

    func testGeriAdimlarAdlariKorur() {
        var wizard = CategoryWizard()
        wizard.name = "Hobi"
        wizard.next()
        wizard.next()
        wizard.subName = "Boya"
        wizard.next()
        XCTAssertTrue(wizard.back())
        XCTAssertTrue(wizard.back())
        XCTAssertEqual(wizard.step, .icon)
        XCTAssertEqual(wizard.subName, "Boya")
        XCTAssertEqual(wizard.name, "Hobi")
    }
}
