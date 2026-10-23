import Foundation

public enum DeletionError: Error, Equatable, Sendable {
    /// The plan has no items.
    case nothingToDelete
    /// The cache root is missing, not a directory, or too broad to be trusted (filesystem root, home folder).
    case invalidLocation(URL)
    /// An item failed validation at stage time (the plan was stale or forged).
    case planRejected(URL, RejectionReason)
    /// The item is on a different volume than `.pending`, so a move would not be an atomic rename.
    case crossVolume(URL)
    /// The owning application is running; restoring files into a running app is refused.
    case appRunning
    case stageFailed(URL, String)
    /// Not a single planned item could be moved (all locked, unreadable or already gone); nothing changed.
    case nothingStaged([SkippedItem])
    /// `cancelStaging()` stopped a stage in progress; every moved item was put back.
    case cancelled
    /// Another stage is still running on this deleter.
    case stagingInProgress
    case unknownReceipt(UUID)
    case invalidState(UUID, DeletionReceipt.Status)
    /// Something already exists at the original location, undo refuses to overwrite it.
    case restoreConflict(URL)
    case restoreFailed(URL, String)
    /// The pending folder is not where `SafeDeleter` created it.
    case unsafePendingLocation(URL)
    /// The undo reservoir would land inside a project bundle, inside the cache root, or in an unusable folder.
    case unsafeReservoirLocation(URL)
    case commitFailed(URL, String)
}
