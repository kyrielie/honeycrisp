// EPUBPackage.swift
// Publication-level models for EPUB packages and manifests (FRAMEWORK L1 Publication)

import Foundation

struct EPUBPackage {
    let rootFolder: URL
    let spineURLs: [URL]
    let title: String
    let author: String
    let publisher: String?
    let language: String?
    let identifier: String?
    let publicationDate: String?
    let bookDescription: String?
    let subjects: [String]
    let coverURL: URL?
    let manifest: [String: EPUBManifestItem]
    let spine: [EPUBSpineItem]
    let version: String?
    let navigationURL: URL?
    let landmarks: [EPUBLandmark]
    let isFixedLayout: Bool
    /// AO3 preface metadata, present when the first spine item contains a `dl.tags` block.
    /// Extracted lazily by `AO3MetadataExtractor`; nil for non-AO3 books.
    let ao3Metadata: AO3MetadataRecord?

    init(
        rootFolder: URL,
        spineURLs: [URL],
        title: String,
        author: String,
        coverURL: URL?,
        manifest: [String: EPUBManifestItem] = [:],
        spine: [EPUBSpineItem]? = nil,
        version: String? = nil,
        navigationURL: URL? = nil,
        landmarks: [EPUBLandmark] = [],
        language: String? = nil,
        publisher: String? = nil,
        identifier: String? = nil,
        publicationDate: String? = nil,
        bookDescription: String? = nil,
        subjects: [String] = [],
        isFixedLayout: Bool = false,
        ao3Metadata: AO3MetadataRecord? = nil
    ) {
        self.rootFolder = rootFolder
        self.spineURLs = spineURLs
        self.title = title
        self.author = author
        self.coverURL = coverURL
        self.manifest = manifest
        self.spine = spine ?? spineURLs.enumerated().map {
            EPUBSpineItem(manifestID: "spine-\($0.offset)", url: $0.element, isLinear: true)
        }
        self.version = version
        self.navigationURL = navigationURL
        self.landmarks = landmarks
        self.isFixedLayout = isFixedLayout
        self.language = language
        self.publisher = publisher
        self.identifier = identifier
        self.publicationDate = publicationDate
        self.bookDescription = bookDescription
        self.subjects = subjects
        self.ao3Metadata = ao3Metadata
    }

    /// Byte size on disk of the spine resource at `index`, or 0 if unavailable.
    func resourceByteSize(at index: Int) -> Int {
        guard spineURLs.indices.contains(index) else { return 0 }
        return (try? spineURLs[index].resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
    }

    /// Byte-weighted reading progress across the spine (0...100).
    func progressPercent(resource: Int, chapterFraction: Double) -> Int {
        guard !spineURLs.isEmpty else { return 0 }
        let clampedResource = min(max(0, resource), spineURLs.count - 1)
        let clampedFraction = min(max(0.0, chapterFraction), 1.0)
        let sizes = spineURLs.indices.map { max(1, resourceByteSize(at: $0)) }
        let total = sizes.reduce(0, +)
        guard total > 0 else { return 0 }
        let before = sizes.prefix(clampedResource).reduce(0, +)
        let current = Double(sizes[clampedResource]) * clampedFraction
        let percent = Int(((Double(before) + current) / Double(total) * 100.0).rounded())
        return min(max(0, percent), 100)
    }
}

struct EPUBManifestItem {
    let id: String
    let href: String
    let mediaType: String
    let properties: Set<String>
    let url: URL
}

struct EPUBSpineItem {
    let manifestID: String
    let url: URL
    let isLinear: Bool
}

struct EPUBLandmark {
    let type: String
    let title: String
    let url: URL
}

struct BookSearchResult {
    let spineIndex: Int
    let characterOffset: Int
    let excerpt: String
}

enum EPUBParseError: Error, LocalizedError {
    case containerNotFound, opfNotFound, malformed, io, drmProtected

    var errorDescription: String? {
        switch self {
        case .containerNotFound: return "Could not find META-INF/container.xml"
        case .opfNotFound:       return "Could not locate the OPF package file"
        case .malformed:         return "EPUB spine is empty or malformed"
        case .io:                return "I/O error while reading EPUB"
        case .drmProtected:      return "This EPUB is protected (DRM) and can't be opened by Honeycrisp."
        }
    }
}
