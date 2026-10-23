import Foundation

/// Where `SafeDeleter` creates the `.pending-<uuid>` undo reservoir for a cache location.
///
/// Whatever the policy, the folder must be on the same volume as the cache root, must not be inside a project
/// bundle (`.fcpbundle`, `.prproj`, `.aep`, `.drp`, ...) and must not be the cache root or inside it.
public enum ReservoirPolicy: Sendable, Hashable {
    /// Next to the cache root, i.e. in its parent folder. Right for caches that live in an application's own
    /// data folder (CapCut). Refused when the parent is itself a project bundle or lives inside one.
    case siblingOfRoot
    /// In this existing folder, for caches that live inside a project bundle (Final Cut Pro render files).
    case explicit(URL)
}
