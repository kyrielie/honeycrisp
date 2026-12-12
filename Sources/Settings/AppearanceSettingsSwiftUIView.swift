import AppKit
import SwiftUI

/// Appearance tab in Settings: theme management, colors, typography, paragraph
/// formatting, and reading column geometry in native macOS grouped form sections.
struct AppearanceSettingsSwiftUIView: View {
    @ObservedObject private var model: ReaderSettingsObservable

    @MainActor
    init(model: ReaderSettingsObservable? = nil) {
        self.model = model ?? ReaderSettingsObservable()
    }
    @State private var showResetConfirmation = false

    private let swatchColumns: [GridItem] = [
        GridItem(.adaptive(minimum: 84, maximum: 96), spacing: 10),
    ]

    var body: some View {
        Form {
            previewAndThemesSection
            colorsSection
            typographySection
            paragraphSection
            layoutSection
            resetSection
        }
        .formStyle(.grouped)
        .confirmationDialog(
            "Reset appearance to defaults?",
            isPresented: $showResetConfirmation,
            titleVisibility: .visible
        ) {
            Button("Reset Appearance", role: .destructive) {
                model.settings.resetReaderToDefaults()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Restores default themes, typography, margins, and code font settings.")
        }
    }

    // MARK: - Sections

    private var previewAndThemesSection: some View {
        Section("Appearance & Themes") {
            Picker("Window appearance", selection: $model.appearanceMode) {
                ForEach(AppearanceMode.allCases, id: \.self) { mode in
                    Text(mode.displayName).tag(mode)
                }
            }
            .pickerStyle(.segmented)

            AppearancePreviewCard(theme: model.currentTheme)

            LazyVGrid(columns: swatchColumns, alignment: .leading, spacing: 10) {
                ForEach(model.themes) { theme in
                    SettingsThemeSwatchTile(
                        theme: theme,
                        isSelected: theme.id == model.currentThemeID,
                        onSelect: { model.currentThemeID = theme.id }
                    )
                }
            }
            .padding(.vertical, 4)

            themeActionBar
        }
    }

    private var themeActionBar: some View {
        HStack(spacing: 8) {
            Button("New") { model.addNewTheme() }
            Button("Duplicate") { model.duplicateCurrentTheme() }
            Button("Delete") { model.deleteCurrentTheme() }
                .disabled(model.currentTheme.isDefault || model.themes.count <= 1)
            Spacer()
            Button("Import...") { model.importTheme() }
            Button("Export...") { model.exportCurrentTheme() }
        }
    }

    private var colorsSection: some View {
        Section("Selected Theme Colors") {
            TextField(
                "Theme name",
                text: Binding(
                    get: { model.currentTheme.name },
                    set: { newValue in
                        let trimmed = String(newValue.prefix(80))
                        model.updateCurrentTheme { $0.name = trimmed }
                    }
                )
            )

            Toggle("Custom toolbar / UI color", isOn: $model.hasCustomToolbarColor)

            colorRow(title: "Light mode", isDark: false)
            colorRow(title: "Dark mode", isDark: true)

            if model.hasCustomToolbarColor {
                HStack {
                    Text("Match toolbar to page background for a seamless borderless look.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Spacer()
                    Button("Match Page Background") {
                        model.matchToolbarToBackground()
                    }
                }
            }
        }
    }

    private func colorRow(title: String, isDark: Bool) -> some View {
        let colors = isDark ? model.currentTheme.dark : model.currentTheme.light
        let ratio = ReaderContrast.ratio(colors.background, colors.text)
        let bg = isDark ? darkColorBinding(\.background) : lightColorBinding(\.background)
        let textColor = isDark ? darkColorBinding(\.text) : lightColorBinding(\.text)
        let linkColor = isDark ? darkColorBinding(\.link) : lightColorBinding(\.link)
        let toolbarColor = isDark ? darkToolbarBinding : lightToolbarBinding
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 12) {
                Text(title)
                    .frame(width: 76, alignment: .leading)
                ColorPicker("Page", selection: bg, supportsOpacity: false)
                ColorPicker("Text", selection: textColor, supportsOpacity: false)
                ColorPicker("Link", selection: linkColor, supportsOpacity: false)
                if model.hasCustomToolbarColor {
                    ColorPicker("Toolbar", selection: toolbarColor, supportsOpacity: false)
                }
            }
            if ratio < ReaderContrast.minimumTextRatio {
                Text(String(format: "Low contrast (%.1f:1). Recommended minimum is 4.5:1.", ratio))
                    .font(.caption)
                    .foregroundColor(.orange)
            }
        }
    }

    private var typographySection: some View {
        Section("Typography") {
            HStack {
                fontPresetPicker
                Button("Choose Font...") {
                    SystemFontPickerCoordinator.shared.present(
                        currentFontName: model.settings.customFontName
                    ) { fontName, cssStack in
                        model.settings.customFontName = fontName
                        model.fontFamily = cssStack
                    }
                }
            }

            SettingsSliderRow(
                title: "Font size",
                valueText: "\(model.fontSizePercent)%",
                value: Binding(
                    get: { Double(model.fontSizePercent) },
                    set: { model.fontSizePercent = Int($0.rounded()) }
                ),
                range: 50...300,
                step: 5
            )

            SettingsSliderRow(
                title: "Line height",
                valueText: SettingsValueFormat.lineHeight(model.lineHeight),
                value: $model.lineHeight,
                range: 1.0...2.4,
                step: 0.1
            )

            Picker("Bold weight", selection: $model.boldWeight) {
                ForEach(ThemeBoldWeight.allCases, id: \.self) { weight in
                    Text(boldWeightLabel(weight)).tag(weight)
                }
            }
            .pickerStyle(.segmented)

            Toggle("Use theme font for code blocks", isOn: $model.useThemeFontForCode)
        }
    }

    private var fontPresetPicker: some View {
        let isPreset = FontPresets.all.contains { $0.cssStack == model.fontFamily }
        let customLabel = ReaderSettingsObservable.previewFontName(for: model.fontFamily)
        return Picker("Font family", selection: $model.fontFamily) {
            ForEach(FontPresets.all) { preset in
                Text(preset.label).tag(preset.cssStack)
            }
            if !isPreset {
                Text(customLabel.isEmpty ? "Custom" : "Custom (\(customLabel))")
                    .tag(model.fontFamily)
            }
        }
    }

    private var paragraphSection: some View {
        Section("Paragraphs") {
            Picker("Text alignment", selection: $model.textAlignment) {
                ForEach(ThemeTextAlignment.allCases, id: \.self) { alignment in
                    Text(alignment.label).tag(alignment)
                }
            }

            SettingsSliderRow(
                title: "Paragraph spacing",
                valueText: SettingsValueFormat.em(model.paragraphSpacing),
                value: $model.paragraphSpacing,
                range: 0.0...3.0,
                step: 0.1
            )

            Toggle("Override book paragraph indent", isOn: $model.isCustomParagraphIndentEnabled)

            if model.isCustomParagraphIndentEnabled {
                SettingsSliderRow(
                    title: "Paragraph indent",
                    valueText: SettingsValueFormat.em(model.paragraphIndentSliderValue),
                    value: $model.paragraphIndentSliderValue,
                    range: 0.0...3.0,
                    step: 0.25
                )
            }

            Toggle("Hyphenate text", isOn: $model.hyphenate)
        }
    }

    private var layoutSection: some View {
        Section("Margins & Column Width") {
            SettingsSliderRow(
                title: "Maximum text width",
                valueText: SettingsValueFormat.px(Double(model.maxWidth)),
                value: Binding(
                    get: { Double(model.maxWidth) },
                    set: { model.maxWidth = Int($0.rounded()) }
                ),
                range: 320...1400,
                step: 20
            )

            SettingsSliderRow(
                title: "Horizontal margin",
                valueText: SettingsValueFormat.px(Double(model.paddingH)),
                value: Binding(
                    get: { Double(model.paddingH) },
                    set: { model.paddingH = Int($0.rounded()) }
                ),
                range: 0...120,
                step: 4
            )

            SettingsSliderRow(
                title: "Vertical margin (paginated)",
                valueText: SettingsValueFormat.px(Double(model.paddingV)),
                value: Binding(
                    get: { Double(model.paddingV) },
                    set: { model.paddingV = Int($0.rounded()) }
                ),
                range: 0...120,
                step: 4
            )
        }
    }

    private var resetSection: some View {
        Section {
            HStack {
                Text("Restore default themes and typography")
                    .foregroundColor(.secondary)
                Spacer()
                Button("Reset to Defaults...") {
                    showResetConfirmation = true
                }
                .disabled(!model.isReaderCustomized)
            }
        }
    }

}

extension AppearanceSettingsSwiftUIView {
    // MARK: - Helpers

    private func lightColorBinding(_ keyPath: WritableKeyPath<ThemeColorSet, String>) -> Binding<Color> {
        Binding(
            get: { ReaderSettingsObservable.swiftUIColor(fromCSS: model.currentTheme.light[keyPath: keyPath]) },
            set: { newColor in
                let hex = ReaderSettingsObservable.cssHex(from: newColor)
                model.updateCurrentTheme { $0.light[keyPath: keyPath] = hex }
            }
        )
    }

    private func darkColorBinding(_ keyPath: WritableKeyPath<ThemeColorSet, String>) -> Binding<Color> {
        Binding(
            get: { ReaderSettingsObservable.swiftUIColor(fromCSS: model.currentTheme.dark[keyPath: keyPath]) },
            set: { newColor in
                let hex = ReaderSettingsObservable.cssHex(from: newColor)
                model.updateCurrentTheme { $0.dark[keyPath: keyPath] = hex }
            }
        )
    }

    private var lightToolbarBinding: Binding<Color> {
        Binding(
            get: {
                let hex = model.currentTheme.light.toolbar ?? model.currentTheme.light.background
                return ReaderSettingsObservable.swiftUIColor(fromCSS: hex)
            },
            set: { newColor in
                let hex = ReaderSettingsObservable.cssHex(from: newColor)
                model.updateCurrentTheme { $0.light.toolbar = hex }
            }
        )
    }

    private var darkToolbarBinding: Binding<Color> {
        Binding(
            get: {
                let hex = model.currentTheme.dark.toolbar ?? model.currentTheme.dark.background
                return ReaderSettingsObservable.swiftUIColor(fromCSS: hex)
            },
            set: { newColor in
                let hex = ReaderSettingsObservable.cssHex(from: newColor)
                model.updateCurrentTheme { $0.dark.toolbar = hex }
            }
        )
    }

    private func boldWeightLabel(_ weight: ThemeBoldWeight) -> String {
        switch weight {
        case .book: return "Book"
        case .normal: return "Normal"
        case .medium: return "Medium"
        case .bold: return "Bold"
        }
    }
}
