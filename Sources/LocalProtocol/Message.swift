import Foundation

public enum WireError: Error { case closed, badFrame }
/// Offsets refer to the trimmed raw transcript in UTF-16 units. No duplicate
/// text crosses the pipe. A gap is supporting evidence, never a command.
public struct WordCue: Codable, Sendable, Equatable {
    public var offset: Int
    public var length: Int
    public var pauseMS: Int
    public var confidence: Float
    public init(offset: Int, length: Int, pauseMS: Int = 0, confidence: Float = 1) {
        self.offset = offset
        self.length = length
        self.pauseMS = pauseMS
        self.confidence = confidence
    }
    public func shifted(by units: Int) -> Self {
        var copy = self
        copy.offset += units
        return copy
    }
}

public struct Reply: Codable, Sendable {
    public var text: String
    public var milliseconds: Double
    public var failure: String?
    public var hits: Int
    public var cues: [WordCue]?
    public var hasVoiceDetector: Bool?
    public var rejectedNoise: Bool?
    public init(_ text: String = "", ms: Double = 0, failure: String? = nil, hits: Int = 0, cues: [WordCue]? = nil,
                hasVoiceDetector: Bool? = nil, rejectedNoise: Bool? = nil) {
        self.hasVoiceDetector = hasVoiceDetector
        self.rejectedNoise = rejectedNoise
        self.cues = cues
        self.text = text
        self.milliseconds = ms
        self.failure = failure
        self.hits = hits
    }
}

// One request at a time over anonymous pipes. Payloads are local little-endian Float32 PCM.
public struct Request: Codable {
    public let session: UUID
    public let samples: Int
    public let final: Bool
    public let speechThreshold: Float?
    public init(session: UUID, samples: Int, final: Bool, speechThreshold: Float? = nil) {
        self.speechThreshold = speechThreshold
        self.session = session
        self.samples = samples
        self.final = final
    }
}

extension FileHandle {
    public func readExactly(_ count: Int) throws -> Data {
        guard count >= 0, count <= 512 * 1024 * 1024 else { throw WireError.badFrame }
        var bytes = Data(capacity: count)
        while bytes.count < count {
            guard let next = try read(upToCount: count - bytes.count), !next.isEmpty else { throw WireError.closed }
            bytes.append(next)
        }
        return bytes
    }
    public func receive<T: Decodable>() throws -> T {
        let count = try readExactly(4).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
        return try JSONDecoder().decode(T.self, from: readExactly(Int(count)))
    }
    public func send<T: Encodable>(_ value: T) throws {
        let bytes = try JSONEncoder().encode(value)
        var n = UInt32(bytes.count)
        try write(contentsOf: Data(bytes: &n, count: 4))
        try write(contentsOf: bytes)
    }
}
