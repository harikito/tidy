import CoreServices
import Foundation

/// `CacheWatching` on FSEvents: one recursive stream per root, delivered on a private dispatch queue.
///
/// If the root does not exist yet, the nearest existing parent is watched and only events on the way to the
/// root (or inside it) are reported, as a full rescan.
public struct FSEventsCacheWatcher: CacheWatching {
    /// FSEvents coalescing window; the app-level debounce (`RefreshScheduler`) is much longer.
    public let latency: TimeInterval

    public init(latency: TimeInterval = 1) { self.latency = latency }

    public func events(watching root: URL) -> AsyncStream<WatchEvent> {
        let latency = latency
        return AsyncStream { continuation in
            let session = Session(root: root, continuation: continuation)
            guard session.start(latency: latency) else {
                continuation.finish()
                return
            }
            continuation.onTermination = { _ in session.stop() }
        }
    }

    private final class Session: @unchecked Sendable {
        private let root: URL
        private let continuation: AsyncStream<WatchEvent>.Continuation
        private let queue = DispatchQueue(label: "app.cache-watcher", qos: .utility)
        private var stream: FSEventStreamRef?
        private var retainedSelf: Unmanaged<Session>?

        init(root: URL, continuation: AsyncStream<WatchEvent>.Continuation) {
            self.root = root
            self.continuation = continuation
        }

        func start(latency: TimeInterval) -> Bool {
            let target = Self.nearestExistingFolder(of: root)
            retainedSelf = Unmanaged.passRetained(self)
            var context = FSEventStreamContext(
                version: 0, info: retainedSelf?.toOpaque(), retain: nil, release: nil, copyDescription: nil
            )
            let callback: FSEventStreamCallback = { _, info, count, paths, flags, _ in
                guard let info else { return }
                let session = Unmanaged<Session>.fromOpaque(info).takeUnretainedValue()
                let urls = unsafeBitCast(paths, to: NSArray.self) as? [String] ?? []
                let flagBuffer = UnsafeBufferPointer(start: flags, count: count)
                session.handle(paths: urls, flags: Array(flagBuffer))
            }
            let flags = UInt32(kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagNoDefer)
            guard let stream = FSEventStreamCreate(
                nil, callback, &context, [target.path] as CFArray,
                FSEventStreamEventId(kFSEventStreamEventIdSinceNow), latency, flags
            ) else {
                retainedSelf?.release()
                retainedSelf = nil
                return false
            }
            self.stream = stream
            FSEventStreamSetDispatchQueue(stream, queue)
            guard FSEventStreamStart(stream) else {
                stop()
                return false
            }
            return true
        }

        func stop() {
            queue.sync {
                guard let stream else { return }
                FSEventStreamStop(stream)
                FSEventStreamInvalidate(stream)
                FSEventStreamRelease(stream)
                self.stream = nil
                retainedSelf?.release()
                retainedSelf = nil
            }
        }

        private func handle(paths: [String], flags: [FSEventStreamEventFlags]) {
            let lost = FSEventStreamEventFlags(
                kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagUserDropped
                    | kFSEventStreamEventFlagKernelDropped | kFSEventStreamEventFlagRootChanged
            )
            if flags.contains(where: { $0 & lost != 0 }) {
                continuation.yield(.fullRescan)
                return
            }
            // Same normalisation as the mapper (FSEvents reports `/private/var/...`, Foundation resolves to `/var/...`).
            let urls = paths.map { URL(fileURLWithPath: $0) }
            let relevant = urls.filter { !CacheEventMapper.impact(of: .changed([$0]), root: root).isEmpty }
            if !relevant.isEmpty { continuation.yield(.changed(relevant)) }
        }

        private static func nearestExistingFolder(of url: URL) -> URL {
            var candidate = url.resolvingSymlinksInPath().standardizedFileURL
            while candidate.path != "/", !FileManager.default.fileExists(atPath: candidate.path) {
                candidate = candidate.deletingLastPathComponent()
            }
            return candidate
        }
    }
}
