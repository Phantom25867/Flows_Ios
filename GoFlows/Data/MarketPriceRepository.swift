import Foundation
import Observation
import FirebaseCore
import FirebaseFirestore

/// Ortak market fiyatları ve fiş tarama hakkının Firestore katmanı (Android `MarketPriceRepository` karşılığı).
///
/// Koleksiyonlar (kurallar Flows_Web `firestore.rules` → "Ortak market fiyatları"):
/// - `prices/{id}`: herkese açık fiyat raporu, kullanıcı kimliği yok; aynı yazımda `users/{uid}/priceClaims/{id}`.
/// - `priceIndex/{chain__productKey}`: zincir başına son kabul edilen fiyat (kart ve liste bunu okur).
/// - `users/{uid}/labelKeys/{key}`, `users/{uid}/scanCredits/state`: etiketten kazanılan haklar.
///
/// Fiş kalemleri, sesle söylenen fiyatlar ve etiketler ayrıca telefonda 30 gün tutulur (`localItems`,
/// kullanıcının UserDefaults alanında); Ürünler araması bunları "Senin" rozetiyle gösterir.
///
/// Yazım sırası spec'teki "İstemci yazım sırası" ile aynıdır. Hak KAZANMA kurallarla sunucuda zorlanır;
/// tarama hakkı harcaması yalnızca istemcide sınırlanır (fiş okuma cihazdadır).
@MainActor
@Observable
final class MarketPriceRepository {
    static let pricesCollection = "prices"
    static let indexCollection = "priceIndex"
    static let claimsCollection = "priceClaims"
    static let labelKeysCollection = "labelKeys"
    static let creditsCollection = "scanCredits"
    /// Bu kullanıcıya fişten fiyat paylaşımı bir kez soruldu mu (kullanıcının UserDefaults alanında).
    static let shareAskedKey = "share_prices_asked"
    /// Raf etiketi formunda son seçilen zincir ("other" = Diğer) ve Diğer market adı.
    static let lastChainKey = "market_last_chain"
    static let lastOtherNameKey = "market_last_other_name"
    static let otherChoice = "other"
    /// Telefondaki 1 aylık fiyat kaydı (JSON, kullanıcının UserDefaults alanında).
    static let localPricesKey = "local_prices_json"
    private static let serverTimeoutNanos: UInt64 = 20_000_000_000

    /// Ürünler aramasının sonucu. [allCities]: şehirde sonuç çıkmadığı ya da şehir seçilmediği için
    /// bütün şehirlerde arandı ("Tüm şehirler").
    struct SearchResult: Equatable {
        let rows: [MarketPrices.SearchRow]
        let allCities: Bool
    }

    /// Etiket paylaşımında hak kurallarla reddedildi (saat farkı / yarış); hak olmadan yeniden denenir.
    private struct EarnDenied: Error { let credits: ScanCreditsState }
    private struct Timeout: Error {}

    let uid: String
    /// Son okunan tarama hakkı durumu (canlı dinlenir).
    private(set) var credits = ScanCreditsState()
    private(set) var creditsLoaded = false
    /// Telefondaki son 30 günün fiyatları (fiş kalemleri, sesli fiyatlar, etiketler), en yeniden eskiye.
    private(set) var localItems: [LocalPriceItem] = []

    @ObservationIgnored private var creditsListener: ListenerRegistration?
    private let prefs: UserDefaults?

    init(uid: String, prefs: UserDefaults? = nil) {
        self.uid = uid
        self.prefs = prefs
        localItems = LocalPrices.pruned(LocalPrices.decode(prefs?.data(forKey: Self.localPricesKey)), now: Self.nowMillis)
    }

    // Firestore yalnızca kullanıldığında açılır (Firebase yapılandırılmamış ortamda çökmesin).
    /// Firebase yapılandırılmamışsa (GoogleService-Info.plist yok) ya da oturum misafirse (hesapsız, verisi yalnızca
    /// cihazda) Firestore'a hiç dokunulmaz.
    private var isAvailable: Bool { FirebaseApp.app() != nil && !GuestSession.isGuestUser(uid) }
    private var db: Firestore { Firestore.firestore() }
    private var userDoc: DocumentReference { db.collection("users").document(uid) }
    private var stateRef: DocumentReference { userDoc.collection(Self.creditsCollection).document("state") }
    private var claimsRef: CollectionReference { userDoc.collection(Self.claimsCollection) }
    private func labelKeyRef(_ key: String) -> DocumentReference { userDoc.collection(Self.labelKeysCollection).document(key) }
    private var pricesRef: CollectionReference { db.collection(Self.pricesCollection) }
    private var indexRef: CollectionReference { db.collection(Self.indexCollection) }

    private static var nowMillis: Int64 { Int64(Date().timeIntervalSince1970 * 1000) }

    // MARK: Tarama hakkı

    /// Tarama hakkı belgesini canlı dinler (ana ekran açıkken).
    func start() {
        guard isAvailable, creditsListener == nil else { return }
        creditsListener = stateRef.addSnapshotListener { [weak self] snapshot, error in
            MainActor.assumeIsolated {
                guard let self else { return }
                if let error {
                    print("MarketPriceRepository: tarama hakkı dinlenemedi: \(error)")
                    return
                }
                guard let snapshot else { return }
                self.credits = ScanCreditsState.from(snapshot.exists ? snapshot.data(with: .estimate) : nil)
                self.creditsLoaded = true
            }
        }
    }

    func stop() {
        creditsListener?.remove()
        creditsListener = nil
    }

    /// Kalan tarama hakkı; sınırsızsa nil.
    var remainingScans: Int? { ScanCredits.remaining(credits, now: Self.nowMillis) }
    var freeScansLeft: Int? { ScanCredits.freeLeft(credits, now: Self.nowMillis) }
    var earnedScansLeft: Int { ScanCredits.earnedLeft(credits) }

    /// Taramadan ÖNCE: kalan hak var mı? Okunamazsa (çevrimdışı) bilinen son duruma bakılır.
    func hasScanCredit() async -> Bool {
        guard ScanCredits.FREE_MONTHLY_SCANS != nil, isAvailable else { return true }
        // Canlı dinleyici durumu getirdiyse beklemeden ona bakılır; yoksa belge bir kez okunur.
        if !creditsLoaded, let snapshot = try? await stateRef.getDocument() {
            credits = ScanCreditsState.from(snapshot.exists ? snapshot.data(with: .estimate) : nil)
            creditsLoaded = true
        }
        return ScanCredits.canScan(credits, now: Self.nowMillis)
    }

    /// OCR sonuç verdikten SONRA bir hak harcanır. Yazım beklenmez; başarısız olsa da tarama engellenmez
    /// (çevrimdışıyken Firestore önbelleği yazımı sıraya alır).
    func spendScan() {
        guard ScanCredits.FREE_MONTHLY_SCANS != nil, isAvailable else { return }
        Task { @MainActor in
            // Hak durumu okunamadıysa yazılmaz: bilinmeyen bir sayının üstüne yazmak hakkı bozar (Android `creditsKnown`).
            guard let snapshot = try? await stateRef.getDocument(),
                  snapshot.exists || !snapshot.metadata.isFromCache else { return }
            credits = ScanCreditsState.from(snapshot.exists ? snapshot.data(with: .estimate) : nil)
            guard let next = ScanCredits.afterSpend(credits, now: Self.nowMillis) else { return }
            credits = next
            do {
                try await stateRef.setData(withMeta(next.toMap()))
            } catch {
                print("MarketPriceRepository: tarama hakkı yazılamadı: \(error)")
            }
        }
    }

    // MARK: Etiket paylaşımı

    /// Raf etiketinden fiyat paylaşır; kurallar izin verirse 1 tarama hakkı kazanılır.
    /// [chainId]: bilinen zincir; "Diğer" için nil ve [storeName] kullanıcının yazdığı ad.
    func shareLabel(productName: String, price: Double, chainId: String?, storeName: String?, currency: String,
                    city: String?) async -> MarketPrices.LabelOutcome {
        guard isAvailable else { return .failed }
        let name = MarketPrices.clippedName(productName, max: MarketPrices.maxProductName)
        let store = chainId == nil ? storeName.map { MarketPrices.clippedName($0, max: MarketPrices.maxStoreName) } : nil
        let rounded = MarketPrices.roundedPrice(price)
        guard !name.isEmpty, let productKey = MarketPrices.productKey(name),
              let chain = MarketPrices.chainKey(chainId: chainId, storeName: store),
              MarketPrices.isValidPrice(rounded) else { return .failed }
        let observedAt = Self.nowMillis
        let tokens = MarketPrices.priceTokens(name, city: city, observedAt: observedAt)
        guard !tokens.isEmpty else { return .failed }
        let report = Report(productKey: productKey, productName: name, price: rounded,
                            currency: CloudModels.currency(currency), chain: chain,
                            storeName: (store?.isEmpty ?? true) ? nil : store, city: CloudSettings.cleanCity(city),
                            tokens: tokens, source: "label", observedAt: observedAt)
        // Paylaşılan etiket telefondaki 1 aylık kayda da eklenir (kimlik = rapor kimliği).
        let displayStore = chainId.map { MarketPrices.chainDisplayName($0, storeName: nil) } ?? (report.storeName ?? "")
        func remember(_ reportId: String) {
            addLocal([LocalPriceItem(id: reportId, store: displayStore, chain: chainId, productName: name, price: rounded,
                                     currency: report.currency, observedAt: observedAt, source: .label)])
        }
        do {
            let written = try await withTimeout { try await self.writeLabel(report, allowEarn: true) }
            remember(written.reportId)
            return MarketPrices.LabelOutcome.from(written.decision)
        } catch let denied as EarnDenied {
            // 5. adım: bir kez etiket anahtarı ve hak OLMADAN yeniden denenir; sonuç "hak verilmedi".
            do {
                let retry = try await withTimeout { try await self.writeLabel(report, allowEarn: false) }
                remember(retry.reportId)
                if !retry.decision.inBand { return .outlier }
                return denied.credits.dayLabels >= ScanCredits.maxDailyLabels - 1 ? .daily : .duplicate
            } catch {
                print("MarketPriceRepository: etiket yeniden denenemedi: \(error)")
                return .failed
            }
        } catch {
            print("MarketPriceRepository: etiket paylaşılamadı: \(error)")
            return .failed
        }
    }

    private struct Report {
        let productKey: String
        let productName: String
        let price: Double
        let currency: String
        let chain: String
        let storeName: String?
        /// Kullanıcının şehir ayarı (görünen ad) ya da nil.
        let city: String?
        /// Arama anahtarları (`MarketPrices.priceTokens`); boş olamaz.
        let tokens: [String]
        let source: String
        let observedAt: Int64

        var key: String { MarketPrices.indexKey(chain: chain, productKey: productKey) }
    }

    /// 1–4. adımlar: oku, karar ver, tek batch yaz. Yazılan rapor kimliği de döner (telefondaki kayıt için).
    private func writeLabel(_ report: Report, allowEarn: Bool) async throws -> (decision: MarketPrices.LabelDecision, reportId: String) {
        let now = Self.nowMillis
        let key = report.key
        let indexSnapshot = try await indexRef.document(key).getDocument(source: .server)
        let labelSnapshot = try await labelKeyRef(key).getDocument(source: .server)
        let stateSnapshot = try await stateRef.getDocument(source: .server)

        let existing = indexSnapshot.exists ? Self.indexEntry(id: key, indexSnapshot.data(with: .estimate)) : nil
        let claimedAt: Int64? = labelSnapshot.exists
            ? (Self.millis(labelSnapshot.data(with: .estimate)?["claimedAt"]) ?? now)
            : nil
        let state = ScanCreditsState.from(stateSnapshot.exists ? stateSnapshot.data(with: .estimate) : nil)
        credits = state
        creditsLoaded = true

        let decision = MarketPrices.labelDecision(price: report.price, currency: report.currency, existing: existing,
                                                  labelClaimedAt: claimedAt, credits: state, now: now)
        let earn = allowEarn && decision.earn
        let reportId = MarketPrices.newReportId()
        let batch = db.batch()
        addReport(report, id: reportId, existing: existing, inBand: decision.inBand, to: batch)
        var next = state
        if earn {
            batch.setData(["reportId": reportId, "claimedAt": FieldValue.serverTimestamp()], forDocument: labelKeyRef(key))
            next = ScanCredits.afterEarn(state, key: key, now: now)
            batch.setData(withMeta(next.toMap()), forDocument: stateRef)
        }
        do {
            try await batch.commit()
        } catch {
            if earn && FamilyRepository.isPermissionDenied(error) { throw EarnDenied(credits: state) }
            throw error
        }
        if earn { credits = next }
        return (decision, reportId)
    }

    /// `prices` + `priceClaims` (+ aralıktaysa `priceIndex`) yazımlarını batch'e ekler.
    private func addReport(_ report: Report, id: String, existing: MarketPrices.IndexEntry?, inBand: Bool, to batch: WriteBatch) {
        let storeName: Any = report.storeName ?? NSNull()
        let city: Any = report.city ?? NSNull()
        batch.setData([
            "id": id,
            "productKey": report.productKey,
            "productName": report.productName,
            "price": report.price,
            "currency": report.currency,
            "chain": report.chain,
            "storeName": storeName,
            // Konum izni istenmez; şehir kullanıcının ayarıdır (boşsa null).
            "city": city,
            "source": report.source,
            "observedAt": report.observedAt,
            "createdAt": FieldValue.serverTimestamp(),
            "tokens": report.tokens,
        ], forDocument: pricesRef.document(id))
        batch.setData([
            "reportId": id,
            "source": report.source,
            "createdAt": FieldValue.serverTimestamp(),
        ], forDocument: claimsRef.document(id))
        guard inBand else { return }
        batch.setData([
            "key": report.key,
            "chain": report.chain,
            "productKey": report.productKey,
            "productName": report.productName,
            "storeName": storeName,
            "price": report.price,
            "currency": report.currency,
            "lastReportId": id,
            "observedAt": report.observedAt,
            "lastAt": FieldValue.serverTimestamp(),
            "count": (existing?.count ?? 0) + 1,
        ], forDocument: indexRef.document(report.key))
    }

    // MARK: Fişten ve sesle paylaşım

    /// Fiş kalemlerini ya da sesli fiyatı arka planda ortak havuza paylaşır (ayar açıksa çağrılır).
    /// Her ürün ayrı batch: prices + priceClaims; fişte (aralıktaysa) priceIndex de yazılır, sesli fiyatta
    /// indeks ve hak yazılmaz. Fişte yalnız bilinen zincir paylaşılır. Rapor kimliği telefondaki kaydın kimliğidir.
    /// Kişisel veri (kart, isim, fiş no, adres, toplam, ödeme yöntemi) gönderilmez.
    func sharePriceItems(_ items: [LocalPriceItem], city: String?) {
        guard isAvailable, !items.isEmpty else { return }
        let cleanCity = CloudSettings.cleanCity(city)
        Task { @MainActor in
            for item in items {
                guard let report = Self.report(for: item, city: cleanCity) else { continue }
                let existing: MarketPrices.IndexEntry?
                var inBand = false
                if item.source == .receipt {
                    let snapshot = try? await indexRef.document(report.key).getDocument()
                    existing = (snapshot?.exists ?? false) ? Self.indexEntry(id: report.key, snapshot?.data(with: .estimate)) : nil
                    inBand = MarketPrices.isInBand(price: report.price, currency: report.currency, existing: existing, now: Self.nowMillis)
                } else {
                    existing = nil
                }
                let batch = db.batch()
                addReport(report, id: item.id, existing: existing, inBand: inBand, to: batch)
                // Yazım beklenmez (çevrimdışıyken onay gelmeyebilir); sıradaki ürünler bekletilmez.
                Task {
                    do {
                        try await batch.commit()
                    } catch {
                        print("MarketPriceRepository: fiyat paylaşılamadı: \(error)")
                    }
                }
            }
        }
    }

    /// Telefondaki kayıttan havuz raporu. Fişte bilinen zincir şarttır; sesli fiyatta bilinmeyen market
    /// `x-` + ad anahtarıyla ve söylenen adla gider. Arama anahtarı çıkmayan ad paylaşılmaz.
    private static func report(for item: LocalPriceItem, city: String?) -> Report? {
        if item.source == .receipt && item.chain == nil { return nil }
        let name = MarketPrices.clippedName(item.productName, max: MarketPrices.maxProductName)
        let storeName = item.chain == nil ? MarketPrices.clippedName(item.store, max: MarketPrices.maxStoreName) : nil
        let tokens = MarketPrices.priceTokens(name, city: city, observedAt: item.observedAt)
        guard !name.isEmpty, !tokens.isEmpty, MarketPrices.isValidPrice(item.price),
              let productKey = MarketPrices.productKey(name),
              let chain = MarketPrices.chainKey(chainId: item.chain, storeName: storeName) else { return nil }
        return Report(productKey: productKey, productName: name, price: item.price, currency: CloudModels.currency(item.currency),
                      chain: chain, storeName: (storeName?.isEmpty ?? true) ? nil : storeName, city: city, tokens: tokens,
                      source: item.source.rawValue, observedAt: item.observedAt)
    }

    // MARK: Telefondaki 1 aylık kayıt

    /// Fişin kalemlerini (en çok 30) telefondaki kayda ekler ve eklenenleri döndürür (paylaşımda aynı kimlikler).
    @discardableResult
    func recordReceipt(_ result: ReceiptScanResult) -> [LocalPriceItem] {
        let items = LocalPrices.fromReceipt(result, now: Self.nowMillis)
        addLocal(items)
        return items
    }

    /// Sesle söylenen fiyatı telefondaki kayda ekler. Kullanıcı tutarı ya da para birimini düzenlediyse
    /// kaydedilen harcamadaki değerler kullanılır.
    @discardableResult
    func recordVoice(_ price: VoicePriceItem, saved: TransactionItem) -> LocalPriceItem {
        let amount = MarketPrices.roundedPrice(saved.amount)
        let item = LocalPriceItem(id: MarketPrices.newReportId(), store: price.store, chain: price.chainId,
                                  productName: price.productName,
                                  price: MarketPrices.isValidPrice(amount) ? amount : price.price,
                                  currency: CloudModels.currency(saved.currencyCode),
                                  observedAt: Self.nowMillis, source: .voice)
        addLocal([item])
        return item
    }

    /// Hesap silme ve "tüm verileri sıfırla" akışlarında telefondaki fiyat kaydı silinir.
    func clearLocal() {
        localItems = []
        prefs?.removeObject(forKey: Self.localPricesKey)
    }

    private func addLocal(_ items: [LocalPriceItem]) {
        guard !items.isEmpty else { return }
        saveLocal(LocalPrices.adding(items, to: localItems, now: Self.nowMillis))
    }

    private func saveLocal(_ items: [LocalPriceItem]) {
        localItems = items
        prefs?.set(LocalPrices.encode(items), forKey: Self.localPricesKey)
    }

    // MARK: Okuma

    /// Ana sayfa "Ürünler" kartı yalnızca kalan tarama hakkını gösterir; dinleyici henüz getirmediyse belge bir kez okunur.
    /// Telefondaki kayıttan 30 günden eskiler de atılır.
    func refreshCard(force: Bool = false) async {
        let pruned = LocalPrices.pruned(localItems, now: Self.nowMillis)
        if pruned != localItems { saveLocal(pruned) }
        guard isAvailable, force || !creditsLoaded else { return }
        if let snapshot = try? await stateRef.getDocument() {
            credits = ScanCreditsState.from(snapshot.exists ? snapshot.data(with: .estimate) : nil)
            creditsLoaded = true
        }
    }

    /// Ürünler araması (spec EK 2): şehir varsa önce şehrin anahtarlarıyla, sonuç yoksa bütün şehirlerde;
    /// son 30 gün ve her sorgu kelimesi eşleşmeli. Telefondaki kayıtlar "Senin" olarak eklenir.
    /// Havuz okunamazsa ve telefonda da sonuç yoksa hata fırlatır.
    func searchProducts(_ text: String, city: String?) async throws -> SearchResult {
        let now = Self.nowMillis
        guard let plan = MarketPrices.searchPlan(text, city: city, now: now) else {
            return SearchResult(rows: [], allCities: false)
        }
        var reports: [MarketPrices.PriceReport] = []
        var allCities = plan.cityTokens == nil
        var poolError: Error?
        if isAvailable {
            do {
                if let cityTokens = plan.cityTokens {
                    let inCity = try await fetchReports(cityTokens)
                    reports = MarketPrices.filterReports(inCity, words: plan.words, now: now)
                }
                if reports.isEmpty {
                    allCities = true
                    let everywhere = try await fetchReports(plan.globalTokens)
                    reports = MarketPrices.filterReports(everywhere, words: plan.words, now: now)
                }
            } catch {
                poolError = error
            }
        }
        let rows = MarketPrices.searchRows(words: plan.words, reports: reports, local: localItems, now: now)
        if rows.isEmpty, let poolError { throw poolError }
        return SearchResult(rows: rows, allCities: allCities)
    }

    private func fetchReports(_ tokens: [String]) async throws -> [MarketPrices.PriceReport] {
        let snapshot = try await pricesRef
            .whereField("tokens", arrayContainsAny: tokens)
            .limit(to: MarketPrices.searchQueryLimit)
            .getDocuments()
        return snapshot.documents.compactMap { Self.priceReport(id: $0.documentID, $0.data()) }
    }

    // MARK: Hesap silme

    /// Hesap silinirken: claim listesindeki her `prices/{id}` silinir (hata yutulur), sonra `priceClaims`,
    /// `labelKeys` ve `scanCredits`. `users/{uid}.deletingAt` önceden yazılmış olmalı (kurallar ona bakar).
    static func deleteUserData(uid: String) async throws {
        let db = Firestore.firestore()
        let userDoc = db.collection("users").document(uid)
        let claims = try await userDoc.collection(claimsCollection).getDocuments(source: .server).documents
        for claim in claims {
            do {
                try await db.collection(pricesCollection).document(claim.documentID).delete()
            } catch {
                print("MarketPriceRepository: fiyat raporu silinemedi: \(error)")
            }
        }
        for name in [claimsCollection, labelKeysCollection, creditsCollection] {
            let docs: [QueryDocumentSnapshot]
            if name == claimsCollection {
                docs = claims
            } else {
                docs = try await userDoc.collection(name).getDocuments(source: .server).documents
            }
            for start in stride(from: 0, to: docs.count, by: 400) {
                let batch = db.batch()
                for doc in docs[start..<min(start + 400, docs.count)] { batch.deleteDocument(doc.reference) }
                try await batch.commit()
            }
        }
    }

    // MARK: Yardımcılar

    private func withMeta(_ data: [String: Any]) -> [String: Any] {
        var copy = data
        copy["updatedAt"] = FieldValue.serverTimestamp()
        copy["updatedBy"] = CloudModels.source
        return copy
    }

    nonisolated private static func millis(_ value: Any?) -> Int64? {
        if let timestamp = value as? Timestamp { return Int64(timestamp.dateValue().timeIntervalSince1970 * 1000) }
        return CloudModels.int64(value)
    }

    nonisolated private static func priceReport(id: String, _ d: [String: Any]) -> MarketPrices.PriceReport? {
        guard let productName = CloudModels.nonEmpty(d["productName"]),
              let chain = CloudModels.string(d["chain"]),
              let price = CloudModels.double(d["price"]) else { return nil }
        return MarketPrices.PriceReport(
            id: CloudModels.string(d["id"]) ?? id,
            productKey: CloudModels.string(d["productKey"]) ?? (MarketPrices.productKey(productName) ?? id),
            productName: productName,
            price: price,
            currency: CloudModels.string(d["currency"]) ?? "TRY",
            chain: chain,
            storeName: CloudModels.nonEmpty(d["storeName"]),
            city: CloudModels.nonEmpty(d["city"]),
            source: CloudModels.string(d["source"]) ?? "",
            observedAt: CloudModels.int64(d["observedAt"]) ?? 0
        )
    }

    nonisolated private static func indexEntry(id: String, _ d: [String: Any]?) -> MarketPrices.IndexEntry? {
        guard let d,
              let chain = CloudModels.string(d["chain"]),
              let productKey = CloudModels.string(d["productKey"]),
              let price = CloudModels.double(d["price"]) else { return nil }
        return MarketPrices.IndexEntry(
            key: CloudModels.string(d["key"]) ?? id,
            chain: chain,
            productKey: productKey,
            productName: CloudModels.nonEmpty(d["productName"]) ?? productKey,
            storeName: CloudModels.nonEmpty(d["storeName"]),
            price: price,
            currency: CloudModels.string(d["currency"]) ?? "TRY",
            observedAt: CloudModels.int64(d["observedAt"]) ?? 0,
            lastAtMillis: millis(d["lastAt"]),
            count: CloudModels.int(d["count"]) ?? 1
        )
    }

    /// Sunucu onayı gereken adım: bağlantı koparsa sonsuza kadar beklemek yerine hata (spinner takılı kalmasın).
    private func withTimeout<T>(_ body: @escaping @MainActor () async throws -> T) async throws -> T {
        let gate = OnceGate()
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<T, Error>) in
            Task { @MainActor in
                do {
                    let value = try await body()
                    if gate.claim() { continuation.resume(returning: value) }
                } catch {
                    if gate.claim() { continuation.resume(throwing: error) }
                }
            }
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: Self.serverTimeoutNanos)
                if gate.claim() { continuation.resume(throwing: Timeout()) }
            }
        }
    }
}

/// Devam (continuation) yalnızca bir kez sürdürülsün: iş ya da zaman aşımı, hangisi önce gelirse.
@MainActor
private final class OnceGate {
    private var done = false

    func claim() -> Bool {
        if done { return false }
        done = true
        return true
    }
}
