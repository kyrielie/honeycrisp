import XCTest

@testable import Honeycrisp

final class FlowOverscrollDetectorTests: XCTestCase {
    func testMomentumNeverTriggersChapterHandoff() {
        var detector = FlowOverscrollDetector(threshold: 22, cooldown: 0.65)
        let atBottom = FlowOverscrollDetector.ScrollEdgeState(atTop: false, atBottom: true)

        XCTAssertNil(detector.process(deltaY: 0, phase: .began, isMomentum: false, edges: atBottom, now: 10.0))
        XCTAssertNil(detector.process(deltaY: -120, phase: .changed, isMomentum: true, edges: atBottom, now: 10.1))
        XCTAssertNil(detector.process(deltaY: -10, phase: .changed, isMomentum: false, edges: atBottom, now: 10.2))
    }

    func testContinuousPushPastBottomTriggersNextChapter() {
        var detector = FlowOverscrollDetector(threshold: 22, cooldown: 0.65)
        let mid = FlowOverscrollDetector.ScrollEdgeState(atTop: false, atBottom: false)
        let atBottom = FlowOverscrollDetector.ScrollEdgeState(atTop: false, atBottom: true)

        XCTAssertNil(detector.process(deltaY: 0, phase: .began, isMomentum: false, edges: mid, now: 1.0))
        XCTAssertNil(detector.process(deltaY: -10, phase: .changed, isMomentum: false, edges: mid, now: 1.05))
        XCTAssertNil(detector.process(deltaY: -12, phase: .changed, isMomentum: false, edges: atBottom, now: 1.1))
        XCTAssertEqual(
            detector.process(deltaY: -12, phase: .changed, isMomentum: false, edges: atBottom, now: 1.15),
            .nextChapter
        )
    }

    func testCooldownPreventsDoubleTurn() {
        var detector = FlowOverscrollDetector(threshold: 22, cooldown: 0.65)
        let atBottom = FlowOverscrollDetector.ScrollEdgeState(atTop: false, atBottom: true)

        XCTAssertNil(detector.process(deltaY: 0, phase: .began, isMomentum: false, edges: atBottom, now: 10.0))
        XCTAssertEqual(
            detector.process(deltaY: -25, phase: .changed, isMomentum: false, edges: atBottom, now: 10.1),
            .nextChapter
        )
        XCTAssertNil(detector.process(deltaY: -30, phase: .changed, isMomentum: false, edges: atBottom, now: 10.4))
        XCTAssertEqual(
            detector.process(deltaY: -25, phase: .changed, isMomentum: false, edges: atBottom, now: 10.9),
            .nextChapter
        )
    }

    func testPushAtTopTriggersPreviousChapter() {
        var detector = FlowOverscrollDetector(threshold: 22, cooldown: 0.65)
        let atTop = FlowOverscrollDetector.ScrollEdgeState(atTop: true, atBottom: false)

        XCTAssertNil(detector.process(deltaY: 0, phase: .began, isMomentum: false, edges: atTop, now: 5.0))
        XCTAssertEqual(
            detector.process(deltaY: 24, phase: .changed, isMomentum: false, edges: atTop, now: 5.1),
            .previousChapter
        )
    }

    func testLegacyMouseWheelAccumulatesAtEdge() {
        var detector = FlowOverscrollDetector(threshold: 22, cooldown: 0.65, legacyWheelThreshold: 6)
        let atBottom = FlowOverscrollDetector.ScrollEdgeState(atTop: false, atBottom: true)

        XCTAssertNil(detector.process(deltaY: -3, phase: .none, isMomentum: false, edges: atBottom, now: 1.0))
        XCTAssertEqual(
            detector.process(deltaY: -4, phase: .none, isMomentum: false, edges: atBottom, now: 1.1),
            .nextChapter
        )
    }
}
