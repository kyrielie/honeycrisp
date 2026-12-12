import Foundation
import WebKit

/// The L3 surface protocol representing a flowing reader surface (FRAMEWORK contract C5).
/// Concrete implementations include `ChapterHostSurface` (windowed iframes),
/// `FlowSurface` (legacy merged document), `WindowedFlowSurface` (Option C windowed DOM sections),
/// and `SingleChapterFlowSurface` (Option A single-chapter flow).
@MainActor
protocol FlowingSurface: AnyObject {
    /// Identifies which flowing engine implementation this surface provides.
    var engineKind: FlowEngineKind { get }

    /// Content world where pagination scripts run: nil for merged document, `.defaultClient` for isolated surfaces.
    var pagerContentWorld: WKContentWorld? { get }

    /// Whether this surface supports reading position bookmarks.
    var supportsBookmarks: Bool { get }

    /// Whether reading progress is persisted to HistoryManager.
    var persistsProgress: Bool { get }

    /// Whether reading position is persisted to HistoryManager.
    var persistsPosition: Bool { get }

    /// Whether spine navigation requires paginationEngine.isReady == true.
    var requiresEngineReadyForSpineNavigation: Bool { get }

    /// Whether this surface manages scroll-mode windowing/rendering directly.
    var managesScrollWindow: Bool { get }

    /// Whether this surface manages paged-mode single-chapter loading directly.
    var managesPagedChapter: Bool { get }

    /// Whether this surface handles reading mode toggle internally.
    var handlesReadingModeToggle: Bool { get }

    /// Whether this surface handles structural settings reloads internally.
    var handlesStructuralReload: Bool { get }

    /// Whether this surface handles paginated resize debouncing internally.
    var handlesPaginatedResize: Bool { get }

    /// Whether scroll mode expects AppKit passive overscroll handoff at chapter edges (Option A).
    var supportsOverscrollChapterHandoff: Bool { get }

    /// Installs configuration, scheme handlers, and user scripts into WKWebViewConfiguration before view creation.
    func install(into configuration: WKWebViewConfiguration)

    /// Applies cosmetic updates live without reloading the document.
    func applyCosmetics(_ cosmetics: ReaderCosmeticSettings, to webView: WKWebView, mode: ReadingMode) async throws

    /// Evaluates navigation policy for the given navigation action.
    func allowsNavigation(action: WKNavigationAction, currentURL: URL?) -> Bool

    /// Called when navigation finishes to perform surface-specific setup. Returns true if handled.
    func didFinishNavigation(in webView: WKWebView, paginationEngine: PaginationEngine?, colsPerScreen: ColsPerScreen) -> Bool

    /// Target spine index and restore position when restoring paginated mode.
    func targetForPaginatedRestore(fallbackIndex: Int, count: Int) -> (index: Int, restore: RestorePosition)?
}

extension FlowingSurface {
    var supportsOverscrollChapterHandoff: Bool { false }
}

/// Shared L3 command surface implemented by modern hosted engines (`ChapterHostSurface`,
/// `WindowedFlowSurface`, and `SingleChapterFlowSurface`) so `ReaderViewController` dispatches
/// TOC, bookmarks, search, speech, auto-scroll, and mode toggling uniformly without downcasting.
@MainActor
protocol HostedFlowSurface: FlowingSurface {
    var presentation: ChapterHostSurface.Presentation { get }
    var pendingRestore: ChapterHostSurface.Restore? { get set }
    var lastReportedFraction: Double { get }
    var scrollEdgeState: (atTop: Bool, atBottom: Bool) { get }

    var onPositionChange: ((ChapterHostSurface.Position, Int, Int) -> Void)? { get set }
    var onPageAction: ((Bool) -> Void)? { get set }
    var onPagerPosition: ((Int?, Int?) -> Void)? { get set }

    func attach(
        package: EPUBPackage,
        cosmetics: ReaderCosmeticSettings,
        options: ChapterTransformOptions,
        hideImages: Bool
    )

    func loadWindow(
        around index: Int,
        in package: EPUBPackage,
        into webView: WKWebView,
        restoring: ChapterHostSurface.Restore?
    ) throws

    func loadPaged(
        resource index: Int,
        in package: EPUBPackage,
        into webView: WKWebView,
        geometry: ChapterHostPagedGeometry,
        restore: RestorePosition
    ) throws

    func firstVisiblePosition(in webView: WKWebView, x column: Double?) async throws -> ChapterHostSurface.Position?

    @discardableResult
    func navigateTo(resource: Int, offset: Int?, in webView: WKWebView) async throws -> Bool

    @discardableResult
    func scrollToFragment(resource: Int, fragment: String, in webView: WKWebView) async throws -> Bool

    @discardableResult
    func scrollToChapterEnd(resource: Int, in webView: WKWebView) async throws -> Bool

    func readPageLocation(resource: Int, isPaged: Bool, in webView: WKWebView) async -> ChapterHostSurface.PageLocationResult

    func setSearchTerm(_ term: String, in webView: WKWebView) async
    func activateSearchHit(resource: Int, offset: Int, isPaged: Bool, in webView: WKWebView) async
    func selectedText(in webView: WKWebView) async -> String
    func speechStartOffset(resource: Int, mode: String, point: NSPoint?, in webView: WKWebView) async -> String?
    func speechHighlight(progress: SpeechProgress, includeWord: Bool, follow: Bool, in webView: WKWebView) async
    func speechClear(in webView: WKWebView) async
    func startAutoScroll(speed: Double, in webView: WKWebView) async
    func stopAutoScroll(in webView: WKWebView) async
}

extension HostedFlowSurface {
    var scrollEdgeState: (atTop: Bool, atBottom: Bool) { (false, false) }

    func firstVisiblePosition(in webView: WKWebView) async throws -> ChapterHostSurface.Position? {
        try await firstVisiblePosition(in: webView, x: nil)
    }
}

extension ChapterHostSurface: HostedFlowSurface {
    var engineKind: FlowEngineKind { .chapterHost }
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

    func applyCosmetics(_ cosmetics: ReaderCosmeticSettings, to webView: WKWebView, mode: ReadingMode) async throws {
        try await applyCosmetics(cosmetics, to: webView)
    }

    func allowsNavigation(action: WKNavigationAction, currentURL: URL?) -> Bool {
        if case .paged = presentation, action.navigationType == .linkActivated,
            let target = action.request.url, ChapterHostPaging.changesDocument(from: currentURL, to: target)
        {
            return false
        }
        if !Self.allowsNavigation(to: action.request.url) {
            return false
        }
        return true
    }

    func didFinishNavigation(in webView: WKWebView, paginationEngine: PaginationEngine?, colsPerScreen: ColsPerScreen) -> Bool {
        false
    }

    func targetForPaginatedRestore(fallbackIndex: Int, count: Int) -> (index: Int, restore: RestorePosition)? {
        let target = ChapterHostPaging.pagedTarget(
            for: pendingRestore, fallbackIndex: fallbackIndex, count: count)
        pendingRestore = nil
        return (target.index, target.restore)
    }
}
