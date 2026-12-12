import AppKit
import Foundation
import WebKit

extension SingleChapterFlowSurface {
    func firstVisiblePosition(in webView: WKWebView, x column: Double?) async throws -> ChapterHostSurface.Position? {
        let arg: Any = column.map { $0 as Any } ?? NSNull()
        let result = try await webView.callAsyncJavaScript(
            "return window.honeycrispHost ? JSON.stringify(window.honeycrispHost.offsetOfFirstVisibleText(x)) : 'null';",
            arguments: ["x": arg], in: nil, contentWorld: .defaultClient)
        guard let json = result as? String, json != "null",
            let obj = try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Int],
            let resource = obj["resource"], let offset = obj["offset"]
        else { return nil }
        return ChapterHostSurface.Position(resource: resource, offset: offset)
    }

    @discardableResult
    func navigateTo(resource: Int, offset: Int?, in webView: WKWebView) async throws -> Bool {
        if resource != currentResource, let pkg = currentPackageForNavigation() {
            let restore: ChapterHostSurface.Restore = offset.map {
                .position(ChapterHostSurface.Position(resource: resource, offset: $0))
            } ?? .start
            try loadWindow(around: resource, in: pkg, into: webView, restoring: restore)
            return true
        }
        let offArg: Any = offset.map { $0 as Any } ?? NSNull()
        let res = try await webView.callAsyncJavaScript(
            "return window.honeycrispHost ? window.honeycrispHost.restoreTo(resource, offset, null) : false;",
            arguments: ["resource": resource, "offset": offArg], in: nil, contentWorld: .defaultClient)
        return (res as? NSNumber)?.boolValue ?? false
    }

    @discardableResult
    func scrollToFragment(resource: Int, fragment: String, in webView: WKWebView) async throws -> Bool {
        if resource != currentResource, let pkg = currentPackageForNavigation() {
            try loadWindow(around: resource, in: pkg, into: webView, restoring: .start)
            return true
        }
        let res = try await webView.callAsyncJavaScript(
            "return window.honeycrispHost ? window.honeycrispHost.scrollToFragment(resource, fragment) : false;",
            arguments: ["resource": resource, "fragment": fragment], in: nil, contentWorld: .defaultClient)
        return (res as? NSNumber)?.boolValue ?? false
    }

    @discardableResult
    func scrollToChapterEnd(resource: Int, in webView: WKWebView) async throws -> Bool {
        if resource != currentResource, let pkg = currentPackageForNavigation() {
            try loadWindow(around: resource, in: pkg, into: webView, restoring: .fraction(resource: resource, fraction: 1.0))
            return true
        }
        let res = try await webView.callAsyncJavaScript(
            "return window.honeycrispHost ? window.honeycrispHost.scrollToChapterEnd(resource) : false;",
            arguments: ["resource": resource], in: nil, contentWorld: .defaultClient)
        return (res as? NSNumber)?.boolValue ?? false
    }

    func readPageLocation(resource: Int, isPaged: Bool, in webView: WKWebView) async -> ChapterHostSurface.PageLocationResult {
        let res = try? await webView.callAsyncJavaScript(
            "return window.honeycrispHost ? window.honeycrispHost.pageLocation(resource, isPaged) : null;",
            arguments: ["resource": resource, "isPaged": isPaged], in: nil, contentWorld: .defaultClient)
        return ChapterHostSurface.parsePageLocation(res as? String)
    }

    func setSearchTerm(_ term: String, in webView: WKWebView) async {
        _ = try? await webView.callAsyncJavaScript(
            "return window.honeycrispHost ? window.honeycrispHost.setSearchTerm(term) : 0;",
            arguments: ["term": term], in: nil, contentWorld: .defaultClient)
    }

    func activateSearchHit(resource: Int, offset: Int, isPaged: Bool, in webView: WKWebView) async {
        _ = try? await webView.callAsyncJavaScript(
            "return window.honeycrispHost ? window.honeycrispHost.activateHitAtOffset(resource, offset, isPaged) : false;",
            arguments: ["resource": resource, "offset": offset, "isPaged": isPaged], in: nil, contentWorld: .defaultClient)
    }

    func selectedText(in webView: WKWebView) async -> String {
        let res = try? await webView.callAsyncJavaScript(
            "return window.honeycrispHost ? window.honeycrispHost.selectedText() : '';",
            arguments: [:], in: nil, contentWorld: .defaultClient)
        return (res as? String) ?? ""
    }

    func speechStartOffset(resource: Int, mode: String, point: NSPoint?, in webView: WKWebView) async -> String? {
        let xArg: Any = point.map { Double($0.x) } ?? NSNull()
        let yArg: Any = point.map { Double($0.y) } ?? NSNull()
        let res = try? await webView.callAsyncJavaScript(
            "return window.honeycrispHost ? window.honeycrispHost.speechStartOffset(resource, mode, x, y) : null;",
            arguments: ["resource": resource, "mode": mode, "x": xArg, "y": yArg], in: nil, contentWorld: .defaultClient)
        return res as? String
    }

    func speechHighlight(progress: SpeechProgress, includeWord: Bool, follow: Bool, in webView: WKWebView) async {
        let wStart = includeWord ? (progress.wordChapterRange?.lowerBound ?? -1) : -1
        let wEnd = includeWord ? (progress.wordChapterRange?.upperBound ?? -1) : -1
        _ = try? await webView.callAsyncJavaScript(
            "return window.honeycrispHost ? window.honeycrispHost.speechHighlight(res, s0, s1, w0, w1, follow) : false;",
            arguments: [
                "res": progress.chapterIndex,
                "s0": progress.sentenceChapterRange.lowerBound,
                "s1": progress.sentenceChapterRange.upperBound,
                "w0": wStart,
                "w1": wEnd,
                "follow": follow,
            ],
            in: nil, contentWorld: .defaultClient)
    }

    func speechClear(in webView: WKWebView) async {
        _ = try? await webView.callAsyncJavaScript(
            "if (window.honeycrispHost) { window.honeycrispHost.clearSpeechHighlight(); }",
            arguments: [:], in: nil, contentWorld: .defaultClient)
    }

    func startAutoScroll(speed: Double, in webView: WKWebView) async {
        _ = try? await webView.callAsyncJavaScript(
            "if (window.honeycrispHost) { window.honeycrispHost.startAutoScroll(speed); }",
            arguments: ["speed": speed], in: nil, contentWorld: .defaultClient)
    }

    func stopAutoScroll(in webView: WKWebView) async {
        _ = try? await webView.callAsyncJavaScript(
            "if (window.honeycrispHost) { window.honeycrispHost.stopAutoScroll(); }",
            arguments: [:], in: nil, contentWorld: .defaultClient)
    }
}
