import Foundation
import SwiftSoup

enum AO3WorkLayoutOrder: String, CaseIterable, Equatable {
    case ao3Web
    case titleFirst
    case ao3EPUB

    var label: String {
        switch self {
        case .ao3Web: return "Tags Before Title (AO3 Web Order)"
        case .titleFirst: return "Title First (Title, Tags, Summary)"
        case .ao3EPUB: return "AO3 EPUB Order (Title, Link, Tags, Title)"
        }
    }
}

struct ChapterTransformOptions: Equatable {
    var formatAO3: Bool
    var markSpacers: Bool
    var harvestStyles: Bool
    var removeParagraphIndents: Bool
    var styleAO3Preface: Bool
    var ao3LayoutOrder: AO3WorkLayoutOrder

    init(
        formatAO3: Bool = false,
        markSpacers: Bool = false,
        harvestStyles: Bool = true,
        removeParagraphIndents: Bool = false,
        styleAO3Preface: Bool = false,
        ao3LayoutOrder: AO3WorkLayoutOrder = .ao3Web
    ) {
        self.formatAO3 = formatAO3
        self.markSpacers = markSpacers
        self.harvestStyles = harvestStyles
        self.removeParagraphIndents = removeParagraphIndents
        self.styleAO3Preface = styleAO3Preface
        self.ao3LayoutOrder = ao3LayoutOrder
    }
}

enum ChapterTransforms {
    private static let blankInlineWrappers: Set<String> = [
        "span", "em", "i", "strong", "b", "u", "small", "sub", "sup",
    ]
    private static let indentWhitespace: Set<Character> = [
        " ", "\t", "\u{00A0}", "\u{2002}", "\u{2003}", "\u{3000}",
    ]
    private static let spacerWhitespace = CharacterSet.whitespacesAndNewlines
        .union(CharacterSet(charactersIn: "\u{00A0}\u{200B}\u{FEFF}"))

    static func apply(
        options: ChapterTransformOptions,
        hidePrefaceHeading: Bool,
        to body: Element
    ) throws {
        if options.formatAO3 {
            try applyAO3Formatting(to: body)
        }
        if options.styleAO3Preface {
            try applyAO3PrefaceCard(to: body, order: options.ao3LayoutOrder)
            try replaceAO3TitlePageIfPresent(in: body, order: options.ao3LayoutOrder)
        }
        if options.markSpacers {
            try applySpacerParagraphs(to: body)
        }
        if options.removeParagraphIndents {
            try applyRemoveParagraphIndents(to: body)
        }
        if hidePrefaceHeading {
            try hidePreface(in: body)
        }
    }

    private static func applyAO3Formatting(to body: Element) throws {
        let headings = try body.select("h2")
        for heading in headings {
            guard try heading.classNames().contains("toc-heading") else { continue }
            try heading.attr("hidden", "")
        }

        let bElements = try body.select("b")
        let injection = "font-size:1.5em;font-weight:700;display:block;margin:0.5em 0;"
        for bold in bElements {
            guard try bold.classNames().contains("calibre2") else { continue }
            if bold.hasAttr("style") {
                let existing = try bold.attr("style").trimmingCharacters(in: .whitespacesAndNewlines)
                if existing.isEmpty {
                    try bold.attr("style", injection)
                } else if existing.hasSuffix(";") {
                    try bold.attr("style", existing + injection)
                } else {
                    try bold.attr("style", existing + ";" + injection)
                }
            } else {
                try bold.attr("style", injection)
            }
        }
    }

    private static func applySpacerParagraphs(to body: Element) throws {
        let candidates = try body.select("p, div")
        for element in candidates {
            let tag = element.tagName().lowercased()
            if tag == "div" && element.getChildNodes().isEmpty {
                continue
            }
            guard isBlankSpacerNode(element) else { continue }
            try addSpacerClass(to: element)
        }
    }

    private static func isBlankSpacerNode(_ element: Element) -> Bool {
        for child in element.getChildNodes() {
            if let textNode = child as? TextNode {
                let trimmed = textNode.getWholeText().trimmingCharacters(in: spacerWhitespace)
                if !trimmed.isEmpty { return false }
            } else if let childEl = child as? Element {
                let tag = childEl.tagName().lowercased()
                if tag == "br" {
                    continue
                }
                if blankInlineWrappers.contains(tag) {
                    if !isBlankSpacerNode(childEl) { return false }
                } else {
                    return false
                }
            } else if child is Comment {
                continue
            } else {
                return false
            }
        }
        return true
    }

    private static func addSpacerClass(to element: Element) throws {
        if element.hasAttr("class") {
            let existing = try element.attr("class").trimmingCharacters(in: .whitespaces)
            if existing.isEmpty {
                try element.attr("class", "ql-spacer")
            } else if try !element.classNames().contains("ql-spacer") {
                try element.attr("class", "ql-spacer \(existing)")
            }
        } else {
            try element.attr("class", "ql-spacer")
        }
    }

    /// Strips leading horizontal whitespace used as faked indentation in paragraph-like blocks
    /// (ported from Ambrosia's `stripLeadingIndentWhitespaceDOM`). Leaves blank spacer blocks,
    /// `<pre>`, and `<code>` untouched.
    private static func applyRemoveParagraphIndents(to body: Element) throws {
        let elements = try body.select("p, div, li, h1, h2, h3, h4, h5, h6, blockquote, td, th")
        for element in elements {
            if hasAncestor(element, tags: ["pre", "code"]) { continue }
            if isBlankSpacerNode(element) { continue }
            guard let firstText = leadingTextNode(in: element) else { continue }
            let whole = firstText.getWholeText()
            let trimmed = String(whole.drop(while: { indentWhitespace.contains($0) }))
            if trimmed.count != whole.count {
                firstText.text(trimmed)
            }
        }
    }

    private static func leadingTextNode(in element: Element) -> TextNode? {
        for child in element.getChildNodes() {
            if let textNode = child as? TextNode {
                return textNode
            }
            if let childEl = child as? Element {
                let tag = childEl.tagName().lowercased()
                if blankInlineWrappers.contains(tag) {
                    return leadingTextNode(in: childEl)
                }
                return nil
            }
            if child is Comment { continue }
            return nil
        }
        return nil
    }

    private static func hasAncestor(_ element: Element, tags: Set<String>) -> Bool {
        var current = element.parent()
        while let parent = current {
            if tags.contains(parent.tagName().lowercased()) {
                return true
            }
            current = parent.parent()
        }
        return false
    }

    private static func hidePreface(in body: Element) throws {
        let headings = try body.select("h1, h2, h3, h4, h5, h6")
        for heading in headings {
            guard heading.children().isEmpty else { continue }
            let text = heading.getChildNodes().compactMap { ($0 as? TextNode)?.getWholeText() }.joined()
            if text.range(of: #"^\s*[Pp]reface\s*$"#, options: .regularExpression) != nil {
                try heading.attr("hidden", "")
            }
        }
    }

    private static let wideTagLabels: Set<String> = [
        "fandom", "relationship", "relationships", "character", "characters",
        "additional tags", "freeform", "archive warning", "archive warnings",
        "warning", "warnings", "series", "collections", "collection",
    ]

    /// Styles the AO3 `#preface` metadata block as a Reversi-inspired card (ported from Ambrosia).
    private static func applyAO3PrefaceCard(to body: Element, order: AO3WorkLayoutOrder) throws {
        guard let preface = try body.select("#preface").first(),
            (try preface.select("dl.tags").first()) != nil
        else { return }
        _ = try preface.addClass("ao3-preface-card")

        try reorderAO3Preface(preface, order: order)
        try markWideAO3TagRows(in: preface)
    }

    private static func reorderAO3Preface(_ preface: Element, order: AO3WorkLayoutOrder) throws {
        guard order != .ao3EPUB else { return }
        let title = try extractAO3PrefaceTitle(from: preface)
        let byline = try extractAO3PrefaceBylineHTML(from: preface)
        try removePrefaceHeaderElements(from: preface)
        guard order == .titleFirst else { return }
        let titleText = escapeHTML(title ?? "Work")
        let bylineDiv = (byline?.isEmpty == false) ? "<div class=\"ao3-work-byline\">\(byline!)</div>" : ""
        let titleBlock = "<div class=\"ao3-title-page ao3-title-first-header\">"
            + "<h1 class=\"ao3-work-title\">\(titleText)</h1>"
            + bylineDiv
            + "<div class=\"ao3-title-divider\"></div></div>"
        _ = try preface.before(titleBlock)
    }

    private static func extractAO3PrefaceTitle(from preface: Element) throws -> String? {
        guard let titleEl = try preface.select("h1, h2, h3, p.message b, p.message a").first() else { return nil }
        let text = try titleEl.text().trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    private static func extractAO3PrefaceBylineHTML(from preface: Element) throws -> String? {
        if let bylineEl = try preface.select("div.byline, p.byline").first() {
            return try bylineEl.html()
        }
        guard let msg = try preface.select("p.message").first() else { return nil }
        let html = try msg.html()
        guard let byRange = html.range(of: "by ", options: .caseInsensitive) else { return nil }
        let rest = html[byRange.lowerBound...]
        return rest.components(separatedBy: "<br>").first ?? String(rest)
    }

    private static func markWideAO3TagRows(in preface: Element) throws {
        guard let tags = try preface.select("dl.tags").first() else { return }
        for dt in try tags.select("dt") {
            let label = try dt.text()
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: ":"))
                .lowercased()
            let isWide = wideTagLabels.contains(label) || wideTagLabels.contains(where: { label.hasPrefix($0) })
            guard isWide else { continue }
            _ = try dt.addClass("wide")
            if let next = try dt.nextElementSibling(), next.tagName().lowercased() == "dd" {
                _ = try next.addClass("wide")
            }
        }
    }

    private static func removePrefaceHeaderElements(from preface: Element) throws {
        let selector = "h1, h2, h3, h4, div.byline, p.byline, p.message, p:has(a[href*='archiveofourown.org'])"
        for element in try preface.select(selector) {
            try element.remove()
        }
    }

    /// Replaces Calibre's raw AO3 title page (`#preface` with `h1` + `div.byline` and no `dl.tags`)
    /// with a structured `.ao3-title-page` layout (ported from Ambrosia).
    private static func replaceAO3TitlePageIfPresent(in body: Element, order: AO3WorkLayoutOrder) throws {
        guard let preface = try body.select("#preface").first(),
            let byline = try preface.select("div.byline").first(),
            (try body.select("dl.tags").first()) == nil,
            let titleEl = try preface.select("h1").first()
        else { return }

        let titleText = escapeHTML(try titleEl.text())
        let bylineHTML = try byline.html()
        var summaryHTML: String?
        var notesHTML: String?

        for para in try body.select("p, h2, h3, h4") {
            let text = try para.text().trimmingCharacters(in: .whitespacesAndNewlines)
            if text.caseInsensitiveCompare("Summary") == .orderedSame,
                let next = try para.nextElementSibling(), next.tagName().lowercased() == "blockquote"
            {
                summaryHTML = try next.html()
            } else if text.caseInsensitiveCompare("Notes") == .orderedSame,
                let next = try para.nextElementSibling(), next.tagName().lowercased() == "blockquote"
            {
                notesHTML = try next.html()
            }
        }

        var replacement = "<div class=\"ao3-title-page\">"
        if order != .titleFirst {
            replacement += "<h1 class=\"ao3-work-title\">\(titleText)</h1>"
            replacement += "<div class=\"ao3-work-byline\">\(bylineHTML)</div>"
            if summaryHTML != nil || notesHTML != nil {
                replacement += "<div class=\"ao3-title-divider\"></div>"
            }
        }
        if let summaryHTML {
            replacement += "<div class=\"ao3-work-summary\"><h3 class=\"ao3-section-heading\">Summary</h3>"
            replacement += "<blockquote class=\"userstuff\">\(summaryHTML)</blockquote></div>"
        }
        if let notesHTML {
            replacement += "<div class=\"ao3-work-notes\"><h3 class=\"ao3-section-heading\">Notes</h3>"
            replacement += "<blockquote class=\"userstuff\">\(notesHTML)</blockquote></div>"
        }
        replacement += "</div>"
        try body.html(replacement)
    }

    private static func escapeHTML(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}
