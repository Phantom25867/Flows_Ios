import Foundation
import FirebaseFirestore

/// Kullanıcı verisinin Firestore ile anlık eşitlenmesi (iOS ↔ Android ↔ web). Android
/// `CloudSyncRepository` + `TransactionViewModel.startCloudSync` + `CloudSyncEffects` karşılığıdır.
///
/// Firestore asıl kaynaktır; SwiftData ve UserDefaults yerel kopyadır. Yazımlar beklenmez:
/// Firestore çevrimdışıyken önbelleğe yazar ve bağlantı gelince gönderir. Yapının ayrıntıları
/// Flows_Web deposundaki `docs/veri-modeli.md` belgesindedir.
@MainActor
final class CloudSync {
    static let transactions = "transactions"
    static let categories = "categories"
    static let subcategories = "subcategories"
    static let contributions = "savingsContributions"
    static let accounts = "accounts"
    static let assets = "assets"
    static let trades = "assetTrades"
    static let budget = "budget"
    static let settings = "settings"
    /// Bütün cihazlarda silinen otomatik tekrar kayıtları. Kuralları henüz yayınlanmamış olabilir; bu yüzden
    /// okuma/yazma hataları eşitleme hatası sayılmaz.
    static let autoDismissals = "autoRecordDismissals"
    /// Hesap silinirken temizlenen bütün alt koleksiyonlar.
    static let allCollections = [transactions, categories, subcategories, budget, contributions, settings, accounts, assets, trades]

    private static let batchLimit = 400
    private static let migratedKey = "cloud_migrated_v1"

    private let uid: String
    private weak var store: FinanceStore?
    private let db = Firestore.firestore()
    private var listeners: [ListenerRegistration] = []
    /// Buluttan gelen değişiklik yerele uygulanırken yerel değişiklik bildirimi yok sayılır (yankı olmasın).
    private var applyingRemote = false

    private var transactionMirror: CollectionMirror<CloudTransaction>?
    private var categoryMirror: CollectionMirror<CloudCategory>?
    private var subCategoryMirror: CollectionMirror<CloudSubCategory>?
    private var accountMirror: CollectionMirror<CloudAccount>?
    private var assetMirror: CollectionMirror<CloudAsset>?
    private var tradeMirror: CollectionMirror<CloudTrade>?
    private var contributionMirror: CollectionMirror<CloudContribution>?
    private var budgetMirror: DocMirror<CloudBudget>?
    private var settingsMirror: DocMirror<CloudSettings>?
    /// Ayar belgesinin ilk sunucu yanıtı görüldü mü (yerel yazımdan önceki hâli gösterir).
    private var settingsServerSeen = false
    private var dismissalsServerSeen = false

    init(uid: String, store: FinanceStore) {
        self.uid = uid
        self.store = store
    }

    private var userDoc: DocumentReference { db.collection("users").document(uid) }
    private func col(_ name: String) -> CollectionReference { userDoc.collection(name) }
    private var budgetDoc: DocumentReference { col(Self.budget).document("current") }
    private var settingsDoc: DocumentReference { col(Self.settings).document("preferences") }

    // MARK: Başlat / durdur

    func start() {
        guard listeners.isEmpty, let store else { return }

        transactionMirror = mirror(Self.transactions, read: { store.cloudTransactions() },
                                   apply: { store.applyCloudTransactions($0, deletes: $1) },
                                   onApplied: { fromCache in if !fromCache { store.autoRecordTransactionsReady = true } })
        categoryMirror = mirror(Self.categories, read: { store.cloudCategories() }, apply: { [weak self] in
            let skipped = store.applyCloudCategories($0, deletes: $1)
            self?.subCategoryMirror?.retry()
            return skipped
        })
        subCategoryMirror = mirror(Self.subcategories, read: { store.cloudSubCategories() },
                                   apply: { store.applyCloudSubCategories($0, deletes: $1) })
        accountMirror = mirror(Self.accounts, read: { store.cloudAccounts() },
                               apply: { store.applyCloudAccounts($0, deletes: $1) })
        assetMirror = mirror(Self.assets, read: { store.cloudAssets() }, apply: { [weak self] in
            let skipped = store.applyCloudAssets($0, deletes: $1)
            // Varlığı yeni gelen alım/satımlar şimdi uygulanabilir.
            self?.tradeMirror?.retry()
            return skipped
        })
        tradeMirror = mirror(Self.trades, read: { store.cloudTrades() },
                             apply: { store.applyCloudTrades($0, deletes: $1) })
        contributionMirror = mirror(Self.contributions, read: { store.cloudContributions() },
                                    apply: { store.applyCloudContributions($0, deletes: $1) })

        budgetMirror = DocMirror(
            alreadySynced: isSynced(Self.budget),
            readLocal: { store.cloudBudget() },
            isEmpty: \.isEmpty,
            applyLocal: { [weak self] value in self?.applying { store.applyCloudBudget(value) } },
            push: { [weak self] previous, value in self?.pushBudget(previous: previous, value) },
            onFirstSyncDone: { [weak self] in self?.markSynced(Self.budget) },
            // Henüz yazılmamış yerel düzenleme gelen bulut değeriyle ezilmez; alan bazında birleştirilir.
            merge: { CloudBudget.merged(previous: $0, remote: $1, local: $2) }
        )
        settingsMirror = DocMirror(
            alreadySynced: isSynced(Self.settings),
            readLocal: { store.cloudSettings() },
            isEmpty: { _ in false },
            applyLocal: { [weak self] value in self?.applying { store.applyCloudSettings(value) } },
            push: { [weak self] previous, value in
                let data = previous.map { value.patch(from: $0) } ?? value.toMap()
                if !data.isEmpty { self?.write(self?.settingsDoc, data, merge: true) }
            },
            onFirstSyncDone: { [weak self] in self?.markSynced(Self.settings) },
            merge: { CloudSettings.merged(previous: $0, remote: $1, local: $2) }
        )

        // Önce bağımlı olunan koleksiyonlar (kategori → alt kategori, varlık → alım/satım).
        listen(Self.categories, CloudCategory.self) { [weak self] in self?.categoryMirror?.onRemote($0, fromCache: $1) }
        listen(Self.subcategories, CloudSubCategory.self) { [weak self] in self?.subCategoryMirror?.onRemote($0, fromCache: $1) }
        listen(Self.accounts, CloudAccount.self) { [weak self] in self?.accountMirror?.onRemote($0, fromCache: $1) }
        listen(Self.assets, CloudAsset.self) { [weak self] in self?.assetMirror?.onRemote($0, fromCache: $1) }
        listen(Self.trades, CloudTrade.self) { [weak self] in self?.tradeMirror?.onRemote($0, fromCache: $1) }
        listen(Self.transactions, CloudTransaction.self) { [weak self] in self?.transactionMirror?.onRemote($0, fromCache: $1) }
        listen(Self.contributions, CloudContribution.self) { [weak self] in self?.contributionMirror?.onRemote($0, fromCache: $1) }
        listenDoc(budgetDoc) { [weak self] data, fromCache in
            self?.budgetMirror?.onRemote(data.map(CloudBudget.from), fromCache: fromCache)
        }
        listenDoc(settingsDoc) { [weak self] data, fromCache in
            guard let self, let store = self.store else { return }
            if !fromCache && !self.settingsServerSeen {
                self.settingsServerSeen = true
                if data != nil { store.cloudSettingsExist() }
            }
            self.settingsMirror?.onRemote(data.map { CloudSettings.from($0, fallback: store.cloudSettings()) }, fromCache: fromCache)
        }
        listenDismissals()
    }

    func stop() {
        listeners.forEach { $0.remove() }
        listeners = []
        transactionMirror = nil
        categoryMirror = nil
        subCategoryMirror = nil
        accountMirror = nil
        assetMirror = nil
        tradeMirror = nil
        contributionMirror = nil
        budgetMirror = nil
        settingsMirror = nil
        settingsServerSeen = false
        dismissalsServerSeen = false
    }

    /// Yerel veri değişti (SwiftData kaydı ya da UserDefaults alanları); farklar buluta yazılır.
    func localChanged() {
        guard !applyingRemote else { return }
        categoryMirror?.onLocal()
        subCategoryMirror?.onLocal()
        accountMirror?.onLocal()
        assetMirror?.onLocal()
        tradeMirror?.onLocal()
        transactionMirror?.onLocal()
        contributionMirror?.onLocal()
        budgetMirror?.onLocal()
        settingsMirror?.onLocal()
    }

    // MARK: Yardımcılar

    private func applying<R>(_ body: () -> R) -> R {
        applyingRemote = true
        defer { applyingRemote = false }
        return body()
    }

    private func mirror<T: CloudDocument>(_ collection: String, read: @escaping () -> [T],
                                          apply: @escaping ([T], [String]) -> Set<String>,
                                          onApplied: @escaping (Bool) -> Void = { _ in }) -> CollectionMirror<T> {
        CollectionMirror<T>(
            alreadySynced: isSynced(collection),
            onFirstSyncDone: { [weak self] in self?.markSynced(collection) },
            readLocal: read,
            applyLocal: { [weak self] upserts, deletes in
                self?.applying { apply(upserts, deletes) } ?? []
            },
            push: { [weak self] upserts, deletes in self?.push(collection, upserts: upserts, deletes: deletes) },
            onApplied: onApplied
        )
    }

    private func isSynced(_ collection: String) -> Bool {
        store?.prefs.bool(forKey: "cloud_synced_\(collection)") ?? false
    }

    private func markSynced(_ collection: String) {
        guard let prefs = store?.prefs else { return }
        prefs.set(true, forKey: "cloud_synced_\(collection)")
        // Bu cihazın verisi buluta ilk kez yüklendi; profilde bilgi amaçlı işaretlenir.
        if !prefs.bool(forKey: Self.migratedKey) {
            prefs.set(true, forKey: Self.migratedKey)
            userDoc.setData(["uid": uid, "cloudMigratedAt": FieldValue.serverTimestamp()], merge: true)
        }
    }

    private func listen<T: CloudDocument>(_ collection: String, _: T.Type, onUpdate: @escaping ([T], Bool) -> Void) {
        let registration = col(collection).addSnapshotListener(includeMetadataChanges: true) { [weak self] snapshot, error in
            if let error {
                print("CloudSync: \(collection) dinleyicisi hatası: \(error)")
                MainActor.assumeIsolated { self?.reportFailure() }
                return
            }
            guard let snapshot else { return }
            let docs = snapshot.documents.compactMap { T.from(id: $0.documentID, $0.data()) }
            let fromCache = snapshot.metadata.isFromCache
            // Firestore geri çağrıları ana kuyrukta gelir.
            MainActor.assumeIsolated { onUpdate(docs, fromCache) }
        }
        listeners.append(registration)
    }

    private func listenDoc(_ ref: DocumentReference, onUpdate: @escaping ([String: Any]?, Bool) -> Void) {
        let registration = ref.addSnapshotListener(includeMetadataChanges: true) { [weak self] snapshot, error in
            if let error {
                print("CloudSync: \(ref.path) dinleyicisi hatası: \(error)")
                MainActor.assumeIsolated { self?.reportFailure() }
                return
            }
            guard let snapshot else { return }
            let data = snapshot.exists ? snapshot.data() : nil
            let fromCache = snapshot.metadata.isFromCache
            MainActor.assumeIsolated { onUpdate(data, fromCache) }
        }
        listeners.append(registration)
    }

    private func withMeta(_ data: [String: Any]) -> [String: Any] {
        var copy = data
        copy["updatedAt"] = FieldValue.serverTimestamp()
        return copy
    }

    private func write(_ ref: DocumentReference?, _ data: [String: Any], merge: Bool) {
        ref?.setData(withMeta(data), merge: merge) { [weak self] error in
            if let error {
                print("CloudSync: \(ref?.path ?? "") yazılamadı: \(error)")
                MainActor.assumeIsolated { self?.reportFailure() }
            }
        }
    }

    /// Bütçe: bilinen bulut değeri varsa yalnızca değişen alanlar `updateData` ile yazılır (Android
    /// `pushBudget`); böylece çevrimdışı yapılan değişiklik başka cihazda değişen limitleri ezmez.
    /// İlk yazımda ya da belge bulutta yoksa tam belge yazılır.
    private func pushBudget(previous: CloudBudget?, _ value: CloudBudget) {
        guard let previous, let patch = value.patch(from: previous) else {
            write(budgetDoc, value.toMap(), merge: false)
            return
        }
        guard !patch.isEmpty else { return }
        var data = withMeta(patch)
        for (field, item) in data where item is CloudFieldDelete { data[field] = FieldValue.delete() }
        budgetDoc.updateData(data) { [weak self] error in
            guard let error else { return }
            MainActor.assumeIsolated {
                guard let self else { return }
                if (error as NSError).domain == FirestoreErrorDomain && FirestoreErrorCode.Code(rawValue: (error as NSError).code) == .notFound {
                    self.write(self.budgetDoc, value.toMap(), merge: false)
                } else {
                    print("CloudSync: bütçe yazılamadı: \(error)")
                    self.reportFailure()
                }
            }
        }
    }

    // MARK: Silinen otomatik tekrar kayıtları

    private func listenDismissals() {
        let registration = col(Self.autoDismissals).addSnapshotListener(includeMetadataChanges: true) { [weak self] snapshot, error in
            MainActor.assumeIsolated {
                guard let self, let store = self.store else { return }
                if let error {
                    // Kurallar henüz yayınlanmamış olabilir: otomatik kayıt yerel listeyle çalışır.
                    print("CloudSync: silinen otomatik kayıtlar okunamadı: \(error)")
                    store.cloudDismissedAutoRecords = store.cloudDismissedAutoRecords ?? []
                    return
                }
                guard let snapshot else { return }
                let fromCache = snapshot.metadata.isFromCache
                if fromCache && store.cloudDismissedAutoRecords == nil { return }
                let ids = Set(snapshot.documents.map(\.documentID).filter(CloudModels.isDismissalId))
                let firstServer = !fromCache && !self.dismissalsServerSeen
                if !fromCache { self.dismissalsServerSeen = true }
                store.cloudDismissedAutoRecords = ids
                guard firstServer else { return }
                // Bu sürümden önce yalnızca bu cihazda hatırlanan silmeler bir kez buluta taşınır;
                // saklama süresi dolanlar temizlenir.
                let today = Self.todayStamp()
                let local = Array(store.localDismissedAutoRecords)
                let staleLocal = Set(CloudModels.staleDismissals(local, todayStamp: today))
                let upload = local.filter { !ids.contains($0) && !staleLocal.contains($0) }
                if !upload.isEmpty { self.pushAutoRecordDismissals(upload) }
                let stale = CloudModels.staleDismissals(Array(ids), todayStamp: today)
                if !stale.isEmpty { self.deleteDismissals(stale) }
            }
        }
        listeners.append(registration)
    }

    /// Silinen otomatik kayıtları buluta yazar; hata yalnızca konsola yazılır.
    func pushAutoRecordDismissals(_ ids: [String]) {
        let valid = Array(Set(ids.filter(CloudModels.isDismissalId))).sorted()
        stride(from: 0, to: valid.count, by: Self.batchLimit).forEach { start in
            let batch = db.batch()
            for id in valid[start..<min(start + Self.batchLimit, valid.count)] {
                batch.setData(withMeta(CloudModels.dismissalMap(id)), forDocument: col(Self.autoDismissals).document(id))
            }
            batch.commit { error in
                if let error { print("CloudSync: silinen otomatik kayıt yazılamadı: \(error)") }
            }
        }
    }

    /// Geri alınan silmenin silme kayıtlarını kaldırır (kurallar sahibine silme izni verir); hata yalnızca günlüğe yazılır.
    func removeAutoRecordDismissals(_ ids: [String]) {
        deleteDismissals(Array(Set(ids.filter(CloudModels.isDismissalId))).sorted())
    }

    private func deleteDismissals(_ ids: [String]) {
        stride(from: 0, to: ids.count, by: Self.batchLimit).forEach { start in
            let batch = db.batch()
            for id in ids[start..<min(start + Self.batchLimit, ids.count)] {
                batch.deleteDocument(col(Self.autoDismissals).document(id))
            }
            batch.commit { error in
                if let error { print("CloudSync: eski silme kayıtları temizlenemedi: \(error)") }
            }
        }
    }

    /// Bugünün gün damgası (yyyyMMdd), otomatik kayıt kimlikleriyle aynı biçimde (yerel saat).
    private static func todayStamp() -> Int {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        return (c.year ?? 0) * 10000 + (c.month ?? 0) * 100 + (c.day ?? 0)
    }

    /// Reddedilen yazım veya kopan dinleyici kullanıcıya gösterilir (Firestore geri çağrıları ana kuyrukta gelir).
    private func reportFailure() {
        store?.cloudSyncError = true
    }

    /// Toplu yazım (bir toplu yazım en fazla 500 işlem alır; 400'lük parçalar kullanılır).
    private func push<T: CloudDocument>(_ collection: String, upserts: [T], deletes: [String]) {
        let ref = col(collection)
        let ops: [(DocumentReference, [String: Any]?)] =
            upserts.map { (ref.document($0.id), $0.toMap()) } + deletes.map { (ref.document($0), nil) }
        stride(from: 0, to: ops.count, by: Self.batchLimit).forEach { start in
            let batch = db.batch()
            for (doc, data) in ops[start..<min(start + Self.batchLimit, ops.count)] {
                if let data { batch.setData(withMeta(data), forDocument: doc) } else { batch.deleteDocument(doc) }
            }
            batch.commit { [weak self] error in
                if let error {
                    print("CloudSync: \(collection) yazımı başarısız: \(error)")
                    MainActor.assumeIsolated { self?.reportFailure() }
                }
            }
        }
    }

    // MARK: Hesap silme

    /// Kullanıcının Firestore'daki bütün verisini siler. Sıra `docs/veri-modeli.md` → "Hesap silme"
    /// ile aynıdır: önce deletingAt, sonra alt koleksiyonlar, en son profil. Yazımlar beklenir;
    /// sunucuya ulaşılamazsa hata fırlatır ve kullanıcı yeniden deneyebilir.
    static func deleteAllUserData(uid: String) async throws {
        let db = Firestore.firestore()
        let userDoc = db.collection("users").document(uid)
        try await userDoc.setData(["uid": uid, "deletingAt": FieldValue.serverTimestamp()], merge: true)
        // Ortak fiyatlar: önce sahiplenilen prices raporları, sonra priceClaims, labelKeys, scanCredits.
        try await MarketPriceRepository.deleteUserData(uid: uid)
        for name in allCollections {
            try await deleteCollection(userDoc.collection(name), db: db)
        }
        // Kuralları henüz yayınlanmamış olabilecek yeni koleksiyon: hata hesap silmeyi durdurmaz.
        do {
            try await deleteCollection(userDoc.collection(autoDismissals), db: db)
        } catch {
            print("CloudSync: silinen otomatik kayıtlar silinemedi: \(error)")
        }
        try await userDoc.delete()
    }

    private static func deleteCollection(_ ref: CollectionReference, db: Firestore) async throws {
        let docs = try await ref.getDocuments(source: .server).documents
        for start in stride(from: 0, to: docs.count, by: batchLimit) {
            let batch = db.batch()
            for doc in docs[start..<min(start + batchLimit, docs.count)] { batch.deleteDocument(doc.reference) }
            try await batch.commit()
        }
    }
}
