import Darwin
import Foundation

/// The single move primitive of `SafeDeleter`: one `renamex_np(2)` that never follows a symlink in either
/// path (`RENAME_NOFOLLOW_ANY`) and never replaces an existing item (`RENAME_EXCL`).
///
/// Parents are resolved with `realpath(3)` right before the call, so a folder swapped for a symlink after
/// validation makes the rename fail instead of landing somewhere else. Metadata, permissions and
/// extended attributes travel with the item because nothing is copied.
enum SafeRename {
    static func move(_ source: URL, to destination: URL) throws {
        let from = try physicalPath(source)
        let to = try physicalPath(destination)
        if renamex_np(from, to, UInt32(RENAME_EXCL | RENAME_NOFOLLOW_ANY)) == 0 { return }
        let code = errno
        guard code == ENOTSUP || code == EINVAL else { throw posixError(code, source) }
        // A volume without RENAME_EXCL support: plain rename after an explicit no-overwrite check.
        guard (try? FileManager.default.attributesOfItem(atPath: to)) == nil else { throw posixError(EEXIST, destination) }
        if rename(from, to) != 0 { throw posixError(errno, source) }
    }

    /// Parent folder through `realpath`, last component kept as is (a symlink item is moved, never followed).
    private static func physicalPath(_ url: URL) throws -> String {
        let parent = url.deletingLastPathComponent().path
        guard let resolved = realpath(parent, nil) else { throw posixError(errno, url) }
        defer { free(resolved) }
        let name = url.lastPathComponent
        guard !name.isEmpty, name != ".", name != "..", !name.contains("/") else { throw posixError(EINVAL, url) }
        return String(cString: resolved) + "/" + name
    }

    private static func posixError(_ code: Int32, _ url: URL) -> NSError {
        NSError(
            domain: NSPOSIXErrorDomain, code: Int(code),
            userInfo: [NSFilePathErrorKey: url.path, NSLocalizedDescriptionKey: String(cString: strerror(code))]
        )
    }
}
