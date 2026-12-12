import XCTest

@testable import Honeycrisp

final class FlowEngineKindTests: XCTestCase {
    func testEnvironmentOverridePrecedence() {
        XCTAssertEqual(
            FlowEngineKind.resolved(settingsValue: .windowedDOM, environment: ["HONEYCRISP_FLOW_ENGINE": "singlechapter"]),
            .singleChapter
        )
        XCTAssertEqual(
            FlowEngineKind.resolved(settingsValue: .windowedDOM, environment: ["HONEYCRISP_FLOW_ENGINE": "WINDOWEDDOM"]),
            .windowedDOM
        )
        XCTAssertEqual(
            FlowEngineKind.resolved(settingsValue: .windowedDOM, environment: ["HONEYCRISP_FLOW_ENGINE": "flowsurface"]),
            .flowSurface
        )
        XCTAssertEqual(
            FlowEngineKind.resolved(settingsValue: .singleChapter, environment: ["HONEYCRISP_FLOW_ENGINE": "invalid"]),
            .singleChapter
        )
        XCTAssertEqual(
            FlowEngineKind.resolved(settingsValue: .flowSurface, environment: [:]),
            .flowSurface
        )
    }

    func testSettingsManagerPersistsMigratesAndResetsFlowEngine() {
        let suiteName = "FlowEngineKindTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("FlowEngineThemeStore-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        // Retired "chapterhost" preference falls back cleanly to .windowedDOM.
        defaults.set("chapterhost", forKey: "readerFlowEngine")
        let store = ThemeStore(directoryURL: tempDir)
        let manager = SettingsManager(defaults: defaults, themeStore: store)
        XCTAssertEqual(manager.flowEngine, .windowedDOM)

        manager.flowEngine = .singleChapter
        XCTAssertEqual(manager.flowEngine, .singleChapter)

        manager.flowEngine = .flowSurface
        XCTAssertEqual(manager.flowEngine, .flowSurface)

        manager.resetAllToDefaults()
        XCTAssertEqual(manager.flowEngine, .windowedDOM)
    }

    func testReaderCSSStylesBothLegacyAndActiveSearchAndSpeechClasses() {
        let css = ReaderCSS.stylesheet
        XCTAssertTrue(css.contains("mark.epub-search-hit"))
        XCTAssertTrue(css.contains("mark.epub-search-hit.active"))
        XCTAssertTrue(css.contains("#hc-speech-overlay"))
        XCTAssertTrue(css.contains(".epub-speech-sentence"))
        XCTAssertTrue(css.contains(".epub-speech-word"))
    }

    func testScrollLoadingDisplayTitles() {
        XCTAssertEqual(FlowEngineKind.windowedDOM.label, "Dynamic (Recommended)")
        XCTAssertEqual(FlowEngineKind.flowSurface.label, "Full Book")
        XCTAssertEqual(FlowEngineKind.singleChapter.label, "One Chapter at a Time")
    }
}
