import Foundation

/// Pure state machine for passive macOS trackpad/wheel overscroll chapter handoff
/// in `ChapterDocumentStrategy` (One Chapter at a Time scroll mode).
///
/// Observes scroll-wheel deltas without swallowing events:
/// - Momentum events (`isMomentum == true`) never trigger a chapter turn, so trackpad
///   inertia finishes naturally against the chapter edge.
/// - While fingers are actively pushing past the top or bottom edge (`!isMomentum`),
///   accumulates overscroll delta at the edge and transitions seamlessly once `threshold`
///   is crossed, even if the gesture started slightly before reaching the edge.
/// - Cooldown prevents double-turning across consecutive gestures.
struct FlowOverscrollDetector {
    struct ScrollEdgeState: Equatable {
        var atTop: Bool
        var atBottom: Bool
    }

    enum OverscrollDirection: Equatable {
        case nextChapter
        case previousChapter
    }

    enum GesturePhase: Equatable {
        case began
        case changed
        case ended
        case cancelled
        case none
    }

    let threshold: CGFloat
    let cooldown: TimeInterval
    let legacyWheelThreshold: CGFloat

    private var accumulatedDeltaY: CGFloat = 0
    private var legacyAccumulatedY: CGFloat = 0
    private var lastTriggerTime: TimeInterval?

    init(
        threshold: CGFloat = 22.0,
        cooldown: TimeInterval = 0.65,
        legacyWheelThreshold: CGFloat = 6.0
    ) {
        self.threshold = threshold
        self.cooldown = cooldown
        self.legacyWheelThreshold = legacyWheelThreshold
    }

    mutating func reset() {
        accumulatedDeltaY = 0
        legacyAccumulatedY = 0
    }

    mutating func process(
        deltaY: CGFloat,
        phase: GesturePhase,
        isMomentum: Bool,
        edges: ScrollEdgeState,
        now: TimeInterval
    ) -> OverscrollDirection? {
        if isMomentum {
            accumulatedDeltaY = 0
            return nil
        }

        switch phase {
        case .began:
            accumulatedDeltaY = 0
            return nil

        case .changed:
            if edges.atBottom && deltaY < 0 {
                accumulatedDeltaY = min(0, accumulatedDeltaY) + deltaY
            } else if edges.atTop && deltaY > 0 {
                accumulatedDeltaY = max(0, accumulatedDeltaY) + deltaY
            } else {
                accumulatedDeltaY = 0
                return nil
            }
            return evaluateThreshold(
                accumulated: accumulatedDeltaY,
                limit: threshold,
                edges: edges,
                now: now
            )

        case .ended, .cancelled:
            accumulatedDeltaY = 0
            return nil

        case .none:
            return processLegacyWheel(deltaY: deltaY, edges: edges, now: now)
        }
    }

    private mutating func processLegacyWheel(
        deltaY: CGFloat,
        edges: ScrollEdgeState,
        now: TimeInterval
    ) -> OverscrollDirection? {
        if edges.atBottom && deltaY < 0 {
            legacyAccumulatedY = min(0, legacyAccumulatedY) + deltaY
        } else if edges.atTop && deltaY > 0 {
            legacyAccumulatedY = max(0, legacyAccumulatedY) + deltaY
        } else {
            legacyAccumulatedY = 0
            return nil
        }
        return evaluateThreshold(
            accumulated: legacyAccumulatedY,
            limit: legacyWheelThreshold,
            edges: edges,
            now: now
        )
    }

    private mutating func evaluateThreshold(
        accumulated: CGFloat,
        limit: CGFloat,
        edges: ScrollEdgeState,
        now: TimeInterval
    ) -> OverscrollDirection? {
        if let last = lastTriggerTime, (now - last) < cooldown {
            return nil
        }
        if edges.atBottom && accumulated <= -limit {
            lastTriggerTime = now
            reset()
            return .nextChapter
        }
        if edges.atTop && accumulated >= limit {
            lastTriggerTime = now
            reset()
            return .previousChapter
        }
        return nil
    }
}
