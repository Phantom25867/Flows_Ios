import Foundation

/// Sesle söylenen harcama cümlesini ("Migros'ta 150 lira market alışverişi", "spent 12.50 on coffee")
/// tutar, başlık ve kategoriye ayırır (Android `VoiceExpenseParser` ile birebir). Saf Swift; Linux'ta test edilir.
///
/// Anahtar kelimeler arayüz diline göre seçilir; marka adları her dilde geçerlidir. Eşleşme kelime başına göre
/// yapılır ("marketten" → "market"), kısa kelimeler (≤3 harf) tam kelime olmalıdır. Japonca/Korece'de alt metin araması
/// kullanılır. Konumlar Android'deki gibi UTF-16 birimleriyle hesaplanır (NSString).
enum VoiceExpenseParser {
    /// `amountText` her zaman noktalı ondalıkla normalleşir ("1500", "12.50"); `currencyCode` söylenmediyse nil.
    struct Result: Equatable {
        let amountText: String?
        let title: String?
        let categoryId: String?
        let subCategoryId: String?
        var currencyCode: String? = nil
        /// Cümle bir gelir anlatıyorsa ("maaş yattı 30000") true; `categoryId` gelir kategorisidir.
        var isIncome = false
    }

    private struct IncomeRule {
        let categoryId: String
        let words: KeyValuePairs<String, [String]>
    }

    // Gelir sözcükleri tam kelime olarak eşleşir ("gelirken" gelir sayılmaz); çok kelimeli ifadeler bütün aranır.
    // Sıra önemlidir: kira geliri, kira giderinden önce yakalanır (Android INCOME_RULES ile aynı).
    private static let incomeRules: [IncomeRule] = [
        IncomeRule(categoryId: "inc_rental", words: [
            "tr": ["kira geliri", "kira gelirim", "kira geldi", "kirayı aldım", "kiracı ödedi"],
            "en": ["rental income", "rent received", "tenant paid"],
            "de": ["mieteinnahme", "mieteinnahmen", "miete erhalten"],
            "es": ["ingreso por alquiler", "alquiler cobrado"],
            "fr": ["revenu locatif", "revenus locatifs", "loyer reçu"],
            "it": ["affitto incassato", "reddito da affitto"],
            "pt": ["renda de aluguel", "aluguel recebido"],
            "pl": ["przychód z najmu", "czynsz otrzymany"],
            "ja": ["家賃収入"],
            "ko": ["임대 수입", "임대수입"],
            "zh": ["租金收入", "收到房租"],
            "nl": ["huurinkomsten", "huur ontvangen"],
        ]),
        IncomeRule(categoryId: "inc_salary", words: [
            "tr": ["maaş", "maaşım", "maaşı", "maaşımı", "maaşlar", "ikramiye", "ikramiyem", "prim", "primim"],
            "en": ["salary", "paycheck", "paycheque", "payday", "wage", "wages", "bonus"],
            "de": ["gehalt", "lohn", "bonus"],
            "es": ["salario", "sueldo", "nómina"],
            "fr": ["salaire", "paie"],
            "it": ["stipendio", "salario", "tredicesima"],
            "pt": ["salário", "ordenado", "bônus", "bónus"],
            "pl": ["pensja", "wypłata", "wynagrodzenie", "premia"],
            "ja": ["給料", "給与", "ボーナス"],
            "ko": ["월급", "급여", "보너스"],
            "zh": ["工资", "工資", "薪水", "奖金", "獎金", "发工资", "發工資"],
            "nl": ["salaris", "loon", "bonus"],
        ]),
        IncomeRule(categoryId: "inc_other", words: [
            "tr": ["gelir", "geliri", "gelirim", "kazandım", "kazanç", "harçlık", "para geldi", "para yattı"],
            "en": ["income", "earned", "got paid", "i received"],
            "de": ["einnahme", "einnahmen", "verdient", "einkommen"],
            "es": ["ingreso", "ingresos", "gané", "cobré"],
            "fr": ["revenu", "revenus", "gagné", "j'ai reçu"],
            "it": ["entrata", "entrate", "guadagnato", "incassato"],
            "pt": ["receita", "ganhei", "recebi"],
            "pl": ["przychód", "dochód", "zarobiłem", "zarobiłam"],
            "ja": ["収入"],
            "ko": ["수입"],
            "zh": ["收入", "赚了", "賺了"],
            "nl": ["inkomen", "inkomsten", "verdiend"],
        ]),
    ]

    private static let incomeSeparators = regex(#"[^\p{L}\p{N}']+"#)

    private static func hasCjk(_ word: String) -> Bool { word.unicodeScalars.contains { $0.value > 0x2E80 } }

    /// Söylenen cümlede gelir sözcüğü varsa gelir kategorisinin kimliği; yoksa nil.
    static func incomeCategory(_ lower: String, language: String) -> String? {
        let tokens = replacing(incomeSeparators, in: lower, with: " ").split(separator: " ")
        let joined = " " + tokens.joined(separator: " ") + " "
        func has(_ word: String) -> Bool { hasCjk(word) ? lower.contains(word) : joined.contains(" \(word) ") }
        for rule in incomeRules {
            let words = rule.words.first { $0.key == language }?.value ?? []
            if words.contains(where: has) { return rule.categoryId }
        }
        for rule in incomeRules {
            for (wordLanguage, words) in rule.words where wordLanguage != language {
                if words.contains(where: { ($0.count > 3 || hasCjk($0)) && has($0) }) { return rule.categoryId }
            }
        }
        return nil
    }

    private struct Rule {
        let subCategoryId: String
        /// Dil sırası korunur (Android mapOf sırası): yabancı dil taramasında ilk eşleşen kazanır.
        let keywords: KeyValuePairs<String, [String]>
        var brands: [String] = []
        /// Gündelik kelimeyle çakışan markalar: yalnızca hiçbir anahtar kelime eşleşmezse bakılır.
        var weakBrands: [String] = []

        init(_ subCategoryId: String, _ keywords: KeyValuePairs<String, [String]>, brands: [String] = [], weakBrands: [String] = []) {
            self.subCategoryId = subCategoryId
            self.keywords = keywords
            self.brands = brands
            self.weakBrands = weakBrands
        }

        var categoryId: String { subCategoryId.split(separator: "_").prefix(2).joined(separator: "_") }

        func words(for language: String) -> [String] {
            keywords.first { $0.key == language }?.value ?? []
        }
    }

    // Sıra önemlidir: ilk eşleşen kural kazanır (ör. yakıt, ısınma faturasından önce).
    private static let rules: [Rule] = [

        Rule(
            "exp_dining_online_food",
            [
                "tr": ["sipariş", "paket servis", "eve yemek"], "en": ["takeaway", "takeout", "food delivery"],
                "de": ["lieferung", "lieferdienst"], "fr": ["livraison"], "es": ["a domicilio", "pedido de comida"],
                "pt": ["delivery", "entrega de comida"], "it": ["consegna a domicilio"], "pl": ["dostawa jedzenia"],
                "ja": ["出前", "デリバリー"], "ko": ["배달"], "zh": ["外卖", "外賣", "点外卖", "點外賣", "送餐"],
                "nl": ["bezorging", "maaltijdbezorging", "afhaal"]
            ],
            brands: ["yemeksepeti", "getir yemek", "uber eats", "deliveroo", "glovo", "just eat", "ifood", "wolt", "doordash", "lieferando", "pyszne", "trendyol yemek"]
        ),
        Rule(
            "exp_dining_groceries",
            [
                "tr": ["market", "manav", "süpermarket", "bakkal", "kasap"], "en": ["grocery", "groceries", "supermarket"],
                "de": ["supermarkt", "lebensmittel", "einkauf"], "fr": ["courses", "supermarché", "épicerie"],
                "es": ["supermercado", "compra", "mercado"], "pt": ["mercado", "supermercado", "feira"],
                "it": ["spesa", "supermercato", "alimentari"], "pl": ["zakupy", "spożywcze", "sklep"],
                "ja": ["スーパー", "食料品", "買い物"], "ko": ["마트", "장보기", "슈퍼"], "zh": ["超市", "买菜", "買菜", "菜市场", "菜市場", "便利店", "杂货", "雜貨"],
                "nl": ["boodschappen", "supermarkt"]
            ],
            brands: ["migros", "bim", "a101", "şok market", "carrefour", "hakmar", "file market", "lidl", "aldi", "rewe", "edeka", "kaufland",
                "tesco", "sainsbury", "walmart", "costco", "kroger", "mercadona", "auchan", "leclerc", "intermarché", "esselunga", "conad",
                "biedronka", "żabka", "pão de açúcar", "continente", "pingo doce", "イオン", "이마트", "홈플러스"]
        ),
        Rule(
            "exp_dining_cafes",
            [
                "tr": ["kahve", "kafe"], "en": ["coffee", "cafe", "café"], "de": ["kaffee", "café"],
                "fr": ["café"], "es": ["café", "cafetería"], "pt": ["café", "cafeteria"],
                "it": ["caffè", "caffe"], "pl": ["kawa", "kawiarnia"], "ja": ["コーヒー", "カフェ"], "ko": ["커피", "카페"], "zh": ["咖啡", "奶茶"],
                "nl": ["koffie", "koffietentje"]
            ],
            brands: ["starbucks", "costa coffee", "tim hortons", "dunkin", "kahve dünyası", "espresso lab", "스타벅스", "ドトール"]
        ),
        Rule(
            "exp_dining_restaurants",
            [
                "tr": ["restoran", "lokanta", "yemek"], "en": ["restaurant", "dinner", "lunch", "breakfast"],
                "de": ["restaurant", "essen", "mittagessen", "abendessen"], "fr": ["restaurant", "dîner", "déjeuner"],
                "es": ["restaurante", "cena", "comida", "almuerzo"], "pt": ["restaurante", "jantar", "almoço"],
                "it": ["ristorante", "cena", "pranzo", "pizzeria"], "pl": ["restauracja", "obiad", "kolacja"],
                "ja": ["レストラン", "外食", "ランチ", "ディナー"], "ko": ["식당", "외식", "점심", "저녁"], "zh": ["餐厅", "餐廳", "饭店", "飯店", "吃饭", "吃飯", "喫飯", "午饭", "午飯", "晚饭", "晚飯", "早饭", "早飯", "午餐", "晚餐"],
                "nl": ["restaurant", "uit eten", "lunch", "diner"]
            ],
            brands: ["mcdonald", "burger king", "kfc", "domino", "pizza hut", "popeyes", "five guys"],
            weakBrands: ["subway"]
        ),
        Rule(
            "exp_dining_nightlife",
            [
                "tr": ["bar", "pub", "gece kulübü", "meyhane"], "en": ["bar", "pub", "nightclub", "club", "drinks"],
                "de": ["kneipe", "nachtclub", "bar"], "fr": ["boîte de nuit", "bar"], "es": ["discoteca", "bar", "copas"],
                "pt": ["balada", "boate", "bar"], "it": ["discoteca", "locale", "bar"], "pl": ["klub", "pub", "bar"],
                "ja": ["居酒屋", "バー", "クラブ"], "ko": ["술집", "바", "클럽"], "zh": ["酒吧", "夜店", "喝酒"],
                "nl": ["kroeg", "café", "bar", "club"]
            ]
        ),
        Rule(
            "exp_housing_rent_mortgage",
            [
                "tr": ["kira", "konut kredisi"], "en": ["rent", "mortgage"], "de": ["miete", "hypothek"],
                "fr": ["loyer", "hypothèque"], "es": ["alquiler", "hipoteca"], "pt": ["aluguel", "aluguer", "renda da casa"],
                "it": ["affitto", "mutuo"], "pl": ["czynsz", "wynajem"], "ja": ["家賃"], "ko": ["월세", "집세"], "zh": ["房租", "房贷", "房貸", "租金"],
                "nl": ["huur", "hypotheek"]
            ]
        ),
        Rule(
            "exp_housing_dues",
            [
                "tr": ["aidat"], "en": ["hoa", "condo fee"], "de": ["hausgeld", "nebenkosten"], "fr": ["charges de copropriété"],
                "es": ["comunidad"], "pt": ["condomínio", "condominio"], "it": ["condominio"], "pl": ["wspólnota"],
                "ja": ["管理費"], "ko": ["관리비"], "zh": ["物业费", "物業費", "管理费", "管理費"],
                "nl": ["vve", "servicekosten"]
            ]
        ),
        Rule(
            "exp_housing_electricity",
            [
                "tr": ["elektrik"], "en": ["electricity", "electric bill", "power bill"], "de": ["strom"],
                "fr": ["électricité"], "es": ["luz", "electricidad"], "pt": ["luz", "energia"],
                "it": ["luce", "elettricità"], "pl": ["prąd"], "ja": ["電気"], "ko": ["전기"], "zh": ["电费", "電費"],
                "nl": ["stroom", "elektriciteit"]
            ]
        ),
        Rule(
            "exp_housing_gas_heating",
            [
                "tr": ["doğalgaz", "dogalgaz", "ısınma"], "en": ["gas bill", "heating"], "de": ["gas", "heizung"],
                "fr": ["gaz", "chauffage"], "es": ["gas", "calefacción"], "pt": ["gás", "aquecimento"],
                "it": ["gas", "riscaldamento"], "pl": ["gaz", "ogrzewanie"], "ja": ["ガス"], "ko": ["가스", "난방"], "zh": ["燃气", "燃氣", "煤气", "煤氣", "暖气", "暖氣", "取暖"],
                "nl": ["gas", "verwarming"]
            ]
        ),
        Rule(
            "exp_transport_fuel_ev_charging",
            [
                "tr": ["benzin", "mazot", "akaryakıt", "yakıt", "şarj", "motorin"], "en": ["gas", "gasoline", "petrol", "fuel", "charging"],
                "de": ["tanken", "benzin", "diesel", "sprit"], "fr": ["essence", "carburant", "gazole"],
                "es": ["gasolina", "combustible", "gasóleo"], "pt": ["gasolina", "combustível", "gasóleo"],
                "it": ["benzina", "carburante", "gasolio"], "pl": ["paliwo", "benzyna", "tankowanie"],
                "ja": ["ガソリン", "給油"], "ko": ["주유", "기름값"], "zh": ["加油", "油费", "油費", "汽油", "充电", "充電"],
                "nl": ["tanken", "benzine", "diesel", "brandstof"]
            ],
            brands: ["opet", "petrol ofisi", "bp", "esso", "totalenergies", "aral", "repsol", "galp", "orlen", "chevron"],
            weakBrands: ["shell"]
        ),
        Rule(
            "exp_housing_water_waste",
            [
                "tr": ["su faturası", "su"], "en": ["water bill", "water"], "de": ["wasser"], "fr": ["eau"],
                "es": ["agua"], "pt": ["água", "agua"], "it": ["acqua"], "pl": ["woda"], "ja": ["水道"], "ko": ["수도"], "zh": ["水费", "水費"],
                "nl": ["waterrekening", "afval"]
            ]
        ),
        Rule(
            "exp_housing_internet_tv",
            [
                "tr": ["internet", "tv", "televizyon"], "en": ["internet", "wifi", "cable"], "de": ["internet", "wlan"],
                "fr": ["internet", "box"], "es": ["internet", "fibra"], "pt": ["internet"], "it": ["internet", "fibra"],
                "pl": ["internet"], "ja": ["インターネット", "ネット代"], "ko": ["인터넷"], "zh": ["宽带", "寬頻", "寬帶", "网费", "網費"],
                "nl": ["internet", "wifi"]
            ]
        ),
        Rule(
            "exp_housing_mobile_phone",
            [
                "tr": ["telefon faturası", "fatura", "hat"], "en": ["phone bill", "mobile bill"], "de": ["handy", "handyrechnung"],
                "fr": ["forfait", "téléphone"], "es": ["móvil", "teléfono"], "pt": ["celular", "telemóvel"],
                "it": ["telefono", "cellulare"], "pl": ["telefon", "abonament"], "ja": ["携帯", "スマホ代"], "ko": ["통신비", "휴대폰"], "zh": ["话费", "話費", "手机费", "手機費", "流量"],
                "nl": ["telefoon", "beltegoed"]
            ],
            brands: ["turkcell", "vodafone", "türk telekom", "verizon", "at&t", "t-mobile", "movistar"]
        ),
        Rule(
            "exp_housing_renovation_furniture",
            [
                "tr": ["mobilya", "tamirat", "tadilat"], "en": ["furniture", "renovation"], "de": ["möbel", "renovierung"],
                "fr": ["meubles", "travaux"], "es": ["muebles", "reforma"], "pt": ["móveis", "reforma"],
                "it": ["mobili", "ristrutturazione"], "pl": ["meble", "remont"], "ja": ["家具"], "ko": ["가구"], "zh": ["家具", "傢俱", "装修", "裝修"],
                "nl": ["meubels", "verbouwing", "klussen"]
            ],
            brands: ["ikea", "koçtaş", "bauhaus", "leroy merlin", "home depot"]
        ),
        Rule(
            "exp_transport_insurance_registration",
            [
                "tr": ["kasko", "trafik sigortası", "araç muayene", "araba sigortası"], "en": ["car insurance", "vehicle registration", "auto insurance"],
                "de": ["kfz-versicherung", "autoversicherung", "kfz-steuer"], "fr": ["assurance auto", "carte grise"],
                "es": ["seguro del coche", "seguro de coche", "itv"], "pt": ["seguro do carro", "seguro auto", "ipva"],
                "it": ["assicurazione auto", "bollo auto"], "pl": ["ubezpieczenie oc", "ubezpieczenie samochodu"],
                "ja": ["自動車保険", "車検"], "ko": ["자동차보험", "자동차 보험"], "zh": ["车险", "車險", "年检", "年檢"],
                "nl": ["autoverzekering", "wegenbelasting", "apk"]
            ]
        ),
        Rule(
            "exp_transport_loan_leasing",
            [
                "tr": ["araba kredisi", "araç kredisi", "leasing"], "en": ["car loan", "car lease", "auto loan", "leasing"],
                "de": ["autokredit", "leasing"], "fr": ["crédit auto", "leasing"], "es": ["préstamo del coche", "préstamo de coche", "leasing"],
                "pt": ["financiamento do carro", "financiamento do veículo", "leasing"], "it": ["prestito auto", "leasing"],
                "pl": ["kredyt samochodowy", "leasing"], "ja": ["自動車ローン"], "ko": ["자동차 대출", "자동차대출"], "zh": ["车贷", "車貸"],
                "nl": ["autolening", "lease"]
            ]
        ),
        Rule(
            "exp_transport_public_transit",
            [
                "tr": ["otobüs", "metro", "tramvay", "istanbulkart", "marmaray", "vapur", "dolmuş"], "en": ["bus", "subway", "metro", "train", "transit"],
                "de": ["bus", "bahn", "u-bahn", "fahrkarte"], "fr": ["bus", "métro", "train"], "es": ["autobús", "metro", "tren"],
                "pt": ["ônibus", "autocarro", "metrô", "metro", "trem", "comboio"], "it": ["autobus", "metro", "treno"],
                "pl": ["autobus", "metro", "tramwaj", "pociąg"], "ja": ["電車", "バス", "地下鉄", "交通費"], "ko": ["버스", "지하철", "교통비"], "zh": ["地铁", "地鐵", "公交", "火车票", "火車票", "高铁", "高鐵"],
                "nl": ["trein", "bus", "metro", "tram"]
            ]
        ),
        Rule(
            "exp_transport_taxi_rideshare",
            [
                "tr": ["taksi"], "en": ["taxi", "cab"], "de": ["taxi"], "fr": ["taxi"], "es": ["taxi"],
                "pt": ["táxi", "taxi"], "it": ["taxi"], "pl": ["taksówka"], "ja": ["タクシー"], "ko": ["택시"], "zh": ["打车", "打車", "出租车", "計程車", "出租車", "的士", "滴滴"],
                "nl": ["taxi"]
            ],
            brands: ["uber", "lyft", "cabify", "bitaksi", "martı", "freenow"],
            weakBrands: ["bolt"]
        ),
        Rule(
            "exp_transport_parking_tolls",
            [
                "tr": ["otopark", "köprü", "hgs", "ogs", "otoyol"], "en": ["parking", "toll"], "de": ["parken", "parkhaus", "maut"],
                "fr": ["parking", "péage"], "es": ["parking", "aparcamiento", "peaje"], "pt": ["estacionamento", "pedágio", "portagem"],
                "it": ["parcheggio", "pedaggio"], "pl": ["parking", "parkowanie"], "ja": ["駐車", "高速代"], "ko": ["주차", "통행료"], "zh": ["停车", "停車", "过路费", "過路費"],
                "nl": ["parkeren", "tol"]
            ]
        ),
        Rule(
            "exp_transport_maintenance_repair",
            [
                "tr": ["oto servis", "araba bakım", "lastik", "tamir"], "en": ["car repair", "mechanic", "oil change", "tires"],
                "de": ["werkstatt", "reparatur", "reifen"], "fr": ["garage", "réparation", "pneus"], "es": ["taller", "mecánico", "neumáticos"],
                "pt": ["oficina", "mecânico", "pneus"], "it": ["officina", "meccanico", "gomme"], "pl": ["mechanik", "warsztat", "opony"],
                "ja": ["車検", "修理"], "ko": ["정비", "수리"], "zh": ["保养", "保養", "修车", "修車"],
                "nl": ["garage", "onderhoud", "reparatie"]
            ]
        ),
        Rule(
            "exp_shopping_apparel_footwear",
            [
                "tr": ["giyim", "kıyafet", "ayakkabı", "elbise", "mont"], "en": ["clothes", "clothing", "shoes", "jacket", "boots", "sneakers", "trainers"],
                "de": ["kleidung", "schuhe"], "fr": ["vêtements", "chaussures"], "es": ["ropa", "zapatos"],
                "pt": ["roupa", "roupas", "sapatos"], "it": ["vestiti", "scarpe", "abbigliamento"], "pl": ["ubrania", "buty"],
                "ja": ["服", "靴"], "ko": ["옷", "신발"], "zh": ["衣服", "鞋子", "鞋"],
                "nl": ["kleding", "schoenen"]
            ],
            brands: ["zara", "h&m", "lc waikiki", "defacto", "koton", "boyner", "uniqlo", "primark", "nike", "adidas"],
            weakBrands: ["mavi"]
        ),
        Rule(
            "exp_shopping_electronics_software",
            [
                "tr": ["elektronik", "bilgisayar", "kulaklık"], "en": ["electronics", "laptop", "computer", "headphones"],
                "de": ["elektronik", "laptop", "computer"], "fr": ["électronique", "ordinateur"], "es": ["electrónica", "ordenador", "portátil"],
                "pt": ["eletrônicos", "computador"], "it": ["elettronica", "computer"], "pl": ["elektronika", "laptop", "komputer"],
                "ja": ["家電", "パソコン"], "ko": ["전자제품", "노트북"], "zh": ["电脑", "電腦", "手机", "手機", "耳机", "耳機", "电器", "電器"],
                "nl": ["laptop", "elektronica"]
            ],
            brands: ["media markt", "mediamarkt", "teknosa", "vatan", "best buy", "fnac", "apple store", "saturn"]
        ),
        Rule(
            "exp_shopping_cosmetics_personal_care",
            [
                "tr": ["kozmetik", "parfüm", "makyaj"], "en": ["cosmetics", "makeup", "perfume", "skincare"], "de": ["kosmetik", "drogerie", "parfum"],
                "fr": ["cosmétiques", "maquillage", "parfum"], "es": ["cosméticos", "maquillaje", "perfume"], "pt": ["cosméticos", "maquiagem", "perfume"],
                "it": ["cosmetici", "trucco", "profumo"], "pl": ["kosmetyki", "perfumy"], "ja": ["化粧品"], "ko": ["화장품"], "zh": ["化妆品", "化妝品", "护肤", "護膚", "香水"],
                "nl": ["cosmetica", "make-up", "parfum"]
            ],
            brands: ["rossmann", "watsons", "sephora", "douglas", "dm drogerie", "올리브영"],
            weakBrands: ["gratis"]
        ),
        Rule(
            "exp_shopping_hair_salon",
            [
                "tr": ["kuaför", "berber"], "en": ["haircut", "barber", "hair salon"], "de": ["friseur"], "fr": ["coiffeur"],
                "es": ["peluquería", "barbero"], "pt": ["cabeleireiro", "barbeiro"], "it": ["parrucchiere", "barbiere"],
                "pl": ["fryzjer"], "ja": ["美容院", "床屋"], "ko": ["미용실"], "zh": ["理发", "理髮", "美发", "美髮", "剪头发", "剪頭髮"],
                "nl": ["kapper"]
            ]
        ),
        Rule(
            "exp_subscriptions_streaming_media",
            [:],
            brands: ["netflix", "spotify", "youtube", "disney", "prime video", "hbo", "apple music", "apple tv", "deezer", "exxen", "blutv"]
        ),
        Rule(
            "exp_subscriptions_cloud_productivity",
            [:],
            brands: ["icloud", "google one", "chatgpt", "claude", "dropbox", "microsoft 365", "office 365", "notion", "adobe"]
        ),
        Rule(
            "exp_subscriptions_memberships",
            [
                "tr": ["üyelik", "abonelik"], "en": ["membership", "subscription"], "de": ["abo", "abonnement", "mitgliedschaft"],
                "fr": ["abonnement"], "es": ["suscripción", "membresía"], "pt": ["assinatura"], "it": ["abbonamento"],
                "pl": ["subskrypcja"], "ja": ["サブスク", "会費"], "ko": ["구독", "멤버십"], "zh": ["会员", "會員", "会费", "會費"],
                "nl": ["lidmaatschap", "contributie"]
            ]
        ),
        Rule(
            "exp_health_pharmacy_medicine",
            [
                "tr": ["eczane", "ilaç"], "en": ["pharmacy", "medicine", "drugstore"], "de": ["apotheke", "medikament"],
                "fr": ["pharmacie", "médicament"], "es": ["farmacia", "medicamento"], "pt": ["farmácia", "remédio", "medicamento"],
                "it": ["farmacia", "medicina"], "pl": ["apteka", "leki"], "ja": ["薬局", "薬"], "ko": ["약국", "약"], "zh": ["药店", "藥店", "买药", "買藥"],
                "nl": ["apotheek", "medicijnen"]
            ]
        ),
        Rule(
            "exp_health_doctor_dentist",
            [
                "tr": ["doktor", "hastane", "diş", "muayene"], "en": ["doctor", "hospital", "dentist", "clinic"],
                "de": ["arzt", "zahnarzt", "krankenhaus"], "fr": ["médecin", "docteur", "dentiste", "hôpital"],
                "es": ["médico", "doctor", "dentista", "hospital"], "pt": ["médico", "dentista", "hospital", "consulta"],
                "it": ["medico", "dentista", "ospedale"], "pl": ["lekarz", "dentysta", "szpital"], "ja": ["病院", "歯医者"], "ko": ["병원", "치과"], "zh": ["医院", "醫院", "看病", "牙医", "牙醫"],
                "nl": ["huisarts", "tandarts", "ziekenhuis", "dokter"]
            ]
        ),
        Rule(
            "exp_health_sports_fitness",
            [
                "tr": ["spor salonu", "fitness", "spor"], "en": ["gym", "fitness"], "de": ["fitnessstudio", "sport"],
                "fr": ["salle de sport", "sport"], "es": ["gimnasio"], "pt": ["academia", "ginásio"], "it": ["palestra"],
                "pl": ["siłownia"], "ja": ["ジム"], "ko": ["헬스장"], "zh": ["健身", "健身房"],
                "nl": ["sportschool", "fitness"]
            ]
        ),
        Rule(
            "exp_health_eyewear_medical_devices",
            [
                "tr": ["gözlük", "lens"], "en": ["glasses", "contact lenses", "optician"], "de": ["brille", "kontaktlinsen"],
                "fr": ["lunettes"], "es": ["gafas", "lentillas"], "pt": ["óculos"], "it": ["occhiali"],
                "pl": ["okulary"], "ja": ["眼鏡", "メガネ"], "ko": ["안경"], "zh": ["眼镜", "眼鏡"],
                "nl": ["bril", "lenzen"]
            ]
        ),
        Rule(
            "exp_lifestyle_flights_lodging",
            [
                "tr": ["uçak", "otel", "tatil", "uçuş"], "en": ["flight", "hotel", "vacation", "holiday"], "de": ["flug", "hotel", "urlaub"],
                "fr": ["vol", "hôtel", "vacances"], "es": ["vuelo", "hotel", "vacaciones"], "pt": ["voo", "hotel", "férias"],
                "it": ["volo", "hotel", "vacanza"], "pl": ["lot", "hotel", "wakacje"], "ja": ["航空券", "ホテル", "旅行"], "ko": ["항공권", "호텔", "여행"], "zh": ["机票", "機票", "酒店", "旅游", "旅遊", "住宿"],
                "nl": ["vlucht", "hotel", "vakantie"]
            ],
            brands: ["airbnb", "booking", "pegasus", "thy", "ryanair", "easyjet", "lufthansa", "expedia"]
        ),
        Rule(
            "exp_lifestyle_cinema_concert_events",
            [
                "tr": ["sinema", "konser", "bilet", "tiyatro"], "en": ["movie", "cinema", "concert", "ticket", "theater"],
                "de": ["kino", "konzert", "theater"], "fr": ["cinéma", "concert", "théâtre"], "es": ["cine", "concierto", "entradas", "teatro"],
                "pt": ["cinema", "show", "ingresso", "teatro"], "it": ["cinema", "concerto", "biglietto", "teatro"],
                "pl": ["kino", "koncert", "bilet", "teatr"], "ja": ["映画", "コンサート"], "ko": ["영화", "콘서트"], "zh": ["电影", "電影", "演唱会", "演唱會", "门票", "門票"],
                "nl": ["bioscoop", "concert", "kaartje", "theater"]
            ]
        ),
        Rule(
            "exp_lifestyle_hobbies_games",
            [
                "tr": ["oyun", "hobi"], "en": ["game", "hobby"], "de": ["spiel", "hobby"], "fr": ["jeu", "loisir"],
                "es": ["juego", "hobby"], "pt": ["jogo"], "it": ["gioco", "hobby"], "pl": ["gra", "hobby"],
                "ja": ["ゲーム", "趣味"], "ko": ["게임", "취미"], "zh": ["游戏", "遊戲", "爱好", "愛好"],
                "nl": ["hobby", "game"]
            ],
            brands: ["playstation", "xbox", "nintendo"],
            weakBrands: ["steam"]
        ),
        Rule(
            "exp_lifestyle_books_publications",
            [
                "tr": ["kitap", "dergi"], "en": ["book", "books", "magazine"], "de": ["buch", "bücher", "zeitschrift"],
                "fr": ["livre", "magazine"], "es": ["libro", "revista"], "pt": ["livro", "revista"], "it": ["libro", "rivista"],
                "pl": ["książka", "czasopismo"], "ja": ["本", "雑誌"], "ko": ["책", "잡지"], "zh": ["买书", "買書", "杂志", "雜誌", "书店", "書店"],
                "nl": ["boek", "tijdschrift"]
            ]
        ),
        Rule(
            "exp_finance_taxes_fees",
            [
                "tr": ["vergi", "harç", "ceza"], "en": ["tax", "taxes", "fine"], "de": ["steuer", "gebühr", "bußgeld"],
                "fr": ["impôt", "taxe", "amende"], "es": ["impuesto", "multa"], "pt": ["imposto", "multa"], "it": ["tasse", "multa"],
                "pl": ["podatek", "mandat"], "ja": ["税金"], "ko": ["세금"], "zh": ["税", "稅", "罚款", "罰款"],
                "nl": ["belasting", "boete"]
            ]
        ),
        Rule(
            "exp_finance_debt_loan_payments",
            [
                "tr": ["kredi", "taksit", "borç"], "en": ["loan", "installment", "debt"], "de": ["kredit", "rate", "schulden"],
                "fr": ["crédit", "prêt", "mensualité"], "es": ["préstamo", "cuota", "deuda"], "pt": ["empréstimo", "parcela", "dívida", "prestação"],
                "it": ["prestito", "rata", "debito"], "pl": ["rata", "pożyczka", "kredyt"], "ja": ["ローン", "返済"], "ko": ["대출", "할부"], "zh": ["还款", "還款", "贷款", "貸款", "还钱", "還錢"],
                "nl": ["aflossing", "lening"]
            ]
        ),
        Rule(
            "exp_finance_bank_fees_interest",
            [
                "tr": ["banka masrafı", "komisyon", "faiz", "hesap işletim"], "en": ["bank fee", "atm fee", "interest", "overdraft"],
                "de": ["bankgebühr", "kontogebühr", "zinsen"], "fr": ["frais bancaires", "agios", "intérêts"],
                "es": ["comisión bancaria", "comisión", "intereses"], "pt": ["tarifa bancária", "juros", "anuidade"],
                "it": ["commissioni", "interessi", "canone conto"], "pl": ["opłata bankowa", "prowizja", "odsetki"],
                "ja": ["手数料", "利息"], "ko": ["수수료", "이자"], "zh": ["手续费", "手續費", "利息"],
                "nl": ["bankkosten", "rente"]
            ]
        ),
        Rule(
            "exp_finance_investments_savings",
            [
                "tr": ["yatırım", "birikim", "tasarruf"], "en": ["investment", "savings"], "de": ["investition", "sparen", "sparplan"],
                "fr": ["investissement", "épargne"], "es": ["inversión", "ahorro"], "pt": ["investimento", "poupança"],
                "it": ["investimento", "risparmio"], "pl": ["inwestycja", "oszczędności"], "ja": ["投資", "貯金"], "ko": ["투자", "저축"], "zh": ["投资", "投資", "存钱", "存錢"],
                "nl": ["beleggen", "sparen"]
            ]
        ),
        Rule(
            "exp_finance_insurance",
            [
                "tr": ["sigorta"], "en": ["insurance"], "de": ["versicherung"], "fr": ["assurance"],
                "es": ["seguro"], "pt": ["seguro"], "it": ["assicurazione"], "pl": ["ubezpieczenie"],
                "ja": ["保険"], "ko": ["보험"], "zh": ["保险", "保險"],
                "nl": ["verzekering"]
            ]
        ),
        Rule(
            "exp_family_education_courses",
            [
                "tr": ["okul", "kurs", "eğitim", "dershane"], "en": ["school", "course", "tuition"], "de": ["schule", "kurs", "studium"],
                "fr": ["école", "cours", "formation"], "es": ["colegio", "escuela", "curso", "matrícula"], "pt": ["escola", "curso", "faculdade"],
                "it": ["scuola", "corso", "università"], "pl": ["szkoła", "kurs", "studia"], "ja": ["学費", "塾"], "ko": ["학원", "학비"], "zh": ["学费", "學費", "培训", "培訓", "补习", "補習"],
                "nl": ["school", "cursus", "collegegeld"]
            ]
        ),
        Rule(
            "exp_family_child_care",
            [
                "tr": ["kreş", "bakıcı", "bebek bezi"], "en": ["daycare", "babysitter", "diapers"], "de": ["kita", "babysitter", "windeln"],
                "fr": ["crèche", "nounou", "couches"], "es": ["guardería", "pañales"], "pt": ["creche", "fraldas"],
                "it": ["asilo nido", "pannolini"], "pl": ["żłobek", "przedszkole", "pieluchy"], "ja": ["保育園", "おむつ"], "ko": ["어린이집", "기저귀"], "zh": ["幼儿园", "幼兒園", "托儿所", "託兒所", "尿布", "纸尿裤", "紙尿褲"],
                "nl": ["kinderopvang", "luiers", "crèche"]
            ]
        ),
        Rule(
            "exp_family_pets_vet",
            [
                "tr": ["kedi", "köpek", "veteriner", "mama"], "en": ["vet", "pet", "dog", "cat"], "de": ["tierarzt", "hund", "katze"],
                "fr": ["vétérinaire", "chien", "chat"], "es": ["veterinario", "perro", "gato"], "pt": ["veterinário", "cachorro", "cão", "gato"],
                "it": ["veterinario", "cane", "gatto"], "pl": ["weterynarz", "pies", "kot"], "ja": ["ペット", "動物病院"], "ko": ["동물병원", "반려동물"], "zh": ["宠物", "寵物", "猫粮", "貓糧", "狗粮", "狗糧"],
                "nl": ["dierenarts", "hond", "kat"]
            ]
        ),
        Rule(
            "exp_family_gifts_donations",
            [
                "tr": ["hediye", "bağış"], "en": ["gift", "donation", "present"], "de": ["geschenk", "spende"],
                "fr": ["cadeau", "don"], "es": ["regalo", "donación"], "pt": ["presente", "doação"], "it": ["regalo", "donazione"],
                "pl": ["prezent", "darowizna"], "ja": ["プレゼント", "寄付"], "ko": ["선물", "기부"], "zh": ["礼物", "禮物", "红包", "紅包", "捐款"],
                "nl": ["cadeau", "donatie"]
            ]
        )
    
    ]

    /// Başlığa alınmayacak dolgu kelimeleri (fiiller, para birimi adları, edatlar).
    private static let stopWords: [String: Set<String>] = [

        "tr": ["bugün", "dün", "yarın", "aldım", "al", "ödeme", "ödedim", "harcadım", "harca", "verdim", "ver", "tuttum", "tut",
            "gittim", "git", "için", "ile", "ve", "bir", "bu", "şu", "o", "tane", "adet", "paket", "kutu", "tl", "lira", "türk",
            "dolar", "euro", "avro", "kuruş", "sent", "ödedik", "harcadık", "yaptım", "da", "de", "ta", "te"],
        "en": ["today", "yesterday", "spent", "spend", "paid", "pay", "bought", "buy", "for", "on", "at", "in", "the", "a", "an",
            "and", "my", "of", "to", "dollars", "dollar", "bucks", "euros", "euro", "pounds", "pound", "cents", "i", "we", "with"],
        "de": ["heute", "gestern", "ausgegeben", "bezahlt", "gekauft", "für", "bei", "im", "in", "am", "der", "die", "das", "ein",
            "eine", "und", "mit", "euro", "cent", "dollar", "franken", "ich", "habe", "zum", "zur"],
        "fr": ["aujourd'hui", "hier", "dépensé", "payé", "acheté", "pour", "chez", "au", "à", "le", "la", "les", "un", "une", "et",
            "de", "du", "des", "euros", "euro", "centimes", "dollars", "j'ai", "en"],
        "es": ["hoy", "ayer", "gasté", "pagué", "compré", "para", "en", "el", "la", "los", "las", "un", "una", "y", "de", "del",
            "euros", "euro", "pesos", "dólares", "céntimos", "con", "por"],
        "pt": ["hoje", "ontem", "gastei", "paguei", "comprei", "para", "no", "na", "em", "o", "a", "os", "as", "um", "uma", "e",
            "de", "do", "da", "reais", "real", "euros", "euro", "centavos", "com"],
        "it": ["oggi", "ieri", "speso", "pagato", "comprato", "per", "al", "alla", "in", "il", "lo", "la", "i", "gli", "le", "un",
            "una", "e", "di", "del", "della", "euro", "centesimi", "ho", "con"],
        "pl": ["dzisiaj", "dziś", "wczoraj", "wydałem", "wydałam", "zapłaciłem", "zapłaciłam", "kupiłem", "kupiłam", "za", "w", "na",
            "do", "i", "z", "złotych", "złote", "zł", "groszy", "euro"],
        "ja": ["円", "で", "に", "を", "の", "は", "今日", "昨日", "払った", "買った"],
        "ko": ["원", "에서", "에", "을", "를", "의", "은", "는", "오늘", "어제"],
        "zh": ["花了", "买了", "買了", "付了", "用了", "今天", "昨天", "人民币", "人民幣", "在", "块", "塊", "元", "的", "了"],
        "nl": ["vandaag", "gisteren", "uitgegeven", "betaald", "gekocht", "voor", "bij", "in", "op", "de", "het", "een",
            "en", "met", "euro", "cent", "ik", "heb", "aan", "van", "we", "hebben"]
    ]

    /// Ondalık ayracı nokta olan diller; diğerlerinde virgüldür ("1.500" = binlik, "1,5" = ondalık).
    private static let dotDecimalLanguages: Set<String> = ["en", "ja", "ko", "zh"]

    private static func regex(_ pattern: String) -> NSRegularExpression {
        try! NSRegularExpression(pattern: pattern)
    }

    // Sayı: "1 500,50" (bölünmez boşluklu binlik) veya "1.500,50"; harfe bitişik rakamlar (A101) sayı değildir.
    // Düz boşluklu binlik ("1 500") bilerek desteklenmez: "microsoft 365 150 lira" gibi cümlelerde iki ayrı sayıdır.
    private static let numberToken = regex(#"(?<![\p{Latin}0-9])(?:[0-9]{1,3}(?:[\u00A0\u202F][0-9]{3})+(?:[.,][0-9]{1,2})?|[0-9]+(?:[.,][0-9]+)*)"#)
    private static let anyDigits = regex(#"[0-9]+(?:[.,][0-9]+)*"#)
    /// Büyük ve küçük birim arasındaki bağlaç: it/pt "e", pl "i", es "y", fr "et", de "und", en "and", tr "ve".
    private static let minorConnector = regex(#"^\s+(?:e|i|y|et|und|and|ve|en)(?=\s)"#)
    private static let smallNumber = regex(#"(?<![\p{Latin}0-9])[0-9]{1,2}(?![0-9.,])"#)
    private static let minorUnit = regex(#"(?<!\p{Latin})(?:kuruş|cents?|centimes?|céntimos?|centavos?|centesimi|groszy|grosze|grosz|pence|penny|pennies|pfennig)(?!\p{L})|센트|セント"#)

    private struct CurrencyTerm {
        let codes: [String]
        let regex: NSRegularExpression

        init(_ text: String, _ codes: String..., exact: Bool = false) {
            self.codes = codes
            let isLatinWord = text.unicodeScalars.allSatisfy { $0.properties.isAlphabetic && VoiceExpenseParser.isLatin($0) }
            let escaped = NSRegularExpression.escapedPattern(for: text)
            let pattern: String
            if isLatinWord && exact {
                pattern = #"(?<!\p{Latin})"# + escaped + #"(?!\p{L})"#
            } else if isLatinWord {
                pattern = #"(?<!\p{Latin})"# + escaped + #"\p{L}{0,3}(?!\p{L})"#
            } else {
                pattern = escaped
            }
            regex = try! NSRegularExpression(pattern: pattern)
        }
    }

    // Genel adlar (dolar, kron, yuan) birden çok para birimini kapsar: ana para birimi o ailedeyse o seçilir.
    private static let currencyTerms: [CurrencyTerm] = {
        typealias T = CurrencyTerm
        let dollars = ["USD", "CAD", "AUD", "NZD", "HKD", "SGD", "TWD"]
        func d(_ text: String) -> T { T(text, dollars[0], dollars[1], dollars[2], dollars[3], dollars[4], dollars[5], dollars[6]) }
        // Ana para birimi bunlardansa "元" / "块" onu gösterir (Çin, Tayvan, Hong Kong, Makao).
        func y(_ text: String) -> T { T(text, "CNY", "TWD", "HKD", "MOP") }
        return [
            T("₺", "TRY"), T("tl", "TRY", exact: true), T("lira", "TRY"), T("try", "TRY", exact: true),
            T("us$", "USD"), T("r$", "BRL"), T("nz$", "NZD"), T("mx$", "MXN"), T("hk$", "HKD"), T("c$", "CAD"), T("a$", "AUD"), T("s$", "SGD"),
            T("$", "USD", "CAD", "AUD", "NZD", "HKD", "SGD", "TWD", "MXN", "ARS", "CLP", "COP"), d("dolar"), d("dollar"), d("dólar"), T("buck", "USD"), T("usd", "USD", exact: true), d("ドル"), d("달러"),
            T("€", "EUR"), T("euro", "EUR"), T("avro", "EUR"), T("eur", "EUR", exact: true), T("ユーロ", "EUR"), T("유로", "EUR"),
            T("£", "GBP"), T("pound", "GBP"), T("sterlin", "GBP"), T("sterling", "GBP"), T("quid", "GBP", exact: true), T("gbp", "GBP", exact: true),
            T("funt", "GBP"), T("pfund", "GBP"), T("libra", "GBP"), T("esterlina", "GBP"), T("ポンド", "GBP"), T("파운드", "GBP"),
            T("¥", "JPY", "CNY"), T("yen", "JPY"), T("jen", "JPY"), T("iene", "JPY"), T("jpy", "JPY", exact: true), T("円", "JPY"), T("엔", "JPY"),
            T("₩", "KRW"), T("won", "KRW"), T("krw", "KRW", exact: true), T("원", "KRW"),
            T("chf", "CHF", exact: true), T("frank", "CHF"), T("franc", "CHF", exact: true), T("francs", "CHF", exact: true), T("franco", "CHF", exact: true),
            T("francos", "CHF", exact: true), T("franken", "CHF", exact: true),
            T("zł", "PLN", exact: true), T("zloty", "PLN"), T("złoty", "PLN"), T("złot", "PLN"), T("zlot", "PLN"), T("pln", "PLN", exact: true),
            T("reais", "BRL", exact: true), T("real", "BRL", exact: true), T("brl", "BRL", exact: true),
            T("peso", "MXN", "ARS", "CLP", "COP", "PHP"), T("mxn", "MXN", exact: true), T("ars", "ARS", exact: true), T("clp", "CLP", exact: true),
            T("cad", "CAD", exact: true), T("aud", "AUD", exact: true), T("nzd", "NZD", exact: true), T("sgd", "SGD", exact: true), T("hkd", "HKD", exact: true),
            T("kč", "CZK", exact: true), T("koruna", "CZK"), T("czk", "CZK", exact: true), T("forint", "HUF"), T("huf", "HUF", exact: true),
            T("kron", "SEK", "NOK", "DKK"), T("sek", "SEK", exact: true), T("nok", "NOK", exact: true), T("dkk", "DKK", exact: true),
            // "rupiah", "rupi"den önce gelmeli: eşit uzunluktaki eşleşmede listede önce gelen kalır.
            T("rupiah", "IDR"), T("idr", "IDR", exact: true), T("rp", "IDR", exact: true),
            T("₹", "INR"), T("rupee", "INR"), T("rupi", "INR"), T("inr", "INR", exact: true),
            T("yuan", "CNY"), T("rmb", "CNY", exact: true), T("cny", "CNY", exact: true), y("元"), y("块"), y("塊"),
            T("美元", "USD"), T("美金", "USD"), T("欧元", "EUR"), T("歐元", "EUR"), T("英镑", "GBP"), T("英鎊", "GBP"),
            T("日元", "JPY"), T("韩元", "KRW"), T("韓元", "KRW"), T("港币", "HKD"), T("港幣", "HKD"), T("港元", "HKD"),
            T("新台币", "TWD"), T("新臺幣", "TWD"), T("台币", "TWD"), T("臺幣", "TWD"), T("澳门币", "MOP"), T("澳門幣", "MOP"),
            T("人民币", "CNY"), T("人民幣", "CNY"),
            T("rand", "ZAR"), T("zar", "ZAR", exact: true), T("₼", "AZN"), T("manat", "AZN"), T("azn", "AZN", exact: true),
            T("lei", "RON", exact: true), T("ron", "RON", exact: true),
            T("₪", "ILS"), T("shekel", "ILS"), T("şekel", "ILS"), T("ils", "ILS", exact: true),
            T("฿", "THB"), T("baht", "THB"), T("thb", "THB", exact: true), T("ringgit", "MYR"), T("myr", "MYR", exact: true),
            T("₱", "PHP"), T("dirham", "AED"), T("dirhem", "AED"), T("aed", "AED", exact: true),
            T("riyal", "SAR"), T("sar", "SAR", exact: true), T("soles", "PEN", exact: true),
            T("₸", "KZT"), T("tenge", "KZT"), T("kzt", "KZT", exact: true),
            T("₴", "UAH"), T("hryvnia", "UAH"), T("grivna", "UAH"), T("uah", "UAH", exact: true),
            T("₾", "GEL"), T("lari", "GEL", exact: true), T("pataca", "MOP"),
        ]
    }()

    // MARK: Karakter yardımcıları (UTF-16 birimi üzerinde, Kotlin Char karşılığı)

    fileprivate static func isLatin(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x41...0x5A, 0x61...0x7A, 0xAA, 0xBA, 0xC0...0xD6, 0xD8...0xF6, 0xF8...0x24F, 0x1E00...0x1EFF, 0x2C60...0x2C7F, 0xA720...0xA7FF, 0xFF21...0xFF3A, 0xFF41...0xFF5A:
            return true
        default:
            return false
        }
    }

    private static func scalar(_ unit: unichar) -> Unicode.Scalar? { Unicode.Scalar(UInt32(unit)) }

    private static func isLetterOrDigit(_ unit: unichar) -> Bool {
        // Vekil çiftleri (emoji vb.) harf sayılmaz; Kotlin Char.isLetterOrDigit ile aynı.
        guard let s = scalar(unit) else { return false }
        return s.properties.isAlphabetic || s.properties.numericType == .decimal || CharacterSet.letters.contains(s)
    }

    private static func isWhitespace(_ unit: unichar) -> Bool {
        guard let s = scalar(unit) else { return false }
        return s.properties.isWhitespace
    }

    private static func isCjkScalar(_ s: Unicode.Scalar) -> Bool {
        switch s.value {
        case 0x3040...0x309F, 0x30A0...0x30FF, 0x31F0...0x31FF, 0xFF66...0xFF9F,   // Hiragana, Katakana
             0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF, 0x2E80...0x2FDF, 0x3005, 0x3007, // Han
             0x1100...0x11FF, 0x3130...0x318F, 0xAC00...0xD7AF:                       // Hangul
            return true
        default:
            return false
        }
    }

    /// Her UTF-16 birimini tek birime küçültür (uzunluk korunur; Kotlin `lowercaseChar`).
    private static func flatLowercase(_ text: String) -> NSString {
        let units = Array(text.utf16).map { unit -> unichar in
            guard let s = scalar(unit) else { return unit }
            let lowered = s.properties.lowercaseMapping.unicodeScalars
            guard let first = lowered.first, first.value <= 0xFFFF else { return unit }
            return unichar(first.value)
        }
        return NSString(characters: units, length: units.count)
    }

    // MARK: Para birimi

    private struct Mention {
        let start: Int
        let end: Int
        let codes: [String]
    }

    private static func currencyMentions(_ flat: NSString) -> [Mention] {
        let range = NSRange(location: 0, length: flat.length)
        let all = currencyTerms.flatMap { term in
            term.regex.matches(in: flat as String, range: range).map { Mention(start: $0.range.location, end: NSMaxRange($0.range), codes: term.codes) }
        }
        // Çakışmalarda en uzun eşleşme kalır ("r$" varken "$" atılır).
        var kept: [Mention] = []
        let sorted = all.enumerated().sorted { lhs, rhs in
            if lhs.element.start != rhs.element.start { return lhs.element.start < rhs.element.start }
            let l = lhs.element.end - lhs.element.start, r = rhs.element.end - rhs.element.start
            if l != r { return l > r }
            return lhs.offset < rhs.offset
        }.map(\.element)
        for mention in sorted where !kept.contains(where: { mention.start < $0.end && $0.start < mention.end }) {
            kept.append(mention)
        }
        return kept
    }

    private static func resolveCurrency(_ codes: [String], mainCurrencyCode: String?) -> String {
        if let main = mainCurrencyCode?.uppercased(), codes.contains(main) { return main }
        return codes[0]
    }

    // MARK: Tutar

    /// Söylenen sayıyı noktalı ondalığa çevirir. Tek ayraç ve 3 haneli kuyruk ("1.500", "1,500") ise
    /// ayraç dilin ondalık ayracıysa ondalık, değilse binliktir.
    static func normalizeNumber(_ raw: String, language: String) -> String? {
        let t = raw.replacingOccurrences(of: "\u{00A0}", with: "").replacingOccurrences(of: "\u{202F}", with: "")
        guard let first = t.first, first.isASCII, first.isNumber else { return nil }
        let decimalSep: Character = dotDecimalLanguages.contains(language) ? "." : ","
        let hasDot = t.contains(".")
        let hasComma = t.contains(",")
        let digitsOnly = { (s: Substring) in String(s.filter { $0.isASCII && $0.isNumber }) }
        var intPart: String
        var frac: String
        if hasDot && hasComma {
            let sep: Character = t.lastIndex(of: ".")! > t.lastIndex(of: ",")! ? "." : ","
            let idx = t.lastIndex(of: sep)!
            intPart = digitsOnly(t[..<idx])
            frac = String(t[t.index(after: idx)...])
        } else if hasDot || hasComma {
            let sep: Character = hasDot ? "." : ","
            if t.filter({ $0 == sep }).count > 1 {
                intPart = digitsOnly(t[...])
                frac = ""
            } else {
                let idx = t.firstIndex(of: sep)!
                let head = String(t[..<idx])
                let tail = String(t[t.index(after: idx)...])
                let grouping = tail.count == 3 && (1...3).contains(head.count) && head != "0" && sep != decimalSep
                if grouping { intPart = head + tail; frac = "" } else { intPart = head; frac = tail }
            }
        } else {
            intPart = t
            frac = ""
        }
        let isDigits = { (s: String) in s.allSatisfy { $0.isASCII && $0.isNumber } }
        guard !intPart.isEmpty, isDigits(intPart), isDigits(frac) else { return nil }
        var normalizedInt = String(intPart.drop(while: { $0 == "0" }))
        if normalizedInt.isEmpty { normalizedInt = "0" }
        return frac.isEmpty ? normalizedInt : "\(normalizedInt).\(frac)"
    }

    private struct Amount {
        let text: String
        let currency: Mention?
        let consumed: [Range<Int>]
    }

    private static func substring(_ s: NSString, _ from: Int, _ to: Int) -> String {
        s.substring(with: NSRange(location: from, length: max(to - from, 0)))
    }

    /// Para birimi kelimesine bitişik sayıyı (yoksa sonuncuyu) seçer; "12 lira 50 kuruş" → 12.50.
    private static func extractAmount(_ flat: NSString, language: String, mentions: [Mention]) -> Amount? {
        let numbers = numberToken.matches(in: flat as String, range: NSRange(location: 0, length: flat.length))
        guard !numbers.isEmpty else { return nil }
        func gapIsBlank(_ from: Int, _ to: Int) -> Bool {
            guard from <= to else { return false }
            for i in from..<to {
                let u = flat.character(at: i)
                if !(isWhitespace(u) || u == 0x27 || u == 0x2019) { return false }
            }
            return true
        }

        for number in numbers {
            let start = number.range.location
            let end = NSMaxRange(number.range)
            guard let mention = mentions.first(where: { $0.start >= end && gapIsBlank(end, $0.start) })
                    ?? mentions.first(where: { $0.end <= start && gapIsBlank($0.end, start) }),
                  let value = normalizeNumber(flat.substring(with: number.range), language: language) else { continue }
            var consumed = [start..<end, mention.start..<mention.end]
            var text = value
            // Büyük birimden sonra gelen küçük birim: "12 lira 50 kuruş", "12 euros 50".
            if mention.start >= end && !value.contains(".") {
                // "12 euro e 50", "12 zł i 50 groszy": aradaki bağlaç atlanır.
                let afterMention = flat.substring(from: mention.end)
                let skip = minorConnector.firstMatch(in: afterMention, range: NSRange(location: 0, length: (afterMention as NSString).length))?.range.length ?? 0
                let rest = flat.substring(from: mention.end + skip) as NSString
                if let minorNumber = smallNumber.firstMatch(in: rest as String, range: NSRange(location: 0, length: rest.length)),
                   substring(rest, 0, minorNumber.range.location).allSatisfy(\.isWhitespace) {
                    let afterNumber = rest.substring(from: NSMaxRange(minorNumber.range)) as NSString
                    var minorWord: NSTextCheckingResult?
                    if let word = minorUnit.firstMatch(in: afterNumber as String, range: NSRange(location: 0, length: afterNumber.length)),
                       substring(afterNumber, 0, word.range.location).trimmingCharacters(in: .whitespaces).isEmpty {
                        minorWord = word
                    }
                    let isLast = !(0..<afterNumber.length).contains { isLetterOrDigit(afterNumber.character(at: $0)) }
                    if minorWord != nil || (isLast && minorNumber.range.length == 2) {
                        let minorText = rest.substring(with: minorNumber.range)
                        text = "\(value)." + (minorText.count < 2 ? "0" + minorText : minorText)
                        let base = mention.end + skip
                        consumed.append((base + minorNumber.range.location)..<(base + NSMaxRange(minorNumber.range)))
                        if let minorWord {
                            let wordStart = base + NSMaxRange(minorNumber.range) + minorWord.range.location
                            consumed.append(wordStart..<(wordStart + minorWord.range.length))
                        }
                    }
                }
            }
            return Amount(text: text, currency: mention, consumed: consumed)
        }

        // Para birimi söylenmemiş: son sayı ("2 bilet 300" → 300). Sadece küçük birim varsa ("50 cents") yüzdeliğe çevrilir.
        let number = numbers[numbers.count - 1]
        let end = NSMaxRange(number.range)
        guard let value = normalizeNumber(flat.substring(with: number.range), language: language) else { return nil }
        if !value.contains("."),
           let minor = minorUnit.firstMatch(in: flat as String, options: .withTransparentBounds, range: NSRange(location: end, length: flat.length - end)),
           gapIsBlank(end, minor.range.location),
           let cents = Decimal(string: value) {
            let shifted = cents / 100
            let formatter = NumberFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.minimumFractionDigits = 2
            formatter.maximumFractionDigits = 2
            formatter.usesGroupingSeparator = false
            if let text = formatter.string(from: shifted as NSDecimalNumber) {
                return Amount(text: text, currency: nil, consumed: [number.range.location..<end, minor.range.location..<NSMaxRange(minor.range)])
            }
        }
        return Amount(text: value, currency: nil, consumed: [number.range.location..<end])
    }

    // MARK: Kategori

    private struct RuleHit {
        let rule: Rule
        let brand: String?
    }

    private static func findRule(_ lower: String, language: String) -> RuleHit? {
        // 1) Net markalar (her dilde geçerli, anahtar kelimelerden önce).
        for rule in rules {
            if let brand = rule.brands.first(where: { matches(lower, $0, language: language) }) { return RuleHit(rule: rule, brand: brand) }
        }
        // 2) Arayüz dilinin anahtar kelimeleri.
        for rule in rules where rule.words(for: language).contains(where: { matches(lower, $0, language: language) }) {
            return RuleHit(rule: rule, brand: nil)
        }
        // 3) Başka dilde konuşulduysa diğer dillerin kelimeleri. Yabancı dillerde kısa (≤3 harf) kelimeler yanlış
        //    eşleşmeye açıktır ("hat", "su", "lot"); yalnızca İngilizce kısa kelimeler ve CJK kabul edilir.
        for rule in rules {
            for (keywordLanguage, words) in rule.keywords where keywordLanguage != language {
                let hit = words.contains { word in
                    let usable = word.utf16.count > 3 || keywordLanguage == "en" || word.unicodeScalars.contains { $0.value > 0x2E80 }
                    return usable && matches(lower, word, language: keywordLanguage)
                }
                if hit { return RuleHit(rule: rule, brand: nil) }
            }
        }
        // 4) Günlük kelimeyle çakışan zayıf markalar en sona kalır.
        for rule in rules {
            if let brand = rule.weakBrands.first(where: { matches(lower, $0, language: language) }) { return RuleHit(rule: rule, brand: brand) }
        }
        return nil
    }

    private static func isCjk(_ language: String) -> Bool { language == "ja" || language == "ko" || language == "zh" }

    /// Kelime başı eşleşmesi; kısa kelimelerde tam kelime, CJK dillerde alt metin.
    static func matches(_ lowerText: String, _ keyword: String, language: String) -> Bool {
        let key = keyword.lowercased(with: Locale(identifier: "en_US_POSIX"))
        if isCjk(language) || key.unicodeScalars.contains(where: isCjkScalar) { return lowerText.contains(key) }
        let text = lowerText as NSString
        let keyLength = (key as NSString).length
        var search = NSRange(location: 0, length: text.length)
        while true {
            let found = text.range(of: key, options: [.literal], range: search)
            guard found.location != NSNotFound else { return false }
            let index = found.location
            let startOk = index == 0 || !isLetterOrDigit(text.character(at: index - 1))
            let end = index + keyLength
            let endOk = end >= text.length || !isLetterOrDigit(text.character(at: end))
            if startOk && (endOk || keyLength > 3) { return true }
            guard index + 1 < text.length else { return false }
            search = NSRange(location: index + 1, length: text.length - index - 1)
        }
    }

    // MARK: Ayrıştırma

    /// `mainCurrencyCode`: kullanıcının ana para birimi. "dolar" gibi genel bir ad birden çok para birimine uyuyorsa
    /// (USD/CAD/AUD…) ana para birimi o aileden ise o seçilir.
    static func parse(_ spokenText: String, languageCode: String, mainCurrencyCode: String? = nil) -> Result {
        let language = (languageCode.split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map(String.init) ?? languageCode).lowercased()
        let locale = Locale(identifier: languageCode)
        let lower = spokenText.lowercased(with: locale)
        // Aynı uzunlukta küçük harf: konumlar orijinal metinle birebir örtüşür.
        let flat = flatLowercase(spokenText)

        let mentions = currencyMentions(flat)
        let amount = extractAmount(flat, language: language, mentions: mentions)
        let currency = amount?.currency.map { resolveCurrency($0.codes, mainCurrencyCode: mainCurrencyCode) }

        let hit = findRule(lower, language: language)
        // Gelir sözcüğü, marka ya da vergi kuralı yoksa gider kelimelerinin önüne geçer
        // ("kira geliri" gelirdir, "gelir vergisi" gider).
        if let incomeId = incomeCategory(lower, language: language),
           hit == nil || (hit?.brand == nil && hit?.rule.subCategoryId != "exp_finance_taxes_fees") {
            return Result(amountText: amount?.text,
                          title: extractTitle(spokenText, language: language, locale: locale, consumed: amount?.consumed ?? []),
                          categoryId: incomeId, subCategoryId: nil, currencyCode: currency, isIncome: true)
        }
        let title = hit?.brand.map { titleCase($0, locale: locale) }
            ?? extractTitle(spokenText, language: language, locale: locale, consumed: amount?.consumed ?? [])

        return Result(amountText: amount?.text, title: title, categoryId: hit?.rule.categoryId,
                      subCategoryId: hit?.rule.subCategoryId, currencyCode: currency)
    }

    private static let allStopWords: Set<String> = Set(stopWords.values.flatMap { $0 })

    private static func replacing(_ regex: NSRegularExpression, in text: String, with template: String) -> String {
        regex.stringByReplacingMatches(in: text, range: NSRange(location: 0, length: (text as NSString).length), withTemplate: template)
    }

    private static let apostropheSuffix = regex(#"['’]\p{L}+"#)
    private static let titleSeparators = regex(#"[\s.,?!:;()\-_/"€$£¥₺₩₹]+"#)
    private static let whitespaces = regex(#"\s+"#)

    private static func extractTitle(_ spokenText: String, language: String, locale: Locale, consumed: [Range<Int>]) -> String? {
        // Seçilen tutar ve para birimi kelimeleri başlıktan çıkarılır (diğer kelimelere dokunulmaz).
        var units = Array(spokenText.utf16)
        for range in consumed {
            for i in range where i >= 0 && i < units.count { units[i] = 0x20 }
        }
        let text = String(utf16CodeUnits: units, count: units.count)
        let hasCjk = spokenText.unicodeScalars.contains(where: isCjkScalar)
        if isCjk(language) || hasCjk {
            let stop = (stopWords[language] ?? []).union(stopWords["ja"] ?? []).union(stopWords["ko"] ?? []).union(stopWords["zh"] ?? [])
            var cleaned = replacing(anyDigits, in: text, with: " ")
            for word in stop { cleaned = cleaned.replacingOccurrences(of: word, with: " ") }
            return cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
                .components(separatedBy: .whitespacesAndNewlines).first { !$0.isEmpty }
        }
        // Başka dilde konuşulmuş olabilir: dolgu kelimeleri tüm dillerden çıkarılır.
        let withoutDigits = replacing(anyDigits, in: text, with: " ")
        let withoutSuffix = replacing(apostropheSuffix, in: withoutDigits, with: "")
        let separated = replacing(titleSeparators, in: withoutSuffix, with: "\u{0}")
        let words = separated.split(separator: "\u{0}").map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !allStopWords.contains($0.lowercased(with: locale)) }
        guard !words.isEmpty else { return nil }
        return titleCase(words.prefix(2).joined(separator: " "), locale: locale)
    }

    private static func titleCase(_ text: String, locale: Locale) -> String {
        text.split(separator: " ", omittingEmptySubsequences: false).map { word -> String in
            guard let first = word.first else { return String(word) }
            let head = String(first)
            return (head.lowercased(with: locale) == head && head.uppercased(with: locale) != head
                    ? head.uppercased(with: locale) : head) + word.dropFirst()
        }.joined(separator: " ")
    }
}

// MARK: - Sesle fiyat (ortak market fiyatları, EK 2)

/// Sesle söylenen ürün fiyatı: "Migros, süt, 70 TL" → (Migros/migros, "Süt", 70).
struct VoicePriceItem: Equatable {
    /// Market adı: bilinen zincirde zincirin görünen adı, değilse söylenen ad.
    let store: String
    /// Bilinen zincir kimliği ("migros"…); bilinmeyen markette nil.
    let chainId: String?
    let productName: String
    let price: Double
    /// Söylenen para birimi; söylenmediyse nil (ana para birimi kullanılır).
    var currencyCode: String? = nil
}

extension VoiceExpenseParser {
    /// Ürün adına alınmayan dolgu kelimeleri (fiiller, para birimi adları, edatlar).
    private static let priceFillerWords: Set<String> = [
        "aldım", "aldim", "aldık", "aldik", "bought", "tl", "lira", "fiyat", "fiyatı", "fiyati", "price",
        "at", "for", "from", "the", "a", "an", "i",
    ]
    private static let priceWordSeparators = regex(#"[\s.?!:;()\-_/"€$£¥₺₩₹]+"#)

    /// Metinde bir tutar, bir market ve bir ürün kelimesi varsa ürün fiyatını döndürür; yoksa nil.
    /// Market: bilinen zincir (`detectMarketChainId`) ya da virgülle ayrılmış ilk parça. Ürün: tutar, para birimi,
    /// market ve dolgu kelimeleri çıkınca kalan kelimeler (en çok 80 karakter).
    /// "70 TL market" → nil (ürün yok), "süt 70 TL" → nil (market yok).
    static func parseVoicePriceItem(_ text: String, languageCode: String, mainCurrencyCode: String? = nil) -> VoicePriceItem? {
        let language = (languageCode.split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map(String.init) ?? languageCode).lowercased()
        let locale = Locale(identifier: languageCode)
        let flat = flatLowercase(text)
        let mentions = currencyMentions(flat)
        guard let amount = extractAmount(flat, language: language, mentions: mentions),
              let value = Double(amount.text) else { return nil }
        let price = MarketPrices.roundedPrice(value)
        guard MarketPrices.isValidPrice(price) else { return nil }
        let currency = amount.currency.map { resolveCurrency($0.codes, mainCurrencyCode: mainCurrencyCode) }

        // Seçilen tutar ve para birimi metinden çıkarılır (konumlar UTF-16 birimidir).
        var units = Array(text.utf16)
        for range in amount.consumed {
            for i in range where i >= 0 && i < units.count { units[i] = 0x20 }
        }
        let rest = String(utf16CodeUnits: units, count: units.count)

        // Virgülle ayrılmış parçaların kelimeleri; kesme işaretli ekler atılır ("Migros'tan" → "Migros").
        let parts: [[String]] = rest.components(separatedBy: ",").map { part in
            let withoutSuffix = replacing(apostropheSuffix, in: part, with: "")
            return replacing(priceWordSeparators, in: withoutSuffix, with: "\u{0}")
                .split(separator: "\u{0}")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
        }

        let store: String
        let chainId: String?
        var productParts = parts
        if let chain = detectMarketChainId(text), let window = chainWindow(chain, in: parts) {
            // Bilinen zincir: zinciri adlandıran kelimeler üründen çıkarılır.
            chainId = chain
            store = MarketPrices.chainDisplayName(chain, storeName: nil)
            productParts[window.part].removeSubrange(window.range)
        } else {
            // Bilinmeyen market: virgülle ayrılmış ilk parça (içinde harf olmalı).
            guard parts.count >= 2 else { return nil }
            let storeWords = parts[0].filter { !priceFillerWords.contains($0.lowercased(with: locale)) }
            let name = storeWords.joined(separator: " ")
            guard name.unicodeScalars.contains(where: { $0.properties.isAlphabetic }) else { return nil }
            chainId = nil
            store = MarketPrices.clippedName(titleCase(name, locale: locale), max: MarketPrices.maxStoreName)
            productParts[0] = []
        }

        let productWords = productParts.joined().filter { !priceFillerWords.contains($0.lowercased(with: locale)) }
        let product = MarketPrices.clippedName(titleCase(productWords.joined(separator: " "), locale: locale),
                                               max: MarketPrices.maxProductName)
        guard product.unicodeScalars.contains(where: { $0.properties.isAlphabetic }), !store.isEmpty else { return nil }
        return VoicePriceItem(store: store, chainId: chainId, productName: product, price: price, currencyCode: currency)
    }

    /// Zinciri adlandıran en erken ve en kısa kelime dizisi (en çok 3 kelime, tek parça içinde):
    /// "Carrefour SA" → iki kelime ("Carrefour" tek başına başka zincirdir).
    private static func chainWindow(_ chain: String, in parts: [[String]]) -> (part: Int, range: Range<Int>)? {
        for (partIndex, words) in parts.enumerated() {
            for start in words.indices {
                for length in 1...3 where start + length <= words.count {
                    let phrase = words[start..<(start + length)].joined(separator: " ")
                    if detectMarketChainId(phrase) == chain { return (partIndex, start..<(start + length)) }
                }
            }
        }
        return nil
    }
}

/// Konuşma tanımadaki ses seviyesini (dB) dalga efekti için 0...1 aralığına çevirir (Android `VoiceLevel`).
enum VoiceLevel {
    static func normalize(_ db: Float, minDb: Float = -2, maxDb: Float = 10) -> Float {
        guard !db.isNaN else { return 0 }
        return min(max((db - minDb) / (maxDb - minDb), 0), 1)
    }
}
