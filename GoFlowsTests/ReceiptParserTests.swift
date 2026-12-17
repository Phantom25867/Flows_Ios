import XCTest
@testable import GoFlows

/// Android ReceiptOcrTest / ReceiptOcrParseTest / ReceiptOcrMultilingualTest karşılığı.
final class ReceiptParserTests: XCTestCase {
    private let analyzer = ReceiptTextAnalyzer(locale: Locale(identifier: "en_US"))



    

    func test_turkish_receipt_reaches_exact_match_despite_kdv_trap() {
        let receipt = """
MİGROS MARKET
Armut 20,00 TL
Elma 55,00 TL
Süt 60,00 TL
TOPLAM KDV 6,34
GENEL TOPLAM *135,00
"""

        let result = analyzer.analyze(receipt)

        XCTAssertEqual("TRY", result.currencyCode)
        XCTAssertEqual(result.totalAmount ?? 0, 135.0, accuracy: 0.001)
        XCTAssertEqual(result.calculatedItemsSum, 135.0, accuracy: 0.001)
        XCTAssertEqual(result.taxAmount, 6.34, accuracy: 0.001)
        XCTAssertEqual(ValidationStatus.exactMatch, result.validationStatus)
        XCTAssertEqual(3, result.items.count)
        XCTAssertTrue(result.items.contains { $0.name.localizedCaseInsensitiveContains("Armut") })
        XCTAssertEqual("Migros", result.merchantName)
    }

    func test_german_receipt_applies_deposit_and_trailing_minus_discount() {
        let receipt = """
ALDI SÜD
Milch 1.250,50 €
PFAND 0,25
RABATT 5,00-
ZU ZAHLEN 1.245,75 €
"""

        let result = analyzer.analyze(receipt)

        XCTAssertEqual("EUR", result.currencyCode)
        XCTAssertEqual(result.totalAmount ?? 0, 1_245.75, accuracy: 0.001)
        XCTAssertEqual(result.discountAmount, 5.00, accuracy: 0.001)
        XCTAssertEqual(ValidationStatus.exactMatch, result.validationStatus)
        XCTAssertTrue(result.items.contains { $0.isDeposit && $0.name.localizedCaseInsensitiveContains("PFAND") })
    }

    func test_french_receipt_supports_space_grouping_and_total_ttc() {
        let receipt = """
CARREFOUR EXPRESS
Lait 1 250,50 EUR
TOTAL TTC 1 250,50 EUR
"""

        let result = analyzer.analyze(receipt)

        XCTAssertEqual("EUR", result.currencyCode)
        XCTAssertEqual(result.totalAmount ?? 0, 1_250.50, accuracy: 0.001)
        XCTAssertEqual(ValidationStatus.exactMatch, result.validationStatus)
        XCTAssertEqual("Carrefour", result.merchantName)
    }

    func test_african_currencies_use_their_own_fraction_digits() {
        let xof = analyzer.analyze(
            """
MARCHE CENTRAL
Riz 15 000 FCFA
TOTAL 15 000 FCFA
"""
        )
        XCTAssertEqual("XOF", xof.currencyCode)
        XCTAssertEqual(xof.totalAmount ?? 0, 15_000.0, accuracy: 0.001)
        XCTAssertEqual(0, CurrencyDetector.fractionDigits("XOF"))

        let ngn = analyzer.analyze(
            """
SHOPRITE
Garri ₦4,500.00
TOTAL ₦4,500.00
"""
        )
        XCTAssertEqual("NGN", ngn.currencyCode)
        XCTAssertEqual(ngn.totalAmount ?? 0, 4_500.0, accuracy: 0.001)

        let kes = analyzer.analyze(
            """
NAKUMATT
Ugali KES 1,200
TOTAL KES 1,200
"""
        )
        XCTAssertEqual("KES", kes.currencyCode)
        XCTAssertEqual(kes.totalAmount ?? 0, 1_200.0, accuracy: 0.001)

        let zar = analyzer.analyze(
            """
WOOLWORTHS
Milk R 349.90
TOTAL R 349.90
"""
        )
        XCTAssertEqual("ZAR", zar.currencyCode)
        XCTAssertEqual(zar.totalAmount ?? 0, 349.90, accuracy: 0.001)

        let tnd = analyzer.analyze(
            """
CARREFOUR TUNISIE
Huile 4,500 TND
TOTAL 4,500 TND
"""
        )
        XCTAssertEqual("TND", tnd.currencyCode)
        XCTAssertEqual(tnd.totalAmount ?? 0, 4.500, accuracy: 0.001)
        XCTAssertEqual(3, CurrencyDetector.fractionDigits("TND"))
    }

    func test_us_receipt_validates_subtotal_plus_tax_equals_total() {
        let receipt = """
WALMART SUPERCENTER
Milk $3.99
Bread $2.49
SUBTOTAL $6.48
TAX $0.52
TOTAL $7.00
"""

        let result = analyzer.analyze(receipt)

        XCTAssertEqual("USD", result.currencyCode)
        XCTAssertEqual(result.calculatedItemsSum, 6.48, accuracy: 0.001)
        XCTAssertEqual(result.taxAmount, 0.52, accuracy: 0.001)
        XCTAssertEqual(result.totalAmount ?? 0, 7.00, accuracy: 0.001)
        XCTAssertEqual(ValidationStatus.exactMatch, result.validationStatus)
        XCTAssertEqual("Walmart", result.merchantName)
    }

    func test_multiline_product_name_merges_with_quantity_row() {
        let receipt = """
MİGROS MARKET
DANA KIYMA
0,500 KG x 480,00  240,00
GENEL TOPLAM 240,00
"""

        let result = analyzer.analyze(receipt)

        XCTAssertEqual(1, result.items.count)
        let item = result.items[0]
        XCTAssertEqual("DANA KIYMA", item.name)
        XCTAssertEqual(item.amount, 240.00, accuracy: 0.001)
        XCTAssertEqual(item.quantity ?? 0, 0.500, accuracy: 0.001)
        XCTAssertEqual(item.unitPrice ?? 0, 480.00, accuracy: 0.001)
        XCTAssertEqual(ValidationStatus.exactMatch, result.validationStatus)
        XCTAssertEqual(result.totalAmount ?? 0, 240.00, accuracy: 0.001)
    }

    func test_subset_sum_ignores_an_extra_price_like_line() {
        let receipt = """
MİGROS MARKET
Ekmek 10,00 TL
Süt 20,00 TL
Kalem 999,00 TL
TOPLAM 30,00 TL
"""

        let result = analyzer.analyze(receipt)

        XCTAssertEqual(result.totalAmount ?? 0, 30.00, accuracy: 0.001)
        XCTAssertEqual(ValidationStatus.totalFoundPartialItems, result.validationStatus)
    }

    func test_ocr_character_confusion_is_repaired_before_final_validation() {
        let receipt = """
MİGROS MARKET
Ekmek 1O,00 TL
Süt 20,00 TL
TOPLAM 30,00 TL
"""

        let result = analyzer.analyze(receipt)

        XCTAssertEqual(result.totalAmount ?? 0, 30.00, accuracy: 0.001)
        XCTAssertEqual(result.calculatedItemsSum, 30.00, accuracy: 0.001)
        XCTAssertEqual(ValidationStatus.exactMatch, result.validationStatus)
    }

    func test_currency_fallback_follows_the_active_locale() {
        let result = ReceiptTextAnalyzer(locale: Locale(identifier: "tr_TR")).analyze("MİGROS MARKET\nTOPLAM 120,00")

        XCTAssertEqual("TRY", result.currencyCode)
        XCTAssertNotNil(result.totalAmount)
        XCTAssertEqual(result.totalAmount ?? 0, 120.00, accuracy: 0.001)
    }



    func test_genel_toplam_ara_toplam_ve_kdv_satirlarini_ezer() {
        let receipt = """
MİGROS MARKET
ARA TOPLAM 400,00
KDV %20 80,00
GENEL TOPLAM 480,00
"""

        let result = parseReceiptText(receipt)

        XCTAssertEqual(result.amount ?? -1, 480.0, accuracy: 0.001)
    }

    func test_turkce_binlik_ayraci_dogru_cozulur() {
        let result = parseReceiptText("MİGROS MARKET\nTOPLAM 1.234,56 TL")

        XCTAssertEqual(result.amount ?? -1, 1234.56, accuracy: 0.001)
    }

    func test_nokta_ile_yazilmis_ondalik_korunur() {
        let result = parseReceiptText("MİGROS MARKET\nTOPLAM 1234.56")

        XCTAssertEqual(result.amount ?? -1, 1234.56, accuracy: 0.001)
    }

    func test_tutar_bulunamazsa_null_doner() {
        let result = parseReceiptText("MİGROS MARKET\nATATÜRK CD. NO 12")

        XCTAssertNil(result.amount)
    }

    func test_magaza_adi_basliktan_okunur() {
        let receipt = """
MİGROS MARKET
ATATÜRK CD. NO 12 İSTANBUL
FİŞ NO: 00123
TOPLAM 250,00
"""

        let result = parseReceiptText(receipt)

        XCTAssertEqual("Migros", result.title)
    }

    func test_akaryakit_fi_i_kategori_olarak_tespit_edilir() {
        let result = parseReceiptText("OPET PETROL İSTASYONU\nBENZİN 500,00\nTOPLAM 500,00")

        XCTAssertEqual(TransactionCategory.TRANSPORT, result.category)
    }

    func test_market_fi_i_kategori_olarak_tespit_edilir() {
        let result = parseReceiptText("MİGROS MARKET\nGIDA ÜRÜNLERİ\nTOPLAM 300,00")

        XCTAssertEqual(TransactionCategory.DINING, result.category)
    }

    func test_fatura_uzerindeki_fis_kelimesi_kategoriyi_faturalara_cevirmez() {
        let result = parseReceiptText("MİGROS MARKET\nFİŞ/FATURA\nTOPLAM 120,00")

        XCTAssertEqual(TransactionCategory.DINING, result.category)
    }

    func test_gercek_fis_orneginde_toplam_dogru_okunur() {
        let receipt = """
SÜPERMARKET
TARİH : 01/02/2024
SAAT : 20:51:41
FİŞ NO : 0259
OZMO FUN FIGURLU 23G %01 *13,50
7-24 NAMET DANA MACA %01 *27,90
OZMO FUN FIGURLU 23G %01 *13,50
TADPI PILIC BAGET KG %01 *102,27
FINISH QUANTUM OZEL %20 *259,00
25TLFINISH110TL *149,00-
FINISH QUANTUM OZEL %20 *259,00
25TLFINISH110TL *149,00-
ARKO DEGERLI YAGLAR %20 104,50
25TLFARK050TL *54,50-
ALISVERIS POSETI 43 %20 *0,25
TOPKDV *46,60
TOPLAM *427,42
"""

        let result = parseReceiptText(receipt)
        XCTAssertEqual(result.amount ?? -1, 427.42, accuracy: 0.001)
    }

    func test_global_english_walmart_receipt_parsed_successfully() {
        let receipt = """
WALMART SUPERCENTER
STORE #1234
DATE 05/12/2024
MILK $3.99
BREAD $2.49
SUBTOTAL $6.48
TAX $0.52
TOTAL $7.00
"""

        let result = parseReceiptText(receipt)

        XCTAssertEqual("Walmart", result.title)
        XCTAssertEqual(result.amount ?? -1, 7.00, accuracy: 0.001)
        XCTAssertEqual(TransactionCategory.DINING, result.category)
    }

    func test_a101_receipt_with_TOPLM_typo_and_A1o1_title_parsed_successfully() {
        let receipt = """
A1o1 weni MAGAZACILIK A.S.
4 X 42,50 SEKER KUP 1000G %1 *170,00
6 X 32,75 SEKER KUP 1000G %1 *196,50
7 X 147,50 CAY TIRYAKI 1000G %1 *1.032,50
ARA TOPLAM *1.399,00
TOPKDV *13,85
TOPLM *1.399,00
KREDİ KARTI *1.399,00
"""

        let result = parseReceiptText(receipt)

        XCTAssertEqual("A101", result.title)
        XCTAssertEqual(result.amount ?? -1, 1399.00, accuracy: 0.001)
        XCTAssertEqual(TransactionCategory.DINING, result.category)
    }

    func test_global_german_aldi_receipt_parsed_successfully() {
        let receipt = """
ALDI SÜD
DATUM: 12.05.2024
MWST 19% 2.39 EUR
ZWISCHENSUMME 12.61
GESAMTBETRAG 15,00 EUR
"""

        let result = parseReceiptText(receipt)

        XCTAssertEqual("Aldi", result.title)
        XCTAssertEqual(result.amount ?? -1, 15.00, accuracy: 0.001)
    }

    func test_global_french_carrefour_receipt_parsed_successfully() {
        let receipt = """
CARREFOUR EXPRESS
TVA 20% 3.33 EUR
MONTANT TOTAL 20,00 €
"""

        let result = parseReceiptText(receipt)

        XCTAssertEqual("Carrefour", result.title)
        XCTAssertEqual(result.amount ?? -1, 20.00, accuracy: 0.001)
    }



    func test_japonca_fiste_secilir_ve_atlanir() {
        let receipt = """
イオン 幕張店
小計 ¥1,000
消費税 ¥100
合計 ¥1,100
"""

        let result = parseReceiptText(receipt)

        XCTAssertEqual(result.amount ?? -1, 1100.0, accuracy: 0.001)
        XCTAssertEqual("JPY", result.currencyCode)
    }

    func test_japonca_bitisik_yazimda_da_bulunur() {
        let result = parseReceiptText("ローソン\n小計 500円\n合計金額 540円")

        XCTAssertEqual(result.amount ?? -1, 540.0, accuracy: 0.001)
        XCTAssertEqual("JPY", result.currencyCode)
    }

    func test_korece_fiste_secilir_ve_atlanir() {
        let receipt = """
이마트 성수점
소계 10,000원
부가세 1,000원
합계 11,000원
"""

        let result = parseReceiptText(receipt)

        XCTAssertEqual(result.amount ?? -1, 11000.0, accuracy: 0.001)
        XCTAssertEqual("KRW", result.currencyCode)
    }

    func test_lehce_fiste_SUMA_secilir_PTU_atlanir() {
        let receipt = """
BIEDRONKA
PTU A 23% 8,60
SUMA PLN 45,99
"""

        let result = parseReceiptText(receipt)

        XCTAssertEqual(result.amount ?? -1, 45.99, accuracy: 0.001)
        XCTAssertEqual("PLN", result.currencyCode)
    }

    func test_italyanca_fiste_TOTALE_secilir_SUBTOTALE_ve_IVA_atlanir() {
        let receipt = """
ESSELUNGA
SUBTOTALE 19,27
IVA 4,23
TOTALE COMPLESSIVO 23,50 EUR
"""

        let result = parseReceiptText(receipt)

        XCTAssertEqual(result.amount ?? -1, 23.5, accuracy: 0.001)
    }

    func test_italya_documento_commerciale_contante_ve_resto_toplam_sayilmaz() {
        let receipt = """
ESSELUNGA S.P.A.
PARTITA IVA 01255720169
DOCUMENTO COMMERCIALE
DESCRIZIONE IVA PREZZO(€)
LATTE INTERO 4,00% 1,29
PANE 4,00% 2,50
DETERSIVO 22,00% 5,99
TOTALE COMPLESSIVO 9,78
DI CUI IVA 1,23
PAGAMENTO CONTANTE 20,00
RESTO 10,22
IMPORTO PAGATO 9,78
"""

        let result = parseReceiptText(receipt)

        XCTAssertEqual(result.amount ?? -1, 9.78, accuracy: 0.001)
        XCTAssertEqual("EUR", result.currencyCode)
        XCTAssertEqual(result.taxAmount, 1.23, accuracy: 0.001)
        XCTAssertEqual(PaymentMethod.CASH, result.paymentMethod)
        XCTAssertEqual("Esselunga", result.merchantName)
        XCTAssertEqual([1.29, 2.5, 5.99], result.items.map { $0.amount })
    }

    func test_polonya_paragonu_gotowka_ve_reszta_toplam_sayilmaz() {
        let receipt = """
BIEDRONKA
NIP 779-10-11-327
PARAGON FISKALNY
Chleb 4,99 C
Mleko 6,98 C
SUMA PTU 0,57
SUMA PLN 11,97
Gotówka 50,00
Reszta 38,03
"""

        let result = parseReceiptText(receipt)

        XCTAssertEqual(result.amount ?? -1, 11.97, accuracy: 0.001)
        XCTAssertEqual(PaymentMethod.CASH, result.paymentMethod)
        XCTAssertEqual([4.99, 6.98], result.items.map { $0.amount })
    }

    func test_portekizce_fiste_VALOR_TOTAL_secilir() {
        let receipt = """
PÃO DE AÇÚCAR
DESCONTO 2,00
VALOR TOTAL R$ 87,40
"""

        let result = parseReceiptText(receipt)

        XCTAssertEqual(result.amount ?? -1, 87.4, accuracy: 0.001)
        XCTAssertEqual("BRL", result.currencyCode)
    }

    func test_yazi_sistemi_once_arayuz_dilinden_secilir() {
        XCTAssertEqual(ReceiptScript.japanese, ReceiptScript.choose("ja", "US"))
        XCTAssertEqual(ReceiptScript.korean, ReceiptScript.choose("ko", "TR"))
        XCTAssertEqual(ReceiptScript.chinese, ReceiptScript.choose("zh-TW", nil))
    }

    func test_yazi_sistemi_ulke_ve_para_biriminden_de_secilir() {
        XCTAssertEqual(ReceiptScript.japanese, ReceiptScript.choose("tr", "JP"))
        XCTAssertEqual(ReceiptScript.korean, ReceiptScript.choose("en", "US", "KRW"))
        XCTAssertEqual(ReceiptScript.chinese, ReceiptScript.choose("en", "HK"))
        XCTAssertEqual(ReceiptScript.latin, ReceiptScript.choose("de", "DE", "EUR"))
        XCTAssertEqual(ReceiptScript.latin, ReceiptScript.choose(nil, nil))
    }

}
