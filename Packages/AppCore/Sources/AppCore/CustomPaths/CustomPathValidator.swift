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
    /// The root holds audio, stills or camera files directly: a media folder, not a cache.
    case userSourceFiles
    /// The folder holds no item the chosen kind of cache would recognise, so it is probably not that cache.
    case notACache
    /// Equals, lies inside or contains a cache root that is already registered.
    case overlapsExistingRoot
}

/// Decides whether a folder chosen by the user may become a cache root. Reads the file system, never writes.
///
/// The provider still classifies every direct child of a custom root by name, so an unrecognised folder
/// inside it is left alone. This validator keeps the root itself away from places where even that would
/// be too close to system files or user data.
public struct CustomPathValidator: Sendable {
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
    /// - Parameter kind: when given, the folder's content must also look like that kind of cache (see
    ///   `contentRejection`). `nil` checks only the location, which is what a re-check before cleaning needs.
    public func validate(_ url: URL, kind: CustomCacheKind? = nil) -> Result<URL, CustomPathRejection> {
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
        if let kind, let rejection = Self.contentRejection(of: resolved, kind: kind) { return .failure(rejection) }
        return .success(resolved)
    }

    // MARK: - Private

    /// `nil` when `components` (resolved) is an acceptable place for a cache root. Only the account's home
    /// folder, a disk under `/Volumes` and the temporary folder qualify; every other top-level folder is
    /// refused, so odd prefixes (`/.nofollow`, `/.vol`) cannot slip past the checks below.
    private func locationRejection(of components: [String]) -> CustomPathRejection? {
        guard components.count >= 2 else { return .systemDirectory }
        let lowered = components.map { $0.lowercased() }

        let homeComponents = home.resolvingSymlinksInPath().standardizedFileURL.pathComponents.map { $0.lowercased() }
        if lowered.count <= homeComponents.count, Array(homeComponents.prefix(lowered.count)) == lowered {
            return .homeOrAncestor
        }
        if Array(lowered.prefix(homeComponents.count)) == homeComponents {
            let relative = Array(lowered.dropFirst(homeComponents.count))
            // Nothing inside a standard user folder (~/Movies/x, ~/Documents/x/y): that is where sources live.
            if Self.homeFolders.contains(relative[0]) || relative[0].hasPrefix(".") { return .userFolder }
            return nil
        }

        // The per-user temporary folder is where test fixtures live; everything strictly inside it is fine.
        let temp = temporaryDirectory.resolvingSymlinksInPath().standardizedFileURL.pathComponents.map { $0.lowercased() }
        if lowered.count > temp.count, Array(lowered.prefix(temp.count)) == temp { return nil }

        guard lowered[1] == "volumes" else { return .systemDirectory }
        switch components.count {
        case 2: return .systemDirectory
        case 3: return .volumeRoot
        default: return nil
        }
    }

    /// Extensions of files a user keeps as sources (audio, stills, camera raws). A cache root never holds them
    /// directly; video and project extensions are covered by `PathValidator.isInsideProjectContainer`.
    private static let sourceExtensions: Set<String> = [
        "wav", "mp3", "aif", "aiff", "aac", "flac", "m4a", "ogg", "jpg", "jpeg", "png", "psd", "psb", "heic", "tif",
        "tiff", "gif", "bmp", "raw", "cr2", "cr3", "arw", "nef", "dng", "ai", "indd",
    ]

    /// A custom root must look like the cache of `kind` and must not hold sources or projects. Lists the root
    /// and, one level down, the real folders the provider would clean; never follows a symlink and never
    /// descends into anything else, so `Projects` is never opened.
    private static func contentRejection(of root: URL, kind: CustomCacheKind) -> CustomPathRejection? {
        let fileManager = FileManager.default
        guard let children = try? fileManager.contentsOfDirectory(atPath: root.path) else { return .doesNotExist }
        if children.contains(where: isProjectName) { return .projectData }
        for name in children {
            if PathValidator.isInsideProjectContainer(URL(fileURLWithPath: name)) { return .projectData }
            if sourceExtensions.contains((name.lowercased() as NSString).pathExtension) { return .userSourceFiles }
        }

        let safe = children.filter {
            kind.safety(ofItemNamed: $0) == .safeToClear && PathValidator.isRealDirectory(root.appendingPathComponent($0))
        }
        // Generic names (`music`, `image`) are not proof of a CapCut cache; at least one specific name is.
        guard safe.contains(where: { kind.isSignatureName($0) }) else { return .notACache }
        for name in safe {
            let folder = root.appendingPathComponent(name)
            guard let inside = try? fileManager.contentsOfDirectory(atPath: folder.path) else { continue }
            for entry in inside {
                if PathValidator.isInsideProjectContainer(URL(fileURLWithPath: entry)) { return .projectData }
                let nested = folder.appendingPathComponent(entry)
                if PathValidator.isRealDirectory(nested),
                   let deeper = try? fileManager.contentsOfDirectory(atPath: nested.path),
                   deeper.contains(where: { PathValidator.isInsideProjectContainer(URL(fileURLWithPath: $0)) }) {
                    return .projectData
                }
            }
        }
        return nil
    }

    private static func isProjectName(_ name: String) -> Bool {
        let lowered = name.lowercased()
        return lowered == "projects" || lowered.contains("draft")
    }

    private static func overlap(_ lhs: [String], _ rhs: [String]) -> Bool {
        let a = lhs.map { $0.lowercased() }
        let b = rhs.map { $0.lowercased() }
        let shared = min(a.count, b.count)
        return Array(a.prefix(shared)) == Array(b.prefix(shared))
    }
}
