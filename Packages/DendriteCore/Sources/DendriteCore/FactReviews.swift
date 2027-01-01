/// One answer to a card. Answers to fact cards are stored as these, apart from `StudyObservation`, whose topics the student
/// can edit. `CardSchedule` reads the others in this form too.
public struct FactReview: Hashable, Identifiable, Sendable {
    public enum Response: Hashable, Sendable {
        /// The text as typed, and how it was marked.
        case typed(String, isRight: Bool)
        /// A typed card's answer was shown instead of typed.
        case shown
        /// The student's own rating of a card without a typed answer. Never scored.
        case rated(SelfGrade)
        /// A typed answer marked wrong, which the student says was right. That is a rating too, never a typed success.
        case claimed(String)

        public var outcome: ReviewOutcome {
            switch self {
            case .typed(_, let isRight): isRight ? .success : .miss
            case .shown: .miss
            case .rated(let grade): grade.outcome
            case .claimed: .success
            }
        }
    }

    public let id: String
    public let cardID: String
    public internal(set) var response: Response
    public let moment: StudyMoment

    public init(id: String, cardID: String, response: Response, moment: StudyMoment) {
        (self.id, self.cardID, self.response, self.moment) = (id, cardID, response, moment)
    }

    var review: Review { Review(observationID: id, cardID: cardID, moment: moment, outcome: response.outcome) }
}

/// What the student decided about a card. The raw values are stored, so never change one.
public enum FactMark: String, CaseIterable, Hashable, Sendable {
    /// Added to the reviews, for a card outside the core set.
    case added
    /// "I know this already": no longer scheduled. Its results stay.
    case known
    /// "Looks wrong": hidden everywhere and left out of the results.
    case flagged
}

/// Sets a mark, or removes it when `at` is `nil`.
public typealias MarkChange = (mark: FactMark, cardID: String, at: StudyMoment?)

/// Everything stored about the fact cards. The cards themselves ship with the app and are not stored.
public struct FactRecord: Hashable, Sendable {
    /// In the order they were given. Some can be for cards this version does not have.
    public var reviews: [FactReview]
    public var marks: [FactMark: [String: StudyMoment]]
    /// Rows this version cannot read. They stay in the file, and in backups.
    public var unreadable = 0

    public init(reviews: [FactReview] = [], marks: [FactMark: [String: StudyMoment]] = [:]) {
        (self.reviews, self.marks) = (reviews, marks)
    }

    public mutating func set(_ mark: FactMark, _ cardID: String, _ moment: StudyMoment?) {
        marks[mark, default: [:]][cardID] = moment
        if marks[mark]?.isEmpty == true { marks[mark] = nil }
    }

    public mutating func apply(_ change: MarkChange?) { if let change { set(change.mark, change.cardID, change.at) } }

    /// Changes how a typed miss counts, or takes that back. False if there is no such answer.
    public mutating func setClaimed(_ isClaimed: Bool, _ reviewID: String) -> Bool {
        guard let index = reviews.lastIndex(where: { $0.id == reviewID }) else { return false }
        switch reviews[index].response {
        case .typed(let text, isRight: false), .claimed(let text): reviews[index].response = isClaimed ? .claimed(text) : .typed(text, isRight: false)
        default: return false
        }
        return true
    }
}
