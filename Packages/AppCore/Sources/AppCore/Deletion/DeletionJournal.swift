import Foundation

/// Append-only JSON Lines log of every deletion operation.
///
/// Logging is best effort: a failed write is swallowed and never aborts the operation being logged.
public struct DeletionJournal: Sendable {
    public struct Event: Codable, Sendable, Equatable {
        public enum Operation: String, Codable, Sendable {
            case plan, reject, stage, skip, undo, commit, recover, purge, error
        }

        public let timestamp: Date
        public let operation: Operation
        public let location: String
        public let receiptID: UUID?
        public let paths: [String]
        public let bytes: Int64?
        public let detail: String?

        public init(
            operation: Operation,
            location: String,
            receiptID: UUID? = nil,
            paths: [String] = [],
            bytes: Int64? = nil,
            detail: String? = nil,
            timestamp: Date = Date()
        ) {
            self.timestamp = timestamp
            self.operation = operation
            self.location = location
            self.receiptID = receiptID
            self.paths = paths
            self.bytes = bytes
            self.detail = detail
        }
    }

    public let fileURL: URL

    public static var defaultFileURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/AppCore/deletions.jsonl", isDirectory: false)
    }

    public init(fileURL: URL = DeletionJournal.defaultFileURL) {
        self.fileURL = fileURL
    }

    public func record(_ event: Event) {
        do {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            var line = try encoder.encode(event)
            line.append(0x0A)

            let fileManager = FileManager.default
            try fileManager.createDirectory(
                at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            if !fileManager.fileExists(atPath: fileURL.path) {
                try line.write(to: fileURL)
                return
            }
            let handle = try FileHandle(forWritingTo: fileURL)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: line)
        } catch {
            // Best effort by design.
        }
    }

    /// Reads the journal back (used by tests and diagnostics). Malformed lines are skipped.
    public func readEvents() -> [Event] {
        guard let data = try? Data(contentsOf: fileURL) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return data.split(separator: 0x0A).compactMap { try? decoder.decode(Event.self, from: Data($0)) }
    }
}
