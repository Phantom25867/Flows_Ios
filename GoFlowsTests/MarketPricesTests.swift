import XCTest
@testable import GoFlows

/// Ortak market fiyatları: ürün/zincir anahtarı (spec vektörleri), raf etiketi ayrıştırıcı, tarama hakkı hesapları.
final class MarketPricesTests: XCTestCase {
    /// 2026-12-17 12:00 UTC
    private let now: Int64 = 1_797_508_800_000
    private let day = MarketPrices.dayMillis

    // MARK: Ürün anahtarı

    func test_urun_anahtari_spec_vektorleri() {
        XCTAssertEqual(MarketPrices.productKey("SÜT 1 LT"), "sut-1-l")
        XCTAssertEqual(MarketPrices.productKey("Süt 1L"), "sut-1-l")
        XCTAssertEqual(MarketPrices.productKey("YUMURTA 10LU"), "yumurta-10-li")
        XCTAssertEqual(MarketPrices.productKey("Yumurta 10'lu"), "yumurta-10-li")
        XCTAssertEqual(MarketPrices.productKey("ZEYTİNYAĞI 2L"), "zeytinyagi-2-l")
        XCTAssertEqual(MarketPrices.productKey("Çay 1000 gr"), "cay-1000-g")
        XCTAssertEqual(MarketPrices.productKey("IRMIK"), "irmik")
        XCTAssertEqual(MarketPrices.productKey("Pınar Süt 1,5 Lt"), "pinar-sut-1-5-l")
        XCTAssertNil(MarketPrices.productKey("  "))
    }

    func test_urun_anahtari_birimler_x_ve_uzunluk() {
        XCTAssertEqual(MarketPrices.productKey("Şeker 5 Kilo"), "seker-5-kg")
        XCTAssertEqual(MarketPrices.productKey("Su 6 x 1,5 litre"), "su-6-1-5-l")
        XCTAssertEqual(MarketPrices.productKey("Peçete 100 adt"), "pecete-100-adet")
        XCTAssertNil(MarketPrices.productKey("*** %%%"))
        let long = Array(repeating: "uzunurunadi", count: 10).joined(separator: " ")
        let key = MarketPrices.productKey(long)!
        XCTAssertLessThanOrEqual(key.count, 80)
        XCTAssertFalse(key.hasSuffix("-"))
        XCTAssertTrue(key.hasSuffix("uzunurunadi"))
    }

    func test_zincir_ve_indeks_anahtari() {
        XCTAssertEqual(MarketPrices.chainKey(chainId: "bim", storeName: nil), "bim")
        XCTAssertEqual(MarketPrices.chainKey(chainId: nil, storeName: "Özkan Şarküteri"), "x-ozkan-sarkuteri")
        XCTAssertNil(MarketPrices.chainKey(chainId: nil, storeName: " "))
        let long = MarketPrices.chainKey(chainId: nil, storeName: "Çok Uzun Bir Mahalle Marketi Adı Burada Devam Ediyor")!
        XCTAssertLessThanOrEqual(long.count, 40)
        XCTAssertTrue(long.hasPrefix("x-"))
        XCTAssertEqual(MarketPrices.indexKey(chain: "bim", productKey: "sut-1-l"), "bim__sut-1-l")
    }

    func test_rapor_kimligi_20_karakter_harf_rakam() {
        let id = MarketPrices.newReportId()
        XCTAssertEqual(id.count, 20)
        XCTAssertTrue(id.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) })
        XCTAssertNotEqual(id, MarketPrices.newReportId())
    }

    // MARK: Raf etiketi

    private func line(_ text: String, left: Int = 20, top: Int, height: Int, width: Int = 200) -> OcrLine {
        OcrLine(text: text, left: left, top: top, right: left + width, bottom: top + height)
    }

    func test_etiket_en_buyuk_kurusl_tutar_secilir_birim_barkod_tarih_elenir() {
        let label = ShelfLabelParser.parse([
            line("SÜTAŞ SÜT", top: 10, height: 20),
            line("1 LT", top: 34, height: 14),
            line("32,50 TL", top: 60, height: 60),
            line("1 LT: 32,50 TL", top: 130, height: 14),
            line("8690000123456", top: 150, height: 12),
            line("17.12.2026", top: 166, height: 12),
        ])
        XCTAssertEqual(label, ShelfLabel(productName: "SÜTAŞ SÜT", price: 32.5))
    }

    func test_etiket_binlik_ayracli_ve_simgeli_fiyat() {
        let label = ShelfLabelParser.parse([
            line("ZEYTİNYAĞI", top: 10, height: 20),
            line("SIZMA 1 LT", top: 32, height: 20),
            line("₺1.049,90", top: 70, height: 50),
            line("KG FİYATI 999,00", top: 130, height: 20),
        ])
        XCTAssertEqual(label?.price ?? 0, 1049.9, accuracy: 0.001)
        XCTAssertEqual(label?.productName, "ZEYTİNYAĞI SIZMA 1 LT")
    }

    func test_etiket_buyuk_tam_sayi_ve_sagdaki_kurus_birlesir() {
        let label = ShelfLabelParser.parse([
            line("YUMURTA 10LU", top: 10, height: 20),
            line("32", left: 20, top: 60, height: 80, width: 100),
            line("50", left: 125, top: 60, height: 30, width: 40),
        ])
        XCTAssertEqual(label, ShelfLabel(productName: "YUMURTA 10LU", price: 32.5))
    }

    func test_fiyat_yoksa_etiket_okunamaz() {
        XCTAssertNil(ShelfLabelParser.parse([line("YUMURTA 10LU", top: 10, height: 20), line("1 KG: 65,00", top: 40, height: 14)]))
        XCTAssertNil(ShelfLabelParser.parse([]))
    }

    // MARK: Tarama hakkı

    func test_utc_gun_ve_ay_anahtari() {
        XCTAssertEqual(ScanCredits.dayIndex(now), 20804)
        XCTAssertEqual(ScanCredits.dayIndex(0), 0)
        XCTAssertEqual(ScanCredits.monthKey(now), 202612)
        XCTAssertEqual(ScanCredits.monthKey(1_798_761_599_000), 202612)
        XCTAssertEqual(ScanCredits.monthKey(1_798_761_600_000), 202701)
    }

    func test_kalan_hak_ucretsiz_arti_kazanilmis() {
        let state = ScanCreditsState(earned: 5, spent: 2, monthKey: 202612, monthUsed: 3)
        XCTAssertEqual(ScanCredits.remaining(state, now: now, free: 10), 7 + 3)
        XCTAssertEqual(ScanCredits.freeLeft(state, now: now, free: 10), 7)
        // Geçen ayın sayacı bu ayı etkilemez.
        let old = ScanCreditsState(earned: 0, spent: 0, monthKey: 202611, monthUsed: 10)
        XCTAssertEqual(ScanCredits.remaining(old, now: now, free: 10), 10)
        XCTAssertNil(ScanCredits.remaining(state, now: now, free: nil))
        XCTAssertTrue(ScanCredits.canScan(ScanCreditsState(monthKey: 202612, monthUsed: 10), now: now, free: nil))
        XCTAssertFalse(ScanCredits.canScan(ScanCreditsState(monthKey: 202612, monthUsed: 10), now: now, free: 10))
    }

    func test_harcama_once_aylik_ucretsiz_sonra_kazanilmis() {
        // Belge yok: yeni ay, sayaç 1'den başlar.
        XCTAssertEqual(ScanCredits.afterSpend(ScanCreditsState(), now: now, free: 10),
                       ScanCreditsState(monthKey: 202612, monthUsed: 1))
        // Aynı ay: +1.
        let mid = ScanCreditsState(earned: 2, spent: 0, monthKey: 202612, monthUsed: 4)
        XCTAssertEqual(ScanCredits.afterSpend(mid, now: now, free: 10)?.monthUsed, 5)
        // Ücretsizler bitti: kazanılmış hak harcanır, ay alanları aynen kalır.
        let full = ScanCreditsState(earned: 2, spent: 0, dayIndex: 20800, dayLabels: 2, monthKey: 202612, monthUsed: 10, lastLabelKey: "bim__sut-1-l")
        var expected = full
        expected.spent = 1
        XCTAssertEqual(ScanCredits.afterSpend(full, now: now, free: 10), expected)
        // Hiç hak yok ya da sınırsız: yazılmaz.
        XCTAssertNil(ScanCredits.afterSpend(ScanCreditsState(earned: 1, spent: 1, monthKey: 202612, monthUsed: 10), now: now, free: 10))
        XCTAssertNil(ScanCredits.afterSpend(mid, now: now, free: nil))
        // Ücretsiz 0 ise yeni ayda da kazanılmış hak harcanır.
        let zeroFree = ScanCreditsState(earned: 1, spent: 0, monthKey: 202611, monthUsed: 3)
        XCTAssertEqual(ScanCredits.afterSpend(zeroFree, now: now, free: 0)?.spent, 1)
        XCTAssertEqual(ScanCredits.afterSpend(zeroFree, now: now, free: 0)?.monthKey, 202611)
    }

    func test_kazanma_gunluk_sayac() {
        let yesterday = ScanCreditsState(earned: 3, spent: 1, dayIndex: 20803, dayLabels: 10, monthKey: 202612, monthUsed: 2)
        let next = ScanCredits.afterEarn(yesterday, key: "bim__sut-1-l", now: now)
        XCTAssertEqual(next, ScanCreditsState(earned: 4, spent: 1, dayIndex: 20804, dayLabels: 1, monthKey: 202612, monthUsed: 2,
                                              lastLabelKey: "bim__sut-1-l"))
        XCTAssertEqual(ScanCredits.afterEarn(next, key: "a101__ekmek", now: now).dayLabels, 2)
        XCTAssertFalse(ScanCredits.isDailyFull(yesterday, now: now))
        XCTAssertTrue(ScanCredits.isDailyFull(ScanCreditsState(dayIndex: 20804, dayLabels: 10), now: now))
    }

    func test_durum_haritasi_tam_sayi_ve_butun_alanlar() {
        let map = ScanCreditsState(earned: 1, spent: 0, dayIndex: 20804, dayLabels: 1, monthKey: 202612, monthUsed: 1, lastLabelKey: "k").toMap()
        XCTAssertEqual(Set(map.keys), ["earned", "spent", "dayIndex", "dayLabels", "monthKey", "monthUsed", "lastLabelKey", "updatedBy"])
        XCTAssertEqual(map["earned"] as? Int, 1)
        XCTAssertEqual(map["updatedBy"] as? String, "ios")
        XCTAssertEqual(ScanCreditsState.from(map), ScanCreditsState(earned: 1, spent: 0, dayIndex: 20804, dayLabels: 1,
                                                                    monthKey: 202612, monthUsed: 1, lastLabelKey: "k"))
        XCTAssertEqual(ScanCreditsState.from(nil), ScanCreditsState())
    }

    // MARK: Etiket kararı

    private func entry(_ chain: String = "bim", price: Double, currency: String = "TRY", observedAt: Int64? = nil,
                       lastAt: Int64? = nil, storeName: String? = nil) -> MarketPrices.IndexEntry {
        MarketPrices.IndexEntry(key: "\(chain)__sut-1-l", chain: chain, productKey: "sut-1-l", productName: "SÜT 1 LT",
                                storeName: storeName, price: price, currency: currency,
                                observedAt: observedAt ?? now - day, lastAtMillis: lastAt ?? now - day, count: 1)
    }

    func test_aralik_kurali() {
        XCTAssertTrue(MarketPrices.isInBand(price: 40, currency: "TRY", existing: nil, now: now))
        XCTAssertTrue(MarketPrices.isInBand(price: 64, currency: "TRY", existing: entry(price: 32), now: now))
        XCTAssertTrue(MarketPrices.isInBand(price: 16, currency: "TRY", existing: entry(price: 32), now: now))
        XCTAssertFalse(MarketPrices.isInBand(price: 64.01, currency: "TRY", existing: entry(price: 32), now: now))
        XCTAssertFalse(MarketPrices.isInBand(price: 32, currency: "EUR", existing: entry(price: 32), now: now))
        // 30 günden eski kayıt her fiyatla güncellenir.
        XCTAssertTrue(MarketPrices.isInBand(price: 500, currency: "TRY", existing: entry(price: 32, lastAt: now - 31 * day), now: now))
    }

    func test_etiket_karari_ve_mesaj() {
        let fresh = ScanCreditsState()
        let earn = MarketPrices.labelDecision(price: 33, currency: "TRY", existing: entry(price: 32), labelClaimedAt: nil, credits: fresh, now: now)
        XCTAssertTrue(earn.earn)
        XCTAssertEqual(MarketPrices.LabelOutcome.from(earn).messageKey, "label_credit_earned")

        let dup = MarketPrices.labelDecision(price: 33, currency: "TRY", existing: nil, labelClaimedAt: now - 6 * day, credits: fresh, now: now)
        XCTAssertFalse(dup.earn)
        XCTAssertEqual(MarketPrices.LabelOutcome.from(dup), .duplicate)
        XCTAssertTrue(MarketPrices.labelDecision(price: 33, currency: "TRY", existing: nil, labelClaimedAt: now - 8 * day,
                                                 credits: fresh, now: now).earn)

        let daily = MarketPrices.labelDecision(price: 33, currency: "TRY", existing: nil, labelClaimedAt: nil,
                                               credits: ScanCreditsState(dayIndex: 20804, dayLabels: 10), now: now)
        XCTAssertEqual(MarketPrices.LabelOutcome.from(daily), .daily)

        let outlier = MarketPrices.labelDecision(price: 100, currency: "TRY", existing: entry(price: 32), labelClaimedAt: nil, credits: fresh, now: now)
        XCTAssertFalse(outlier.inBand)
        XCTAssertEqual(MarketPrices.LabelOutcome.from(outlier).messageKey, "label_credit_none_outlier")
    }

    // MARK: Gösterim ve fişten paylaşım

    func test_kartta_en_ucuz_eski_ve_aykiri_elenir() {
        let entries = [
            entry("bim", price: 34), entry("a101", price: 33),
            entry("sok", price: 5),                                       // medyanın yarısının altında
            entry("migros", price: 20, observedAt: now - 91 * day),       // 90 günden eski
        ]
        XCTAssertEqual(MarketPrices.cheapestForCard(entries, now: now)?.chain, "a101")
        XCTAssertEqual(MarketPrices.chainPrices(entries, now: now).map(\.chain), ["sok", "migros", "a101", "bim"])
        XCTAssertEqual(MarketPrices.medianPrice([1, 3, 2]), 2)
        XCTAssertEqual(MarketPrices.medianPrice([1, 2, 3, 4]), 2.5)
    }

    func test_gun_once_takvim_gunu() {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        XCTAssertEqual(MarketPrices.daysAgo(now - 3600_000, now: now, calendar: utc), 0)
        XCTAssertEqual(MarketPrices.daysAgo(now - 3 * day, now: now, calendar: utc), 3)
        XCTAssertEqual(MarketPrices.daysAgo(now + day, now: now, calendar: utc), 0)
    }

    func test_zincir_gorunen_adi() {
        XCTAssertEqual(MarketPrices.chainDisplayName("sok", storeName: nil), "ŞOK")
        XCTAssertEqual(MarketPrices.chainDisplayName("lidl", storeName: nil), "Lidl")
        XCTAssertEqual(MarketPrices.chainDisplayName("x-ozkan", storeName: "Özkan"), "Özkan")
    }

    func test_fisten_paylasilacak_urunler() {
        let items = [
            ReceiptItem(name: "SÜT", amount: 32.5, priceLabel: "SÜT 1 LT"),
            ReceiptItem(name: "SEKER KUP", amount: 170, quantity: 4, unitPrice: 42.5, priceLabel: "SEKER KUP 1000G"),
            ReceiptItem(name: "PFAND", amount: 0.25, isDeposit: true),
            ReceiptItem(name: "İNDİRİM", amount: -5),
            ReceiptItem(name: "Süt", amount: 33, priceLabel: "Süt 1L"),   // aynı ürün ikinci kez paylaşılmaz
            ReceiptItem(name: "EKMEK", amount: 10),
        ]
        XCTAssertEqual(MarketPrices.receiptShareItems(items), [
            MarketPrices.SharedItem(productKey: "sut-1-l", productName: "SÜT 1 LT", price: 32.5),
            MarketPrices.SharedItem(productKey: "seker-kup-1000-g", productName: "SEKER KUP 1000G", price: 42.5),
            MarketPrices.SharedItem(productKey: "ekmek", productName: "EKMEK", price: 10),
        ])
        let many = (1...40).map { ReceiptItem(name: "URUN \($0)", amount: Double($0)) }
        XCTAssertEqual(MarketPrices.receiptShareItems(many).count, 30)
    }
}
