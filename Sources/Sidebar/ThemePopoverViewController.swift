import AppKit
import SwiftUI

/// Compact reader appearance popover shown from the toolbar Aa / Theme button.
/// Hosts a macOS 13 SwiftUI view bound to `SettingsManager.shared` via
/// `ReaderSettingsObservable`.
final class ThemePopoverViewController: NSViewController {
    private let model = ReaderSettingsObservable()

    override func loadView() {
        let rootView = ReaderAppearancePopoverView(
            model: model,
            onOpenAllSettings: { [weak self] in
                self?.view.window?.performClose(nil)
                SettingsWindowController.shared.showTab("Appearance")
            }
        )
        let hosting = NSHostingController(rootView: rootView)
        addChild(hosting)
        let container = hosting.view
        container.frame = NSRect(x: 0, y: 0, width: 316, height: 500)
        self.view = container
        preferredContentSize = NSSize(width: 316, height: 500)
    }
}

private struct ReaderAppearancePopoverView: View {
    @ObservedObject var model: ReaderSettingsObservable
    let onOpenAllSettings: () -> Void

    private static let quickAlignments: [ThemeTextAlignment] = [.book, .left, .justify]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                appearanceSection
                Divider()
                typographySection
                Divider()
                spacingSection
                Divider()
                readingModeSection
                Divider()
                footerSection
            }
            .padding(14)
        }
        .frame(width: 316)
    }

    private var appearanceSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("Appearance", selection: $model.appearanceMode) {
                ForEach(AppearanceMode.allCases, id: \.self) { mode in
                    Text(mode.displayName).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(model.themes) { theme in
                        ThemePopoverSwatchButton(
                            theme: theme,
                            isSelected: theme.id == model.currentThemeID,
                            onSelect: { model.currentThemeID = theme.id }
                        )
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    private var typographySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Font")
                    .font(.caption)
                    .foregroundColor(.secondary)
                Spacer()
                fontPicker
            }

            HStack(spacing: 8) {
                Button {
                    model.fontSizePercent = max(50, model.fontSizePercent - 5)
                } label: {
                    Image(systemName: "textformat.size.smaller")
                        .frame(width: 24, height: 22)
                }
                .buttonStyle(.bordered)
                .disabled(model.fontSizePercent <= 50)

                Slider(
                    value: Binding(
                        get: { Double(model.fontSizePercent) },
                        set: { model.fontSizePercent = Int($0.rounded()) }
                    ),
                    in: 50...300,
                    step: 5
                )

                Button {
                    model.fontSizePercent = min(300, model.fontSizePercent + 5)
                } label: {
                    Image(systemName: "textformat.size.larger")
                        .frame(width: 24, height: 22)
                }
                .buttonStyle(.bordered)
                .disabled(model.fontSizePercent >= 300)

                Text("\(model.fontSizePercent)%")
                    .font(.caption.monospacedDigit())
                    .foregroundColor(.secondary)
                    .frame(width: 38, alignment: .trailing)
            }
        }
    }

    private var fontPicker: some View {
        let isPreset = FontPresets.all.contains { $0.cssStack == model.fontFamily }
        return Picker("Font", selection: $model.fontFamily) {
            ForEach(FontPresets.all) { preset in
                Text(preset.label).tag(preset.cssStack)
            }
            if !isPreset {
                Text("Custom").tag(model.fontFamily)
            }
        }
        .labelsHidden()
        .frame(width: 190)
    }

    private var spacingSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            PopoverSliderRow(
                title: "Line Height",
                valueText: SettingsValueFormat.lineHeight(model.lineHeight),
                value: $model.lineHeight,
                range: 1.0...2.4,
                step: 0.1
            )

            PopoverSliderRow(
                title: "Paragraph Spacing",
                valueText: SettingsValueFormat.em(model.paragraphSpacing),
                value: $model.paragraphSpacing,
                range: 0.0...2.5,
                step: 0.1
            )

            HStack {
                Text("Alignment")
                    .font(.caption)
                    .foregroundColor(.secondary)
                Spacer()
                Picker("Alignment", selection: alignmentBinding) {
                    ForEach(Self.quickAlignments, id: \.self) { alignment in
                        Text(shortAlignmentLabel(alignment)).tag(alignment)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 185)
            }

            Toggle("Custom Paragraph Indent", isOn: $model.isCustomParagraphIndentEnabled)
                .font(.caption)

            if model.isCustomParagraphIndentEnabled {
                PopoverSliderRow(
                    title: "Indent",
                    valueText: SettingsValueFormat.em(model.paragraphIndentSliderValue),
                    value: $model.paragraphIndentSliderValue,
                    range: 0.0...3.0,
                    step: 0.25
                )
            }
        }
    }

    private var alignmentBinding: Binding<ThemeTextAlignment> {
        Binding(
            get: {
                Self.quickAlignments.contains(model.textAlignment) ? model.textAlignment : .book
            },
            set: { model.textAlignment = $0 }
        )
    }

    private func shortAlignmentLabel(_ alignment: ThemeTextAlignment) -> String {
        switch alignment {
        case .book: return "Book"
        case .left: return "Left"
        case .justify: return "Justify"
        case .center: return "Center"
        case .right: return "Right"
        }
    }

    private var readingModeSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Layout")
                    .font(.caption)
                    .foregroundColor(.secondary)
                Spacer()
                Picker(
                    "Reading Mode",
                    selection: Binding(
                        get: { model.defaultReadingMode },
                        set: { model.switchReadingMode(to: $0) }
                    )
                ) {
                    Text("Scroll").tag(ReadingMode.scroll)
                    Text("Paginated").tag(ReadingMode.paginated)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 185)
            }

            if model.defaultReadingMode == .paginated {
                HStack {
                    Text("Columns")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Spacer()
                    Picker("Columns", selection: $model.colsPerScreen) {
                        Text("1").tag(ColsPerScreen.one)
                        Text("2").tag(ColsPerScreen.two)
                        Text("3").tag(ColsPerScreen.three)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 140)
                }
            }
        }
    }

    private var footerSection: some View {
        HStack {
            Spacer()
            Button("All Appearance Settings...") {
                onOpenAllSettings()
            }
            .buttonStyle(.link)
            .font(.caption)
            Spacer()
        }
    }
}

private struct PopoverSliderRow: View {
    let title: String
    let valueText: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title)
                    .font(.caption)
                    .foregroundColor(.secondary)
                Spacer()
                Text(valueText)
                    .font(.caption.monospacedDigit())
                    .foregroundColor(.secondary)
            }
            Slider(value: $value, in: range, step: step)
                .controlSize(.small)
        }
    }
}

private struct ThemePopoverSwatchButton: View {
    let theme: Theme
    let isSelected: Bool
    let onSelect: () -> Void

    var body: some View {
        Button(action: onSelect) {
            VStack(spacing: 4) {
                ZStack {
                    RoundedRectangle(cornerRadius: 7)
                        .fill(ReaderSettingsObservable.swiftUIColor(fromCSS: theme.light.background))
                    DiagonalHalfTriangle()
                        .fill(ReaderSettingsObservable.swiftUIColor(fromCSS: theme.dark.background))
                        .clipShape(RoundedRectangle(cornerRadius: 7))
                    HStack(spacing: 1) {
                        Text("A")
                            .foregroundColor(ReaderSettingsObservable.swiftUIColor(fromCSS: theme.light.text))
                        Text("a")
                            .foregroundColor(ReaderSettingsObservable.swiftUIColor(fromCSS: theme.dark.text))
                    }
                    .font(previewFont)
                }
                .frame(width: 58, height: 38)
                .overlay(
                    RoundedRectangle(cornerRadius: 7)
                        .stroke(
                            isSelected ? Color.accentColor : Color(nsColor: .separatorColor),
                            lineWidth: isSelected ? 2.5 : 1
                        )
                )

                Text(theme.name)
                    .font(.system(size: 10))
                    .foregroundColor(.primary)
                    .lineLimit(1)
                    .frame(width: 60)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(theme.name)
    }

    private var previewFont: Font {
        let name = ReaderSettingsObservable.previewFontName(for: theme.fontFamily)
        if !name.isEmpty, NSFont(name: name, size: 17) != nil {
            return .custom(name, size: 17)
        }
        return .system(size: 17, weight: .medium)
    }
}

private struct DiagonalHalfTriangle: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}
