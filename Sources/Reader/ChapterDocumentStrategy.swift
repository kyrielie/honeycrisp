import Foundation
import WebKit

/// Strategy for Mode 3 (One Chapter at a Time scroll) and Paged mode (columns).
/// Serves one isolated chapter document at a time via `ServedChapter.prepare` with harvested
/// publisher styles (`harvestStyles = true`), neighbor pre-warming, and `LayoutSettleGuard`.
enum ChapterDocumentStrategy {
    struct BootstrapConfig: Equatable {
        let resource: Int
        let spineCount: Int
        let restoreOffset: Int?
        let restoreFraction: Double?
        let restoreEnd: Bool
        let pendingSearchTerm: String?
        let pendingSearchOffset: Int?
        let isPaged: Bool
    }

    struct ChapterServeContext {
        let package: EPUBPackage
        let mediaTypes: [URL: String]
        let options: ChapterTransformOptions
        let userCSS: String
        let cache: PreparedChapterCache
    }

    /// Installs the `ServedChapter.prepare` transform on `schemeHandler` for isolated chapter documents.
    static func installChapterTransform(
        on schemeHandler: EPUBResourceSchemeHandler,
        context: ChapterServeContext
    ) {
        let firstURL = context.package.spineURLs.first?.resolvingSymlinksInPath().standardizedFileURL
        schemeHandler.transform = { raw, fileURL in
            let normalized = fileURL.resolvingSymlinksInPath().standardizedFileURL
            if let cached = context.cache.get(normalized) { return cached }
            let prepared = ServedChapter.prepare(
                raw, fileURL: fileURL, rootFolder: context.package.rootFolder, isFirstSpineItem: firstURL == normalized,
                mediaType: context.mediaTypes[normalized], language: context.package.language,
                options: context.options, userCSS: context.userCSS)
            context.cache.set(prepared, for: normalized)
            return prepared
        }
    }

    /// Pre-warms neighbor chapters (`indices`) into `cache` on `.utility` QoS.
    static func prewarm(indices: [Int], context: ChapterServeContext) {
        let urls = indices.filter { context.package.spineURLs.indices.contains($0) }.map { context.package.spineURLs[$0] }
        guard !urls.isEmpty else { return }
        let firstURL = context.package.spineURLs.first?.resolvingSymlinksInPath().standardizedFileURL
        let language = context.package.language
        DispatchQueue.global(qos: .utility).async {
            for fileURL in urls {
                let normalized = fileURL.resolvingSymlinksInPath().standardizedFileURL
                if context.cache.get(normalized) != nil { continue }
                guard let raw = try? Data(contentsOf: fileURL) else { continue }
                let prepared = ServedChapter.prepare(
                    raw, fileURL: fileURL, rootFolder: context.package.rootFolder, isFirstSpineItem: firstURL == normalized,
                    mediaType: context.mediaTypes[normalized], language: language,
                    options: context.options, userCSS: context.userCSS)
                context.cache.set(prepared, for: normalized)
            }
        }
    }

    /// Builds the client-world bootstrap script defining `window.__hcChapterConfig`.
    static func bootstrapScript(_ config: BootstrapConfig) -> String {
        let offsetJS = config.restoreOffset.map(String.init) ?? "null"
        let fractionJS = config.restoreFraction.map { String(format: "%.6f", min(1, max(0, $0))) } ?? "null"
        let searchTermJS = config.pendingSearchTerm.flatMap { EPUBParser.javaScriptStringLiteral($0) } ?? "null"
        let searchOffJS = config.pendingSearchOffset.map(String.init) ?? "null"
        return """
        window.__hcChapterConfig = {
            resource: \(config.resource),
            spineCount: \(config.spineCount),
            restoreOffset: \(offsetJS),
            restoreFraction: \(fractionJS),
            restoreEnd: \(config.restoreEnd ? "true" : "false"),
            pendingSearchTerm: \(searchTermJS),
            pendingSearchOffset: \(searchOffJS),
            isPaged: \(config.isPaged ? "true" : "false")
        };
        """
    }

    static var scriptSource: String {
        FlowJSCore.build(adapterJS: adapterJS)
    }

    private static let adapterJS = #"""
    var cfg = window.__hcChapterConfig || {
        resource: 0, spineCount: 1, restoreOffset: null, restoreFraction: null,
        restoreEnd: false, pendingSearchTerm: null, pendingSearchOffset: null, isPaged: false
    };
    var EDGE_EPSILON = 8;
    var reportTimer = null;

    function computeEdgeState() {
        var doc = document.documentElement;
        var body = document.body;
        var sh = Math.max(doc ? doc.scrollHeight : 0, body ? body.scrollHeight : 0);
        var vh = window.innerHeight || 600;
        var y = window.scrollY || 0;
        if (sh <= vh + EDGE_EPSILON) {
            return { atTop: true, atBottom: true, maxY: 0 };
        }
        var maxY = Math.max(0, sh - vh);
        return {
            atTop: y <= EDGE_EPSILON,
            atBottom: y >= maxY - EDGE_EPSILON,
            maxY: maxY
        };
    }

    function reportPosition() {
        if (cfg.isPaged) return;
        var pos = offsetOfFirstVisibleText(null);
        var edge = computeEdgeState();
        var vh = Math.max(1, window.innerHeight || 600);
        var sh = Math.max(vh, (document.body && document.body.scrollHeight) || vh);
        var pages = Math.max(1, Math.ceil(sh / vh));
        var y = window.scrollY || 0;
        var page = Math.min(pages, Math.max(1, Math.floor(y / vh) + 1));
        var frac = edge.maxY > 0 ? Math.min(1, Math.max(0, y / edge.maxY)) : 0;
        postHostEvent('position', {
            resource: cfg.resource,
            offset: pos.offset,
            chapterPage: page,
            chapterPages: pages,
            fraction: frac,
            atTop: edge.atTop,
            atBottom: edge.atBottom
        });
    }

    function scheduleReport() {
        if (reportTimer) clearTimeout(reportTimer);
        reportTimer = setTimeout(reportPosition, 60);
    }

    function reveal() {
        document.documentElement.style.visibility = 'visible';
    }

    function applyRestore(offset, fraction, toEnd) {
        var applyNow = function () {
            if (toEnd) {
                var edge = computeEdgeState();
                window.scrollTo(0, edge.maxY);
                return;
            }
            if (typeof offset === 'number' && isFinite(offset) && offset > 0) {
                var r = rangeForSpan(document.body, offset, offset + 1);
                if (r) {
                    var rc = r.getBoundingClientRect();
                    if (rc && rc.height > 0) {
                        window.scrollBy(0, rc.top - referenceY());
                        return;
                    }
                }
            }
            if (typeof fraction === 'number' && isFinite(fraction) && fraction > 0) {
                var e2 = computeEdgeState();
                window.scrollTo(0, Math.round(e2.maxY * Math.min(1, Math.max(0, fraction))));
                return;
            }
            window.scrollTo(0, 0);
        };
        applyNow();
        armSettlePin(applyNow);
        requestAnimationFrame(function () {
            reveal();
            reportPosition();
        });
        return true;
    }

    var adapter = {
        root: function (res) { return res === cfg.resource ? document.body : null; },
        resident: function (res) { return res === cfg.resource; },
        resourceAt: function () { return cfg.resource; },
        resourceForNode: function () { return cfg.resource; },
        allResidentRoots: function () { return document.body ? [document.body] : []; },
        ensureResident: function (res) { return Promise.resolve(res === cfg.resource); },
        restoreTo: function (res, offset, fraction) {
            if (res !== cfg.resource) return false;
            return applyRestore(offset, fraction, false);
        },
        scrollToFragment: function (res, fragment) {
            if (res !== cfg.resource) return false;
            var el = document.getElementById(fragment);
            if (!el) return false;
            el.scrollIntoView({ block: 'start', behavior: 'instant' });
            reportPosition();
            return true;
        },
        scrollToChapterEnd: function (res) {
            if (res !== cfg.resource) return false;
            return applyRestore(null, 1.0, true);
        },
        reportPosition: reportPosition,
        reveal: reveal,
        init: function () {
            if (cfg.isPaged) {
                postHostEvent('ready', { resource: cfg.resource });
                return;
            }
            if (cfg.restoreEnd || cfg.restoreOffset !== null || cfg.restoreFraction !== null) {
                document.documentElement.style.visibility = 'hidden';
                applyRestore(cfg.restoreOffset, cfg.restoreFraction, cfg.restoreEnd);
            } else {
                reveal();
                reportPosition();
            }
            if (cfg.pendingSearchTerm) {
                setSearchTerm(cfg.pendingSearchTerm);
                if (typeof cfg.pendingSearchOffset === 'number') {
                    activateHitAtOffset(cfg.resource, cfg.pendingSearchOffset, false);
                }
            }
            notifySectionMounted(cfg.resource, document.body);
            window.addEventListener('scroll', scheduleReport, { passive: true });
            window.addEventListener('resize', scheduleReport, { passive: true });
            window.addEventListener('load', scheduleReport, { once: true });
            if (typeof ResizeObserver === 'function' && document.body) {
                var edgeObs = new ResizeObserver(scheduleReport);
                edgeObs.observe(document.body);
            }
            postHostEvent('ready', { resource: cfg.resource });
        }
    };
    """#
}
