import Foundation
import WebKit

/// The L3 surface protocol representing a flowing reader surface (FRAMEWORK contract C5).
/// Concrete implementations include `ChapterHostSurface` (default windowed iframe host)
/// and `FlowSurface` (legacy fallback behind `HONEYCRISP_LEGACY_FLOW=1`).
@MainActor
protocol FlowingSurface: AnyObject {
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

extension ChapterHostSurface: FlowingSurface {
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
