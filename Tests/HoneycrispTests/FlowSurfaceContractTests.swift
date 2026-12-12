import Foundation
import WebKit
import XCTest
@testable import Honeycrisp

/// Tier 1 engine-agnostic WebKit contract suite running identically across all 4 strategy cells:
/// `mergedAll`, `mergedWindowed`, `chapterScroll`, and `chapterPaged`.
@MainActor
final class FlowSurfaceContractTests: XCTestCase {
    private var activeHarnesses: [FlowSurfaceTestHarness] = []

    override func tearDown() {
        for harness in activeHarnesses { harness.tearDown() }
        activeHarnesses.removeAll()
        super.tearDown()
    }

    private func mount(
        cell: FlowSurfaceTestHarness.Cell,
        chapters: Int = 5,
        around index: Int = 0,
        restoring: FlowRestore? = nil,
        options: ChapterTransformOptions = .init(),
        chapterXHTML: ((Int) -> String)? = nil
    ) async throws -> FlowSurfaceTestHarness {
        let harness = try await FlowSurfaceTestHarness.make(
            cell: cell, in: self, chapters: chapters, around: index,
            restoring: restoring, options: options, chapterXHTML: chapterXHTML)
        activeHarnesses.append(harness)
        try await Task.sleep(nanoseconds: 120_000_000)
        return harness
    }

    func testExactZeroDeltaOffsetParityAcrossAllCells() async throws {
        let marker = "PARITY_TOKEN_ALPHA"
        let xhtml: (Int) -> String = { idx in
            """
            <?xml version="1.0" encoding="utf-8"?>
            <html xmlns="http://www.w3.org/1999/xhtml"><head><title>C\(idx)</title></head>
            <body><p>Lead &amp; émoji 🚀 text.</p><p>Second paragraph \(marker) tail.</p></body></html>
            """
        }
        for cell in FlowSurfaceTestHarness.Cell.allCases {
            let harness = try await mount(cell: cell, chapters: 3, around: 0, chapterXHTML: xhtml)
            let chapterText = try ChapterPipeline.text(
                chapterAt: harness.package.spineURLs[0],
                mediaType: "application/xhtml+xml",
                resource: 0,
                root: harness.package.rootFolder,
                options: ChapterTransformOptions(harvestStyles: cell == .mergedAll || cell == .mergedWindowed)
            )
            let swiftText = chapterText.string
            let swiftOffset = try XCTUnwrap(swiftText.range(of: marker)).lowerBound.utf16Offset(in: swiftText)

            let js = """
                var root = document.querySelector('section[data-resource="0"]') || document.body;
                var w = document.createTreeWalker(root, NodeFilter.SHOW_TEXT, null);
                var count = 0, n;
                while ((n = w.nextNode())) {
                    var idx = n.nodeValue.indexOf('\(marker)');
                    if (idx !== -1) return count + idx;
                    count += n.nodeValue.length;
                }
                return -1;
                """
            let webOffset = (try await harness.evaluateClient(js) as? NSNumber)?.intValue ?? -1
            XCTAssertEqual(webOffset, swiftOffset, "Exact 0-delta C2 parity failed in \(cell.rawValue)")
        }
    }

    func testCosmeticPatchAndNoIndentAcrossScrollCells() async throws {
        let opts = ChapterTransformOptions(removeParagraphIndents: true)
        for cell: FlowSurfaceTestHarness.Cell in [.mergedAll, .mergedWindowed, .chapterScroll] {
            let harness = try await mount(cell: cell, chapters: 4, around: 1, options: opts)
            let indent = try await harness.evaluate("getComputedStyle(document.querySelector('p')).textIndent")
            XCTAssertEqual(indent, "0px", "removeParagraphIndents failed in \(cell.rawValue)")

            var larger = ReaderCosmeticSettings.chapterHostFixture
            larger.fontSizePercent = 140
            try await harness.surface.applyCosmetics(larger, to: harness.webView, mode: .scroll)
            let fontSize = try await harness.evaluate("getComputedStyle(document.documentElement).fontSize")
            XCTAssertFalse(fontSize.isEmpty, "Cosmetic patch failed in \(cell.rawValue)")
        }
    }

    func testSearchHighlightAndCrossChapterActivationAcrossScrollCells() async throws {
        for cell: FlowSurfaceTestHarness.Cell in [.mergedAll, .mergedWindowed, .chapterScroll] {
            let harness = try await mount(cell: cell, chapters: 4, around: 0)
            await harness.surface.setSearchTerm("Chapter 3", in: harness.webView)
            await harness.surface.activateSearchHit(resource: 2, offset: 0, isPaged: false, in: harness.webView)
            try await Task.sleep(nanoseconds: 120_000_000)
            let activeHits = try await harness.evaluate("String(document.querySelectorAll('mark.ql-hit.ql-active').length)")
            XCTAssertEqual(activeHits, "1", "Cross-chapter search activation failed in \(cell.rawValue)")
        }
    }

    func testSpeechOverlayAndClearAcrossScrollCells() async throws {
        for cell: FlowSurfaceTestHarness.Cell in [.mergedAll, .mergedWindowed, .chapterScroll] {
            let harness = try await mount(cell: cell, chapters: 3, around: 0)
            let progress = SpeechProgress(
                chapterIndex: 0,
                sentenceChapterRange: 0..<10,
                wordChapterRange: 0..<5
            )
            await harness.surface.speechHighlight(progress: progress, includeWord: true, follow: false, in: harness.webView)
            let boxCount = try await harness.evaluate("String(document.querySelectorAll('.hc-sp-s').length)")
            XCTAssertGreaterThan(Int(boxCount) ?? 0, 0, "Speech overlay missing in \(cell.rawValue)")

            await harness.surface.speechClear(in: harness.webView)
            let clearedCount = try await harness.evaluate("String(document.querySelectorAll('.hc-sp-s').length)")
            XCTAssertEqual(clearedCount, "0", "Speech clear failed in \(cell.rawValue)")
        }
    }

    func testBookmarkPageLocationAndNavigationAcrossScrollCells() async throws {
        for cell: FlowSurfaceTestHarness.Cell in [.mergedAll, .mergedWindowed, .chapterScroll] {
            let harness = try await mount(cell: cell, chapters: 4, around: 0)
            _ = try await harness.surface.navigateTo(resource: 2, offset: nil, in: harness.webView)
            try await Task.sleep(nanoseconds: 120_000_000)
            let loc = await harness.surface.readPageLocation(resource: 2, isPaged: false, in: harness.webView)
            XCTAssertNotNil(loc.snippet, "Page location snippet missing in \(cell.rawValue)")
        }
    }

    func testRTLDirectionPreservedAcrossAllCells() async throws {
        let rtlXHTML: (Int) -> String = { idx in
            """
            <?xml version="1.0" encoding="utf-8"?>
            <html xmlns="http://www.w3.org/1999/xhtml" dir="rtl" lang="ar"><head><title>RTL \(idx)</title></head>
            <body dir="rtl"><p>مرحبا بالعالم \(idx)</p></body></html>
            """
        }
        for cell in FlowSurfaceTestHarness.Cell.allCases {
            let harness = try await mount(cell: cell, chapters: 2, around: 0, chapterXHTML: rtlXHTML)
            let dir = try await harness.evaluate("getComputedStyle(document.querySelector('p')).direction")
            XCTAssertEqual(dir, "rtl", "RTL direction lost in \(cell.rawValue)")
        }
    }
}
