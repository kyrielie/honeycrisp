import AppKit
import Foundation
import WebKit
import XCTest
@testable import Honeycrisp

/// Shared WebKit test harness for `FlowSurfaceController` across all four strategy cells:
/// - `.mergedAll` (`MergedDocumentStrategy(.all)`)
/// - `.mergedWindowed` (`MergedDocumentStrategy(.windowed)`)
/// - `.chapterScroll` (`ChapterDocumentStrategy(.scroll)`)
/// - `.chapterPaged` (`ChapterDocumentStrategy(.columns)`)
@MainActor
final class FlowSurfaceTestHarness {
    enum Cell: String, CaseIterable {
        case mergedAll
        case mergedWindowed
        case chapterScroll
        case chapterPaged

        var engineKind: FlowEngineKind {
            switch self {
            case .mergedAll: return .flowSurface
            case .mergedWindowed, .chapterPaged: return .windowedDOM
            case .chapterScroll: return .singleChapter
            }
        }

        var isPaged: Bool { self == .chapterPaged }
    }

    let root: URL
    let package: EPUBPackage
    let surface: FlowSurfaceController
    let webView: WKWebView
    private let navigation: HarnessNavigationDelegate

    var commitCount: Int { navigation.commits }

    private init(
        root: URL,
        package: EPUBPackage,
        surface: FlowSurfaceController,
        webView: WKWebView,
        navigation: HarnessNavigationDelegate
    ) {
        self.root = root
        self.package = package
        self.surface = surface
        self.webView = webView
        self.navigation = navigation
    }

    static func make(
        cell: Cell = .mergedWindowed,
        in testCase: XCTestCase,
        chapters: Int = 5,
        around index: Int = 2,
        viewportHeight: CGFloat = 600,
        restoring: FlowRestore? = nil,
        pagedGeometry: FlowPagedGeometry = .harnessFixture,
        pagedRestore: RestorePosition = .start,
        cosmetics: ReaderCosmeticSettings = .chapterHostFixture,
        options: ChapterTransformOptions = .init(),
        hideImages: Bool = false,
        chapterXHTML: ((Int) -> String)? = nil
    ) async throws -> FlowSurfaceTestHarness {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("HoneycrispFlowHarness-\(UUID().uuidString)", isDirectory: true)
        let package = try writeBook(chapters: chapters, to: root, chapterXHTML: chapterXHTML)
        let surface = FlowSurfaceController(engineKind: cell.engineKind)
        surface.attach(package: package, cosmetics: cosmetics, options: options, hideImages: hideImages)

        let configuration = WKWebViewConfiguration()
        configuration.userContentController = WKUserContentController()
        surface.install(into: configuration)

        let frame = cell.isPaged
            ? NSRect(x: 0, y: 0, width: pagedGeometry.viewportWidth, height: pagedGeometry.viewportHeight)
            : NSRect(x: 0, y: 0, width: 800, height: viewportHeight)
        let webView = WKWebView(frame: frame, configuration: configuration)
        let finished = testCase.expectation(description: "flow surface loads (\(cell.rawValue))")
        let navigation = HarnessNavigationDelegate { finished.fulfill() }
        webView.navigationDelegate = navigation

        if cell.isPaged {
            try surface.loadPaged(
                resource: index, in: package, into: webView, geometry: pagedGeometry, restore: pagedRestore)
        } else {
            try surface.loadWindow(around: index, in: package, into: webView, restoring: restoring)
        }
        await testCase.fulfillment(of: [finished], timeout: 30)
        XCTAssertNil(navigation.error)
        return FlowSurfaceTestHarness(
            root: root, package: package, surface: surface, webView: webView, navigation: navigation)
    }

    static func makePaged(
        in testCase: XCTestCase,
        chapters: Int = 5,
        resource: Int = 2,
        geometry: FlowPagedGeometry = .harnessFixture,
        restore: RestorePosition = .start,
        cosmetics: ReaderCosmeticSettings = .chapterHostFixture,
        chapterXHTML: ((Int) -> String)? = nil
    ) async throws -> FlowSurfaceTestHarness {
        try await make(
            cell: .chapterPaged, in: testCase, chapters: chapters, around: resource,
            pagedGeometry: geometry, pagedRestore: restore, cosmetics: cosmetics, chapterXHTML: chapterXHTML)
    }

    func tearDown() {
        webView.navigationDelegate = nil
        webView.stopLoading()
        try? FileManager.default.removeItem(at: root)
    }

    func evaluate(_ script: String) async throws -> String {
        let value = try await webView.evaluateJavaScript(script)
        return String(describing: try XCTUnwrap(value))
    }

    func evaluateClient(_ body: String) async throws -> Any? {
        try await webView.callAsyncJavaScript(body, arguments: [:], in: nil, contentWorld: .defaultClient)
    }

    nonisolated static func writeBook(
        chapters: Int,
        to root: URL,
        chapterXHTML: ((Int) -> String)? = nil
    ) throws -> EPUBPackage {
        let text = root.appendingPathComponent("Text", isDirectory: true)
        let styles = root.appendingPathComponent("Styles", isDirectory: true)
        for directory in [text, styles] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        try Data("p { color: #cc0000; } body { font-size: 12px; }".utf8)
            .write(to: styles.appendingPathComponent("book.css"))
        var urls: [URL] = []
        for index in 0..<chapters {
            let paragraphs = (0..<(index * 15 + 5)).map { "<p>Paragraph \($0) of chapter \(index).</p>" }.joined(separator: "\n")
            let xhtml = chapterXHTML?(index) ?? """
                <?xml version="1.0" encoding="utf-8"?>
                <html xmlns="http://www.w3.org/1999/xhtml"><head><title>c\(index)</title>
                <link rel="stylesheet" type="text/css" href="../Styles/book.css"/></head>
                <body><h2>Chapter \(index + 1)</h2><p id="probe">probe</p>
                \(paragraphs)
                </body></html>
                """
            let url = text.appendingPathComponent("Chapter \(index + 1).xhtml")
            try Data(xhtml.utf8).write(to: url)
            urls.append(url)
        }
        return EPUBPackage(rootFolder: root, spineURLs: urls, title: "t", author: "a", coverURL: nil, language: "en")
    }
}

extension FlowPagedGeometry {
    static var harnessFixture: FlowPagedGeometry {
        FlowPagedGeometry(
            viewportWidth: 800, viewportHeight: 600, colsPerScreen: .one, paddingH: 24, paddingV: 24, maxWidth: 700)
    }
}

private final class HarnessNavigationDelegate: NSObject, WKNavigationDelegate {
    private let onFinish: () -> Void
    private var finished = false
    private(set) var commits = 0
    private(set) var error: Error?

    init(onFinish: @escaping () -> Void) { self.onFinish = onFinish }

    private func finish(_ failure: Error?) {
        guard !finished else { return }
        finished = true
        error = failure
        onFinish()
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) { commits += 1 }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { finish(nil) }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { finish(error) }
    func webView(
        _ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error
    ) { finish(error) }
}
