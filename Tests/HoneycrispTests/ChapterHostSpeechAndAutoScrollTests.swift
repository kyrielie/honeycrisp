import XCTest
@testable import Honeycrisp

final class ChapterHostSpeechAndAutoScrollTests: XCTestCase {

    func testHostScriptExportsSpeechAndAutoScrollHelpers() {
        let script = ChapterHostScript.source
        XCTAssertTrue(script.contains("speechHighlight: speechHighlight"))
        XCTAssertTrue(script.contains("speechClear: speechClear"))
        XCTAssertTrue(script.contains("speechStartOffset: speechStartOffset"))
        XCTAssertTrue(script.contains("startAutoScroll: startAutoScroll"))
        XCTAssertTrue(script.contains("stopAutoScroll: stopAutoScroll"))
    }

    func testHostScriptUsesRelativeAutoScrollAndEvictedChapterRestore() {
        let script = ChapterHostScript.source
        XCTAssertTrue(script.contains("window.scrollBy(0, pxPerSec * elapsed / 1000)"))
        XCTAssertTrue(script.contains("if (follow && slotFor(res)) { restoreTo(res, sStart, null); }"))
        XCTAssertTrue(script.contains("addEventListener('wheel', markUserScrolled, { passive: true })"))
    }

    func testSpeechSettingsToggleRoundTrip() {
        let settings = SettingsManager.shared
        let origHL = settings.speechHighlight
        let origWord = settings.speechHighlightWord
        let origFollow = settings.speechFollow
        defer {
            settings.speechHighlight = origHL
            settings.speechHighlightWord = origWord
            settings.speechFollow = origFollow
        }
        settings.speechHighlight = false
        settings.speechHighlightWord = false
        settings.speechFollow = false
        XCTAssertFalse(settings.speechHighlight)
        XCTAssertFalse(settings.speechHighlightWord)
        XCTAssertFalse(settings.speechFollow)
        settings.speechHighlight = true
        settings.speechHighlightWord = true
        settings.speechFollow = true
        XCTAssertTrue(settings.speechHighlight)
        XCTAssertTrue(settings.speechHighlightWord)
        XCTAssertTrue(settings.speechFollow)
    }
}
