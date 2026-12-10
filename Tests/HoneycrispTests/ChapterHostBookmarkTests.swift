import XCTest
@testable import Honeycrisp

final class ChapterHostBookmarkTests: XCTestCase {

    @MainActor
    func testChapterHostSupportsBookmarks() {
        let surface = ChapterHostSurface()
        XCTAssertTrue(surface.supportsBookmarks)
    }

    func testParsePageLocationDecodesFullPayload() {
        let json = #"{"offset":250,"range":[180,620],"snippet":"Call me Ishmael."}"#
        let parsed = ChapterHostSurface.parsePageLocation(json)
        XCTAssertEqual(parsed.offset, 250)
        XCTAssertEqual(parsed.visibleRange, 180...620)
        XCTAssertEqual(parsed.snippet, "Call me Ishmael.")
    }

    func testParsePageLocationHandlesMissingAndMalformedFields() {
        let missing = ChapterHostSurface.parsePageLocation(#"{"offset":12,"range":null,"snippet":""}"#)
        XCTAssertEqual(missing.offset, 12)
        XCTAssertNil(missing.visibleRange)
        XCTAssertNil(missing.snippet)

        let inverted = ChapterHostSurface.parsePageLocation(#"{"offset":5,"range":[90,20]}"#)
        XCTAssertNil(inverted.visibleRange)

        let invalid = ChapterHostSurface.parsePageLocation("not-json")
        XCTAssertEqual(invalid, ChapterHostSurface.PageLocationResult(offset: 0, visibleRange: nil, snippet: nil))
    }

    func testHostScriptExportsBookmarkHelpers() {
        XCTAssertTrue(ChapterHostScript.source.contains("visibleCharacterRange: visibleCharacterRange"))
        XCTAssertTrue(ChapterHostScript.source.contains("snippetAtOffset: snippetAtOffset"))
        XCTAssertTrue(ChapterHostScript.source.contains("pageLocation: pageLocation"))
    }
}
