import Foundation

/// A progress report from `SafeDeleter`, published on `progressUpdates`.
public struct DeletionProgress: Sendable, Equatable {
    public enum Phase: Sendable, Equatable {
        /// Items are being moved into `.pending`.
        case staging
        /// Everything is in `.pending`; the undo window is open.
        case staged
        /// Items in `.pending` are being deleted for good.
        case committing
        case committed
        /// Undo moved everything back.
        case restored
        /// Staging was cancelled; every item was moved back.
        case cancelled
        case failed(String)
    }

    public let receiptID: UUID
    public let phase: Phase
    public let completedItems: Int
    public let totalItems: Int
    public let completedBytes: Int64
    public let totalBytes: Int64

    public init(
        receiptID: UUID, phase: Phase, completedItems: Int, totalItems: Int, completedBytes: Int64, totalBytes: Int64
    ) {
        self.receiptID = receiptID
        self.phase = phase
        self.completedItems = completedItems
        self.totalItems = totalItems
        self.completedBytes = completedBytes
        self.totalBytes = totalBytes
    }

    /// 0...1 by bytes; by item count when the total size is unknown (0); a finished empty batch is 1.
    public var fraction: Double {
        if totalBytes > 0 { return min(1, max(0, Double(completedBytes) / Double(totalBytes))) }
        if totalItems > 0 { return min(1, max(0, Double(completedItems) / Double(totalItems))) }
        switch phase {
        case .staged, .committed: return 1
        default: return 0
        }
    }

    public var isFailure: Bool {
        if case .failed = phase { return true }
        return false
    }
}

/// Builds monotonic `DeletionProgress` values for one batch: completed counts never decrease and never
/// exceed the totals, whatever sizes are reported.
public struct DeletionProgressTracker: Sendable {
    public let receiptID: UUID
    public let totalItems: Int
    public let totalBytes: Int64
    public private(set) var phase: DeletionProgress.Phase
    public private(set) var completedItems = 0
    public private(set) var completedBytes: Int64 = 0

    public init(receiptID: UUID, phase: DeletionProgress.Phase, totalItems: Int, totalBytes: Int64) {
        self.receiptID = receiptID
        self.phase = phase
        self.totalItems = max(0, totalItems)
        self.totalBytes = max(0, totalBytes)
    }

    public var progress: DeletionProgress {
        DeletionProgress(
            receiptID: receiptID, phase: phase, completedItems: completedItems, totalItems: totalItems,
            completedBytes: completedBytes, totalBytes: totalBytes
        )
    }

    /// One more item done.
    public mutating func advance(bytes: Int64) -> DeletionProgress {
        completedItems = min(totalItems, completedItems + 1)
        completedBytes = min(totalBytes, completedBytes + max(0, bytes))
        return progress
    }

    /// Ends the batch. Success phases fill up to the totals; failure and cancel keep the real counts.
    public mutating func finish(_ phase: DeletionProgress.Phase) -> DeletionProgress {
        self.phase = phase
        if phase == .staged || phase == .committed {
            completedItems = totalItems
            completedBytes = totalBytes
        }
        return progress
    }
}
