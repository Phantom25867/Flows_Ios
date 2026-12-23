import XCTest
@testable import GoFlows

/// Android VoiceExpenseParserTest / VoiceLevelTest birebir karşılığı.
final class VoiceExpenseParserTests: XCTestCase {
    private func P(_ text: String, _ language: String, _ main: String? = nil) -> VoiceExpenseParser.Result {
        VoiceExpenseParser.parse(text, languageCode: language, mainCurrencyCode: main)
    }


    func test_turkce_market_cumlesi() {
        let r = P("150 lira market alışverişi", "tr-TR")
        XCTAssertEqual("150", r.amountText)
        XCTAssertEqual("exp_dining_groceries", r.subCategoryId)
        XCTAssertEqual("exp_dining", r.categoryId)
    }

    func test_marka_adi_basliga_yazilir() {
        let r = P("Migros'ta 320 lira", "tr-TR")
        XCTAssertEqual("exp_dining_groceries", r.subCategoryId)
        XCTAssertEqual("Migros", r.title)
    }

    func test_kisa_kelime_baska_kelimenin_icinde_eslesmez() {
        // "su" (Türkçe su faturası) "sushi" içinde eşleşmemeli.
        let r = P("sushi 400", "tr-TR")
        XCTAssertNil(r.subCategoryId)
    }

    func test_ingilizce_kahve() {
        let r = P("spent 4.50 on coffee", "en-US")
        XCTAssertEqual("4.50", r.amountText)
        XCTAssertEqual("exp_dining_cafes", r.subCategoryId)
        XCTAssertEqual("Coffee", r.title)
    }

    func test_almanca_tanken() {
        let r = P("60 Euro tanken", "de-DE")
        XCTAssertEqual("exp_transport_fuel_ev_charging", r.subCategoryId)
    }

    func test_fransizca_loyer() {
        let r = P("loyer 850 euros", "fr-FR")
        XCTAssertEqual("exp_housing_rent_mortgage", r.subCategoryId)
    }

    func test_lehce_apteka() {
        let r = P("apteka 35 złotych", "pl-PL")
        XCTAssertEqual("exp_health_pharmacy_medicine", r.subCategoryId)
    }

    func test_italyanca_euro_e_kurus_baglaci() {
        // "12 euro e 50" = 12,50 €; "e" bağlacı küçük birimi koparmamalı.
        XCTAssertEqual("12.50", P("Conad 12 euro e 50", "it-IT").amountText)
        XCTAssertEqual("3.20", P("caffè 3 euro e 20 centesimi", "it-IT").amountText)
        // Bağlaçtan sonra kuruş değil başka bir sayı gelirse tutar değişmez.
        XCTAssertEqual("30", P("30 euro e 2 pizze", "it-IT").amountText)
    }

    func test_lehce_zloty_i_grosze() {
        XCTAssertEqual("10.22", P("bilet 10 zł i 22 grosze", "pl-PL").amountText)
    }

    func test_japonca_bosluksuz_cumle() {
        let r = P("コーヒー500円", "ja-JP")
        XCTAssertEqual("500", r.amountText)
        XCTAssertEqual("exp_dining_cafes", r.subCategoryId)
    }

    func test_korece_taksi() {
        let r = P("택시 12000원", "ko-KR")
        XCTAssertEqual("exp_transport_taxi_rideshare", r.subCategoryId)
    }

    func test_baska_dilin_anahtar_kelimesi_karismaz() {
        // "gas" İngilizcede yakıttır; Almancada ısınma faturasıdır.
        XCTAssertEqual("exp_transport_fuel_ev_charging", P("gas 40", "en-US").subCategoryId)
        XCTAssertEqual("exp_housing_gas_heating", P("Gas 40 Euro", "de-DE").subCategoryId)
    }

    // --- Tutar ---

    func test_harfe_bitisik_rakam_sayi_sayilmaz() {
        let r = P("A101'de 150 lira", "tr-TR")
        XCTAssertEqual("150", r.amountText)
        XCTAssertEqual("A101", r.title)
        XCTAssertEqual("exp_dining_groceries", r.subCategoryId)
        XCTAssertEqual("150", P("microsoft 365 150 lira", "tr-TR").amountText)
    }

    func test_para_birimine_bitisik_sayi_secilir() {
        XCTAssertEqual("45", P("3 kahve 45 lira", "tr-TR").amountText)
        XCTAssertEqual("300", P("2 bilet 300", "tr-TR").amountText)
        XCTAssertEqual("12.50", P("2 coffees $12.50", "en-US").amountText)
    }

    func test_binlik_ayraclar_dile_gore_okunur() {
        XCTAssertEqual("1500", P("kira 1.500 lira", "tr-TR").amountText)
        XCTAssertEqual("1500", P("rent 1,500 dollars", "en-US").amountText)
        XCTAssertEqual("1234.50", P("Miete 1.234,50 Euro", "de-DE").amountText)
        XCTAssertEqual("1234.50", P("rent 1,234.50 dollars", "en-US").amountText)
        XCTAssertEqual("1500", P("loyer 1\u{202F}500 euros", "fr-FR").amountText)
        XCTAssertEqual("1500", P("czynsz 1\u{00A0}500 zł", "pl-PL").amountText)
        XCTAssertEqual("12.50", P("kahve 12,50 lira", "tr-TR").amountText)
        XCTAssertEqual("1500000", P("1.500.000 TL", "tr-TR").amountText)
    }

    func test_buyuk_ve_kucuk_birim_birlestirilir() {
        XCTAssertEqual("12.50", P("12 lira 50 kuruş market", "tr-TR").amountText)
        XCTAssertEqual("12.50", P("12 pounds 50", "en-GB").amountText)
        XCTAssertEqual("0.50", P("50 cents", "en-US").amountText)
    }

    // --- Para birimi ---

    func test_turkce_kullanici_sterlin_soyleyince_GBP() {
        let r = P("50 pounds taxi", "tr-TR", "TRY")
        XCTAssertEqual("50", r.amountText)
        XCTAssertEqual("GBP", r.currencyCode)
        XCTAssertEqual("exp_transport_taxi_rideshare", r.subCategoryId)
        XCTAssertEqual("GBP", P("50 sterlin kahve", "tr-TR", "TRY").currencyCode)
        XCTAssertEqual("GBP", P("£50 coffee", "tr-TR", "TRY").currencyCode)
    }

    func test_para_birimi_sembol_ve_kelimelerden_bulunur() {
        XCTAssertEqual("EUR", P("60 Euro tanken", "de-DE", "TRY").currencyCode)
        XCTAssertEqual("USD", P("12 dolar kahve", "tr-TR", "TRY").currencyCode)
        XCTAssertEqual("TRY", P("150 TL market", "tr-TR", "USD").currencyCode)
        XCTAssertEqual("PLN", P("apteka 35 złotych", "pl-PL", "EUR").currencyCode)
        XCTAssertEqual("JPY", P("コーヒー500円", "ja-JP", "TRY").currencyCode)
        XCTAssertEqual("KRW", P("택시 12000원", "ko-KR", "TRY").currencyCode)
        XCTAssertEqual("BRL", P("30 reais mercado", "pt-BR", "TRY").currencyCode)
    }

    func test_para_birimi_soylenmezse_null() {
        XCTAssertNil(P("market 150", "tr-TR", "TRY").currencyCode)
        // "Europe" bir para birimi değildir.
        XCTAssertNil(P("Europe hotel 200", "en-US", "TRY").currencyCode)
    }

    func test_genel_dolar_ana_para_birimi_dolar_ailesindeyse_onu_secer() {
        XCTAssertEqual("CAD", P("12 dollars coffee", "en-CA", "CAD").currencyCode)
        XCTAssertEqual("USD", P("12 dollars coffee", "en-US", "TRY").currencyCode)
    }

    func test_para_birimi_kelimesi_basliga_girmez() {
        let r = P("50 pounds sandwich", "tr-TR", "TRY")
        XCTAssertEqual("Sandwich", r.title)
    }

    // --- Marka cakismalari ---

    func test_gunluk_kelimelerle_cakisan_markalar_yanlis_kategori_vermez() {
        XCTAssertEqual("exp_shopping_apparel_footwear", P("boots 80 dollars", "en-US").subCategoryId)
        XCTAssertNil(P("orange juice 3 dollars", "en-US").subCategoryId)
        XCTAssertNil(P("mango 5 dollars", "en-US").subCategoryId)
        XCTAssertEqual("exp_transport_public_transit", P("subway ticket 3 dollars", "en-US").subCategoryId)
        XCTAssertEqual("exp_housing_gas_heating", P("gas bill 50 dollars", "en-GB").subCategoryId)
    }

    func test_zayif_marka_baska_eslesme_yoksa_yine_de_bulunur() {
        XCTAssertEqual("exp_shopping_apparel_footwear", P("Mavi 500 lira", "tr-TR").subCategoryId)
        XCTAssertEqual("exp_transport_taxi_rideshare", P("Bolt 120 lira", "tr-TR").subCategoryId)
    }

    // --- Dil bağımsız kategori ---

    func test_arayuz_dili_disinda_konusulunca_da_kategori_bulunur() {
        // Arayüz Türkçe, konuşma İngilizce / Almanca / Fransızca.
        XCTAssertEqual("exp_dining_cafes", P("coffee 4 pounds", "tr-TR").subCategoryId)
        XCTAssertEqual("exp_transport_fuel_ev_charging", P("60 Euro tanken", "tr-TR").subCategoryId)
        XCTAssertEqual("exp_housing_rent_mortgage", P("loyer 850 euros", "en-US").subCategoryId)
        XCTAssertEqual("exp_dining_cafes", P("コーヒー500円", "tr-TR").subCategoryId)
        XCTAssertEqual("exp_transport_taxi_rideshare", P("택시 12000원", "en-US").subCategoryId)
    }

    func test_desteklenmeyen_dilde_de_kategori_bulunur() {
        XCTAssertEqual("exp_housing_rent_mortgage", P("rent 900 euro", "nl-NL").subCategoryId)
    }

    func test_yabanci_dilin_kisa_kelimesi_yanlis_eslesmez() {
        // Türkçe "hat" (telefon hattı) İngilizce arayüzde konuşulan "hat" ile karışmaz.
        XCTAssertNil(P("hat 30 dollars", "en-US").subCategoryId)
        // Lehçe "lot" (uçuş), İngilizce "a lot" ile karışmaz.
        XCTAssertNil(P("a lot 30 dollars", "de-DE").subCategoryId)
    }

    // --- Yeni kategoriler ---

    func test_eksik_alt_kategoriler() {
        XCTAssertEqual("exp_dining_nightlife", P("pub 40 pounds", "en-GB").subCategoryId)
        XCTAssertEqual("exp_finance_bank_fees_interest", P("banka masrafı 25 lira", "tr-TR").subCategoryId)
        XCTAssertEqual("exp_transport_insurance_registration", P("kasko 4500 lira", "tr-TR").subCategoryId)
        XCTAssertEqual("exp_transport_loan_leasing", P("car loan 300 dollars", "en-US").subCategoryId)
        XCTAssertEqual("exp_finance_insurance", P("sigorta 900 lira", "tr-TR").subCategoryId)
    }

    func test_voice_level() {
        XCTAssertEqual(VoiceLevel.normalize(-2), 0, accuracy: 0.0001)
        XCTAssertEqual(VoiceLevel.normalize(10), 1, accuracy: 0.0001)
        XCTAssertEqual(VoiceLevel.normalize(4), 0.5, accuracy: 0.0001)
        XCTAssertEqual(VoiceLevel.normalize(-50), 0, accuracy: 0.0001)
        XCTAssertEqual(VoiceLevel.normalize(40), 1, accuracy: 0.0001)
        XCTAssertEqual(VoiceLevel.normalize(.nan), 0, accuracy: 0.0001)
    }

    // MARK: Sesle fiyat (ortak market fiyatları, EK 2)

    private func V(_ text: String, _ language: String = "tr-TR") -> VoicePriceItem? {
        VoiceExpenseParser.parseVoicePriceItem(text, languageCode: language, mainCurrencyCode: "TRY")
    }

    func test_sesli_fiyat_spec_ornekleri() {
        let expected = VoicePriceItem(store: "Migros", chainId: "migros", productName: "Süt", price: 70, currencyCode: "TRY")
        XCTAssertEqual(V("Migros, süt, 70 TL"), expected)
        XCTAssertEqual(V("Migros'tan süt aldım 70 lira"), expected)
        XCTAssertNil(V("70 TL market"))   // ürün yok
        XCTAssertNil(V("süt 70 TL"))      // market yok
    }

    func test_sesli_fiyat_bilinmeyen_market_virgulle_ilk_parca() {
        let item = V("Köşe bakkal, ekmek, 10 lira")
        XCTAssertEqual(item?.store, "Köşe Bakkal")
        XCTAssertNil(item?.chainId)
        XCTAssertEqual(item?.productName, "Ekmek")
        XCTAssertEqual(item?.price, 10)
    }

    func test_sesli_fiyat_iki_kelimelik_zincir_ve_kurus() {
        let item = V("Carrefour SA, süt, 40 TL")
        XCTAssertEqual(item?.chainId, "carrefoursa")
        XCTAssertEqual(item?.store, "CarrefourSA")
        XCTAssertEqual(item?.productName, "Süt")
        let liter = V("Migros süt 1 litre 45,90 TL")
        XCTAssertEqual(liter?.productName, "Süt 1 Litre")
        XCTAssertEqual(liter?.price ?? 0, 45.9, accuracy: 0.0001)
    }

    func test_sesli_fiyat_ingilizce_para_birimi() {
        let item = V("Lidl, milk, 2 euros", "en-US")
        XCTAssertEqual(item?.chainId, "lidl")
        XCTAssertEqual(item?.productName, "Milk")
        XCTAssertEqual(item?.currencyCode, "EUR")
        XCTAssertEqual(item?.price, 2)
        XCTAssertNil(V("Migros, süt"))   // tutar yok
    }

    // MARK: Sesle gelir (Android testleriyle aynı)

    func test_maas_cumlesi_gelir_olarak_okunur() {
        let r = P("maaş yattı 45000 lira", "tr-TR")
        XCTAssertTrue(r.isIncome)
        XCTAssertEqual("inc_salary", r.categoryId)
        XCTAssertNil(r.subCategoryId)
        XCTAssertEqual("45000", r.amountText)
        XCTAssertEqual("TRY", r.currencyCode)
    }

    func test_kira_geliri_gelir_kira_gider() {
        XCTAssertEqual("inc_rental", P("kira geliri 15000", "tr-TR").categoryId)
        let rent = P("kira 15000", "tr-TR")
        XCTAssertFalse(rent.isIncome)
        XCTAssertEqual("exp_housing_rent_mortgage", rent.subCategoryId)
    }

    func test_gelir_vergisi_gider_kalir() {
        let r = P("gelir vergisi 2000 lira", "tr-TR")
        XCTAssertFalse(r.isIncome)
        XCTAssertEqual("exp_finance_taxes_fees", r.subCategoryId)
    }

    func test_gelir_kelimesi_baska_kelimenin_basinda_gelir_sayilmaz() {
        XCTAssertFalse(P("eve gelirken 30 lira ekmek", "tr-TR").isIncome)
    }

    func test_diger_dillerde_gelir() {
        XCTAssertEqual("inc_salary", P("got my salary 3200 dollars", "en-US").categoryId)
        XCTAssertEqual("inc_salary", P("Gehalt 2800 Euro", "de-DE").categoryId)
        XCTAssertEqual("inc_other", P("freelance income 500 euros", "en-GB").categoryId)
        XCTAssertEqual("inc_salary", P("給料 250000円", "ja-JP").categoryId)
    }

    func test_cince_kahve_ve_yuan() {
        let r = P("咖啡35块", "zh-Hans")
        XCTAssertEqual(r.amountText, "35")
        XCTAssertEqual(r.subCategoryId, "exp_dining_cafes")
        XCTAssertEqual(r.currencyCode, "CNY")
        XCTAssertEqual(r.title, "咖啡")
    }

    func test_geleneksel_cince_taksi_ana_para_birimi_tayvan_dolari() {
        let r = P("計程車 250 元", "zh-Hant", "TWD")
        XCTAssertEqual(r.amountText, "250")
        XCTAssertEqual(r.subCategoryId, "exp_transport_taxi_rideshare")
        XCTAssertEqual(r.currencyCode, "TWD")
    }

    func test_cince_dolar_yuan_sayilmaz() {
        XCTAssertEqual(P("酒店 120 美元", "zh-Hans").currencyCode, "USD")
        XCTAssertEqual(P("电影 1800 日元", "zh-Hans").currencyCode, "JPY")
    }

    func test_cince_maas_gelirdir() {
        let r = P("发工资 8000", "zh-Hans")
        XCTAssertTrue(r.isIncome)
        XCTAssertEqual(r.categoryId, "inc_salary")
    }

    func test_felemenkce_boodschappen_ve_kurus() {
        let r = P("boodschappen 42 euro en 50 cent", "nl-NL")
        XCTAssertEqual(r.amountText, "42.50")
        XCTAssertEqual(r.subCategoryId, "exp_dining_groceries")
        XCTAssertEqual(r.currencyCode, "EUR")
    }

    func test_rupiah_hindistan_rupisi_sanilmaz_ve_peso_ana_para_birimine_gore() {
        XCTAssertEqual(P("makan 50000 rupiah", "en-US").currencyCode, "IDR")
        XCTAssertEqual(P("taxi 8000 pesos", "es-CL", "CLP").currencyCode, "CLP")
        XCTAssertEqual(P("taxi 80 pesos", "es-MX").currencyCode, "MXN")
    }
}
