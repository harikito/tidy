import Foundation

/// A change reported by a file-system watcher for one cache root.
public enum WatchEvent: Sendable, Equatable {
    /// Something changed at or below these paths.
    case changed([URL])
    /// The watcher lost track (dropped events, root moved or appeared): everything must be re-read.
    case fullRescan
}

/// Watches one cache root. Implemented on FSEvents in production and by a fake in tests.
public protocol CacheWatching: Sendable {
    /// Events for `root` until the stream is cancelled. Watching never reads or changes file contents.
    func events(watching root: URL) -> AsyncStream<WatchEvent>
}

/// Turns file-system paths into the top-level cache folder they belong to.
public enum CacheEventMapper {
    /// What a batch of events means for the cache at `root`.
    public struct Impact: Sendable, Equatable {
        /// Names of top-level cache folders that changed.
        public var dirtyCategories: Set<String> = []
        /// The root itself changed (or was reported lost): every category is suspect.
        public var needsFullRescan = false

        public var isEmpty: Bool { dirtyCategories.isEmpty && !needsFullRescan }
    }

    public static func impact(of event: WatchEvent, root: URL) -> Impact {
        switch event {
        case .fullRescan:
            return Impact(needsFullRescan: true)
        case .changed(let urls):
            var impact = Impact()
            let rootComponents = root.resolvingSymlinksInPath().standardizedFileURL.pathComponents
            for url in urls {
                let components = url.resolvingSymlinksInPath().standardizedFileURL.pathComponents
                if components.count <= rootComponents.count {
                    // The root or one of its parents: only matters when it is on the way to the root.
                    if Array(rootComponents.prefix(components.count)) == components { impact.needsFullRescan = true }
                } else if Array(components.prefix(rootComponents.count)) == rootComponents {
                    impact.dirtyCategories.insert(components[rootComponents.count])
                }
            }
            return impact
        }
    }
}
