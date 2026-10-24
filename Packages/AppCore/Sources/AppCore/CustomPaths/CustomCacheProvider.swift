import Foundation

/// Which application's cache a user-chosen folder holds. Decides how its direct children are classified
/// and which running applications block cleaning; the folder itself is chosen by the user.
public enum CustomCacheKind: String, Sendable, Codable, CaseIterable {
    case capCut
    case adobeMediaCache
    case afterEffectsDiskCache

    var displayName: String {
        switch self {
        case .capCut: "CapCut"
        case .adobeMediaCache: "Adobe Media Cache"
        case .afterEffectsDiskCache: "After Effects Disk Cache"
        }
    }

    /// In a folder the user chose, CapCut's generic resource folders (`music`, `image`, ...) are never cleaned:
    /// the same names may hold the user's own audio and stills, and a name cannot tell them apart.
    func safety(ofItemNamed name: String) -> CacheSafety {
        switch self {
        case .capCut:
            Self.genericCapCutNames.contains(name.lowercased()) ? .unknown : CapCutCachePolicy.safety(ofItemNamed: name)
        case .adobeMediaCache: AdobeCachePolicy.mediaSafety(ofItemNamed: name)
        case .afterEffectsDiskCache: AdobeCachePolicy.afterEffectsSafety(ofItemNamed: name)
        }
    }

    /// Names too common to prove a folder is this cache (`music`, `image`): a user's own folders may use them.
    private static let genericCapCutNames: Set<String> = ["music", "image", "effect", "onlinematerial"]

    /// `true` for a safe-to-clear name; generic names already classify as `.unknown`, so a folder holding only
    /// those is not recognised as this cache.
    func isSignatureName(_ name: String) -> Bool {
        safety(ofItemNamed: name) == .safeToClear
    }

    func summary(ofItemNamed name: String) -> String {
        guard safety(ofItemNamed: name) == .safeToClear else {
            return safety(ofItemNamed: name) == .protected
                ? "Может содержать данные проектов, не трогаем." : "Неизвестная папка, не трогаем."
        }
        switch self {
        case .capCut: return CapCutCachePolicy.summary(ofItemNamed: name)
        case .adobeMediaCache: return "Кеш медиа Premiere Pro и After Effects; пересоздаётся при открытии проекта."
        case .afterEffectsDiskCache: return "Disk Cache After Effects: просчитанные кадры превью; пересоздаётся при предпросмотре."
        }
    }

    var bundleIDs: (main: String?, additional: [String]) {
        switch self {
        case .capCut: (CapCutCachePolicy.bundleID, [])
        case .adobeMediaCache: (nil, AdobeCachePolicy.sharedBundleIDs)
        case .afterEffectsDiskCache: (nil, AdobeCachePolicy.afterEffectsBundleIDs)
        }
    }
}

/// A cache folder the user added by hand (an external SSD, a non-standard location).
public struct CustomCachePath: Sendable, Codable, Hashable {
    public let kind: CustomCacheKind
    /// Absolute path of the cache folder, as chosen.
    public let path: String

    public init(kind: CustomCacheKind, url: URL) {
        self.kind = kind
        path = url.path
    }

    public var url: URL { URL(fileURLWithPath: path, isDirectory: true) }
}

/// Cache provider for a `CustomCachePath`. Its root is only trusted after `CustomPathValidator` accepted it,
/// which is why the initializer is failable and there is no way to build one around an unchecked folder.
public struct CustomCacheProvider: CacheProvider {
    public let id: String
    public let displayName: String
    public let location: CacheLocation
    public let kind: CustomCacheKind

    /// `nil` unless `validator` accepts `path`; the provider then uses the resolved folder.
    public init?(path: CustomCachePath, validator: CustomPathValidator) {
        guard case .success(let root) = validator.validate(path.url, kind: path.kind) else { return nil }
        kind = path.kind
        id = "custom-\(path.kind.rawValue)-\(Self.stableHash(root.path))"
        displayName = "\(path.kind.displayName) (\(root.lastPathComponent))"
        let bundles = path.kind.bundleIDs
        location = CacheLocation(
            rootURL: root, appBundleID: bundles.main, displayName: displayName, additionalBundleIDs: bundles.additional
        )
    }

    /// `true` while the root is still the folder that was validated: a real folder (not swapped for a symlink),
    /// and still in an acceptable place. `CleaningService` asks before every plan and stage.
    public var isRootStillTrusted: Bool {
        guard case .success(let resolved) = CustomPathValidator().validate(location.rootURL) else { return false }
        return resolved.pathComponents == location.rootURL.pathComponents
    }

    public func scan() async throws -> ProviderScan {
        let root = location.rootURL
        guard isRootStillTrusted else { throw CustomPathRejection.doesNotExist }
        let children = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        var categories: [CacheCategory] = []
        for url in children where PathValidator.isRealDirectory(url) {
            let name = url.lastPathComponent
            if kind == .adobeMediaCache, name.lowercased() == AdobeCachePolicy.mediaCacheDatabaseName.lowercased() { continue }
            try Task.checkCancellation()
            // Only folders the provider would clean are opened; anything else is listed by name, never walked.
            let isSafe = safety(ofCacheItemNamed: name) == .safeToClear
            let size = isSafe ? DirectorySizer.measure(url) : nil
            categories.append(CacheCategory(
                url: url, name: name, allocatedBytes: size?.allocatedBytes ?? 0, fileCount: size?.fileCount ?? 0,
                safety: safety(ofCacheItemNamed: name), summary: kind.summary(ofItemNamed: name)
            ))
        }
        categories.sort { $0.allocatedBytes != $1.allocatedBytes ? $0.allocatedBytes > $1.allocatedBytes : $0.name < $1.name }
        return ProviderScan(categories: categories, projects: [])
    }

    public func safety(ofCacheItemNamed name: String) -> CacheSafety {
        kind.safety(ofItemNamed: name)
    }

    public func companionItemNames(ofCacheItemNamed name: String) -> [String] {
        guard kind == .adobeMediaCache, name.lowercased() == AdobeCachePolicy.mediaCacheFilesName.lowercased() else { return [] }
        return [AdobeCachePolicy.mediaCacheDatabaseName]
    }

    /// FNV-1a over the path: the same folder always gets the same id, across launches.
    private static func stableHash(_ text: String) -> String {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in text.utf8 { hash = (hash ^ UInt64(byte)) &* 0x0000_0100_0000_01b3 }
        return String(hash, radix: 16)
    }
}
