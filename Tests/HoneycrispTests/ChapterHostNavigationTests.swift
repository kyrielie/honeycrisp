import XCTest
@testable import Honeycrisp

final class ChapterHostNavigationTests: XCTestCase {

    func testEPUBPackageProgressPercentByteWeighted() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let ch1 = dir.appendingPathComponent("ch1.xhtml")
        let ch2 = dir.appendingPathComponent("ch2.xhtml")
        try Data(repeating: 65, count: 100).write(to: ch1)
        try Data(repeating: 66, count: 300).write(to: ch2)

        let pkg = EPUBPackage(
            rootFolder: dir, spineURLs: [ch1, ch2], title: "T", author: "A", coverURL: nil)
        XCTAssertEqual(pkg.resourceByteSize(at: 0), 100)
        XCTAssertEqual(pkg.resourceByteSize(at: 1), 300)
        XCTAssertEqual(pkg.resourceByteSize(at: 5), 0)
        XCTAssertEqual(pkg.progressPercent(resource: 0, chapterFraction: 0.0), 0)
        XCTAssertEqual(pkg.progressPercent(resource: 0, chapterFraction: 1.0), 25)
        XCTAssertEqual(pkg.progressPercent(resource: 1, chapterFraction: 0.5), 63)
        XCTAssertEqual(pkg.progressPercent(resource: 1, chapterFraction: 1.0), 100)
    }

    func testNavigationLocationPreservesOptionalColumn() {
        let scrollLoc = NavigationLocation(resource: 2, offset: 140)
        XCTAssertNil(scrollLoc.column)
        let pagedLoc = NavigationLocation(resource: 2, offset: 0, column: 4)
        XCTAssertEqual(pagedLoc.column, 4)
        XCTAssertNotEqual(scrollLoc, pagedLoc)
    }

    @MainActor
    func testReceivePositionParsesFractionAndUpdatesSurfaceFlags() {
        let surface = ChapterHostSurface()
        XCTAssertTrue(surface.persistsProgress)
        XCTAssertTrue(surface.persistsPosition)
        var received: (ChapterHostSurface.Position, Int, Int)?
        surface.onPositionChange = { pos, page, pages in received = (pos, page, pages) }
        surface.receivePosition(#"{"resource":1,"offset":42,"chapterPage":2,"chapterPages":5,"fraction":0.35}"#)
        XCTAssertEqual(received?.0, ChapterHostSurface.Position(resource: 1, offset: 42))
        XCTAssertEqual(received?.1, 2)
        XCTAssertEqual(received?.2, 5)
        XCTAssertEqual(surface.lastReportedFraction, 0.35, accuracy: 0.0001)
    }

    func testResolveChapterLinkMatchesSpineAndFragment() {
        let root = URL(fileURLWithPath: "/tmp/book")
        let ch0 = root.appendingPathComponent("OEBPS/ch0.xhtml")
        let ch1 = root.appendingPathComponent("OEBPS/ch1.xhtml")
        let pkg = EPUBPackage(
            rootFolder: root, spineURLs: [ch0, ch1], title: "T", author: "A", coverURL: nil)
        let link = URL(string: "honeycrisp-epub://book/OEBPS/ch1.xhtml#note-3")!
        let resolved = ChapterHostSurface.resolveChapterLink(link, in: pkg)
        XCTAssertEqual(resolved?.resource, 1)
        XCTAssertEqual(resolved?.fragment, "note-3")

        let external = URL(string: "https://example.com/OEBPS/ch1.xhtml")!
        XCTAssertNil(ChapterHostSurface.resolveChapterLink(external, in: pkg))
    }

    func testHostScriptExportsFragmentAndChapterEndHelpers() {
        XCTAssertTrue(ChapterHostScript.source.contains("scrollToFragment: scrollToFragment"))
        XCTAssertTrue(ChapterHostScript.source.contains("scrollToChapterEnd: scrollToChapterEnd"))
    }
}
