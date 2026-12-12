import Foundation
import WebKit

/// Strategy for Modes 1 and 2: single HTML5 document with `<section class="hc-chapter hc-slot">`
/// elements, zero iframes, harvested styles (`harvestStyles = true`), and optional windowing.
enum MergedDocumentStrategy {
    enum MountMode: Equatable, Sendable {
        case windowed
        case all
    }

    static let shellResourcePath = "__app/windowed-flow.html"
    static let sectionPrefix = "__app/section/"
    static let largeBookChapterThreshold = 100
    static let largeBookByteThreshold = 4_000_000

    nonisolated static func isLargeBook(chapterCount: Int, totalBytes: Int) -> Bool {
        chapterCount > largeBookChapterThreshold || totalBytes > largeBookByteThreshold
    }

    nonisolated static func clampCalibratedPxPerByte(_ value: Double) -> Double {
        min(max(value, 0.08), 1.5)
    }

    /// Installs the lazy `/__app/section/{N}.html` provider on `schemeHandler`.
    static func installSectionProvider(
        on schemeHandler: EPUBResourceSchemeHandler,
        package: EPUBPackage,
        spineLookup: [URL: Int],
        options: ChapterTransformOptions,
        cache: PreparedChapterCache
    ) {
        var sectionOpts = options
        sectionOpts.harvestStyles = true
        schemeHandler.appResourceProvider = { key in
            guard key.hasPrefix(Self.sectionPrefix), key.hasSuffix(".html") else { return nil }
            let numStr = String(key.dropFirst(Self.sectionPrefix.count).dropLast(".html".count))
            guard let resource = Int(numStr), package.spineURLs.indices.contains(resource) else { return nil }
            let cacheKey = package.spineURLs[resource].resolvingSymlinksInPath().standardizedFileURL
            if let cached = cache.get(cacheKey) { return cached }
            guard let fragment = try? FlowDocumentBuilder.renderSectionFragment(
                resource: resource,
                package: package,
                spineLookup: spineLookup,
                options: sectionOpts
            ) else { return Data() }
            let wrapped = fragment.direction.map { "<div data-hc-dir=\"\($0)\">\(fragment.innerHTML)</div>" } ?? fragment.innerHTML
            let data = Data(wrapped.utf8)
            cache.set(data, for: cacheKey)
            return data
        }
    }

    struct SlotBuildContext {
        let package: EPUBPackage
        let spineLookup: [URL: Int]
        let options: ChapterTransformOptions
        let viewportHeight: Double
    }

    /// Builds slots for `.windowed` (initial window rendered synchronously) or `.all` (all chapters rendered via `ChapterPipeline.renderAll`).
    nonisolated static func buildSlots(
        mode: MountMode,
        around target: Int,
        context: SlotBuildContext
    ) -> (slots: [WindowedFlowShell.Slot], totalBytes: Int) {
        var sectionOpts = context.options
        sectionOpts.harvestStyles = true
        let byteCounts: [Int] = context.package.spineURLs.map { url in
            (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        }
        let totalBytes = byteCounts.reduce(0, +)
        let slots = (mode == .all)
            ? buildAllSlots(byteCounts: byteCounts, sectionOpts: sectionOpts, context: context)
            : buildWindowedSlots(around: target, byteCounts: byteCounts, sectionOpts: sectionOpts, context: context)
        return (slots, totalBytes)
    }

    private nonisolated static func buildAllSlots(
        byteCounts: [Int],
        sectionOpts: ChapterTransformOptions,
        context: SlotBuildContext
    ) -> [WindowedFlowShell.Slot] {
        let count = context.package.spineURLs.count
        let rendered: [FlowDocumentBuilder.SectionFragment?] = (try? ChapterPipeline.renderAll(count: count) { resource in
            try? FlowDocumentBuilder.renderSectionFragment(
                resource: resource, package: context.package,
                spineLookup: context.spineLookup, options: sectionOpts)
        }) ?? Array(repeating: nil, count: count)

        return context.package.spineURLs.indices.map { resource in
            let frag = rendered[resource]
            let bytes = byteCounts[resource]
            return WindowedFlowShell.Slot(
                resource: resource, byteCount: bytes,
                estimatedHeight: FlowUtilities.estimatedHeight(byteCount: bytes, viewportHeight: context.viewportHeight),
                initialInnerHTML: frag?.innerHTML ?? "", direction: frag?.direction)
        }
    }

    private nonisolated static func buildWindowedSlots(
        around target: Int,
        byteCounts: [Int],
        sectionOpts: ChapterTransformOptions,
        context: SlotBuildContext
    ) -> [WindowedFlowShell.Slot] {
        let initial = Set(FlowUtilities.windowIndices(around: target, count: context.package.spineURLs.count))
        return context.package.spineURLs.indices.map { resource in
            let bytes = byteCounts[resource]
            var initialHTML: String?
            var dir: String?
            if initial.contains(resource),
                let frag = try? FlowDocumentBuilder.renderSectionFragment(
                    resource: resource, package: context.package,
                    spineLookup: context.spineLookup, options: sectionOpts)
            {
                initialHTML = frag.innerHTML
                dir = frag.direction
            }
            return WindowedFlowShell.Slot(
                resource: resource, byteCount: bytes,
                estimatedHeight: FlowUtilities.estimatedHeight(byteCount: bytes, viewportHeight: context.viewportHeight),
                initialInnerHTML: initialHTML, direction: dir)
        }
    }
}
