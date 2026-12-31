/// One answer to a fact card. Kept apart from `StudyObservation`, whose topics the student can edit.
public struct FactReview: Hashable, Identifiable, Sendable {
    public enum Response: Hashable, Sendable {
        /// The text as typed, and how it was marked.
        case typed(String, isRight: Bool)
        /// A typed card's answer was shown instead of typed.
        case shown
        /// The student's own rating of a card without a typed answer. Never scored.
        case rated(SelfGrade)

        public var outcome: ReviewOutcome {
            switch self {
            case .typed(_, let isRight): isRight ? .success : .miss
            case .shown: .miss
            case .rated(let grade): grade.outcome
            }
        }
    }

    public let id: String
    public let cardID: String
    public let response: Response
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
}

/// How many new core cards to introduce in a day.
public struct NewCardPlan: Hashable, Sendable {
    /// Why a day has none.
    public enum Pause: Hashable, Sendable { case practiceExam, dayAfterPracticeExam, finalWeeks }

    /// The last days before the MCAT, which are for review only.
    public static let finalDays = 14
    /// A small deck is not stretched out: categories still to come need the later days.
    public static let minimum = 10
    /// More than this would leave no time for the reviews they cause.
    public static let maximum = 40
    /// What asking for more adds.
    public static let step = 10

    public let limit: Int
    public let pause: Pause?

    /// - Parameters:
    ///   - unseen: core cards not started when the day began.
    ///   - mcat: `nil` when it is not set. A day that has passed counts as not set.
    ///
    /// The cards are spread over two thirds of the days left, worked out again each day. They then run out well before the
    /// final weeks, and a few missed days change little.
    public init(unseen: Int, today: LocalDay, mcat: LocalDay?, practiceExams: [LocalDay]) {
        let exams = Set(practiceExams), mcat = mcat.flatMap { $0 < today ? nil : $0 }
        func pause(on day: LocalDay) -> Pause? {
            if let mcat, mcat.days(since: day) <= Self.finalDays { return .finalWeeks }
            if exams.contains(day) { return .practiceExam }
            return exams.contains(day.adding(days: -1)) ? .dayAfterPracticeExam : nil
        }
        self.pause = pause(on: today)
        guard self.pause == nil else { limit = 0; return }
        var wanted = Self.minimum
        if let mcat {
            let days = (0..<mcat.days(since: today)).count { pause(on: today.adding(days: $0)) == nil }
            let planned = max(1, (days * 2 + 2) / 3)
            wanted = max(wanted, (unseen + planned - 1) / planned)
        }
        limit = min(unseen, wanted, Self.maximum)
    }
}

/// The student asked for more new cards on one day. Saved, so a relaunch keeps it.
public struct ExtraNewCards: Codable, Hashable, Sendable {
    /// `yyyy-MM-dd`
    public let day: String
    /// Core cards to introduce that day in all.
    public let total: Int
}

/// What to review and what the answers show. All of it is derived from the stored record, so undoing a mark, relaunching
/// or restoring needs no special handling.
public struct FactSchedule: Sendable {
    /// What the student can be shown at one moment. Counts and the next card both come from it, so they agree.
    public struct Offer: Hashable, Sendable {
        /// Due, or missed and waiting for a few other cards.
        public let due: [String]
        /// Never answered: the ones the student added, then core cards up to the day's limit.
        public let new: [String]
        public let plan: NewCardPlan
        /// Core cards introduced today.
        public let introduced: Int
        /// Core cards not started and not offered yet.
        public let later: Int
        public var count: Int { due.count + new.count }
    }

    public struct Results: Hashable, Sendable {
        /// Typed cards, by the latest answer. A shown answer is not right.
        public var typed = Tally()
        /// Cards without a typed answer, by the student's own latest rating.
        public var rated: [SelfGrade: Int] = [:]
        /// Core cards answered at least once, out of all that are not hidden or known already.
        public var core = Tally()
        public init() {}
    }

    public let library: CardLibrary
    public let record: FactRecord
    /// Reviews of every kind of fact card, since they are practiced in one round.
    public let queue: ReviewQueue
    /// Core or added, and neither known already nor hidden. In file order.
    public let scheduled: [FactCard]
    private let byID: [String: FactCard]
    private let seen: Set<String>

    public init(library: CardLibrary, record: FactRecord) {
        (self.library, self.record) = (library, record)
        byID = Dictionary(library.cards.map { ($0.id, $0) }) { first, _ in first }
        queue = ReviewQueue(reviews: record.reviews.map(\.review))
        seen = Set(record.reviews.map(\.cardID))
        scheduled = library.cards.filter { Self.isScheduled($0, record) }
    }

    private static func isScheduled(_ card: FactCard, _ record: FactRecord) -> Bool {
        (card.isCore || record.marks[.added]?[card.id] != nil) && record.marks[.known]?[card.id] == nil && record.marks[.flagged]?[card.id] == nil
    }

    public func card(_ id: String) -> FactCard? { byID[id] }
    public func has(_ mark: FactMark, _ cardID: String) -> Bool { record.marks[mark]?[cardID] != nil }
    public func isScheduled(_ card: FactCard) -> Bool { Self.isScheduled(card, record) }

    /// Cards with a mark, the latest first. A hidden card is listed as hidden only.
    public func cards(marked mark: FactMark) -> [FactCard] {
        let marks = record.marks[mark] ?? [:]
        return library.cards.filter { marks[$0.id] != nil && (mark == .flagged || !has(.flagged, $0.id)) }
            .sorted { marks[$0.id]!.millisecondsSince1970 > marks[$1.id]!.millisecondsSince1970 }
    }

    /// Reviews of scheduled cards, due or not.
    public var pending: [PendingReview] {
        let ids = Set(scheduled.map(\.id))
        return queue.pending.filter { ids.contains($0.cardID) }
    }

    public func offer(at now: StudyMoment, mcat: LocalDay?, practiceExams: [LocalDay], extra: ExtraNewCards? = nil) -> Offer {
        let due = queue.offeredCardIDs(at: now, from: scheduled.filter { seen.contains($0.id) }.map(\.id))
        let unseen = scheduled.filter { !seen.contains($0.id) }
        let core = unseen.filter(\.isCore).map(\.id)
        // The first answer introduces a card, even if it was skipped or hidden after that.
        var firsts: [String: StudyMoment] = [:]
        for review in record.reviews where firsts[review.cardID] == nil { firsts[review.cardID] = review.moment }
        let introduced = firsts.count { byID[$0.key]?.isCore == true && now.days(since: $0.value) == 0 }
        let plan = NewCardPlan(unseen: core.count + introduced, today: now.localDay, mcat: mcat, practiceExams: practiceExams)
        let total = max(plan.limit, extra?.day == now.localDay.description ? extra?.total ?? 0 : 0)
        let today = core.prefix(max(0, total - introduced))
        return Offer(
            due: due, new: unseen.filter { !$0.isCore }.map(\.id) + today, plan: plan, introduced: introduced, later: core.count - today.count)
    }

    /// Adds one step to what is offered now.
    public func more(than offer: Offer, at now: StudyMoment) -> ExtraNewCards {
        let core = offer.new.count { byID[$0]?.isCore == true }
        return ExtraNewCards(day: now.localDay.description, total: offer.introduced + core + min(NewCardPlan.step, offer.later))
    }

    /// Due cards first, then new ones. `nil` when only misses still waiting for other cards are left, or nothing.
    public func next(in offer: Offer, at now: StudyMoment) -> FactCard? {
        queue.nextCard(at: now, from: offer.due + offer.new).flatMap { byID[$0] }
    }

    /// Missed cards waiting for others to come first.
    public var waitingForRetry: [FactCard] { pending.filter { $0.cardsUntilRetry != nil }.compactMap { byID[$0.cardID] } }

    /// Hidden cards are left out. Ratings are never mixed into the typed answers.
    public var results: Results {
        var latest: [String: FactReview.Response] = [:]
        for review in record.reviews where !has(.flagged, review.cardID) && byID[review.cardID] != nil { latest[review.cardID] = review.response }
        var results = Results()
        for response in latest.values {
            switch response {
            case .typed(_, let isRight): results.typed.total += 1; results.typed.correct += isRight ? 1 : 0
            case .shown: results.typed.total += 1
            case .rated(let grade): results.rated[grade, default: 0] += 1
            }
        }
        let core = library.cards.filter { $0.isCore && isScheduled($0) }
        results.core = Tally(correct: core.count { seen.contains($0.id) }, total: core.count)
        return results
    }
}
