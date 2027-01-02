import Foundation

/// A topic that the student explains to a made-up classmate, and the points the app listens for.
public struct TeachTopic: Hashable, Identifiable, Sendable {
    public struct Point: Hashable, Identifiable, Sendable {
        /// Saved with her place, so never change what one means.
        public let id: String
        /// The right version: a checked claim of the topic's lesson, word for word.
        public let text: String
        /// What she has to say for it to count.
        public let enough: String
        /// Asked if she leaves it out. It doesn't give the answer away.
        public let question: String
        /// The title of the lesson's step that teaches it.
        public let step: String
    }
    public let topicID: String
    /// The first question.
    public let opening: String
    public let points: [Point]
    public var id: String { topicID }

    public func point(_ id: String) -> Point? { points.first { $0.id == id } }
}

/// The topics that ship with the app. Loading fails if any of them is broken. `fixtures/check_teach.py` applies the same rules, and
/// compares each point with its lesson. The format is in curriculum/teach/README.md.
public struct TeachTopics: Sendable {
    /// Names with a meaning of their own in a saved place or a reply.
    public static let opening = "opening", other = "other", none = "none"
    /// In file order.
    public let all: [TeachTopic]

    /// One file for each topic. There may be none.
    public init(syllabus: Syllabus, files: [Data]) throws {
        let broad = Set(syllabus.topics.filter { $0.parentID == nil }.map(\.id))
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        var topics: Set<String> = []
        all = try files.map { data in
            let file = try decoder.decode(File.self, from: data), name = file.topic
            guard broad.contains(name), topics.insert(name).inserted else { throw TeachTopicError.badTopic(name) }
            let ids = Set(file.points.map(\.id))
            guard (3...5).contains(file.points.count), ids.count == file.points.count, ids.isDisjoint(with: [Self.opening, Self.other, Self.none, ""]) else { throw TeachTopicError.badPoints(name) }
            guard file.points.allSatisfy({ $0.claim.hasPrefix("lesson.\(name).claim.") && !$0.sources.isEmpty }) else { throw TeachTopicError.badSource(name) }
            let questions = [file.opening] + file.points.map(\.question), texts = questions + file.points.flatMap { [$0.text, $0.enough, $0.step] }
            guard texts.allSatisfy({ SessionScreen.clean($0) == $0 }), questions.allSatisfy({ $0.hasSuffix("?") }) else { throw TeachTopicError.badText(name) }
            return TeachTopic(topicID: name, opening: file.opening, points: file.points.map { .init(id: $0.id, text: $0.text, enough: $0.enough, question: $0.question, step: $0.step) })
        }
    }

    private struct File: Decodable {
        struct Point: Decodable { let id, claim, step, text, enough, question: String; let sources: [String] }
        let topic, opening: String
        let points: [Point]
    }
}

/// Each names the topic at fault.
public enum TeachTopicError: Error, Equatable {
    /// Not a broad topic, or there twice.
    case badTopic(String)
    /// Not 3 to 5, or an ID that is there twice or means something else.
    case badPoints(String)
    /// Not from a claim of its lesson, or without the claim's pages.
    case badSource(String)
    case badText(String)
}
