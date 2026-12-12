import SwiftUI

/// Formatting tab in Settings: AO3 work formatting and whitespace normalization.
struct FormattingSettingsSwiftUIView: View {
    @ObservedObject private var model: ReaderSettingsObservable

    @MainActor
    init(model: ReaderSettingsObservable? = nil) {
        self.model = model ?? ReaderSettingsObservable()
    }

    var body: some View {
        Form {
            ao3Section
            whitespaceSection
        }
        .formStyle(.grouped)
    }

    private var ao3Section: some View {
        Section("AO3 / Fanfiction") {
            Toggle(isOn: $model.formatFirstChapter) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Format for AO3")
                    Text("Removes redundant TOC headings and enlarges AO3 chapter headers across chapters.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }

            Toggle(isOn: $model.styleAO3Preface) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Style AO3 preface card")
                    Text("Renders the AO3 tags and metadata block in a compact bordered card.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }

            Picker("AO3 work layout order", selection: $model.ao3WorkLayoutOrder) {
                ForEach(AO3WorkLayoutOrder.allCases, id: \.self) { order in
                    Text(order.label).tag(order)
                }
            }
            .disabled(!model.styleAO3Preface)
        }
    }

    private var whitespaceSection: some View {
        Section("Paragraph Whitespace") {
            Toggle(isOn: $model.removeParagraphIndents) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Remove publisher and whitespace paragraph indents")
                    Text("Strips leading spaces/tabs and zeroes book CSS text-indent when Paragraph Indent is Book Default.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }

            Toggle(isOn: $model.collapseSpacerParagraphs) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Collapse empty spacer paragraphs")
                    Text("Hides empty <p>&nbsp;</p> or <p><br></p> lines so Paragraph Spacing controls paragraph gaps.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
        }
    }
}
