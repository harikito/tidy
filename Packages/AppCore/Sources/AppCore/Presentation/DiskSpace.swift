import Foundation

public struct DiskSpace: Sendable, Equatable {
    public let availableBytes: Int64
    public let totalBytes: Int64

    public init(availableBytes: Int64, totalBytes: Int64) {
        self.availableBytes = availableBytes
        self.totalBytes = totalBytes
    }

    /// Share of the volume in use, 0...1.
    public var usedFraction: Double {
        guard totalBytes > 0 else { return 0 }
        return min(1, max(0, 1 - Double(availableBytes) / Double(totalBytes)))
    }

    /// Short form for compact layouts, e.g. "153,4 ГБ свободно".
    public var shortText: String { L10n.string("disk.free.short \(SizeFormatter.freeSpaceString(fromBytes: availableBytes))") }

    public var text: String {
        let free = SizeFormatter.freeSpaceString(fromBytes: availableBytes)
        return L10n.string("disk.free.long \(free) \(SizeFormatter.string(fromBytes: totalBytes))")
    }
}

public protocol DiskSpaceProviding: Sendable {
    func currentDiskSpace() -> DiskSpace?
}

/// Reads the volume of the user's home folder. "Available" uses `volumeAvailableCapacityForImportantUsageKey`,
/// which includes purgeable space the system can free, matching what Finder reports.
public struct VolumeDiskSpaceProvider: DiskSpaceProviding {
    public let volumeURL: URL

    public init(volumeURL: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.volumeURL = volumeURL
    }

    public func currentDiskSpace() -> DiskSpace? {
        let keys: Set<URLResourceKey> = [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey]
        guard let values = try? volumeURL.resourceValues(forKeys: keys),
              let available = values.volumeAvailableCapacityForImportantUsage,
              let total = values.volumeTotalCapacity
        else { return nil }
        return DiskSpace(availableBytes: available, totalBytes: Int64(total))
    }
}
