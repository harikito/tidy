import Foundation

/// Pure path-safety checks shared by `plan`, `stage` and `undo`. Reads the file system, never writes.
enum PathValidator {
    private static let protectedExtensions: Set<String> = [
        "mp4", "m4v", "mov", "mkv", "avi", "webm", "mxf",
        "prproj", "drp", "draft", "aep", "fcpbundle", "fcpxml", "veg",
        "aepx", "dra", "fcpxmld", "imovielibrary",
    ]
    private static let protectedNames: Set<String> = ["projects"]
    private static let protectedPrefixes = ["draft_"]

    /// Resolves symlinks of the cache root and checks it is a real, sufficiently specific directory.
    static func resolvedRoot(_ root: URL) -> URL? {
        let resolved = root.resolvingSymlinksInPath().standardizedFileURL
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: resolved.path, isDirectory: &isDirectory),
              isDirectory.boolValue,
              resolved.pathComponents.count >= 3
        else { return nil }
        let home = FileManager.default.homeDirectoryForCurrentUser.resolvingSymlinksInPath().standardizedFileURL
        return resolved.pathComponents == home.pathComponents ? nil : resolved
    }

    /// Parent directory resolved, last component kept as is, so a symlink item is never followed.
    static func candidateURL(for url: URL) -> URL {
        url.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL
            .appendingPathComponent(url.lastPathComponent)
    }

    /// `nil` means the item may be deleted.
    static func rejection(for url: URL, root: URL) -> RejectionReason? {
        guard url.isFileURL, !url.pathComponents.contains(".."), let resolvedRoot = resolvedRoot(root) else {
            return .outsideWhitelist
        }
        let candidate = candidateURL(for: url)
        let rootComponents = resolvedRoot.pathComponents
        let components = candidate.pathComponents

        if components == rootComponents { return .isRoot }
        guard components.count > rootComponents.count, Array(components.prefix(rootComponents.count)) == rootComponents
        else { return .outsideWhitelist }

        guard let attributes = try? FileManager.default.attributesOfItem(atPath: candidate.path) else {
            return .missing
        }
        if (attributes[.type] as? FileAttributeType) == .typeSymbolicLink { return .isSymlink }

        if components.dropFirst(rootComponents.count).contains(where: isProtected) { return .protectedName }
        return nil
    }

    /// True when `url` (parent resolved) is a strict descendant of the resolved `root`.
    static func isStrictDescendant(_ url: URL, of root: URL) -> Bool {
        guard let resolvedRoot = resolvedRoot(root) else { return false }
        let rootComponents = resolvedRoot.pathComponents
        let components = candidateURL(for: url).pathComponents
        return components.count > rootComponents.count && Array(components.prefix(rootComponents.count)) == rootComponents
    }

    /// True when `url` or any folder above it is a project container (`.fcpbundle`, `.prproj`, ...), by name.
    static func isInsideProjectContainer(_ url: URL) -> Bool {
        url.pathComponents.contains { protectedExtensions.contains(($0.lowercased() as NSString).pathExtension) }
    }

    /// True when `url` is a real directory (a symlink is not followed and does not count).
    static func isRealDirectory(_ url: URL) -> Bool {
        guard let type = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.type] as? FileAttributeType
        else { return false }
        return type == .typeDirectory
    }

    /// True when something (including a dangling symlink) exists at the path itself.
    static func exists(_ url: URL) -> Bool {
        (try? FileManager.default.attributesOfItem(atPath: url.path)) != nil
    }

    private static func isProtected(_ name: String) -> Bool {
        let lowered = name.lowercased()
        return protectedNames.contains(lowered)
            || protectedPrefixes.contains { lowered.hasPrefix($0) }
            || protectedExtensions.contains((lowered as NSString).pathExtension)
    }
}
