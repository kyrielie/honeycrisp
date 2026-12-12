import XCTest

@testable import Honeycrisp

final class FlowOverscrollDetectorTests: XCTestCase {
    func testMomentumNeverTriggersChapterHandoff() {
        var detector = FlowOverscrollDetector(threshold: 48, cooldown: 1.5)
        let atBottom = FlowOverscrollDetector.ScrollEdgeState(atTop: false, atBottom: true)

        XCTAssertNil(detector.process(deltaY: 0, phase: .began, isMomentum: false, edges: atBottom, now: 10.0))
        // Momentum event disarms gesture and never triggers even with large delta.
        XCTAssertNil(detector.process(deltaY: -120, phase: .changed, isMomentum: true, edges: atBottom, now: 10.1))
        XCTAssertNil(detector.process(deltaY: -80, phase: .changed, isMomentum: false, edges: atBottom, now: 10.2))
    }

    func testGestureStartingMidChapterDoesNotJumpWhenHittingBottom() {
        var detector = FlowOverscrollDetector(threshold: 48, cooldown: 1.5)
        let mid = FlowOverscrollDetector.ScrollEdgeState(atTop: false, atBottom: false)
        let atBottom = FlowOverscrollDetector.ScrollEdgeState(atTop: false, atBottom: true)

        XCTAssertNil(detector.process(deltaY: 0, phase: .began, isMomentum: false, edges: mid, now: 1.0))
        XCTAssertNil(detector.process(deltaY: -100, phase: .changed, isMomentum: false, edges: atBottom, now: 1.1))
        XCTAssertNil(detector.process(deltaY: 0, phase: .ended, isMomentum: false, edges: atBottom, now: 1.2))
    }

    func testFreshGestureAtBottomTriggersNextChapterAndRespectsCooldown() {
        var detector = FlowOverscrollDetector(threshold: 48, cooldown: 1.5)
        let atBottom = FlowOverscrollDetector.ScrollEdgeState(atTop: false, atBottom: true)

        XCTAssertNil(detector.process(deltaY: 0, phase: .began, isMomentum: false, edges: atBottom, now: 10.0))
        XCTAssertNil(detector.process(deltaY: -25, phase: .changed, isMomentum: false, edges: atBottom, now: 10.05))
        let result = detector.process(deltaY: -30, phase: .changed, isMomentum: false, edges: atBottom, now: 10.1)
        XCTAssertEqual(result, .nextChapter)

        // Immediate second gesture within cooldown is ignored.
        XCTAssertNil(detector.process(deltaY: 0, phase: .began, isMomentum: false, edges: atBottom, now: 10.5))
        XCTAssertNil(detector.process(deltaY: -60, phase: .changed, isMomentum: false, edges: atBottom, now: 10.6))

        // After cooldown expires, a fresh gesture triggers again.
        XCTAssertNil(detector.process(deltaY: 0, phase: .began, isMomentum: false, edges: atBottom, now: 12.0))
        XCTAssertEqual(
            detector.process(deltaY: -50, phase: .changed, isMomentum: false, edges: atBottom, now: 12.1),
            .nextChapter
        )
    }

    func testFreshGestureAtTopTriggersPreviousChapter() {
        var detector = FlowOverscrollDetector(threshold: 48, cooldown: 1.5)
        let atTop = FlowOverscrollDetector.ScrollEdgeState(atTop: true, atBottom: false)

        XCTAssertNil(detector.process(deltaY: 0, phase: .began, isMomentum: false, edges: atTop, now: 5.0))
        XCTAssertEqual(
            detector.process(deltaY: 52, phase: .changed, isMomentum: false, edges: atTop, now: 5.1),
            .previousChapter
        )
    }

    func testLegacyMouseWheelAccumulatesAtEdge() {
        var detector = FlowOverscrollDetector(threshold: 48, cooldown: 1.5, legacyWheelThreshold: 12)
        let atBottom = FlowOverscrollDetector.ScrollEdgeState(atTop: false, atBottom: true)

        XCTAssertNil(detector.process(deltaY: -6, phase: .none, isMomentum: false, edges: atBottom, now: 1.0))
        XCTAssertEqual(
            detector.process(deltaY: -8, phase: .none, isMomentum: false, edges: atBottom, now: 1.1),
            .nextChapter
        )
    }
}
