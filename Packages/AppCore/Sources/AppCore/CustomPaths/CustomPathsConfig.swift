import Foundation

/// What the user configured: extra cache folders and exclusion rules. Persisted as JSON.
///
/// A file on disk is never trusted: `CustomCacheProvider` re-validates every path when the config is turned
/// into providers, so a hand-edited file pointing at `/System` yields no provider and no allowlist entry.
public struct CustomPathsConfig: Sendable, Codable, Equatable {
    public var paths: [CustomCachePath]
    public var exclusions: ExclusionRules

    public init(paths: [CustomCachePath] = [], exclusions: ExclusionRules = .none) {
        self.paths = paths
        self.exclusions = exclusions
    }

    /// Default location: `Application Support/<bundle id>/custom-paths.json`.
    public static var defaultFileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent(Bundle.main.bundleIdentifier ?? "App", isDirectory: true)
            .appendingPathComponent("custom-paths.json")
    }

    /// An empty config when the file is missing or unreadable.
    public static func load(from fileURL: URL = defaultFileURL) -> CustomPathsConfig {
        guard let data = try? Data(contentsOf: fileURL),
              let config = try? JSONDecoder().decode(CustomPathsConfig.self, from: data)
        else { return CustomPathsConfig() }
        return config
    }

    public func save(to fileURL: URL = defaultFileURL) throws {
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(self).write(to: fileURL, options: .atomic)
    }

    /// A copy with `path` added, or the reason it was refused.
    public func adding(
        _ path: CustomCachePath, validator: CustomPathValidator
    ) -> Result<CustomPathsConfig, CustomPathRejection> {
        switch validator.validate(path.url, kind: path.kind) {
        case .failure(let rejection):
            return .failure(rejection)
        case .success(let root):
            var copy = self
            let stored = CustomCachePath(kind: path.kind, url: root)
            if !copy.paths.contains(stored) { copy.paths.append(stored) }
            return .success(copy)
        }
    }

    public func removing(_ path: CustomCachePath) -> CustomPathsConfig {
        var copy = self
        copy.paths.removeAll { $0 == path }
        return copy
    }
}

extension ProviderRegistry {
    /// The providers built from user-chosen folders.
    public var customProviders: [CustomCacheProvider] { providers.compactMap { $0 as? CustomCacheProvider } }

    /// A copy with a provider for each of `paths` that passes validation and does not clash with a registered
    /// provider. Each accepted root is reserved before the next is checked, so two custom paths cannot overlap.
    /// The rest are returned with the reason.
    public func addingCustom(
        _ paths: [CustomCachePath], home: URL = CacheRootAllowlist.accountHomeDirectory
    ) -> (registry: ProviderRegistry, rejected: [(path: CustomCachePath, reason: CustomPathRejection)]) {
        var registry = self
        var rejected: [(path: CustomCachePath, reason: CustomPathRejection)] = []
        for path in paths {
            let validator = CustomPathValidator(home: home, reservedRoots: registry.providers.map(\.location.rootURL))
            switch validator.validate(path.url, kind: path.kind) {
            case .failure(let reason):
                rejected.append((path, reason))
            case .success:
                guard let provider = CustomCacheProvider(path: path, validator: validator) else {
                    // The folder changed between the two checks; report what is wrong with it now.
                    if case .failure(let reason) = validator.validate(path.url, kind: path.kind) {
                        rejected.append((path, reason))
                    } else {
                        rejected.append((path, .doesNotExist))
                    }
                    continue
                }
                do {
                    registry = try registry.adding(provider)
                } catch {
                    // Only a duplicate id or an overlapping root can fail here.
                    rejected.append((path, .overlapsExistingRoot))
                }
            }
        }
        return (registry, rejected)
    }
}

extension CacheRootAllowlist {
    /// This allowlist plus the exact roots of `providers`. Only pass providers built by `CustomCacheProvider`,
    /// whose roots passed `CustomPathValidator`.
    public func adding(customProviders providers: [CustomCacheProvider]) -> CacheRootAllowlist {
        CacheRootAllowlist(rules: rules + providers.map { .exactly($0.location.rootURL) })
    }
}
