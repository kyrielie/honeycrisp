import XCTest
@testable import Honeycrisp

final class FlowEngineKindTests: XCTestCase {
    func testDefaultResolvesToSettingsValue() {
        XCTAssertEqual(FlowEngineKind.resolved(settingsValue: .chapterHost, environment: [:]), .chapterHost)
        XCTAssertEqual(FlowEngineKind.resolved(settingsValue: .windowedDOM, environment: [:]), .windowedDOM)
        XCTAssertEqual(FlowEngineKind.resolved(settingsValue: .singleChapter, environment: [:]), .singleChapter)
        XCTAssertEqual(FlowEngineKind.resolved(settingsValue: .flowSurface, environment: [:]), .flowSurface)
    }

    func testLegacyEnvFlagOverridesSettingsToFlowSurface() {
        let env = [ChapterHostFlag.legacyEnvironmentKey: "1"]
        XCTAssertEqual(FlowEngineKind.resolved(settingsValue: .chapterHost, environment: env), .flowSurface)
        XCTAssertEqual(FlowEngineKind.resolved(settingsValue: .singleChapter, environment: env), .flowSurface)
    }

    func testFlowEngineEnvOverridesLegacyAndSettingsCaseInsensitively() {
        let env = [
            FlowEngineKind.environmentKey: "  SingleChapter ",
            ChapterHostFlag.legacyEnvironmentKey: "1",
        ]
        XCTAssertEqual(FlowEngineKind.resolved(settingsValue: .chapterHost, environment: env), .singleChapter)

        let windowed = [FlowEngineKind.environmentKey: "WINDOWEDDOM"]
        XCTAssertEqual(FlowEngineKind.resolved(settingsValue: .chapterHost, environment: windowed), .windowedDOM)

        let invalid = [FlowEngineKind.environmentKey: "unknown_engine"]
        XCTAssertEqual(FlowEngineKind.resolved(settingsValue: .windowedDOM, environment: invalid), .windowedDOM)
    }

    func testSettingsManagerPersistsAndResetsFlowEngine() {
        let suiteName = "FlowEngineKindTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("FlowEngineThemeStore-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = ThemeStore(directory: tempDir)
        let manager = SettingsManager(defaults: defaults, themeStore: store)
        XCTAssertEqual(manager.flowEngine, .chapterHost)

        manager.flowEngine = .singleChapter
        XCTAssertEqual(manager.flowEngine, .singleChapter)

        manager.flowEngine = .windowedDOM
        XCTAssertEqual(manager.flowEngine, .windowedDOM)

        manager.resetAllToDefaults()
        XCTAssertEqual(manager.flowEngine, .chapterHost)
    }

    func testChapterHostCSSStylesBothLegacyAndActiveSearchAndSpeechClasses() {
        let css = ChapterHostCSS.stylesheet
        XCTAssertTrue(css.contains("mark.epub-search-hit"))
        XCTAssertTrue(css.contains("mark.epub-search-hit.active"))
        XCTAssertTrue(css.contains("#hc-speech-overlay"))
        XCTAssertTrue(css.contains(".epub-speech-sentence"))
        XCTAssertTrue(css.contains(".epub-speech-word"))
    }
}
