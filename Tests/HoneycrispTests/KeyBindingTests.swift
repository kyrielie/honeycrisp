import AppKit
import XCTest
@testable import Honeycrisp

final class KeyBindingTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!
    private var themeDir: URL!
    private var settings: SettingsManager!

    override func setUpWithError() throws {
        try super.setUpWithError()
        suiteName = "com.noliaphyta.Honeycrisp.KeyBindingTests.\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        themeDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("KeyBindingTestsThemes-\(UUID().uuidString)", isDirectory: true)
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

    func testEqualityAndHashingMaskIrrelevantModifierFlags() {
        let plain = KeyBinding(key: "F", modifiers: [.command])
        let withNumericPad = KeyBinding(key: "f", modifiers: [.command, .numericPad, .function])

        XCTAssertEqual(plain, withNumericPad)
        XCTAssertEqual(plain.hashValue, withNumericPad.hashValue)
        XCTAssertEqual(plain.key, "f")
    }

    func testDisplayStringFormatsModifiersAndSpecialKeys() {
        let complex = KeyBinding(key: "p", modifiers: [.control, .option, .shift, .command])
        XCTAssertEqual(complex.displayString, "⌃⌥⇧⌘P")

        let space = KeyBinding(key: " ", modifiers: [.command])
        XCTAssertEqual(space.displayString, "⌘Space")

        XCTAssertEqual(RebindableAction.nextChapter.defaultBinding.displayString, "⌘→")
        XCTAssertEqual(RebindableAction.previousChapter.defaultBinding.displayString, "⌘←")
        XCTAssertEqual(RebindableAction.goToBeginning.defaultBinding.displayString, "⌥⌘↑")
        XCTAssertEqual(RebindableAction.goToEnd.defaultBinding.displayString, "⌥⌘↓")
    }

    func testAllRebindableActionsHaveUniqueDefaultBindings() {
        let defaults = RebindableAction.allCases.map(\.defaultBinding)
        XCTAssertEqual(Set(defaults).count, RebindableAction.allCases.count)
    }

    func testSetKeyBindingPersistsAndPostsNotification() {
        let expectation = expectation(forNotification: .keyBindingsChanged, object: nil)
        let custom = KeyBinding(key: "k", modifiers: [.command, .option])

        settings.setKeyBinding(custom, for: .toggleBookmark)
        wait(for: [expectation], timeout: 1.0)

        XCTAssertEqual(settings.keyBindings[.toggleBookmark], custom)
        XCTAssertEqual(settings.action(boundTo: custom), .toggleBookmark)
    }

    func testCorruptStoredBindingsFallBackToDefaults() {
        defaults.set(Data("not-json".utf8), forKey: "readerKeyBindings")
        let loaded = settings.keyBindings

        XCTAssertEqual(loaded.count, RebindableAction.allCases.count)
        for action in RebindableAction.allCases {
            XCTAssertEqual(loaded[action], action.defaultBinding)
        }
    }

    func testIsReservedBlocksSystemShortcuts() {
        XCTAssertTrue(settings.isReserved(KeyBinding(key: "q", modifiers: [.command])))
        XCTAssertTrue(settings.isReserved(KeyBinding(key: ",", modifiers: [.command])))
        XCTAssertTrue(settings.isReserved(KeyBinding(key: "w", modifiers: [.command])))
        XCTAssertTrue(settings.isReserved(KeyBinding(key: "c", modifiers: [.command])))
        XCTAssertFalse(settings.isReserved(KeyBinding(key: "d", modifiers: [.command])))
    }
}
