import Foundation

/// What may be cleaned in CapCut's `User Data/Cache`, and why.
public enum CapCutCachePolicy {
    public static let bundleID = "com.lemon.lvoverseas"

    /// The ONLY folders offered for cleaning. Each is regenerated or re-downloaded by CapCut on demand and
    /// holds no user-authored data; the text is also shown to the user as the folder's summary.
    /// Anything not listed here (and not protected) is `.unknown` and is left alone.
    public static let safeToClear: [(name: String, reason: String)] = [
        ("prerender", L10n.string("capcut.folder.prerender")),
        ("segmentPrerenderCache", L10n.string("capcut.folder.segmentPrerenderCache")),
        ("frameThumbnail", L10n.string("capcut.folder.frameThumbnail")),
        ("audioWave", L10n.string("capcut.folder.audioWave")),
        ("RemuxCache", L10n.string("capcut.folder.RemuxCache")),
        ("MotionBlurCache", L10n.string("capcut.folder.MotionBlurCache")),
        ("effect", L10n.string("capcut.folder.effect")),
        ("image", L10n.string("capcut.folder.image")),
        ("music", L10n.string("capcut.folder.music")),
        ("onlineMaterial", L10n.string("capcut.folder.onlineMaterial")),
        ("mediaSearch", L10n.string("capcut.folder.mediaSearch")),
        ("ttsTemp", L10n.string("capcut.folder.ttsTemp")),
        ("VENetworkPlayer", L10n.string("capcut.folder.VENetworkPlayer")),
    ]

    /// Short warnings shown next to safe folders whose content costs a noticeable re-download.
    public static var notes: [String: String] { ["effect": L10n.string("capcut.note.effect")] }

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
        case .protected: return L10n.string("category.summary.protected")
        case .unknown: return L10n.string("category.summary.unknown")
        }
    }

    public static func note(ofItemNamed name: String) -> String? {
        guard safety(ofItemNamed: name) == .safeToClear else { return nil }
        let lowered = name.lowercased()
        return notes.first { $0.key.lowercased() == lowered }?.value
    }
}

/// CapCut (`~/Movies/CapCut/User Data`). Scanning is strictly read-only.
public struct CapCutProvider: CacheProvider, CacheRootDeclaring {
    /// CapCut's cache. The dev sandbox clone (`Scripts/dev-sandbox.sh`) is a Debug-only rule in
    /// `CacheRootAllowlist.developmentRules`.
    public static var allowlistRules: [CacheRootAllowlist.Rule] {
        let home = CacheRootAllowlist.accountHomeDirectory
        return [.exactly(home.appendingPathComponent("Movies/CapCut/User Data/Cache", isDirectory: true))]
    }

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
                summary: CapCutCachePolicy.summary(ofItemNamed: entry.name),
                note: CapCutCachePolicy.note(ofItemNamed: entry.name)
            )
        }
        return ProviderScan(categories: categories, projects: projectReader.projects())
    }

    public func safety(ofCacheItemNamed name: String) -> CacheSafety {
        CapCutCachePolicy.safety(ofItemNamed: name)
    }
}
