import AVFoundation
import SwiftUI

/// Reading tab in Settings: Auto-Scroll, Paging, and Text-to-Speech.
struct ReadingSettingsSwiftUIView: View {
    @StateObject private var model = ReaderSettingsObservable()
    private let voices: [AVSpeechSynthesisVoice] = AVSpeechSynthesisVoice.speechVoices()
        .sorted { lhs, rhs in
            if lhs.language == rhs.language {
                return lhs.name < rhs.name
            }
            return lhs.language < rhs.language
        }

    var body: some View {
        Form {
            navigationSection
            autoScrollSection
            speechSection
        }
        .formStyle(.grouped)
    }

    private var navigationSection: some View {
        Section("Navigation") {
            Toggle("Spacebar advances page", isOn: $model.spacebarAdvancesPage)
        }
    }

    private var autoScrollSection: some View {
        Section("Auto-Scroll") {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Scroll speed")
                    Spacer()
                    Text("\(Int(model.autoScrollSpeed.rounded())) pt/s")
                        .foregroundColor(.secondary)
                        .monospacedDigit()
                }
                Slider(value: $model.autoScrollSpeed, in: 10...400, step: 5)
            }

            Toggle("Adjust speed with page keys while auto-scrolling", isOn: $model.adjustScrollSpeedWhilePaging)
        }
    }

    private var hasUnavailableSavedVoice: Bool {
        let saved = model.speechVoiceIdentifier
        return !saved.isEmpty && !voices.contains { $0.identifier == saved }
    }

    private var speechSection: some View {
        Section("Text-to-Speech") {
            Picker("Voice", selection: $model.speechVoiceIdentifier) {
                Text("System Default").tag("")
                if hasUnavailableSavedVoice {
                    Text("Unavailable Voice").tag(model.speechVoiceIdentifier)
                }
                Divider()
                ForEach(voices, id: \.identifier) { voice in
                    Text("\(voice.name) (\(voice.language))").tag(voice.identifier)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Speaking rate")
                    Spacer()
                    Text(String(format: "%.2fx", model.speechRate / Double(AVSpeechUtteranceDefaultSpeechRate)))
                        .foregroundColor(.secondary)
                        .monospacedDigit()
                }
                Slider(
                    value: $model.speechRate,
                    in: Double(AVSpeechUtteranceMinimumSpeechRate)...Double(AVSpeechUtteranceMaximumSpeechRate)
                )
            }

            Toggle("Highlight spoken sentence", isOn: $model.speechHighlight)
            Toggle("Highlight spoken word", isOn: $model.speechHighlightWord)
                .disabled(!model.speechHighlight)
            Toggle("Follow spoken text automatically", isOn: $model.speechFollow)
        }
    }
}
