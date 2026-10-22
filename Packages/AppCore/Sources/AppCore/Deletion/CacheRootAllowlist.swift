import Darwin
import Foundation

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
    }

    public let rules: [Rule]

    public init(rules: [Rule]) {
        self.rules = rules
    }

    /// CapCut's cache, the dev sandbox clone (`Scripts/dev-sandbox.sh`) and the per-user temporary folder
    /// (test fixtures). The home folder comes from the account database, not from `$HOME`.
    public static var standard: CacheRootAllowlist {
        let home = accountHomeDirectory
        return CacheRootAllowlist(rules: [
            .exactly(home.appendingPathComponent("Movies/CapCut/User Data/Cache", isDirectory: true)),
            .exactly(home.appendingPathComponent("capcut-sandbox-data/Cache", isDirectory: true)),
            .inside(FileManager.default.temporaryDirectory),
        ])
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
            }
        }
    }

    private static func resolved(_ url: URL) -> URL {
        url.resolvingSymlinksInPath().standardizedFileURL
    }

    private static var accountHomeDirectory: URL {
        if let entry = getpwuid(getuid()), let directory = entry.pointee.pw_dir {
            return URL(fileURLWithPath: String(cString: directory), isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser
    }
}
