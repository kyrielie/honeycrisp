import XCTest
@testable import Honeycrisp

final class ChapterHostSearchTests: XCTestCase {

    func testHostScriptExportsSearchAndSelectionHelpers() {
        let script = ChapterHostScript.source
        XCTAssertTrue(script.contains("setSearchTerm: setSearchTerm"))
        XCTAssertTrue(script.contains("activateHitAtOffset: activateHitAtOffset"))
        XCTAssertTrue(script.contains("selectedText: selectedText"))
    }

    func testHostScriptAutoHighlightsNewlyWiredIframes() {
        let script = ChapterHostScript.source
        XCTAssertTrue(script.contains("highlightMatchesInDoc(frame.contentDocument, activeSearchTerm)"))
        XCTAssertTrue(script.contains("doc.body.normalize()"))
    }
}
