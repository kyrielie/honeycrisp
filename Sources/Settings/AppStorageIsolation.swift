import Foundation

/// Isolates shared persistence (`UserDefaults` and the on-disk Themes directory)
/// when Honeycrisp is launched as an XCTest host so running the test suite never
/// reads or mutates the user's installed app preferences or theme files.
enum AppStorageIsolation {
    static var isRunningTests: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }

    static let userDefaults: UserDefaults = {
        guard isRunningTests else { return .standard }
        let suiteName = "HoneycrispTests.Host.\(ProcessInfo.processInfo.processIdentifier)"
        let defaults = UserDefaults(suiteName: suiteName) ?? .standard
        defaults.removePersistentDomain(forName: suiteName)
        return defaults
    }()

    static let themesDirectoryURL: URL = {
        if isRunningTests {
            return FileManager.default.temporaryDirectory
                .appendingPathComponent("HoneycrispTests-Themes-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
        }
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        return appSupport.appendingPathComponent("Honeycrisp/Themes", isDirectory: true)
    }()
}
