import Foundation

// Yerel kopya ile Firestore arasında iki yönlü eşitleme (Android `MirrorDiff`, `CollectionMirror`,
// `DocMirror` karşılığı). Saf Swift'tir; Firebase'e `CloudSync` bağlanır. Bütün çağrılar ana iş
// parçacığından yapılır, bu yüzden kilit gerekmez.

/// Bir yöne uygulanacak değişiklikler.
struct MirrorChanges<T> {
    var upserts: [T]
    var deletes: [String]
    var isEmpty: Bool { upserts.isEmpty && deletes.isEmpty }
}

enum MirrorDiff {
    /// İlk eşitleme: bulut kazanır, yalnızca yerelde olanlar yüklenir, hiçbir şey silinmez.
    static func firstMerge<T>(remote: [String: T], local: [String: T], same: (T, T) -> Bool)
        -> (toLocal: MirrorChanges<T>, toCloud: MirrorChanges<T>) {
        let toLocal = remote.filter { id, r in local[id].map { !same($0, r) } ?? true }.map(\.value)
        let toCloud = local.filter { remote[$0.key] == nil }.map(\.value)
        return (MirrorChanges(upserts: toLocal, deletes: []), MirrorChanges(upserts: toCloud, deletes: []))
    }

    /// Buluttan yeni görüntü geldi. Silme yalnızca önceden bulutta görülüp artık olmayan kayıtlar içindir.
    static func remoteChanged<T>(previous: [String: T], remote: [String: T], local: [String: T],
                                 same: (T, T) -> Bool) -> MirrorChanges<T> {
        let upserts = remote.filter { id, r in local[id].map { !same($0, r) } ?? true }.map(\.value)
        let deletes = previous.keys.filter { remote[$0] == nil && local[$0] != nil }
        return MirrorChanges(upserts: upserts, deletes: deletes.sorted())
    }

    /// Yerel liste değişti; buluta ne yazılmalı?
    static func localChanged<T>(known: [String: T], local: [String: T], same: (T, T) -> Bool) -> MirrorChanges<T> {
        let upserts = local.filter { id, l in known[id].map { !same($0, l) } ?? true }.map(\.value)
        let deletes = known.keys.filter { local[$0] == nil }
        return MirrorChanges(upserts: upserts, deletes: deletes.sorted())
    }
}

/// Bir Firestore koleksiyonunu yerel kopyayla eşitler. [known], bulutta olduğu bilinen son durumdur.
/// Bu cihaz daha önce eşitlediyse başlangıçta yerel durumla aynı kabul edilir; ilk eşitlemede ise
/// önbellekteki (boş olabilecek) görüntü değil, sunucudan gelen ilk görüntü beklenir.
///
/// [applyLocal] uygulayamadığı kayıtların kimliklerini döndürür (ör. varlığı henüz gelmemiş
/// alım/satım). Bunlar [known]'a girmez; bir sonraki görüntüde ya da [retry] ile yeniden denenir.
final class CollectionMirror<T: CloudDocument> {
    private let alreadySynced: Bool
    private let onFirstSyncDone: () -> Void
    private let readLocal: () -> [T]
    private let applyLocal: (_ upserts: [T], _ deletes: [String]) -> Set<String>
    private let push: (_ upserts: [T], _ deletes: [String]) -> Void

    private var known: [String: T]?
    private var lastRemote: [String: T]?
    private var lastFromCache = true
    private var initialized = false

    init(alreadySynced: Bool,
         onFirstSyncDone: @escaping () -> Void,
         readLocal: @escaping () -> [T],
         applyLocal: @escaping (_ upserts: [T], _ deletes: [String]) -> Set<String>,
         push: @escaping (_ upserts: [T], _ deletes: [String]) -> Void) {
        self.alreadySynced = alreadySynced
        self.onFirstSyncDone = onFirstSyncDone
        self.readLocal = readLocal
        self.applyLocal = applyLocal
        self.push = push
    }

    private static func byId(_ list: [T]) -> [String: T] {
        Dictionary(list.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
    }

    private static func same(_ a: T, _ b: T) -> Bool { a.sameInCloud(b) }

    private func ensureInitialized() {
        guard !initialized else { return }
        initialized = true
        if alreadySynced { known = Self.byId(readLocal()) }
    }

    /// Buluttan yeni anlık görüntü. [fromCache]: görüntü sunucudan değil, cihazdaki önbellekten.
    func onRemote(_ remoteList: [T], fromCache: Bool) {
        ensureInitialized()
        let remote = Self.byId(remoteList)
        lastRemote = remote
        lastFromCache = fromCache
        let local = Self.byId(readLocal())
        guard let previous = known else {
            if fromCache { return }
            let (toLocal, toCloud) = MirrorDiff.firstMerge(remote: remote, local: local, same: Self.same)
            let skipped = toLocal.isEmpty ? [] : applyLocal(toLocal.upserts, toLocal.deletes)
            if !toCloud.isEmpty { push(toCloud.upserts, []) }
            known = remote.filter { !skipped.contains($0.key) }.merging(Self.byId(toCloud.upserts)) { _, new in new }
            onFirstSyncDone()
            return
        }
        let toLocal = MirrorDiff.remoteChanged(previous: previous, remote: remote, local: local, same: Self.same)
        let skipped = toLocal.isEmpty ? [] : applyLocal(toLocal.upserts, toLocal.deletes)
        let nowKnown = remote.filter { !skipped.contains($0.key) }
        known = nowKnown
        // Çevrimdışıyken eklenip henüz buluta gitmemiş yerel kayıtlar burada yazılır.
        pushLocalDiff(nowKnown, toLocal.isEmpty ? local : Self.byId(readLocal()))
    }

    /// Yerel veri değişti.
    func onLocal() {
        ensureInitialized()
        guard let current = known else { return }
        pushLocalDiff(current, Self.byId(readLocal()))
    }

    /// Son bulut görüntüsünü yeniden uygular (bağımlı olduğu koleksiyon güncellendiğinde).
    func retry() {
        guard let remote = lastRemote else { return }
        onRemote(Array(remote.values), fromCache: lastFromCache)
    }

    private func pushLocalDiff(_ current: [String: T], _ local: [String: T]) {
        let toCloud = MirrorDiff.localChanged(known: current, local: local, same: Self.same)
        guard !toCloud.isEmpty else { return }
        push(toCloud.upserts, toCloud.deletes)
        var next = current
        for id in toCloud.deletes { next[id] = nil }
        for item in toCloud.upserts { next[item.id] = item }
        known = next
    }
}

/// Tek bir belgeyi (bütçe, ortak ayarlar) yerel durumla eşitler.
/// İlk eşitlemede sunucu görüntüsü beklenir: belge varsa bulut kazanır, yoksa yerel değer (boş
/// değilse) yüklenir. Sonrasında bulut değeri yerele uygulanır, farklı yerel değer yazılır.
final class DocMirror<T: Equatable> {
    private var ready: Bool
    private var known: T?
    private var knownLoaded = false
    private let readLocal: () -> T
    private let isEmpty: (T) -> Bool
    private let applyLocal: (T) -> Void
    private let push: (T) -> Void
    private let onFirstSyncDone: () -> Void

    init(alreadySynced: Bool,
         readLocal: @escaping () -> T,
         isEmpty: @escaping (T) -> Bool,
         applyLocal: @escaping (T) -> Void,
         push: @escaping (T) -> Void,
         onFirstSyncDone: @escaping () -> Void) {
        self.ready = alreadySynced
        self.readLocal = readLocal
        self.isEmpty = isEmpty
        self.applyLocal = applyLocal
        self.push = push
        self.onFirstSyncDone = onFirstSyncDone
    }

    private func knownValue() -> T? {
        if !knownLoaded {
            knownLoaded = true
            if ready { known = readLocal() }
        }
        return known
    }

    func onRemote(_ remote: T?, fromCache: Bool) {
        _ = knownValue()
        if !ready {
            if fromCache { return }
            ready = true
            onFirstSyncDone()
            if let remote {
                known = remote
                if readLocal() != remote { applyLocal(remote) }
            } else {
                let local = readLocal()
                if !isEmpty(local) { push(local) }
                known = local
            }
            return
        }
        // Belge yoksa (henüz yazılmamış ya da hesap siliniyor) yerel değere dokunulmaz.
        guard let remote else { return }
        known = remote
        if readLocal() != remote { applyLocal(remote) }
    }

    func onLocal() {
        guard ready else { return }
        let local = readLocal()
        let current = knownValue()
        if local == current { return }
        if current == nil && isEmpty(local) { return }
        push(local)
        known = local
    }
}
