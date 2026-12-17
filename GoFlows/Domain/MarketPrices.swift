import Foundation

// Ortak market fiyatları ve fiş tarama hakkı: saf hesaplar (Firestore yok, Linux'ta test edilir).
// Kurallar ve alan adları: Flows_Web `firestore.rules` ("Ortak market fiyatları") ve ortak spec.
// Ürün anahtarı Android ve web ile birebir aynı üretilmeli; aksi hâlde aynı ürün farklı satırlara düşer.

enum MarketPrices {
    static let dayMillis: Int64 = 86_400_000
    /// İndeks güncellemesinde kabul edilen aralık: eski fiyatın 0,5–2 katı.
    static let bandLow = 0.5
    static let bandHigh = 2.0
    /// Bu süreden eski indeks kaydı aralık dışı olsa da yeni fiyatla güncellenir.
    static let staleIndexMillis: Int64 = 30 * dayMillis
    /// Aynı markette aynı ürün bu süre içinde yeniden hak kazandırmaz.
    static let duplicateLabelMillis: Int64 = 7 * dayMillis
    /// Ana sayfa kartında bundan eski fiyat gösterilmez.
    static let cardMaxAgeMillis: Int64 = 90 * dayMillis
    static let maxProductKeyLength = 80
    static let maxChainKeyLength = 40
    static let maxProductName = 80
    static let maxStoreName = 60
    /// Bir fişten en çok bu kadar ürün paylaşılır.
    static let maxReceiptItems = 30
    static let reportIdLength = 20

    // MARK: Zincirler

    struct Chain: Identifiable, Equatable {
        let id: String
        let name: String
    }

    /// Raf etiketi formundaki Türkiye zincirleri (seçicide bunlar + "Diğer"). Adlar marka adıdır, çevrilmez.
    static let turkishChains: [Chain] = [
        Chain(id: "bim", name: "BİM"),
        Chain(id: "a101", name: "A101"),
        Chain(id: "sok", name: "ŞOK"),
        Chain(id: "migros", name: "Migros"),
        Chain(id: "carrefoursa", name: "CarrefourSA"),
        Chain(id: "macrocenter", name: "Macrocenter"),
        Chain(id: "file", name: "File"),
        Chain(id: "hakmar", name: "Hakmar"),
        Chain(id: "tarim-kredi", name: "Tarım Kredi"),
        Chain(id: "bizim-toptan", name: "Bizim Toptan"),
        Chain(id: "metro", name: "Metro"),
        Chain(id: "onur", name: "Onur Market"),
        Chain(id: "mopas", name: "Mopaş"),
    ]

    /// Fiş ayrıştırıcının tanıdığı diğer zincirlerin görünen adları.
    private static let otherChainNames: [String: String] = [
        "carrefour": "Carrefour", "esselunga": "Esselunga", "conad": "Conad", "eurospin": "Eurospin", "coop": "Coop",
        "walmart": "Walmart", "target": "Target", "tesco": "Tesco", "aldi": "Aldi", "lidl": "Lidl", "costco": "Costco",
    ]

    /// Zincir anahtarının görünen adı; "Diğer" marketlerde ([storeName]) kullanıcının yazdığı addır.
    static func chainDisplayName(_ chain: String, storeName: String?) -> String {
        if let known = turkishChains.first(where: { $0.id == chain }) { return known.name }
        if let other = otherChainNames[chain] { return other }
        if let storeName, !storeName.trimmingCharacters(in: .whitespaces).isEmpty { return storeName }
        return String(chain.hasPrefix("x-") ? chain.dropFirst(2) : Substring(chain))
    }

    // MARK: Anahtarlar

    private static let unitMap: [String: String] = [
        "lt": "l", "litre": "l", "liter": "l",
        "gr": "g", "gram": "g", "grm": "g",
        "kilo": "kg", "kgm": "kg",
        "ad": "adet", "adt": "adet",
        "lu": "li", "li": "li",
    ]

    private static let foldMap: [Character: Character] = [
        "ç": "c", "ğ": "g", "ı": "i", "ö": "o", "ş": "s", "ü": "u", "â": "a", "î": "i", "û": "u",
    ]

    /// Ürün anahtarı (3 platformda aynı): "SÜT 1 LT" → "sut-1-l", "Yumurta 10'lu" → "yumurta-10-li". Boşsa nil.
    static func productKey(_ name: String) -> String? {
        let tokens = keyTokens(name)
        return joinTokens(tokens, maxLength: maxProductKeyLength)
    }

    /// Zincir anahtarı: bilinen zincir kimliği ya da "Diğer" için `x-` + mağaza adının anahtarı (en çok 40 karakter).
    static func chainKey(chainId: String?, storeName: String?) -> String? {
        if let chainId, !chainId.isEmpty { return chainId }
        guard let storeName else { return nil }
        let tokens = keyTokens(storeName)
        guard let slug = joinTokens(tokens, maxLength: maxChainKeyLength - 2) else { return nil }
        return "x-" + slug
    }

    /// İndeks ve etiket anahtarı: `chain + "__" + productKey`.
    static func indexKey(chain: String, productKey: String) -> String { chain + "__" + productKey }

    /// 1–4. adımlar: Türkçe katlama, rakam↔harf ayrımı, harf/rakam dışını boşluk yapma, birim eşleme.
    static func keyTokens(_ raw: String) -> [String] {
        // 1. Türkçe katlama (yerel ayarsız küçük harf), sonra ayrıştırma ve birleşik işaretleri silme.
        let lowered = raw.replacingOccurrences(of: "İ", with: "i").replacingOccurrences(of: "I", with: "ı").lowercased()
        let folded = String(lowered.map { foldMap[$0] ?? $0 })
        var scalars = String.UnicodeScalarView()
        scalars.append(contentsOf: folded.decomposedStringWithCanonicalMapping.unicodeScalars
            .filter { $0.properties.generalCategory != .nonspacingMark })
        let stripped = String(scalars)
        // 2–3. Yalnızca [a-z0-9] kalır; rakam↔harf geçişine boşluk konur.
        var spaced = ""
        var previous: Character?
        for character in stripped {
            let isDigit = character.isASCII && character.isNumber
            let isLetter = character.isASCII && character.isLetter
            guard isDigit || isLetter else {
                spaced.append(" ")
                previous = nil
                continue
            }
            if let previous {
                let previousIsDigit = previous.isNumber
                if previousIsDigit != isDigit { spaced.append(" ") }
            }
            spaced.append(character)
            previous = character
        }
        // 4. Birim eşleme; tek başına "x" (çarpı) atılır.
        return spaced.split(separator: " ").compactMap { part -> String? in
            let token = String(part)
            if token == "x" { return nil }
            return unitMap[token] ?? token
        }
    }

    /// 5. adım: `-` ile birleştirir; [maxLength]'i aşarsa son tam parçada keser.
    private static func joinTokens(_ tokens: [String], maxLength: Int) -> String? {
        var result = ""
        for token in tokens {
            let next = result.isEmpty ? token : result + "-" + token
            if next.count > maxLength { break }
            result = next
        }
        return result.isEmpty ? nil : result
    }

    /// Rapor kimliği: 20 karakter [A-Za-z0-9] (Firestore otomatik kimliği gibi).
    static func newReportId<G: RandomNumberGenerator>(using generator: inout G) -> String {
        let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789")
        return String((0..<reportIdLength).map { _ in alphabet[Int.random(in: 0..<alphabet.count, using: &generator)] })
    }

    static func newReportId() -> String {
        var generator = SystemRandomNumberGenerator()
        return newReportId(using: &generator)
    }

    /// Fiyat kuralların kabul ettiği aralıkta mı (0 < fiyat < 1.000.000)?
    static func isValidPrice(_ price: Double) -> Bool { price.isFinite && price > 0 && price < 1_000_000 }

    /// Paylaşılan fiyat kuruşa yuvarlanır.
    static func roundedPrice(_ price: Double) -> Double { (price * 100).rounded() / 100 }

    static func clippedName(_ name: String, max: Int) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.count > max ? String(trimmed.prefix(max)).trimmingCharacters(in: .whitespaces) : trimmed
    }

    // MARK: İndeks ve etiket kararları

    /// `priceIndex/{key}` belgesinin istemcide kullanılan kısmı.
    struct IndexEntry: Equatable {
        var key: String
        var chain: String
        var productKey: String
        var productName: String
        var storeName: String?
        var price: Double
        var currency: String
        var observedAt: Int64
        /// Sunucu zamanı; yerel bekleyen yazımda henüz yoktur (nil).
        var lastAtMillis: Int64?
        var count: Int
    }

    /// Yeni fiyat indeksi güncelleyebilir mi: indeks yok, eski kayıt 30 günden eski ya da aynı para biriminde 0,5–2 kat.
    static func isInBand(price: Double, currency: String, existing: IndexEntry?, now: Int64) -> Bool {
        guard let existing else { return true }
        // Bekleyen (henüz sunucu zamanı almamış) kayıt yeni sayılır.
        let lastAt = existing.lastAtMillis ?? now
        if lastAt < now - staleIndexMillis { return true }
        return currency == existing.currency && price >= existing.price * bandLow && price <= existing.price * bandHigh
    }

    struct LabelDecision: Equatable {
        let inBand: Bool
        let duplicate: Bool
        let dailyFull: Bool
        var earn: Bool { inBand && !duplicate && !dailyFull }
    }

    /// Etiket paylaşımında hak kazanılır mı (spec "İstemci yazım sırası" 2–3).
    /// [labelClaimedAt]: `labelKeys/{key}.claimedAt`; belge yoksa nil.
    static func labelDecision(price: Double, currency: String, existing: IndexEntry?, labelClaimedAt: Int64?,
                              credits: ScanCreditsState, now: Int64) -> LabelDecision {
        let duplicate = labelClaimedAt.map { $0 >= now - duplicateLabelMillis } ?? false
        return LabelDecision(inBand: isInBand(price: price, currency: currency, existing: existing, now: now),
                             duplicate: duplicate,
                             dailyFull: ScanCredits.isDailyFull(credits, now: now))
    }

    /// Paylaşım sonucunun mesaj anahtarı (spec 6. adım).
    enum LabelOutcome: Equatable {
        case earned, duplicate, daily, outlier, failed

        var messageKey: String {
            switch self {
            case .earned: return "label_credit_earned"
            case .duplicate: return "label_credit_none_duplicate"
            case .daily: return "label_credit_none_daily"
            case .outlier: return "label_credit_none_outlier"
            case .failed: return "label_share_failed"
            }
        }

        static func from(_ decision: LabelDecision) -> LabelOutcome {
            if decision.earn { return .earned }
            if decision.duplicate { return .duplicate }
            if decision.dailyFull { return .daily }
            return .outlier
        }
    }

    // MARK: Gösterim

    /// Bir ürünün zincir fiyatları, ucuzdan pahalıya. [maxAgeMillis] verilirse daha eski fiyatlar atılır;
    /// 3 ve daha çok zincir varsa medyanın 0,5–2 katı dışındakiler elenir.
    static func chainPrices(_ entries: [IndexEntry], now: Int64, maxAgeMillis: Int64? = nil, dropOutliers: Bool = false) -> [IndexEntry] {
        var list = entries.filter { isValidPrice($0.price) }
        if let maxAgeMillis { list = list.filter { $0.observedAt >= now - maxAgeMillis } }
        if dropOutliers && list.count >= 3 {
            let median = medianPrice(list.map(\.price))
            list = list.filter { $0.price >= median * bandLow && $0.price <= median * bandHigh }
        }
        return list.sorted { $0.price != $1.price ? $0.price < $1.price : $0.chain < $1.chain }
    }

    /// Ana sayfa kartı için en ucuz zincir (90 günden eski yok, aykırılar elenmiş).
    static func cheapestForCard(_ entries: [IndexEntry], now: Int64) -> IndexEntry? {
        chainPrices(entries, now: now, maxAgeMillis: cardMaxAgeMillis, dropOutliers: true).first
    }

    static func medianPrice(_ values: [Double]) -> Double {
        let sorted = values.sorted()
        guard !sorted.isEmpty else { return 0 }
        let middle = sorted.count / 2
        return sorted.count % 2 == 1 ? sorted[middle] : (sorted[middle - 1] + sorted[middle]) / 2
    }

    /// Fiyat tarihinden bugüne kaç takvim günü geçti (0 = bugün).
    static func daysAgo(_ observedAt: Int64, now: Int64, calendar: Calendar = .current) -> Int {
        let then = calendar.startOfDay(for: Date(timeIntervalSince1970: Double(observedAt) / 1000))
        let today = calendar.startOfDay(for: Date(timeIntervalSince1970: Double(now) / 1000))
        return max(0, calendar.dateComponents([.day], from: then, to: today).day ?? 0)
    }

    // MARK: Fişten paylaşım

    struct SharedItem: Equatable {
        let productKey: String
        let productName: String
        let price: Double
    }

    /// Fişin paylaşılabilecek ürünleri: ad `priceLabel ?? name`, fiyat miktar 1'den büyükse birim fiyat
    /// (yoksa satır tutarı), depozito ve indirim satırları yok; aynı ürün bir kez; en çok 30.
    static func receiptShareItems(_ items: [ReceiptItem]) -> [SharedItem] {
        var result: [SharedItem] = []
        var seen = Set<String>()
        for item in items where !item.isDeposit && item.amount > 0 {
            let name = clippedName(item.priceLabel ?? item.name, max: maxProductName)
            guard let key = productKey(name), !seen.contains(key) else { continue }
            let raw: Double
            if let quantity = item.quantity, quantity > 1, let unit = item.unitPrice, unit > 0 {
                raw = unit
            } else {
                raw = item.amount
            }
            let price = roundedPrice(raw)
            guard isValidPrice(price) else { continue }
            seen.insert(key)
            result.append(SharedItem(productKey: key, productName: name, price: price))
            if result.count >= maxReceiptItems { break }
        }
        return result
    }
}

// MARK: - Fiş tarama hakkı

/// `users/{uid}/scanCredits/state` (updatedAt hariç).
struct ScanCreditsState: Equatable {
    var earned = 0
    var spent = 0
    var dayIndex = 0
    var dayLabels = 0
    var monthKey = 0
    var monthUsed = 0
    var lastLabelKey = ""

    static func from(_ d: [String: Any]?) -> ScanCreditsState {
        guard let d else { return ScanCreditsState() }
        return ScanCreditsState(
            earned: max(CloudModels.int(d["earned"]) ?? 0, 0),
            spent: max(CloudModels.int(d["spent"]) ?? 0, 0),
            dayIndex: max(CloudModels.int(d["dayIndex"]) ?? 0, 0),
            dayLabels: max(CloudModels.int(d["dayLabels"]) ?? 0, 0),
            monthKey: max(CloudModels.int(d["monthKey"]) ?? 0, 0),
            monthUsed: max(CloudModels.int(d["monthUsed"]) ?? 0, 0),
            lastLabelKey: CloudModels.string(d["lastLabelKey"]) ?? ""
        )
    }

    /// Kuralların istediği bütün alanlar (tam sayı); `updatedAt` depo katmanında eklenir.
    func toMap() -> [String: Any] {
        [
            "earned": earned, "spent": spent, "dayIndex": dayIndex, "dayLabels": dayLabels,
            "monthKey": monthKey, "monthUsed": monthUsed, "lastLabelKey": String(lastLabelKey.prefix(130)),
            "updatedBy": CloudModels.source,
        ]
    }
}

enum ScanCredits {
    /// FREE_MONTHLY_SCANS: aylık ücretsiz fiş tarama sayısı; nil = sınırsız (sayaç yazılmaz). Tek yerde durur.
    static let FREE_MONTHLY_SCANS: Int? = 10
    /// Günde en çok bu kadar etiketten hak kazanılır (kurallarla aynı).
    static let maxDailyLabels = 10

    private static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    /// UTC gün numarası: floor(ms / 86.400.000).
    static func dayIndex(_ millis: Int64) -> Int {
        let day = MarketPrices.dayMillis
        let quotient = millis / day
        return Int(millis % day < 0 ? quotient - 1 : quotient)
    }

    /// UTC ay anahtarı: yıl × 100 + ay (2026-12 → 202612).
    static func monthKey(_ millis: Int64) -> Int {
        let parts = utc.dateComponents([.year, .month], from: Date(timeIntervalSince1970: Double(millis) / 1000))
        return (parts.year ?? 1970) * 100 + (parts.month ?? 1)
    }

    /// Bu ay kalan ücretsiz tarama; sınırsızsa nil.
    static func freeLeft(_ state: ScanCreditsState, now: Int64, free: Int? = FREE_MONTHLY_SCANS) -> Int? {
        guard let free else { return nil }
        let used = state.monthKey == monthKey(now) ? state.monthUsed : 0
        return max(0, free - used)
    }

    /// Kazanılmış ve henüz harcanmamış hak.
    static func earnedLeft(_ state: ScanCreditsState) -> Int { max(0, state.earned - state.spent) }

    /// Kalan = max(0, FREE − bu ayın monthUsed) + (earned − spent); sınırsızsa nil.
    static func remaining(_ state: ScanCreditsState, now: Int64, free: Int? = FREE_MONTHLY_SCANS) -> Int? {
        guard let freeLeft = freeLeft(state, now: now, free: free) else { return nil }
        return freeLeft + earnedLeft(state)
    }

    static func canScan(_ state: ScanCreditsState, now: Int64, free: Int? = FREE_MONTHLY_SCANS) -> Bool {
        guard let left = remaining(state, now: now, free: free) else { return true }
        return left > 0
    }

    /// Başarılı taramadan sonraki durum: önce aylık ücretsiz, bitince kazanılmış hak.
    /// Sınırsızsa ya da hak yoksa nil (yazılmaz). Diğer alanlar aynen kalır.
    static func afterSpend(_ state: ScanCreditsState, now: Int64, free: Int? = FREE_MONTHLY_SCANS) -> ScanCreditsState? {
        guard let free else { return nil }
        let currentMonth = monthKey(now)
        var next = state
        if state.monthKey != currentMonth && free > 0 {
            next.monthKey = currentMonth
            next.monthUsed = 1
            return next
        }
        if state.monthKey == currentMonth && state.monthUsed < free {
            next.monthUsed = state.monthUsed + 1
            return next
        }
        guard state.spent < state.earned else { return nil }
        next.spent = state.spent + 1
        return next
    }

    /// Günün etiket sınırı doldu mu (UTC günü)?
    static func isDailyFull(_ state: ScanCreditsState, now: Int64) -> Bool {
        state.dayIndex == dayIndex(now) && state.dayLabels >= maxDailyLabels
    }

    /// Etiketten hak kazanıldıktan sonraki durum (earned + 1, günün sayacı, son anahtar).
    static func afterEarn(_ state: ScanCreditsState, key: String, now: Int64) -> ScanCreditsState {
        let today = dayIndex(now)
        var next = state
        next.earned = state.earned + 1
        next.dayLabels = state.dayIndex == today ? min(state.dayLabels + 1, maxDailyLabels) : 1
        next.dayIndex = today
        next.lastLabelKey = key
        return next
    }
}
