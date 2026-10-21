import Foundation

/// Why a path was refused by `SafeDeleter.plan`.
public enum RejectionReason: String, Sendable, Codable, CaseIterable {
    /// Not a strict descendant of the cache root (after symlink resolution), or contains `..`.
    case outsideWhitelist
    /// The path is the cache root itself; only its contents may be removed.
    case isRoot
    /// The item itself is a symbolic link.
    case isSymlink
    /// `Projects`, project/source files (.mp4, .mov, .prproj, .draft, ...) and draft metadata.
    case protectedName
    /// The item does not exist.
    case missing
    /// The owning application is running.
    case appRunning
    /// The folder is not on the provider's known-safe list.
    case unknownCategory

    /// One-line explanation suitable for showing to a user.
    public var explanation: String {
        switch self {
        case .outsideWhitelist: "Not inside the cache folder."
        case .isRoot: "The cache folder itself is never deleted."
        case .isSymlink: "Symbolic links are never followed or deleted."
        case .protectedName: "Holds project data or source files and is protected."
        case .missing: "No longer exists."
        case .appRunning: "The app is running. Quit it first."
        case .unknownCategory: "Not known to be safe, so it is left alone."
        }
    }
}

public struct PlannedItem: Sendable, Hashable {
    public let url: URL
    public let allocatedBytes: Int64

    public init(url: URL, allocatedBytes: Int64) {
        self.url = url
        self.allocatedBytes = allocatedBytes
    }
}

public struct RejectedItem: Sendable, Hashable {
    public let url: URL
    public let reason: RejectionReason

    public init(url: URL, reason: RejectionReason) {
        self.url = url
        self.reason = reason
    }
}

/// Result of a dry run. Building or inspecting a plan never changes the file system.
///
/// `SafeDeleter.stage` re-validates every item, so a hand-built plan gains nothing.
public struct DeletionPlan: Sendable, Equatable {
    public let location: CacheLocation
    public let items: [PlannedItem]
    public let rejected: [RejectedItem]

    public var totalBytes: Int64 { items.reduce(0) { $0 + $1.allocatedBytes } }
    public var isEmpty: Bool { items.isEmpty }

    public init(location: CacheLocation, items: [PlannedItem], rejected: [RejectedItem]) {
        self.location = location
        self.items = items
        self.rejected = rejected
    }
}
