import XCTest
@testable import GoFlows

/// Türk zincir market fişlerinde mağaza adı, zincir kimliği ve toplamın doğru okunması
/// (Android `ReceiptOcrTurkishChainsTest` karşılığı; beklenen değerler aynıdır).
/// Örnekler ÖKC fişlerinin satır düzenini taklit eder ("*" önekli tutarlar, TOPKDV, NAKİT/PARA ÜSTÜ,
/// etiket ve tutarın ayrı satırlara düştüğü OCR çıktısı).
final class ReceiptTurkishChainsTests: XCTestCase {
    private let analyzer = ReceiptTextAnalyzer(locale: Locale(identifier: "tr_TR"))

    private func scan(_ text: String) -> ReceiptScanResult { analyzer.analyze(text) }

    func test_BIM_fisi_adres_satirindaki_CAD_kisaltmasi_para_birimi_sayilmaz() {
        let result = scan("""
BİM BİRLEŞİK MAĞAZALAR A.Ş.
ABDURRAHMANGAZİ MAH. EBUZER CAD. NO:10
SANCAKTEPE/İSTANBUL
TARİH: 17.12.2026 SAAT: 14:32
SÜT 1 LT %01 *32,50
EKMEK %01 *10,00
YUMURTA 10LU %01 *31,50
TOPKDV *0,74
TOPLAM *74,00
NAKİT *100,00
PARA ÜSTÜ *26,00
""")
        XCTAssertEqual("BİM Market", result.merchantName)
        XCTAssertEqual("bim", result.chainId)
        XCTAssertEqual("TRY", result.currencyCode)
        XCTAssertEqual(result.totalAmount ?? -1, 74.0, accuracy: 0.001)
        XCTAssertEqual(["SÜT 1 LT", "EKMEK", "YUMURTA 10LU"], result.items.map(\.priceLabel))
    }

    func test_SOK_fisinde_TOP_kisaltmasi_toplamdir_ve_KART_satiri_urun_sayilmaz() {
        let result = scan("""
ŞOK MARKETLER TİC. A.Ş.
FİŞ NO:12 17.12.2026
PEYNİR %10 *145,00
ZEYTİN %10 *98,50
TOP *243,50
KDV %10 *22,14
KART *243,50
""")
        XCTAssertEqual("Şok Market", result.merchantName)
        XCTAssertEqual("sok", result.chainId)
        XCTAssertEqual(result.totalAmount ?? -1, 243.5, accuracy: 0.001)
        XCTAssertEqual(ValidationStatus.exactMatch, result.validationStatus)
        // "PEYNİR"deki R güney Afrika randı sanılıp silinmemeli.
        XCTAssertEqual(["PEYNİR", "ZEYTİN"], result.items.map(\.name))
    }

    func test_Migros_fisinde_karsilama_satiri_magaza_adi_olmaz_binlik_ayrac_ve_indirim_dogru() {
        let result = scan("""
HOŞGELDİNİZ
MİGROS TİCARET A.Ş.
DANA KIYMA 1,000 KG *629,90
ZEYTİNYAĞI 2L *1.049,00
ARA TOPLAM *1.678,90
İNDİRİM -50,00
TOPKDV *161,23
TOPLAM *1.628,90
MONEY KART PUAN 16,29
KREDİ KARTI *1.628,90
""")
        XCTAssertEqual("Migros", result.merchantName)
        XCTAssertEqual("migros", result.chainId)
        XCTAssertEqual(result.totalAmount ?? -1, 1628.9, accuracy: 0.001)
        XCTAssertEqual(ValidationStatus.exactMatch, result.validationStatus)
        XCTAssertEqual(2, result.items.count)
    }

    func test_A101_adi_rakamli_olsa_da_bulunur_POS_slibi_urun_sayilmaz() {
        let result = scan("""
A101
ELMA *56,90
TOPLAM *56,90
KREDI KARTI *56,90
------ POS ------
SATIS TUTARI 56,90 TL
ONAY KODU 123456
""")
        XCTAssertEqual("A101", result.merchantName)
        XCTAssertEqual("a101", result.chainId)
        XCTAssertEqual(result.totalAmount ?? -1, 56.9, accuracy: 0.001)
        XCTAssertEqual(["ELMA"], result.items.map(\.name))
    }

    func test_etiket_ve_tutar_ayri_satirlarda_olunca_toplam_bulunur() {
        let result = scan("""
A101 YENİ MAĞAZACILIK A.Ş.
DETERJAN 4KG
*189,90
TOPKDV
*31,65
TOPLAM
*189,90
KREDİ KARTI
*189,90
""")
        XCTAssertEqual("a101", result.chainId)
        XCTAssertEqual(result.totalAmount ?? -1, 189.9, accuracy: 0.001)
    }

    func test_CarrefourSA_genel_toplam_ve_web_adresinden_zincir() {
        let result = scan("""
CARREFOURSA
ÇAY 1000 GR *215,00
ŞEKER 5 KG *199,95
TOPLAM KDV *41,49
GENEL TOPLAM *414,95
BANKA KARTI 414,95
""")
        XCTAssertEqual("CarrefourSA", result.merchantName)
        XCTAssertEqual("carrefoursa", result.chainId)
        XCTAssertEqual(result.totalAmount ?? -1, 414.95, accuracy: 0.001)

        let footer = scan("HOŞGELDİNİZ\nEKMEK *10,00\nTOPLAM *10,00\nwww.a101.com.tr")
        XCTAssertEqual("a101", footer.chainId)
    }

    func test_bilinmeyen_dukkan_adi_Turkce_harflerle_temizlenir_zincir_yok() {
        let result = scan("""
ÖZKAN ŞARKÜTERİ GIDA LTD. ŞTİ.
KADIKÖY/İSTANBUL
SUCUK 500 GR *310,00
TOPLAM *310,00
NAKİT *310,00
""")
        XCTAssertEqual("Özkan Şarküteri Gıda", result.merchantName)
        XCTAssertNil(result.chainId)
        XCTAssertEqual(result.totalAmount ?? -1, 310.0, accuracy: 0.001)
        XCTAssertEqual(1, result.items.count)
        XCTAssertEqual("SUCUK 500 GR", result.items.first?.priceLabel)
    }

    func test_genel_toplam_alt_satirda_nakit_ve_para_ustu_toplam_sayilmaz() {
        let result = scan("""
HAKMAR
GENEL TOPLAM
*1.234,50
NAKİT
*1.300,00
PARA ÜSTÜ
*65,50
""")
        XCTAssertEqual("hakmar", result.chainId)
        XCTAssertEqual(result.totalAmount ?? -1, 1234.5, accuracy: 0.001)
    }

    func test_fiyat_listesi_adi_miktar_ve_boyu_korur() {
        XCTAssertEqual("YUMURTA 10LU", priceListName("YUMURTA 10LU %01 *31,50"))
        XCTAssertEqual("DOMATES", priceListName("DOMATES 1,250 KG X 39,90 *49,88"))
        XCTAssertEqual("SU 5 LT", priceListName("SU 5 LT 45,00 TL"))
        XCTAssertEqual("ZEYTİNYAĞI 2L", priceListName("ZEYTİNYAĞI 2L *1.049,00"))
    }

    func test_fis_metninden_zincir_kimligi_bulunur() {
        XCTAssertEqual("migros", detectMarketChainId("HOŞGELDİNİZ\nMİGROS TİCARET A.Ş."))
        XCTAssertNil(detectMarketChainId("ÖZKAN ŞARKÜTERİ"))
    }
}
