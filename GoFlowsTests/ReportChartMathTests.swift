import XCTest
@testable import GoFlows

/// Raporlar grafikleri (Android `SixMonthCashflowChartCard`, `CategoryDonutBreakdownCard`).
final class ReportChartMathTests: XCTestCase {
    func testBarScaleIsAtLeastOne() {
        XCTAssertEqual(ReportChartMath.barScale([]), 1)
        XCTAssertEqual(ReportChartMath.barScale([0, 0]), 1)
        XCTAssertEqual(ReportChartMath.barScale([250, 1_000, 40]), 1_000)
    }

    func testBarRatioHasMinimumForSmallValues() {
        XCTAssertEqual(ReportChartMath.barRatio(0, scale: 1_000), 0)
        XCTAssertEqual(ReportChartMath.barRatio(-5, scale: 1_000), 0)
        XCTAssertEqual(ReportChartMath.barRatio(1, scale: 1_000), 0.04, accuracy: 1e-9)
        XCTAssertEqual(ReportChartMath.barRatio(500, scale: 1_000), 0.5, accuracy: 1e-9)
        XCTAssertEqual(ReportChartMath.barRatio(2_000, scale: 1_000), 1, accuracy: 1e-9)
    }

    func testSingleSegmentIsFullCircleWithoutGap() {
        let segments = ReportChartMath.donutSegments([120])
        XCTAssertEqual(segments, [.init(start: -90, sweep: 360)])
    }

    func testSegmentsStartAtTopWithGaps() {
        let segments = ReportChartMath.donutSegments([300, 100])
        XCTAssertEqual(segments.count, 2)
        XCTAssertEqual(segments[0].start, -88.5, accuracy: 1e-9)
        XCTAssertEqual(segments[0].sweep, 267, accuracy: 1e-9)
        XCTAssertEqual(segments[1].start, 181.5, accuracy: 1e-9)
        XCTAssertEqual(segments[1].sweep, 87, accuracy: 1e-9)
    }

    func testTinySegmentKeepsMinimumSweepAndEmptyTotalHasNone() {
        let segments = ReportChartMath.donutSegments([10_000, 1])
        XCTAssertEqual(segments[1].sweep, 1, accuracy: 1e-9)
        XCTAssertTrue(ReportChartMath.donutSegments([0, 0]).isEmpty)
    }
}
