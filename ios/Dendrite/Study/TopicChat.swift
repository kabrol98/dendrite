import Foundation

/// A conversation about one topic. Each topic has its own, and the tutor is told the topic's name and, if she agreed, what the app remembers.
final class TopicChat: TutorChat {
    static let starters = ["Explain the basics", "Quiz me", "What do people mix up here?"]
    let topicID, topic: String

    init(topicID: String, topic: String, study: StudyModel, service: any TutorService, sharing: TutorSharing? = nil) {
        (self.topicID, self.topic) = (topicID, topic)
        // Saved with the messages, so never change it.
        super.init(conversationID: "topic.\(topicID)", study: study, service: service, sharing: sharing)
    }

    override var placeholder: String { "Ask about \(topic.lowercasedFirst)" }
    override var disclosure: String {
        "Sending shares the topic’s name, this conversation, \(sharedWithEveryMessage) with OpenAI. It uses your ChatGPT plan."
    }
    override var subject: String? { topic }
    override var starters: [String] { Self.starters }

    override var instructions: String {
        instructions(subject: topic, record: memory == nil
            ? "You know nothing about what the student has studied or answered. Do not claim or imply anything about it."
            : "What the app remembers below is all you know about what the student has studied or answered. Do not claim or imply anything else about it.")
    }

    func clear() {
        do { try study.store.deleteMessages(in: conversationID) } catch { study.saveFailed = true; return }
        startOver(as: conversationID)
    }
}
