import AppKit
import Foundation
import WebKit

/// Unified feature command dispatch on `FlowSurfaceController` routed through `ensureResident` + `HostCommands`.
extension FlowSurfaceController {
    func firstVisiblePosition(in webView: WKWebView, x column: Double?) async throws -> FlowPosition? {
        let result = try await HostCommands.run(HostCommands.offsetOfFirstVisibleText(x: column), in: webView)
        guard let json = result as? String, json != "null",
            let obj = try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Int],
            let resource = obj["resource"], let offset = obj["offset"]
        else { return nil }
        return FlowPosition(resource: resource, offset: offset)
    }

    @discardableResult
    func navigateTo(resource: Int, offset: Int?, in webView: WKWebView) async throws -> Bool {
        if usesChapterStrategy, resource != currentResource, let pkg = attachedPackage {
            let restore: FlowRestore = offset.map { .position(FlowPosition(resource: resource, offset: $0)) } ?? .start
            try loadSingleChapterScroll(around: resource, in: pkg, into: webView, restoring: restore)
            return true
        }
        _ = try await ensureResident(resource: resource, in: webView)
        let res = try await HostCommands.run(HostCommands.restoreTo(resource: resource, offset: offset, fraction: nil), in: webView)
        return (res as? NSNumber)?.boolValue ?? false
    }

    @discardableResult
    func scrollToFragment(resource: Int, fragment: String, in webView: WKWebView) async throws -> Bool {
        _ = try await ensureResident(resource: resource, in: webView)
        let res = try await HostCommands.run(HostCommands.scrollToFragment(resource: resource, fragment: fragment), in: webView)
        return (res as? NSNumber)?.boolValue ?? false
    }

    @discardableResult
    func scrollToChapterEnd(resource: Int, in webView: WKWebView) async throws -> Bool {
        if usesChapterStrategy, resource != currentResource, let pkg = attachedPackage {
            try loadSingleChapterScroll(
                around: resource, in: pkg, into: webView, restoring: .fraction(resource: resource, fraction: 1.0))
            return true
        }
        _ = try await ensureResident(resource: resource, in: webView)
        let res = try await HostCommands.run(HostCommands.scrollToChapterEnd(resource: resource), in: webView)
        return (res as? NSNumber)?.boolValue ?? false
    }

    func readPageLocation(resource: Int, isPaged: Bool, in webView: WKWebView) async -> FlowPageLocationResult {
        let res = try? await HostCommands.run(HostCommands.pageLocation(resource: resource, isPaged: isPaged), in: webView)
        return FlowUtilities.parsePageLocation(res as? String)
    }

    func setSearchTerm(_ term: String, in webView: WKWebView) async {
        activeSearchTerm = term
        _ = try? await HostCommands.run(HostCommands.setSearchTerm(term), in: webView)
    }

    func activateSearchHit(resource: Int, offset: Int, isPaged: Bool, in webView: WKWebView) async {
        _ = try? await ensureResident(resource: resource, in: webView)
        if !activeSearchTerm.isEmpty {
            _ = try? await HostCommands.run(HostCommands.setSearchTerm(activeSearchTerm), in: webView)
        }
        _ = try? await HostCommands.run(
            HostCommands.activateHitAtOffset(resource: resource, offset: offset, isPaged: isPaged), in: webView)
    }

    func selectedText(in webView: WKWebView) async -> String {
        (try? await HostCommands.run(HostCommands.selectedText(), in: webView) as? String) ?? ""
    }

    func speechStartOffset(resource: Int, mode: String, point: NSPoint?, in webView: WKWebView) async -> String? {
        try? await HostCommands.run(HostCommands.speechStartOffset(resource: resource, mode: mode, point: point), in: webView) as? String
    }

    func speechHighlight(progress: SpeechProgress, includeWord: Bool, follow: Bool, in webView: WKWebView) async {
        _ = try? await ensureResident(resource: progress.chapterIndex, in: webView)
        let wordRange = includeWord ? progress.wordChapterRange : nil
        _ = try? await HostCommands.run(
            HostCommands.speechHighlight(
                resource: progress.chapterIndex,
                sentenceRange: progress.sentenceChapterRange,
                wordRange: wordRange,
                follow: follow
            ),
            in: webView
        )
    }

    func speechClear(in webView: WKWebView) async {
        _ = try? await HostCommands.run(HostCommands.clearSpeechHighlight(), in: webView)
    }

    func startAutoScroll(speed: Double, in webView: WKWebView) async {
        _ = try? await HostCommands.run(HostCommands.startAutoScroll(speed: speed), in: webView)
    }

    func stopAutoScroll(in webView: WKWebView) async {
        _ = try? await HostCommands.run(HostCommands.stopAutoScroll(), in: webView)
    }

    func applyUnderPageBackground(to webView: WKWebView, cosmetics: ReaderCosmeticSettings) {
        webView.underPageBackgroundColor = SettingsManager.color(fromCSS: cosmetics.backgroundCSS)
    }

    func resolveMergedRestore(_ restoring: FlowRestore?, index: Int, count: Int) -> (Int, WindowedFlowShell.Restore?) {
        let clamp = { (r: Int) in min(max(r, 0), max(0, count - 1)) }
        switch restoring {
        case nil, .start?: let r = clamp(index); return (r, .init(resource: r, offset: nil, fraction: nil))
        case .position(let pos)?: let r = clamp(pos.resource); return (r, .init(resource: r, offset: pos.offset, fraction: nil))
        case .fraction(let res, let frac)?: let r = clamp(res); return (r, .init(resource: r, offset: nil, fraction: frac))
        }
    }

    struct ChapterTarget {
        let resource: Int
        let offset: Int?
        let fraction: Double?
        let restoreEnd: Bool
    }

    struct MergedLoadRequest {
        let slots: [WindowedFlowShell.Slot]
        let windowed: Bool
        let package: EPUBPackage
        let cosmetics: ReaderCosmeticSettings
        let hideImages: Bool
        let restore: WindowedFlowShell.Restore?
    }

    func resolveChapterTarget(index: Int, restoring: FlowRestore?, count: Int) -> ChapterTarget {
        let clamp = { (r: Int) in min(max(r, 0), max(0, count - 1)) }
        switch restoring {
        case nil, .start?: return ChapterTarget(resource: clamp(index), offset: nil, fraction: nil, restoreEnd: false)
        case .position(let pos)?: return ChapterTarget(resource: clamp(pos.resource), offset: pos.offset, fraction: nil, restoreEnd: false)
        case .fraction(let res, let frac)?: return ChapterTarget(resource: clamp(res), offset: nil, fraction: frac, restoreEnd: frac >= 0.999)
        }
    }

    func loadMergedAllAsync(
        generation: Int,
        target: Int,
        context: MergedDocumentStrategy.SlotBuildContext,
        restore: WindowedFlowShell.Restore?,
        into webView: WKWebView
    ) {
        let cosmetics = servedCosmetics
        let hideImages = servedHideImages
        DispatchQueue.global(qos: .userInitiated).async { [weak self, weak webView] in
            let built = MergedDocumentStrategy.buildSlots(mode: .all, around: target, context: context)
            Task { @MainActor [weak self, weak webView] in
                guard let self, let webView, self.renderGeneration == generation else { return }
                if MergedDocumentStrategy.isLargeBook(
                    chapterCount: context.package.spineURLs.count, totalBytes: built.totalBytes)
                {
                    self.onLargeBookNotice?(
                        "Full Book mode is rendering \(context.package.spineURLs.count) chapters. Dynamic mode is recommended for large books."
                    )
                }
                let req = MergedLoadRequest(
                    slots: built.slots, windowed: false, package: context.package,
                    cosmetics: cosmetics, hideImages: hideImages, restore: restore)
                try? self.finishMergedLoad(req, into: webView)
            }
        }
    }

    func finishMergedLoad(_ req: MergedLoadRequest, into webView: WKWebView) throws {
        let controller = webView.configuration.userContentController
        controller.removeAllUserScripts()
        controller.addUserScript(
            WKUserScript(
                source: MergedDocumentStrategy.scriptSource,
                injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .defaultClient))
        let html = WindowedFlowShell.html(
            slots: req.slots,
            options: .init(
                language: req.package.language, cosmetics: req.cosmetics, hideImages: req.hideImages,
                styleAO3Preface: servedOptions.styleAO3Preface,
                removeParagraphIndents: servedOptions.removeParagraphIndents,
                windowed: req.windowed
            ),
            restore: req.restore
        )
        schemeHandler.appResources[MergedDocumentStrategy.shellResourcePath] = Data(html.utf8)
        guard let url = URL(string: "\(EPUBResourceSchemeHandler.scheme)://book/\(MergedDocumentStrategy.shellResourcePath)") else {
            throw FlowSurfaceError.chapterUnavailable(req.restore?.resource ?? 0)
        }
        webView.load(URLRequest(url: url))
        if req.restore != nil {
            Task { @MainActor [weak webView] in
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                if let webView { _ = try? await HostCommands.run(HostCommands.reveal(), in: webView) }
            }
        }
    }

    func serveContext(package: EPUBPackage, cosmetics: ReaderCosmeticSettings) -> ChapterDocumentStrategy.ChapterServeContext {
        ChapterDocumentStrategy.ChapterServeContext(
            package: package, mediaTypes: mediaTypesByURL, options: servedOptions,
            userCSS: userCSS(for: cosmetics), cache: chapterCache)
    }

    func installChapterTransform(package: EPUBPackage, cosmetics: ReaderCosmeticSettings) {
        ChapterDocumentStrategy.installChapterTransform(
            on: schemeHandler, context: serveContext(package: package, cosmetics: cosmetics))
    }

    func userCSS(for cosmetics: ReaderCosmeticSettings) -> String {
        var css = ReaderCSS.userBlock(
            cosmetics, hideImages: servedHideImages,
            styleAO3Preface: servedOptions.styleAO3Preface,
            removeParagraphIndents: servedOptions.removeParagraphIndents)
        if case .paged(let geometry) = presentation {
            css += "\n" + ReaderCSS.pagedBlock(columnCSS: geometry.columnCSS)
        }
        return css
    }

    func handleHostEvent(_ event: HostEvent) {
        switch event {
        case .position(let pos, let page, let pages, let fraction, let atTop, let atBottom):
            currentResource = pos.resource
            if let fraction { lastReportedFraction = fraction }
            if let atTop, let atBottom {
                edgeState = FlowOverscrollDetector.ScrollEdgeState(atTop: atTop, atBottom: atBottom)
            }
            if engineKind == .singleChapter, case .scroll = presentation,
                lastReportedFraction >= 0.70, prewarmedPlusTwoFor != pos.resource, let pkg = attachedPackage
            {
                prewarmedPlusTwoFor = pos.resource
                ChapterDocumentStrategy.prewarm(
                    indices: [pos.resource + 2], context: serveContext(package: pkg, cosmetics: servedCosmetics))
            }
            onPositionChange?(pos, page, pages)
        case .pageAction(let forward):
            onPageAction?(forward)
        case .pagerPosition(let column, let total):
            onPagerPosition?(column, total)
        case .ready(let resource):
            if let waiters = readyContinuations.removeValue(forKey: resource) {
                for cont in waiters { cont.resume(returning: true) }
            }
        }
    }

    func waitForReady(resource: Int) async -> Bool {
        await withCheckedContinuation { cont in
            readyContinuations[resource, default: []].append(cont)
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                if let waiters = self?.readyContinuations.removeValue(forKey: resource) {
                    for pending in waiters { pending.resume(returning: false) }
                }
            }
        }
    }
}
