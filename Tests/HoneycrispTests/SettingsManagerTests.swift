import AVFoundation
import XCTest
@testable import Honeycrisp

final class SettingsManagerTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!
    private var themeDir: URL!
    private var settings: SettingsManager!

    override func setUpWithError() throws {
        try super.setUpWithError()
        suiteName = "com.noliaphyta.Honeycrisp.SettingsManagerTests.\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        themeDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("SettingsManagerTestsThemes-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: themeDir, withIntermediateDirectories: true)
        settings = SettingsManager(defaults: defaults, themeStore: ThemeStore(directoryURL: themeDir))
    }

    override func tearDownWithError() throws {
        defaults.removePersistentDomain(forName: suiteName)
        if let themeDir {
            try? FileManager.default.removeItem(at: themeDir)
        }
        try super.tearDownWithError()
    }

    func testCosmeticSettersPostCosmeticNotificationAndClampValues() {
        let cosmeticExp = expectation(forNotification: .readerCosmeticSettingsChanged, object: nil)
        settings.fontSizePercent = 999
        wait(for: [cosmeticExp], timeout: 1.0)
        XCTAssertEqual(settings.fontSizePercent, 300)

        settings.fontSizePercent = 10
        XCTAssertEqual(settings.fontSizePercent, 50)

        settings.lineHeight = 5.0
        XCTAssertEqual(settings.lineHeight, 2.4, accuracy: 0.001)
    }

    func testStructuralSettersPostStructuralNotification() {
        let structuralExp = expectation(forNotification: .readerStructuralSettingsChanged, object: nil)
        settings.formatFirstChapter = true
        wait(for: [structuralExp], timeout: 1.0)
        XCTAssertTrue(settings.formatFirstChapter)
    }

    func testResetAllToDefaultsRestoresEveryTabSetting() {
        settings.formatFirstChapter = true
        settings.removeParagraphIndents = true
        settings.collapseSpacerParagraphs = true
        settings.hideImages = true
        settings.skipCoverWhenOpening = true
        settings.autoScrollSpeed = 180
        settings.adjustScrollSpeedWhilePaging = false
        settings.spacebarAdvancesPage = false
        settings.speechVoiceIdentifier = "com.apple.voice.compact.en-US.Samantha"
        settings.speechRate = 0.75
        settings.speechHighlight = false
        settings.speechHighlightWord = false
        settings.speechFollow = false
        settings.defaultReadingMode = .paginated
        settings.colsPerScreen = .three
        settings.newBookOpensIn = .newTab
        settings.allowReaderLinkClicks = false
        settings.useThemeFontForCode = false
        settings.setKeyBinding(KeyBinding(key: "k", modifiers: [.command]), for: .toggleBookmark)

        settings.resetAllToDefaults()

        XCTAssertFalse(settings.formatFirstChapter)
        XCTAssertFalse(settings.removeParagraphIndents)
        XCTAssertFalse(settings.collapseSpacerParagraphs)
        XCTAssertFalse(settings.hideImages)
        XCTAssertFalse(settings.skipCoverWhenOpening)
        XCTAssertEqual(settings.autoScrollSpeed, 60)
        XCTAssertTrue(settings.adjustScrollSpeedWhilePaging)
        XCTAssertTrue(settings.spacebarAdvancesPage)
        XCTAssertNil(settings.speechVoiceIdentifier)
        XCTAssertEqual(settings.speechRate, AVSpeechUtteranceDefaultSpeechRate)
        XCTAssertTrue(settings.speechHighlight)
        XCTAssertTrue(settings.speechHighlightWord)
        XCTAssertTrue(settings.speechFollow)
        XCTAssertEqual(settings.defaultReadingMode, .scroll)
        XCTAssertEqual(settings.colsPerScreen, .one)
        XCTAssertEqual(settings.newBookOpensIn, .newWindow)
        XCTAssertTrue(settings.allowReaderLinkClicks)
        XCTAssertTrue(settings.useThemeFontForCode)
        XCTAssertEqual(settings.keyBindings[.toggleBookmark], RebindableAction.toggleBookmark.defaultBinding)
        XCTAssertFalse(settings.isReaderCustomized)
    }

    func testAO3PrefaceSettingsPersistAndReset() {
        XCTAssertFalse(settings.styleAO3Preface)
        XCTAssertEqual(settings.ao3WorkLayoutOrder, .ao3Web)

        settings.styleAO3Preface = true
        settings.ao3WorkLayoutOrder = .titleFirst
        XCTAssertTrue(settings.styleAO3Preface)
        XCTAssertEqual(settings.ao3WorkLayoutOrder, .titleFirst)

        settings.resetAllToDefaults()
        XCTAssertFalse(settings.styleAO3Preface)
        XCTAssertEqual(settings.ao3WorkLayoutOrder, .ao3Web)
    }
}
