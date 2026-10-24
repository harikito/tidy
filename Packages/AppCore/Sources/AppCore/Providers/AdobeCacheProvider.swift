import Foundation

public enum AdobeProviderError: Error, Equatable, Sendable {
    /// The cache folder does not exist (the application was never run, or its cache was moved).
    case cacheDirectoryNotFound(URL)
    /// The folder is a symlink, or resolves outside the folders Adobe's caches may live in.
    case unsafeCacheLocation(URL)
}

/// What may be cleaned in Adobe's shared caches, and why. Measured on Premiere Pro 2026 / After Effects 2026
/// (`docs/research/editors-summary.md`). Anything not listed as safe is left alone.
public enum AdobeCachePolicy {
    /// Applications that share the Media Cache. A running one blocks deletion; `*` matches by prefix, so
    /// version-suffixed IDs (`com.adobe.PremierePro.26`) are covered without listing every year.
    public static let sharedBundleIDs = [
        "com.adobe.PremierePro.*", "com.adobe.AfterEffects*", "com.adobe.ame.application.*",
        "com.adobe.Audition*", "com.adobe.CharacterAnimator*",
    ]

    /// After Effects' own disk cache is also written by Media Encoder (Dynamic Link renders).
    public static let afterEffectsBundleIDs = ["com.adobe.AfterEffects*", "com.adobe.ame.application.*"]

    public static let mediaCacheFilesName = "Media Cache Files"
    /// The Media Cache database indexes the files above; it is removed with them and never on its own.
    public static let mediaCacheDatabaseName = "Media Cache"

    /// Folders in `Adobe/Common` that hold user work: presets, templates, plug-ins, LUTs, export settings.
    public static let protectedCommonNames: Set<String> = [
        "motion graphics templates", "plug-ins", "luts", "exportsettings", "team projects local hub",
        "content authenticity", "dva",
    ]

    /// Any `Common` item whose name contains one of these (case-insensitive) is treated as user data. Applied
    /// to `Common` only: After Effects' disk cache name contains the computer's name, which may say anything.
    public static let protectedFragments = [
        "preset", "template", "plug", "lut", "setting", "project", "script", "workspace", "profile",
    ]

    /// After Effects writes `Disk Cache - <computer name>.noindex`; the middle part varies and may be non-ASCII.
    static let diskCachePrefix = "disk cache"
    static let diskCacheSuffix = ".noindex"

    public static func isAfterEffectsDiskCacheName(_ name: String) -> Bool {
        let lowered = name.lowercased()
        return lowered.hasPrefix(diskCachePrefix) && lowered.hasSuffix(diskCacheSuffix)
            && !name.contains("/") && name != "." && name != ".."
    }

    public static func mediaSafety(ofItemNamed name: String) -> CacheSafety {
        let lowered = name.lowercased()
        if protectedCommonNames.contains(lowered) || protectedFragments.contains(where: lowered.contains) {
            return .protected
        }
        if lowered == mediaCacheFilesName.lowercased() || lowered == mediaCacheDatabaseName.lowercased() {
            return .safeToClear
        }
        return .unknown
    }

    public static func afterEffectsSafety(ofItemNamed name: String) -> CacheSafety {
        isAfterEffectsDiskCacheName(name) ? .safeToClear : .unknown
    }
}

/// Adobe Premiere Pro / After Effects / Media Encoder caches. One provider per cache folder:
///
/// - `.mediaCache` — `~/Library/Application Support/Adobe/Common`: only `Media Cache Files` together with its
///   database `Media Cache`. Templates, plug-ins, LUTs and other `Common` content are never offered.
/// - `.afterEffectsDiskCache` — `~/Library/Caches/Adobe/After Effects/<version>`: only the
///   `Disk Cache - <computer>.noindex` folder.
///
/// Scanning is read-only and never touches project files or preview folders next to projects.
public struct AdobeCacheProvider: CacheProvider, CacheRootDeclaring {
    public enum Kind: Sendable, Hashable {
        case mediaCache
        case afterEffectsDiskCache(version: String)
    }

    static func commonURL(home: URL) -> URL {
        home.appendingPathComponent("Library/Application Support/Adobe/Common", isDirectory: true)
    }

    static func afterEffectsCachesURL(home: URL) -> URL {
        home.appendingPathComponent("Library/Caches/Adobe/After Effects", isDirectory: true)
    }

    public static var allowlistRules: [CacheRootAllowlist.Rule] {
        let home = CacheRootAllowlist.accountHomeDirectory
        return [.exactly(commonURL(home: home)), .versionedChild(of: afterEffectsCachesURL(home: home))]
    }

    public let kind: Kind
    public let id: String
    public let displayName: String
    public let location: CacheLocation

    /// - Parameter homeURL: the folder `Library` lives in; the real home by default, a temporary copy in tests.
    public init(kind: Kind, homeURL: URL = CacheRootAllowlist.accountHomeDirectory) {
        self.kind = kind
        switch kind {
        case .mediaCache:
            id = "adobe-media"
            displayName = "Adobe Media Cache"
            location = CacheLocation(
                rootURL: Self.commonURL(home: homeURL), appBundleID: nil, displayName: "Adobe Media Cache",
                additionalBundleIDs: AdobeCachePolicy.sharedBundleIDs
            )
        case .afterEffectsDiskCache(let version):
            id = "adobe-ae-\(version)"
            displayName = "After Effects \(version)"
            location = CacheLocation(
                rootURL: Self.afterEffectsCachesURL(home: homeURL).appendingPathComponent(version, isDirectory: true),
                appBundleID: nil, displayName: "After Effects \(version) Disk Cache",
                additionalBundleIDs: AdobeCachePolicy.afterEffectsBundleIDs
            )
        }
    }

    /// Providers for what is actually on disk: the Media Cache (if `Common` exists) and one Disk Cache provider
    /// per version folder of `Caches/Adobe/After Effects` (names must look like `26.0`; symlinks are skipped).
    public static func discover(homeURL: URL = CacheRootAllowlist.accountHomeDirectory) -> [AdobeCacheProvider] {
        var providers: [AdobeCacheProvider] = []
        if PathValidator.isRealDirectory(commonURL(home: homeURL)) {
            providers.append(AdobeCacheProvider(kind: .mediaCache, homeURL: homeURL))
        }
        let versions = (try? FileManager.default.contentsOfDirectory(
            at: afterEffectsCachesURL(home: homeURL), includingPropertiesForKeys: nil
        )) ?? []
        for url in versions.sorted(by: { $0.lastPathComponent < $1.lastPathComponent })
        where CacheRootAllowlist.isVersionName(url.lastPathComponent) && PathValidator.isRealDirectory(url) {
            providers.append(AdobeCacheProvider(kind: .afterEffectsDiskCache(version: url.lastPathComponent), homeURL: homeURL))
        }
        return providers
    }

    public func scan() async throws -> ProviderScan {
        let root = location.rootURL
        guard PathValidator.exists(root) else { throw AdobeProviderError.cacheDirectoryNotFound(root) }
        guard PathValidator.isRealDirectory(root), CacheRootAllowlist.standard.permits(root) else {
            throw AdobeProviderError.unsafeCacheLocation(root)
        }
        let children = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        var categories: [CacheCategory] = []
        for url in children where PathValidator.isRealDirectory(url) {
            let name = url.lastPathComponent
            // The database is part of the Media Cache Files category, never shown or selectable on its own.
            if kind == .mediaCache, name.lowercased() == AdobeCachePolicy.mediaCacheDatabaseName.lowercased() { continue }
            try Task.checkCancellation()
            let size = DirectorySizer.measure(url)
            categories.append(CacheCategory(
                url: url, name: name, allocatedBytes: size.allocatedBytes, fileCount: size.fileCount,
                safety: safety(ofCacheItemNamed: name), summary: summary(ofItemNamed: name),
                note: note(ofItemNamed: name)
            ))
        }
        categories.sort { $0.allocatedBytes != $1.allocatedBytes ? $0.allocatedBytes > $1.allocatedBytes : $0.name < $1.name }
        return ProviderScan(categories: categories, projects: [])
    }

    public func safety(ofCacheItemNamed name: String) -> CacheSafety {
        switch kind {
        case .mediaCache: AdobeCachePolicy.mediaSafety(ofItemNamed: name)
        case .afterEffectsDiskCache: AdobeCachePolicy.afterEffectsSafety(ofItemNamed: name)
        }
    }

    public func companionItemNames(ofCacheItemNamed name: String) -> [String] {
        guard kind == .mediaCache, name.lowercased() == AdobeCachePolicy.mediaCacheFilesName.lowercased() else { return [] }
        return [AdobeCachePolicy.mediaCacheDatabaseName]
    }

    // MARK: - Private

    private func summary(ofItemNamed name: String) -> String {
        switch safety(ofCacheItemNamed: name) {
        case .safeToClear:
            switch kind {
            case .mediaCache:
                return "Кеш медиа Premiere Pro и After Effects (вместе с базой Media Cache); пересоздаётся при открытии проекта."
            case .afterEffectsDiskCache:
                return "Disk Cache After Effects: просчитанные кадры превью; пересоздаётся при предпросмотре."
            }
        case .protected: return "Пресеты, шаблоны, плагины или настройки, не трогаем."
        case .unknown: return "Неизвестная папка, не трогаем."
        }
    }

    private func note(ofItemNamed name: String) -> String? {
        guard safety(ofCacheItemNamed: name) == .safeToClear else { return nil }
        return kind == .mediaCache ? "первое открытие проекта будет медленнее" : "превью пересчитается заново"
    }
}
