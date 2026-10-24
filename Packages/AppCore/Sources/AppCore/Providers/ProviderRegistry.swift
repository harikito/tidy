import Foundation

public enum ProviderRegistryError: Error, Equatable, Sendable {
    case duplicateID(String)
    /// Two providers claim the same cache folder, or one folder lies inside the other.
    case overlappingRoots(String, String)
}

/// The set of providers the app works with. Always holds at least one; ids are unique and no two cache roots
/// overlap, so cleaning one provider can never touch another provider's folder.
public struct ProviderRegistry: Sendable {
    /// Provider types whose static root declarations make up `CacheRootAllowlist.standard`.
    public static var builtInDeclarations: [any CacheRootDeclaring.Type] {
        [CapCutProvider.self, AdobeCacheProvider.self]
    }

    public let first: any CacheProvider
    public private(set) var others: [any CacheProvider]

    public var providers: [any CacheProvider] { [first] + others }

    public init(_ first: any CacheProvider) {
        self.first = first
        others = []
    }

    /// A copy with `provider` added; throws if its id or cache root clashes with a registered provider.
    public func adding(_ provider: any CacheProvider) throws -> ProviderRegistry {
        for existing in providers {
            if existing.id == provider.id { throw ProviderRegistryError.duplicateID(provider.id) }
            if Self.overlap(existing.location.rootURL, provider.location.rootURL) {
                throw ProviderRegistryError.overlappingRoots(existing.id, provider.id)
            }
        }
        var copy = self
        copy.others.append(provider)
        return copy
    }

    public func provider(id: String) -> (any CacheProvider)? {
        providers.first { $0.id == id }
    }

    /// The provider that owns `location`'s cache root, if any.
    public func provider(owning location: CacheLocation) -> (any CacheProvider)? {
        providers.first { $0.location == location }
    }

    /// CapCut, plus the Adobe providers found under `adobeHomeURL` when given. `capCutUserDataURL` points
    /// CapCut at a test copy of `User Data`.
    public static func builtIn(capCutUserDataURL: URL? = nil, adobeHomeURL: URL? = nil) -> ProviderRegistry {
        let base = ProviderRegistry(capCutUserDataURL.map { CapCutProvider(userDataURL: $0) } ?? CapCutProvider())
        return adobeHomeURL.map { base.addingAdobe(homeURL: $0) } ?? base
    }

    /// A copy with the Adobe providers found under `homeURL` (Media Cache, one Disk Cache per After Effects
    /// version) added. A provider that clashes with a registered one is skipped.
    public func addingAdobe(homeURL: URL = CacheRootAllowlist.accountHomeDirectory) -> ProviderRegistry {
        AdobeCacheProvider.discover(homeURL: homeURL).reduce(self) { registry, provider in
            (try? registry.adding(provider)) ?? registry
        }
    }

    private static func overlap(_ lhs: URL, _ rhs: URL) -> Bool {
        let a = lhs.resolvingSymlinksInPath().standardizedFileURL.pathComponents.map { $0.lowercased() }
        let b = rhs.resolvingSymlinksInPath().standardizedFileURL.pathComponents.map { $0.lowercased() }
        let shared = min(a.count, b.count)
        return Array(a.prefix(shared)) == Array(b.prefix(shared))
    }
}
