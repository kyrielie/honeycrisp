import Foundation
import WebKit

/// Single JS -> Swift event envelope decoder (`hostEvent` with `{v: 1, type: ...}`) plus
/// backward-compatible decoders for `PaginationJS`'s `pageAction` and `positionUpdate`.
enum HostEvent: Equatable, Sendable {
    case position(
        position: FlowPosition,
        chapterPage: Int,
        chapterPages: Int,
        fraction: Double?,
        atTop: Bool?,
        atBottom: Bool?
    )
    case pageAction(forward: Bool)
    case pagerPosition(column: Int?, totalColumns: Int?)
    case ready(resource: Int)
}

enum HostEvents {
    static let eventHandlerName = "hostEvent"
    static let pageActionHandlerName = "pageAction"
    static let positionUpdateHandlerName = "positionUpdate"

    /// Decodes a unified `{v, type, ...}` JSON message posted to `hostEvent`.
    nonisolated static func decodeHostEvent(_ body: Any) -> HostEvent? {
        guard let json = body as? String,
            let obj = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any],
            (obj["v"] as? NSNumber)?.intValue == 1,
            let type = obj["type"] as? String
        else { return nil }
        switch type {
        case "position":
            return decodePositionPayload(obj)
        case "ready":
            guard let res = (obj["resource"] as? NSNumber)?.intValue, res >= 0 else { return nil }
            return .ready(resource: res)
        case "pageAction":
            guard let action = obj["action"] as? String else { return nil }
            if action == "nextSpineItem" { return .pageAction(forward: true) }
            if action == "prevSpineItem" { return .pageAction(forward: false) }
            return nil
        default:
            return nil
        }
    }

    nonisolated static func decodePageAction(_ body: Any) -> HostEvent? {
        guard let json = body as? String,
            let obj = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: String],
            let action = obj["action"]
        else { return nil }
        if action == "nextSpineItem" { return .pageAction(forward: true) }
        if action == "prevSpineItem" { return .pageAction(forward: false) }
        return nil
    }

    nonisolated static func decodePagerPosition(_ body: Any) -> HostEvent {
        guard let json = body as? String,
            let obj = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any]
        else { return .pagerPosition(column: nil, totalColumns: nil) }
        return .pagerPosition(
            column: (obj["column"] as? NSNumber)?.intValue,
            totalColumns: (obj["totalColumns"] as? NSNumber)?.intValue
        )
    }

    private nonisolated static func decodePositionPayload(_ obj: [String: Any]) -> HostEvent? {
        guard let resource = (obj["resource"] as? NSNumber)?.intValue,
            let offset = (obj["offset"] as? NSNumber)?.intValue,
            let page = (obj["chapterPage"] as? NSNumber)?.intValue,
            let pages = (obj["chapterPages"] as? NSNumber)?.intValue,
            resource >= 0, offset >= 0, pages >= 1, (1...pages).contains(page)
        else { return nil }
        let fraction = (obj["fraction"] as? NSNumber).map { min(max(0.0, $0.doubleValue), 1.0) }
        let atTop = (obj["atTop"] as? NSNumber)?.boolValue
        let atBottom = (obj["atBottom"] as? NSNumber)?.boolValue
        return .position(
            position: FlowPosition(resource: resource, offset: offset),
            chapterPage: page,
            chapterPages: pages,
            fraction: fraction,
            atTop: atTop,
            atBottom: atBottom
        )
    }
}

/// Single `WKScriptMessageHandler` bridging JS events to `FlowSurfaceController` without retain cycles.
final class FlowScriptMessageHandler: NSObject, WKScriptMessageHandler {
    enum Channel {
        case hostEvent
        case pageAction
        case positionUpdate
    }

    private let channel: Channel
    private let onEvent: @MainActor (HostEvent) -> Void

    init(channel: Channel, onEvent: @escaping @MainActor (HostEvent) -> Void) {
        self.channel = channel
        self.onEvent = onEvent
    }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        let decoded: HostEvent?
        switch channel {
        case .hostEvent:
            decoded = HostEvents.decodeHostEvent(message.body)
        case .pageAction:
            decoded = HostEvents.decodePageAction(message.body)
        case .positionUpdate:
            decoded = HostEvents.decodePagerPosition(message.body)
        }
        guard let event = decoded else { return }
        MainActor.assumeIsolated {
            onEvent(event)
        }
    }
}
