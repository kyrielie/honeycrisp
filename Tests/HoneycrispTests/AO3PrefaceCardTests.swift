import XCTest
import SwiftSoup
@testable import Honeycrisp

final class AO3PrefaceCardTests: XCTestCase {

    func testAO3PrefaceCardAppliesWideClassesAndLayoutOrders() throws {
        let html = """
            <html><body>
                <div id="preface">
                    <p class="message"><b>Story Title</b> by <a href="https://archiveofourown.org/users/a">Author</a></p>
                    <dl class="tags">
                        <dt>Rating:</dt><dd>General Audiences</dd>
                        <dt>Fandom:</dt><dd>Test Fandom</dd>
                        <dt>Characters:</dt><dd>Alice, Bob</dd>
                    </dl>
                </div>
            </body></html>
            """
        // ao3Web: strips header message, adds ao3-preface-card and wide classes
        let webDoc = try ChapterMarkup.parse(html, syntax: .html)
        let webBody = try ChapterMarkup.body(of: webDoc)
        try ChapterTransforms.apply(
            options: ChapterTransformOptions(styleAO3Preface: true, ao3LayoutOrder: .ao3Web),
            hidePrefaceHeading: false,
            to: webBody
        )
        XCTAssertTrue(try webBody.select("#preface.ao3-preface-card").first() != nil)
        XCTAssertTrue(try webBody.select("#preface p.message").isEmpty())
        XCTAssertFalse(try webBody.select("dt").get(0).classNames().contains("wide"))
        XCTAssertTrue(try webBody.select("dt").get(1).classNames().contains("wide"))
        XCTAssertTrue(try webBody.select("dd").get(1).classNames().contains("wide"))

        // titleFirst: prepends .ao3-title-first-header before #preface
        let tfDoc = try ChapterMarkup.parse(html, syntax: .html)
        let tfBody = try ChapterMarkup.body(of: tfDoc)
        try ChapterTransforms.apply(
            options: ChapterTransformOptions(styleAO3Preface: true, ao3LayoutOrder: .titleFirst),
            hidePrefaceHeading: false,
            to: tfBody
        )
        XCTAssertTrue(try tfBody.select(".ao3-title-first-header h1.ao3-work-title").first()?.text() == "Story Title")
        XCTAssertTrue(try tfBody.select("#preface p.message").isEmpty())

        // ao3EPUB: preserves original message header inside #preface
        let epubDoc = try ChapterMarkup.parse(html, syntax: .html)
        let epubBody = try ChapterMarkup.body(of: epubDoc)
        try ChapterTransforms.apply(
            options: ChapterTransformOptions(styleAO3Preface: true, ao3LayoutOrder: .ao3EPUB),
            hidePrefaceHeading: false,
            to: epubBody
        )
        XCTAssertFalse(try epubBody.select("#preface p.message").isEmpty())
    }

    func testAO3ReplacementTitlePageRespectsLayoutOrder() throws {
        let html = """
            <html><body>
                <div id="preface">
                    <h1>My Work</h1>
                    <div class="byline">by Jane</div>
                </div>
                <p>Summary</p><blockquote><p>A summary.</p></blockquote>
            </body></html>
            """
        let doc = try ChapterMarkup.parse(html, syntax: .html)
        let body = try ChapterMarkup.body(of: doc)
        try ChapterTransforms.apply(
            options: ChapterTransformOptions(styleAO3Preface: true, ao3LayoutOrder: .ao3Web),
            hidePrefaceHeading: false,
            to: body
        )
        XCTAssertEqual(try body.select(".ao3-title-page h1.ao3-work-title").first()?.text(), "My Work")
        XCTAssertTrue(try body.select(".ao3-work-summary").first() != nil)

        let tfDoc = try ChapterMarkup.parse(html, syntax: .html)
        let tfBody = try ChapterMarkup.body(of: tfDoc)
        try ChapterTransforms.apply(
            options: ChapterTransformOptions(styleAO3Preface: true, ao3LayoutOrder: .titleFirst),
            hidePrefaceHeading: false,
            to: tfBody
        )
        XCTAssertTrue(try tfBody.select(".ao3-title-page h1.ao3-work-title").isEmpty())
        XCTAssertTrue(try tfBody.select(".ao3-work-summary").first() != nil)
    }
}
