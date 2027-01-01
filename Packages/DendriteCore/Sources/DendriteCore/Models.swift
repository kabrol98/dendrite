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

    /// The skill of a question that comes straight after the text that teaches it. It is stored with the attempt, so a backup
    /// needs no lesson files to tell. The name must not change.
    static let guidedStep = "guided_step"
    /// A right answer moments after the teaching shows that the text was read, not that the topic is known.
    /// Such an answer is recorded and the topic is covered, but it is no evidence of how well it is known.
    public var countsTowardStrength: Bool { skill != Self.guidedStep }

    /// Attempts with the same subject test the same thing.
    enum Subject: Hashable { case card(String), item(String) }
    var subject: Subject { cardID.map(Subject.card) ?? .item(itemID) }
}

/// The student's own rating. The raw values are stored, so they stay the same when a button is renamed.
public enum SelfGrade: String, CaseIterable, Hashable, Sendable {
    case missed, partial, matched

    /// The one rule for scheduling anything the student rates.
    public var outcome: ReviewOutcome {
        switch self {
        case .matched: .success
        case .partial: .partial
        case .missed: .miss
        }
    }
}

/// What a review means for the schedule, whether it was scored or self-rated.
public enum ReviewOutcome: Hashable, Sendable {
    case success
    /// Starts the intervals over, with no retry on the same day.
    case partial
    /// Starts the intervals over, with a retry after some other cards.
    case miss
}

/// A self-rating as it stands after corrections. Self-report, never mixed into scored performance.
public struct SelfRating: Hashable, Sendable {
    public let observationID: String
    public let itemID: String
    public let moment: StudyMoment
    public let grade: SelfGrade

    /// For a `ReviewQueue` that holds only self-rated items.
    public var review: Review {
        Review(observationID: observationID, cardID: itemID, moment: moment, outcome: grade.outcome)
    }
}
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

/// An attempt on a card or a self-rating, as seen by a scheduler.
public struct Review: Hashable, Sendable {
    public var observationID: String
    public var cardID: String
    public var moment: StudyMoment
    public var outcome: ReviewOutcome

    public init(observationID: String, cardID: String, moment: StudyMoment, outcome: ReviewOutcome) {
        self.observationID = observationID
        self.cardID = cardID
        self.moment = moment
        self.outcome = outcome
    }
}
