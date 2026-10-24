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

    /// Names of sibling items that must be removed together with `name` (Adobe: the Media Cache database
    /// goes with the Media Cache Files it indexes). `CleaningService.plan` adds them to the plan; each must
    /// still classify as `.safeToClear` to be included.
    func companionItemNames(ofCacheItemNamed name: String) -> [String]
}

extension CacheProvider {
    public func companionItemNames(ofCacheItemNamed name: String) -> [String] { [] }
}
