import XCTest
@testable import GoFlows

/// Uygulamanın desteklediği her ülkeden (AppCountry) gerçekçi fiş ve fatura metinleri: market adı,
/// toplam ve para birimi doğru bulunmalı. Beklenen değerler Android `ReceiptOcrCountriesTest` ile aynıdır;
/// ayrıştırıcıya ülke tercihinin yerel ayarı verilir (`ReceiptRecognizer.analyze` gibi).
final class ReceiptCountriesTests: XCTestCase {

    private func scan(_ localeIdentifier: String, _ text: String) -> ReceiptScanResult {
        ReceiptTextAnalyzer(locale: Locale(identifier: localeIdentifier)).analyze(text)
    }

    @discardableResult
    private func check(_ localeIdentifier: String, _ text: String, merchant: String, total: Double, currency: String,
                       file: StaticString = #filePath, line: UInt = #line) -> ReceiptScanResult {
        let result = scan(localeIdentifier, text)
        XCTAssertEqual(result.merchantName, merchant, "\(localeIdentifier) market adı", file: file, line: line)
        XCTAssertEqual(result.totalAmount ?? .nan, total, accuracy: 0.001, "\(localeIdentifier) toplam", file: file, line: line)
        XCTAssertEqual(result.currencyCode, currency, "\(localeIdentifier) para birimi", file: file, line: line)
        return result
    }

    func test_TR_e_arsiv_faturada_odenecek_tutar_secilir() {
        let result = check("tr_TR", """
            TEKNOSA İÇ VE DIŞ TİCARET A.Ş.
            e-Arşiv Fatura
            Fatura No: TKS2026000012345
            Tarih: 12.12.2026
            KULAKLIK 1 AD 1.045,00
            Mal Hizmet Toplam Tutarı 1.045,00
            Hesaplanan KDV %20 209,00
            Vergiler Dahil Toplam Tutar 1.254,00
            Ödenecek Tutar 1.254,00 TL
            """, merchant: "Teknosa İç Dış Ticaret", total: 1254.0, currency: "TRY")
        XCTAssertEqual(result.taxAmount, 209.0, accuracy: 0.001)
    }

    func test_US_market_fisi() {
        check("en_US", """
            TRADER JOE'S
            2001 Point West Way
            Sacramento CA 95815
            BANANAS 0.99
            MILK WHOLE GAL 3.49
            EGGS LARGE DOZEN 2.99
            SUBTOTAL $7.47
            TAX 0.00
            TOTAL $7.47
            VISA $7.47
            CHANGE $0.00
            """, merchant: "Trader Joe's", total: 7.47, currency: "USD")
    }

    func test_US_faturada_amount_due_secilir() {
        check("en_US", """
            ACME WEB SERVICES LLC
            INVOICE
            Invoice # INV-20931
            Invoice Date: 12/01/2026
            Web hosting (Dec) 1 x 49.00 49.00
            Domain renewal 1 x 1,015.00 1,015.00
            Subtotal 1,064.00
            Sales Tax (8.25%) 87.78
            Total 1,151.78
            Amount Due USD 1,151.78
            """, merchant: "Acme Web Services", total: 1151.78, currency: "USD")
    }

    func test_GB_market_fisi() {
        check("en_GB", """
            TESCO
            Superstore
            Tel: 0345 677 9000
            VAT No: GB 220 4302 31
            WARBURTONS BREAD £1.35
            SEMI SKIMMED MILK 4PT £1.65
            BANANAS LOOSE £0.78
            TOTAL £3.78
            VISA DEBIT £3.78
            CHANGE DUE £0.00
            """, merchant: "Tesco", total: 3.78, currency: "GBP")
    }

    func test_GB_faturada_invoice_total_secilir() {
        check("en_GB", """
            Northwind Consulting Ltd
            INVOICE
            Invoice No: 1042
            Date: 03/12/2026
            Consulting services 10 hrs 850.00
            Net total 850.00
            VAT 20% 170.00
            Invoice total £1,020.00
            """, merchant: "Northwind Consulting", total: 1020.0, currency: "GBP")
    }

    func test_IE_market_fisi() {
        check("en_IE", """
            DUNNES STORES
            Cornelscourt Dublin 18
            VAT Reg No IE 4567890K
            BRENNANS BREAD €2.10
            AVONMORE MILK 2L €2.49
            TOTAL €4.59
            CARD €4.59
            """, merchant: "Dunnes Stores", total: 4.59, currency: "EUR")
    }

    func test_CA_market_fisi_dolar_isareti_CAD_olur() {
        check("en_CA", """
            LOBLAWS
            Store 1234 Toronto
            MILK 2% 4L 6.49
            BREAD 3.29
            PAPER TOWELS 5.99 H
            SUBTOTAL 15.77
            HST 13% 0.78
            TOTAL $16.55
            DEBIT $16.55
            """, merchant: "Loblaws", total: 16.55, currency: "CAD")
    }

    func test_AU_market_fisi_GST_dahil_satiri_toplam_sayilmaz() {
        check("en_AU", """
            WOOLWORTHS
            ABN 88 000 014 675
            Bread 3.50
            Milk 2L 3.10
            Chocolate # 5.00
            SUBTOTAL 11.60
            TOTAL $11.60
            EFTPOS $11.60
            GST included in total $0.45
            """, merchant: "Woolworths", total: 11.60, currency: "AUD")
    }

    func test_NZ_market_fisi_Tip_Top_urun_adi_toplam_sanilmaz() {
        let result = check("en_NZ", """
            PAK'nSAVE
            Albany Auckland
            GST No: 123-456-789
            Anchor Milk 2L 4.39
            Tip Top Bread 3.50
            Total $7.89
            EFTPOS $7.89
            GST content $1.03
            """, merchant: "PAK'nSAVE", total: 7.89, currency: "NZD")
        XCTAssertEqual(result.items.map(\.amount), [4.39, 3.50])
    }

    func test_SG_market_fisi() {
        check("en_SG", """
            NTUC FairPrice Co-operative Ltd
            GST Reg No: M2-0002004-1
            MILO 1.5KG 22.50
            EGGS 10S 3.95
            SUBTOTAL 26.45
            TOTAL S$26.45
            NETS 26.45
            GST 9% INCL 2.18
            """, merchant: "FairPrice", total: 26.45, currency: "SGD")
    }

    func test_IN_market_fisi_Rs_ve_CGST_SGST() {
        check("en_IN", """
            DMart
            Avenue Supermarts Ltd
            GSTIN: 27AACCA8432H1Z2
            TOOR DAL 1KG 145.00
            BASMATI RICE 5KG 520.00
            Total Qty: 2
            CGST @2.5% 15.83
            SGST @2.5% 15.83
            GRAND TOTAL Rs. 665.00
            UPI 665.00
            """, merchant: "DMart", total: 665.0, currency: "INR")
    }

    func test_IN_faturada_lakh_basamaklamasi() {
        check("en_IN", """
            Sharma Electronics Pvt Ltd
            TAX INVOICE
            GSTIN: 07ABCDE1234F1Z5
            Laptop 1 x 1,00,000.00
            Taxable Value 1,00,000.00
            CGST 9% 9,000.00
            SGST 9% 9,000.00
            Total Amount Payable ₹1,18,000.00
            """, merchant: "Sharma Electronics", total: 118000.0, currency: "INR")
    }

    func test_ZA_market_fisi_R_oneki() {
        check("en_ZA", """
            PICK n PAY
            Pick n Pay Retailers (Pty) Ltd
            VAT No: 4370101592
            FULL CREAM MILK 2L R32.99
            WHITE BREAD R18.99
            TOTAL R51.98
            CARD R51.98
            VAT 15% INCL R6.78
            CHANGE R0.00
            """, merchant: "Pick n Pay", total: 51.98, currency: "ZAR")
    }

    func test_DE_market_fisi_verilen_nakit_ve_para_ustu_toplam_sayilmaz() {
        check("de_DE", """
            REWE Markt GmbH
            Hauptstr. 12
            10115 Berlin
            UID Nr.: DE812706034
            BIO VOLLMILCH 1,19 B
            BROT 2,49 B
            PFAND 0,25 A
            SUMME EUR 3,93
            Geg. Bar EUR 5,00
            Rückgeld EUR 1,07
            B= 7,0% 3,44 0,24 3,68
            """, merchant: "REWE", total: 3.93, currency: "EUR")
    }

    func test_DE_faturada_Rechnungsbetrag_secilir() {
        check("de_DE", """
            Stadtwerke Musterstadt GmbH
            Rechnung
            Rechnungsnummer: 2026-118833
            Rechnungsdatum: 01.12.2026
            Strom Grundpreis 12,50
            Arbeitspreis 245 kWh 1.078,40
            Nettobetrag 1.090,90
            zzgl. 19% MwSt. 207,27
            Rechnungsbetrag 1.298,17 EUR
            """, merchant: "Stadtwerke Musterstadt", total: 1298.17, currency: "EUR")
    }

    func test_AT_market_fisi() {
        check("de_AT", """
            BILLA AG
            Filiale 1234 Wien
            UID: ATU12345678
            Milch 1,29
            Semmel 4 x 0,35 1,40
            SUMME EUR 2,69
            BAR EUR 10,00
            RÜCKGELD EUR 7,31
            """, merchant: "Billa", total: 2.69, currency: "EUR")
    }

    func test_CH_market_fisi_kesme_isaretli_binlik() {
        check("de_CH", """
            Coop City Basel
            Kaffeemaschine 1'199.00
            Gipfeli 3 x 1.20 3.60
            Total CHF 1'202.60
            TWINT 1'202.60
            MWST 8.1% 90.06
            """, merchant: "Coop", total: 1202.60, currency: "CHF")
    }

    func test_CH_Migros_fisi_Turk_Migros_zincirine_yazilmaz() {
        let result = check("de_CH", """
            MIGROS
            Genossenschaft Migros Zürich
            MWST-Nr. CHE-105.830.084 MWST
            M-Budget Milch 1L 1.40
            Brot 2.95
            Total CHF 4.35
            Karte 4.35
            """, merchant: "Migros", total: 4.35, currency: "CHF")
        XCTAssertNil(result.chainId)
    }

    func test_CH_faturada_tipografik_kesme_isareti() {
        check("de_CH", """
            Muster Treuhand AG
            Rechnung Nr. 2026-77
            Buchhaltung 2026 1’400.00
            MWST 8.1% 113.40
            Rechnungsbetrag CHF 1’513.40
            """, merchant: "Muster Treuhand", total: 1513.40, currency: "CHF")
    }

    func test_FR_market_fisi_total_a_payer_ve_SIRET() {
        check("fr_FR", """
            E.LECLERC
            HYPERMARCHE
            SIRET 123 456 789 00012
            LAIT DEMI ECREME 1,15
            BAGUETTE 0,95
            TOTAL À PAYER 2,10 €
            CB 2,10 €
            TVA 5,50% 0,11
            """, merchant: "E.Leclerc", total: 2.10, currency: "EUR")
    }

    func test_FR_faturada_bosluklu_binlik_ve_net_a_payer() {
        check("fr_FR", """
            SARL DUPONT RENOVATION
            FACTURE N° F2026-045
            Date : 05/12/2026
            Peinture salon 1 040,00
            Total HT 1 040,00
            TVA 20 % 208,00
            Montant TTC 1 248,00
            Net à payer 1 248,00 €
            """, merchant: "Dupont Renovation", total: 1248.0, currency: "EUR")
    }

    func test_BE_market_fisi_Bancontact_ve_TVA_numarasi() {
        check("fr_BE", """
            DELHAIZE
            Rue Royale 120 Bruxelles
            TVA BE 0402.206.045
            PAIN GRIS 2,79
            LAIT 1L 1,09
            TOTAL 3,88
            BANCONTACT 3,88
            """, merchant: "Delhaize", total: 3.88, currency: "EUR")
    }

    func test_NL_market_fisi_TOTAAL_PIN_BTW() {
        check("nl_NL", """
            Albert Heijn
            AH 1234 Amsterdam
            HALFVOLLE MELK 1,19
            BRUIN BROOD 2,39
            SUBTOTAAL 3,58
            TOTAAL 3,58
            PIN 3,58
            BTW 9% 3,28 0,30
            """, merchant: "Albert Heijn", total: 3.58, currency: "EUR")
    }

    func test_NL_faturada_totaal_te_betalen() {
        let result = check("nl_NL", """
            Bakkerij de Vries B.V.
            Factuur
            Factuurnummer: 2026-118
            Taarten levering 100,00
            Totaal excl. BTW 100,00
            BTW 21% 21,00
            Totaal te betalen € 121,00
            """, merchant: "Bakkerij De Vries", total: 121.0, currency: "EUR")
        XCTAssertEqual(result.taxAmount, 21.0, accuracy: 0.001)
    }

    func test_IT_faturada_totale_fattura() {
        check("it_IT", """
            Idraulica Bianchi S.r.l.
            FATTURA N. 45/2026
            Partita IVA 01234567890
            Riparazione caldaia 1.000,00
            Imponibile 1.000,00
            IVA 22% 220,00
            Totale fattura 1.220,00
            """, merchant: "Idraulica Bianchi", total: 1220.0, currency: "EUR")
    }

    func test_ES_Mercadona_fisi() {
        check("es_ES", """
            MERCADONA, S.A. A-46103834
            C/ Mayor 1 Valencia
            FACTURA SIMPLIFICADA: 2345-012-123456
            LECHE ENTERA 0,89
            PAN 1,20
            TOTAL (€) 2,09
            TARJETA BANCARIA 2,09
            IVA BASE IMPONIBLE (€) CUOTA (€)
            4% 2,01 0,08
            """, merchant: "Mercadona", total: 2.09, currency: "EUR")
    }

    func test_ES_faturada_importe_total() {
        check("es_ES", """
            Reformas García S.L.
            Factura n.º 2026/118
            Pintura salón 1.000,00
            Base imponible 1.000,00
            IVA 21% 210,00
            Importe total 1.210,00 €
            """, merchant: "Reformas García", total: 1210.0, currency: "EUR")
    }

    func test_PT_market_fisi() {
        check("pt_PT", """
            PINGO DOCE
            NIF 500829993
            LEITE MEIO GORDO 0,79
            PAO DE FORMA 1,50
            TOTAL A PAGAR 2,29
            MULTIBANCO 2,29
            IVA 6% 0,13
            """, merchant: "Pingo Doce", total: 2.29, currency: "EUR")
    }

    func test_BR_market_fisi() {
        check("pt_BR", """
            SUPERMERCADO BOA VISTA LTDA
            CNPJ 12.345.678/0001-90
            ARROZ 5KG 27,90
            FEIJAO 1KG 8,49
            VALOR TOTAL R$ 36,39
            DINHEIRO 50,00
            TROCO 13,61
            """, merchant: "Supermercado Boa Vista", total: 36.39, currency: "BRL")
    }

    func test_MX_OXXO_fisi_dolar_isareti_MXN_olur() {
        check("es_MX", """
            OXXO
            CADENA COMERCIAL OXXO SA DE CV
            RFC CCO8605231N4
            COCA COLA 600ML $18.00
            SABRITAS $17.50
            TOTAL $35.50
            EFECTIVO $50.00
            CAMBIO $14.50
            IVA INCLUIDO $4.90
            """, merchant: "OXXO", total: 35.50, currency: "MXN")
    }

    func test_PL_faturada_bosluklu_binlik_ve_do_zaplaty() {
        let result = check("pl_PL", """
            Usługi Remontowe Nowak Sp. z o.o.
            Faktura VAT nr FV/12/2026
            NIP 525-000-00-00
            Malowanie 1 000,00
            Wartość netto 1 000,00
            VAT 23% 230,00
            Razem do zapłaty 1 230,00 zł
            """, merchant: "Usługi Remontowe Nowak", total: 1230.0, currency: "PLN")
        XCTAssertEqual(result.taxAmount, 230.0, accuracy: 0.001)
    }

    func test_CZ_market_fisi_CELKEM_ve_Kc() {
        let result = check("cs_CZ", """
            Albert Česká republika, s.r.o.
            IČO: 44012373 DIČ: CZ44012373
            ROHLÍK 4 x 2,90 11,60
            MLÉKO 1L 24,90
            CELKEM 36,50 Kč
            Platba kartou 36,50
            DPH 12% 3,91
            """, merchant: "Albert", total: 36.50, currency: "CZK")
        XCTAssertEqual(result.items.map(\.name), ["ROHLÍK", "MLÉKO"])
    }

    func test_CZ_faturada_celkem_k_uhrade_dar_bosluk() {
        check("cs_CZ", """
            Novák Stavby s.r.o.
            Faktura - daňový doklad
            Oprava střechy 10 000,00
            Základ daně 10 000,00
            DPH 21 % 2 100,00
            Celkem k úhradě 12\u{202F}100,00 Kč
            """, merchant: "Novák Stavby", total: 12100.0, currency: "CZK")
    }

    func test_HU_market_fisi_forint_ondaliksiz() {
        check("hu_HU", """
            SPAR Magyarország Kft.
            1234 Budapest, Fő utca 1.
            Adószám: 10485824-2-44
            TEJ 2,8% 1L 389 Ft
            FÉLBARNA KENYÉR 549 Ft
            RÉSZÖSSZESEN 938
            ÖSSZESEN: 938 Ft
            BANKKÁRTYA 938 Ft
            AFA B 27% 199
            """, merchant: "Spar", total: 938.0, currency: "HUF")
    }

    func test_HU_faturada_fizetendo() {
        check("hu_HU", """
            Kovács és Társa Bt.
            Számla
            Számla sorszáma: 2026/0042
            Tanácsadás 10 000 Ft
            Nettó összesen 10 000 Ft
            ÁFA 27% 2 700 Ft
            Fizetendő: 12 700 Ft
            """, merchant: "Kovács És Társa", total: 12700.0, currency: "HUF")
    }

    func test_RO_market_fisi_TOTAL_ve_LEI() {
        check("ro_RO", """
            MEGA IMAGE SRL
            CIF: RO6719278
            LAPTE 1,5% 1L 7,49 B
            PAINE 3,99 A
            SUBTOTAL 11,48
            TOTAL 11,48 LEI
            CARD 11,48
            TOTAL TVA 1,13
            REST 0,00
            """, merchant: "Mega Image", total: 11.48, currency: "RON")
    }

    func test_RO_faturada_total_de_plata() {
        check("ro_RO", """
            Construct Instal SRL
            Factură fiscală nr. 118
            CUI: RO12345678
            Manoperă 1.000,00
            Total fără TVA 1.000,00
            TVA 19% 190,00
            Total de plată 1.190,00 lei
            """, merchant: "Construct Instal", total: 1190.0, currency: "RON")
    }

    func test_GR_market_fisi_Yunan_alfabesi() {
        check("el_GR", """
            ΑΒ ΒΑΣΙΛΟΠΟΥΛΟΣ Α.Ε.
            ΑΦΜ 094025817
            ΓΑΛΑ 1L 1,45
            ΨΩΜΙ 1,20
            ΜΕΡΙΚΟ ΣΥΝΟΛΟ 2,65
            ΣΥΝΟΛΟ 2,65
            ΜΕΤΡΗΤΑ 5,00
            ΡΕΣΤΑ 2,35
            ΦΠΑ 13% 0,30
            """, merchant: "AB Vassilopoulos", total: 2.65, currency: "EUR")
    }

    func test_GR_faturada_Latin_harfli_fis_yazimi() {
        check("el_GR", """
            SKLAVENITIS
            AFM 800764388
            GALA 1L 1,45
            PSOMI 1,20
            SYNOLO 2,65 EUR
            KARTA 2,65
            FPA 13% 0,30
            """, merchant: "Sklavenitis", total: 2.65, currency: "EUR")
    }

    func test_SE_market_fisi_kr_isvec_kronu_olur() {
        check("sv_SE", """
            ICA Supermarket Hornstull
            Org.nr 556123-4567
            MJÖLK 1,5L 18,95
            BRÖD 32,50
            Totalt 51,45 kr
            Kort 51,45
            Moms% Moms Netto Brutto
            12,00 5,51 45,94 51,45
            """, merchant: "ICA", total: 51.45, currency: "SEK")
    }

    func test_SE_faturada_att_betala_ve_bosluklu_binlik() {
        let result = check("sv_SE", """
            Byggfirma Lind AB
            Faktura
            Fakturanummer 1188
            Snickeriarbete 1 000,00
            Summa exkl. moms 1 000,00
            Moms 25% 250,00
            Att betala 1 250,00 kr
            """, merchant: "Byggfirma Lind", total: 1250.0, currency: "SEK")
        XCTAssertEqual(result.taxAmount, 250.0, accuracy: 0.001)
    }

    func test_NO_market_fisi_kr_norvec_kronu_olur() {
        check("nb_NO", """
            REMA 1000
            Org.nr NO 912 345 678 MVA
            LETTMELK 1L 21,90
            GROVBRØD 34,90
            TOTALT 56,80 kr
            BANKKORT 56,80
            MVA 15% 7,41
            """, merchant: "Rema 1000", total: 56.80, currency: "NOK")
    }

    func test_NO_faturada_a_betale() {
        check("nb_NO", """
            Rørlegger Hansen AS
            Faktura nr 2026-55
            Arbeid 4 timer 3 200,00
            MVA 25% 800,00
            Å betale kr 4 000,00
            """, merchant: "Rørlegger Hansen", total: 4000.0, currency: "NOK")
    }

    func test_DK_market_fisi_I_ALT_ve_Dankort() {
        check("da_DK", """
            NETTO
            Salling Group A/S
            CVR 35954716
            MINIMÆLK 1L 10,95
            RUGBRØD 18,00
            I ALT 28,95 kr.
            DANKORT 28,95
            HERAF MOMS 5,79
            """, merchant: "Netto", total: 28.95, currency: "DKK")
    }

    func test_DK_faturada_at_betale() {
        check("da_DK", """
            Tømrer Jensen ApS
            Faktura 2026-12
            Tømrerarbejde 1.000,00
            Subtotal 1.000,00
            Moms 25% 250,00
            At betale 1.250,00 kr.
            """, merchant: "Tømrer Jensen", total: 1250.0, currency: "DKK")
    }

    func test_FI_market_fisi_YHTEENSA_ve_ALV() {
        check("fi_FI", """
            Prisma Kannelmäki
            Y-tunnus 1234567-8
            MAITO 1L 1,09
            RUISLEIPÄ 2,49
            YHTEENSÄ 3,58
            PANKKIKORTTI 3,58
            ALV 14% 0,44
            """, merchant: "Prisma", total: 3.58, currency: "EUR")
    }

    func test_FI_faturada_maksettava() {
        check("fi_FI", """
            Sähkö Virtanen Oy
            Lasku 2026-88
            Asennustyö 1 000,00
            Veroton yhteensä 1 000,00
            ALV 25,5% 255,00
            Maksettava yhteensä 1 255,00 €
            """, merchant: "Sähkö Virtanen", total: 1255.0, currency: "EUR")
    }

    func test_JP_konbini_fisi() {
        check("ja_JP", """
            セブン-イレブン
            渋谷駅前店
            東京都渋谷区道玄坂1-2-3
            登録番号 T1234567890123
            おにぎり ¥150
            お茶 ¥140
            小計 ¥290
            (8%対象 ¥290)
            内消費税等 ¥21
            合計 ¥290
            お預り ¥500
            お釣り ¥210
            """, merchant: "セブン-イレブン", total: 290.0, currency: "JPY")
    }

    func test_JP_faturada_ご請求金額() {
        check("ja_JP", """
            株式会社サンプル商事
            請求書
            コンサルティング費用 ¥110,000
            小計 ¥110,000
            消費税(10%) ¥11,000
            ご請求金額 ¥121,000
            """, merchant: "サンプル商事", total: 121000.0, currency: "JPY")
    }

    func test_KR_market_fisi() {
        check("ko_KR", """
            GS25 역삼점
            사업자번호 123-45-67890
            삼각김밥 1,500원
            바나나우유 1,700원
            과세물품가액 2,909
            부가세 291
            합계 3,200원
            카드 3,200원
            """, merchant: "GS25", total: 3200.0, currency: "KRW")
    }

    func test_KR_faturada_청구금액() {
        check("ko_KR", """
            (주)한빛소프트웨어
            거래명세서
            유지보수 50,000
            공급가액 50,000
            부가세 5,000
            청구금액 55,000원
            """, merchant: "한빛소프트웨어", total: 55000.0, currency: "KRW")
    }

    func test_CN_market_fisi_合计_ve_找零() {
        check("zh_CN", """
            永辉超市
            福州市鼓楼区五四路1号
            收银员: 1023
            可口可乐 500ml 3.50
            面包 6.80
            合计: 10.30
            应收: 10.30
            实收: 20.00
            找零: 9.70
            """, merchant: "永辉超市", total: 10.30, currency: "CNY")
    }

    func test_CN_faturada_应付金额_ve_元() {
        check("zh_CN", """
            上海星辰科技有限公司
            增值税普通发票
            技术服务费 1,000.00
            税额 60.00
            价税合计 1,060.00
            应付金额 1,060.00元
            """, merchant: "上海星辰科技", total: 1060.0, currency: "CNY")
    }

    func test_HK_market_fisi_HK_dolari() {
        check("zh_HK", """
            惠康 Wellcome
            旺角分店
            維他奶 250ml 6.20
            出前一丁 15.90
            總計 TOTAL HK$22.10
            八達通 OCTOPUS 22.10
            """, merchant: "Wellcome", total: 22.10, currency: "HKD")
    }

    func test_TW_market_fisi_ondaliksiz() {
        check("zh_TW", """
            全聯福利中心
            統一編號: 12345678
            鮮乳 936ml 85
            吐司 45
            總計 130
            現金 200
            找零 70
            """, merchant: "全聯福利中心", total: 130.0, currency: "TWD")
    }

    func test_AZ_market_fisi_CEMI_ve_AZN() {
        check("az_AZ", """
            BRAVO SUPERMARKET
            VÖEN: 1234567891
            Süd 1L 2.10
            Çörək 0.70
            CƏMİ 2.80 AZN
            Nağd 5.00
            Qalıq 2.20
            ƏDV 18% 0.43
            """, merchant: "Bravo", total: 2.80, currency: "AZN")
    }

    func test_AZ_faturada_odenilecek_mebleg_manat_isareti() {
        check("az_AZ", """
            Araz Logistika MMC
            Hesab-faktura № 118
            Daşıma xidməti 1 000.00
            ƏDV 18% 180.00
            Ödəniləcək məbləğ 1 180.00 ₼
            """, merchant: "Araz Logistika", total: 1180.0, currency: "AZN")
    }

    // MARK: - Belirsiz para birimi işaretleri ve sayı biçimleri

    func test_kr_isareti_ulke_tercihine_gore_SEK_NOK_DKK_olur() {
        let text = "BUTIK\nVARA 10,00\nTOTALT 10,00 kr"
        XCTAssertEqual(scan("sv_SE", text).currencyCode, "SEK")
        XCTAssertEqual(scan("nb_NO", text).currencyCode, "NOK")
        XCTAssertEqual(scan("da_DK", text).currencyCode, "DKK")
    }

    func test_dolar_isareti_ulke_tercihine_gore_cozulur() {
        let text = "SHOP\nITEM 10.00\nTOTAL $10.00"
        let expected = [
            ("en_US", "USD"), ("en_CA", "CAD"), ("en_AU", "AUD"), ("en_NZ", "NZD"),
            ("en_SG", "SGD"), ("zh_HK", "HKD"), ("zh_TW", "TWD"), ("es_MX", "MXN"),
        ]
        for (identifier, code) in expected {
            XCTAssertEqual(scan(identifier, text).currencyCode, code, identifier)
        }
    }

    func test_yen_isareti_Cin_tercihinde_CNY_olur() {
        XCTAssertEqual(scan("zh_CN", "超市\n面包 6.80\n合计 ¥6.80").currencyCode, "CNY")
        XCTAssertEqual(scan("ja_JP", "ローソン\nパン ¥150\n合計 ¥150").currencyCode, "JPY")
    }

    func test_aksansiz_AFA_satiri_eski_Afgan_parasi_sanilmaz() {
        let result = scan("hu_HU", "TESCO\nKENYÉR 549\nÖSSZESEN 549 Ft\nAFA 27% 117")
        XCTAssertEqual(result.currencyCode, "HUF")
        XCTAssertEqual(result.totalAmount ?? .nan, 549.0, accuracy: 0.001)
    }

    func test_sayi_bicimleri() {
        XCTAssertEqual(parseReceiptAmount("1'234.50", fractionDigits: 2) ?? .nan, 1234.5, accuracy: 0.001)
        XCTAssertEqual(parseReceiptAmount("1’234.50", fractionDigits: 2) ?? .nan, 1234.5, accuracy: 0.001)
        XCTAssertEqual(parseReceiptAmount("1 234,56", fractionDigits: 2) ?? .nan, 1234.56, accuracy: 0.001)
        XCTAssertEqual(parseReceiptAmount("1\u{202F}234,56", fractionDigits: 2) ?? .nan, 1234.56, accuracy: 0.001)
        XCTAssertEqual(parseReceiptAmount("1\u{00A0}234,56", fractionDigits: 2) ?? .nan, 1234.56, accuracy: 0.001)
        XCTAssertEqual(parseReceiptAmount("1,23,456.00", fractionDigits: 2) ?? .nan, 123456.0, accuracy: 0.001)
        XCTAssertEqual(parseReceiptAmount("1,500", fractionDigits: 0) ?? .nan, 1500.0, accuracy: 0.001)
        XCTAssertEqual(parseReceiptAmount("12 700", fractionDigits: 2) ?? .nan, 12700.0, accuracy: 0.001)
    }

    func test_ulke_ve_dil_yazi_sistemi_secimi() {
        XCTAssertEqual(ReceiptScript.choose("tr", "JP", "JPY"), .japanese)
        XCTAssertEqual(ReceiptScript.choose("en", "KR", "KRW"), .korean)
        XCTAssertEqual(ReceiptScript.choose("en", "CN", "CNY"), .chinese)
        XCTAssertEqual(ReceiptScript.choose("en", "HK", "HKD"), .chinese)
        XCTAssertEqual(ReceiptScript.choose("en", "TW", "TWD"), .chinese)
        XCTAssertEqual(ReceiptScript.choose("en", "SG", "SGD"), .latin)
        XCTAssertEqual(ReceiptScript.choose("el", "GR", "EUR"), .latin)
        XCTAssertEqual(ReceiptScript.choose("tr", "AZ", "AZN"), .latin)
    }

    #if canImport(UIKit)
    func test_Vision_dilleri_ulke_dilini_one_alir() {
        let supported = ["en-US", "fr-FR", "it-IT", "de-DE", "es-ES", "pt-BR", "zh-Hans", "zh-Hant", "ja-JP", "ko-KR", "no-NO", "sv-SE"]
        XCTAssertEqual(ReceiptRecognizer.recognitionLanguages(.latin, country: .PORTUGAL, supported: supported).first, "pt-BR")
        XCTAssertEqual(ReceiptRecognizer.recognitionLanguages(.latin, country: .NORWAY, supported: supported).first, "no-NO")
        XCTAssertEqual(ReceiptRecognizer.recognitionLanguages(.chinese, country: .TAIWAN, supported: supported).first, "zh-Hant")
        // Yunanca Vision'da yok: listeden düşer, Latin dilleriyle okunur.
        XCTAssertFalse(ReceiptRecognizer.recognitionLanguages(.latin, country: .GREECE, supported: supported).contains { $0.hasPrefix("el") })
    }
    #endif
}
