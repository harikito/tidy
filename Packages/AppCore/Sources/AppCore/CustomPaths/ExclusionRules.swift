import Foundation

/// Folders the user wants `CleaningService` to leave alone, even though the provider calls them safe.
///
/// Exclusions only ever remove things from a plan; they can never make a path deletable.
public struct ExclusionRules: Sendable, Codable, Equatable {
    public static let none = ExclusionRules()

    /// Absolute paths. An item is skipped when it is, lies inside or contains one of them.
    public var paths: [String]
    /// Folder names (case-insensitive), matched against the cache item's own name (`effect`, `prerender`).
    public var names: [String]

    public init(paths: [String] = [], names: [String] = []) {
        self.paths = paths
        self.names = names
    }

    public var isEmpty: Bool { paths.isEmpty && names.isEmpty }

    public func adding(path url: URL) -> ExclusionRules {
        var copy = self
        if !copy.paths.contains(url.path) { copy.paths.append(url.path) }
        return copy
    }

    public func adding(name: String) -> ExclusionRules {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        var copy = self
        if !trimmed.isEmpty, !copy.names.contains(where: { $0.caseInsensitiveCompare(trimmed) == .orderedSame }) {
            copy.names.append(trimmed)
        }
        return copy
    }

    /// `true` when the cache item at `url` must be skipped. Symlinks are resolved on the parent only, like
    /// the deleter does, and comparison is case-insensitive (default APFS), so a different spelling of an
    /// excluded path is still excluded.
    public func excludes(_ url: URL) -> Bool {
        let name = Self.normalized(url.lastPathComponent)
        if names.contains(where: { Self.normalized($0) == name }) { return true }
        let item = PathValidator.candidateURL(for: url).pathComponents.map(Self.normalized)
        return paths.contains { path in
            let excluded = URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL
                .pathComponents.map(Self.normalized)
            let shared = min(item.count, excluded.count)
            return !excluded.isEmpty && Array(item.prefix(shared)) == Array(excluded.prefix(shared))
        }
    }

    /// Case-insensitive, and the same letters compare equal whether stored precomposed or decomposed.
    private static func normalized(_ text: String) -> String {
        text.precomposedStringWithCanonicalMapping.lowercased()
    }
}
