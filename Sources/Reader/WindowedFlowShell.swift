import Foundation

/// Single-DOM continuous flow shell used by `MergedDocumentStrategy` (Modes 1 and 2):
/// one HTML5 document holding `<section class="hc-chapter hc-slot">` per spine item with zero iframes.
/// Emits zero leading/trailing wrapper newlines inside `<section>` for exact C2 offset parity.
enum WindowedFlowShell {
    static let initialPixelsPerByte = FlowUtilities.initialPixelsPerByte

    struct Slot: Equatable {
        let resource: Int
        let byteCount: Int
        let estimatedHeight: Int
        let initialInnerHTML: String?
        let direction: String?
    }

    struct Restore: Equatable {
        let resource: Int
        let offset: Int?
        let fraction: Double?
    }

    struct RenderOptions {
        let language: String?
        let cosmetics: ReaderCosmeticSettings
        let hideImages: Bool
        let styleAO3Preface: Bool
        let removeParagraphIndents: Bool
        let windowed: Bool

        init(
            language: String?,
            cosmetics: ReaderCosmeticSettings,
            hideImages: Bool,
            styleAO3Preface: Bool,
            removeParagraphIndents: Bool,
            windowed: Bool = true
        ) {
            self.language = language
            self.cosmetics = cosmetics
            self.hideImages = hideImages
            self.styleAO3Preface = styleAO3Preface
            self.removeParagraphIndents = removeParagraphIndents
            self.windowed = windowed
        }
    }

    static func html(
        slots: [Slot],
        options: RenderOptions,
        restore: Restore?
    ) -> String {
        let langAttr = options.language.flatMap { EPUBParser.sanitizedLanguageTag($0) }.map { " lang=\"\($0)\"" } ?? ""
        let sections = slots.sorted { $0.resource < $1.resource }.map { slot -> String in
            let dirAttr = sanitizedDir(slot.direction).map { " dir=\"\($0)\"" } ?? ""
            let baseAttrs = "class=\"hc-chapter hc-slot\" id=\"hc-r\(slot.resource)\" "
                + "data-resource=\"\(slot.resource)\" data-bytes=\"\(max(0, slot.byteCount))\"\(dirAttr)"
            if let html = slot.initialInnerHTML {
                return "<section \(baseAttrs) data-hc-mounted=\"1\">\(html)</section>"
            }
            return "<section \(baseAttrs) style=\"height:\(max(0, slot.estimatedHeight))px\"></section>"
        }.joined(separator: "\n")

        let userCSS = ReaderCSS.userBlock(
            options.cosmetics,
            hideImages: options.hideImages,
            styleAO3Preface: options.styleAO3Preface,
            removeParagraphIndents: options.removeParagraphIndents
        )
        let windowedAttr = " data-hc-windowed=\"\(options.windowed ? "1" : "0")\""

        return """
        <!doctype html>
        <html\(langAttr)>
        <head>
            <meta charset="utf-8">
            <meta name="viewport" content="width=device-width, initial-scale=1">
            <style id="honeycrisp-user">\(userCSS)</style>
            <style>\(ReaderStyles.readerCSS)</style>
            <style>
            html, body { overflow-anchor: none; }
            body[data-hc-restore-resource] { visibility: hidden; }
            section.hc-slot { display: block; }
            section.hc-slot:not([data-hc-mounted]) { overflow: hidden; }
            #hc-speech-hl, #hc-speech-overlay { position: absolute; left: 0; top: 0; pointer-events: none; z-index: 9999; }
            .hc-sp-s { position: absolute; background: var(--reader-speech-bg, rgba(255, 224, 102, 0.35)); border-radius: 3px; }
            .hc-sp-w { position: absolute; background: var(--reader-speech-word-bg, rgba(255, 196, 61, 0.65)); border-radius: 2px; }
            </style>
        </head>
        <body\(windowedAttr)\(restoreAttributes(restore))>
        <div id="content">
        \(sections)
        </div>
        </body>
        </html>
        """
    }

    static func sanitizedDir(_ raw: String?) -> String? {
        guard let lower = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
            lower == "rtl" || lower == "ltr" || lower == "auto"
        else { return nil }
        return lower
    }

    private static func restoreAttributes(_ restore: Restore?) -> String {
        guard let restore else { return "" }
        var result = " data-hc-restore-resource=\"\(restore.resource)\""
        if let offset = restore.offset { result += " data-hc-restore-offset=\"\(max(0, offset))\"" }
        if let fraction = restore.fraction, fraction.isFinite {
            result += " data-hc-restore-fraction=\"\(min(1, max(0, fraction)))\""
        }
        return result
    }
}
