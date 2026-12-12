import CoreGraphics
import Foundation

/// Pure pagination helpers shared by `ChapterDocumentStrategy(.columns)` and `ReaderViewController`.
enum ReaderPaging {
    nonisolated static let fallbackViewport = CGSize(width: 780, height: 920)

    /// Chapter handoff target when turning past a chapter boundary (used by both Paged and Mode 3 scroll).
    nonisolated static func handoff(
        from index: Int,
        forward: Bool,
        count: Int
    ) -> (index: Int, restore: RestorePosition)? {
        guard count > 0, (0..<count).contains(index) else { return nil }
        let target = index + (forward ? 1 : -1)
        guard (0..<count).contains(target) else { return nil }
        return (target, forward ? .start : .end)
    }

    /// Restore for a position read from scroll mode (FRAMEWORK C2): exact character offset in `resource`.
    nonisolated static func restore(
        for position: FlowPosition
    ) -> (resource: Int, restore: RestorePosition) {
        (position.resource, .characterOffset(max(0, position.offset)))
    }

    /// Resolves where a paged load opens from an in-memory `FlowRestore`.
    nonisolated static func pagedTarget(
        for restore: FlowRestore?,
        fallbackIndex: Int,
        count: Int
    ) -> (index: Int, restore: RestorePosition) {
        func clamp(_ index: Int) -> Int { min(max(index, 0), max(0, count - 1)) }
        switch restore {
        case .position(let position)?:
            let result = Self.restore(for: position)
            return (clamp(result.resource), result.restore)
        case .fraction(let resource, let fraction)?:
            return (clamp(resource), .fraction(fraction.isFinite ? fraction : 0))
        case .start?, nil:
            return (clamp(fallbackIndex), .start)
        }
    }

    /// True when following `target` from `current` replaces the document (different chapter/resource).
    nonisolated static func changesDocument(from current: URL?, to target: URL) -> Bool {
        func stripped(_ url: URL) -> String {
            guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url.absoluteString }
            parts.fragment = nil
            return parts.string ?? url.absoluteString
        }
        guard let current else { return true }
        return stripped(current) != stripped(target)
    }

    /// Column geometry derived from viewport size and paging settings.
    nonisolated static func geometry(
        viewport: CGSize,
        cols: ColsPerScreen,
        paddingH: Int,
        paddingV: Int,
        maxWidth: Int
    ) -> FlowPagedGeometry {
        let size = (viewport.width <= 0 || viewport.height <= 0) ? fallbackViewport : viewport
        return FlowPagedGeometry(
            viewportWidth: size.width,
            viewportHeight: size.height,
            colsPerScreen: cols,
            paddingH: CGFloat(max(0, paddingH)),
            paddingV: CGFloat(max(0, paddingV)),
            maxWidth: CGFloat(max(0, maxWidth))
        )
    }

    /// Scroll to paged: opens the active chapter at the exact text offset on the reference line.
    nonisolated static func toPaged(
        from position: FlowPosition?,
        activeIndex: Int,
        count: Int
    ) -> (index: Int, restore: FlowRestore) {
        guard let position else { return (clampedIndex(activeIndex, count: count), .start) }
        let index = clampedIndex(position.resource, count: count)
        return (index, .position(FlowPosition(resource: index, offset: max(0, position.offset))))
    }

    /// Paged to scroll: reopens the paged chapter at the offset of the first text on the page.
    nonisolated static func toScroll(
        index: Int,
        offset: Int?,
        count: Int
    ) -> (index: Int, restore: FlowRestore) {
        let clamped = clampedIndex(index, count: count)
        guard let offset else { return (clamped, .start) }
        return (clamped, .position(FlowPosition(resource: clamped, offset: max(0, offset))))
    }

    private nonisolated static func clampedIndex(_ index: Int, count: Int) -> Int {
        min(max(index, 0), max(0, count - 1))
    }
}
