import Foundation

/// How long the student has. The numbers are explained in docs/tasks/002-study-sessions.md.
public enum SessionLength: Int, Codable, CaseIterable, Sendable {
    case ten = 10, twenty = 20, thirty = 30

    /// Questions in a full session: about two minutes each, including the primer and reading explanations.
    public var questions: Int { rawValue / 2 }
    /// Asked for in the draft, so that a few can fail the checks.
    public var drafted: Int { questions + 2 + questions / 5 }
    /// Fewer than this is a failure, not a session.
    public var minimum: Int { (questions + 1) / 2 }
}

/// Everything a session is generated from. Only these values are sent to the provider.
public struct SessionRequest: Codable, Hashable, Sendable {
    public static let maximumTopic = 200
    public static let maximumFocus = 1_000

    public enum Problem: Error, Equatable, Sendable { case emptyTopic, topicTooLong, focusTooLong }

    public let topic: String
    /// What to concentrate on, for example "missed: repressor vs corepressor". Empty when there is nothing.
    public let focus: String
    public let length: SessionLength

    public init(topic: String, focus: String = "", length: SessionLength) throws {
        self.topic = topic.trimmingCharacters(in: .whitespacesAndNewlines)
        self.focus = focus.trimmingCharacters(in: .whitespacesAndNewlines)
        self.length = length
        guard !self.topic.isEmpty else { throw Problem.emptyTopic }
        guard self.topic.count <= Self.maximumTopic else { throw Problem.topicTooLong }
        guard self.focus.count <= Self.maximumFocus else { throw Problem.focusTooLong }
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

/// A short introduction. It has sources, but the second pass does not check it.
public struct SessionPrimer: Codable, Hashable, Sendable {
    public let text: String
    public let sources: [SessionSource]

    public init(text: String, sources: [SessionSource]) {
        self.text = text
        self.sources = sources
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
/// and cited a page, which reduces mistakes but does not rule them out.
public struct StudySession: Codable, Hashable, Identifiable, Sendable {
    public static let label = "Source-checked"

    public let id: String
    public let created: Date
    public let request: SessionRequest
    /// Missing when the drafted primer was unusable or its sources failed the check.
    public let primer: SessionPrimer?
    public let questions: [SessionQuestion]
    /// Why drafted questions were left out, one entry each.
    public let dropped: [SessionDrop]

    public init(
        id: String, created: Date, request: SessionRequest, primer: SessionPrimer?,
        questions: [SessionQuestion], dropped: [SessionDrop]
    ) {
        self.id = id
        self.created = created
        self.request = request
        self.primer = primer
        self.questions = questions
        self.dropped = dropped
    }

    /// Fewer questions survived than the length asks for. Tell the student.
    public var isShort: Bool { questions.count < request.length.questions }
}

public enum SessionDrop: String, Codable, Hashable, Sendable {
    case malformed, duplicateOptions, duplicateQuestion, badSource
    case unchecked, wrongKey, flagged
}
