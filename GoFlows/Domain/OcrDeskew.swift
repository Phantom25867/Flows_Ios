import Foundation

/// Metin tanımanın döndürdüğü bir satırın dört köşesi (sol üst kökenli piksel).
struct OcrQuad: Equatable {
    struct Point: Equatable {
        var x: Double
        var y: Double
    }

    var text: String
    var topLeft: Point
    var topRight: Point
    var bottomRight: Point
    var bottomLeft: Point
}

/// Eğik çekilmiş fiş fotoğrafında satırları düzleştirir. Fiş birkaç derece eğikse sağdaki tutar
/// soldaki etiketten aşağıda/yukarıda kalır ve "TOPLAM" satırı üstteki "TOPKDV" tutarını alabilir.
/// Satırların ortak eğimi bulunur, tüm köşeler ters yönde döndürülür ve eksenlere hizalı kutular üretilir.
enum OcrDeskew {
    /// Bu açının (radyan) altındaki eğim düzeltilmez (~0,3°).
    static let minimumAngle = 0.005
    /// Bundan büyük eğim satır eğimi sayılmaz (dik yazı, logo; ~20°).
    static let maximumAngle = 0.35

    /// Satırların ortak eğimi: genişliği yüksekliğinin iki katından fazla olan satırların ağırlıklı ortancası.
    static func skewAngle(_ quads: [OcrQuad]) -> Double {
        var samples: [(angle: Double, weight: Double)] = []
        for quad in quads {
            let dx = (quad.topRight.x - quad.topLeft.x + quad.bottomRight.x - quad.bottomLeft.x) / 2
            let dy = (quad.topRight.y - quad.topLeft.y + quad.bottomRight.y - quad.bottomLeft.y) / 2
            let length = (dx * dx + dy * dy).squareRoot()
            let height = hypot(quad.bottomLeft.x - quad.topLeft.x, quad.bottomLeft.y - quad.topLeft.y)
            guard dx > 0, length > 2 * max(height, 1) else { continue }
            let angle = atan2(dy, dx)
            if abs(angle) <= maximumAngle { samples.append((angle, length)) }
        }
        guard !samples.isEmpty else { return 0 }
        let sorted = samples.sorted { $0.angle < $1.angle }
        let half = sorted.reduce(0) { $0 + $1.weight } / 2
        var running = 0.0
        for sample in sorted {
            running += sample.weight
            if running >= half { return sample.angle }
        }
        return sorted.last!.angle
    }

    /// Eğimi düzeltilmiş, eksenlere hizalı satırlar.
    static func lines(_ quads: [OcrQuad]) -> [OcrLine] {
        let angle = skewAngle(quads)
        let rotate = abs(angle) >= minimumAngle
        let cosA = cos(-angle)
        let sinA = sin(-angle)
        func turn(_ p: OcrQuad.Point) -> OcrQuad.Point {
            rotate ? OcrQuad.Point(x: p.x * cosA - p.y * sinA, y: p.x * sinA + p.y * cosA) : p
        }
        let boxes = quads.map { quad -> (String, Double, Double, Double, Double) in
            let points = [quad.topLeft, quad.topRight, quad.bottomRight, quad.bottomLeft].map(turn)
            return (quad.text, points.map(\.x).min()!, points.map(\.y).min()!, points.map(\.x).max()!, points.map(\.y).max()!)
        }
        // Döndürme sonrası koordinatlar eksiye düşebilir; sayfa sol üst köşeye kaydırılır.
        let originX = min(0, boxes.map(\.1).min() ?? 0)
        let originY = min(0, boxes.map(\.2).min() ?? 0)
        return boxes.map { text, left, top, right, bottom in
            OcrLine(text: text,
                    left: Int((left - originX).rounded()), top: Int((top - originY).rounded()),
                    right: Int((right - originX).rounded()), bottom: Int((bottom - originY).rounded()))
        }
    }
}
