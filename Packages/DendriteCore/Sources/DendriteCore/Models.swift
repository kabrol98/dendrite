public struct Topic: Hashable, Sendable {
    public var id: String
    public var aliases: [String]
    public var sectionTags: [String]

    public init(id: String, aliases: [String] = [], sectionTags: [String] = []) {
        self.id = id
        self.aliases = aliases
        self.sectionTags = sectionTags
    }
}

/// Reads as a sentence: `from` `predicate` `to`.
public struct TopicEdge: Hashable, Sendable {
    public var from: String
    public var predicate: String
    public var to: String

    public init(from: String, predicate: String, to: String) {
        self.from = from
        self.predicate = predicate
        self.to = to
    }
}

public struct Curriculum: Hashable, Sendable {
    public var topics: [Topic]
    public var edges: [TopicEdge]

    public init(topics: [Topic] = [], edges: [TopicEdge] = []) {
        self.topics = topics
        self.edges = edges
    }
}

public enum CardDirection: String, Hashable, Sendable { case forward, reverse }

/// One stable card per concept, direction and skill. The ID is opaque.
public struct ReviewCard: Hashable, Sendable {
    public var id: String
    public var topicID: String
    public var direction: CardDirection
    public var skill: String

    public init(id: String, topicID: String, direction: CardDirection, skill: String) {
        self.id = id
        self.topicID = topicID
        self.direction = direction
        self.skill = skill
    }
}

public enum Assistance: String, Hashable, Sendable { case none, hint, afterReveal }
public enum Confidence: String, Hashable, Sendable { case low, medium, high }

public enum AttemptResponse: Hashable, Sendable {
    /// `optionID` holds the text typed when the item has no options.
    case answered(optionID: String, isCorrect: Bool, assistance: Assistance)
    case skipped
    /// The answer was shown and the student did not answer.
    case revealed

    /// The only response that counts as success.
    public var isIndependentSuccess: Bool {
        if case .answered(_, isCorrect: true, assistance: .none) = self { return true }
        return false
    }

    public var isError: Bool {
        if case .answered(_, isCorrect: false, _) = self { return true }
        return false
    }
}

public struct Attempt: Hashable, Sendable {
    public var itemID: String
    /// Set when the item practises a review card.
    public var cardID: String?
    public var skill: String
    public var format: String
    public var response: AttemptResponse
    public var confidence: Confidence?

    public init(
        itemID: String, cardID: String? = nil, skill: String, format: String,
        response: AttemptResponse, confidence: Confidence? = nil
    ) {
        self.itemID = itemID
        self.cardID = cardID
        self.skill = skill
        self.format = format
        self.response = response
        self.confidence = confidence
    }

    /// Attempts with the same subject test the same thing.
    enum Subject: Hashable { case card(String), item(String) }
    var subject: Subject { cardID.map(Subject.card) ?? .item(itemID) }
}

public enum SelfGrade: String, Hashable, Sendable { case missed, partial, matched }
public enum ObservationSource: String, Hashable, Sendable { case studentLog, practice, tutor, progressImport }

public struct StudyObservation: Hashable, Sendable, Identifiable {
    public enum Body: Hashable, Sendable {
        case exposure
        case attempt(Attempt)
        /// Self-report. Never mixed into scored performance.
        case drawingSelfGrade(itemID: String, grade: SelfGrade)
        /// Withdraws the observation named by `corrects`.
        case retraction
    }

    public var id: String
    public var topicID: String
    public var source: ObservationSource
    /// When the study happened. A correction normally repeats the original's value.
    public var occurred: StudyMoment
    /// When it was logged.
    public var recorded: StudyMoment
    public var body: Body
    /// The observation this one replaces. The original stays in the log.
    public var corrects: String?

    public init(
        id: String, topicID: String, source: ObservationSource, occurred: StudyMoment,
        recorded: StudyMoment? = nil, body: Body, corrects: String? = nil
    ) {
        self.id = id
        self.topicID = topicID
        self.source = source
        self.occurred = occurred
        self.recorded = recorded ?? occurred
        self.body = body
        self.corrects = corrects
    }
}

/// An attempt on a card, as seen by a scheduler.
public struct Review: Hashable, Sendable {
    public var observationID: String
    public var cardID: String
    public var moment: StudyMoment
    public var response: AttemptResponse

    public init(observationID: String, cardID: String, moment: StudyMoment, response: AttemptResponse) {
        self.observationID = observationID
        self.cardID = cardID
        self.moment = moment
        self.response = response
    }
}
