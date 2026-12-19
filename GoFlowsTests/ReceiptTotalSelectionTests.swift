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
