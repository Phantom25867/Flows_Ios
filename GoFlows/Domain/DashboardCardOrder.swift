import Foundation

/// Genel Bakış kartlarının sürükleyerek sıralanması (Android `DashboardScreen.kt` içindeki
/// `rowRangeOf`, `moveCard`, `fillGaps` ile birebir). Geniş kart tek satır, dar kartlar ikişer dizilir.
/// Saf ve türden bağımsızdır; `isExpanded` her kart için genişliği verir.
enum DashboardCardOrder {
    /// `index`'teki kartın bulunduğu satırın kart aralığı (ikili dar satırda iki kart).
    static func rowRange<T>(_ cards: [T], _ index: Int, isExpanded: (T) -> Bool) -> ClosedRange<Int> {
        var start = 0
        while start < cards.count {
            let isPair = !isExpanded(cards[start]) && start + 1 < cards.count && !isExpanded(cards[start + 1])
            let end = isPair ? start + 1 : start
            if index <= end { return start...end }
            start = end + 1
        }
        return index...index
    }

    /// `from`'daki kartı `to`'daki kartın yerine taşır. Aynı genişlikte iki kart yer değiştirir;
    /// farklı genişlikte olanlarda satır düzeni bozulmayacak şekilde araya eklenir.
    static func move<T>(_ cards: [T], from: Int, to: Int, isExpanded: (T) -> Bool) -> [T] {
        guard cards.indices.contains(from), cards.indices.contains(to), from != to else { return cards }
        let moving = cards[from]
        let target = cards[to]
        var result = cards

        if isExpanded(moving) == isExpanded(target) {
            result[from] = target
            result[to] = moving
        } else if !isExpanded(moving) && from < to {
            result.remove(at: to)
            result.insert(target, at: rowRange(cards, from, isExpanded: isExpanded).lowerBound)
        } else {
            let insertAt: Int
            if !isExpanded(moving) {
                insertAt = to
            } else if from < to {
                insertAt = rowRange(cards, to, isExpanded: isExpanded).upperBound
            } else {
                insertAt = rowRange(cards, to, isExpanded: isExpanded).lowerBound
            }
            result.remove(at: from)
            result.insert(moving, at: insertAt)
        }
        return result
    }

    /// Yarım kalan dar satırları, sonraki ilk dar kartla doldurur (boşluk kalmasın).
    static func fillGaps<T>(_ cards: [T], isExpanded: (T) -> Bool) -> [T] {
        var remaining = cards
        var result: [T] = []
        var halfRowOpen = false
        while !remaining.isEmpty {
            let partner = halfRowOpen ? remaining.firstIndex { !isExpanded($0) } : nil
            let next = remaining.remove(at: partner ?? 0)
            result.append(next)
            halfRowOpen = !isExpanded(next) && !halfRowOpen
        }
        return result
    }
}
