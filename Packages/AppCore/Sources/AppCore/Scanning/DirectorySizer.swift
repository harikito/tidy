import Foundation

/// Result of measuring one file or directory tree.
struct DirectoryMeasurement: Sendable, Equatable {
    var allocatedBytes: Int64 = 0
    var fileCount: Int = 0
    var skippedCount: Int = 0
}

/// Synchronous, read-only size calculation. Call it from a background task, never from the main actor.
///
/// Sizes use `totalFileAllocatedSizeKey` (real on-disk usage including APFS block rounding),
/// falling back to `fileAllocatedSizeKey` and then `fileSize`. Symbolic links are never followed
/// and never counted, so a link cannot pull unrelated folders (e.g. user projects) into a total.
enum DirectorySizer {
    private static let keys: [URLResourceKey] = [
        .isRegularFileKey, .isSymbolicLinkKey, .isDirectoryKey,
        .totalFileAllocatedSizeKey, .fileAllocatedSizeKey, .fileSizeKey
    ]

    static func measure(_ root: URL) -> DirectoryMeasurement {
        var result = DirectoryMeasurement()
        let keySet = Set(keys)

        guard let rootValues = try? root.resourceValues(forKeys: keySet) else {
            result.skippedCount = 1
            return result
        }
        if rootValues.isSymbolicLink == true {
            result.skippedCount = 1
            return result
        }
        if rootValues.isRegularFile == true {
            add(rootValues, to: &result)
            return result
        }
        guard rootValues.isDirectory == true else {
            result.skippedCount = 1
            return result
        }

        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: keys,
            options: [],
            errorHandler: { _, _ in true } // keep going past unreadable items
        ) else {
            result.skippedCount = 1
            return result
        }

        while let item = enumerator.nextObject() as? URL {
            if Task.isCancelled { break }
            guard let values = try? item.resourceValues(forKeys: keySet) else {
                result.skippedCount += 1
                continue
            }
            if values.isSymbolicLink == true {
                enumerator.skipDescendants()
                result.skippedCount += 1
                continue
            }
            if values.isRegularFile == true {
                add(values, to: &result)
            }
        }
        return result
    }

    private static func add(_ values: URLResourceValues, to result: inout DirectoryMeasurement) {
        let size = values.totalFileAllocatedSize ?? values.fileAllocatedSize ?? values.fileSize ?? 0
        result.allocatedBytes += Int64(size)
        result.fileCount += 1
    }
}
