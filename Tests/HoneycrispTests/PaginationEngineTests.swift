import WebKit
import XCTest
@testable import Honeycrisp

@MainActor
final class PaginationEngineTests: XCTestCase {
    func testRestorePositionBootstrapJSGeneratesExpectedCalls() {
        XCTAssertEqual(RestorePosition.start.bootstrapJS, "window.qlScrollToColumn(0);")
        XCTAssertEqual(RestorePosition.end.bootstrapJS, "window.qlScrollToColumn(window.qlColumnCount() - 1);")
        XCTAssertEqual(RestorePosition.fraction(1.5).bootstrapJS, "window.qlScrollToFraction(1.0);")
        XCTAssertEqual(RestorePosition.fraction(-0.5).bootstrapJS, "window.qlScrollToFraction(0.0);")
        XCTAssertEqual(RestorePosition.characterOffset(42).bootstrapJS, "window.qlNavigateToOffset(42);")
        XCTAssertEqual(RestorePosition.fragment("sec-1").bootstrapJS, "window.qlNavigateToFragment(\"sec-1\");")
    }

    func testInvalidateResetsIsReadyAndIgnoresKeyNavigationWhenNotReady() {
        let webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 400, height: 600))
        let engine = PaginationEngine(webView: webView, contentWorld: .defaultClient)

        XCTAssertFalse(engine.isReady)
        var navigated = false
        engine.spineNavigationHandler = { _ in navigated = true }

        engine.handleKeyDown(.forward)
        XCTAssertFalse(navigated)

        engine.invalidate()
        XCTAssertFalse(engine.isReady)
    }

    func testColsPerScreenLabelsAndRawValues() {
        XCTAssertEqual(ColsPerScreen.one.rawValue, 1)
        XCTAssertEqual(ColsPerScreen.two.rawValue, 2)
        XCTAssertEqual(ColsPerScreen.three.rawValue, 3)
        XCTAssertEqual(ColsPerScreen.one.label, "1 column")
        XCTAssertEqual(ColsPerScreen.two.label, "2 columns")
        XCTAssertEqual(ColsPerScreen.three.label, "3 columns")
    }

    func testInvalidateSuppressesInFlightApplyLayoutCallbacks() {
        let webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 400, height: 600))
        let engine = PaginationEngine(webView: webView, contentWorld: .defaultClient)

        var spineLoaded = false
        var positionChanged = false
        engine.spineDidLoad = { _ in spineLoaded = true }
        engine.positionDidChange = { _, _ in positionChanged = true }

        engine.applyLayout(restorePosition: .start)
        engine.invalidate()

        let settled = expectation(description: "Run loop drains JS completion")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
            settled.fulfill()
        }
        wait(for: [settled], timeout: 2.0)

        XCTAssertFalse(engine.isReady)
        XCTAssertFalse(spineLoaded)
        XCTAssertFalse(positionChanged)
    }
}
