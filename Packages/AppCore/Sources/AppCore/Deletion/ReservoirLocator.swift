import Foundation

/// Resolves and vets the folder that holds `.pending-<uuid>` for a `CacheLocation`. Reads the file system only.
enum ReservoirLocator {
    /// The resolved reservoir parent for `location`, whose cache root has already been resolved to `root`.
    static func parent(for location: CacheLocation, resolvedRoot root: URL) throws -> URL {
        let candidate: URL
        switch location.reservoirPolicy {
        case .siblingOfRoot:
            candidate = root.deletingLastPathComponent()
        case .explicit(let url):
            candidate = url.resolvingSymlinksInPath().standardizedFileURL
            guard candidate.pathComponents.count >= 3, PathValidator.isRealDirectory(candidate) else {
                throw DeletionError.unsafeReservoirLocation(url)
            }
        }

        let rootComponents = root.pathComponents
        let components = candidate.pathComponents
        let isRootOrInsideIt = components.count >= rootComponents.count
            && Array(components.prefix(rootComponents.count)) == rootComponents
        guard !PathValidator.isInsideProjectContainer(candidate), !isRootOrInsideIt else {
            throw DeletionError.unsafeReservoirLocation(candidate)
        }
        return candidate
    }
}
