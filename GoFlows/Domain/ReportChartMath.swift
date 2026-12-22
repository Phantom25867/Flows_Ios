import Foundation

/// Raporlar ekranındaki grafiklerin saf hesapları (Android `SixMonthCashflowChartCard` ve
/// `CategoryDonutBreakdownCard` çizimiyle aynı).
enum ReportChartMath {
    /// Altı aylık çubuk grafiğin ölçeği: en yüksek gelir/gider, en az 1 (boş grafikte sıfıra bölünmesin).
    static func barScale(_ values: [Double]) -> Double {
        max(values.filter(\.isFinite).max() ?? 0, 1)
    }

    /// Çubuğun yükseklik oranı (0–1). Sıfırdan büyük ama çok küçük tutarlar yine görünsün diye en az %4.
    static func barRatio(_ value: Double, scale: Double) -> Double {
        guard value.isFinite, value > 0, scale > 0 else { return 0 }
        return max(min(value / scale, 1), 0.04)
    }

    /// Halka grafikte bir dilim: başlangıç açısı ve süpürme (derece, saat 12 yönü -90°, saat yönünde).
    struct DonutSegment: Equatable {
        let start: Double
        let sweep: Double
    }

    /// Dilimler arasında 3° boşluk (tek dilimde yok); her dilim en az 1° çizilir.
    static func donutSegments(_ values: [Double]) -> [DonutSegment] {
        let total = values.filter { $0.isFinite && $0 > 0 }.reduce(0, +)
        guard total > 0 else { return [] }
        let gap = values.count > 1 ? 3.0 : 0
        var current = -90.0
        return values.map { value in
            let raw = value.isFinite && value > 0 ? value / total * 360 : 0
            let segment = DonutSegment(start: current + gap / 2, sweep: max(raw - gap, 1))
            current += raw
            return segment
        }
    }
}
