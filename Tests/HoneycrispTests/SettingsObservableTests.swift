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

    func testCustomToolbarColorTogglesAndMatchesPageBackground() {
        let observable = ReaderSettingsObservable(settings: settings)
        XCTAssertFalse(observable.hasCustomToolbarColor)
        XCTAssertNil(settings.currentTheme.light.toolbar)

        observable.hasCustomToolbarColor = true
        XCTAssertTrue(observable.hasCustomToolbarColor)
        XCTAssertEqual(settings.currentTheme.light.toolbar, settings.currentTheme.light.background)
        XCTAssertEqual(settings.currentTheme.dark.toolbar, settings.currentTheme.dark.background)

        observable.updateCurrentTheme { $0.light.toolbar = "#123456" }
        XCTAssertEqual(settings.currentTheme.light.toolbar, "#123456")

        observable.matchToolbarToBackground()
        XCTAssertEqual(settings.currentTheme.light.toolbar, settings.currentTheme.light.background)

        observable.hasCustomToolbarColor = false
        XCTAssertNil(settings.currentTheme.light.toolbar)
        XCTAssertNil(settings.currentTheme.dark.toolbar)
    }

    func testDefaultReadingModeDoesNotPostStructuralReloadNotification() {
        var structuralFired = false
        let token = NotificationCenter.default.addObserver(
            forName: .readerStructuralSettingsChanged, object: nil, queue: nil
        ) { _ in structuralFired = true }
        defer { NotificationCenter.default.removeObserver(token) }

        settings.defaultReadingMode = .paginated
        XCTAssertFalse(structuralFired)
        XCTAssertEqual(settings.defaultReadingMode, .paginated)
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

    func testResetAllToDefaultsPostsSingleSettingsNotification() {
        var notificationCount = 0
        let observer = NotificationCenter.default.addObserver(
            forName: SettingsManager.settingsChangedNotification,
            object: nil,
            queue: nil
        ) { _ in
            notificationCount += 1
        }
        defer { NotificationCenter.default.removeObserver(observer) }

        settings.resetAllToDefaults()
        XCTAssertEqual(notificationCount, 1)
    }
}
