import AppKit
import Foundation
import WebKit

/// Single L3 protocol representing a flowing/paginated reader surface (FRAMEWORK contract C5).
/// Implemented by `FlowSurfaceController`, eliminating runtime downcasts and legacy capability flags.
@MainActor
protocol FlowingSurface: AnyObject {
    /// Active scroll-mode loading engine (`windowedDOM`, `flowSurface`, or `singleChapter`).
    var engineKind: FlowEngineKind { get set }

    /// Active presentation: `.scroll` or `.paged(FlowPagedGeometry)`.
    var presentation: FlowPresentation { get }

    /// Pending in-memory restore target for mode toggles or structural reloads.
    var pendingRestore: FlowRestore? { get set }

    /// Last reported scroll fraction within the current chapter (`0...1`).
    var lastReportedFraction: Double { get }

    /// Top/bottom scroll edge state for Mode 3 overscroll chapter handoff.
    var scrollEdgeState: (atTop: Bool, atBottom: Bool) { get }

    /// True when scroll mode expects AppKit passive overscroll handoff at chapter edges (Mode 3).
    var supportsOverscrollChapterHandoff: Bool { get }

    var onPositionChange: ((FlowPosition, Int, Int) -> Void)? { get set }
    var onPageAction: ((Bool) -> Void)? { get set }
    var onPagerPosition: ((Int?, Int?) -> Void)? { get set }
    var onLargeBookNotice: ((String) -> Void)? { get set }

    /// Installs configuration, scheme handler, and message handlers into `WKWebViewConfiguration`.
    func install(into configuration: WKWebViewConfiguration)

    /// Attaches an `EPUBPackage` and styling options to the surface.
    func attach(
        package: EPUBPackage,
        cosmetics: ReaderCosmeticSettings,
        options: ChapterTransformOptions,
        hideImages: Bool
    )

    /// Loads scroll mode around `index` (using the active `engineKind` strategy).
    func loadWindow(
        around index: Int,
        in package: EPUBPackage,
        into webView: WKWebView,
        restoring: FlowRestore?
    ) throws

    /// Loads paged mode unconditionally via `ChapterDocumentStrategy(.columns)`.
    func loadPaged(
        resource index: Int,
        in package: EPUBPackage,
        into webView: WKWebView,
        geometry: FlowPagedGeometry,
        restore: RestorePosition
    ) throws

    /// Ensures `resource` is mounted/loaded in the active webView before issuing chapter-scoped commands.
    @discardableResult
    func ensureResident(resource: Int, in webView: WKWebView) async throws -> Bool

    /// Applies cosmetic updates live without reloading the document.
    func applyCosmetics(_ cosmetics: ReaderCosmeticSettings, to webView: WKWebView, mode: ReadingMode) async throws

    /// Evaluates navigation policy for the given navigation action.
    func allowsNavigation(action: WKNavigationAction, currentURL: URL?) -> Bool

    func firstVisiblePosition(in webView: WKWebView, x column: Double?) async throws -> FlowPosition?

    @discardableResult
    func navigateTo(resource: Int, offset: Int?, in webView: WKWebView) async throws -> Bool

    @discardableResult
    func scrollToFragment(resource: Int, fragment: String, in webView: WKWebView) async throws -> Bool

    @discardableResult
    func scrollToChapterEnd(resource: Int, in webView: WKWebView) async throws -> Bool

    func readPageLocation(resource: Int, isPaged: Bool, in webView: WKWebView) async -> FlowPageLocationResult

    func setSearchTerm(_ term: String, in webView: WKWebView) async
    func activateSearchHit(resource: Int, offset: Int, isPaged: Bool, in webView: WKWebView) async
    func selectedText(in webView: WKWebView) async -> String
    func speechStartOffset(resource: Int, mode: String, point: NSPoint?, in webView: WKWebView) async -> String?
    func speechHighlight(progress: SpeechProgress, includeWord: Bool, follow: Bool, in webView: WKWebView) async
    func speechClear(in webView: WKWebView) async
    func startAutoScroll(speed: Double, in webView: WKWebView) async
    func stopAutoScroll(in webView: WKWebView) async
}

extension FlowingSurface {
    func firstVisiblePosition(in webView: WKWebView) async throws -> FlowPosition? {
        try await firstVisiblePosition(in: webView, x: nil)
    }
}
