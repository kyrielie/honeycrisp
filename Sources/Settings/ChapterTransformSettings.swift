import Foundation

extension ChapterTransformOptions {
    /// Constructs chapter transform options matching the user preferences in SettingsManager.
    static func current(from settings: SettingsManager) -> ChapterTransformOptions {
        ChapterTransformOptions(
            formatAO3: settings.formatFirstChapter,
            markSpacers: settings.collapseSpacerParagraphs,
            removeParagraphIndents: settings.removeParagraphIndents,
            styleAO3Preface: settings.styleAO3Preface,
            ao3LayoutOrder: settings.ao3WorkLayoutOrder
        )
    }
}
