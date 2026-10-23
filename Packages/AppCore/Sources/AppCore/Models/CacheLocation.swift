import Foundation

/// A cache root that `SafeDeleter` is allowed to remove content from.
///
/// Only strict descendants of `rootURL` may ever be deleted; the root itself never.
public struct CacheLocation: Sendable, Hashable {
    /// The cache folder whose contents may be removed (e.g. `User Data/Cache`).
    public let rootURL: URL
    /// Bundle identifier of the owning application; while it runs, nothing is deleted. `nil` disables the check.
    public let appBundleID: String?
    /// Human-readable name used in the deletion journal.
    public let displayName: String
    /// Where the undo reservoir (`.pending-<uuid>`) is created; never inside a project bundle.
    public let reservoirPolicy: ReservoirPolicy

    public init(
        rootURL: URL, appBundleID: String?, displayName: String, reservoirPolicy: ReservoirPolicy = .siblingOfRoot
    ) {
        self.rootURL = rootURL
        self.appBundleID = appBundleID
        self.displayName = displayName
        self.reservoirPolicy = reservoirPolicy
    }
}
