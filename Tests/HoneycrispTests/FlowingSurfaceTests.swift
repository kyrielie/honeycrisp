import WebKit
import XCTest
@testable import Honeycrisp

@MainActor
final class FlowingSurfaceTests: XCTestCase {
    func testFlowSurfaceControllerConformsAcrossAllEngineKinds() {
        for kind in FlowEngineKind.allCases {
            let controller = FlowSurfaceController(engineKind: kind)
            let surface: FlowingSurface = controller
            XCTAssertEqual(surface.engineKind, kind)
        }
    }

    func testFlowSurfaceControllerPendingRestoreLifecycle() {
        let controller = FlowSurfaceController(engineKind: .windowedDOM)
        controller.pendingRestore = .position(FlowPosition(resource: 4, offset: 120))
        let target = ReaderPaging.pagedTarget(for: controller.pendingRestore, fallbackIndex: 0, count: 10)
        XCTAssertEqual(target.index, 4)
        XCTAssertEqual(target.restore, .characterOffset(120))

        controller.pendingRestore = nil
        let fallback = ReaderPaging.pagedTarget(for: controller.pendingRestore, fallbackIndex: 2, count: 5)
        XCTAssertEqual(fallback.index, 2)
        XCTAssertEqual(fallback.restore, .start)
    }
}
