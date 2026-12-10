import AppKit
import SwiftUI

/// Live preview card showing the active theme's effective colors, font, size,
/// line height, alignment, and paragraph indent.
struct AppearancePreviewCard: View {
    @Environment(\.colorScheme) private var colorScheme
    let theme: Theme

    var body: some View {
        let colors = colorScheme == .dark ? theme.dark : theme.light
        let bg = ReaderSettingsObservable.swiftUIColor(fromCSS: colors.background)
        let fg = ReaderSettingsObservable.swiftUIColor(fromCSS: colors.text)
        let link = ReaderSettingsObservable.swiftUIColor(fromCSS: colors.link)
        let previewPointSize = max(11, min(22, 14.0 * Double(theme.fontSizePercent) / 100.0))
        let indentPrefix = theme.paragraphIndent.map { $0 > 0 ? String(repeating: "\u{2003}", count: max(1, Int($0.rounded()))) : "" } ?? ""

        VStack(alignment: .leading, spacing: max(4, theme.paragraphSpacing * 8)) {
            Text("\(indentPrefix)The orchard lay quiet under the late autumn sky, rows of apples catching the low sun.")
                .foregroundColor(fg)
            HStack(spacing: 4) {
                Text("\(indentPrefix)Read more in")
                    .foregroundColor(fg)
                Text("Chapter Two")
                    .foregroundColor(link)
                    .underline()
            }
        }
        .font(previewFont(size: previewPointSize))
        .lineSpacing(max(0, (theme.lineHeight - 1.2) * previewPointSize))
        .multilineTextAlignment(swiftUIAlignment)
        .frame(maxWidth: .infinity, alignment: frameAlignment)
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(bg)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(Color(nsColor: .separatorColor), lineWidth: 1)
        )
    }

    private func previewFont(size: CGFloat) -> Font {
        let family = ReaderSettingsObservable.previewFontName(for: theme.fontFamily)
        if !family.isEmpty, NSFont(name: family, size: size) != nil {
            return .custom(family, size: size)
        }
        return .system(size: size)
    }

    private var swiftUIAlignment: TextAlignment {
        switch theme.textAlignment {
        case .center: return .center
        case .right: return .trailing
        case .book, .left, .justify: return .leading
        }
    }

    private var frameAlignment: Alignment {
        switch theme.textAlignment {
        case .center: return .center
        case .right: return .trailing
        case .book, .left, .justify: return .leading
        }
    }
}

/// Reusable slider row with title and monospaced formatted value readout.
struct SettingsSliderRow: View {
    let title: String
    let valueText: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                Spacer()
                Text(valueText)
                    .foregroundColor(.secondary)
                    .monospacedDigit()
            }
            Slider(value: $value, in: range, step: step)
        }
    }
}

/// Diagonal light/dark theme swatch tile for the Appearance settings grid.
struct SettingsThemeSwatchTile: View {
    let theme: Theme
    let isSelected: Bool
    let onSelect: () -> Void

    var body: some View {
        Button(action: onSelect) {
            VStack(spacing: 4) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(ReaderSettingsObservable.swiftUIColor(fromCSS: theme.light.background))
                    SettingsDiagonalTriangle()
                        .fill(ReaderSettingsObservable.swiftUIColor(fromCSS: theme.dark.background))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    HStack(spacing: 2) {
                        Text("A")
                            .foregroundColor(ReaderSettingsObservable.swiftUIColor(fromCSS: theme.light.text))
                        Text("a")
                            .foregroundColor(ReaderSettingsObservable.swiftUIColor(fromCSS: theme.dark.text))
                    }
                    .font(swatchFont)
                }
                .frame(width: 78, height: 46)
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(
                            isSelected ? Color.accentColor : Color(nsColor: .separatorColor),
                            lineWidth: isSelected ? 2.5 : 1
                        )
                )

                Text(theme.name)
                    .font(.caption)
                    .foregroundColor(.primary)
                    .lineLimit(1)
                    .frame(width: 80)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(theme.name)
    }

    private var swatchFont: Font {
        let name = ReaderSettingsObservable.previewFontName(for: theme.fontFamily)
        if !name.isEmpty, NSFont(name: name, size: 20) != nil {
            return .custom(name, size: 20)
        }
        return .system(size: 20, weight: .medium)
    }
}

private struct SettingsDiagonalTriangle: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

/// Bridge that opens the native macOS `NSFontPanel` and forwards the picked
/// font family back to `SettingsManager`.
@MainActor
final class SystemFontPickerCoordinator: NSObject {
    static let shared = SystemFontPickerCoordinator()
    private var onPick: ((String, String) -> Void)?

    func present(currentFontName: String, onPick: @escaping (String, String) -> Void) {
        self.onPick = onPick
        let manager = NSFontManager.shared
        manager.target = self
        manager.action = #selector(changeFont(_:))
        if !currentFontName.isEmpty, let existing = NSFont(name: currentFontName, size: 16) {
            manager.setSelectedFont(existing, isMultiple: false)
        }
        manager.orderFrontFontPanel(nil)
    }

    @objc func changeFont(_ sender: Any?) {
        let manager = NSFontManager.shared
        let selected = manager.convert(NSFont.systemFont(ofSize: 16))
        let family = selected.familyName ?? selected.fontName
        let cssStack = "'\(family)', sans-serif"
        onPick?(selected.fontName, cssStack)
    }
}
