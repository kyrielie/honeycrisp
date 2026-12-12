import AppKit
import Foundation
import WebKit

/// Single `FlowingSurface` implementation owning `WKWebView` configuration, `EPUBResourceSchemeHandler`,
/// cosmetics, restore state, `HostCommands`, `HostEvents`, and strategy dispatch:
/// - `MergedDocumentStrategy(.windowed | .all)` for Dynamic and Full Book scroll modes.
/// - `ChapterDocumentStrategy(.scroll | .columns)` for One Chapter scroll and Paged mode.
@MainActor
final class FlowSurfaceController: FlowingSurface {
    let schemeHandler: EPUBResourceSchemeHandler
    var engineKind: FlowEngineKind
    private(set) var presentation: FlowPresentation = .scroll
    var pendingRestore: FlowRestore?
    var lastReportedFraction: Double = 0
    var currentResource: Int = 0
    var edgeState = FlowOverscrollDetector.ScrollEdgeState(atTop: true, atBottom: false)
    var scrollEdgeState: (atTop: Bool, atBottom: Bool) { (edgeState.atTop, edgeState.atBottom) }

    var supportsOverscrollChapterHandoff: Bool {
        if case .scroll = presentation { return engineKind == .singleChapter }
        return false
    }

    var onPositionChange: ((FlowPosition, Int, Int) -> Void)?
    var onPageAction: ((Bool) -> Void)?
    var onPagerPosition: ((Int?, Int?) -> Void)?
    var onLargeBookNotice: ((String) -> Void)?

    var attachedPackage: EPUBPackage?
    var spineLookup: [URL: Int] = [:]
    var mediaTypesByURL: [URL: String] = [:]
    var servedOptions = ChapterTransformOptions(harvestStyles: true)
    var servedHideImages = false
    var servedCosmetics: ReaderCosmeticSettings = .default
    var sectionCache = PreparedChapterCache(capacity: 16)
    var chapterCache = PreparedChapterCache(capacity: 12)
    var activeSearchTerm: String = ""
    var renderGeneration: Int = 0
    var readyContinuations: [Int: [CheckedContinuation<Bool, Never>]] = [:]
    var prewarmedPlusTwoFor: Int?

    var usesChapterStrategy: Bool {
        if case .paged = presentation { return true }
        return engineKind == .singleChapter
    }

    init(engineKind: FlowEngineKind = .windowedDOM) {
        self.engineKind = engineKind
        self.schemeHandler = EPUBResourceSchemeHandler(rootFolder: FileManager.default.temporaryDirectory)
        self.schemeHandler.responseHeaders["Content-Security-Policy"] = FlowUtilities.defaultCSP
    }

    func install(into configuration: WKWebViewConfiguration) {
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        configuration.setURLSchemeHandler(schemeHandler, forURLScheme: EPUBResourceSchemeHandler.scheme)
        let controller = configuration.userContentController
        let forward: @MainActor (HostEvent) -> Void = { [weak self] event in
            self?.handleHostEvent(event)
        }
        controller.add(
            FlowScriptMessageHandler(channel: .hostEvent, onEvent: forward),
            contentWorld: .defaultClient,
            name: HostEvents.eventHandlerName
        )
        controller.add(
            FlowScriptMessageHandler(channel: .pageAction, onEvent: forward),
            contentWorld: .defaultClient,
            name: HostEvents.pageActionHandlerName
        )
        controller.add(
            FlowScriptMessageHandler(channel: .positionUpdate, onEvent: forward),
            contentWorld: .defaultClient,
            name: HostEvents.positionUpdateHandlerName
        )
    }

    func attach(
        package: EPUBPackage,
        cosmetics: ReaderCosmeticSettings,
        options: ChapterTransformOptions = .init(),
        hideImages: Bool = false
    ) {
        attachedPackage = package
        spineLookup = FlowDocumentBuilder.buildSpineLookup(spineURLs: package.spineURLs)
        mediaTypesByURL = FlowUtilities.buildMediaTypeMap(for: package)
        servedOptions = options
        servedHideImages = hideImages
        servedCosmetics = cosmetics
        sectionCache = PreparedChapterCache(capacity: 16)
        chapterCache = PreparedChapterCache(capacity: 12)
        prewarmedPlusTwoFor = nil
        schemeHandler.rootFolder = package.rootFolder
        schemeHandler.appResources[ServedChapter.readerStylesheetPath] = Data(ReaderCSS.stylesheet.utf8)
        MergedDocumentStrategy.installSectionProvider(
            on: schemeHandler, package: package, spineLookup: spineLookup, options: options, cache: sectionCache)
        installChapterTransform(package: package, cosmetics: cosmetics)
    }

    func loadWindow(
        around index: Int,
        in package: EPUBPackage,
        into webView: WKWebView,
        restoring: FlowRestore?
    ) throws {
        guard !package.spineURLs.isEmpty else { throw FlowSurfaceError.chapterUnavailable(index) }
        presentation = .scroll
        applyUnderPageBackground(to: webView, cosmetics: servedCosmetics)
        renderGeneration += 1
        let gen = renderGeneration

        if engineKind == .singleChapter {
            try loadSingleChapterScroll(around: index, in: package, into: webView, restoring: restoring)
            return
        }

        let (target, shellRestore) = resolveMergedRestore(restoring, index: index, count: package.spineURLs.count)
        currentResource = target
        let mountMode: MergedDocumentStrategy.MountMode = (engineKind == .flowSurface) ? .all : .windowed
        let viewportHeight = Double(max(400, webView.bounds.height))

        let context = MergedDocumentStrategy.SlotBuildContext(
            package: package, spineLookup: spineLookup, options: servedOptions, viewportHeight: viewportHeight)
        if mountMode == .all {
            loadMergedAllAsync(generation: gen, target: target, context: context, restore: shellRestore, into: webView)
            return
        }

        let built = MergedDocumentStrategy.buildSlots(mode: .windowed, around: target, context: context)
        try finishMergedLoad(
            MergedLoadRequest(
                slots: built.slots, windowed: true, package: package,
                cosmetics: servedCosmetics, hideImages: servedHideImages, restore: shellRestore
            ),
            into: webView
        )
    }

    func loadPaged(
        resource index: Int,
        in package: EPUBPackage,
        into webView: WKWebView,
        geometry: FlowPagedGeometry,
        restore: RestorePosition
    ) throws {
        guard package.spineURLs.indices.contains(index),
            let url = FlowUtilities.chapterURL(for: package.spineURLs[index], root: package.rootFolder)
        else { throw FlowSurfaceError.chapterUnavailable(index) }
        presentation = .paged(geometry)
        currentResource = index
        chapterCache = PreparedChapterCache(capacity: 12)
        applyUnderPageBackground(to: webView, cosmetics: servedCosmetics)
        installChapterTransform(package: package, cosmetics: servedCosmetics)

        let controller = webView.configuration.userContentController
        controller.removeAllUserScripts()
        let bootstrap = ChapterDocumentStrategy.bootstrapScript(
            .init(
                resource: index, spineCount: package.spineURLs.count, restoreOffset: nil,
                restoreFraction: nil, restoreEnd: false, pendingSearchTerm: nil,
                pendingSearchOffset: nil, isPaged: true
            )
        )
        controller.addUserScript(
            WKUserScript(source: bootstrap, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient))
        controller.addUserScript(
            WKUserScript(
                source: ChapterDocumentStrategy.scriptSource,
                injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient))
        controller.addUserScript(
            WKUserScript(
                source: ReaderCSS.pagerBootstrap(cols: geometry.colsPerScreen, restore: restore),
                injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient))
        webView.load(URLRequest(url: url))
        ChapterDocumentStrategy.prewarm(indices: [index - 1, index + 1], context: serveContext(package: package, cosmetics: servedCosmetics))
    }

    @discardableResult
    func ensureResident(resource: Int, in webView: WKWebView) async throws -> Bool {
        if usesChapterStrategy {
            if resource == currentResource { return true }
            guard let pkg = attachedPackage, pkg.spineURLs.indices.contains(resource) else { return false }
            switch presentation {
            case .scroll:
                try loadSingleChapterScroll(around: resource, in: pkg, into: webView, restoring: .start)
            case .paged(let geometry):
                try loadPaged(resource: resource, in: pkg, into: webView, geometry: geometry, restore: .start)
            }
            return await waitForReady(resource: resource)
        }
        let result = try await HostCommands.run(HostCommands.ensureResident(resource: resource), in: webView)
        return (result as? NSNumber)?.boolValue ?? true
    }

    func applyCosmetics(_ cosmetics: ReaderCosmeticSettings, to webView: WKWebView, mode: ReadingMode) async throws {
        servedCosmetics = cosmetics
        chapterCache = PreparedChapterCache(capacity: 12)
        applyUnderPageBackground(to: webView, cosmetics: cosmetics)
        if let pkg = attachedPackage {
            installChapterTransform(package: pkg, cosmetics: cosmetics)
        }
        if case .paged(let geometry) = presentation {
            let snapshot = try await HostCommands.run(HostCommands.pagedApplyCSSSnapshot(userCSS(for: cosmetics)), in: webView)
            guard let snapshotStr = snapshot as? String,
                let obj = try? JSONSerialization.jsonObject(with: Data(snapshotStr.utf8)) as? [String: Any]
            else { return }
            let offset = (obj["offset"] as? NSNumber)?.intValue ?? 0
            let before = (obj["before"] as? NSNumber)?.doubleValue ?? 0
            _ = try await HostCommands.run(
                HostCommands.pagedReflow(cols: geometry.colsPerScreen.rawValue, offset: offset, fraction: before),
                in: webView)
            return
        }
        _ = try await HostCommands.run(HostCommands.applyUserCSS(userCSS(for: cosmetics)), in: webView)
    }

    func allowsNavigation(action: WKNavigationAction, currentURL: URL?) -> Bool {
        if case .paged = presentation, action.navigationType == .linkActivated,
            let target = action.request.url, ReaderPaging.changesDocument(from: currentURL, to: target)
        {
            return false
        }
        return FlowUtilities.allowsNavigation(to: action.request.url)
    }

    func cachedChapterData(for url: URL) -> Data? {
        chapterCache.get(url.resolvingSymlinksInPath().standardizedFileURL)
    }

    func loadSingleChapterScroll(
        around index: Int,
        in package: EPUBPackage,
        into webView: WKWebView,
        restoring: FlowRestore?
    ) throws {
        let count = package.spineURLs.count
        let target = resolveChapterTarget(index: index, restoring: restoring, count: count)
        guard package.spineURLs.indices.contains(target.resource),
            let url = FlowUtilities.chapterURL(for: package.spineURLs[target.resource], root: package.rootFolder)
        else { throw FlowSurfaceError.chapterUnavailable(target.resource) }
        currentResource = target.resource
        prewarmedPlusTwoFor = nil
        edgeState = FlowOverscrollDetector.ScrollEdgeState(
            atTop: !target.restoreEnd && (target.offset ?? 0) == 0 && (target.fraction ?? 0) == 0,
            atBottom: target.restoreEnd
        )
        installChapterTransform(package: package, cosmetics: servedCosmetics)

        let controller = webView.configuration.userContentController
        controller.removeAllUserScripts()
        let bootstrap = ChapterDocumentStrategy.bootstrapScript(
            .init(
                resource: target.resource, spineCount: count, restoreOffset: target.offset,
                restoreFraction: target.fraction, restoreEnd: target.restoreEnd,
                pendingSearchTerm: activeSearchTerm.isEmpty ? nil : activeSearchTerm,
                pendingSearchOffset: nil, isPaged: false
            )
        )
        controller.addUserScript(
            WKUserScript(source: bootstrap, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient))
        controller.addUserScript(
            WKUserScript(source: ChapterDocumentStrategy.scriptSource, injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient))
        webView.load(URLRequest(url: url))
        ChapterDocumentStrategy.prewarm(
            indices: [target.resource - 1, target.resource + 1],
            context: serveContext(package: package, cosmetics: servedCosmetics))
    }
}
