import AppKit
import XCTest
@testable import Honeycrisp

@MainActor
final class AppDelegateInstallTests: XCTestCase {
    func testApplicationDelegateIsAppDelegate() {
        XCTAssertNotNil(NSApp.delegate, "NSApp.delegate must not be nil at runtime")
        XCTAssertTrue(NSApp.delegate is AppDelegate, "NSApp.delegate must be an instance of AppDelegate")
    }

    func testCleanupOrphanedExtractionDirectoriesRemovesOnlyOlderThanCutoff() throws {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("AppDelegateCleanupTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let staleDir = tempRoot.appendingPathComponent("EPUBReader_stale", isDirectory: true)
        let freshDir = tempRoot.appendingPathComponent("EPUBReader_fresh", isDirectory: true)
        let unrelatedDir = tempRoot.appendingPathComponent("Themes", isDirectory: true)
        try FileManager.default.createDirectory(at: staleDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: freshDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: unrelatedDir, withIntermediateDirectories: true)

        let past = Date(timeIntervalSinceNow: -120)
        try FileManager.default.setAttributes([.creationDate: past], ofItemAtPath: staleDir.path)

        let cutoff = Date(timeIntervalSinceNow: -30)
        AppDelegate.cleanupOrphanedExtractionDirectories(olderThan: cutoff, in: tempRoot)

        let deadline = Date(timeIntervalSinceNow: 2.0)
        while FileManager.default.fileExists(atPath: staleDir.path), Date() < deadline {
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.02))
        }

        XCTAssertFalse(FileManager.default.fileExists(atPath: staleDir.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: freshDir.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: unrelatedDir.path))
    }
}
