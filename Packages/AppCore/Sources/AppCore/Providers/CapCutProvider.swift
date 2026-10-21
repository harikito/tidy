import Foundation

/// What may be cleaned in CapCut's `User Data/Cache`, and why.
public enum CapCutCachePolicy {
    public static let bundleID = "com.lemon.lvoverseas"

    /// The ONLY folders offered for cleaning. Each is regenerated or re-downloaded by CapCut on demand and
    /// holds no user-authored data; the text is also shown to the user as the folder's summary.
    /// Anything not listed here (and not protected) is `.unknown` and is left alone.
    public static let safeToClear: [(name: String, reason: String)] = [
        ("prerender", "Preview frames CapCut pre-renders; rebuilt when you play the timeline."),
        ("segmentPrerenderCache", "Per-segment preview renders; rebuilt on playback."),
        ("frameThumbnail", "Timeline thumbnails; regenerated when a project opens."),
        ("audioWave", "Audio waveform images; regenerated from the source audio."),
        ("RemuxCache", "Temporary re-packaged copies of imported media; source files are never stored here."),
        ("MotionBlurCache", "Rendered motion-blur frames; recomputed when needed."),
        ("effect", "Downloaded effect packs; fetched again from the network when used."),
        ("image", "Downloaded stock images and stickers; fetched again when used."),
        ("music", "Downloaded music previews; fetched again when played."),
        ("onlineMaterial", "Downloaded online assets; fetched again when used."),
        ("mediaSearch", "Cached media search results; refreshed on the next search."),
        ("ttsTemp", "Temporary text-to-speech audio; regenerated on demand."),
        ("VENetworkPlayer", "Network playback buffers; refilled while streaming."),
    ]

    /// Folders that belong to project data (cloud drafts, import state). Never cleaned.
    public static let protectedNames: Set<String> = ["clouddraft", "importcache3"]

    /// Any name containing this (case-insensitive) is treated as project data.
    public static let protectedFragment = "draft"

    public static func safety(ofItemNamed name: String) -> CacheSafety {
        let lowered = name.lowercased()
        if protectedNames.contains(lowered) || lowered.contains(protectedFragment) { return .protected }
        if safeToClear.contains(where: { $0.name.lowercased() == lowered }) { return .safeToClear }
        return .unknown
    }

    public static func summary(ofItemNamed name: String) -> String {
        switch safety(ofItemNamed: name) {
        case .safeToClear:
            let lowered = name.lowercased()
            return safeToClear.first { $0.name.lowercased() == lowered }?.reason ?? ""
        case .protected: return "May contain project data. Never cleaned."
        case .unknown: return "Not recognised, so it is left alone."
        }
    }
}

/// CapCut (`~/Movies/CapCut/User Data`). Scanning is strictly read-only.
public struct CapCutProvider: CacheProvider {
    public let id = "capcut"
    public let displayName = "CapCut"
    public let location: CacheLocation

    private let scanner: CapCutScanner
    private let projectReader: ProjectReader

    public init(
        userDataURL: URL = CapCutScanner.defaultUserDataURL,
        bundleID: String = CapCutCachePolicy.bundleID,
        maxConcurrentTasks: Int = 4
    ) {
        scanner = CapCutScanner(userDataURL: userDataURL, maxConcurrentTasks: maxConcurrentTasks)
        projectReader = ProjectReader(
            projectsURL: userDataURL.appendingPathComponent("Projects/com.lveditor.draft", isDirectory: true)
        )
        location = CacheLocation(rootURL: scanner.cacheURL, appBundleID: bundleID, displayName: "CapCut")
    }

    public func scan() async throws -> ProviderScan {
        let result = try await scanner.scan()
        let categories = result.entries.map { entry in
            CacheCategory(
                url: entry.url,
                name: entry.name,
                allocatedBytes: entry.allocatedBytes,
                fileCount: entry.fileCount,
                safety: CapCutCachePolicy.safety(ofItemNamed: entry.name),
                summary: CapCutCachePolicy.summary(ofItemNamed: entry.name)
            )
        }
        return ProviderScan(categories: categories, projects: projectReader.projects())
    }

    public func safety(ofCacheItemNamed name: String) -> CacheSafety {
        CapCutCachePolicy.safety(ofItemNamed: name)
    }
}
