import Foundation

/// A running copy of the app, as seen by a starting one (same bundle ID, any path).
public struct RunningInstance: Sendable, Equatable {
    public let pid: Int32
    public let launchDate: Date?

    public init(pid: Int32, launchDate: Date?) {
        self.pid = pid
        self.launchDate = launchDate
    }
}

/// Decides at start-up whether this copy goes on or hands over to one that is already running, so the menu
/// bar never shows two icons. Pure: no AppKit, tested without UI.
public enum SingleInstancePolicy {
    public enum Decision: Sendable, Equatable {
        case proceed
        /// Another copy keeps running; ask it to show its panel and quit this one.
        case yieldToExisting
    }

    /// The older copy stays: earlier `launchDate` wins, equal (or both unknown) dates go to the smaller pid.
    /// A copy without a launch date counts as the newer one when the other has a date. This copy's own pid in
    /// `running` is ignored. `isExempt` (sandbox, state gallery) never yields.
    public static func decide(running: [RunningInstance], ownPID: Int32, ownLaunchDate: Date?, isExempt: Bool) -> Decision {
        guard !isExempt else { return .proceed }
        let others = running.filter { $0.pid != ownPID }
        let ownIsOlder: (RunningInstance) -> Bool = { other in
            switch (ownLaunchDate, other.launchDate) {
            case let (own?, theirs?) where own != theirs: return own < theirs
            case (.some, nil): return true
            case (nil, .some): return false
            default: return ownPID < other.pid
            }
        }
        return others.allSatisfy(ownIsOlder) ? .proceed : .yieldToExisting
    }
}

/// `APP_DEBUG_PANEL_SIZE="360x300"`: a quick way to compare panel sizes in a Debug run.
public enum PanelSizeOverride {
    public static let widthRange: ClosedRange<Double> = 280...420
    public static let heightRange: ClosedRange<Double> = 240...440

    /// `nil` for anything that is not "WIDTHxHEIGHT" with both numbers inside the ranges.
    public static func parse(_ text: String?) -> CGSize? {
        guard let text else { return nil }
        let parts = text.trimmingCharacters(in: .whitespaces).lowercased().split(separator: "x", omittingEmptySubsequences: false)
        guard parts.count == 2, let width = Double(parts[0]), let height = Double(parts[1]),
              widthRange.contains(width), heightRange.contains(height) else { return nil }
        return CGSize(width: width, height: height)
    }
}
