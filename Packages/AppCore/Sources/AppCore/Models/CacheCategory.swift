import Foundation

public enum CacheSafety: String, Sendable, Codable, CaseIterable {
    /// Regenerated or re-downloaded by the app; removing it loses no user work.
    case safeToClear
    /// May hold project data. Never offered for cleaning.
    case `protected`
    /// Not recognised. Never offered for cleaning.
    case unknown
}

/// One top-level item of a provider's cache, classified for the UI.
public struct CacheCategory: Sendable, Hashable, Identifiable {
    public let url: URL
    public let name: String
    public let allocatedBytes: Int64
    public let fileCount: Int
    public let safety: CacheSafety
    /// One line describing what the folder holds, for the UI.
    public let summary: String
    /// Optional short warning shown next to the name (e.g. "will be downloaded again").
    public let note: String?

    public var id: URL { url }

    public init(
        url: URL, name: String, allocatedBytes: Int64, fileCount: Int, safety: CacheSafety, summary: String,
        note: String? = nil
    ) {
        self.url = url
        self.name = name
        self.allocatedBytes = allocatedBytes
        self.fileCount = fileCount
        self.safety = safety
        self.summary = summary
        self.note = note
    }
}

/// A video project found on disk. Built from file-system metadata only; project files are never read.
public struct ProjectInfo: Sendable, Hashable, Identifiable {
    public let name: String
    public let url: URL
    public let lastModified: Date?
    public let allocatedBytes: Int64

    public var id: URL { url }

    public init(name: String, url: URL, lastModified: Date?, allocatedBytes: Int64) {
        self.name = name
        self.url = url
        self.lastModified = lastModified
        self.allocatedBytes = allocatedBytes
    }
}

public struct ProviderScan: Sendable, Equatable {
    /// Cache categories, largest first.
    public let categories: [CacheCategory]
    public let projects: [ProjectInfo]

    public var safeToClearBytes: Int64 {
        categories.filter { $0.safety == .safeToClear }.reduce(0) { $0 + $1.allocatedBytes }
    }

    public init(categories: [CacheCategory], projects: [ProjectInfo]) {
        self.categories = categories
        self.projects = projects
    }
}
