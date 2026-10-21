import Foundation

public enum CapCutScannerError: Error, Equatable, Sendable {
    /// `User Data/Cache` does not exist (CapCut not installed or never launched).
    case cacheDirectoryNotFound(URL)
    /// The cache folder does not resolve to a location strictly inside `User Data`, or it overlaps `Projects`.
    case unsafeCacheLocation(URL)
}

/// Read-only scanner for CapCut's cache (`~/Movies/CapCut/User Data/Cache`).
///
/// The scanner only ever looks inside `Cache`. `User Data/Projects` (project metadata) is never
/// enumerated, and a `Cache` folder that is a symlink into `Projects` or outside `User Data` is rejected.
/// It performs no deletion; removal belongs to `SafeDeleter`.
public struct CapCutScanner: Sendable {
    public static var defaultUserDataURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Movies/CapCut/User Data", isDirectory: true)
    }

    public let userDataURL: URL
    public let maxConcurrentTasks: Int

    public var cacheURL: URL { userDataURL.appendingPathComponent("Cache", isDirectory: true) }
    public var projectsURL: URL { userDataURL.appendingPathComponent("Projects", isDirectory: true) }

    public init(userDataURL: URL = CapCutScanner.defaultUserDataURL, maxConcurrentTasks: Int = 4) {
        self.userDataURL = userDataURL
        self.maxConcurrentTasks = max(1, maxConcurrentTasks)
    }

    /// Streams entries as soon as each one is measured (completion order, not sorted).
    /// Cancelling the consumer cancels the underlying work.
    public func entries() -> AsyncThrowingStream<CacheEntry, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let children = try childrenToScan()
                    try await measure(children, into: continuation)
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Scans the whole cache and returns entries sorted by size, largest first.
    public func scan() async throws -> CacheScanResult {
        var collected: [CacheEntry] = []
        for try await entry in entries() {
            collected.append(entry)
        }
        try Task.checkCancellation()
        return CacheScanResult(cacheURL: cacheURL, entries: collected)
    }

    // MARK: - Private

    private func measure(
        _ children: [URL],
        into continuation: AsyncThrowingStream<CacheEntry, Error>.Continuation
    ) async throws {
        try await withThrowingTaskGroup(of: CacheEntry?.self) { (group: inout ThrowingTaskGroup<CacheEntry?, Error>) async throws -> Void in
            var iterator = children.makeIterator()
            var inFlight = 0

            func enqueueNext(_ group: inout ThrowingTaskGroup<CacheEntry?, Error>) {
                guard let child = iterator.next() else { return }
                inFlight += 1
                group.addTask { Self.measureEntry(at: child) }
            }

            for _ in 0..<min(maxConcurrentTasks, children.count) {
                enqueueNext(&group)
            }
            while let result = try await group.next() {
                inFlight -= 1
                if let entry = result { continuation.yield(entry) }
                enqueueNext(&group)
            }
        }
    }

    private static func measureEntry(at url: URL) -> CacheEntry? {
        let measurement = DirectorySizer.measure(url)
        if Task.isCancelled { return nil }
        return CacheEntry(
            url: url,
            allocatedBytes: measurement.allocatedBytes,
            fileCount: measurement.fileCount,
            skippedCount: measurement.skippedCount
        )
    }

    /// Validates the cache location and lists its direct children (hidden files included).
    private func childrenToScan() throws -> [URL] {
        let fileManager = FileManager.default
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: cacheURL.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw CapCutScannerError.cacheDirectoryNotFound(cacheURL)
        }

        let resolvedUserData = userDataURL.resolvingSymlinksInPath()
        let resolvedCache = cacheURL.resolvingSymlinksInPath()
        let resolvedProjects = projectsURL.resolvingSymlinksInPath()
        guard Self.isStrictDescendant(resolvedCache, of: resolvedUserData),
              !Self.isInsideOrEqual(resolvedCache, of: resolvedProjects),
              !Self.isInsideOrEqual(resolvedProjects, of: resolvedCache)
        else {
            throw CapCutScannerError.unsafeCacheLocation(cacheURL)
        }

        return try fileManager.contentsOfDirectory(
            at: resolvedCache,
            includingPropertiesForKeys: nil,
            options: []
        )
    }

    private static func isStrictDescendant(_ child: URL, of parent: URL) -> Bool {
        let c = child.standardizedFileURL.pathComponents
        let p = parent.standardizedFileURL.pathComponents
        return c.count > p.count && Array(c.prefix(p.count)) == p
    }

    private static func isInsideOrEqual(_ child: URL, of parent: URL) -> Bool {
        let c = child.standardizedFileURL.pathComponents
        let p = parent.standardizedFileURL.pathComponents
        return c.count >= p.count && Array(c.prefix(p.count)) == p
    }
}
