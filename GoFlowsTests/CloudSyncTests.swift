import XCTest
@testable import GoFlows

/// Bulut modelleri ve iki yönlü eşitleme mantığı (Android `CloudModelsTest` / `MirrorTest` karşılığı).
final class CloudSyncTests: XCTestCase {

    private func transfer() -> TransactionItem {
        TransactionItem(id: "t1", title: "Kumbara", amount: 100, type: .TRANSFER, category: .fallback(for: .TRANSFER),
                        timestampMillis: 1_700_000_000_000, currencyCode: "TRY", accountId: "default",
                        transferToAccountId: "acc_usd", transferToAmount: 3.1)
    }

    func testIslemBulutaGidipGelir() {
        let doc = CloudTransaction(item: transfer())
        let map = doc.toMap()
        XCTAssertEqual(map["updatedBy"] as? String, "ios")
        XCTAssertEqual(map["transferToAccountId"] as? String, "acc_usd")
        XCTAssertEqual(map["transferToAmount"] as? Double, 3.1)
        let back = CloudTransaction.from(id: "t1", map)
        XCTAssertEqual(back, doc)
        let item = back!.item(receiptUri: "file:///fis.jpg")
        XCTAssertEqual(item.type, .TRANSFER)
        XCTAssertEqual(item.transferToAccountId, "acc_usd")
        XCTAssertEqual(item.receiptUri, "file:///fis.jpg")
    }

    func testTransferOlmayanIslemdeTransferAlanlariBos() {
        var item = transfer()
        item.type = .EXPENSE
        item.category = .fallback(for: .EXPENSE)
        item.categoryId = item.category.id
        let map = CloudTransaction(item: item).toMap()
        XCTAssertTrue(map["transferToAccountId"] is NSNull)
        XCTAssertTrue(map["transferToAmount"] is NSNull)
        XCTAssertNil(CloudTransaction.from(id: "t1", map)?.transferToAccountId)
    }

    func testFirestoreSayilariOkunur() {
        let map: [String: Any] = ["type": "INCOME", "amount": NSNumber(value: 250), "categoryId": "inc_salary",
                                  "timestamp": NSNumber(value: Int64(1_700_000_000_000)), "recurringDayOfMonth": NSNumber(value: 40)]
        let doc = CloudTransaction.from(id: "x", map)
        XCTAssertEqual(doc?.amount, 250)
        XCTAssertEqual(doc?.timestamp, 1_700_000_000_000)
        XCTAssertEqual(doc?.recurringDayOfMonth, 31)
        XCTAssertNil(CloudTransaction.from(id: "y", ["type": "OTHER", "amount": 1, "categoryId": "c", "timestamp": 1]))
    }

    /// Tam sayı alanına aralık dışı ondalık yazılmış bozuk belge uygulamayı çökertmez.
    func testAralikDisiOndalikTamSayiyaDoyurulur() {
        XCTAssertEqual(CloudModels.int64(1e30), Int64.max)
        XCTAssertEqual(CloudModels.int64(-1e30), Int64.min)
        XCTAssertEqual(CloudModels.int64(12.9), 12)
        XCTAssertNil(CloudModels.int64(Double.nan))
        XCTAssertEqual(CloudModels.int(1e30), Int.max)
    }

    func testVarsayilanHesapArsivlenemez() {
        let account = CloudAccount(id: "default", name: "", type: "BANK", currencyCode: "TRY", openingBalance: -5,
                                   colorHex: "#10B981", sortOrder: 0, isArchived: true, createdAt: 1)
        XCTAssertEqual(account.toMap()["isArchived"] as? Bool, false)
        XCTAssertEqual(CloudAccount.from(id: "default", account.toMap())?.openingBalance, -5)
    }

    func testAlimSatimMiktariSifirOlamaz() {
        let map: [String: Any] = ["assetId": "a", "side": "BUY", "quantity": 0, "unitPrice": 10, "timestamp": 1]
        XCTAssertNil(CloudTrade.from(id: "t", map))
    }

    func testAyarlarEksikAlanlardaYerelDegeriKullanir() {
        let local = CloudSettings(mainCurrency: "TRY", country: "tr-TR", budgetStartDay: 15, storyHorizonDays: 7,
                                  budgetAlertsEnabled: true, paymentRemindersEnabled: false)
        let merged = CloudSettings.from(["mainCurrency": "EUR", "budgetStartDay": 40], fallback: local)
        XCTAssertEqual(merged.mainCurrency, "EUR")
        XCTAssertEqual(merged.budgetStartDay, 28)
        XCTAssertEqual(merged.country, "tr-TR")
        XCTAssertFalse(merged.paymentRemindersEnabled)
        XCTAssertFalse(merged.sharePrices)
    }

    func testFiyatPaylasimAyariYazilirVeOkunur() {
        var local = CloudSettings(mainCurrency: "TRY", country: "tr-TR", budgetStartDay: 1, storyHorizonDays: 7,
                                  budgetAlertsEnabled: true, paymentRemindersEnabled: true)
        local.sharePrices = true
        XCTAssertEqual(local.toMap()["sharePrices"] as? Bool, true)
        XCTAssertTrue(CloudSettings.from([:], fallback: local).sharePrices)
        XCTAssertFalse(CloudSettings.from(["sharePrices": false], fallback: local).sharePrices)
    }

    func testSehirAyariYazilirOkunurBosuNullOlur() {
        var local = CloudSettings(mainCurrency: "TRY", country: "tr-TR", budgetStartDay: 1, storyHorizonDays: 7,
                                  budgetAlertsEnabled: true, paymentRemindersEnabled: true)
        XCTAssertTrue(local.toMap()["city"] is NSNull)
        local.city = "  İstanbul "
        XCTAssertEqual(local.toMap()["city"] as? String, "İstanbul")
        // Alan yoksa yerel değer kalır, null ise şehir boşalır.
        XCTAssertEqual(CloudSettings.from([:], fallback: local).city, "  İstanbul ")
        XCTAssertNil(CloudSettings.from(["city": NSNull()], fallback: local).city)
        XCTAssertEqual(CloudSettings.from(["city": "Ankara"], fallback: local).city, "Ankara")
        XCTAssertEqual(CloudSettings.cleanCity(String(repeating: "a", count: 50))?.count, 40)
        XCTAssertNil(CloudSettings.cleanCity("   "))
    }

    // MARK: Eşitleme

    private struct Doc: CloudDocument {
        var id: String
        var value: Int
        func toMap() -> [String: Any] { ["value": value] }
        static func from(id: String, _ d: [String: Any]) -> Doc? { (d["value"] as? Int).map { Doc(id: id, value: $0) } }
    }

    private final class Harness {
        var local: [Doc]
        var pushed: [([Doc], [String])] = []
        var firstDone = 0
        var skip: Set<String> = []
        lazy var mirror = CollectionMirror<Doc>(
            alreadySynced: alreadySynced,
            onFirstSyncDone: { [unowned self] in self.firstDone += 1 },
            readLocal: { [unowned self] in self.local },
            applyLocal: { [unowned self] upserts, deletes in
                let skip = self.skip
                let applied = upserts.filter { !skip.contains($0.id) }
                self.local.removeAll { d in deletes.contains(d.id) || applied.contains { $0.id == d.id } }
                self.local += applied
                return Set(upserts.map(\.id)).intersection(skip)
            },
            push: { [unowned self] in self.pushed.append(($0, $1)) }
        )
        let alreadySynced: Bool
        init(local: [Doc], alreadySynced: Bool) { self.local = local; self.alreadySynced = alreadySynced }
    }

    func testIlkEsitlemeSunucuyuBekleBulutKazanirYerelYuklenir() {
        let h = Harness(local: [Doc(id: "a", value: 1), Doc(id: "b", value: 1)], alreadySynced: false)
        h.mirror.onRemote([], fromCache: true)
        XCTAssertTrue(h.pushed.isEmpty)
        h.mirror.onRemote([Doc(id: "a", value: 2), Doc(id: "c", value: 3)], fromCache: false)
        XCTAssertEqual(h.firstDone, 1)
        XCTAssertEqual(Set(h.local.map(\.id)), ["a", "b", "c"])
        XCTAssertEqual(h.local.first { $0.id == "a" }?.value, 2)
        XCTAssertEqual(h.pushed.count, 1)
        XCTAssertEqual(h.pushed[0].0.map(\.id), ["b"])
        XCTAssertTrue(h.pushed[0].1.isEmpty)
    }

    func testBulutSilmesiYereleYansirYerelDegisiklikYazilir() {
        let h = Harness(local: [Doc(id: "a", value: 1), Doc(id: "b", value: 1)], alreadySynced: true)
        h.mirror.onRemote([Doc(id: "a", value: 1), Doc(id: "b", value: 1)], fromCache: true)
        XCTAssertTrue(h.pushed.isEmpty)
        h.mirror.onRemote([Doc(id: "a", value: 1)], fromCache: false)
        XCTAssertEqual(h.local.map(\.id), ["a"])
        XCTAssertTrue(h.pushed.isEmpty)
        h.local = [Doc(id: "a", value: 5)]
        h.mirror.onLocal()
        XCTAssertEqual(h.pushed.last?.0.first?.value, 5)
        h.local = []
        h.mirror.onLocal()
        XCTAssertEqual(h.pushed.last?.1, ["a"])
    }

    func testUygulanamayanKayitSonraTekrarDenenir() {
        let h = Harness(local: [], alreadySynced: true)
        h.skip = ["t"]
        h.mirror.onRemote([Doc(id: "t", value: 1)], fromCache: false)
        XCTAssertTrue(h.local.isEmpty)
        // Atlanan kayıt bilinenlere girmez; yerelde olmadığı için buluttan silinmez.
        h.mirror.onLocal()
        XCTAssertTrue(h.pushed.isEmpty)
        h.skip = []
        h.mirror.retry()
        XCTAssertEqual(h.local.map(\.id), ["t"])
    }

    func testBelgeEsitleme() {
        var local = CloudBudget(categoryLimits: [:], savingsTarget: 0, savingsCurrent: 0)
        var pushed: [CloudBudget] = []
        let mirror = DocMirror<CloudBudget>(alreadySynced: false, readLocal: { local }, isEmpty: \.isEmpty,
                                            applyLocal: { local = $0 }, push: { _, value in pushed.append(value) }, onFirstSyncDone: {})
        mirror.onRemote(nil, fromCache: true)
        mirror.onRemote(CloudBudget(categoryLimits: ["exp_dining": 500], savingsTarget: 1000, savingsCurrent: 0), fromCache: false)
        XCTAssertEqual(local.categoryLimits["exp_dining"], 500)
        XCTAssertTrue(pushed.isEmpty)
        local.savingsCurrent = 200
        mirror.onLocal()
        XCTAssertEqual(pushed.last?.savingsCurrent, 200)
    }

    func testMonthlyLimitRoundTripsAndIsOmittedWhenUnset() {
        let withLimit = CloudBudget(categoryLimits: [:], savingsTarget: 0, savingsCurrent: 0, monthlyLimit: 25000).toMap()
        XCTAssertEqual(CloudBudget.from(withLimit).monthlyLimit, 25000)
        let without = CloudBudget(categoryLimits: [:], savingsTarget: 0, savingsCurrent: 0).toMap()
        XCTAssertNil(without["monthlyLimit"])
    }

    // MARK: Cihazlar arası eşitleme düzeltmeleri (Android `SyncFixesTest` karşılığı)

    private let base = CloudBudget(categoryLimits: ["exp_dining": 500, "exp_transport": 300],
                                   savingsTarget: 1000, savingsCurrent: 100, monthlyLimit: 5000)

    func testButceYamasiYalnizcaDegisenLimitiYazar() {
        var next = base
        next.categoryLimits["exp_dining"] = 650
        let patch = next.patch(from: base)!
        XCTAssertEqual(Set(patch.keys), ["categoryLimits.exp_dining", "updatedBy"])
        XCTAssertEqual(patch["categoryLimits.exp_dining"] as? Double, 650)
    }

    func testKaldirilanLimitVeSifirlananAylikSinirSilinir() {
        var next = base
        next.categoryLimits = ["exp_dining": 500, "exp_health": 200]
        next.monthlyLimit = 0
        let patch = next.patch(from: base)!
        XCTAssertTrue(patch["categoryLimits.exp_transport"] is CloudFieldDelete)
        XCTAssertTrue(patch["monthlyLimit"] is CloudFieldDelete)
        XCTAssertEqual(patch["categoryLimits.exp_health"] as? Double, 200)
        XCTAssertNil(patch["savingsTarget"])
        XCTAssertTrue(base.patch(from: base)!.isEmpty)
        var odd = base
        odd.categoryLimits["a.b"] = 10
        XCTAssertNil(odd.patch(from: base))
    }

    func testCevrimdisiButceDegisikligiBaskaCihazinkiniEzmez() {
        var local = base
        local.categoryLimits["exp_dining"] = 700
        var remote = base
        remote.categoryLimits["exp_transport"] = 450
        remote.savingsTarget = 2000
        let merged = CloudBudget.merged(previous: base, remote: remote, local: local)
        XCTAssertEqual(merged.categoryLimits, ["exp_dining": 700, "exp_transport": 450])
        XCTAssertEqual(merged.savingsTarget, 2000)
        XCTAssertEqual(Set(merged.patch(from: remote)!.keys), ["categoryLimits.exp_dining", "updatedBy"])
    }

    func testBelgeEsitlemeBekleyenYerelDuzenlemeyiBirlestirir() {
        var local = base
        var pushed: [(CloudBudget?, CloudBudget)] = []
        let mirror = DocMirror<CloudBudget>(alreadySynced: true, readLocal: { local }, isEmpty: \.isEmpty,
                                            applyLocal: { local = $0 }, push: { pushed.append(($0, $1)) },
                                            onFirstSyncDone: {},
                                            merge: { CloudBudget.merged(previous: $0, remote: $1, local: $2) })
        mirror.onLocal()
        local.categoryLimits["exp_dining"] = 700
        var remote = base
        remote.savingsTarget = 2000
        mirror.onRemote(remote, fromCache: false)
        XCTAssertEqual(local.categoryLimits["exp_dining"], 700)
        XCTAssertEqual(local.savingsTarget, 2000)
        XCTAssertEqual(pushed.count, 1)
        XCTAssertEqual(pushed[0].0, remote)
        mirror.onLocal()
        XCTAssertEqual(pushed.count, 1)
    }

    func testAyarYamasiVeBirlestirmesi() {
        let s = CloudSettings(mainCurrency: "TRY", country: "tr-TR", budgetStartDay: 1, storyHorizonDays: 7,
                              budgetAlertsEnabled: true, paymentRemindersEnabled: true)
        XCTAssertTrue(s.patch(from: s).isEmpty)
        var changed = s
        changed.budgetStartDay = 15
        XCTAssertEqual(Set(changed.patch(from: s).keys), ["budgetStartDay", "updatedBy"])
        var remote = s
        remote.storyHorizonDays = 14
        var local = s
        local.budgetAlertsEnabled = false
        let merged = CloudSettings.merged(previous: s, remote: remote, local: local)
        XCTAssertEqual(merged.storyHorizonDays, 14)
        XCTAssertFalse(merged.budgetAlertsEnabled)
    }

    func testYalnizcaYereldeDegisenKayitBulutunEskiHaliyleEzilmez() {
        let previous = ["a": Doc(id: "a", value: 1)]
        let remote = ["a": Doc(id: "a", value: 1)]
        let local = ["a": Doc(id: "a", value: 2)]
        let changes = MirrorDiff.remoteChanged(previous: previous, remote: remote, local: local) { $0.value == $1.value }
        XCTAssertTrue(changes.upserts.isEmpty)
    }

    func testUygulanamayanKayitIcinOncekiHaliBilinir() {
        let known = MirrorDiff.knownAfterApply(
            remote: ["t1": 2, "t3": 9], skipped: ["t1", "t3", "kopya"],
            previous: ["t1": 1], localBefore: ["t1": 1, "kopya": 5])
        XCTAssertEqual(known, ["t1": 1, "kopya": 5])
    }

    private struct A { let id: String; let symbol: String; let createdAt: Int64 }

    private func aliases(_ list: [A]) -> [String: String] {
        AssetDedup.aliases(list, id: \.id, key: { AssetDedup.Key(source: "COINGECKO", symbol: $0.symbol, currencyCode: "TRY") },
                           createdAt: \.createdAt)
    }

    func testKopyaVarliktaEnEskiAsilOlur() {
        XCTAssertEqual(aliases([A(id: "b", symbol: "btc", createdAt: 200), A(id: "a", symbol: "btc", createdAt: 100)]), ["b": "a"])
        XCTAssertEqual(aliases([A(id: "z", symbol: "btc", createdAt: 100), A(id: "m", symbol: "btc", createdAt: 100)]), ["z": "m"])
        XCTAssertTrue(aliases([A(id: "a", symbol: "btc", createdAt: 1), A(id: "b", symbol: "eth", createdAt: 2)]).isEmpty)
    }

    func testSilmeKaydiKimligiVeEskiKayitlar() {
        XCTAssertTrue(CloudModels.isDismissalId("auto_rent_20261201"))
        XCTAssertFalse(CloudModels.isDismissalId("rent_20261201"))
        XCTAssertEqual(CloudModels.staleDismissals(["auto_x_20260901", "auto_x_20261015", "auto_bozuk"], todayStamp: 20261219),
                       ["auto_x_20260901"])
    }

    func testTelefondaDuzenlenemeyenLimitlerAyrilirVeKorunur() {
        let remote = CloudBudget(categoryLimits: ["custom_kedi": 250, TransactionCategory.DINING.id: 1000], savingsTarget: 0, savingsCurrent: 0)
        let split = remote.splitLimits
        XCTAssertEqual(split.editable, [.DINING: 1000])
        XCTAssertEqual(split.foreign, ["custom_kedi": 250])
        // Yerel limit değişince web'deki özel kategori limiti silinmez.
        var limits = split.foreign
        limits[TransactionCategory.DINING.id] = 1200
        let local = CloudBudget(categoryLimits: limits, savingsTarget: 0, savingsCurrent: 0)
        let patch = local.patch(from: remote)
        XCTAssertEqual(patch.map { Set($0.keys) }, ["categoryLimits.\(TransactionCategory.DINING.id)", "updatedBy"])
    }
}
