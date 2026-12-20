import Foundation
import XCTest
@testable import Honeycrisp

final class ServedChapterTests: XCTestCase {
    private let xhtmlNamespace = "xmlns=\"http://www.w3.org/1999/xhtml\""

    private func prepared(
        _ source: String,
        fileURL: URL? = URL(fileURLWithPath: "/book/ch1.xhtml"),
        rootFolder: URL? = nil,
        isFirstSpineItem: Bool = false,
        mediaType: String? = "application/xhtml+xml",
        language: String? = nil,
        options: ChapterTransformOptions = ChapterTransformOptions(harvestStyles: false),
        userCSS: String? = nil
    ) -> String {
        let data = ServedChapter.prepare(
            Data(source.utf8),
            fileURL: fileURL,
            rootFolder: rootFolder,
            isFirstSpineItem: isFirstSpineItem,
            mediaType: mediaType,
            language: language,
            options: options,
            userCSS: userCSS
        )
        return String(decoding: data, as: UTF8.self)
    }

    func testLinkAndUserCSSInsertedAtEndOfHeadPreservingPublisherStyles() throws {
        let source = "<html><head><title>t</title><link rel=\"stylesheet\" href=\"a.css\"/>"
            + "<style>.x { font-style: italic; }</style></head><body><p>x</p></body></html>"
        let output = prepared(source, userCSS: ":root { --a: 1; }")
        let pubStyleRange = try XCTUnwrap(output.range(of: ".x { font-style: italic; }"))
        let linkRange = try XCTUnwrap(output.range(of: ServedChapter.readerStylesheetPath))
        let userRange = try XCTUnwrap(output.range(of: "id=\"honeycrisp-user\""))
        XCTAssertLessThan(pubStyleRange.upperBound, linkRange.lowerBound)
        XCTAssertLessThan(linkRange.upperBound, userRange.lowerBound)
        XCTAssertTrue(output.contains(":root { --a: 1; }"))
    }

    func testHeadCreatedWhenMissing() {
        let output = prepared("<html \(xhtmlNamespace)><body><p>x</p></body></html>", userCSS: "p { color: red; }")
        XCTAssertTrue(output.contains("<head>"))
        XCTAssertTrue(output.contains(ServedChapter.readerStylesheetPath))
        XCTAssertTrue(output.contains("id=\"honeycrisp-user\""))
    }

    func testWindows1252BytesAreDecodedToUTF8() {
        // Windows-1252 smart quotes (0x93 / 0x94) and em-dash (0x97)
        let bytes = Data([
            0x3C, 0x68, 0x74, 0x6D, 0x6C, 0x3E, 0x3C, 0x62, 0x6F, 0x64, 0x79, 0x3E,
            0x3C, 0x70, 0x3E, 0x93, 0x48, 0x69, 0x94, 0x3C, 0x2F, 0x70, 0x3E,
            0x3C, 0x2F, 0x62, 0x6F, 0x64, 0x79, 0x3E, 0x3C, 0x2F, 0x68, 0x74, 0x6D, 0x6C, 0x3E,
        ])
        let output = String(decoding: ServedChapter.prepare(bytes, language: "en"), as: UTF8.self)
        XCTAssertTrue(output.contains("\u{201C}Hi\u{201D}"))
    }

    func testFullDocumentActiveContentStrippedFromHeadAndBody() {
        let source = """
            <html \(xhtmlNamespace)>
            <head>
                <base href="https://evil.example/"/>
                <meta http-equiv="refresh" content="0;url=https://evil.example/"/>
                <script>alert(1)</script>
                <link rel="stylesheet" href="book.css"/>
            </head>
            <body onload="evil()">
                <p onclick="evil()"><a href="javascript:alert(1)">Link</a></p>
                <script>alert(2)</script>
            </body>
            </html>
            """
        let output = prepared(source, language: "en")
        XCTAssertFalse(output.contains("<base"))
        XCTAssertFalse(output.contains("refresh"))
        XCTAssertFalse(output.contains("<script"))
        XCTAssertFalse(output.contains("onload"))
        XCTAssertFalse(output.contains("onclick"))
        XCTAssertFalse(output.contains("javascript:"))
        XCTAssertTrue(output.contains("book.css"), "publisher stylesheet must survive sanitization")
    }

    func testLanguageAddedOnlyWhenRootHasNone() {
        let source = "<html \(xhtmlNamespace)><head></head><body></body></html>"
        XCTAssertTrue(prepared(source, language: "en-US").contains("lang=\"en-US\""))

        let withLang = "<html \(xhtmlNamespace) lang=\"fr\"><head></head><body></body></html>"
        let keptLang = prepared(withLang, language: "en")
        XCTAssertTrue(keptLang.contains("lang=\"fr\""))
        XCTAssertFalse(keptLang.contains("lang=\"en\""))

        let withXMLLang = "<html \(xhtmlNamespace) xml:lang=\"de\"><head></head><body></body></html>"
        XCTAssertFalse(prepared(withXMLLang, language: "en").contains("lang=\"en\""))
    }

    func testLanguageWithUnsafeCharactersIsIgnored() {
        let source = "<html \(xhtmlNamespace)><head></head><body></body></html>"
        let hostile = prepared(source, language: "en\"><script>alert(1)</script>")
        XCTAssertFalse(hostile.contains("<script>"))
        XCTAssertFalse(hostile.contains("lang="))
    }

    func testPrepareIsIdempotent() {
        let source = "<html \(xhtmlNamespace)><head><title>t</title></head><body><p>x</p></body></html>"
        let once = prepared(source, language: "en", userCSS: ":root { --a: 1; }")
        let twice = prepared(once, language: "en", userCSS: ":root { --a: 1; }")
        XCTAssertEqual(twice.components(separatedBy: ServedChapter.readerStylesheetPath).count - 1, 1)
        XCTAssertEqual(twice.components(separatedBy: "id=\"honeycrisp-user\"").count - 1, 1)
    }

    func testTransformsRunOnServedChapterBody() {
        let source = """
            <html \(xhtmlNamespace)><head></head><body>
                <h1>Preface</h1>
                <h2 class="toc-heading">Chapter 1</h2>
                <p><span>\u{00A0}</span></p>
                <p>\u{00A0}\u{00A0}Indented line</p>
            </body></html>
            """
        let options = ChapterTransformOptions(
            formatAO3: true,
            markSpacers: true,
            harvestStyles: false,
            removeParagraphIndents: true
        )
        let output = prepared(source, isFirstSpineItem: true, language: "en", options: options)
        XCTAssertTrue(output.contains("<h1 hidden"))
        XCTAssertTrue(output.contains("toc-heading\" hidden"))
        XCTAssertTrue(output.contains("ql-spacer"))
        XCTAssertTrue(output.contains("<p>Indented line</p>"))
    }

    func testUserCSSWithMarkupCharactersIsRefusedButLinkIsStillInserted() {
        for hostile in ["a {}</style><script>alert(1)</script>", "a {} ]]> <b>", "a { content: \"<\" }"] {
            let output = prepared("<html><head></head><body></body></html>", userCSS: hostile)
            XCTAssertTrue(output.contains(ServedChapter.readerStylesheetPath), hostile)
            XCTAssertFalse(output.contains("honeycrisp-user"), hostile)
        }
    }

    func testHarvestStylesInlinesAllowedRulesAndStripsHeadStylesheets() {
        let source = """
            <html \(xhtmlNamespace)>
            <head>
                <link rel="stylesheet" href="book.css"/>
                <style>
                    .it { font-style: italic; font-size: small; }
                    .center { text-align: center; margin: 0; }
                    .bodyp { text-align: left; font-size: small; }
                </style>
            </head>
            <body>
                <p class="bodyp"><span class="it">Hello</span></p>
                <p class="center">Title</p>
            </body>
            </html>
            """
        let output = prepared(
            source,
            language: "en",
            options: ChapterTransformOptions(harvestStyles: true)
        )
        XCTAssertFalse(output.contains("book.css"), "external stylesheet link must be stripped when harvesting")
        XCTAssertFalse(output.contains("font-size: small"), "unwhitelisted font-size must be dropped")
        XCTAssertFalse(output.contains("text-align: left"), "left alignment must be dropped")
        XCTAssertTrue(output.contains("font-style: italic;"), "whitelisted italic must be inlined")
        XCTAssertTrue(output.contains("text-align: center;"), "whitelisted center alignment must be inlined")
        XCTAssertTrue(output.contains(ServedChapter.readerStylesheetPath))
    }
}
