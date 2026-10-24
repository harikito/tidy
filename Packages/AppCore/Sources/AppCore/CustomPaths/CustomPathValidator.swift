import Foundation

/// Why a user-supplied cache folder was refused.
public enum CustomPathRejection: Error, Equatable, Sendable {
    /// Not a `file:` URL, or not an absolute path.
    case notAbsoluteFilePath
    /// The path contains `..`.
    case containsParentReference
    case doesNotExist
    case notDirectory
    /// The folder itself is a symbolic link; the real folder must be chosen instead.
    case isSymlink
    /// `/`, `/System`, `/Library`, `/Applications`, `/usr`, `/private`, `/Volumes` itself, another user's home and the like.
    case systemDirectory
    /// A volume's top folder (`/Volumes/SSD`): the whole disk would become the cache root.
    case volumeRoot
    /// The home folder or a folder above it (`/Users`).
    case homeOrAncestor
    /// A standard user folder (`~/Documents`, `~/Movies`, `~/Library`, `~/Library/Application Support`, ...).
    case userFolder
    /// A component is a project folder or file by name (`Projects`, `*.prproj`, `draft_*`, ...).
    case projectData
    /// Equals, lies inside or contains a cache root that is already registered.
    case overlapsExistingRoot
}

/// Decides whether a folder chosen by the user may become a cache root. Reads the file system, never writes.
///
/// The provider still classifies every direct child of a custom root by name, so an unrecognised folder
/// inside it is left alone. This validator keeps the root itself away from places where even that would
/// be too close to system files or user data.
public struct CustomPathValidator: Sendable {
    /// Top-level folders that are never a cache root, nor inside one.
    private static let systemTopLevel: Set<String> = [
        "system", "library", "applications", "usr", "bin", "sbin", "etc", "opt", "dev", "cores", "private", "var", "tmp",
    ]
    /// Direct children of the home folder that are never a cache root.
    private static let homeFolders: Set<String> = [
        "desktop", "documents", "downloads", "movies", "music", "pictures", "public", "library", "applications",
    ]

    public let home: URL
    /// Cache roots already in use (built-in and previously added custom ones).
    public let reservedRoots: [URL]
    private let temporaryDirectory: URL

    /// - Parameter temporaryDirectory: everything strictly inside it is accepted (test fixtures live there).
    public init(
        home: URL = CacheRootAllowlist.accountHomeDirectory, reservedRoots: [URL] = [],
        temporaryDirectory: URL = FileManager.default.temporaryDirectory
    ) {
        self.home = home
        self.reservedRoots = reservedRoots
        self.temporaryDirectory = temporaryDirectory
    }

    /// The resolved folder to use as the cache root, or the reason it was refused.
    public func validate(_ url: URL) -> Result<URL, CustomPathRejection> {
        guard url.isFileURL, url.path.hasPrefix("/") else { return .failure(.notAbsoluteFilePath) }
        guard !url.pathComponents.contains("..") else { return .failure(.containsParentReference) }

        let literal = url.standardizedFileURL
        guard let type = (try? FileManager.default.attributesOfItem(atPath: literal.path))?[.type] as? FileAttributeType
        else { return .failure(.doesNotExist) }
        if type == .typeSymbolicLink { return .failure(.isSymlink) }
        guard type == .typeDirectory else { return .failure(.notDirectory) }

        let resolved = literal.resolvingSymlinksInPath().standardizedFileURL
        let components = resolved.pathComponents

        if let rejection = locationRejection(of: components) { return .failure(rejection) }
        if components.contains(where: Self.isProjectName) || PathValidator.isInsideProjectContainer(resolved) {
            return .failure(.projectData)
        }
        for reserved in reservedRoots
        where Self.overlap(components, reserved.resolvingSymlinksInPath().standardizedFileURL.pathComponents) {
            return .failure(.overlapsExistingRoot)
        }
        return .success(resolved)
    }

    // MARK: - Private

    /// `nil` when `components` (resolved) is an acceptable place for a cache root.
    private func locationRejection(of components: [String]) -> CustomPathRejection? {
        guard components.count >= 2 else { return .systemDirectory }

        let homeComponents = home.resolvingSymlinksInPath().standardizedFileURL.pathComponents
        if components.count <= homeComponents.count, Array(homeComponents.prefix(components.count)) == components {
            return .homeOrAncestor
        }
        if Array(components.prefix(homeComponents.count)) == homeComponents {
            let relative = components.dropFirst(homeComponents.count).map { $0.lowercased() }
            if relative.count == 1, Self.homeFolders.contains(relative[0]) || relative[0].hasPrefix(".") { return .userFolder }
            // Shared containers one level into ~/Library (Application Support, Caches, Preferences, ...).
            if relative.count == 2, relative[0] == "library" { return .userFolder }
            return nil
        }

        // The per-user temporary folder is where test fixtures live; everything strictly inside it is fine.
        let temp = temporaryDirectory.resolvingSymlinksInPath().standardizedFileURL.pathComponents
        if components.count > temp.count, Array(components.prefix(temp.count)) == temp { return nil }

        switch components[1].lowercased() {
        case "volumes":
            switch components.count {
            case 2: return .systemDirectory
            case 3: return .volumeRoot
            default: return nil
            }
        case "users": return .systemDirectory  // another account's home
        case let top where Self.systemTopLevel.contains(top): return .systemDirectory
        default: return nil
        }
    }

    private static func isProjectName(_ name: String) -> Bool {
        let lowered = name.lowercased()
        return lowered == "projects" || lowered.hasPrefix("draft_")
    }

    private static func overlap(_ lhs: [String], _ rhs: [String]) -> Bool {
        let a = lhs.map { $0.lowercased() }
        let b = rhs.map { $0.lowercased() }
        let shared = min(a.count, b.count)
        return Array(a.prefix(shared)) == Array(b.prefix(shared))
    }
}
