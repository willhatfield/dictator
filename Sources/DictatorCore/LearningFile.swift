import Foundation

/// A versioned private file, separate from both history and preferences.
/// Use a single writer. On bad data the caller must suspend writes, never
/// silently replace the user's previous store with an empty one.
public struct LearningFile: Sendable {
    public let url: URL

    public init(directory: URL) {
        self.url = directory.appendingPathComponent("Personalization", isDirectory: true)
            .appendingPathComponent("Rules.json", isDirectory: false)
    }

    public func load() throws -> LearningLedger {
        guard FileManager.default.fileExists(atPath: url.path) else { return LearningLedger() }
        let values = try url.resourceValues(forKeys: [.fileSizeKey,.isRegularFileKey,.isSymbolicLinkKey])
        guard values.isSymbolicLink != true, values.isRegularFile == true, let size = values.fileSize,
              size <= 4_194_304 else { throw LearningError.unreadable }
        let data = try Data(contentsOf: url)
        struct Header: Decodable { var schema: Int }
        guard try JSONDecoder().decode(Header.self, from: data).schema == LearningLedger.version else {
            throw LearningError.wrongVersion
        }
        let result = try JSONDecoder().decode(LearningLedger.self, from: data)
        try result.checkIntegrity()
        return result
    }

    public func save(_ ledger: LearningLedger) throws {
        let parent = url.deletingLastPathComponent()
        let manager = FileManager.default
        try manager.createDirectory(at: parent, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        guard try parent.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true else {
            throw LearningError.unreadable
        }
        try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: parent.path)
        try ledger.checkIntegrity()
        let data = try JSONEncoder().encode(ledger)
        try data.write(to: url, options: .atomic)
        try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}

