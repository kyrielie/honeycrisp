import XCTest
@testable import Honeycrisp

final class FlowStrategyTests: XCTestCase {
    func testWindowIndicesClampsAtBookEdges() {
        XCTAssertEqual(FlowUtilities.windowIndices(around: 0, count: 5), [0, 1])
        XCTAssertEqual(FlowUtilities.windowIndices(around: 2, count: 5), [1, 2, 3])
        XCTAssertEqual(FlowUtilities.windowIndices(around: 4, count: 5), [3, 4])
        XCTAssertEqual(FlowUtilities.windowIndices(around: 10, count: 5), [3, 4])
        XCTAssertEqual(FlowUtilities.windowIndices(around: 0, count: 0), [])
    }

    func testEstimatedHeightAndCalibrationClamping() {
        XCTAssertEqual(FlowUtilities.estimatedHeight(byteCount: 100, viewportHeight: 600), 600)
        XCTAssertEqual(FlowUtilities.estimatedHeight(byteCount: 10_000, viewportHeight: 600, pixelsPerByte: 0.3), 3000)
        XCTAssertEqual(MergedDocumentStrategy.clampCalibratedPxPerByte(0.01), 0.08)
        XCTAssertEqual(MergedDocumentStrategy.clampCalibratedPxPerByte(5.0), 1.5)
        XCTAssertEqual(MergedDocumentStrategy.clampCalibratedPxPerByte(0.42), 0.42)
    }

    func testLargeBookThreshold() {
        XCTAssertFalse(MergedDocumentStrategy.isLargeBook(chapterCount: 50, totalBytes: 1_000_000))
        XCTAssertTrue(MergedDocumentStrategy.isLargeBook(chapterCount: 101, totalBytes: 500_000))
        XCTAssertTrue(MergedDocumentStrategy.isLargeBook(chapterCount: 10, totalBytes: 4_500_000))
    }

    func testWindowedFlowShellEmitsZeroWrapperNewlinesInsideMountedSection() {
        let slot = WindowedFlowShell.Slot(
            resource: 0, byteCount: 120, estimatedHeight: 600, initialInnerHTML: "<p>Hello</p>", direction: "rtl")
        let html = WindowedFlowShell.html(
            slots: [slot],
            options: .init(
                language: "ar", cosmetics: .default, hideImages: false,
                styleAO3Preface: false, removeParagraphIndents: false, windowed: false),
            restore: nil
        )
        XCTAssertTrue(html.contains("data-hc-windowed=\"0\""))
        XCTAssertTrue(html.contains("data-hc-mounted=\"1\"><p>Hello</p></section>"))
        XCTAssertFalse(html.contains("data-hc-mounted=\"1\">\n<p>Hello</p>"))
    }
}
