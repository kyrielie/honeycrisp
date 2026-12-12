import Foundation

/// Pure state machine for passive macOS trackpad/wheel overscroll chapter handoff
/// in `SingleChapterFlowSurface` (Option A).
///
/// Observes scroll-wheel deltas without swallowing events:
/// - Momentum events (`isMomentum == true`) never trigger a chapter turn, so trackpad
///   inertia finishes naturally against the chapter edge.
/// - A gesture only arms if it begins while already resting at the top or bottom edge,
///   preventing accidental jumps when a single swipe reaches the end of a chapter.
/// - Cooldown prevents double-turning across rapid consecutive gestures.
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
    private var gestureArmed: Bool = false
    private var legacyAccumulatedY: CGFloat = 0
    private var lastTriggerTime: TimeInterval?

    init(
        threshold: CGFloat = 48.0,
        cooldown: TimeInterval = 1.5,
        legacyWheelThreshold: CGFloat = 12.0
    ) {
        self.threshold = threshold
        self.cooldown = cooldown
        self.legacyWheelThreshold = legacyWheelThreshold
    }

    mutating func reset() {
        accumulatedDeltaY = 0
        gestureArmed = false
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
            gestureArmed = false
            accumulatedDeltaY = 0
            return nil
        }

        switch phase {
        case .began:
            accumulatedDeltaY = 0
            gestureArmed = edges.atTop || edges.atBottom
            return nil

        case .changed:
            guard gestureArmed else { return nil }
            accumulatedDeltaY += deltaY
            return evaluateThreshold(
                accumulated: accumulatedDeltaY,
                limit: threshold,
                edges: edges,
                now: now
            )

        case .ended, .cancelled:
            gestureArmed = false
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
