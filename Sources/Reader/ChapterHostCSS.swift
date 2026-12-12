import Foundation

/// CSS for chapters served by `EPUBResourceSchemeHandler` (roadmap M3, contract C4). The book's own
/// stylesheets stay in the document; these two pieces come after them in source order:
///
/// - `stylesheet` is static, served as the `__app/reader.css` app resource and linked by `ServedChapter`.
/// - `userBlock(_:)` depends on settings, is inlined by `ServedChapter` as `<style id="honeycrisp-user">`
///   and is the only text a cosmetic patch has to replace.
///
/// Cascade design (proven by `ChapterHostCascadeTests`, not assumed):
/// - Reset rules sit in `@layer app-reset`, so any unlayered book rule beats them.
/// - Properties the user owns (font family, base size, text and background color, line height, link
///   color, width and margins, image containment, code font) use `!important`; descendants inherit them.
/// - Optional properties (alignment, hyphenation, paragraph spacing, bold weight) use bare element
///   selectors without `!important`: a book class or inline style wins, a plain book element rule
///   loses on source order. Paragraph indent uses `!important` when explicitly set (or when
///   `removeParagraphIndents` is enabled with book-default indent) so user indent overrides Calibre
///   and publisher `<p class="...">` rules while keeping `Book Default` untouched.
/// - Never touched: italics, bold on classes, small caps, underline, `white-space`, `display`,
///   direction, list styles, centered text.
enum ChapterHostCSS {
    static let stylesheet = """
        @layer app-reset {
            html { box-sizing: border-box; }
            *, *::before, *::after { box-sizing: inherit; }
            img, svg, video { height: auto; }
            pre { max-width: 100%; overflow-x: auto; }
            table { max-width: 100%; }
        }

        html {
            background-color: var(--reader-bg) !important;
            font-size: var(--reader-font-size) !important;
        }

        body {
            font-family: var(--reader-font-family) !important;
            color: var(--reader-text) !important;
            font-size: 1.1rem !important;
            line-height: var(--reader-line-height) !important;
            max-width: var(--reader-max-width) !important;
            margin: 0 auto !important;
            padding: 28px var(--reader-padding-h) 48px !important;
        }

        *, *::before, *::after {
            font-family: inherit !important;
            color: inherit !important;
            background-color: transparent !important;
            line-height: inherit !important;
        }

        a { color: var(--reader-link) !important; pointer-events: var(--reader-link-pointer-events); }
        code, pre { font-family: var(--reader-code-font-family) !important; }
        img, svg, video { max-width: 100% !important; }

        p { margin-block: 0 var(--reader-paragraph-spacing); }
        b, strong { font-weight: var(--reader-bold-weight); }

        body[class] {
            margin-left: auto !important;
            margin-right: auto !important;
        }
        .summary, blockquote, .notes {
            margin: 1em 0;
            padding: 0.4em 0 0.4em 1em;
            border-left: 3px solid var(--reader-link);
            background-color: transparent !important;
        }
        mark.ql-hit, mark.epub-search-hit {
            background-color: var(--reader-hit-bg) !important;
            color: var(--reader-hit-text) !important;
            border-radius: 2px;
        }
        mark.ql-hit.ql-active, mark.epub-search-hit.active {
            background-color: var(--reader-hit-active-bg) !important;
            color: var(--reader-hit-active-text) !important;
        }
        #hc-speech-hl, #hc-speech-overlay {
            position: absolute !important;
            left: 0 !important;
            top: 0 !important;
            width: 0 !important;
            height: 0 !important;
            max-width: none !important;
            pointer-events: none !important;
            overflow: visible !important;
            z-index: 2147483640 !important;
        }
        .hc-sp-s, .epub-speech-sentence {
            position: absolute !important;
            background-color: var(--reader-speech-bg) !important;
            border-radius: 3px !important;
            pointer-events: none !important;
        }
        .hc-sp-w, .epub-speech-word {
            position: absolute !important;
            background-color: var(--reader-speech-word-bg) !important;
            border-radius: 3px !important;
            pointer-events: none !important;
        }
        p.ql-spacer, div.ql-spacer {
            margin: 0 !important;
            padding: 0 !important;
            height: 0 !important;
            min-height: 0 !important;
            border: 0 !important;
            overflow: hidden !important;
        }
        """

    /// Variables for every setting, plus the optional rules that exist only while the setting is on.
    /// `EPUBParser.readerVarsCSS` stays the single definition of the variables.
    /// Conditional AO3 preface card and title-page styling (emitted only when `styleAO3Preface` is on).
    static let ao3PrefaceCSS = """
        #preface.ao3-preface-card {
            display: block;
            margin: 0 0 2em 0;
            padding: 1.25em 1.25em 0.8em;
            border: 1px solid color-mix(in srgb, var(--reader-text) 20%, transparent);
            border-radius: 6px;
            box-shadow: 1px 1px 4px rgba(0, 0, 0, 0.08);
            background-color: color-mix(in srgb, var(--reader-text) 5%, var(--reader-bg)) !important;
            font-size: 0.95em;
            line-height: 1.5;
        }
        #preface.ao3-preface-card .message {
            margin: 0 0 1em 0;
            padding-bottom: 0.75em;
            border-bottom: 1px solid color-mix(in srgb, var(--reader-text) 20%, transparent);
        }
        #preface.ao3-preface-card dl.tags { display: block; margin: 0; line-height: 1.5; }
        #preface.ao3-preface-card dt { font-weight: 700; display: inline; margin-right: 0.35em; }
        #preface.ao3-preface-card dd { display: inline; margin: 0 1em 0 0; }
        #preface.ao3-preface-card dt.wide { display: block; margin-top: 0.7em; margin-bottom: 0.15em; }
        #preface.ao3-preface-card dd.wide { display: block; margin: 0 0 0.7em 0; }
        .ao3-title-page { margin: 2em auto; max-width: 44em; padding: 0 0.5em; }
        .ao3-title-page .ao3-work-title {
            font-size: 2em;
            font-weight: 600;
            line-height: 1.2;
            text-align: center;
            margin: 0.5em 0 0.25em;
        }
        .ao3-title-page .ao3-work-byline {
            font-size: 1.15em;
            font-weight: 700;
            text-align: center;
            margin: 0 0 1em;
        }
        .ao3-title-page .ao3-title-divider {
            height: 1px;
            margin: 1.25em auto;
            width: 40%;
            background-color: color-mix(in srgb, var(--reader-text) 25%, transparent) !important;
        }
        .ao3-title-page .ao3-section-heading { font-size: 1.05em; font-weight: 700; margin: 1em 0 0.4em; }
        """

    static func userBlock(
        _ cosmetics: ReaderCosmeticSettings,
        hideImages: Bool = false,
        styleAO3Preface: Bool = false,
        removeParagraphIndents: Bool = false
    ) -> String {
        var css = ReaderStyles.readerVarsCSS(cosmetics)
        if cosmetics.textAlignment != .book {
            css += "\np { text-align: var(--reader-text-align); }"
        }
        // Same condition as `--reader-hyphens: auto` in `readerVarsCSS`.
        if cosmetics.hyphenate, EPUBParser.sanitizedLanguageTag(cosmetics.language) != nil {
            css += "\np { hyphens: var(--reader-hyphens); -webkit-hyphens: var(--reader-hyphens); }"
        }
        if cosmetics.paragraphIndent != nil {
            css += "\np { text-indent: var(--reader-paragraph-indent) !important; }"
        } else if removeParagraphIndents {
            css += "\np { text-indent: 0 !important; }"
        }
        let imageCSS = ReaderStyles.imageVisibilityCSS(hideImages: hideImages)
        if !imageCSS.isEmpty {
            css += "\n" + imageCSS
        }
        if styleAO3Preface {
            css += "\n" + ao3PrefaceCSS
        }
        return css
    }

    /// Paged presentation (roadmap M4, contract C4/C8): the column CSS of `ReaderStyles.paginatedColumnCSS`, appended to
    /// the user block so it follows the linked stylesheet in source order and wins its equal-importance rules (V7).
    /// Only vertical body padding is zeroed so `paginatedColumnCSS`'s horizontal reading margins on `body` stay intact.
    static func pagedBlock(columnCSS: String) -> String {
        columnCSS + """

            body { padding-top: 0 !important; padding-bottom: 0 !important; }
            html { visibility: hidden; }
            """
    }

    /// Client-world script for a paged chapter: the shared pager (`PaginationJS`, unchanged), `qlSetup`, the
    /// restore statement and the reveal. Numbers only reach it (`RestorePosition.bootstrapJS` writes integers and
    /// clamped doubles), nothing from a book (contract C6).
    ///
    /// The script is injected at document end, which can be before the linked stylesheets have applied. Setup,
    /// restore and reveal therefore run once the page has finished loading (at once if it already has): a column
    /// count taken earlier is too small, and the restore would land short of the intended column.
    static func pagerBootstrap(cols: ColsPerScreen, restore: RestorePosition) -> String {
        PaginationJS.script + "\n(function () {\nfunction start() {\nwindow.qlSetup(\(cols.rawValue));\n" + restore.bootstrapJS
            + "\ndocument.documentElement.style.visibility = 'visible';\n}\n"
            + "if (document.readyState === 'complete') { start(); } else { window.addEventListener('load', start, { once: true }); }\n})();\n"
    }
}

/// Everything `EPUBParser.paginatedColumnCSS` needs, as the reader computes it from the web view and settings.
struct ChapterHostPagedGeometry: Equatable {
    var viewportWidth: CGFloat
    var viewportHeight: CGFloat
    var colsPerScreen: ColsPerScreen
    var paddingH: CGFloat
    var paddingV: CGFloat
    var maxWidth: CGFloat

    var columnCSS: String {
        ReaderStyles.paginatedColumnCSS(
            viewportWidth: viewportWidth, viewportHeight: viewportHeight, colsPerScreen: colsPerScreen,
            marginH: paddingH, marginV: paddingV, maxWidth: maxWidth)
    }
}
