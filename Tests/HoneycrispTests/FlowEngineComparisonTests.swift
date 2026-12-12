import AppKit
import Foundation
import WebKit
import XCTest

@testable import Honeycrisp

/// Automated side-by-side benchmark and invariant suite across all 3 `FlowEngineKind` modes:
/// `windowedDOM` (Dynamic), `flowSurface` (Full Book), and `singleChapter` (One Chapter at a Time).
/// Writes a Markdown comparison table to `build/diagnostics/flow-engine-comparison.md`.
@MainActor
final class FlowEngineComparisonTests: XCTestCase {
    private struct EngineMetrics {
        let kind: FlowEngineKind
        let openMs: Double
        let renderAllMs: Double?
        let jumpMs: Double
        let cosmeticMs: Double
        let offsetDrift: Int
        let domNodes: Int
        let iframeCount: Int
        let rtlComputed: String
        let indentPx: String
    }

    private struct BenchTarget {
        let webView: WKWebView
        let surface: FlowSurfaceController
        let nav: BenchNavDelegate
    }

    func testCompareAllThreeFlowEnginesAndWriteDiagnostics() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("FlowEngineBench-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let largeBookRoot = root.appendingPathComponent("large300", isDirectory: true)
        let largePackage = try FlowSurfaceTestHarness.writeBook(chapters: 300, to: largeBookRoot)

        let rtlRoot = root.appendingPathComponent("rtl", isDirectory: true)
        let rtlPackage = try FlowSurfaceTestHarness.writeBook(chapters: 3, to: rtlRoot) { idx in
            """
            <?xml version="1.0" encoding="utf-8"?>
            <html xmlns="http://www.w3.org/1999/xhtml" dir="rtl" lang="ar">
            <head><title>RTL \(idx)</title></head>
            <body><h2>الفصل \(idx + 1)</h2>
            <p style="text-indent: 2em;">مرحبا بالعالم في هذا الفصل التجريبي الطويل للاختبار.</p>
            <p style="text-indent: 2em;">فقرة ثانية للتأكد من اتجاه النص وإزالة المسافة البادئة.</p>
            </body></html>
            """
        }

        var results: [EngineMetrics] = []
        for kind in FlowEngineKind.allCases {
            let metrics = try await benchmark(kind: kind, largePackage: largePackage, rtlPackage: rtlPackage)
            results.append(metrics)
            XCTAssertEqual(metrics.rtlComputed, "rtl", "RTL computed direction failed for \(kind.rawValue)")
            XCTAssertEqual(metrics.indentPx, "0px", "removeParagraphIndents failed for \(kind.rawValue)")
            XCTAssertEqual(metrics.iframeCount, 0, "\(kind.rawValue) must not create iframes")
        }

        let lines = Self.formatReport(results)
        let reportURL = try TestDiagnostics.write("flow-engine-comparison.md", lines: lines)
        XCTAssertTrue(FileManager.default.fileExists(atPath: reportURL.path))
    }

    private func benchmark(
        kind: FlowEngineKind,
        largePackage: EPUBPackage,
        rtlPackage: EPUBPackage
    ) async throws -> EngineMetrics {
        let largeTarget = makeTarget(for: kind)
        defer {
            largeTarget.webView.navigationDelegate = nil
            largeTarget.webView.stopLoading()
        }

        let baseCosmetics = ReaderCosmeticSettings.chapterHostFixture
        let options = ChapterTransformOptions(harvestStyles: true, removeParagraphIndents: true)

        let renderAllMs: Double? = (kind == .flowSurface) ? measureRenderAllMs(package: largePackage, options: options) : nil

        let openStart = CFAbsoluteTimeGetCurrent()
        try await loadInitial(target: largeTarget, package: largePackage, cosmetics: baseCosmetics, options: options)
        let openMs = (CFAbsoluteTimeGetCurrent() - openStart) * 1000.0

        let jumpStart = CFAbsoluteTimeGetCurrent()
        try await jumpToChapter150(target: largeTarget)
        let jumpMs = (CFAbsoluteTimeGetCurrent() - jumpStart) * 1000.0

        let beforePos = (try? await largeTarget.surface.firstVisiblePosition(in: largeTarget.webView))?.offset ?? 0
        var largerCosmetics = baseCosmetics
        largerCosmetics.fontSizePercent = 140

        let cosmeticStart = CFAbsoluteTimeGetCurrent()
        try await largeTarget.surface.applyCosmetics(largerCosmetics, to: largeTarget.webView, mode: .scroll)
        try? await Task.sleep(nanoseconds: 80_000_000)
        let cosmeticMs = (CFAbsoluteTimeGetCurrent() - cosmeticStart) * 1000.0

        let afterPos = (try? await largeTarget.surface.firstVisiblePosition(in: largeTarget.webView))?.offset ?? 0
        let drift = abs(afterPos - beforePos)

        let domNodes = (try? await largeTarget.webView.evaluateJavaScript("document.getElementsByTagName('*').length") as? Int) ?? 0
        let iframeCount = (try? await largeTarget.webView.evaluateJavaScript("document.querySelectorAll('iframe').length") as? Int) ?? 0

        let rtlTarget = makeTarget(for: kind)
        defer {
            rtlTarget.webView.navigationDelegate = nil
            rtlTarget.webView.stopLoading()
        }
        try await loadInitial(target: rtlTarget, package: rtlPackage, cosmetics: baseCosmetics, options: options)
        let (rtlDir, indentPx) = await probeStyleInvariants(in: rtlTarget.webView)

        return EngineMetrics(
            kind: kind,
            openMs: openMs,
            renderAllMs: renderAllMs,
            jumpMs: jumpMs,
            cosmeticMs: cosmeticMs,
            offsetDrift: drift,
            domNodes: domNodes,
            iframeCount: iframeCount,
            rtlComputed: rtlDir,
            indentPx: indentPx
        )
    }

    private func measureRenderAllMs(package: EPUBPackage, options: ChapterTransformOptions) -> Double {
        let start = CFAbsoluteTimeGetCurrent()
        let lookup = Dictionary(
            uniqueKeysWithValues: package.spineURLs.enumerated().map {
                ($0.element.resolvingSymlinksInPath().standardizedFileURL, $0.offset)
            }
        )
        let ctx = MergedDocumentStrategy.SlotBuildContext(
            package: package, spineLookup: lookup, options: options, viewportHeight: 600)
        _ = MergedDocumentStrategy.buildSlots(mode: .all, around: 0, context: ctx)
        return (CFAbsoluteTimeGetCurrent() - start) * 1000.0
    }

    private func makeTarget(for kind: FlowEngineKind) -> BenchTarget {
        let cfg = WKWebViewConfiguration()
        cfg.userContentController = WKUserContentController()
        let surface = FlowSurfaceController(engineKind: kind)
        surface.install(into: cfg)
        let webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 800, height: 600), configuration: cfg)
        let nav = BenchNavDelegate()
        webView.navigationDelegate = nav
        return BenchTarget(webView: webView, surface: surface, nav: nav)
    }

    private func loadInitial(
        target: BenchTarget,
        package: EPUBPackage,
        cosmetics: ReaderCosmeticSettings,
        options: ChapterTransformOptions
    ) async throws {
        let exp = expectation(description: "load \(target.surface.engineKind.rawValue)")
        target.nav.onFinish = { exp.fulfill() }
        target.surface.attach(package: package, cosmetics: cosmetics, options: options, hideImages: false)
        try target.surface.loadWindow(around: 0, in: package, into: target.webView, restoring: .start)
        await fulfillment(of: [exp], timeout: 30)
        try? await Task.sleep(nanoseconds: 120_000_000)
    }

    private func jumpToChapter150(target: BenchTarget) async throws {
        if target.surface.engineKind == .singleChapter {
            let exp = expectation(description: "singleChapter jump 150")
            target.nav.onFinish = { exp.fulfill() }
            _ = try await target.surface.navigateTo(resource: 150, offset: 120, in: target.webView)
            await fulfillment(of: [exp], timeout: 15)
        } else {
            _ = try await target.surface.navigateTo(resource: 150, offset: 120, in: target.webView)
        }
        try? await Task.sleep(nanoseconds: 120_000_000)
    }

    private func probeStyleInvariants(in webView: WKWebView) async -> (String, String) {
        let js = """
        (function () {
          var p = document.querySelector('p');
          var cs = p ? getComputedStyle(p) : null;
          return JSON.stringify({ dir: cs ? cs.direction : '', indent: cs ? cs.textIndent : '' });
        })();
        """
        guard let json = try? await webView.evaluateJavaScript(js) as? String,
            let obj = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: String]
        else { return ("", "") }
        return (obj["dir"] ?? "", obj["indent"] ?? "")
    }

    private static func formatReport(_ rows: [EngineMetrics]) -> [String] {
        var lines = [
            "# Flow Engine Comparison Benchmark",
            "",
            "Synthetic 300-chapter EPUB open/jump/cosmetic benchmark + RTL and paragraph-indent invariant check.",
            "",
            "| Engine | Open 300ch (ms) | RenderAll (ms) | Jump ch150 (ms) | Cosmetic (ms) | Drift (chars) | DOM Nodes | Iframes | RTL | No-Indent |",
            "| :--- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | :---: | :---: |",
        ]
        for row in rows {
            let renderCol = row.renderAllMs.map { String(format: "%.1f", $0) } ?? "-"
            let line = String(
                format: "| `%@` | %.1f | %@ | %.1f | %.1f | %d | %d | %d | %@ | %@ |",
                row.kind.rawValue,
                row.openMs,
                renderCol,
                row.jumpMs,
                row.cosmeticMs,
                row.offsetDrift,
                row.domNodes,
                row.iframeCount,
                row.rtlComputed,
                row.indentPx
            )
            lines.append(line)
        }
        return lines
    }
}

private final class BenchNavDelegate: NSObject, WKNavigationDelegate {
    var onFinish: (() -> Void)?

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        let cb = onFinish
        onFinish = nil
        cb?()
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        let cb = onFinish
        onFinish = nil
        cb?()
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        let cb = onFinish
        onFinish = nil
        cb?()
    }
}
