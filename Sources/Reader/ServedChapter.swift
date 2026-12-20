import Foundation
import SwiftSoup

/// Prepares chapter markup served by `EPUBResourceSchemeHandler` (roadmap M3/M6, contracts C2, C4, C5, C6).
///
/// Decodes bytes with `ChapterDecoder`, parses with `ChapterMarkup`, strips active content across the
/// full document (both `<head>` and `<body>`), applies L2 `ChapterTransforms`, harvests simple publisher
/// CSS rules when `options.harvestStyles` is enabled (removing raw `<style>` and stylesheet `<link>`
/// elements so unharvested rules do not leak), injects the host stylesheet link and inline user style
/// block at the end of `<head>`, sets `lang` on `<html>` when absent, and serializes as HTML5 (`prettyPrint(false)`).
enum ServedChapter {
    /// App resource key (see `EPUBResourceSchemeHandler.appResources`) holding the host stylesheet.
    static let readerStylesheetPath = "__app/reader.css"

    /// Absolute path so it resolves under `honeycrisp-epub://book/` from a chapter at any depth.
    static let readerStylesheetLink = "<link rel=\"stylesheet\" type=\"text/css\" href=\"/\(readerStylesheetPath)\">"

    /// Id of the inline `<style>` that carries the settings-dependent CSS (`ReaderCSS.userBlock`).
    /// A cosmetic patch replaces this one element's text, so conditional rules can appear and disappear
    /// without a reload.
    static let userStyleID = "honeycrisp-user"

    /// Convenience overload for callers and tests without spine/transform context.
    static func prepare(_ data: Data, language: String?, userCSS: String? = nil) -> Data {
        prepare(
            data,
            fileURL: nil,
            rootFolder: nil,
            isFirstSpineItem: false,
            mediaType: nil,
            language: language,
            options: ChapterTransformOptions(harvestStyles: true),
            userCSS: userCSS
        )
    }

    /// Full L2 chapter preparation for `ChapterDocumentStrategy`.
    static func prepare(
        _ data: Data,
        fileURL: URL?,
        rootFolder: URL? = nil,
        isFirstSpineItem: Bool,
        mediaType: String?,
        language: String?,
        options: ChapterTransformOptions = ChapterTransformOptions(harvestStyles: true),
        userCSS: String? = nil
    ) -> Data {
        let decoded = ChapterDecoder.decode(data).text
        let ext = fileURL?.pathExtension ?? "xhtml"
        let preferredSyntax = ChapterMarkup.syntax(mediaType: mediaType, pathExtension: ext)

        let document: Document
        if preferredSyntax == .xml, let xmlDoc = try? ChapterMarkup.parse(decoded, syntax: .xml),
            (try? xmlDoc.select("html").first()) != nil
        {
            document = xmlDoc
        } else if let htmlDoc = try? ChapterMarkup.parse(decoded, syntax: .html) {
            document = htmlDoc
        } else {
            return data
        }

        do {
            try ChapterMarkup.removeActiveContent(in: document)

            if let body = try document.select("body").first() {
                try ChapterTransforms.apply(
                    options: options,
                    hidePrefaceHeading: isFirstSpineItem,
                    to: body
                )
                if options.harvestStyles {
                    try applyHarvestedStyles(in: document, body: body, fileURL: fileURL, rootFolder: rootFolder)
                }
            }

            if let htmlEl = try document.select("html").first() {
                if let language, isSafeLanguage(language),
                    !htmlEl.hasAttr("lang"), !htmlEl.hasAttr("xml:lang")
                {
                    try htmlEl.attr("lang", language)
                }

                let headEl: Element
                if let existingHead = try htmlEl.select("head").first() {
                    headEl = existingHead
                } else {
                    headEl = try htmlEl.prependElement("head")
                }

                try injectStylesheets(into: headEl, userCSS: userCSS)
            }

            _ = document.outputSettings().prettyPrint(pretty: false).syntax(syntax: .html).charset(.utf8)
            let html = try document.outerHtml()
            let output = html.lowercased().hasPrefix("<!doctype") ? html : "<!DOCTYPE html>\n" + html
            return Data(output.utf8)
        } catch {
            return data
        }
    }

    private static func applyHarvestedStyles(
        in document: Document,
        body: Element,
        fileURL: URL?,
        rootFolder: URL?
    ) throws {
        try ChapterStyles.apply(to: document, body: body, chapterURL: fileURL, rootFolder: rootFolder)
        if let headEl = try document.select("head").first() {
            try ChapterStyles.removeStyleElements(in: headEl)
            for link in try headEl.select("link[rel*='stylesheet'], link[rel*='StyleSheet']") {
                try link.remove()
            }
        }
    }

    private static func injectStylesheets(into headEl: Element, userCSS: String?) throws {
        let hasLink = (try headEl.select("link[href='/\(readerStylesheetPath)']").first()) != nil
        if !hasLink {
            let link = try headEl.appendElement("link")
            try link.attr("rel", "stylesheet")
            try link.attr("type", "text/css")
            try link.attr("href", "/\(readerStylesheetPath)")
        }
        if let existingUser = try headEl.select("style#\(userStyleID)").first() {
            try existingUser.remove()
        }
        if let safeCSS = safeUserCSS(userCSS) {
            let style = try headEl.appendElement("style")
            try style.attr("id", userStyleID)
            try style.appendChild(DataNode(Array(safeCSS.utf8), []))
        }
    }

    private static func safeUserCSS(_ css: String?) -> String? {
        guard let css, !css.isEmpty, !css.contains("<"), !css.contains("]]>") else { return nil }
        return css
    }

    private static func isSafeLanguage(_ value: String) -> Bool {
        !value.isEmpty && value.unicodeScalars.allSatisfy {
            ($0.value < 128) && (CharacterSet.alphanumerics.contains($0) || $0 == "-")
        }
    }
}
