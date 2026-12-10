import SwiftUI

/// General tab in Settings, using native macOS grouped form sections.
struct GeneralSettingsSwiftUIView: View {
    @StateObject private var model = ReaderSettingsObservable()
    @State private var showResetConfirmation = false

    var body: some View {
        Form {
            openingSection
            contentSection
            resetSection
        }
        .formStyle(.grouped)
        .confirmationDialog(
            "Reset all settings to defaults?",
            isPresented: $showResetConfirmation,
            titleVisibility: .visible
        ) {
            Button("Reset All Settings", role: .destructive) {
                model.settings.resetAllToDefaults()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This restores General, Reading, Formatting, Appearance, and Shortcuts to their default values.")
        }
    }

    private var openingSection: some View {
        Section("Opening Books") {
            Picker("Open new books in", selection: $model.newBookOpensIn) {
                ForEach(NewBookOpensIn.allCases, id: \.self) { option in
                    Text(option.label).tag(option)
                }
            }
            .pickerStyle(.segmented)

            Picker(
                "Default reading mode",
                selection: Binding(
                    get: { model.defaultReadingMode },
                    set: { model.switchReadingMode(to: $0) }
                )
            ) {
                Text("Scroll").tag(ReadingMode.scroll)
                Text("Paginated").tag(ReadingMode.paginated)
            }
            .pickerStyle(.segmented)

            if model.defaultReadingMode == .paginated {
                Picker("Columns per screen", selection: $model.colsPerScreen) {
                    ForEach(ColsPerScreen.allCases, id: \.self) { cols in
                        Text(cols.label).tag(cols)
                    }
                }
                .pickerStyle(.segmented)
            }

            Toggle("Skip cover when opening a new book", isOn: $model.skipCoverWhenOpening)
        }
    }

    private var contentSection: some View {
        Section("Book Content") {
            Toggle("Allow clicking links in books", isOn: $model.allowReaderLinkClicks)
            Toggle("Hide images in books", isOn: $model.hideImages)
        }
    }

    private var resetSection: some View {
        Section("Reset") {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Reset All Settings")
                    Text("Restore every tab, theme typography, and keyboard shortcut to defaults.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                Spacer()
                Button("Reset All...") {
                    showResetConfirmation = true
                }
            }
        }
    }
}
