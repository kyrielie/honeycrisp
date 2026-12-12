import Foundation
import WebKit

/// Option C flowing surface: windowed single-DOM `<section>` host with zero iframes.
/// Serves one lightweight HTML5 shell (`__app/windowed-flow.html`) and renders individual
/// chapter sections lazily on demand via `/__app/section/{N}.html` backed by `PreparedChapterCache`.
@MainActor
final class WindowedFlowSurface: HostedFlowSurface {
    static let shellResourcePath = "__app/windowed-flow.html"
    static let sectionPrefix = "__app/section/"

    static let defaultCSP = "default-src 'self' honeycrisp-epub:; script-src 'none'; "
        + "connect-src 'self' honeycrisp-epub:; "
        + "style-src 'self' 'unsafe-inline' honeycrisp-epub:; "
        + "img-src 'self' honeycrisp-epub: data:; "
        + "font-src 'self' honeycrisp-epub:;"

    let schemeHandler: EPUBResourceSchemeHandler
    private(set) var presentation: ChapterHostSurface.Presentation = .scroll
    var pendingRestore: ChapterHostSurface.Restore?
    private(set) var lastReportedFraction: Double = 0

    var onPositionChange: ((ChapterHostSurface.Position, Int, Int) -> Void)?
    var onPageAction: ((Bool) -> Void)?
    var onPagerPosition: ((Int?, Int?) -> Void)?

    private var attachedPackage: EPUBPackage?
    private var spineLookup: [URL: Int] = [:]
    private var servedOptions = ChapterTransformOptions(harvestStyles: true)
    private var servedHideImages = false
    private var servedCosmetics: ReaderCosmeticSettings = .default
    private var sectionCache = PreparedChapterCache(capacity: 16)

    var engineKind: FlowEngineKind { .windowedDOM }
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
        Self.installScripts(into: configuration.userContentController, pager: nil)
        let controller = configuration.userContentController
        controller.add(WindowedFlowMessageHandler(surface: self, kind: .position), contentWorld: .defaultClient, name: ChapterHostSurface.positionHandlerName)
        controller.add(WindowedFlowMessageHandler(surface: self, kind: .pageAction), contentWorld: .defaultClient, name: "pageAction")
        controller.add(WindowedFlowMessageHandler(surface: self, kind: .positionUpdate), contentWorld: .defaultClient, name: "positionUpdate")
    }

    private static func installScripts(into controller: WKUserContentController, pager: String?) {
        controller.removeAllUserScripts()
        if let pager {
            controller.addUserScript(
                WKUserScript(source: ChapterHostScript.source, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient))
            controller.addUserScript(
                WKUserScript(source: pager, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient))
        } else {
            controller.addUserScript(
                WKUserScript(source: WindowedFlowScript.source, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient))
        }
    }

    func attach(
        package: EPUBPackage,
        cosmetics: ReaderCosmeticSettings,
        options: ChapterTransformOptions,
        hideImages: Bool
    ) {
        attachedPackage = package
        spineLookup = FlowDocumentBuilder.buildSpineLookup(spineURLs: package.spineURLs)
        servedOptions = options
        servedHideImages = hideImages
        servedCosmetics = cosmetics
        sectionCache = PreparedChapterCache(capacity: 16)
        schemeHandler.rootFolder = package.rootFolder
        schemeHandler.appResources[ServedChapter.readerStylesheetPath] = Data(ChapterHostCSS.stylesheet.utf8)
        installSectionProvider(package: package, options: options)
        updatePagedTransform(package: package, cosmetics: cosmetics, options: options, hideImages: hideImages)
    }

    private func installSectionProvider(package: EPUBPackage, options: ChapterTransformOptions) {
        let lookup = spineLookup
        let cache = sectionCache
        var sectionOpts = options
        sectionOpts.harvestStyles = true
        schemeHandler.appResourceProvider = { key in
            guard key.hasPrefix(Self.sectionPrefix), key.hasSuffix(".html") else { return nil }
            let numStr = String(key.dropFirst(Self.sectionPrefix.count).dropLast(".html".count))
            guard let resource = Int(numStr), package.spineURLs.indices.contains(resource) else { return nil }
            let cacheKey = package.spineURLs[resource].resolvingSymlinksInPath().standardizedFileURL
            if let cached = cache.get(cacheKey) { return cached }
            guard let fragment = try? FlowDocumentBuilder.renderSectionFragment(
                resource: resource, package: package, spineLookup: lookup, options: sectionOpts)
            else { return Data() }
            let wrapped = fragment.direction.map { "<div data-hc-dir=\"\($0)\">\(fragment.innerHTML)</div>" } ?? fragment.innerHTML
            let data = Data(wrapped.utf8)
            cache.set(data, for: cacheKey)
            return data
        }
    }

    private func updatePagedTransform(
        package: EPUBPackage,
        cosmetics: ReaderCosmeticSettings,
        options: ChapterTransformOptions,
        hideImages: Bool
    ) {
        let firstURL = package.spineURLs.first?.resolvingSymlinksInPath().standardizedFileURL
        var mediaTypes: [URL: String] = [:]
        for (idx, url) in package.spineURLs.enumerated() where package.spine.indices.contains(idx) {
            if let mt = package.manifest[package.spine[idx].manifestID]?.mediaType {
                mediaTypes[url.resolvingSymlinksInPath().standardizedFileURL] = mt
            }
        }
        let css = userCSS(for: cosmetics)
        let pagedCache = PreparedChapterCache(capacity: 8)
        schemeHandler.transform = { raw, fileURL in
            let normalized = fileURL.resolvingSymlinksInPath().standardizedFileURL
            if let cached = pagedCache.get(normalized) { return cached }
            let prepared = ServedChapter.prepare(
                raw, fileURL: fileURL, isFirstSpineItem: firstURL == normalized,
                mediaType: mediaTypes[normalized], language: package.language,
                options: options, userCSS: css)
            pagedCache.set(prepared, for: normalized)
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
        let (target, shellRestore) = resolveRestore(restoring, index: index, count: package.spineURLs.count)
        presentation = .scroll
        Self.installScripts(into: webView.configuration.userContentController, pager: nil)
        let initial = Set(ChapterHostSurface.windowIndices(around: target, count: package.spineURLs.count))
        let viewportHeight = Double(max(400, webView.bounds.height))
        var sectionOpts = servedOptions
        sectionOpts.harvestStyles = true

        var slots: [WindowedFlowShell.Slot] = []
        for (resource, url) in package.spineURLs.enumerated() {
            let bytes = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            var initialHTML: String?
            var dir: String?
            if initial.contains(resource),
                let frag = try? FlowDocumentBuilder.renderSectionFragment(
                    resource: resource, package: package, spineLookup: spineLookup, options: sectionOpts)
            {
                initialHTML = frag.innerHTML
                dir = frag.direction
            }
            slots.append(WindowedFlowShell.Slot(
                resource: resource,
                byteCount: bytes,
                estimatedHeight: ChapterHostSurface.estimatedHeight(byteCount: bytes, viewportHeight: viewportHeight),
                initialInnerHTML: initialHTML,
                direction: dir
            ))
        }

        let html = WindowedFlowShell.html(
            slots: slots,
            language: package.language,
            cosmetics: servedCosmetics,
            hideImages: servedHideImages,
            styleAO3Preface: servedOptions.styleAO3Preface,
            removeParagraphIndents: servedOptions.removeParagraphIndents,
            restore: shellRestore
        )
        schemeHandler.appResources[Self.shellResourcePath] = Data(html.utf8)
        guard let url = URL(string: "\(EPUBResourceSchemeHandler.scheme)://book/\(Self.shellResourcePath)") else {
            throw ChapterHostSurface.SpikeError.chapterUnavailable(index)
        }
        webView.load(URLRequest(url: url))
        if shellRestore != nil {
            Task { @MainActor [weak webView] in
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                _ = try? await webView?.callAsyncJavaScript(
                    "if (window.honeycrispHost) { window.honeycrispHost.reveal(); }",
                    arguments: [:], in: nil, contentWorld: .defaultClient)
            }
        }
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
        updatePagedTransform(package: package, cosmetics: servedCosmetics, options: servedOptions, hideImages: servedHideImages)
        Self.installScripts(
            into: webView.configuration.userContentController,
            pager: ChapterHostCSS.pagerBootstrap(cols: geometry.colsPerScreen, restore: restore))
        webView.load(URLRequest(url: url))
    }

    func applyCosmetics(_ cosmetics: ReaderCosmeticSettings, to webView: WKWebView, mode: ReadingMode) async throws {
        servedCosmetics = cosmetics
        if let pkg = attachedPackage {
            updatePagedTransform(package: pkg, cosmetics: cosmetics, options: servedOptions, hideImages: servedHideImages)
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


    fileprivate func receivePosition(_ body: Any) {
        guard let json = body as? String,
            let obj = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any],
            let resource = (obj["resource"] as? NSNumber)?.intValue,
            let offset = (obj["offset"] as? NSNumber)?.intValue,
            let page = (obj["chapterPage"] as? NSNumber)?.intValue,
            let pages = (obj["chapterPages"] as? NSNumber)?.intValue,
            resource >= 0, offset >= 0, pages >= 1, (1...pages).contains(page)
        else { return }
        if let frac = (obj["fraction"] as? NSNumber)?.doubleValue {
            lastReportedFraction = min(max(0.0, frac), 1.0)
        }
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

    private func resolveRestore(
        _ restoring: ChapterHostSurface.Restore?, index: Int, count: Int
    ) -> (Int, WindowedFlowShell.Restore?) {
        let clamp = { (r: Int) in min(max(r, 0), max(0, count - 1)) }
        switch restoring {
        case nil:
            return (clamp(index), nil)
        case .start?:
            let r = clamp(index)
            return (r, .init(resource: r, offset: nil, fraction: nil))
        case .position(let pos)?:
            let r = clamp(pos.resource)
            return (r, .init(resource: r, offset: pos.offset, fraction: nil))
        case .fraction(let res, let frac)?:
            let r = clamp(res)
            return (r, .init(resource: r, offset: nil, fraction: frac))
        }
    }
}

private final class WindowedFlowMessageHandler: NSObject, WKScriptMessageHandler {
    enum Kind { case position, pageAction, positionUpdate }
    private weak var surface: WindowedFlowSurface?
    private let kind: Kind

    init(surface: WindowedFlowSurface, kind: Kind) {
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
