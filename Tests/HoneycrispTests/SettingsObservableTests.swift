import Foundation
import XCTest
@testable import Honeycrisp

@MainActor
final class SettingsObservableTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!
    private var settings: SettingsManager!

    override func setUp() {
        super.setUp()
        suiteName = "SettingsObservableTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)!
        settings = SettingsManager(defaults: defaults)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    func testParagraphIndentTogglePreservesCustomValue() {
        let observable = ReaderSettingsObservable(settings: settings)
        XCTAssertFalse(observable.isCustomParagraphIndentEnabled)
        XCTAssertNil(settings.paragraphIndent)

        observable.isCustomParagraphIndentEnabled = true
        XCTAssertTrue(observable.isCustomParagraphIndentEnabled)
        XCTAssertEqual(settings.paragraphIndent, 1.5)

        observable.paragraphIndentSliderValue = 2.25
        XCTAssertEqual(settings.paragraphIndent, 2.25)

        observable.isCustomParagraphIndentEnabled = false
        XCTAssertNil(settings.paragraphIndent)

        observable.isCustomParagraphIndentEnabled = true
        XCTAssertEqual(settings.paragraphIndent, 2.25)
    }

    func testTypographyAndLayoutPropertiesRoundTripThroughSettingsManager() {
        let observable = ReaderSettingsObservable(settings: settings)
        observable.fontSizePercent = 135
        observable.lineHeight = 1.9
        observable.paragraphSpacing = 1.4
        observable.textAlignment = .justify
        observable.colsPerScreen = .two

        XCTAssertEqual(settings.fontSizePercent, 135)
        XCTAssertEqual(settings.lineHeight, 1.9, accuracy: 0.001)
        XCTAssertEqual(settings.paragraphSpacing, 1.4, accuracy: 0.001)
        XCTAssertEqual(settings.textAlignment, .justify)
        XCTAssertEqual(settings.colsPerScreen, .two)
    }

    func testThemeAddDuplicateUpdateAndDelete() {
        let observable = ReaderSettingsObservable(settings: settings)
        let initialCount = observable.themes.count

        observable.addNewTheme()
        XCTAssertEqual(observable.themes.count, initialCount + 1)
        let addedID = observable.currentThemeID
        XCTAssertEqual(observable.currentTheme.name, "Custom")

        observable.updateCurrentTheme { $0.light.background = "#faf0e6" }
        XCTAssertEqual(settings.currentTheme.light.background, "#faf0e6")

        observable.duplicateCurrentTheme()
        XCTAssertEqual(observable.themes.count, initialCount + 2)
        XCTAssertEqual(observable.currentTheme.name, "Custom Copy")

        observable.deleteCurrentTheme()
        XCTAssertEqual(observable.themes.count, initialCount + 1)

        observable.currentThemeID = addedID
        observable.deleteCurrentTheme()
        XCTAssertEqual(observable.themes.count, initialCount)
    }

    func testPreviewFontNameExtractsFirstFamilyFromCSSStack() {
        XCTAssertEqual(
            ReaderSettingsObservable.previewFontName(for: "\"Iowan Old Style\", Georgia, serif"),
            "Iowan Old Style"
        )
        XCTAssertEqual(
            ReaderSettingsObservable.previewFontName(for: "'Avenir Next', Avenir, sans-serif"),
            "Avenir Next"
        )
    }
}
