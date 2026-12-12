import Foundation

/// Selectable flowing reader engine for side-by-side architecture evaluation.
/// Configured in Settings (General tab) or overridden via `HONEYCRISP_FLOW_ENGINE`.
enum FlowEngineKind: String, CaseIterable, Codable, Sendable {
    case chapterHost = "chapterhost"
    case flowSurface = "flowsurface"
    case windowedDOM = "windoweddom"
    case singleChapter = "singlechapter"

    static let environmentKey = "HONEYCRISP_FLOW_ENGINE"

    var label: String {
        switch self {
        case .chapterHost:
            return "Windowed Iframes (ChapterHost)"
        case .flowSurface:
            return "Merged Document (Legacy Flow)"
        case .windowedDOM:
            return "Windowed Sections (Option C)"
        case .singleChapter:
            return "Single Chapter (Option A)"
        }
    }

    var subtitle: String {
        switch self {
        case .chapterHost:
            return "Up to 5 isolated chapter iframes in a scrolling shell with seamless chapter seams."
        case .flowSurface:
            return "Entire book concatenated into one HTML document with harvested styles."
        case .windowedDOM:
            return "Single DOM with 3-5 mounted chapter sections, seamless seams, and no iframes."
        case .singleChapter:
            return "One top-level chapter at a time (Calibre style) with continuous overscroll handoff."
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
        if environment[ChapterHostFlag.legacyEnvironmentKey] == "1" {
            return .flowSurface
        }
        return nil
    }

    /// Resolves the active flow engine: environment override takes precedence over Settings.
    static func resolved(
        settingsValue: FlowEngineKind,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> FlowEngineKind {
        environmentOverride(environment: environment) ?? settingsValue
    }
}
