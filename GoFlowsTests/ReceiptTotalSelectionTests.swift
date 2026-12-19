import Foundation
import XCTest
@testable import GoFlows

/// Toplamın KDV satırıyla karışmaması, eğik fotoğraf düzeltmesi ve fişten okunan para birimi.
final class ReceiptTotalSelectionTests: XCTestCase {
    private let analyzer = ReceiptTextAnalyzer(locale: Locale(identifier: "tr_TR"))

    // 219 TL'lik fiş: etiketler solda, tutarlar sağda (ÖKC düzeni).
    private let rows: [(String, String?)] = [
        ("ŞOK MARKETLER", nil),
        ("TARİH: 19.12.2026 SAAT: 18:10", nil),
        ("SÜT 1 LT %01", "*120,00"),
        ("EKMEK %01", "*99,00"),
        ("TOPKDV", "*36,50"),
        ("TOPLAM", "*219,00"),
        ("KREDİ KARTI", "*219,00"),
    ]

    /// Fişi `degrees` kadar döndürülmüş gibi Vision köşeleriyle üretir.
    private func quads(rotatedBy degrees: Double) -> [OcrQuad] {
        let angle = degrees * .pi / 180
        func point(_ x: Double, _ y: Double) -> OcrQuad.Point {
            OcrQuad.Point(x: 200 + x * cos(angle) - y * sin(angle), y: 100 + x * sin(angle) + y * cos(angle))
        }
        func quad(_ text: String, _ left: Double, _ top: Double, _ right: Double) -> OcrQuad {
            OcrQuad(text: text, topLeft: point(left, top), topRight: point(right, top),
                    bottomRight: point(right, top + 20), bottomLeft: point(left, top + 20))
        }
        var result: [OcrQuad] = []
        for (index, row) in rows.enumerated() {
            let top = Double(index) * 30
            result.append(quad(row.0, 20, top, 20 + Double(row.0.count) * 11))
            if let amount = row.1 { result.append(quad(amount, 560 - Double(amount.count) * 11, top, 560)) }
        }
        return result
    }

    private func axisAlignedLines(_ quads: [OcrQuad]) -> [OcrLine] {
        quads.map { quad in
            let points = [quad.topLeft, quad.topRight, quad.bottomRight, quad.bottomLeft]
            return OcrLine(text: quad.text, left: Int(points.map(\.x).min()!), top: Int(points.map(\.y).min()!),
                           right: Int(points.map(\.x).max()!), bottom: Int(points.map(\.y).max()!))
        }
    }

    func test_egik_fiste_TOPLAM_satiri_ustteki_TOPKDV_tutarini_almaz() {
        for degrees in [-4.0, -2.5, 2.5, 4.0] {
            let quads = quads(rotatedBy: degrees)
            XCTAssertEqual(OcrDeskew.skewAngle(quads) * 180 / .pi, degrees, accuracy: 0.05)
            let result = analyzer.analyze(lines: OcrDeskew.lines(quads))
            XCTAssertEqual(result.totalAmount ?? -1, 219.0, accuracy: 0.001, "\(degrees)°")
            XCTAssertEqual(result.taxAmount, 36.5, accuracy: 0.001, "\(degrees)°")
            XCTAssertEqual(ValidationStatus.exactMatch, result.validationStatus, "\(degrees)°")
        }
    }

    func test_duz_fiste_egim_duzeltmesi_koordinatlari_degistirmez() {
        let quads = quads(rotatedBy: 0)
        XCTAssertEqual(OcrDeskew.lines(quads), axisAlignedLines(quads))
    }

    func test_egim_duzeltilmeden_TOPKDV_tutari_kayabilir_ama_toplam_yine_KDV_olmaz() {
        // Düzeltilmemiş eğik kutular: tutar bir alt satıra kayar; KDV'ye eşit tutar toplam seçilmez.
        let result = analyzer.analyze(lines: axisAlignedLines(quads(rotatedBy: 4)))
        XCTAssertNotEqual(result.totalAmount ?? -1, 36.5, accuracy: 0.001)
    }

    func test_TOPLAM_satiri_KDV_tutarini_okusa_kart_tutari_secilir() {
        let result = analyzer.analyze("""
ŞOK MARKETLER
SÜT 1 LT %01 *120,00
EKMEK %01 *99,00
TOPKDV *36,50
TOPLAM *36,50
KREDİ KARTI *219,00
""")
        XCTAssertEqual(result.totalAmount ?? -1, 219.0, accuracy: 0.001)
    }

    func test_OCR_hatali_TOP_KDY_satiri_toplami_gecmez() {
        let result = analyzer.analyze("""
SÜT 1 LT %01 *120,00
EKMEK %01 *99,00
TOP KDY *36,50
TOPLAM *219,00
""")
        XCTAssertEqual(result.totalAmount ?? -1, 219.0, accuracy: 0.001)
    }

    func test_ayri_satirdaki_toplam_tutari_ve_KDV() {
        let result = analyzer.analyze("""
SÜT 1 LT %01 *120,00
EKMEK %01 *99,00
TOPKDV
*36,50
TOPLAM
*219,00
""")
        XCTAssertEqual(result.totalAmount ?? -1, 219.0, accuracy: 0.001)
    }

    // MARK: - Para birimi

    func test_fisteki_para_birimi_okunur_ve_isaretlenir() {
        let cases: [(String, String)] = [
            ("CAFE ROMA\nCAPPUCCINO 3,50 €\nCORNETTO 1,80 €\nTOTALE € 5,30", "EUR"),
            ("CAFE\nLATTE EUR 4,20\nTOTAL EUR 4,20", "EUR"),
            ("DINER\nBURGER $12.50\nFRIES $3.25\nTOTAL $15.75", "USD"),
            ("SHOP\nITEM 10.00 USD\nTOTAL 10.00 USD", "USD"),
            ("TESCO\nMILK £1.20\nBREAD £0.95\nTOTAL £2.15", "GBP"),
            ("MARKET\nSÜT 32,50 TL\nTOPLAM 32,50 TL", "TRY"),
            ("MARKET\nSÜT ₺32,50\nTOPLAM ₺32,50", "TRY"),
        ]
        for (text, code) in cases {
            let result = analyzer.analyze(text)
            XCTAssertEqual(result.currencyCode, code, text)
            XCTAssertTrue(result.currencyDetected, text)
        }
    }

    func test_para_birimi_yazmayan_fiste_bolge_birimi_tahmindir() {
        let result = analyzer.analyze("BİM\nSÜT %01 *32,50\nTOPLAM *32,50")
        XCTAssertEqual("TRY", result.currencyCode)
        XCTAssertFalse(result.currencyDetected)
    }

    func test_odeme_yontemi_yalnizca_fiste_yaziyorsa_isaretlenir() {
        XCTAssertEqual(PaymentMethod.CASH, analyzer.analyze("SÜT *10,00\nTOPLAM *10,00\nNAKİT *10,00").paymentMethod)
        XCTAssertTrue(analyzer.analyze("SÜT *10,00\nTOPLAM *10,00\nNAKİT *10,00").paymentMethodDetected)
        XCTAssertFalse(analyzer.analyze("SÜT *10,00\nTOPLAM *10,00").paymentMethodDetected)
    }
}

/// OCR'nin harf karıştırdığı mağaza adları bilinen zincirlerle benzerlikten eşleşir.
final class ReceiptMerchantFuzzyTests: XCTestCase {
    private let analyzer = ReceiptTextAnalyzer(locale: Locale(identifier: "tr_TR"))

    func test_harfleri_karismis_BIM_basligi_BIM_olarak_taninir() {
        let result = analyzer.analyze("""
Bin Birlesik Mroazalar A.S.
ABDURRAHMANGAZİ MAH. EBUZER CAD. NO:10
SÜT 1 LT %01 *120,00
EKMEK %01 *99,00
TOPKDV *36,50
TOPLAM *219,00
""")
        XCTAssertEqual("BİM Market", result.merchantName)
        XCTAssertEqual("bim", result.chainId)
        XCTAssertEqual(result.totalAmount ?? -1, 219.0, accuracy: 0.001)
    }

    func test_bosluk_yutulmus_ve_harf_degismis_MIGROS_JET() {
        XCTAssertEqual("Migros", analyzer.analyze("MIGR0SJET\nSÜT *10,00\nTOPLAM *10,00").merchantName)
        XCTAssertEqual("Macrocenter", analyzer.analyze("MACR0CENTFR\nSÜT *10,00\nTOPLAM *10,00").merchantName)
    }

    func test_kisa_adlar_ve_benzemeyen_satirlar_zincir_sayilmaz() {
        // "BIN" (BİM'e 1 harf) ve "SOKAK" gibi kısa/benzer sözcükler zincir yapılmaz.
        XCTAssertNil(analyzer.analyze("BIN KAHVE EVI\nLATTE *80,00\nTOPLAM *80,00").chainId)
        XCTAssertNil(analyzer.analyze("BIRLIK MAGAZACILIK\nSÜT *10,00\nTOPLAM *10,00").chainId)
    }
}

/// Fiş kalemlerinden alınan ürünlerin türü ve kısa listesi (10 dil).
final class ReceiptProductsTests: XCTestCase {
    private let turkish: [String: String] = [
        "milk": "Süt", "water": "Su", "cigarettes": "Sigara", "bread": "Ekmek", "eggs": "Yumurta", "juice": "Meyve suyu",
        "butter": "Tereyağı", "cheese": "Peynir", "beer": "Bira", "fruit": "Meyve", "vegetables": "Sebze", "bag": "Poşet",
    ]

    func test_turkce_fisteki_urunler_turleriyle_listelenir() {
        let result = ReceiptTextAnalyzer(locale: Locale(identifier: "tr_TR")).analyze("""
BİM BİRLEŞİK MAĞAZALAR A.Ş.
SÜT 1 LT TAM YAĞLI %01 *32,50
ERİKLİ SU 5 LT %01 *25,00
MARLBORO TOUCH BLUE %20 *95,00
EKMEK %01 *10,00
MEYVE SUYU 1 LT %01 *40,00
ALISVERIS POSETI %20 *0,25
TOPKDV *16,30
TOPLAM *202,75
""")
        XCTAssertEqual(result.totalAmount ?? -1, 202.75, accuracy: 0.001)
        let summary = ReceiptProducts.summary(result.items) { self.turkish[$0] ?? $0 }
        XCTAssertEqual("Süt, Su, Sigara, Ekmek, Meyve suyu, Poşet", summary)
    }

    func test_her_dilde_urun_turu_taninir() {
        let cases: [(String, String)] = [
            ("WHOLE MILK 2L", "milk"), ("VOLLMILCH 1,5%", "milk"), ("LECHE ENTERA", "milk"), ("LAIT DEMI-ECREME", "milk"),
            ("LATTE INTERO 1L", "milk"), ("MLEKO 3,2%", "milk"), ("LEITE INTEGRAL", "milk"), ("牛乳 1000ML", "milk"), ("서울우유", "milk"),
            ("SPRING WATER 6PK", "water"), ("MINERALWASSER", "water"), ("AGUA MINERAL", "water"), ("EAU MINERALE", "water"),
            ("ACQUA NATURALE", "water"), ("WODA MINERALNA", "water"), ("ÁGUA SEM GÁS", "water"), ("天然水 2L", "water"),
            ("ZIGARETTEN", "cigarettes"), ("CAMEL BLUE", "cigarettes"), ("タバコ", "cigarettes"), ("담배", "cigarettes"),
            ("PAPIEROSY", "cigarettes"), ("SIGARETTE", "cigarettes"),
            ("ORANGE JUICE", "juice"), ("APFELSAFT", "juice"), ("ZUMO NARANJA", "juice"), ("PORTAKAL SUYU", "juice"),
            ("BROT", "bread"), ("BAGUETTE", "bread"), ("CHLEB", "bread"), ("パン", "bread"),
            ("EIER 10ER", "eggs"), ("HUEVOS L", "eggs"), ("UOVA FRESCHE", "eggs"),
            ("TEREYAĞI 250 GR", "butter"), ("BEYAZ PEYNİR", "cheese"), ("KÄSE GOUDA", "cheese"),
            ("BENZİN", "fuel"), ("DIESEL", "fuel"), ("KIYMA 500 GR", "meat"), ("TAVUK BAGET", "chicken"),
        ]
        for (name, kind) in cases {
            XCTAssertEqual(ReceiptProducts.kind(of: name), kind, name)
        }
        for name in ["KALEM", "USB KABLO", "DEFTER"] {
            XCTAssertNil(ReceiptProducts.kind(of: name), name)
        }
    }

    func test_tanimayan_urun_okundugu_gibi_ve_tekrarsiz_yazilir() {
        let items = [
            ReceiptItem(name: "SÜT 1 LT", amount: 30), ReceiptItem(name: "SÜT 500 ML", amount: 20),
            ReceiptItem(name: "USB KABLO", amount: 100),
        ]
        XCTAssertEqual("Süt, Usb Kablo", ReceiptProducts.summary(items) { self.turkish[$0] ?? $0 })
        let many = (1...10).map { ReceiptItem(name: "URUN \($0) A", amount: 1) }
        XCTAssertTrue(ReceiptProducts.summary(many) { $0 }.hasSuffix(" +2"))
    }

    func test_her_urun_turunun_10_dilde_cevirisi_var() throws {
        let root = URL(fileURLWithPath: #filePath).resolvingSymlinksInPath().deletingLastPathComponent().deletingLastPathComponent()
        guard FileManager.default.fileExists(atPath: root.appendingPathComponent("tools/i18n/tr.tsv").path) else {
            throw XCTSkip("Kaynak klasörü bu ortamda yok")
        }
        for language in ["tr", "en", "de", "es", "fr", "it", "ja", "ko", "pl", "pt"] {
            let tsv = try String(contentsOf: root.appendingPathComponent("tools/i18n/\(language).tsv"), encoding: .utf8)
            let keys = Set(tsv.split(separator: "\n").compactMap { $0.split(separator: "\t").first.map(String.init) })
            for kind in ReceiptProducts.allKinds {
                XCTAssertTrue(keys.contains("ios_product_\(kind)"), "\(language): \(kind)")
            }
        }
    }
}
