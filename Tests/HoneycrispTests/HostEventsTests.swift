import XCTest
@testable import Honeycrisp

final class HostEventsTests: XCTestCase {
    func testDecodesVersionedPositionEventWithEdges() {
        let payload = """
            {"v":1,"type":"position","resource":2,"offset":145,"chapterPage":3,"chapterPages":8,"fraction":0.4,"atTop":false,"atBottom":true}
            """
        let event = HostEvents.decodeHostEvent(payload)
        XCTAssertEqual(
            event,
            .position(
                position: FlowPosition(resource: 2, offset: 145),
                chapterPage: 3,
                chapterPages: 8,
                fraction: 0.4,
                atTop: false,
                atBottom: true
            )
        )
    }

    func testRejectsUnknownVersionOrOutOfRangePage() {
        XCTAssertNil(HostEvents.decodeHostEvent(#"{"v":2,"type":"position","resource":0,"offset":0,"chapterPage":1,"chapterPages":1}"#))
        XCTAssertNil(HostEvents.decodeHostEvent(#"{"v":1,"type":"position","resource":0,"offset":0,"chapterPage":5,"chapterPages":2}"#))
    }

    func testDecodesReadyAndPagerEvents() {
        XCTAssertEqual(HostEvents.decodeHostEvent(#"{"v":1,"type":"ready","resource":4}"#), .ready(resource: 4))
        XCTAssertEqual(HostEvents.decodePageAction(#"{"action":"nextSpineItem"}"#), .pageAction(forward: true))
        XCTAssertEqual(HostEvents.decodePageAction(#"{"action":"prevSpineItem"}"#), .pageAction(forward: false))
        XCTAssertEqual(
            HostEvents.decodePagerPosition(#"{"column":2,"totalColumns":10}"#),
            .pagerPosition(column: 2, totalColumns: 10)
        )
    }
}
