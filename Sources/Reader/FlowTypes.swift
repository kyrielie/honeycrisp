import CoreGraphics
import Foundation

/// A reading position in a flowing surface: a chapter (spine index) and a UTF-16 offset
/// in that chapter's root text-node walk (FRAMEWORK contract C2).
struct FlowPosition: Equatable, Sendable {
    let resource: Int
    let offset: Int
}

/// Where a flowing scroll load lands: start of chapter, exact character offset, or fraction.
enum FlowRestore: Equatable, Sendable {
    case start
    case position(FlowPosition)
    case fraction(resource: Int, fraction: Double)
}

/// Column layout geometry for paginated mode (`ChapterDocumentStrategy(.columns)`).
struct FlowPagedGeometry: Equatable, Sendable {
    var viewportWidth: CGFloat
    var viewportHeight: CGFloat
    var colsPerScreen: ColsPerScreen
    var paddingH: CGFloat
    var paddingV: CGFloat
    var maxWidth: CGFloat

    var columnCSS: String {
        ReaderStyles.paginatedColumnCSS(
            viewportWidth: viewportWidth,
            viewportHeight: viewportHeight,
            colsPerScreen: colsPerScreen,
            marginH: paddingH,
            marginV: paddingV,
            maxWidth: maxWidth
        )
    }
}

/// Active presentation of `FlowSurfaceController`: continuous/single-chapter scroll or paged columns.
enum FlowPresentation: Equatable, Sendable {
    case scroll
    case paged(FlowPagedGeometry)
}

/// Decoded bookmark/page location snapshot from the host script.
struct FlowPageLocationResult: Equatable, Sendable {
    let offset: Int
    let visibleRange: ClosedRange<Int>?
    let snippet: String?
}

/// Errors thrown when a chapter or shell cannot be loaded.
enum FlowSurfaceError: LocalizedError, Equatable {
    case chapterUnavailable(Int)

    var errorDescription: String? {
        switch self {
        case .chapterUnavailable(let index):
            return "Chapter \(index + 1) could not be shown."
        }
    }
}

/// Pure utilities shared across `FlowSurfaceController` and its strategies.
enum FlowUtilities {
    static let initialPixelsPerByte = 0.3

    /// Strict Content-Security-Policy applied to all flowing surface responses (FRAMEWORK C6).
    static let defaultCSP = "default-src 'self' honeycrisp-epub:; script-src 'none'; "
        + "connect-src 'self' honeycrisp-epub:; "
        + "style-src 'self' 'unsafe-inline' honeycrisp-epub:; "
        + "img-src 'self' honeycrisp-epub: data:; "
        + "font-src 'self' honeycrisp-epub:;"

    /// Height in px assumed for a chapter that has not been measured yet.
    nonisolated static func estimatedHeight(
        byteCount: Int,
        viewportHeight: Double,
        pixelsPerByte: Double = initialPixelsPerByte
    ) -> Int {
        let estimate = Double(max(0, byteCount)) * max(0, pixelsPerByte)
        return Int(max(max(0, viewportHeight), estimate).rounded())
    }

    /// Chapter at `index` plus `radius` neighbours on each side, clamped to the book.
    nonisolated static func windowIndices(around index: Int, count: Int, radius: Int = 1) -> [Int] {
        guard count > 0 else { return [] }
        let center = min(max(index, 0), count - 1)
        return Array(max(0, center - radius)...min(count - 1, center + radius))
    }

    /// `honeycrisp-epub://book/<percent-encoded path relative to root>`, or nil if outside root.
    nonisolated static func chapterURL(for resource: URL, root: URL) -> URL? {
        let rootPath = normalizedPath(root)
        let resourcePath = normalizedPath(resource)
        let prefix = rootPath.hasSuffix("/") ? rootPath : rootPath + "/"
        guard resourcePath.hasPrefix(prefix), resourcePath.count > prefix.count else { return nil }
        var components = URLComponents()
        components.scheme = EPUBResourceSchemeHandler.scheme
        components.host = "book"
        components.path = "/" + resourcePath.dropFirst(prefix.count)
        return components.url
    }

    /// Percent-encoded absolute path of `chapterURL`.
    nonisolated static func chapterPath(for resource: URL, root: URL) -> String? {
        guard let url = chapterURL(for: resource, root: root) else { return nil }
        return URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedPath
    }

    /// Navigation policy (FRAMEWORK C6): allows only `honeycrisp-epub://book/...` and `about:blank`.
    nonisolated static func allowsNavigation(to url: URL?) -> Bool {
        guard let url else { return false }
        if url.absoluteString == "about:blank" { return true }
        return url.scheme == EPUBResourceSchemeHandler.scheme && url.host == "book"
    }

    /// Resolves an in-book `honeycrisp-epub://book/...` link to `(spineIndex, fragment)`.
    nonisolated static func resolveChapterLink(
        _ url: URL,
        in package: EPUBPackage
    ) -> (resource: Int, fragment: String?)? {
        guard url.scheme == EPUBResourceSchemeHandler.scheme,
            let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        else { return nil }
        let targetPath = components.percentEncodedPath
        let fragment = components.fragment.flatMap { $0.isEmpty ? nil : $0 }
        for (index, spineURL) in package.spineURLs.enumerated()
        where chapterPath(for: spineURL, root: package.rootFolder) == targetPath {
            return (index, fragment)
        }
        return nil
    }

    /// Decodes a JSON page-location snapshot from `window.honeycrispHost.pageLocation`.
    nonisolated static func parsePageLocation(_ json: String?) -> FlowPageLocationResult {
        guard let text = json,
            let data = text.data(using: .utf8),
            let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return FlowPageLocationResult(offset: 0, visibleRange: nil, snippet: nil) }
        let offset = max(0, (dict["offset"] as? NSNumber)?.intValue ?? 0)
        var visible: ClosedRange<Int>?
        if let bounds = dict["range"] as? [NSNumber], bounds.count == 2,
            bounds[0].intValue <= bounds[1].intValue
        {
            visible = bounds[0].intValue...bounds[1].intValue
        }
        let rawSnippet = dict["snippet"] as? String
        let snippet = rawSnippet.flatMap { $0.isEmpty ? nil : $0 }
        return FlowPageLocationResult(offset: offset, visibleRange: visible, snippet: snippet)
    }

    /// Builds a normalized URL -> mediaType map for a package's spine items.
    nonisolated static func buildMediaTypeMap(for package: EPUBPackage) -> [URL: String] {
        var map: [URL: String] = [:]
        for (idx, url) in package.spineURLs.enumerated() where package.spine.indices.contains(idx) {
            if let mediaType = package.manifest[package.spine[idx].manifestID]?.mediaType {
                map[url.resolvingSymlinksInPath().standardizedFileURL] = mediaType
            }
        }
        return map
    }

    private nonisolated static func normalizedPath(_ url: URL) -> String {
        url.resolvingSymlinksInPath().standardizedFileURL.path
    }
}

/// Bounded thread-safe LRU cache for prepared chapter HTML bytes within one cosmetic generation.
final class PreparedChapterCache: @unchecked Sendable {
    private let lock = NSLock()
    private let capacity: Int
    private var entries: [URL: Data] = [:]
    private var order: [URL] = []

    init(capacity: Int) {
        self.capacity = max(1, capacity)
    }

    func get(_ url: URL) -> Data? {
        lock.lock()
        defer { lock.unlock() }
        guard let data = entries[url] else { return nil }
        if let idx = order.firstIndex(of: url) {
            order.remove(at: idx)
            order.append(url)
        }
        return data
    }

    func set(_ data: Data, for url: URL) {
        lock.lock()
        defer { lock.unlock() }
        if let idx = order.firstIndex(of: url) {
            order.remove(at: idx)
        }
        entries[url] = data
        order.append(url)
        while order.count > capacity {
            let oldest = order.removeFirst()
            entries.removeValue(forKey: oldest)
        }
    }
}
