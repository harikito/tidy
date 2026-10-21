import Foundation
import Observation

/// Result of probing the CapCut folder.
public enum CapCutAccess: Equatable, Sendable {
    case granted
    case notInstalled
    /// macOS refused (EPERM / EACCES, `NSCocoaError` 257 / 513): Full Disk Access is missing.
    case denied
    case unreadable(String)
}

/// Where the user grants Full Disk Access.
public enum PrivacySettings {
    public static let fullDiskAccessURL = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles"
    )
}

/// Classifies file-system errors the way the screens need them.
public enum FileAccessError {
    /// EPERM / EACCES, `NSFileReadNoPermissionError` (257) and `NSFileWriteNoPermissionError` (513), also when nested.
    public static func isPermissionDenied(_ error: NSError) -> Bool {
        if error.domain == NSCocoaErrorDomain,
           [CocoaError.fileReadNoPermission.rawValue, CocoaError.fileWriteNoPermission.rawValue].contains(error.code) {
            return true
        }
        if error.domain == NSPOSIXErrorDomain, [Int(EPERM), Int(EACCES)].contains(error.code) { return true }
        if let underlying = error.userInfo[NSUnderlyingErrorKey] as? NSError { return isPermissionDenied(underlying) }
        return false
    }

    public static func isMissing(_ error: NSError) -> Bool {
        if error.domain == NSCocoaErrorDomain,
           [CocoaError.fileNoSuchFile.rawValue, CocoaError.fileReadNoSuchFile.rawValue].contains(error.code) {
            return true
        }
        if error.domain == NSPOSIXErrorDomain, error.code == Int(ENOENT) { return true }
        if let underlying = error.userInfo[NSUnderlyingErrorKey] as? NSError { return isMissing(underlying) }
        return false
    }
}

/// Lists the top level of the CapCut folder (names only; nothing is opened or read) to see whether macOS lets us in.
public struct CapCutAccessChecker: Sendable {
    public static var defaultRootURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Movies/CapCut", isDirectory: true)
    }

    private let rootURL: URL
    private let listDirectory: @Sendable (URL) throws -> Void

    public init(
        rootURL: URL = CapCutAccessChecker.defaultRootURL,
        listDirectory: @escaping @Sendable (URL) throws -> Void = { url in
            _ = try FileManager.default.contentsOfDirectory(atPath: url.path)
        }
    ) {
        self.rootURL = rootURL
        self.listDirectory = listDirectory
    }

    public func check() -> CapCutAccess {
        do {
            try listDirectory(rootURL)
            return .granted
        } catch {
            let nsError = error as NSError
            if FileAccessError.isPermissionDenied(nsError) { return .denied }
            if FileAccessError.isMissing(nsError) { return .notInstalled }
            return .unreadable(error.localizedDescription)
        }
    }
}

/// State of the access row: nothing shown until the first check finishes.
@MainActor
@Observable
public final class CapCutAccessModel {
    public private(set) var access: CapCutAccess?
    public private(set) var isChecking = false

    @ObservationIgnored private let checker: CapCutAccessChecker

    public init(checker: CapCutAccessChecker = CapCutAccessChecker()) {
        self.checker = checker
    }

    /// "Проверить снова": probes off the main thread and publishes the result.
    public func recheck() async {
        guard !isChecking else { return }
        isChecking = true
        let checker = checker
        let result = await Task.detached { checker.check() }.value
        access = result
        isChecking = false
    }
}
