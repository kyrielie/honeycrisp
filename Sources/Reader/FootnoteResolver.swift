import Foundation
import SwiftSoup

/// Pure Swift footnote target resolver (mode-independent, testable without WebKit).
/// Extracts sanitized inner HTML for `#fragment` in `resource` via `ChapterPipeline` so
/// footnote popovers work identically across Dynamic, Full Book, Single Chapter, and Paged modes.
enum FootnoteResolver {
    struct ResolvedFootnote: Equatable, Sendable {
        let resource: Int
        let fragment: String
        let innerHTML: String
        let plainText: String
    }

    nonisolated static func resolve(
        resource: Int,
        fragment: String,
        in package: EPUBPackage,
        options: ChapterTransformOptions = ChapterTransformOptions(harvestStyles: true)
    ) -> ResolvedFootnote? {
        guard !fragment.isEmpty, package.spineURLs.indices.contains(resource) else { return nil }
        let url = package.spineURLs[resource]
        let mediaType = package.spine.indices.contains(resource)
            ? package.manifest[package.spine[resource].manifestID]?.mediaType
            : nil
        guard let sanitized = try? ChapterPipeline.render(
            chapterAt: url,
            mediaType: mediaType,
            resource: resource,
            root: package.rootFolder,
            options: options,
            urlScheme: EPUBResourceSchemeHandler.scheme
        ), !sanitized.isEmpty else { return nil }
        guard let doc = try? SwiftSoup.parseBodyFragment(sanitized),
            let element = try? doc.getElementById(fragment)
        else { return nil }
        let inner = (try? element.html())?.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines) ?? ""
        let text = (try? element.text())?.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines) ?? ""
        guard !inner.isEmpty || !text.isEmpty else { return nil }
        return ResolvedFootnote(resource: resource, fragment: fragment, innerHTML: inner, plainText: text)
    }
}
