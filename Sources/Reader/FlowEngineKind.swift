import Foundation

/// Selectable scroll-mode loading engine.
/// Configured in Settings ("Scroll Loading") or overridden via `HONEYCRISP_FLOW_ENGINE`.
/// Paged mode always uses `ChapterDocumentStrategy(.columns)` regardless of this setting.
enum FlowEngineKind: String, CaseIterable, Codable, Sendable {
    case windowedDOM = "windoweddom"
    case flowSurface = "flowsurface"
    case singleChapter = "singlechapter"

    static let environmentKey = "HONEYCRISP_FLOW_ENGINE"

    var label: String {
        switch self {
        case .windowedDOM:
            return "Dynamic (Recommended)"
        case .flowSurface:
            return "Full Book"
        case .singleChapter:
            return "One Chapter at a Time"
        }
    }

    var subtitle: String {
        switch self {
        case .windowedDOM:
            return "Loads nearby chapters seamlessly as you scroll with low memory use."
        case .flowSurface:
            return "Loads the entire book upfront for a native scrollbar; high memory on very large books."
        case .singleChapter:
            return "Loads one chapter at a time with publisher styles intact and seamless overscroll handoff."
        }
    }

    /// Parses an environment override if present and valid.
    static func environmentOverride(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> FlowEngineKind? {
        if let raw = environment[environmentKey]?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
            let kind = FlowEngineKind(rawValue: raw)
        {
            return kind
        }
        return nil
    }

    /// Resolves the active scroll engine: environment override takes precedence over Settings.
    static func resolved(
        settingsValue: FlowEngineKind,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> FlowEngineKind {
        environmentOverride(environment: environment) ?? settingsValue
    }
}
