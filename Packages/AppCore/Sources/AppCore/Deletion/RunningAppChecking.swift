import AppKit

/// Answers whether an application is currently running. Abstracted so tests can substitute it.
public protocol RunningAppChecking: Sendable {
    func isRunning(bundleID: String) -> Bool
}

extension RunningAppChecking {
    /// `true` when any application that shares `location`'s cache is running.
    public func isAnyRunning(for location: CacheLocation) -> Bool {
        location.allBundleIDs.contains { isRunning(bundleID: $0) }
    }
}

public struct WorkspaceRunningAppChecker: RunningAppChecking {
    public init() {}

    /// `bundleID` is exact, or a prefix when it ends in `*` (`com.adobe.PremierePro.*`).
    public func isRunning(bundleID: String) -> Bool {
        guard Self.isPattern(bundleID) else {
            return NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
                .contains { !$0.isTerminated }
        }
        return NSWorkspace.shared.runningApplications.contains {
            !$0.isTerminated && Self.matches(pattern: bundleID, bundleID: $0.bundleIdentifier)
        }
    }

    static func isPattern(_ value: String) -> Bool { value.hasSuffix("*") }

    /// Exact match, or prefix match for a pattern ending in `*`. Case-sensitive, like bundle IDs.
    static func matches(pattern: String, bundleID: String?) -> Bool {
        guard let bundleID else { return false }
        guard isPattern(pattern) else { return pattern == bundleID }
        return bundleID.hasPrefix(String(pattern.dropLast()))
    }
}
