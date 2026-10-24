import Foundation

/// Read-only lister of project folders (for CapCut: `Projects/com.lveditor.draft/<project>`).
///
/// Only first-level folder metadata is read (name, modification date). Nothing inside a project is listed,
/// opened or measured (rule 9), so `allocatedBytes` is always 0 and the UI shows projects as untouchable.
/// Symlinks are neither followed nor listed. Files and hidden folders (`.recycle_bin`, ...) are not projects.
public struct ProjectReader: Sendable {
    public let projectsURL: URL

    public init(projectsURL: URL) {
        self.projectsURL = projectsURL
    }

    /// Projects sorted by most recently modified first. Empty when the folder does not exist.
    public func projects() -> [ProjectInfo] {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .contentModificationDateKey]
        guard let children = try? FileManager.default.contentsOfDirectory(
            at: projectsURL, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]
        ) else { return [] }

        let projects = children.compactMap { url -> ProjectInfo? in
            guard let values = try? url.resourceValues(forKeys: Set(keys)),
                  values.isSymbolicLink != true, values.isDirectory == true
            else { return nil }
            return ProjectInfo(
                name: url.lastPathComponent,
                url: url,
                lastModified: values.contentModificationDate,
                allocatedBytes: 0
            )
        }
        return projects.sorted {
            ($0.lastModified ?? .distantPast, $1.name) > ($1.lastModified ?? .distantPast, $0.name)
        }
    }
}
