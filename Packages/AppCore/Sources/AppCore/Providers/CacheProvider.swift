import Foundation

/// A video application whose cache can be shown and cleaned.
public protocol CacheProvider: Sendable {
    var id: String { get }
    var displayName: String { get }
    /// The only folder content may be removed from, plus the bundle ID of the owning app.
    var location: CacheLocation { get }

    /// Read-only scan of cache categories and projects.
    func scan() async throws -> ProviderScan

    /// Classifies a top-level cache item by name. `CleaningService` consults this itself rather than
    /// trusting the `safety` a caller attached to a category.
    func safety(ofCacheItemNamed name: String) -> CacheSafety
}
