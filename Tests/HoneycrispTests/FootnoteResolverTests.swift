import Foundation
import XCTest
@testable import Honeycrisp

final class FootnoteResolverTests: XCTestCase {
    func testResolvesSanitizedFootnoteHTMLWithoutWebKit() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("HoneycrispFootnote-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let package = try FlowSurfaceTestHarness.writeBook(chapters: 2, to: root) { idx in
            """
            <?xml version="1.0" encoding="utf-8"?>
            <html xmlns="http://www.w3.org/1999/xhtml"><head><title>C\(idx)</title></head>
            <body>
            <p>Body text <a href="#fn1">1</a>.</p>
            <aside id="fn1"><p>Footnote <em>details</em> for chapter \(idx).<script>alert(1)</script></p></aside>
            </body></html>
            """
        }

        let resolved = try XCTUnwrap(FootnoteResolver.resolve(resource: 1, fragment: "fn1", in: package))
        XCTAssertEqual(resolved.resource, 1)
        XCTAssertEqual(resolved.fragment, "fn1")
        XCTAssertTrue(resolved.innerHTML.contains("<em>details</em>"))
        XCTAssertFalse(resolved.innerHTML.contains("<script"))
        XCTAssertTrue(resolved.plainText.contains("Footnote details for chapter 1."))
        XCTAssertNil(FootnoteResolver.resolve(resource: 1, fragment: "missing", in: package))
    }
}
