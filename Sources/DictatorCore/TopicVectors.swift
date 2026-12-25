import Foundation
import NaturalLanguage
import Synchronization

/// The macOS word model can link vocabulary across topics without sending
/// text away or generating a single word. Its absence is a normal condition.
/// Only the model is shared. The per-passage cache never survives this call.
enum TopicVectors {
    private static let model = Mutex<NLEmbedding?>(NLEmbedding.wordEmbedding(for: .english))
    static var available: Bool { model.withLock { $0 != nil } }

    static func similarities(_ groups: [Set<String>], budgetMS: Double = 35) -> [Double?] {
        let empty = [Double?](repeating: nil, count: groups.count + 1)
        guard groups.count >= 3, groups.count < 512 else { return empty }
        let end = uptime() + budgetMS / 1000
        return model.withLock { embedding in
            guard let embedding else { return empty }
            var cache: [String: [Double]] = [:]
            var result = empty
            var previous = [Double]()
            for (index, words) in groups.enumerated() {
                if uptime() >= end { break }
                var centroid = [Double](), included = 0
                for word in words.sorted().prefix(24) where word.count <= 24 && word.allSatisfy(\.isLetter) {
                    if uptime() >= end { break }
                    let vector: [Double]
                    if let stored = cache[word] { vector = stored }
                    else {
                        vector = embedding.vector(for: word) ?? []
                        cache[word] = vector
                    }
                    guard !vector.isEmpty else { continue }
                    if centroid.isEmpty { centroid = vector }
                    else {
                        guard vector.count == centroid.count else { continue }
                        for i in centroid.indices { centroid[i] += vector[i] }
                    }
                    included += 1
                }
                guard included >= 2 else { previous = []; continue }
                let norm = sqrt(centroid.reduce(0) { $0 + $1 * $1 })
                guard norm.isFinite, norm > 0 else { previous = []; continue }
                for i in centroid.indices { centroid[i] /= norm }
                if centroid.count == previous.count {
                    var similarity = 0.0
                    for i in centroid.indices { similarity += centroid[i] * previous[i] }
                    result[index] = similarity
                }
                previous = centroid
            }
            return result
        }
    }
}
