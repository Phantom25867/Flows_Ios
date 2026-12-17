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
    private static let serverTimeoutNanos: UInt64 = 20_000_000_000
    private static let cardRefreshSeconds: TimeInterval = 300

    /// Ana sayfa kartındaki bir ürün: kullanıcının son paylaştığı ürün ve en ucuz zinciri.
    struct CardEntry: Identifiable, Equatable {
        let productKey: String
        let productName: String
        let cheapest: MarketPrices.IndexEntry?
        var id: String { productKey }
    }

    /// Fiyat listesindeki bir ürün: zincir fiyatları ucuzdan pahalıya.
    struct ProductPrices: Identifiable, Equatable {
        let productKey: String
        let productName: String
        let entries: [MarketPrices.IndexEntry]
        var id: String { productKey }
    }

    /// Etiket paylaşımında hak kurallarla reddedildi (saat farkı / yarış); hak olmadan yeniden denenir.
    private struct EarnDenied: Error { let credits: ScanCreditsState }
    private struct Invalid: Error {}
    private struct Timeout: Error {}

    let uid: String
    /// Son okunan tarama hakkı durumu (canlı dinlenir).
    private(set) var credits = ScanCreditsState()
    private(set) var creditsLoaded = false
    private(set) var cardEntries: [CardEntry] = []
    private(set) var cardLoaded = false

    @ObservationIgnored private var creditsListener: ListenerRegistration?
    @ObservationIgnored private var cardRefreshedAt: Date?

    init(uid: String) {
        self.uid = uid
    }

    // Firestore yalnızca kullanıldığında açılır (Firebase yapılandırılmamış ortamda çökmesin).
    /// Firebase yapılandırılmamışsa (GoogleService-Info.plist yok) Firestore'a hiç dokunulmaz.
    private var isAvailable: Bool { FirebaseApp.app() != nil }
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
            if let snapshot = try? await stateRef.getDocument() {
                credits = ScanCreditsState.from(snapshot.exists ? snapshot.data(with: .estimate) : nil)
            }
            guard let next = ScanCredits.afterSpend(credits, now: Self.nowMillis) else { return }
            credits = next
            stateRef.setData(withMeta(next.toMap())) { error in
                if let error { print("MarketPriceRepository: tarama hakkı yazılamadı: \(error)") }
            }
        }
    }

    // MARK: Etiket paylaşımı

    /// Raf etiketinden fiyat paylaşır; kurallar izin verirse 1 tarama hakkı kazanılır.
    /// [chainId]: bilinen zincir; "Diğer" için nil ve [storeName] kullanıcının yazdığı ad.
    func shareLabel(productName: String, price: Double, chainId: String?, storeName: String?, currency: String) async
        -> MarketPrices.LabelOutcome {
        guard isAvailable else { return .failed }
        let name = MarketPrices.clippedName(productName, max: MarketPrices.maxProductName)
        let store = chainId == nil ? storeName.map { MarketPrices.clippedName($0, max: MarketPrices.maxStoreName) } : nil
        let rounded = MarketPrices.roundedPrice(price)
        guard !name.isEmpty, let productKey = MarketPrices.productKey(name),
              let chain = MarketPrices.chainKey(chainId: chainId, storeName: store),
              MarketPrices.isValidPrice(rounded) else { return .failed }
        let report = Report(productKey: productKey, productName: name, price: rounded,
                            currency: CloudModels.currency(currency), chain: chain,
                            storeName: (store?.isEmpty ?? true) ? nil : store, source: "label", observedAt: Self.nowMillis)
        do {
            let decision = try await withTimeout { try await self.writeLabel(report, allowEarn: true) }
            return MarketPrices.LabelOutcome.from(decision)
        } catch let denied as EarnDenied {
            // 5. adım: bir kez etiket anahtarı ve hak OLMADAN yeniden denenir; sonuç "hak verilmedi".
            do {
                let retry = try await withTimeout { try await self.writeLabel(report, allowEarn: false) }
                if !retry.inBand { return .outlier }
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
        let source: String
        let observedAt: Int64

        var key: String { MarketPrices.indexKey(chain: chain, productKey: productKey) }
    }

    /// 1–4. adımlar: oku, karar ver, tek batch yaz.
    private func writeLabel(_ report: Report, allowEarn: Bool) async throws -> MarketPrices.LabelDecision {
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
        // Kart kullanıcının son paylaştıklarını gösterir; bir sonraki görünüşte yenilenir.
        cardRefreshedAt = nil
        return decision
    }

    /// `prices` + `priceClaims` (+ aralıktaysa `priceIndex`) yazımlarını batch'e ekler.
    private func addReport(_ report: Report, id: String, existing: MarketPrices.IndexEntry?, inBand: Bool, to batch: WriteBatch) {
        let storeName: Any = report.storeName ?? NSNull()
        batch.setData([
            "id": id,
            "productKey": report.productKey,
            "productName": report.productName,
            "price": report.price,
            "currency": report.currency,
            "chain": report.chain,
            "storeName": storeName,
            // Konum izni istenmez; şehir şimdilik hep boş.
            "city": NSNull(),
            "source": report.source,
            "observedAt": report.observedAt,
            "createdAt": FieldValue.serverTimestamp(),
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

    // MARK: Fişten paylaşım

    /// Bilinen zincirli fişin ürün fiyatlarını arka planda paylaşır (ayar açıksa çağrılır).
    /// Her ürün ayrı batch: prices(source='receipt') + priceClaims + (aralıktaysa) priceIndex; hak yazılmaz.
    /// Kişisel veri (kart, isim, fiş no, adres, toplam, ödeme yöntemi) gönderilmez.
    func shareReceipt(_ result: ReceiptScanResult) {
        guard isAvailable, let chain = result.chainId else { return }
        let items = MarketPrices.receiptShareItems(result.items)
        guard !items.isEmpty else { return }
        let currency = CloudModels.currency(result.currencyCode)
        // iOS fiş ayrıştırıcısı tarih okumaz; fiyatın görüldüğü an tarama anıdır.
        let observedAt = Self.nowMillis
        Task { @MainActor in
            for item in items {
                let report = Report(productKey: item.productKey, productName: item.productName, price: item.price,
                                    currency: currency, chain: chain, storeName: nil, source: "receipt", observedAt: observedAt)
                let snapshot = try? await indexRef.document(report.key).getDocument()
                let existing = (snapshot?.exists ?? false) ? Self.indexEntry(id: report.key, snapshot?.data(with: .estimate)) : nil
                let inBand = MarketPrices.isInBand(price: report.price, currency: currency, existing: existing, now: Self.nowMillis)
                let batch = db.batch()
                addReport(report, id: MarketPrices.newReportId(), existing: existing, inBand: inBand, to: batch)
                batch.commit { error in
                    if let error { print("MarketPriceRepository: fiş fiyatı paylaşılamadı: \(error)") }
                }
            }
            cardRefreshedAt = nil
        }
    }

    // MARK: Okuma

    /// Ana sayfa kartı: kullanıcının son paylaştığı en çok 3 ürün için en ucuz zincir.
    func refreshCard(force: Bool = false) async {
        guard isAvailable else { cardLoaded = true; return }
        if !force, let last = cardRefreshedAt, Date().timeIntervalSince(last) < Self.cardRefreshSeconds { return }
        cardRefreshedAt = Date()
        do {
            let claims = try await claimsRef.order(by: "createdAt", descending: true).limit(to: 15).getDocuments()
            var products: [(key: String, name: String)] = []
            for claim in claims.documents where products.count < 3 {
                let report = try await pricesRef.document(claim.documentID).getDocument()
                guard let data = report.data(), let key = data["productKey"] as? String,
                      !products.contains(where: { $0.key == key }) else { continue }
                products.append((key, (data["productName"] as? String) ?? key))
            }
            var entries: [CardEntry] = []
            let now = Self.nowMillis
            for product in products {
                let snapshot = try await indexRef.whereField("productKey", isEqualTo: product.key).limit(to: 50).getDocuments()
                let list = snapshot.documents.compactMap { Self.indexEntry(id: $0.documentID, $0.data(with: .estimate)) }
                entries.append(CardEntry(productKey: product.key, productName: product.name,
                                         cheapest: MarketPrices.cheapestForCard(list, now: now)))
            }
            cardEntries = entries
        } catch {
            print("MarketPriceRepository: kart okunamadı: \(error)")
            cardRefreshedAt = nil
        }
        cardLoaded = true
    }

    /// Fiyat listesi: arama metninin ürün anahtarıyla başlayan ürünler; arama boşsa son güncellenenler.
    func search(_ text: String) async throws -> [ProductPrices] {
        guard isAvailable else { throw Invalid() }
        let documents: [QueryDocumentSnapshot]
        if let prefix = MarketPrices.productKey(text) {
            documents = try await indexRef
                .whereField("productKey", isGreaterThanOrEqualTo: prefix)
                .whereField("productKey", isLessThan: prefix + "\u{f8ff}")
                .order(by: "productKey")
                .limit(to: 200)
                .getDocuments().documents
        } else {
            documents = try await indexRef.order(by: "lastAt", descending: true).limit(to: 60).getDocuments().documents
        }
        let entries = documents.compactMap { Self.indexEntry(id: $0.documentID, $0.data(with: .estimate)) }
        let now = Self.nowMillis
        var order: [String] = []
        var groups: [String: [MarketPrices.IndexEntry]] = [:]
        for entry in entries {
            if groups[entry.productKey] == nil { order.append(entry.productKey) }
            groups[entry.productKey, default: []].append(entry)
        }
        return order.compactMap { key in
            guard let group = groups[key] else { return nil }
            let newest = group.max { $0.observedAt < $1.observedAt }
            return ProductPrices(productKey: key, productName: newest?.productName ?? key,
                                 entries: MarketPrices.chainPrices(group, now: now))
        }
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
