import AppKit
import XCTest
@testable import Honeycrisp

final class HostCommandsTests: XCTestCase {
    func testSpeechClearUsesCanonicalName() {
        let call = HostCommands.clearSpeechHighlight()
        XCTAssertTrue(call.body.contains("clearSpeechHighlight()"))
        XCTAssertTrue(call.arguments.isEmpty)
    }

    func testSpeechHighlightEncodesRangesAndFollow() {
        let call = HostCommands.speechHighlight(resource: 3, sentenceRange: 10..<42, wordRange: 15..<20, follow: true)
        XCTAssertEqual(call.arguments["res"] as? Int, 3)
        XCTAssertEqual(call.arguments["s0"] as? Int, 10)
        XCTAssertEqual(call.arguments["s1"] as? Int, 42)
        XCTAssertEqual(call.arguments["w0"] as? Int, 15)
        XCTAssertEqual(call.arguments["w1"] as? Int, 20)
        XCTAssertEqual(call.arguments["follow"] as? Bool, true)
    }

    func testSpeechHighlightOmitsWordRangeWhenNil() {
        let call = HostCommands.speechHighlight(resource: 1, sentenceRange: 0..<5, wordRange: nil, follow: false)
        XCTAssertEqual(call.arguments["w0"] as? Int, -1)
        XCTAssertEqual(call.arguments["w1"] as? Int, -1)
    }

    func testEnsureResidentAndRestorePassExpectedArguments() {
        let resCall = HostCommands.ensureResident(resource: 7)
        XCTAssertEqual(resCall.arguments["resource"] as? Int, 7)
        XCTAssertTrue(resCall.body.contains("ensureResident(resource)"))

        let restoreCall = HostCommands.restoreTo(resource: 4, offset: nil, fraction: 0.5)
        XCTAssertEqual(restoreCall.arguments["resource"] as? Int, 4)
        XCTAssertTrue(restoreCall.arguments["offset"] is NSNull)
        XCTAssertEqual(restoreCall.arguments["fraction"] as? Double, 0.5)
    }
}
