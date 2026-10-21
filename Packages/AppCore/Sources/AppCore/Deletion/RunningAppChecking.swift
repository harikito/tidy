import AppKit

/// Answers whether an application is currently running. Abstracted so tests can substitute it.
public protocol RunningAppChecking: Sendable {
    func isRunning(bundleID: String) -> Bool
}

public struct WorkspaceRunningAppChecker: RunningAppChecking {
    public init() {}

    public func isRunning(bundleID: String) -> Bool {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
            .contains { !$0.isTerminated }
    }
}
