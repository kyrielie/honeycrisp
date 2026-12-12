import AppKit
import Foundation
import WebKit
import XCTest

@testable import Honeycrisp

/// Automated side-by-side benchmark and invariant suite across all 4 `FlowEngineKind` modes:
/// `chapterHost`, `flowSurface`, `windowedDOM` (Option C), and `singleChapter` (Option A).
/// Writes a Markdown comparison table to `build/diagnostics/flow-engine-comparison.md`.
@MainActor
final class FlowEngineComparisonTests: XCTestCase {
    private struct EngineMetrics {
        let kind: FlowEngineKind
        let openMs: Double
        let jumpMs: Double
        let cosmeticMs: Double
        let offsetDrift: Int
        let domNodes: Int
        let iframeCount: Int
        let rtlComputed: String
        let indentPx: String
    }

    func testCompareAllFourFlowEnginesAndWriteDiagnostics() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("FlowEngineBench-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let largeBookRoot = root.appendingPathComponent("large300", isDirectory: true)
        let largePackage = try ChapterHostWindowHarness.writeBook(chapters: 300, to: largeBookRoot)

        let rtlRoot = root.appendingPathComponent("rtl", isDirectory: true)
        let rtlPackage = try ChapterHostWindowHarness.writeBook(chapters: 3, to: rtlRoot) { idx in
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
            if kind == .windowedDOM || kind == .singleChapter {
                XCTAssertEqual(metrics.iframeCount, 0, "\(kind.rawValue) must not create iframes")
            }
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
        let (largeWebView, largeSurface, largeNav) = makeWebView(for: kind)
        defer {
            largeWebView.navigationDelegate = nil
            largeWebView.stopLoading()
        }

        let baseCosmetics = ReaderCosmeticSettings.chapterHostFixture
        let options = ChapterTransformOptions(harvestStyles: true, removeParagraphIndents: true)

        let openStart = CFAbsoluteTimeGetCurrent()
        try await loadInitial(
            surface: largeSurface, package: largePackage, cosmetics: baseCosmetics,
            options: options, into: largeWebView, nav: largeNav)
        let openMs = (CFAbsoluteTimeGetCurrent() - openStart) * 1000.0

        let jumpStart = CFAbsoluteTimeGetCurrent()
        try await jumpToChapter150(surface: largeSurface, package: largePackage, into: largeWebView, nav: largeNav)
        let jumpMs = (CFAbsoluteTimeGetCurrent() - jumpStart) * 1000.0

        let beforePos = await readOffset(surface: largeSurface, in: largeWebView)
        var largerCosmetics = baseCosmetics
        largerCosmetics.fontSize = 24

        let cosmeticStart = CFAbsoluteTimeGetCurrent()
        try await largeSurface.applyCosmetics(largerCosmetics, to: largeWebView, mode: .scroll)
        try? await Task.sleep(nanoseconds: 80_000_000)
        let cosmeticMs = (CFAbsoluteTimeGetCurrent() - cosmeticStart) * 1000.0

        let afterPos = await readOffset(surface: largeSurface, in: largeWebView)
        let drift = abs(afterPos - beforePos)

        let domNodes = (try? await largeWebView.evaluateJavaScript("document.getElementsByTagName('*').length") as? Int) ?? 0
        let iframeCount = (try? await largeWebView.evaluateJavaScript("document.querySelectorAll('iframe').length") as? Int) ?? 0

        let (rtlWebView, rtlSurface, rtlNav) = makeWebView(for: kind)
        defer {
            rtlWebView.navigationDelegate = nil
            rtlWebView.stopLoading()
        }
        try await loadInitial(
            surface: rtlSurface, package: rtlPackage, cosmetics: baseCosmetics,
            options: options, into: rtlWebView, nav: rtlNav)
        let (rtlDir, indentPx) = await probeStyleInvariants(kind: kind, in: rtlWebView)

        return EngineMetrics(
            kind: kind,
            openMs: openMs,
            jumpMs: jumpMs,
            cosmeticMs: cosmeticMs,
            offsetDrift: drift,
            domNodes: domNodes,
            iframeCount: iframeCount,
            rtlComputed: rtlDir,
            indentPx: indentPx
        )
    }

    private func makeWebView(for kind: FlowEngineKind) -> (WKWebView, FlowingSurface, BenchNavDelegate) {
        let cfg = WKWebViewConfiguration()
        cfg.userContentController = WKUserContentController()
        let surface: FlowingSurface
        switch kind {
        case .chapterHost: surface = ChapterHostSurface()
        case .flowSurface: surface = FlowSurface()
        case .windowedDOM: surface = WindowedFlowSurface()
        case .singleChapter: surface = SingleChapterFlowSurface()
        }
        surface.install(into: cfg)
        let webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 800, height: 600), configuration: cfg)
        let nav = BenchNavDelegate()
        webView.navigationDelegate = nav
        return (webView, surface, nav)
    }

    private func loadInitial(
        surface: FlowingSurface,
        package: EPUBPackage,
        cosmetics: ReaderCosmeticSettings,
        options: ChapterTransformOptions,
        into webView: WKWebView,
        nav: BenchNavDelegate
    ) async throws {
        let exp = expectation(description: "load \(surface.engineKind.rawValue)")
        nav.onFinish = { exp.fulfill() }
        if let host = surface as? HostedFlowSurface {
            host.attach(package: package, cosmetics: cosmetics, options: options, hideImages: false)
            try host.loadWindow(around: 0, in: package, into: webView, restoring: .start)
        } else if let flow = surface as? FlowSurface {
            flow.attach(package: package)
            let html = try FlowDocumentBuilder.buildFlowDocument(
                package: package, cosmetics: cosmetics, options: options, hideImages: false)
            flow.loadFlow(html: html, into: webView)
        }
        await fulfillment(of: [exp], timeout: 30)
        try? await Task.sleep(nanoseconds: 120_000_000)
    }

    private func jumpToChapter150(
        surface: FlowingSurface,
        package: EPUBPackage,
        into webView: WKWebView,
        nav: BenchNavDelegate
    ) async throws {
        if let single = surface as? SingleChapterFlowSurface {
            let exp = expectation(description: "singleChapter jump 150")
            nav.onFinish = { exp.fulfill() }
            _ = try await single.navigateTo(resource: 150, offset: 120, in: webView)
            await fulfillment(of: [exp], timeout: 15)
        } else if let host = surface as? HostedFlowSurface {
            _ = try await host.navigateTo(resource: 150, offset: 120, in: webView)
        } else {
            _ = try? await webView.evaluateJavaScript(
                "var s = document.getElementById('hc-r150'); if (s) { window.scrollTo(0, s.offsetTop); }")
        }
        try? await Task.sleep(nanoseconds: 120_000_000)
    }

    private func readOffset(surface: FlowingSurface, in webView: WKWebView) async -> Int {
        if let host = surface as? HostedFlowSurface,
            let pos = try? await host.firstVisiblePosition(in: webView)
        {
            return pos.offset
        }
        let val = try? await webView.evaluateJavaScript("Math.round(window.scrollY)") as? Int
        return val ?? 0
    }

    private func probeStyleInvariants(kind: FlowEngineKind, in webView: WKWebView) async -> (String, String) {
        let js: String
        if kind == .chapterHost {
            js = """
            (function () {
              var f = document.querySelector('iframe');
              var doc = f && f.contentDocument ? f.contentDocument : document;
              var p = doc.querySelector('p');
              var cs = p ? doc.defaultView.getComputedStyle(p) : null;
              return JSON.stringify({ dir: cs ? cs.direction : '', indent: cs ? cs.textIndent : '' });
            })();
            """
        } else {
            js = """
            (function () {
              var p = document.querySelector('p');
              var cs = p ? getComputedStyle(p) : null;
              return JSON.stringify({ dir: cs ? cs.direction : '', indent: cs ? cs.textIndent : '' });
            })();
            """
        }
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
            "| Engine | Open 300ch (ms) | Jump ch150 (ms) | Cosmetic (ms) | Drift (chars) | DOM Nodes | Iframes | RTL | No-Indent |",
            "| :--- | ---: | ---: | ---: | ---: | ---: | ---: | :---: | :---: |",
        ]
        for row in rows {
            let line = String(
                format: "| `%@` | %.1f | %.1f | %.1f | %d | %d | %d | %@ | %@ |",
                row.kind.rawValue,
                row.openMs,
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
