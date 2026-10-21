import Foundation

/// Decides when the notch panel opens and closes from pointer enter/exit events.
///
/// Opening is debounced (`openDelay`) so a pointer passing over the zone does nothing; closing waits
/// `closeDelay` after the pointer leaves every zone, and is postponed for as long as `isPinned` returns
/// true (cleaning in progress, undo window open).
@MainActor
public final class HoverIntent {
    public enum Zone: Hashable, Sendable {
        case hitZone
        case panel
    }

    public let openDelay: Duration
    public let closeDelay: Duration
    public var isPinned: () -> Bool = { false }
    public var onOpen: () -> Void = {}
    public var onClose: () -> Void = {}

    public private(set) var isOpen = false
    private var inside: Set<Zone> = []
    var pendingTask: Task<Void, Never>?

    public init(openDelay: Duration = .milliseconds(100), closeDelay: Duration = .milliseconds(300)) {
        self.openDelay = openDelay
        self.closeDelay = closeDelay
    }

    public func pointerEntered(_ zone: Zone) {
        inside.insert(zone)
        cancelPending()
        guard !isOpen else { return }
        let delay = openDelay
        pendingTask = Task { [weak self] in
            do { try await Task.sleep(for: delay) } catch { return }
            guard let self, !self.inside.isEmpty else { return }
            self.open()
        }
    }

    public func pointerExited(_ zone: Zone) {
        inside.remove(zone)
        guard inside.isEmpty else { return }
        cancelPending()
        guard isOpen else { return }
        let delay = closeDelay
        pendingTask = Task { [weak self] in
            while true {
                do { try await Task.sleep(for: delay) } catch { return }
                guard let self, self.isOpen, self.inside.isEmpty else { return }
                if self.isPinned() { continue }
                self.close()
                return
            }
        }
    }

    /// Hotkey: opens or closes immediately, regardless of the pointer.
    public func toggle() {
        isOpen ? close() : open()
    }

    public func open() {
        cancelPending()
        guard !isOpen else { return }
        isOpen = true
        onOpen()
    }

    public func close() {
        cancelPending()
        guard isOpen else { return }
        isOpen = false
        onClose()
    }

    private func cancelPending() {
        pendingTask?.cancel()
        pendingTask = nil
    }
}
