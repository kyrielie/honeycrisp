import AppKit
import AVFoundation
import Combine
import SwiftUI
import UniformTypeIdentifiers

/// Combine/ObservableObject bridge over `SettingsManager` for macOS 13+ SwiftUI
/// views (popover and Settings panes). Observes `SettingsManager` notifications
/// and bumps `revision` so SwiftUI bindings stay in sync across windows and
/// AppKit/SwiftUI surfaces.
@MainActor
final class ReaderSettingsObservable: ObservableObject {
    let settings: SettingsManager
    @Published private(set) var revision: Int = 0
    private var lastCustomIndent: Double = 1.5
    private var cancellables: Set<AnyCancellable> = []

    init(settings: SettingsManager = .shared) {
        self.settings = settings
        if let indent = settings.paragraphIndent {
            self.lastCustomIndent = indent
        }
        let center = NotificationCenter.default
        let names: [Notification.Name] = [
            SettingsManager.settingsChangedNotification,
            .readerCosmeticSettingsChanged,
            .readerStructuralSettingsChanged,
        ]
        for name in names {
            center.publisher(for: name)
                .receive(on: DispatchQueue.main)
                .sink { [weak self] _ in
                    self?.handleSettingsChanged()
                }
                .store(in: &cancellables)
        }
    }

    private func handleSettingsChanged() {
        if let indent = settings.paragraphIndent {
            lastCustomIndent = indent
        }
        revision &+= 1
    }

    // MARK: - Theme & Appearance

    var appearanceMode: AppearanceMode {
        get { _ = revision; return settings.appearanceMode }
        set { settings.appearanceMode = newValue }
    }

    var themes: [Theme] { _ = revision; return settings.themes }

    var currentThemeID: UUID {
        get { _ = revision; return settings.currentThemeID }
        set { settings.currentThemeID = newValue }
    }

    var currentTheme: Theme { _ = revision; return settings.currentTheme }
    var isReaderCustomized: Bool { _ = revision; return settings.isReaderCustomized }

    // MARK: - Per-Theme Typography & Layout

    var fontFamily: String {
        get { _ = revision; return settings.fontFamily }
        set { settings.fontFamily = newValue }
    }

    var fontSizePercent: Int {
        get { _ = revision; return settings.fontSizePercent }
        set { settings.fontSizePercent = newValue }
    }

    var lineHeight: Double {
        get { _ = revision; return settings.lineHeight }
        set { settings.lineHeight = newValue }
    }

    var paragraphSpacing: Double {
        get { _ = revision; return settings.paragraphSpacing }
        set { settings.paragraphSpacing = newValue }
    }

    var paragraphIndent: Double? {
        get { _ = revision; return settings.paragraphIndent }
        set {
            if let value = newValue { lastCustomIndent = value }
            settings.paragraphIndent = newValue
        }
    }

    var isCustomParagraphIndentEnabled: Bool {
        get { paragraphIndent != nil }
        set { paragraphIndent = newValue ? lastCustomIndent : nil }
    }

    var paragraphIndentSliderValue: Double {
        get { paragraphIndent ?? lastCustomIndent }
        set { lastCustomIndent = newValue; settings.paragraphIndent = newValue }
    }

    var textAlignment: ThemeTextAlignment {
        get { _ = revision; return settings.textAlignment }
        set { settings.textAlignment = newValue }
    }

    var hyphenate: Bool {
        get { _ = revision; return settings.hyphenate }
        set { settings.hyphenate = newValue }
    }

    var boldWeight: ThemeBoldWeight {
        get { _ = revision; return settings.boldWeight }
        set { settings.boldWeight = newValue }
    }

    var maxWidth: Int {
        get { _ = revision; return settings.maxWidth }
        set { settings.maxWidth = newValue }
    }

    var paddingH: Int {
        get { _ = revision; return settings.paddingH }
        set { settings.paddingH = newValue }
    }

    var paddingV: Int {
        get { _ = revision; return settings.paddingV }
        set { settings.paddingV = newValue }
    }

    // MARK: - General & Reading Behavior

    var defaultReadingMode: ReadingMode {
        get { _ = revision; return settings.defaultReadingMode }
        set { settings.defaultReadingMode = newValue }
    }

    var colsPerScreen: ColsPerScreen {
        get { _ = revision; return settings.colsPerScreen }
        set { settings.colsPerScreen = newValue }
    }

    var allowReaderLinkClicks: Bool {
        get { _ = revision; return settings.allowReaderLinkClicks }
        set { settings.allowReaderLinkClicks = newValue }
    }

    var useThemeFontForCode: Bool {
        get { _ = revision; return settings.useThemeFontForCode }
        set { settings.useThemeFontForCode = newValue }
    }

    var newBookOpensIn: NewBookOpensIn {
        get { _ = revision; return settings.newBookOpensIn }
        set { settings.newBookOpensIn = newValue }
    }

    var hideImages: Bool {
        get { _ = revision; return settings.hideImages }
        set { settings.hideImages = newValue }
    }

    var skipCoverWhenOpening: Bool {
        get { _ = revision; return settings.skipCoverWhenOpening }
        set { settings.skipCoverWhenOpening = newValue }
    }

    // MARK: - Auto-Scroll & Speech

    var autoScrollSpeed: Double {
        get { _ = revision; return settings.autoScrollSpeed }
        set { settings.autoScrollSpeed = newValue }
    }

    var adjustScrollSpeedWhilePaging: Bool {
        get { _ = revision; return settings.adjustScrollSpeedWhilePaging }
        set { settings.adjustScrollSpeedWhilePaging = newValue }
    }

    var spacebarAdvancesPage: Bool {
        get { _ = revision; return settings.spacebarAdvancesPage }
        set { settings.spacebarAdvancesPage = newValue }
    }

    var speechVoiceIdentifier: String {
        get { _ = revision; return settings.speechVoiceIdentifier ?? "" }
        set { settings.speechVoiceIdentifier = newValue.isEmpty ? nil : newValue }
    }

    var speechRate: Double {
        get { _ = revision; return Double(settings.speechRate) }
        set { settings.speechRate = Float(newValue) }
    }

    var speechHighlight: Bool {
        get { _ = revision; return settings.speechHighlight }
        set { settings.speechHighlight = newValue }
    }

    var speechHighlightWord: Bool {
        get { _ = revision; return settings.speechHighlightWord }
        set { settings.speechHighlightWord = newValue }
    }

    var speechFollow: Bool {
        get { _ = revision; return settings.speechFollow }
        set { settings.speechFollow = newValue }
    }

    // MARK: - Formatting & AO3

    var formatFirstChapter: Bool {
        get { _ = revision; return settings.formatFirstChapter }
        set { settings.formatFirstChapter = newValue }
    }

    var styleAO3Preface: Bool {
        get { _ = revision; return settings.styleAO3Preface }
        set { settings.styleAO3Preface = newValue }
    }

    var ao3WorkLayoutOrder: AO3WorkLayoutOrder {
        get { _ = revision; return settings.ao3WorkLayoutOrder }
        set { settings.ao3WorkLayoutOrder = newValue }
    }

    var removeParagraphIndents: Bool {
        get { _ = revision; return settings.removeParagraphIndents }
        set { settings.removeParagraphIndents = newValue }
    }

    var collapseSpacerParagraphs: Bool {
        get { _ = revision; return settings.collapseSpacerParagraphs }
        set { settings.collapseSpacerParagraphs = newValue }
    }

}

extension ReaderSettingsObservable {
    // MARK: - Actions & Theme Management

    var hasCustomToolbarColor: Bool {
        get {
            let theme = currentTheme
            return theme.light.toolbar != nil || theme.dark.toolbar != nil
        }
        set {
            updateCurrentTheme { theme in
                if newValue {
                    theme.light.toolbar = theme.light.toolbar ?? theme.light.background
                    theme.dark.toolbar = theme.dark.toolbar ?? theme.dark.background
                } else {
                    theme.light.toolbar = nil
                    theme.dark.toolbar = nil
                }
            }
        }
    }

    func matchToolbarToBackground() {
        updateCurrentTheme { theme in
            theme.light.toolbar = theme.light.background
            theme.dark.toolbar = theme.dark.background
        }
    }

    func switchReadingMode(to mode: ReadingMode) {
        if let frontmost = NSApp.orderedWindows.lazy.compactMap({ $0.contentViewController as? ReaderViewController }).first {
            if frontmost.currentMode != mode {
                frontmost.toggleReadingMode(nil)
            } else if settings.defaultReadingMode != mode {
                settings.defaultReadingMode = mode
            }
        } else if settings.defaultReadingMode != mode {
            settings.defaultReadingMode = mode
        }
    }

    func updateCurrentTheme(_ mutate: (inout Theme) -> Void) {
        var updated = settings.currentTheme
        mutate(&updated)
        settings.updateTheme(updated)
        settings.notifyCosmeticChange()
    }

    func addNewTheme() {
        let base = settings.currentTheme
        let existingNames = Set(settings.themes.map(\.name))
        var candidate = "Custom"
        var index = 2
        while existingNames.contains(candidate) {
            candidate = "Custom \(index)"
            index += 1
        }
        let created = Theme(
            name: candidate,
            light: base.light,
            dark: base.dark,
            fontFamily: base.fontFamily,
            fontSizePercent: base.fontSizePercent,
            lineHeight: base.lineHeight,
            maxWidth: base.maxWidth,
            paddingH: base.paddingH,
            paddingV: base.paddingV,
            textAlignment: base.textAlignment,
            hyphenate: base.hyphenate,
            paragraphSpacing: base.paragraphSpacing,
            paragraphIndent: base.paragraphIndent,
            boldWeight: base.boldWeight
        )
        settings.addTheme(created)
    }

    func duplicateCurrentTheme() {
        let base = settings.currentTheme
        let existingNames = Set(settings.themes.map(\.name))
        var candidate = "\(base.name) Copy"
        var index = 2
        while existingNames.contains(candidate) {
            candidate = "\(base.name) Copy \(index)"
            index += 1
        }
        let copy = Theme(
            name: candidate,
            light: base.light,
            dark: base.dark,
            fontFamily: base.fontFamily,
            fontSizePercent: base.fontSizePercent,
            lineHeight: base.lineHeight,
            maxWidth: base.maxWidth,
            paddingH: base.paddingH,
            paddingV: base.paddingV,
            textAlignment: base.textAlignment,
            hyphenate: base.hyphenate,
            paragraphSpacing: base.paragraphSpacing,
            paragraphIndent: base.paragraphIndent,
            boldWeight: base.boldWeight
        )
        settings.addTheme(copy)
    }

    func deleteCurrentTheme() {
        settings.deleteTheme(settings.currentThemeID)
    }

    func exportCurrentTheme() {
        let theme = settings.currentTheme
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "\(theme.name).\(ThemeFileCodec.fileExtension)"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if let data = try? ThemeExport.encode(theme) {
            try? data.write(to: url, options: .atomic)
        }
    }

    func importTheme() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let data = try? Data(contentsOf: url), let imported = try? ThemeExport.decode(data) else { return }
        settings.addTheme(imported)
    }

    static func swiftUIColor(fromCSS hex: String) -> Color {
        Color(nsColor: SettingsManager.color(fromCSS: hex))
    }

    static func cssHex(from color: Color) -> String {
        SettingsManager.cssHex(from: NSColor(color))
    }

    static func previewFontName(for cssStack: String) -> String {
        cssStack
            .split(separator: ",").first?
            .trimmingCharacters(in: CharacterSet(charactersIn: " '\"")) ?? ""
    }
}
