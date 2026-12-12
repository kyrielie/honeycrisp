import AppKit
import Foundation
import WebKit

/// Single Swift -> JS command table for `window.honeycrispHost` in `.defaultClient`.
/// Replaces duplicated `callAsyncJavaScript` wrappers and eliminates JS method-name drift.
enum HostCommands {
    struct ScriptCall {
        let body: String
        let arguments: [String: Any]
    }

    nonisolated static func offsetOfFirstVisibleText(x column: Double?) -> ScriptCall {
        ScriptCall(
            body: "return window.honeycrispHost ? JSON.stringify(window.honeycrispHost.offsetOfFirstVisibleText(x)) : 'null';",
            arguments: ["x": column.map { $0 as Any } ?? NSNull()]
        )
    }

    nonisolated static func restoreTo(resource: Int, offset: Int?, fraction: Double?) -> ScriptCall {
        ScriptCall(
            body: "return window.honeycrispHost ? window.honeycrispHost.restoreTo(resource, offset, fraction) : false;",
            arguments: [
                "resource": resource,
                "offset": offset.map { $0 as Any } ?? NSNull(),
                "fraction": fraction.map { $0 as Any } ?? NSNull(),
            ]
        )
    }

    nonisolated static func ensureResident(resource: Int) -> ScriptCall {
        ScriptCall(
            body: "return window.honeycrispHost && window.honeycrispHost.ensureResident ? window.honeycrispHost.ensureResident(resource) : true;",
            arguments: ["resource": resource]
        )
    }

    nonisolated static func scrollToFragment(resource: Int, fragment: String) -> ScriptCall {
        ScriptCall(
            body: "return window.honeycrispHost ? window.honeycrispHost.scrollToFragment(resource, fragment) : false;",
            arguments: ["resource": resource, "fragment": fragment]
        )
    }

    nonisolated static func scrollToChapterEnd(resource: Int) -> ScriptCall {
        ScriptCall(
            body: "return window.honeycrispHost ? window.honeycrispHost.scrollToChapterEnd(resource) : false;",
            arguments: ["resource": resource]
        )
    }

    nonisolated static func pageLocation(resource: Int, isPaged: Bool) -> ScriptCall {
        ScriptCall(
            body: "return window.honeycrispHost ? window.honeycrispHost.pageLocation(resource, isPaged) : null;",
            arguments: ["resource": resource, "isPaged": isPaged]
        )
    }

    nonisolated static func setSearchTerm(_ term: String) -> ScriptCall {
        ScriptCall(
            body: "return window.honeycrispHost ? window.honeycrispHost.setSearchTerm(term) : 0;",
            arguments: ["term": term]
        )
    }

    nonisolated static func activateHitAtOffset(resource: Int, offset: Int, isPaged: Bool) -> ScriptCall {
        ScriptCall(
            body: "return window.honeycrispHost ? window.honeycrispHost.activateHitAtOffset(resource, offset, isPaged) : false;",
            arguments: ["resource": resource, "offset": offset, "isPaged": isPaged]
        )
    }

    nonisolated static func selectedText() -> ScriptCall {
        ScriptCall(
            body: "return window.honeycrispHost ? window.honeycrispHost.selectedText() : '';",
            arguments: [:]
        )
    }

    nonisolated static func speechStartOffset(resource: Int, mode: String, point: NSPoint?) -> ScriptCall {
        ScriptCall(
            body: "return window.honeycrispHost ? window.honeycrispHost.speechStartOffset(resource, mode, x, y) : null;",
            arguments: [
                "resource": resource,
                "mode": mode,
                "x": point.map { Double($0.x) as Any } ?? NSNull(),
                "y": point.map { Double($0.y) as Any } ?? NSNull(),
            ]
        )
    }

    nonisolated static func speechHighlight(
        resource: Int,
        sentenceRange: Range<Int>,
        wordRange: Range<Int>?,
        follow: Bool
    ) -> ScriptCall {
        ScriptCall(
            body: "return window.honeycrispHost ? window.honeycrispHost.speechHighlight(res, s0, s1, w0, w1, follow) : false;",
            arguments: [
                "res": resource,
                "s0": sentenceRange.lowerBound,
                "s1": sentenceRange.upperBound,
                "w0": wordRange?.lowerBound ?? -1,
                "w1": wordRange?.upperBound ?? -1,
                "follow": follow,
            ]
        )
    }

    nonisolated static func clearSpeechHighlight() -> ScriptCall {
        ScriptCall(
            body: "if (window.honeycrispHost) { window.honeycrispHost.clearSpeechHighlight(); }",
            arguments: [:]
        )
    }

    nonisolated static func startAutoScroll(speed: Double) -> ScriptCall {
        ScriptCall(
            body: "if (window.honeycrispHost) { window.honeycrispHost.startAutoScroll(speed); }",
            arguments: ["speed": speed]
        )
    }

    nonisolated static func stopAutoScroll() -> ScriptCall {
        ScriptCall(
            body: "if (window.honeycrispHost) { window.honeycrispHost.stopAutoScroll(); }",
            arguments: [:]
        )
    }

    nonisolated static func applyUserCSS(_ css: String) -> ScriptCall {
        ScriptCall(
            body: "return window.honeycrispHost ? window.honeycrispHost.applyUserCSS(css) : 0;",
            arguments: ["css": css]
        )
    }

    nonisolated static func reveal() -> ScriptCall {
        ScriptCall(
            body: "if (window.honeycrispHost) { window.honeycrispHost.reveal(); }",
            arguments: [:]
        )
    }

    nonisolated static func pagedApplyCSSSnapshot(_ css: String) -> ScriptCall {
        ScriptCall(
            body: """
                var style = document.getElementById('honeycrisp-user');
                if (!style || !window.qlSetup) { return null; }
                var offset = window.qlOffsetAtCurrentColumn();
                var before = window.qlProgressFraction();
                style.textContent = css;
                return JSON.stringify({ offset: offset, before: before });
                """,
            arguments: ["css": css]
        )
    }

    nonisolated static func pagedReflow(cols: Int, offset: Int, fraction: Double) -> ScriptCall {
        ScriptCall(
            body: "window.qlSetup(cols); if (offset > 0) { window.qlNavigateToOffset(offset); } else { window.qlScrollToFraction(before); }",
            arguments: ["cols": cols, "offset": offset, "before": fraction]
        )
    }

    @MainActor
    @discardableResult
    static func run(_ call: ScriptCall, in webView: WKWebView) async throws -> Any? {
        try await webView.callAsyncJavaScript(
            call.body,
            arguments: call.arguments,
            in: nil,
            contentWorld: .defaultClient
        )
    }
}
