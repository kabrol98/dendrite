import Foundation

/// How many questions to make. The numbers are explained in docs/tasks/002-study-sessions.md.
public enum SessionLength: Int, CaseIterable, Sendable {
    case five = 5, fifteen = 15, thirty = 30

    /// Questions in a full session.
    public var questions: Int { rawValue }
    /// Asked for in the draft, so that a few can fail the checks.
    public var drafted: Int { questions + 2 + questions / 5 }
    /// Fewer than this is a failure, not a session.
    public var minimum: Int { (questions + 1) / 2 }
}

/// Everything a session is generated from. Only these values are sent to the provider, and there is no place in it for
/// anything about the student.
public struct SessionRequest: Hashable, Sendable {
    /// One of the app's own fact cards, sent as background.
    public struct Fact: Codable, Hashable, Sendable { public let question, answer, explanation: String }

    public static let maximumFacts = 40

    /// A broad topic's ID and name in the syllabus.
    public let topicID, topic: String
    /// The names of the narrower topics under it.
    public let subtopics: [String]
    public let facts: [Fact]
    /// Prompts already in the bank, whether or not the student has seen them. Newest last.
    public let existing: [String]
    /// Also in the bank, but waiting in a timed section. Never sent, and only compared with the drafts here.
    public let held: [String]
    public let length: SessionLength
    /// How many questions the bank has under each subtopic's name. Never sent, and only used in `pick`.
    private let counts: [String: Int]

    /// `nil` unless `topicID` is a broad topic. Cards without a page on an allowed site are left out.
    public init?(topicID: String, syllabus: Syllabus, cards: [FactCard] = [], existing: [String] = [], held: [String] = [], counts: [String: Int] = [:], length: SessionLength) {
        guard let entry = syllabus.topics.first(where: { $0.id == topicID && $0.parentID == nil }) else { return nil }
        (self.topicID, topic, self.existing, self.held, self.counts, self.length) = (topicID, entry.name, existing, held, counts, length)
        subtopics = syllabus.topics.filter { $0.id != topicID && syllabus.broadTopic(of: $0.id)?.id == topicID }.map(\.name)
        facts = cards.filter { $0.sources.contains { SourcePolicy.canonical($0.url.absoluteString) != nil } }
            .prefix(Self.maximumFacts).map { Fact(question: $0.prompt, answer: $0.answer, explanation: $0.explanation) }
    }

    /// Takes the topic's prompts from the bank, and keeps those of an open timed section apart.
    public init?(topicID: String, syllabus: Syllabus, cards: [FactCard] = [], bank: BankSnapshot, length: SessionLength) {
        let all = bank.questions.filter { $0.topicID == topicID && $0.passageID == nil }
        self.init(
            topicID: topicID, syllabus: syllabus, cards: cards, existing: all.filter { !bank.heldQuestionIDs.contains($0.id) }.map(\.content.prompt),
            held: all.filter { bank.heldQuestionIDs.contains($0.id) }.map(\.content.prompt),
            counts: Dictionary(all.filter { !$0.isRetired }.map { (SessionScreen.wording($0.content.subtopic), 1) }, uniquingKeysWith: +), length: length)
    }

    /// As many as the session takes. Each time one from the subtopic with the fewest questions, in the bank and picked so far, or else the
    /// earliest: a draft goes through the subtopics in order, so its first ones alone would never reach the last subtopics.
    public func pick(_ questions: [SessionQuestion]) -> [SessionQuestion] {
        var (left, picked, counts) = (questions, [SessionQuestion](), counts)
        func count(_ question: SessionQuestion) -> Int { counts[SessionScreen.wording(question.subtopic)] ?? 0 }
        while picked.count < length.questions, let next = left.indices.min(by: { (count(left[$0]), $0) < (count(left[$1]), $1) }) {
            let question = left.remove(at: next)
            counts[SessionScreen.wording(question.subtopic), default: 0] += 1
            picked.append(question)
        }
        return picked
    }
}

/// A page the provider's search returned. Show it as a clickable link beside what it supports.
public struct SessionSource: Codable, Hashable, Sendable {
    public let title: String
    public let url: URL

    public init(title: String, url: URL) {
        self.title = title
        self.url = url
    }
}

public struct SessionOption: Codable, Hashable, Identifiable, Sendable {
    /// `a` to `d`, in display order. Unique within one question.
    public let id: String
    public let text: String

    public init(id: String, text: String) {
        self.id = id
        self.text = text
    }
}

public struct SessionQuestion: Codable, Hashable, Identifiable, Sendable {
    /// Unique across sessions and never reassigned.
    public let id: String
    public let subtopic: String
    public let prompt: String
    public let options: [SessionOption]
    public let keyID: String
    public let hint: String
    public let explanation: String
    /// Never empty.
    public let sources: [SessionSource]

    public init(
        id: String, subtopic: String, prompt: String, options: [SessionOption], keyID: String,
        hint: String, explanation: String, sources: [SessionSource]
    ) {
        self.id = id
        self.subtopic = subtopic
        self.prompt = prompt
        self.options = options
        self.keyID = keyID
        self.hint = hint
        self.explanation = explanation
        self.sources = sources
    }
}

/// A generated session. Call it "source-checked" and nothing stronger: a second model pass agreed with each answer
/// and a third with its hint and explanation, which reduces mistakes but does not rule them out.
public struct StudySession: Hashable, Sendable {
    public static let label = "Source-checked"

    public let request: SessionRequest
    public let questions: [SessionQuestion]
    /// Why drafted questions were left out, one entry each.
    public let dropped: [SessionDrop]

    public init(request: SessionRequest, questions: [SessionQuestion], dropped: [SessionDrop]) {
        (self.request, self.questions, self.dropped) = (request, questions, dropped)
    }

    /// Fewer questions survived than were asked for.
    public var isShort: Bool { questions.count < request.length.questions }
}

public enum SessionDrop: String, Codable, Hashable, Sendable {
    case malformed, duplicateOptions, duplicateQuestion, badSource
    case unchecked, wrongKey, flagged, badHint, badExplanation
}
