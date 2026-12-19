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
    /// Üç yönlü birleştirme (Android ile aynı): [previous] son bilinen bulut durumudur. Bir kayıt yalnızca
    /// yerelde değiştiyse (henüz buluta gitmemiş düzenleme ya da silme) yerel hali korunur; ardından
    /// `localChanged` onu buluta yazar. İki tarafta da değiştiyse bulut kazanır.
    static func remoteChanged<T>(previous: [String: T], remote: [String: T], local: [String: T],
                                 same: (T, T) -> Bool) -> MirrorChanges<T> {
        let upserts = remote.filter { id, r in
            if let l = local[id], same(l, r) { return false }
            if !differs(previous[id], r, same) && differs(previous[id], local[id], same) { return false }
            return true
        }.map(\.value)
        let deletes = previous.keys.filter { remote[$0] == nil && local[$0] != nil }
        return MirrorChanges(upserts: upserts, deletes: deletes.sorted())
    }

    private static func differs<T>(_ a: T?, _ b: T?, _ same: (T, T) -> Bool) -> Bool {
        switch (a, b) {
        case (nil, nil): return false
        case let (x?, y?): return !same(x, y)
        default: return true
        }
    }

    /// Bulut görüntüsü uygulandıktan sonra bilinen durum (Android `knownAfterApply`). Uygulanamayan
    /// ([skipped]) kayıtlar için bulutun yeni hali değil, önceden bilinen hali ya da yoksa uygulamadan
    /// önceki yerel hali tutulur: yerelde olmayan kayıt buluttan silinmez, yerel eski hali buluttaki yeni
    /// değişikliğin üzerine yazılmaz, `applyLocal`'in yerelden kaldırdığı kopya buluttan da silinir.
    static func knownAfterApply<T>(remote: [String: T], skipped: Set<String>, previous: [String: T]?,
                                   localBefore: [String: T]) -> [String: T] {
        guard !skipped.isEmpty else { return remote }
        var known = remote.filter { !skipped.contains($0.key) }
        for id in skipped {
            if let value = previous?[id] ?? localBefore[id] { known[id] = value }
        }
        return known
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
/// alım/satım). Bunlar için bulutun yeni hali bilinmez (bkz. `MirrorDiff.knownAfterApply`); bir sonraki
/// görüntüde ya da [retry] ile yeniden denenir. [onApplied] her görüntü uygulandıktan sonra çağrılır.
final class CollectionMirror<T: CloudDocument> {
    private let alreadySynced: Bool
    private let onFirstSyncDone: () -> Void
    private let readLocal: () -> [T]
    private let applyLocal: (_ upserts: [T], _ deletes: [String]) -> Set<String>
    private let push: (_ upserts: [T], _ deletes: [String]) -> Void
    private let onApplied: (_ fromCache: Bool) -> Void

    private var known: [String: T]?
    private var lastRemote: [String: T]?
    private var lastFromCache = true
    private var initialized = false

    init(alreadySynced: Bool,
         onFirstSyncDone: @escaping () -> Void,
         readLocal: @escaping () -> [T],
         applyLocal: @escaping (_ upserts: [T], _ deletes: [String]) -> Set<String>,
         push: @escaping (_ upserts: [T], _ deletes: [String]) -> Void,
         onApplied: @escaping (_ fromCache: Bool) -> Void = { _ in }) {
        self.alreadySynced = alreadySynced
        self.onFirstSyncDone = onFirstSyncDone
        self.readLocal = readLocal
        self.applyLocal = applyLocal
        self.push = push
        self.onApplied = onApplied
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
            known = MirrorDiff.knownAfterApply(remote: remote, skipped: skipped, previous: nil, localBefore: local)
                .merging(Self.byId(toCloud.upserts)) { _, new in new }
            onFirstSyncDone()
            onApplied(false)
            return
        }
        let toLocal = MirrorDiff.remoteChanged(previous: previous, remote: remote, local: local, same: Self.same)
        let skipped = toLocal.isEmpty ? [] : applyLocal(toLocal.upserts, toLocal.deletes)
        let nowKnown = MirrorDiff.knownAfterApply(remote: remote, skipped: skipped, previous: previous, localBefore: local)
        known = nowKnown
        // Çevrimdışıyken eklenip henüz buluta gitmemiş yerel kayıtlar burada yazılır.
        pushLocalDiff(nowKnown, toLocal.isEmpty ? local : Self.byId(readLocal()))
        onApplied(fromCache)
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
/// [push] bilinen son bulut değerini de alır (ilk yazımda nil), böylece yalnızca değişen alanlar
/// yazılabilir. Henüz yazılmamış yerel düzenleme varken bulut değeri gelirse [merge] ile üç yönlü
/// birleştirilir (varsayılan: bulut kazanır; bütçe ve ayarlarda alan bazında).
final class DocMirror<T: Equatable> {
    private var ready: Bool
    private var known: T?
    private var knownLoaded = false
    private let readLocal: () -> T
    private let isEmpty: (T) -> Bool
    private let applyLocal: (T) -> Void
    private let push: (_ previous: T?, _ value: T) -> Void
    private let onFirstSyncDone: () -> Void
    private let merge: (_ previous: T, _ remote: T, _ local: T) -> T

    init(alreadySynced: Bool,
         readLocal: @escaping () -> T,
         isEmpty: @escaping (T) -> Bool,
         applyLocal: @escaping (T) -> Void,
         push: @escaping (_ previous: T?, _ value: T) -> Void,
         onFirstSyncDone: @escaping () -> Void,
         merge: @escaping (_ previous: T, _ remote: T, _ local: T) -> T = { _, remote, _ in remote }) {
        self.ready = alreadySynced
        self.readLocal = readLocal
        self.isEmpty = isEmpty
        self.applyLocal = applyLocal
        self.push = push
        self.onFirstSyncDone = onFirstSyncDone
        self.merge = merge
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
                if !isEmpty(local) { push(nil, local) }
                known = local
            }
            return
        }
        // Belge yoksa (henüz yazılmamış ya da hesap siliniyor) yerel değere dokunulmaz.
        guard let remote else { return }
        let previous = known
        let local = readLocal()
        // Yerel değer bilinen bulut değerinden farklıysa henüz yazılmamış bir düzenleme vardır.
        var merged = remote
        if let previous, local != previous { merged = merge(previous, remote, local) }
        known = remote
        if local != merged { applyLocal(merged) }
        if merged != remote {
            push(remote, merged)
            known = merged
        }
    }

    func onLocal() {
        guard ready else { return }
        let local = readLocal()
        let current = knownValue()
        if local == current { return }
        if current == nil && isEmpty(local) { return }
        push(current, local)
        known = local
    }
}
