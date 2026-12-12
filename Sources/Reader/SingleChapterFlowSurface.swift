import Foundation
import WebKit

/// Option A flowing surface: Calibre-inspired single-chapter top-level flow document.
/// Shares `ServedChapter.prepare`, `ChapterHostCSS`, and `PreparedChapterCache` identically
/// across scroll and paginated modes, pre-warms neighbor chapters (`index +/- 1`), and
/// reports top/bottom scroll edge state for passive overscroll chapter handoff.
@MainActor
final class SingleChapterFlowSurface: HostedFlowSurface {
    static let defaultCSP = ChapterHostSurface.defaultCSP

    let schemeHandler: EPUBResourceSchemeHandler
    private(set) var presentation: ChapterHostSurface.Presentation = .scroll
    var pendingRestore: ChapterHostSurface.Restore?
    private(set) var lastReportedFraction: Double = 0
    private(set) var currentResource: Int = 0
    private(set) var edgeState = FlowOverscrollDetector.ScrollEdgeState(atTop: true, atBottom: false)
    var scrollEdgeState: (atTop: Bool, atBottom: Bool) { (edgeState.atTop, edgeState.atBottom) }

    var onPositionChange: ((ChapterHostSurface.Position, Int, Int) -> Void)?
    var onPageAction: ((Bool) -> Void)?
    var onPagerPosition: ((Int?, Int?) -> Void)?

    private var attachedPackage: EPUBPackage?
    private var servedOptions = ChapterTransformOptions(harvestStyles: true)
    private var servedHideImages = false
    private var servedCosmetics: ReaderCosmeticSettings = .default
    private var chapterCache = PreparedChapterCache(capacity: 12)
    private var mediaTypesByURL: [URL: String] = [:]

    var engineKind: FlowEngineKind { .singleChapter }
    var supportsOverscrollChapterHandoff: Bool { true }
    var pagerContentWorld: WKContentWorld? { .defaultClient }
    var supportsBookmarks: Bool { true }
    var persistsProgress: Bool { true }
    var persistsPosition: Bool { true }
    var requiresEngineReadyForSpineNavigation: Bool { true }
    var managesScrollWindow: Bool { true }
    var managesPagedChapter: Bool { true }
    var handlesReadingModeToggle: Bool { true }
    var handlesStructuralReload: Bool { true }
    var handlesPaginatedResize: Bool { true }

    init() {
        schemeHandler = EPUBResourceSchemeHandler(rootFolder: FileManager.default.temporaryDirectory)
        schemeHandler.responseHeaders["Content-Security-Policy"] = Self.defaultCSP
    }

    func install(into configuration: WKWebViewConfiguration) {
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        configuration.setURLSchemeHandler(schemeHandler, forURLScheme: EPUBResourceSchemeHandler.scheme)
        let controller = configuration.userContentController
        controller.add(SingleChapterMessageHandler(surface: self, kind: .position), contentWorld: .defaultClient, name: ChapterHostSurface.positionHandlerName)
        controller.add(SingleChapterMessageHandler(surface: self, kind: .pageAction), contentWorld: .defaultClient, name: "pageAction")
        controller.add(SingleChapterMessageHandler(surface: self, kind: .positionUpdate), contentWorld: .defaultClient, name: "positionUpdate")
    }

    func attach(
        package: EPUBPackage,
        cosmetics: ReaderCosmeticSettings,
        options: ChapterTransformOptions,
        hideImages: Bool
    ) {
        attachedPackage = package
        servedOptions = options
        servedHideImages = hideImages
        servedCosmetics = cosmetics
        chapterCache = PreparedChapterCache(capacity: 12)
        mediaTypesByURL = Self.buildMediaTypeMap(for: package)
        schemeHandler.rootFolder = package.rootFolder
        schemeHandler.appResources[ServedChapter.readerStylesheetPath] = Data(ChapterHostCSS.stylesheet.utf8)
        installChapterTransform(package: package, cosmetics: cosmetics, options: options)
    }

    private static func buildMediaTypeMap(for package: EPUBPackage) -> [URL: String] {
        var map: [URL: String] = [:]
        for (idx, url) in package.spineURLs.enumerated() where package.spine.indices.contains(idx) {
            if let mt = package.manifest[package.spine[idx].manifestID]?.mediaType {
                map[url.resolvingSymlinksInPath().standardizedFileURL] = mt
            }
        }
        return map
    }

    private func installChapterTransform(
        package: EPUBPackage,
        cosmetics: ReaderCosmeticSettings,
        options: ChapterTransformOptions
    ) {
        let firstURL = package.spineURLs.first?.resolvingSymlinksInPath().standardizedFileURL
        let mediaTypes = mediaTypesByURL
        let css = userCSS(for: cosmetics)
        let cache = chapterCache
        schemeHandler.transform = { raw, fileURL in
            let normalized = fileURL.resolvingSymlinksInPath().standardizedFileURL
            if let cached = cache.get(normalized) { return cached }
            let prepared = ServedChapter.prepare(
                raw,
                fileURL: fileURL,
                isFirstSpineItem: firstURL == normalized,
                mediaType: mediaTypes[normalized],
                language: package.language,
                options: options,
                userCSS: css
            )
            cache.set(prepared, for: normalized)
            return prepared
        }
    }

    private func userCSS(for cosmetics: ReaderCosmeticSettings) -> String {
        var css = ChapterHostCSS.userBlock(
            cosmetics,
            hideImages: servedHideImages,
            styleAO3Preface: servedOptions.styleAO3Preface,
            removeParagraphIndents: servedOptions.removeParagraphIndents
        )
        if case .paged(let geometry) = presentation {
            css += "\n" + ChapterHostCSS.pagedBlock(columnCSS: geometry.columnCSS)
        }
        return css
    }

    func loadWindow(
        around index: Int,
        in package: EPUBPackage,
        into webView: WKWebView,
        restoring: ChapterHostSurface.Restore?
    ) throws {
        let count = package.spineURLs.count
        guard count > 0 else { throw ChapterHostSurface.SpikeError.chapterUnavailable(index) }
        let target = resolvedTarget(index: index, restoring: restoring, count: count)
        guard package.spineURLs.indices.contains(target.resource),
            let url = ChapterHostSurface.chapterURL(for: package.spineURLs[target.resource], root: package.rootFolder)
        else { throw ChapterHostSurface.SpikeError.chapterUnavailable(target.resource) }

        presentation = .scroll
        currentResource = target.resource
        edgeState = FlowOverscrollDetector.ScrollEdgeState(
            atTop: !target.restoreEnd && (target.offset ?? 0) == 0 && (target.fraction ?? 0) == 0,
            atBottom: target.restoreEnd
        )
        installChapterTransform(package: package, cosmetics: servedCosmetics, options: servedOptions)

        let controller = webView.configuration.userContentController
        controller.removeAllUserScripts()
        let bootstrap = SingleChapterFlowScript.bootstrap(
            resource: target.resource,
            spineCount: count,
            restoreOffset: target.offset,
            restoreFraction: target.fraction,
            restoreEnd: target.restoreEnd
        )
        controller.addUserScript(
            WKUserScript(source: bootstrap, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient))
        controller.addUserScript(
            WKUserScript(source: SingleChapterFlowScript.source, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient))

        webView.load(URLRequest(url: url))
        prewarmNeighbors(around: target.resource, in: package)
    }

    func loadPaged(
        resource index: Int,
        in package: EPUBPackage,
        into webView: WKWebView,
        geometry: ChapterHostPagedGeometry,
        restore: RestorePosition
    ) throws {
        guard package.spineURLs.indices.contains(index),
            let url = ChapterHostSurface.chapterURL(for: package.spineURLs[index], root: package.rootFolder)
        else { throw ChapterHostSurface.SpikeError.chapterUnavailable(index) }
        presentation = .paged(geometry)
        currentResource = index
        chapterCache = PreparedChapterCache(capacity: 12)
        installChapterTransform(package: package, cosmetics: servedCosmetics, options: servedOptions)

        let controller = webView.configuration.userContentController
        controller.removeAllUserScripts()
        controller.addUserScript(
            WKUserScript(source: ChapterHostScript.source, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient))
        controller.addUserScript(
            WKUserScript(
                source: ChapterHostCSS.pagerBootstrap(cols: geometry.colsPerScreen, restore: restore),
                injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient))
        webView.load(URLRequest(url: url))
    }

    func prewarmNeighbors(around index: Int, in package: EPUBPackage) {
        let neighbors = [index - 1, index + 1].filter { package.spineURLs.indices.contains($0) }
        guard !neighbors.isEmpty else { return }
        let urls = neighbors.map { package.spineURLs[$0] }
        let firstURL = package.spineURLs.first?.resolvingSymlinksInPath().standardizedFileURL
        let mediaTypes = mediaTypesByURL
        let language = package.language
        let options = servedOptions
        let css = userCSS(for: servedCosmetics)
        let cache = chapterCache

        DispatchQueue.global(qos: .utility).async {
            for fileURL in urls {
                let normalized = fileURL.resolvingSymlinksInPath().standardizedFileURL
                if cache.get(normalized) != nil { continue }
                guard let raw = try? Data(contentsOf: fileURL) else { continue }
                let prepared = ServedChapter.prepare(
                    raw,
                    fileURL: fileURL,
                    isFirstSpineItem: firstURL == normalized,
                    mediaType: mediaTypes[normalized],
                    language: language,
                    options: options,
                    userCSS: css
                )
                cache.set(prepared, for: normalized)
            }
        }
    }

    func applyCosmetics(_ cosmetics: ReaderCosmeticSettings, to webView: WKWebView, mode: ReadingMode) async throws {
        servedCosmetics = cosmetics
        chapterCache = PreparedChapterCache(capacity: 12)
        if let pkg = attachedPackage {
            installChapterTransform(package: pkg, cosmetics: cosmetics, options: servedOptions)
        }
        if case .paged(let geometry) = presentation {
            let snapshot = try await webView.callAsyncJavaScript(
                """
                var style = document.getElementById('honeycrisp-user');
                if (!style || !window.qlSetup) { return null; }
                var offset = window.qlOffsetAtCurrentColumn();
                var before = window.qlProgressFraction();
                style.textContent = css;
                return JSON.stringify({ offset: offset, before: before });
                """,
                arguments: ["css": userCSS(for: cosmetics)], in: nil, contentWorld: .defaultClient)
            guard let snapshotStr = snapshot as? String,
                let obj = try? JSONSerialization.jsonObject(with: Data(snapshotStr.utf8)) as? [String: Any]
            else { return }
            let offset = (obj["offset"] as? NSNumber)?.intValue ?? 0
            let before = (obj["before"] as? NSNumber)?.doubleValue ?? 0
            _ = try await webView.callAsyncJavaScript(
                "window.qlSetup(cols); if (offset > 0) { window.qlNavigateToOffset(offset); } else { window.qlScrollToFraction(before); }",
                arguments: ["cols": geometry.colsPerScreen.rawValue, "offset": offset, "before": before],
                in: nil, contentWorld: .defaultClient)
            return
        }
        _ = try await webView.callAsyncJavaScript(
            "return window.honeycrispHost ? window.honeycrispHost.applyUserCSS(css) : 0;",
            arguments: ["css": userCSS(for: cosmetics)], in: nil, contentWorld: .defaultClient)
    }

    func allowsNavigation(action: WKNavigationAction, currentURL: URL?) -> Bool {
        if case .paged = presentation, action.navigationType == .linkActivated,
            let target = action.request.url, ChapterHostPaging.changesDocument(from: currentURL, to: target)
        {
            return false
        }
        return ChapterHostSurface.allowsNavigation(to: action.request.url)
    }

    func didFinishNavigation(in webView: WKWebView, paginationEngine: PaginationEngine?, colsPerScreen: ColsPerScreen) -> Bool {
        false
    }

    func targetForPaginatedRestore(fallbackIndex: Int, count: Int) -> (index: Int, restore: RestorePosition)? {
        let target = ChapterHostPaging.pagedTarget(for: pendingRestore, fallbackIndex: fallbackIndex, count: count)
        pendingRestore = nil
        return (target.index, target.restore)
    }

    func currentPackageForNavigation() -> EPUBPackage? { attachedPackage }

    func cachedChapterData(for url: URL) -> Data? {
        chapterCache.get(url.resolvingSymlinksInPath().standardizedFileURL)
    }

    func receivePosition(_ body: Any) {
        guard let json = body as? String,
            let obj = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any],
            let resource = (obj["resource"] as? NSNumber)?.intValue,
            let offset = (obj["offset"] as? NSNumber)?.intValue,
            let page = (obj["chapterPage"] as? NSNumber)?.intValue,
            let pages = (obj["chapterPages"] as? NSNumber)?.intValue,
            resource >= 0, offset >= 0, pages >= 1, (1...pages).contains(page)
        else { return }
        currentResource = resource
        if let frac = (obj["fraction"] as? NSNumber)?.doubleValue {
            lastReportedFraction = min(max(0.0, frac), 1.0)
        }
        let atTop = (obj["atTop"] as? NSNumber)?.boolValue ?? edgeState.atTop
        let atBottom = (obj["atBottom"] as? NSNumber)?.boolValue ?? edgeState.atBottom
        edgeState = FlowOverscrollDetector.ScrollEdgeState(atTop: atTop, atBottom: atBottom)
        onPositionChange?(ChapterHostSurface.Position(resource: resource, offset: offset), page, pages)
    }

    fileprivate func receivePageAction(_ body: Any) {
        guard let json = body as? String,
            let obj = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: String],
            let action = obj["action"]
        else { return }
        if action == "nextSpineItem" { onPageAction?(true) } else if action == "prevSpineItem" { onPageAction?(false) }
    }

    fileprivate func receivePagerPosition(_ body: Any) {
        guard let json = body as? String,
            let obj = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any]
        else { onPagerPosition?(nil, nil); return }
        onPagerPosition?((obj["column"] as? NSNumber)?.intValue, (obj["totalColumns"] as? NSNumber)?.intValue)
    }

    private func resolvedTarget(
        index: Int,
        restoring: ChapterHostSurface.Restore?,
        count: Int
    ) -> (resource: Int, offset: Int?, fraction: Double?, restoreEnd: Bool) {
        let clamp = { (r: Int) in min(max(r, 0), max(0, count - 1)) }
        switch restoring {
        case nil, .start?:
            return (clamp(index), nil, nil, false)
        case .position(let pos)?:
            return (clamp(pos.resource), pos.offset, nil, false)
        case .fraction(let res, let frac)?:
            let r = clamp(res)
            return (r, nil, frac, frac >= 0.999)
        }
    }
}

private final class SingleChapterMessageHandler: NSObject, WKScriptMessageHandler {
    enum Kind { case position, pageAction, positionUpdate }
    private weak var surface: SingleChapterFlowSurface?
    private let kind: Kind

    init(surface: SingleChapterFlowSurface, kind: Kind) {
        self.surface = surface
        self.kind = kind
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        switch kind {
        case .position: surface?.receivePosition(message.body)
        case .pageAction: surface?.receivePageAction(message.body)
        case .positionUpdate: surface?.receivePagerPosition(message.body)
        }
    }
}
