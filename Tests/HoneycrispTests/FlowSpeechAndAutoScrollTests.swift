import Foundation
import WebKit
import XCTest
@testable import Honeycrisp

final class FlowSpeechAndAutoScrollTests: XCTestCase {

    @MainActor
    func testAutoScrollListenerClearsFrameOnInteraction() async throws {
        let webView = try await makeConfiguredFlowWebView(bodyHTML: """
            <section class="hc-chapter" id="hc-r0" data-resource="0">
              <p>Scroll content.</p>
            </section>
            """)

        // Set dummy animation frame id
        _ = try await evalJS(webView, "window.honeycrispAutoScrollFrame = 12345;")
        let beforeVal = try await evalJS(webView, "window.honeycrispAutoScrollFrame;") as? Int
        XCTAssertEqual(beforeVal, 12345)

        // Dispatch simulated wheel interaction
        _ = try await evalJS(webView, "window.dispatchEvent(new Event('wheel'));")
        let afterVal = try await evalJS(webView, "window.honeycrispAutoScrollFrame;")
        XCTAssertTrue(afterVal is NSNull || afterVal == nil)
    }

    @MainActor
    func testSpeechStartOffsetPointModeResolvesCrossSectionResource() async throws {
        let webView = try await makeConfiguredFlowWebView(
            bodyHTML: """
            <section class="hc-chapter" id="hc-r0" data-resource="0">
              <p>Chapter zero text.</p>
            </section>
            <section class="hc-chapter" id="hc-r1" data-resource="1">
              <p id="target-p">Chapter one target.</p>
            </section>
            """
        )

        let jsonStr = try await evalJS(
            webView,
            """
            (function() {
              var p = document.getElementById('target-p');
              var rect = p.getBoundingClientRect();
              return window.honeycrispSpeechStartOffset(0, 'point', rect.left + 10, rect.top + rect.height / 2);
            })();
            """
        ) as? String
        let data = try XCTUnwrap(jsonStr?.data(using: .utf8))
        let parsed = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(parsed["resource"] as? Int, 1)
        XCTAssertEqual(parsed["source"] as? String, "point")
    }

    @MainActor
    private func evalJS(_ webView: WKWebView, _ script: String) async throws -> Any? {
        try await withCheckedThrowingContinuation { continuation in
            webView.evaluateJavaScript(script, in: nil, in: .defaultClient) { result in
                switch result {
                case .success(let val): continuation.resume(returning: val)
                case .failure(let err): continuation.resume(throwing: err)
                }
            }
        }
    }

    @MainActor
    private func makeConfiguredFlowWebView(bodyHTML: String) async throws -> WKWebView {
        let surface = FlowSurface()
        let html = """
        <!doctype html>
        <html>
        <head>
          <meta charset="utf-8">
          <style id="honeycrisp-vars">:root { --hc-font-size: 16px; }</style>
        </head>
        <body>
          \(bodyHTML)
        </body>
        </html>
        """
        let dummy = EPUBPackage(
            rootFolder: URL(fileURLWithPath: "/tmp/fake-flow-book"),
            spineURLs: [],
            title: "Test",
            author: "",
            coverURL: nil,
            manifest: [:],
            spine: []
        )
        surface.attach(package: dummy, html: html)

        let config = WKWebViewConfiguration()
        surface.install(into: config)
        let webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 600, height: 600), configuration: config)

        let loaded = expectation(description: "Flow HTML loaded")
        let watcher = FlowSpeechWatcher { loaded.fulfill() }
        webView.navigationDelegate = watcher

        _ = webView.load(
            URLRequest(url: URL(string: "honeycrisp-epub://book/__app/flow.html")!)
        )
        await fulfillment(of: [loaded], timeout: 5.0)
        return webView
    }
}

private final class FlowSpeechWatcher: NSObject, WKNavigationDelegate {
    let onFinish: () -> Void
    init(onFinish: @escaping () -> Void) { self.onFinish = onFinish }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { onFinish() }
}
