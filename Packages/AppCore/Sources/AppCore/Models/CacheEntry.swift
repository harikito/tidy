import Foundation

/// One top-level item inside an application's cache folder (for CapCut: a child of `User Data/Cache`).
public struct CacheEntry: Sendable, Hashable, Identifiable {
    /// Location of the item on disk.
    public let url: URL
    /// Space actually occupied on disk (APFS-aware, see `totalFileAllocatedSizeKey`), in bytes.
    public let allocatedBytes: Int64
    /// Number of regular files counted inside the item.
    public let fileCount: Int
    /// Number of items that could not be read or were deliberately skipped (symlinks, errors).
    public let skippedCount: Int

    public var id: URL { url }
    public var name: String { url.lastPathComponent }

    public init(url: URL, allocatedBytes: Int64, fileCount: Int, skippedCount: Int = 0) {
        self.url = url
        self.allocatedBytes = allocatedBytes
        self.fileCount = fileCount
        self.skippedCount = skippedCount
    }
}

/// Aggregated outcome of one cache scan.
public struct CacheScanResult: Sendable, Equatable {
    /// The cache folder that was scanned.
    public let cacheURL: URL
    /// Entries sorted by `allocatedBytes`, largest first.
    public let entries: [CacheEntry]

    public var totalAllocatedBytes: Int64 { entries.reduce(0) { $0 + $1.allocatedBytes } }
    public var totalFileCount: Int { entries.reduce(0) { $0 + $1.fileCount } }

    public init(cacheURL: URL, entries: [CacheEntry]) {
        self.cacheURL = cacheURL
        self.entries = entries.sorted {
            $0.allocatedBytes != $1.allocatedBytes ? $0.allocatedBytes > $1.allocatedBytes : $0.name < $1.name
        }
    }
}
