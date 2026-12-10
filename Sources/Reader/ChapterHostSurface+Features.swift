import Foundation
import WebKit

extension ChapterHostSurface {
    /// Navigates the scroll shell to `resource` (mounting it if evicted), optionally landing on `offset`.
    @discardableResult
    func navigateTo(resource: Int, offset: Int?, in webView: WKWebView) async throws -> Bool {
        let offsetArg: Any = offset.map { $0 as Any } ?? NSNull()
        let result = try await webView.callAsyncJavaScript(
            "return window.honeycrispHost ? window.honeycrispHost.restoreTo(resource, offset, null) : false;",
            arguments: ["resource": resource, "offset": offsetArg], in: nil, contentWorld: .defaultClient)
        return (result as? NSNumber)?.boolValue ?? false
    }

    /// Scrolls the shell to `fragment` inside `resource`, mounting the chapter if evicted.
    @discardableResult
    func scrollToFragment(resource: Int, fragment: String, in webView: WKWebView) async throws -> Bool {
        let result = try await webView.callAsyncJavaScript(
            "return window.honeycrispHost ? window.honeycrispHost.scrollToFragment(resource, fragment) : false;",
            arguments: ["resource": resource, "fragment": fragment], in: nil, contentWorld: .defaultClient)
        return (result as? NSNumber)?.boolValue ?? false
    }

    /// Scrolls the shell to the bottom of `resource`, mounting the chapter if evicted.
    @discardableResult
    func scrollToChapterEnd(resource: Int, in webView: WKWebView) async throws -> Bool {
        let result = try await webView.callAsyncJavaScript(
            "return window.honeycrispHost ? window.honeycrispHost.scrollToChapterEnd(resource) : false;",
            arguments: ["resource": resource], in: nil, contentWorld: .defaultClient)
        return (result as? NSNumber)?.boolValue ?? false
    }

    /// Parsed reading location for bookmark creation and page-range matching.
    struct PageLocationResult: Equatable {
        let offset: Int
        let visibleRange: ClosedRange<Int>?
        let snippet: String?
    }

    nonisolated static func parsePageLocation(_ json: String?) -> PageLocationResult {
        guard let text = json,
            let data = text.data(using: .utf8),
            let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return PageLocationResult(offset: 0, visibleRange: nil, snippet: nil) }
        let offset = max(0, (dict["offset"] as? NSNumber)?.intValue ?? 0)
        var visible: ClosedRange<Int>?
        if let bounds = dict["range"] as? [NSNumber], bounds.count == 2,
            bounds[0].intValue <= bounds[1].intValue
        {
            visible = bounds[0].intValue...bounds[1].intValue
        }
        let rawSnippet = dict["snippet"] as? String
        let snippet = rawSnippet.flatMap { $0.isEmpty ? nil : $0 }
        return PageLocationResult(offset: offset, visibleRange: visible, snippet: snippet)
    }

    /// Reads the current chapter offset, visible text range, and snippet from the host script.
    func readPageLocation(resource: Int, isPaged: Bool, in webView: WKWebView) async -> PageLocationResult {
        let result = try? await webView.callAsyncJavaScript(
            "return window.honeycrispHost ? window.honeycrispHost.pageLocation(resource, isPaged) : null;",
            arguments: ["resource": resource, "isPaged": isPaged], in: nil, contentWorld: .defaultClient)
        return Self.parsePageLocation(result as? String)
    }

    /// Highlights or clears search matches across mounted chapter documents via `callAsyncJavaScript` (C6).
    func setSearchTerm(_ term: String, in webView: WKWebView) async {
        _ = try? await webView.callAsyncJavaScript(
            "return window.honeycrispHost ? window.honeycrispHost.setSearchTerm(term) : 0;",
            arguments: ["term": term], in: nil, contentWorld: .defaultClient)
    }

    /// Marks the search hit nearest `offset` in `resource` as active and scrolls/turns to it.
    func activateSearchHit(resource: Int, offset: Int, isPaged: Bool, in webView: WKWebView) async {
        _ = try? await webView.callAsyncJavaScript(
            "return window.honeycrispHost ? window.honeycrispHost.activateHitAtOffset(resource, offset, isPaged) : false;",
            arguments: ["resource": resource, "offset": offset, "isPaged": isPaged], in: nil,
            contentWorld: .defaultClient)
    }

    /// Returns the currently selected text across the shell or any mounted chapter iframe.
    func selectedText(in webView: WKWebView) async -> String {
        let result = try? await webView.callAsyncJavaScript(
            "return window.honeycrispHost ? window.honeycrispHost.selectedText() : '';",
            arguments: [:], in: nil, contentWorld: .defaultClient)
        return (result as? String) ?? ""
    }

    /// Resolves the speech starting position from a click point, selection, or viewport.
    func speechStartOffset(
        resource: Int, mode: String, point: NSPoint?, in webView: WKWebView
    ) async -> String? {
        let xArg: Any = point.map { Double($0.x) } ?? NSNull()
        let yArg: Any = point.map { Double($0.y) } ?? NSNull()
        let result = try? await webView.callAsyncJavaScript(
            "return window.honeycrispHost ? window.honeycrispHost.speechStartOffset(resource, mode, x, y) : null;",
            arguments: ["resource": resource, "mode": mode, "x": xArg, "y": yArg],
            in: nil, contentWorld: .defaultClient)
        return result as? String
    }

    /// Highlights the active speech sentence (and optional word) and follows along when enabled.
    func speechHighlight(
        progress: SpeechProgress, includeWord: Bool, follow: Bool, in webView: WKWebView
    ) async {
        let sStart = progress.sentenceChapterRange.lowerBound
        let sEnd = progress.sentenceChapterRange.upperBound
        let wStart = includeWord ? (progress.wordChapterRange?.lowerBound ?? -1) : -1
        let wEnd = includeWord ? (progress.wordChapterRange?.upperBound ?? -1) : -1
        _ = try? await webView.callAsyncJavaScript(
            "return window.honeycrispHost ? window.honeycrispHost.speechHighlight(res, sStart, sEnd, wStart, wEnd, follow) : false;",
            arguments: [
                "res": progress.chapterIndex, "sStart": sStart, "sEnd": sEnd,
                "wStart": wStart, "wEnd": wEnd, "follow": follow,
            ],
            in: nil, contentWorld: .defaultClient)
    }

    /// Clears speech overlays across all mounted chapter documents.
    func speechClear(in webView: WKWebView) async {
        _ = try? await webView.callAsyncJavaScript(
            "if (window.honeycrispHost) { window.honeycrispHost.speechClear(); }",
            arguments: [:], in: nil, contentWorld: .defaultClient)
    }

    /// Starts relative auto-scroll in the scroll shell at `speed` pixels per second.
    func startAutoScroll(speed: Double, in webView: WKWebView) async {
        _ = try? await webView.callAsyncJavaScript(
            "if (window.honeycrispHost) { window.honeycrispHost.startAutoScroll(speed); }",
            arguments: ["speed": speed], in: nil, contentWorld: .defaultClient)
    }

    /// Stops auto-scroll in the scroll shell.
    func stopAutoScroll(in webView: WKWebView) async {
        _ = try? await webView.callAsyncJavaScript(
            "if (window.honeycrispHost) { window.honeycrispHost.stopAutoScroll(); }",
            arguments: [:], in: nil, contentWorld: .defaultClient)
    }

    /// Resolves an app-scheme link (`honeycrisp-epub://book/...#frag`) to a spine index and optional fragment.
    nonisolated static func resolveChapterLink(
        _ url: URL, in package: EPUBPackage
    ) -> (resource: Int, fragment: String?)? {
        guard url.scheme == EPUBResourceSchemeHandler.scheme,
            let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        else { return nil }
        let targetPath = components.percentEncodedPath
        let fragment = components.fragment.flatMap { $0.isEmpty ? nil : $0 }
        for (index, spineURL) in package.spineURLs.enumerated()
        where chapterPath(for: spineURL, root: package.rootFolder) == targetPath {
            return (index, fragment)
        }
        return nil
    }

    /// The chapter at `index` plus `radius` neighbours on each side, clamped to the book. `index` itself is
    /// clamped first, so a stale index still yields a window. Empty for an empty book.
    nonisolated static func windowIndices(around index: Int, count: Int, radius: Int = 1) -> [Int] {
        guard count > 0 else { return [] }
        let center = min(max(index, 0), count - 1)
        return Array(max(0, center - radius)...min(count - 1, center + radius))
    }

    /// The percent-encoded absolute path of `chapterURL`, for use as an iframe `src` in the shell.
    nonisolated static func chapterPath(for resource: URL, root: URL) -> String? {
        guard let url = chapterURL(for: resource, root: root) else { return nil }
        return URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedPath
    }

    /// `honeycrisp-epub://book/<percent-encoded path relative to root>`, or nil when `resource` is the
    /// root itself or lies outside it.
    nonisolated static func chapterURL(for resource: URL, root: URL) -> URL? {
        let rootPath = normalizedPath(root)
        let resourcePath = normalizedPath(resource)
        let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        guard resourcePath.hasPrefix(prefix), resourcePath.count > prefix.count else { return nil }
        var components = URLComponents()
        components.scheme = EPUBResourceSchemeHandler.scheme
        components.host = "book"
        components.path = "/" + resourcePath.dropFirst(prefix.count)
        return components.url
    }

    /// Both sides of the containment check go through the same resolution, and a leading `/private` is
    /// dropped because Foundation resolves `/var` and `/private/var` inconsistently for paths that do
    /// not exist yet.
    private nonisolated static func normalizedPath(_ url: URL) -> String {
        let path = url.resolvingSymlinksInPath().standardizedFileURL.path
        return path.hasPrefix("/private/") ? String(path.dropFirst("/private".count)) : path
    }

    /// Flag-mode navigation policy (C6): only the app scheme and `about:blank` may load; everything else
    /// (file, data, javascript, remote) is cancelled. http and https link clicks are handled earlier by
    /// the reader, which opens them in the browser.
    nonisolated static func allowsNavigation(to url: URL?) -> Bool {
        guard let url else { return false }
        return url.scheme == EPUBResourceSchemeHandler.scheme || url.absoluteString == "about:blank"
    }
}
