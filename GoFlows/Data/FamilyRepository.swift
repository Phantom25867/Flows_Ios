import Foundation
import Observation
import FirebaseFirestore

/// Aile bütçesinin Firestore katmanı (`households`, `invites`); Android `FamilyRepository.kt` karşılığı.
///
/// - Kullanıcının ailesi `whereField("memberUids", arrayContains: uid)` ile canlı dinlenir; aile
///   değişince işlem ve limit dinleyicileri yeni aileye bağlanır.
/// - İşlem ve limit yazımları beklenmez (Firestore çevrimdışıyken önbelleğe yazar).
/// - Üyelik adımları (kurma, katılma, ayrılma, çıkarma, silme) sunucu onayını bekler; bağlantı yoksa
///   zaman aşımıyla `FamilyError.offline` fırlatır ve arayüz kullanıcıya söyler.
/// - Katılma, ayrılma ve üye çıkarma `updateData` ile alan güncellemesidir (arrayUnion / arrayRemove,
///   `memberNames.<uid>`, `FieldValue.delete()`); iki üyenin aynı anda yaptığı değişiklik birbirini ezmez.
///   Ayrılan ya da çıkarılan üyenin adı aynı yazımda `formerNames.<uid>` olarak saklanır (hesap silinirken saklanmaz).
///
/// Ayrıntılar: Flows_Web `docs/veri-modeli.md` → "Aile bütçesi".
@MainActor
@Observable
final class FamilyRepository {
    typealias Household = FamilyModels.Household
    typealias FamilyTransaction = FamilyModels.FamilyTransaction
    typealias Invite = FamilyModels.Invite

    enum JoinResult { case joined, invalidCode, notFound, expired, alreadyInFamily, fullOrDenied }

    enum FamilyError: Error {
        /// Bağlantı yok ya da sunucu cevap vermedi.
        case offline
        /// Kullanıcı zaten bir aileye üye (bir kullanıcı en çok bir aileye üye olur).
        case alreadyInFamily
        case noFamily
        case noFreeInviteCode
    }

    static let households = "households"
    static let invites = "invites"
    static let transactionsCollection = "transactions"
    static let budgetCollection = "budget"
    private static let batchLimit = 400
    private static let inviteAttempts = 5
    private static let serverTimeoutNanos: UInt64 = 20_000_000_000
    private static let invitesKey = "family_invite_codes"
    /// Ayarlar → Gizlilik: aile kayıtlarının CSV'sini Drive'a ya da başka uygulamalara göndermeye izin
    /// (cihaza özel, varsayılan kapalı). Telefona kaydetmek bu izne bağlı değildir.
    nonisolated static let externalShareKey = "family_external_share_allowed"

    // MARK: Durum

    /// İlk sunucu cevabı (ya da önbellekte bulunan aile) gelene kadar true.
    private(set) var loading = true
    private(set) var household: Household?
    /// Tarihe göre yeniden eskiye.
    private(set) var transactions: [FamilyTransaction] = []
    private(set) var limits: [String: Double] = [:]
    /// Bir dinleyici ya da arka plan yazımı hata verdiyse true.
    private(set) var syncError = false

    let uid: String
    /// Kullanıcının açtığı davet kodları burada hatırlanır; aile silinirken bunlar da silinir (kodlar listelenemez).
    private let prefs: UserDefaults?
    /// Misafirde aile ile ilgili hiçbir uzak çağrı yapılmaz.
    private var remote: Bool { !GuestSession.isGuestUser(uid) }
    private let db = Firestore.firestore()
    @ObservationIgnored private var householdListener: ListenerRegistration?
    @ObservationIgnored private var childListeners: [ListenerRegistration] = []
    @ObservationIgnored private var attachedHouseholdId: String?

    init(uid: String, prefs: UserDefaults?) {
        self.uid = uid
        self.prefs = prefs
    }

    private var householdsRef: CollectionReference { db.collection(Self.households) }
    private var invitesRef: CollectionReference { db.collection(Self.invites) }
    private func householdRef(_ hid: String) -> DocumentReference { householdsRef.document(hid) }
    private func transactionsRef(_ hid: String) -> CollectionReference { householdRef(hid).collection(Self.transactionsCollection) }
    private func budgetRef(_ hid: String) -> DocumentReference { householdRef(hid).collection(Self.budgetCollection).document("current") }

    // MARK: Dinleme

    func start() {
        // Misafir hesapsızdır; aile (ortak bütçe) bulut özelliğidir, dinleyici açılmaz.
        guard remote, householdListener == nil else { return }
        let uid = self.uid
        householdListener = householdsRef.whereField("memberUids", arrayContains: uid)
            .addSnapshotListener(includeMetadataChanges: true) { [weak self] snapshot, error in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if let error {
                        print("FamilyRepository: aile dinleyicisi hatası: \(error)")
                        self.loading = false
                        self.syncError = true
                        return
                    }
                    guard let snapshot else { return }
                    // Bir kullanıcı tek aileye üye olur; yine de birden çok gelirse en eskisi seçilir.
                    let found = snapshot.documents
                        .compactMap { FamilyModels.household(id: $0.documentID, $0.data()) }
                        .filter { $0.isMember(uid) }
                        .min { $0.createdAt < $1.createdAt }
                    // Önbellek boşsa sunucu cevabı beklenir (yoksa aile varken bir an "aile yok" görünür).
                    let stillLoading = snapshot.metadata.isFromCache && found == nil
                    self.onHousehold(found, loading: stillLoading)
                }
            }
    }

    func stop() {
        householdListener?.remove()
        householdListener = nil
        detachChildren()
    }

    private func onHousehold(_ found: Household?, loading: Bool) {
        if found?.id != attachedHouseholdId {
            detachChildren()
            transactions = []
            limits = [:]
            if let found { attachChildren(found.id) }
        }
        if household != found { household = found }
        self.loading = loading
    }

    private func attachChildren(_ hid: String) {
        attachedHouseholdId = hid
        let txListener = transactionsRef(hid).addSnapshotListener { [weak self] snapshot, error in
            MainActor.assumeIsolated {
                guard let self, self.attachedHouseholdId == hid else { return }
                if let error {
                    // Aileden çıkarılınca okuma izni kalkar; liste boşaltılır.
                    print("FamilyRepository: aile işlemleri dinleyicisi hatası: \(error)")
                    self.transactions = []
                    return
                }
                guard let snapshot else { return }
                self.transactions = snapshot.documents
                    .compactMap { FamilyModels.transaction(id: $0.documentID, $0.data()) }
                    .sorted { $0.item.timestampMillis > $1.item.timestampMillis }
            }
        }
        let budgetListener = budgetRef(hid).addSnapshotListener { [weak self] snapshot, error in
            MainActor.assumeIsolated {
                guard let self, self.attachedHouseholdId == hid else { return }
                if let error {
                    print("FamilyRepository: aile limitleri dinleyicisi hatası: \(error)")
                    return
                }
                self.limits = FamilyModels.limits(from: (snapshot?.exists ?? false) ? snapshot?.data() : nil)
            }
        }
        childListeners = [txListener, budgetListener]
    }

    private func detachChildren() {
        childListeners.forEach { $0.remove() }
        childListeners = []
        attachedHouseholdId = nil
    }

    // MARK: Aile kurma ve davet

    /// Yeni aile kurar; kullanıcı zaten bir aileye üyeyse `FamilyError.alreadyInFamily` fırlatır.
    /// [periodStartDay] kurucunun kişisel bütçe dönemi başlangıç günüdür; ailenin ortak günü olur.
    func createHousehold(name: String, myName: String, mainCurrency: String, periodStartDay: Int) async throws {
        guard remote else { throw FamilyError.offline }
        if household != nil { throw FamilyError.alreadyInFamily }
        let existing = try await findMyHouseholdsOnServer()
        if !existing.isEmpty { throw FamilyError.alreadyInFamily }
        let id = UUID().uuidString.lowercased()
        let data = withMeta(FamilyModels.newHouseholdMap(id: id, name: name, ownerUid: uid, ownerName: myName,
                                                         mainCurrency: mainCurrency, createdAt: .nowMillis,
                                                         periodStartDay: periodStartDay))
        let ref = householdRef(id)
        try await awaitServer { try await ref.setData(data) }
    }

    /// Yeni davet kodu üretir (çakışırsa başka kod dener) ve 7 gün geçerli olarak yazar.
    func createInvite() async throws -> Invite {
        guard let household else { throw FamilyError.noFamily }
        for _ in 0..<Self.inviteAttempts {
            let code = FamilyModels.generateInviteCode()
            let ref = invitesRef.document(code)
            let exists = try await awaitServer { try await ref.getDocument(source: .server).exists }
            if exists { continue }
            let invite = FamilyModels.newInvite(code: code, householdId: household.id, createdBy: uid, now: .nowMillis)
            let data = FamilyModels.inviteToMap(invite)
            try await awaitServer { try await ref.setData(data) }
            rememberInvite(household.id, code)
            return invite
        }
        throw FamilyError.noFreeInviteCode
    }

    /// Davet koduyla aileye katılır. Ağ hatasında `FamilyError.offline` fırlatır.
    func join(rawCode: String, myName: String) async throws -> JoinResult {
        guard remote else { throw FamilyError.offline }
        let code = FamilyModels.normalizeInviteCode(rawCode)
        guard FamilyModels.isValidInviteCode(code) else { return .invalidCode }
        if household != nil { return .alreadyInFamily }
        let existing = try await findMyHouseholdsOnServer()
        if !existing.isEmpty { return .alreadyInFamily }
        let ref = invitesRef.document(code)
        let raw: [String: Any]? = try await awaitServerRaw {
            let snap = try await ref.getDocument(source: .server)
            return snap.exists ? snap.data() : nil
        }
        guard let raw, let invite = FamilyModels.invite(code: code, raw) else { return .notFound }
        guard invite.isValid(now: .nowMillis) else { return .expired }
        // Katılan kişi aileyi henüz okuyamaz; yalnızca kendini ekleyen alan güncellemesi yapılır.
        // Aile doluysa (6 üye) ya da kod geçersizse kurallar reddeder.
        let updates = withMeta([
            "memberUids": FieldValue.arrayUnion([uid]),
            FamilyModels.memberNameField(uid): FamilyModels.cleanMemberName(myName),
            "joinCode": code
        ])
        let target = householdRef(invite.householdId)
        do {
            try await awaitServer { try await target.updateData(updates) }
            return .joined
        } catch {
            switch Self.firestoreCode(error) {
            case .some(.notFound): return .notFound
            case .some(.permissionDenied): return .fullOrDenied
            default: throw error
            }
        }
    }

    // MARK: Üyelik

    /// Aileden ayrılır. Yönetici yöneticiliği en eski üyeye devreder; son üye ayrılırken aile silinir.
    func leave() async throws {
        guard let household else { return }
        try await leaveHousehold(household, keepName: true)
    }

    /// [keepName]: adı eski üye adı olarak saklanır, eklediği kayıtlarda görünmeye devam eder
    /// (hesap silinirken false: ad saklanmaz).
    private func leaveHousehold(_ household: Household, keepName: Bool) async throws {
        guard let successor = household.successor(for: uid) else {
            try await deleteHouseholdData(household)
            return
        }
        var updates: [String: Any] = [
            "memberUids": FieldValue.arrayRemove([uid]),
            FamilyModels.memberNameField(uid): FieldValue.delete()
        ]
        if keepName, let former = FamilyModels.formerNameToKeep(household, uid: uid) {
            updates[FamilyModels.formerNameField(uid)] = former
        }
        if household.isOwner(uid) { updates["ownerUid"] = successor }
        let data = withMeta(updates)
        let ref = householdRef(household.id)
        try await awaitServer { try await ref.updateData(data) }
    }

    /// Yönetici başka bir üyeyi aileden çıkarır; üyenin adı eski üye adı olarak saklanır.
    func removeMember(_ memberUid: String) async throws {
        guard let household, household.isOwner(uid), memberUid != uid else { return }
        var updates: [String: Any] = [
            "memberUids": FieldValue.arrayRemove([memberUid]),
            FamilyModels.memberNameField(memberUid): FieldValue.delete()
        ]
        if let former = FamilyModels.formerNameToKeep(household, uid: memberUid) {
            updates[FamilyModels.formerNameField(memberUid)] = former
        }
        let data = withMeta(updates)
        let ref = householdRef(household.id)
        try await awaitServer { try await ref.updateData(data) }
    }

    /// Yöneticiliği başka bir üyeye devreder.
    func transferAdmin(to memberUid: String) async throws {
        guard let household, household.isOwner(uid), household.isMember(memberUid), memberUid != uid else { return }
        let data = withMeta(["ownerUid": memberUid])
        let ref = householdRef(household.id)
        try await awaitServer { try await ref.updateData(data) }
    }

    /// Ailenin adını değiştirir (her üye yapabilir).
    func rename(_ name: String) async throws {
        guard let household else { return }
        let clean = FamilyModels.cleanFamilyName(name)
        guard !clean.isEmpty else { return }
        let data = withMeta(["name": clean])
        let ref = householdRef(household.id)
        try await awaitServer { try await ref.updateData(data) }
    }

    /// Ailenin ortak dönem başlangıç gününü değiştirir (yalnızca yönetici; kurallar diğer üyeleri reddeder).
    func updatePeriodStartDay(_ day: Int) async throws {
        guard let household, household.isOwner(uid) else { return }
        let data = withMeta(FamilyModels.periodStartDayUpdate(day))
        let ref = householdRef(household.id)
        try await awaitServer { try await ref.updateData(data) }
    }

    /// Yönetici aileyi siler: işlemler, limitler, bilinen davet kodları, en son aile belgesi.
    func deleteHousehold() async throws {
        guard let household, household.isOwner(uid) else { return }
        try await deleteHouseholdData(household)
    }

    private func deleteHouseholdData(_ household: Household) async throws {
        let hid = household.id
        let db = self.db
        let txRef = transactionsRef(hid)
        let budget = budgetRef(hid)
        try await awaitServer {
            let docs = try await txRef.getDocuments(source: .server).documents
            for start in stride(from: 0, to: docs.count, by: Self.batchLimit) {
                let batch = db.batch()
                for doc in docs[start..<min(start + Self.batchLimit, docs.count)] { batch.deleteDocument(doc.reference) }
                try await batch.commit()
            }
            try await budget.delete()
        }
        // Davet kodları listelenemez: bu cihazda açılanlar ve son katılımda kullanılan kod silinir.
        // Silinemeyen (başkasının açtığı) kodlar en geç 7 günde geçersiz olur.
        let codes = Set(knownInvites(hid) + [household.joinCode].compactMap { $0 }).filter(FamilyModels.isValidInviteCode)
        for code in codes {
            let ref = invitesRef.document(code)
            do {
                try await awaitServer { try await ref.delete() }
            } catch {
                print("FamilyRepository: davet kodu silinemedi: \(error)")
            }
        }
        let ref = householdRef(hid)
        try await awaitServer { try await ref.delete() }
        forgetInvites(hid)
    }

    /// Hesap silinmeden önce: tek üyeyse aile silinir, yöneticiyse yöneticilik en eski diğer üyeye
    /// devredilip ayrılınır, değilse yalnızca ayrılınır. Kullanıcının eklediği aile işlemleri ailede kalır;
    /// adı eski üye adı olarak saklanmaz (kayıtlarda "Eski üye" görünür).
    func leaveAllForAccountDeletion() async throws {
        stop()
        for household in try await findMyHouseholdsOnServer() {
            try await leaveHousehold(household, keepName: false)
        }
    }

    private func findMyHouseholdsOnServer() async throws -> [Household] {
        let query = householdsRef.whereField("memberUids", arrayContains: uid)
        let uid = self.uid
        return try await awaitServer {
            try await query.getDocuments(source: .server).documents
                .compactMap { FamilyModels.household(id: $0.documentID, $0.data()) }
                .filter { $0.isMember(uid) }
        }
    }

    // MARK: İşlemler ve limitler (beklenmeyen yazımlar)

    /// Kaydı bu kullanıcı düzenleyip silebilir mi: yalnızca ekleyen ya da yönetici.
    func canEdit(_ tx: FamilyTransaction) -> Bool {
        household?.canEdit(tx, by: uid) ?? false
    }

    /// İşlemi kaydeder; yeni kayıtta ekleyen bu kullanıcıdır, düzenlemede ekleyen değişmez.
    /// Başkasının kaydını yalnızca yönetici değiştirebilir (kurallar da reddeder).
    func saveTransaction(_ tx: FamilyTransaction) {
        guard let household else { return }
        var copy = tx
        if copy.createdBy.isEmpty { copy.createdBy = uid }
        guard household.canEdit(copy, by: uid) else { return }
        transactionsRef(household.id).document(copy.id)
            .setData(withMeta(FamilyModels.transactionToMap(copy))) { [weak self] error in
                guard let error else { return }
                MainActor.assumeIsolated { self?.reportError("Aile işlemi yazılamadı", error) }
            }
    }

    func deleteTransaction(_ id: String) {
        guard let household else { return }
        if let tx = transactions.first(where: { $0.id == id }), !household.canEdit(tx, by: uid) { return }
        transactionsRef(household.id).document(id).delete { [weak self] error in
            guard let error else { return }
            MainActor.assumeIsolated { self?.reportError("Aile işlemi silinemedi", error) }
        }
    }

    /// Aile limitlerini bu kullanıcı değiştirebilir mi: yalnızca yönetici.
    var canEditLimits: Bool {
        household?.canEditLimits(by: uid) ?? false
    }

    /// Limitleri yazar; yalnızca yönetici (kurallar da diğer üyeleri reddeder).
    func saveLimits(_ limits: [String: Double]) {
        guard let household, household.canEditLimits(by: uid) else { return }
        budgetRef(household.id).setData(withMeta(FamilyModels.budgetToMap(limits))) { [weak self] error in
            guard let error else { return }
            MainActor.assumeIsolated { self?.reportError("Aile limitleri yazılamadı", error) }
        }
    }

    func clearSyncError() { syncError = false }

    // MARK: Yardımcılar

    private func reportError(_ message: String, _ error: Error) {
        print("FamilyRepository: \(message): \(error)")
        syncError = true
    }

    private func withMeta(_ data: [String: Any]) -> [String: Any] {
        var copy = data
        copy["updatedAt"] = FieldValue.serverTimestamp()
        copy["updatedBy"] = CloudModels.source
        return copy
    }

    /// Sunucu kuralları işlemi reddetti mi (ör. kurallar güncel değil)?
    nonisolated static func isPermissionDenied(_ error: Error) -> Bool {
        firestoreCode(error) == .permissionDenied
    }

    nonisolated private static func firestoreCode(_ error: Error) -> FirestoreErrorCode.Code? {
        let ns = error as NSError
        guard ns.domain == FirestoreErrorDomain else { return nil }
        return FirestoreErrorCode.Code(rawValue: ns.code)
    }

    /// Sunucu onayı gereken adımlar: bağlantı yoksa sonsuza kadar beklemek yerine `FamilyError.offline`.
    private func awaitServer<T: Sendable>(_ body: @escaping @MainActor () async throws -> T) async throws -> T {
        try await awaitServerRaw(body)
    }

    /// [awaitServer] ile aynı; sonuç Sendable olmayabilir (ör. belge verisi), ana iş parçacığında kalır.
    private func awaitServerRaw<T>(_ body: @escaping @MainActor () async throws -> T) async throws -> T {
        let gate = ResumeGate()
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<T, Error>) in
            let work = Task { @MainActor in
                do {
                    let value = try await body()
                    if gate.claim() { continuation.resume(returning: value) }
                } catch {
                    if gate.claim() {
                        continuation.resume(throwing: Self.firestoreCode(error) == .unavailable ? FamilyError.offline : error)
                    }
                }
            }
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: Self.serverTimeoutNanos)
                if gate.claim() {
                    work.cancel()
                    continuation.resume(throwing: FamilyError.offline)
                }
            }
        }
    }

    private func knownInvites(_ hid: String) -> [String] {
        (prefs?.stringArray(forKey: Self.invitesKey) ?? [])
            .filter { $0.hasPrefix("\(hid):") }
            .map { String($0.dropFirst(hid.count + 1)) }
    }

    private func rememberInvite(_ hid: String, _ code: String) {
        guard let prefs else { return }
        var all = prefs.stringArray(forKey: Self.invitesKey) ?? []
        let entry = "\(hid):\(code)"
        if !all.contains(entry) { all.append(entry) }
        prefs.set(all, forKey: Self.invitesKey)
    }

    private func forgetInvites(_ hid: String) {
        guard let prefs else { return }
        let rest = (prefs.stringArray(forKey: Self.invitesKey) ?? []).filter { !$0.hasPrefix("\(hid):") }
        prefs.set(rest, forKey: Self.invitesKey)
    }
}

/// Devam (continuation) yalnızca bir kez sürdürülsün diye: iş ya da zaman aşımı, hangisi önce gelirse.
@MainActor
private final class ResumeGate {
    private var done = false

    func claim() -> Bool {
        if done { return false }
        done = true
        return true
    }
}
