import Foundation

/// Raf etiketi fotoğrafından okunan ürün adı ve fiyat.
struct ShelfLabel: Equatable {
    var productName: String
    var price: Double
}

/// Raf etiketi ayrıştırıcı (saf; Android `parseShelfLabel` ile aynı kurallar).
/// Girdi Vision satırlarının saf karşılığı olan `OcrLine` listesidir (metin + sol üst kökenli kutu).
///
/// - Fiyat: kuruşlu tutarlar ("32,50", "32.50 TL", "₺1.049,90") içinden yazı yüksekliği en büyük olan;
///   yoksa büyük tam sayı + hemen sağında/üstünde küçük 2 haneli sayı ("32" + "50") birleşimi.
///   Birim fiyat satırları ("1 KG:", "KG FİYATI", "/KG", "BİRİM FİYAT", "LT FİYATI"), barkod (8+ rakam)
///   ve tarih satırları elenir.
/// - Ürün adı: fiyat/birim/barkod/tarih olmayan, harf ağırlıklı satırlardan en üstteki 1–2 satır (en çok 80).
/// - Fiyat bulunamazsa nil ("Etiket okunamadı").
enum ShelfLabelParser {
    private static func regex(_ pattern: String) -> NSRegularExpression { try! NSRegularExpression(pattern: pattern) }

    private static let decimalPrice = regex(#"(?<![0-9.,])[0-9]{1,3}(?:[.,][0-9]{3})*[.,][0-9]{2}(?![0-9])|(?<![0-9.,])[0-9]{4,6}[.,][0-9]{2}(?![0-9])"#)
    private static let unitPriceLine = regex(#"(?i)(?:[0-9]+\s*(?:KG|GR|G|LT|L|ML|ADET|AD)\s*[:=]|(?:KG|LT|L|GR|ADET|AD)\s*F[İIi]YAT|B[İIi]R[İIi]M\s*F[İIi]YAT|/\s*(?:KG|LT|L|GR|ADET|AD)(?![\p{L}]))"#)
    private static let barcode = regex(#"[0-9]{8,}"#)
    private static let date = regex(#"(?<![0-9])[0-9]{1,2}[./-][0-9]{1,2}[./-][0-9]{2,4}(?![0-9])"#)
    private static let wholeNumberLine = regex(#"^\s*(?:₺|TL)?\s*([0-9]{1,5})\s*[.,]?\s*(?:₺|TL)?\s*$"#)
    private static let centsLine = regex(#"^\s*[.,]?\s*([0-9]{2})\s*(?:₺|TL)?\s*$"#)

    static func parse(_ lines: [OcrLine]) -> ShelfLabel? {
        let cleaned = lines.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        let usable = cleaned.filter { !isExcluded($0.text) }
        guard let price = decimalCandidate(usable) ?? splitCandidate(usable) else { return nil }
        return ShelfLabel(productName: productName(usable), price: price)
    }

    // MARK: Satır türleri

    private static func range(_ text: String) -> NSRange { NSRange(location: 0, length: (text as NSString).length) }

    private static func has(_ pattern: NSRegularExpression, _ text: String) -> Bool {
        pattern.firstMatch(in: text, range: range(text)) != nil
    }

    /// Birim fiyat, barkod ve tarih satırları fiyat ya da ad sayılmaz.
    static func isExcluded(_ text: String) -> Bool {
        has(unitPriceLine, text) || has(barcode, text.replacingOccurrences(of: " ", with: "")) || has(date, text)
    }

    private static func hasPrice(_ text: String) -> Bool { has(decimalPrice, text) }

    // MARK: Fiyat

    private static func decimalCandidate(_ lines: [OcrLine]) -> Double? {
        var best: (value: Double, height: Int)?
        for line in lines {
            let text = line.text
            for match in decimalPrice.matches(in: text, range: range(text)) {
                let raw = (text as NSString).substring(with: match.range)
                guard let value = parseReceiptAmount(raw, fractionDigits: 2), MarketPrices.isValidPrice(value) else { continue }
                if best == nil || line.height > best!.height { best = (value, line.height) }
            }
        }
        return best.map { MarketPrices.roundedPrice($0.value) }
    }

    /// "32" (büyük) + "50" (küçük, hemen sağda ya da sağ üstte) → 32,50.
    private static func splitCandidate(_ lines: [OcrLine]) -> Double? {
        let wholes = lines.compactMap { line -> (OcrLine, Int)? in
            guard let value = captured(wholeNumberLine, line.text).flatMap(Int.init), value > 0 else { return nil }
            return (line, value)
        }.sorted { $0.0.height > $1.0.height }
        let cents = lines.compactMap { line -> (OcrLine, Int)? in
            guard let value = captured(centsLine, line.text).flatMap(Int.init) else { return nil }
            return (line, value)
        }
        for (big, whole) in wholes {
            let match = cents.first { candidate in
                let small = candidate.0
                return small != big
                    && small.height < big.height
                    && small.left >= big.left + big.width / 2
                    && small.left <= big.right + max(big.height, 1)
                    && small.top >= big.top - small.height
                    && small.top <= Int(big.centerY)
            }
            if let found = match {
                let value = Double(whole) + Double(found.1) / 100
                if MarketPrices.isValidPrice(value) { return MarketPrices.roundedPrice(value) }
            }
        }
        return nil
    }

    private static func captured(_ pattern: NSRegularExpression, _ text: String) -> String? {
        guard let match = pattern.firstMatch(in: text, range: range(text)), match.numberOfRanges > 1 else { return nil }
        let group = match.range(at: 1)
        guard group.location != NSNotFound else { return nil }
        return (text as NSString).substring(with: group)
    }

    // MARK: Ürün adı

    private static func isNameLine(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if hasPrice(trimmed) { return false }
        if captured(wholeNumberLine, trimmed) != nil || captured(centsLine, trimmed) != nil { return false }
        // Etiketin üstündeki zincir adı ("BİM", "A101 Market") ürün adı sayılmaz.
        if trimmed.split(separator: " ").count <= 2 && detectMarketChainId(trimmed) != nil { return false }
        let visible = trimmed.filter { !$0.isWhitespace }
        let letters = visible.filter(\.isLetter).count
        return letters >= 3 && Double(letters) >= Double(visible.count) * 0.5
    }

    private static func productName(_ lines: [OcrLine]) -> String {
        let candidates = lines.filter { isNameLine($0.text) }.sorted { $0.top != $1.top ? $0.top < $1.top : $0.left < $1.left }
        guard let first = candidates.first else { return "" }
        var parts = [first.text.trimmingCharacters(in: .whitespacesAndNewlines)]
        // İkinci satır yalnızca hemen altındaysa adın devamı sayılır.
        if candidates.count > 1 {
            let second = candidates[1]
            if second.top - first.bottom <= max(first.height, second.height) {
                parts.append(second.text.trimmingCharacters(in: .whitespacesAndNewlines))
            }
        }
        return MarketPrices.clippedName(parts.joined(separator: " "), max: MarketPrices.maxProductName)
    }
}
