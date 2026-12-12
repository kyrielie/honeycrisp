import XCTest

@testable import Honeycrisp

final class WindowedFlowSurfaceTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("WindowedFlowSurfaceTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempDir)
    }

    func testRenderSectionFragmentPreservesRTLDirection() throws {
        let ch0 = tempDir.appendingPathComponent("ch0.xhtml")
        let xhtml = """
        <html xmlns="http://www.w3.org/1999/xhtml" dir="rtl" lang="ar">
        <body><p id="p1">مرحبا بالعالم</p></body>
        </html>
        """
        let context = FlowDocumentBuilder.SectionContext(
            resource: 0,
            chapterURL: ch0,
            rootFolder: tempDir,
            spineLookup: [ch0.resolvingSymlinksInPath().standardizedFileURL: 0]
        )
        let fragment = try FlowDocumentBuilder.renderSectionFragment(html: xhtml, context: context)
        XCTAssertEqual(fragment.direction, "rtl")
        XCTAssertTrue(fragment.innerHTML.contains("id=\"hc-r0-p1\""))
        XCTAssertTrue(fragment.innerHTML.contains("مرحبا بالعالم"))
    }

    func testRenderSectionFragmentPrefersBodyDirectionOverHTML() throws {
        let ch0 = tempDir.appendingPathComponent("ch0.xhtml")
        let xhtml = """
        <html dir="ltr"><body dir="rtl"><p>Right to left body</p></body></html>
        """
        let context = FlowDocumentBuilder.SectionContext(
            resource: 0,
            chapterURL: ch0,
            rootFolder: tempDir,
            spineLookup: [:]
        )
        let fragment = try FlowDocumentBuilder.renderSectionFragment(html: xhtml, context: context)
        XCTAssertEqual(fragment.direction, "rtl")
    }

    func testWindowedFlowShellRendersHydratedAndPlaceholderSlots() {
        let slots = [
            WindowedFlowShell.Slot(
                resource: 0,
                byteCount: 1200,
                estimatedHeight: 900,
                initialInnerHTML: "<p>Chapter zero</p>",
                direction: "rtl"
            ),
            WindowedFlowShell.Slot(
                resource: 1,
                byteCount: 2400,
                estimatedHeight: 1400,
                initialInnerHTML: nil,
                direction: nil
            ),
        ]
        let html = WindowedFlowShell.html(
            slots: slots,
            language: "en",
            cosmetics: .default,
            hideImages: false,
            styleAO3Preface: true,
            removeParagraphIndents: true,
            restore: .init(resource: 0, offset: 42, fraction: nil)
        )
        XCTAssertTrue(html.contains("data-hc-mounted=\"1\""))
        XCTAssertTrue(html.contains("style=\"height:1400px\""))
        XCTAssertTrue(html.contains("dir=\"rtl\""))
        XCTAssertTrue(html.contains("data-hc-restore-resource="))
        XCTAssertTrue(html.contains("<p>Chapter zero</p>"))
        XCTAssertTrue(html.contains("text-indent: 0"))
    }

    @MainActor
    func testWindowedFlowSurfaceSectionProviderServesChaptersLazily() throws {
        let package = try ChapterHostWindowHarness.writeBook(chapters: 4, to: tempDir)
        let surface = WindowedFlowSurface()
        XCTAssertEqual(surface.engineKind, .windowedDOM)
        XCTAssertFalse(surface.supportsOverscrollChapterHandoff)

        surface.attach(
            package: package,
            cosmetics: .default,
            options: ChapterTransformOptions(harvestStyles: true),
            hideImages: false
        )

        let provider = try XCTUnwrap(surface.schemeHandler.appResourceProvider)
        let sectionData = try XCTUnwrap(provider("__app/section/2.html"))
        let sectionHTML = String(decoding: sectionData, as: UTF8.self)
        XCTAssertTrue(sectionHTML.contains("Chapter 2"))
        XCTAssertNil(provider("__app/section/99.html"))
        XCTAssertNil(provider("__app/unknown.html"))
    }
}
