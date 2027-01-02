import Foundation

/// A conversation about one topic. Each topic has its own, and the tutor is told the topic's name and, if she agreed, what the app remembers.
public final class TopicChat: TutorChat {
    public static let starters = ["Explain the basics", "Quiz me", "What do people mix up here?"]
    public let topicID, topic: String

    public init(topicID: String, topic: String, study: StudyModel, service: any TutorService, sharing: TutorSharing? = nil) {
        (self.topicID, self.topic) = (topicID, topic)
        // Saved with the messages, so never change it.
        super.init(conversationID: "topic.\(topicID)", study: study, service: service, sharing: sharing)
    }

    public override var placeholder: String { "Ask about \(topic.lowercasedFirst)" }
    public override var disclosure: String {
        "Sending shares the topic’s name, this conversation, \(sharedWithEveryMessage) with OpenAI. It uses your ChatGPT plan."
    }
    public override var subject: String? { topic }
    public override var starters: [String] { Self.starters }

    public override var instructions: String {
        instructions(subject: topic, record: memory == nil
            ? "You know nothing about what the student has studied or answered. Do not claim or imply anything about it."
            : "What the app remembers below is all you know about what the student has studied or answered. Do not claim or imply anything else about it.")
    }

    public func clear() {
        do { try study.store.deleteMessages(in: conversationID) } catch { study.saveFailed = true; return }
        startOver(as: conversationID)
    }
}
