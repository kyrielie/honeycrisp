import XCTest

@testable import Honeycrisp

final class SingleChapterFlowTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("SingleChapterFlowTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempDir)
    }

    func testBootstrapEncodesResourceAndRestoreFields() {
        let js = SingleChapterFlowScript.bootstrap(
            resource: 3,
            spineCount: 12,
            restoreOffset: 140,
            restoreFraction: nil,
            restoreEnd: false
        )
        XCTAssertTrue(js.contains("window.__hcSingleChapterConfig"))
        XCTAssertTrue(js.contains("\"resource\":3"))
        XCTAssertTrue(js.contains("\"spineCount\":12"))
        XCTAssertTrue(js.contains("\"restoreOffset\":140"))
    }

    @MainActor
    func testSingleChapterSurfaceReportsCapabilitiesAndEdgeState() {
        let surface = SingleChapterFlowSurface()
        XCTAssertEqual(surface.engineKind, .singleChapter)
        XCTAssertTrue(surface.supportsOverscrollChapterHandoff)

        var reported: ChapterHostSurface.Position?
        surface.onPositionChange = { pos, _, _ in reported = pos }

        let payload = """
        {"resource":2,"offset":45,"chapterPage":3,"chapterPages":3,"fraction":1.0,"atTop":false,"atBottom":true}
        """
        surface.receivePosition(payload)
        XCTAssertEqual(reported, ChapterHostSurface.Position(resource: 2, offset: 45))
        XCTAssertEqual(surface.currentResource, 2)
        XCTAssertEqual(surface.edgeState, .init(atTop: false, atBottom: true))
    }

    @MainActor
    func testPrewarmNeighborsPopulatesPreparedCache() throws {
        let package = try ChapterHostWindowHarness.writeBook(chapters: 4, to: tempDir)
        let surface = SingleChapterFlowSurface()
        surface.attach(
            package: package,
            cosmetics: .default,
            options: ChapterTransformOptions(harvestStyles: true),
            hideImages: false
        )

        surface.prewarmNeighbors(around: 1, in: package)

        let exp = expectation(description: "neighbor chapters cached")
        DispatchQueue.global(qos: .userInitiated).async {
            let deadline = Date().addingTimeInterval(3.0)
            while Date() < deadline {
                let ready = DispatchQueue.main.sync {
                    surface.cachedChapterData(for: package.spineURLs[0]) != nil
                        && surface.cachedChapterData(for: package.spineURLs[2]) != nil
                }
                if ready {
                    exp.fulfill()
                    return
                }
                Thread.sleep(forTimeInterval: 0.02)
            }
        }
        wait(for: [exp], timeout: 4.0)
        XCTAssertNotNil(surface.cachedChapterData(for: package.spineURLs[0]))
        XCTAssertNotNil(surface.cachedChapterData(for: package.spineURLs[2]))
    }
}
