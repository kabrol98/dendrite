#if DEBUG
import DendriteCore
import Foundation

/// The shipped ideas for a `-demo` launch. Its sums aren't in the tag files, so they take turns on the first two ideas of their topic.
enum DemoIdeas {
    static func file(_ data: Data, _ questions: [BankQuestion]) -> Data? {
        guard var file = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let topics = file["topics"] as? [String: [[String: Any]]] else { return nil }
        var (turns, tags) = ([String: Int](), [String: String]())
        for question in questions {
            guard let ideas = topics[question.topicID], ideas.count > 1, let id = ideas[turns[question.topicID, default: 0] % 2]["id"] as? String else { continue }
            tags[question.id] = "\(question.topicID).\(id)"
            turns[question.topicID, default: 0] += 1
        }
        file["questions"] = tags
        return try? JSONSerialization.data(withJSONObject: file)
    }
}
#endif
