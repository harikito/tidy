import Darwin
import Foundation

/// Rules for the `.pending-<uuid>` folders (the undo reservoir) that `SafeDeleter` creates next to a cache
/// root. Read-only: it decides whether a leftover reservoir may be purged, `SafeDeleter` does the removal.
enum UndoReservoir {
    static let prefix = ".pending-"

    enum Verdict: Equatable {
        /// Safe to purge: these are its direct children.
        case purge([URL])
        /// Younger than the cutoff; may still belong to a running undo window.
        case tooRecent
        /// Does not look like something `SafeDeleter` made; left alone and reported.
        case keep(String)
    }

    /// `.pending-` followed by a UUID, exactly as `stage` names it.
    static func isReservoirName(_ name: String) -> Bool {
        name.hasPrefix(prefix) && UUID(uuidString: String(name.dropFirst(prefix.count))) != nil
    }

    /// Name of the cache item a staged child came from: `stage` names children `<index>-<original name>`.
    static func originalName(ofStagedChild name: String) -> String? {
        guard let dash = name.firstIndex(of: "-"), dash != name.startIndex,
              name[..<dash].allSatisfy({ $0.isASCII && $0.isNumber })
        else { return nil }
        let original = name[name.index(after: dash)...]
        return original.isEmpty ? nil : String(original)
    }

    /// A leftover reservoir may be purged only if it is a real folder owned by this user, created before
    /// `cutoff`, and holds nothing but real items whose original names `allowsItemNamed` accepts.
    static func inspect(_ url: URL, createdBefore cutoff: Date, allowsItemNamed: (String) -> Bool) -> Verdict {
        let fileManager = FileManager.default
        guard let attributes = try? fileManager.attributesOfItem(atPath: url.path),
              (attributes[.type] as? FileAttributeType) == .typeDirectory
        else { return .keep("not a real folder") }
        guard (attributes[.ownerAccountID] as? NSNumber)?.uint32Value == getuid() else { return .keep("owned by someone else") }
        let created = (attributes[.creationDate] as? Date) ?? (attributes[.modificationDate] as? Date) ?? .distantFuture
        guard created <= cutoff else { return .tooRecent }

        guard let children = try? fileManager.contentsOfDirectory(at: url, includingPropertiesForKeys: nil, options: [])
        else { return .keep("unreadable") }
        for child in children {
            let type = (try? fileManager.attributesOfItem(atPath: child.path))?[.type] as? FileAttributeType
            guard type == .typeDirectory || type == .typeRegular else { return .keep("unexpected item \(child.lastPathComponent)") }
            guard let original = originalName(ofStagedChild: child.lastPathComponent), allowsItemNamed(original) else {
                return .keep("unexpected item \(child.lastPathComponent)")
            }
        }
        return .purge(children.sorted { $0.lastPathComponent < $1.lastPathComponent })
    }
}
