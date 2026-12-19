import Foundation

/// Aynı yatırım varlığının (kaynak + sembol + birim) iki cihazda ayrı kimlikle eklenmesi
/// (Android `AssetDedup`, web `canonicalAssets` ile aynı kural).
///
/// Bütün istemciler tek bir "asıl" varlık seçer: en erken `createdAt`, eşitse en küçük kimlik.
/// Kopyanın alım/satımları asıla taşınır, kopya silinir. Kural her cihazda aynı sonucu verdiği için
/// cihazlar birbirinin yaptığını geri almaz.
enum AssetDedup {
    struct Key: Hashable {
        let source: String
        let symbol: String
        let currencyCode: String
    }

    static func isBefore(_ aCreatedAt: Int64, _ aId: String, _ bCreatedAt: Int64, _ bId: String) -> Bool {
        aCreatedAt < bCreatedAt || (aCreatedAt == bCreatedAt && aId < bId)
    }

    /// Kopya kimlik → asıl kimlik. Tekil varlıklar ve asıllar sözlükte yoktur.
    static func aliases<A>(_ assets: [A], id: (A) -> String, key: (A) -> Key, createdAt: (A) -> Int64) -> [String: String] {
        var result: [String: String] = [:]
        for group in Dictionary(grouping: assets, by: key).values where group.count > 1 {
            guard let canonical = group.min(by: { isBefore(createdAt($0), id($0), createdAt($1), id($1)) }) else { continue }
            for asset in group where id(asset) != id(canonical) { result[id(asset)] = id(canonical) }
        }
        return result
    }
}
