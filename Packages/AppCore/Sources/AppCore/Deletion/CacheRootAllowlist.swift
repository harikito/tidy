import Darwin
import Foundation

/// A provider type that states, at compile time, which cache roots it may ever clean.
public protocol CacheRootDeclaring {
    static var allowlistRules: [CacheRootAllowlist.Rule] { get }
}

/// The only cache roots `SafeDeleter` will work in, checked after symlink resolution.
///
/// A `CacheLocation` comes from a provider and, in Debug builds, from `APP_CAPCUT_USER_DATA`; this list is
/// the last line of defence against a wrong value pointing the deleter at some other folder.
public struct CacheRootAllowlist: Sendable {
    public enum Rule: Sendable, Equatable {
        /// The resolved root must be exactly this folder.
        case exactly(URL)
        /// The resolved root must be a strict descendant of this folder (never the folder itself).
        case inside(URL)
        /// The resolved root must be a direct child of this folder whose name is a version number such as
        /// `26.0` (digits and dots only). For per-version caches (`.../After Effects/26.0`).
        case versionedChild(of: URL)
    }

    public let rules: [Rule]

    public init(rules: [Rule]) {
        self.rules = rules
    }

    /// Rules declared by `providers` (each provider type states its own roots statically) and, optionally, the
    /// per-user temporary folder (test fixtures). Nothing is read from a provider *instance*, so a wrong
    /// runtime `CacheLocation` can never widen the list.
    public init(declaring providers: [any CacheRootDeclaring.Type], includingTemporaryDirectory: Bool = false) {
        var rules = providers.flatMap { $0.allowlistRules }
        if includingTemporaryDirectory { rules.append(.inside(FileManager.default.temporaryDirectory)) }
        self.init(rules: rules)
    }

    /// The roots declared by the built-in providers (`ProviderRegistry.builtInDeclarations`) plus the per-user
    /// temporary folder (test fixtures). The home folder comes from the account database, not from `$HOME`.
    public static var standard: CacheRootAllowlist {
        CacheRootAllowlist(declaring: ProviderRegistry.builtInDeclarations, includingTemporaryDirectory: true)
    }

    /// `true` when `root` (resolved here) matches one of the rules.
    public func permits(_ root: URL) -> Bool {
        let components = Self.resolved(root).pathComponents
        return rules.contains { rule in
            switch rule {
            case .exactly(let allowed):
                return components == Self.resolved(allowed).pathComponents
            case .inside(let allowed):
                let base = Self.resolved(allowed).pathComponents
                return base.count >= 3 && components.count > base.count
                    && Array(components.prefix(base.count)) == base
            case .versionedChild(let parent):
                let base = Self.resolved(parent).pathComponents
                return base.count >= 3 && components.count == base.count + 1
                    && Array(components.prefix(base.count)) == base
                    && Self.isVersionName(components[base.count])
            }
        }
    }

    /// Digits separated by single dots: `26`, `26.0`, `2025.1.3`. Rejects `.`, `..`, empty and mixed names.
    static func isVersionName(_ name: String) -> Bool {
        let parts = name.split(separator: ".", omittingEmptySubsequences: false)
        return !parts.isEmpty && parts.allSatisfy { !$0.isEmpty && $0.allSatisfy { $0.isASCII && $0.isNumber } }
    }

    private static func resolved(_ url: URL) -> URL {
        url.resolvingSymlinksInPath().standardizedFileURL
    }

    /// The account's home folder from the user database, not from `$HOME`.
    public static var accountHomeDirectory: URL {
        if let entry = getpwuid(getuid()), let directory = entry.pointee.pw_dir {
            return URL(fileURLWithPath: String(cString: directory), isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser
    }
}
