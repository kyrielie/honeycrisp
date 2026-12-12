import XCTest

@testable import Honeycrisp

final class EPUBParserSecurityTests: XCTestCase {
    private var temporaryDirectory: URL!

    override func setUpWithError() throws {
        temporaryDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("EPUBParserSecurityTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temporaryDirectory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let temporaryDirectory {
            try? FileManager.default.removeItem(at: temporaryDirectory)
        }
    }

    private func makeEPUBRoot(opfPath: String, opf: String, files: [String]) throws -> URL {
        let root = temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let metaInf = root.appendingPathComponent("META-INF", isDirectory: true)
        try FileManager.default.createDirectory(at: metaInf, withIntermediateDirectories: true)

        let container = """
            <?xml version="1.0" encoding="UTF-8"?>
            <container xmlns="urn:oasis:names:tc:opendocument:xmlns:container" version="1.0">
              <rootfiles><rootfile full-path="\(opfPath)" media-type="application/oebps-package+xml"/></rootfiles>
            </container>
            """
        try Data(container.utf8).write(to: metaInf.appendingPathComponent("container.xml"))

        let opfURL = root.appendingPathComponent(opfPath)
        try FileManager.default.createDirectory(at: opfURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(opf.utf8).write(to: opfURL)

        for relativePath in files {
            let fileURL = root.appendingPathComponent(relativePath)
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let body = "<html xmlns=\"http://www.w3.org/1999/xhtml\"><body><p>\(relativePath)</p></body></html>"
            try Data(body.utf8).write(to: fileURL)
        }
        return root
    }

    func testParsePackageDoesNotExpandExternalEntitiesInOPF() throws {
        let secretURL = temporaryDirectory.appendingPathComponent("secret-\(UUID().uuidString).txt")
        try Data("TOP_SECRET_XXE_PAYLOAD".utf8).write(to: secretURL)
        let root = try makeEPUBRoot(
            opfPath: "OPS/content.opf",
            opf: """
                <?xml version="1.0" encoding="UTF-8"?>
                <!DOCTYPE package [
                  <!ENTITY xxe SYSTEM "\(secretURL.absoluteString)">
                ]>
                <package xmlns="http://www.idpf.org/opf" version="3.0">
                  <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
                    <dc:title>&xxe;</dc:title>
                  </metadata>
                  <manifest>
                    <item id="ch1" href="chapter1.xhtml" media-type="application/xhtml+xml"/>
                  </manifest>
                  <spine><itemref idref="ch1"/></spine>
                </package>
                """,
            files: ["OPS/chapter1.xhtml"]
        )

        if let pkg = try? EPUBParser().parsePackage(at: root) {
            XCTAssertFalse(pkg.title.contains("TOP_SECRET_XXE_PAYLOAD"))
        }
    }

    func testParsePackageRejectsOPFOutsideExtractedRoot() throws {
        let outsideOPF = temporaryDirectory.appendingPathComponent("escape-\(UUID().uuidString).opf")
        let outsideCh = temporaryDirectory.appendingPathComponent("escape-ch1.xhtml")
        try Data("<html xmlns=\"http://www.w3.org/1999/xhtml\"><body><p>Outside</p></body></html>".utf8)
            .write(to: outsideCh)
        let opfXML = """
            <package xmlns="http://www.idpf.org/opf" version="3.0">
              <metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:title>Escaped</dc:title></metadata>
              <manifest><item id="ch1" href="escape-ch1.xhtml" media-type="application/xhtml+xml"/></manifest>
              <spine><itemref idref="ch1"/></spine>
            </package>
            """
        try Data(opfXML.utf8).write(to: outsideOPF)

        let root = temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let metaInf = root.appendingPathComponent("META-INF", isDirectory: true)
        try FileManager.default.createDirectory(at: metaInf, withIntermediateDirectories: true)
        let container = """
            <?xml version="1.0" encoding="UTF-8"?>
            <container xmlns="urn:oasis:names:tc:opendocument:xmlns:container" version="1.0">
              <rootfiles><rootfile full-path="../\(outsideOPF.lastPathComponent)" media-type="application/oebps-package+xml"/></rootfiles>
            </container>
            """
        try Data(container.utf8).write(to: metaInf.appendingPathComponent("container.xml"))

        XCTAssertThrowsError(try EPUBParser().parsePackage(at: root))
    }

    func testParsePackageRejectsSpineItemOutsideExtractedRoot() throws {
        let outsideCh = temporaryDirectory.appendingPathComponent("outside-\(UUID().uuidString).xhtml")
        try Data("<html xmlns=\"http://www.w3.org/1999/xhtml\"><body><p>Outside</p></body></html>".utf8)
            .write(to: outsideCh)
        let root = try makeEPUBRoot(
            opfPath: "OPS/content.opf",
            opf: """
                <package xmlns="http://www.idpf.org/opf" version="3.0">
                  <metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:title>Traversal</dc:title></metadata>
                  <manifest>
                    <item id="esc" href="../../\(outsideCh.lastPathComponent)" media-type="application/xhtml+xml"/>
                  </manifest>
                  <spine><itemref idref="esc"/></spine>
                </package>
                """,
            files: []
        )

        XCTAssertThrowsError(try EPUBParser().parsePackage(at: root))
    }

    func testParsePackageAllowsSiblingDirectoryInsideExtractedRoot() throws {
        let root = try makeEPUBRoot(
            opfPath: "OPS/content.opf",
            opf: """
                <package xmlns="http://www.idpf.org/opf" version="3.0">
                  <metadata xmlns:dc="http://purl.org/dc/elements/1.1/"><dc:title>Sibling</dc:title></metadata>
                  <manifest>
                    <item id="ch1" href="../Text/chapter1.xhtml" media-type="application/xhtml+xml"/>
                  </manifest>
                  <spine><itemref idref="ch1"/></spine>
                </package>
                """,
            files: ["Text/chapter1.xhtml"]
        )

        let pkg = try EPUBParser().parsePackage(at: root)
        XCTAssertEqual(pkg.spineURLs.count, 1)
        XCTAssertEqual(pkg.spineURLs[0].lastPathComponent, "chapter1.xhtml")
    }
}
