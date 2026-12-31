/// One answer to a fact card. Kept apart from `StudyObservation`, whose topics the student can edit.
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

/// The most new core cards to introduce in a day. Reviews come first, so there can be fewer: see `FactSchedule.offer`.
public struct NewCardPlan: Hashable, Sendable {
    /// Why a day has none.
    public enum Pause: Hashable, Sendable { case practiceExam, dayAfterPracticeExam, finalWeeks }

    /// The last days before the MCAT, which are for review only.
    public static let finalDays = 14
    /// A small deck is not stretched out: categories still to come need the later days.
    public static let minimum = 10
    /// More than this would leave no time for the reviews they cause.
    public static let maximum = 25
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

/// The student asked for more on one day. Saved, so a relaunch keeps it.
public struct ExtraCards: Codable, Hashable, Sendable {
    /// `yyyy-MM-dd`
    public let day: String
    /// Core cards to introduce that day in all.
    public let total: Int
    /// Cards offered that day however long it takes: those on offer when she asked, and the ones she asked for.
    public var cards: [String]?
}

/// What to review and what the answers show. All of it is derived from the stored record, so undoing a mark, relaunching
/// or restoring needs no special handling.
public struct FactSchedule: Sendable {
    /// About 30 minutes of facts a day. What does not fit waits for a later day.
    public static let dailySeconds = 1_800

    /// What the student can be shown at one moment. Counts and the next card both come from it, so they agree.
    public struct Offer: Hashable, Sendable {
        /// Missed today and waiting for a few other cards, then the due ones that fit today, the most useful first.
        public let due: [String]
        /// Never answered: the ones the student added, then core cards.
        public let new: [String]
        /// Due reviews that do not fit today, the most useful first, then cards she added on an earlier day.
        public let waiting: [String]
        public let plan: NewCardPlan
        /// Core cards introduced today.
        public let introduced: Int
        /// Core cards not started and not offered yet.
        public let later: Int
        /// How many of `new` the student added.
        public let added: Int
        /// Roughly how long today's answers took, and how long the cards offered will take.
        public let spent, seconds: Int
        /// The student asked for more than the plan today.
        public let isExtended: Bool
        public var count: Int { due.count + new.count }
    }

    public struct Results: Hashable, Sendable {
        /// Typed cards, by the latest answer. A shown answer is not right.
        public var typed = Tally()
        /// The student's own latest rating of a card, and answers the student says were right.
        public var rated: [SelfGrade: Int] = [:]
        /// Core cards answered at least once, out of all that are not hidden or known already.
        public var core = Tally()
        public init() {}
    }

    public let library: CardLibrary
    public let record: FactRecord
    /// Reviews of every kind of fact card, since they are practiced in one round.
    public let queue: ReviewQueue
    /// Core, added or kept, and neither known already nor hidden. In file order.
    public let scheduled: [FactCard]
    /// Reviews of scheduled cards, due or not, least recently reviewed first.
    public let pending: [PendingReview]
    private let byID: [String: FactCard]
    private let seen: Set<String>

    public init(library: CardLibrary, record: FactRecord) {
        (self.library, self.record) = (library, record)
        byID = Dictionary(library.cards.map { ($0.id, $0) }) { first, _ in first }
        queue = ReviewQueue(reviews: record.reviews.map(\.review))
        let seen = Set(record.reviews.map(\.cardID))
        self.seen = seen
        scheduled = library.cards.filter { Self.isScheduled($0, record, seen) }
        let ids = Set(scheduled.map(\.id))
        pending = queue.pending.filter { ids.contains($0.cardID) }
    }

    /// Rough times, not measured: a new card takes longer, and so does one the student explains.
    static func seconds(_ card: FactCard?, isNew: Bool) -> Int { (card?.typedItem == nil ? 40 : 20) + (isNew ? 20 : 0) }

    private static func isScheduled(_ card: FactCard, _ record: FactRecord, _ seen: Set<String>) -> Bool {
        (card.isCore || record.marks[.added]?[card.id] != nil || (card.wasCore && seen.contains(card.id))) && record.marks[.known]?[card.id] == nil && record.marks[.flagged]?[card.id] == nil
    }

    public func card(_ id: String) -> FactCard? { byID[id] }
    public func has(_ mark: FactMark, _ cardID: String) -> Bool { record.marks[mark]?[cardID] != nil }
    public func isScheduled(_ card: FactCard) -> Bool { Self.isScheduled(card, record, seen) }
    /// Started, and no longer core. It keeps coming up, but doesn't count as a core card.
    public func isKept(_ card: FactCard) -> Bool { card.wasCore && !card.isCore && seen.contains(card.id) }

    /// Cards with a mark, the latest first. A hidden card is listed as hidden only.
    public func cards(marked mark: FactMark) -> [FactCard] {
        let marks = record.marks[mark] ?? [:]
        return library.cards.filter { marks[$0.id] != nil && (mark == .flagged || !has(.flagged, $0.id)) }
            .sorted { marks[$0.id]!.millisecondsSince1970 > marks[$1.id]!.millisecondsSince1970 }
    }

    /// The latest answer to a card, if the student says it was right.
    public func claim(on cardID: String) -> FactReview? {
        guard let last = record.reviews.last(where: { $0.cardID == cardID }), case .claimed = last.response else { return nil }
        return last
    }

    /// Reviews come first, then new cards, until the day's time is used up. Three things are never held back: a card missed
    /// today, a card she added today, and what she asked for today. Nothing here changes a due date: a review that waits stays due.
    ///
    /// - Parameter order: which core cards come first. The library's own order if `nil`.
    public func offer(
        at now: StudyMoment, mcat: LocalDay?, practiceExams: [LocalDay], extra: ExtraCards? = nil, order: CardOrder? = nil
    ) -> Offer {
        let order = order ?? library.order, extra = extra?.day == now.localDay.description ? extra : nil
        // The first answer introduces a card, even if it was skipped or hidden after that.
        var (known, spent, introduced) = (Set<String>(), 0, 0)
        for review in record.reviews {
            let isNew = known.insert(review.cardID).inserted
            guard now.days(since: review.moment) == 0 else { continue }
            spent += Self.seconds(byID[review.cardID], isNew: isNew)
            if isNew, byID[review.cardID]?.isCore == true { introduced += 1 }
        }
        let unseen = scheduled.filter { !seen.contains($0.id) }
        let core = order.sorted(unseen.filter(\.isCore)).map(\.id), own = unseen.filter { !$0.isCore }.map(\.id)
        let isFromToday = { (id: String) in record.marks[.added]?[id].map { now.days(since: $0) <= 0 } ?? false }

        var left = Self.dailySeconds - spent
        func cost(_ id: String, _ isNew: Bool) -> Int { Self.seconds(byID[id], isNew: isNew) }
        /// As many as fit, without passing over a longer one for a shorter one.
        func take(_ ids: some Collection<String>, isNew: Bool) -> [String] {
            Array(ids.prefix { id in
                let fits = cost(id, isNew) <= left
                if fits { left -= cost(id, isNew) }
                return fits
            })
        }
        let asked = Set(extra?.cards ?? [])
        let retries = pending.filter { $0.isSameDayRetry(at: now) }.map(\.cardID), fresh = own.filter { isFromToday($0) || asked.contains($0) }
        let ready = inOrder(pending.filter { !$0.isSameDayRetry(at: now) && $0.isReady(at: now) }, at: now, order)
        let kept = ready.filter(asked.contains), due = ready.filter { !asked.contains($0) }
        left -= (retries + kept).reduce(0) { $0 + cost($1, false) } + fresh.reduce(0) { $0 + cost($1, true) }
        let reviews = take(due, isNew: false)
        let older = own.filter { !fresh.contains($0) }
        let added = reviews.count == due.count ? take(older, isNew: true) : []
        let waiting = Array(due.dropFirst(reviews.count) + older.dropFirst(added.count))

        let plan = NewCardPlan(unseen: core.count + introduced, today: now.localDay, mcat: mcat, practiceExams: practiceExams)
        let fitting = waiting.isEmpty ? take(core.prefix(max(0, plan.limit - introduced)), isNew: true).count : 0
        let today = core.prefix(max(fitting, (extra?.total ?? 0) - introduced))
        let (dueToday, new) = (retries + kept + reviews, fresh + added + today)
        return Offer(
            due: dueToday, new: new, waiting: waiting, plan: plan, introduced: introduced, later: core.count - today.count,
            added: fresh.count + added.count, spent: spent,
            seconds: dueToday.reduce(0) { $0 + cost($1, false) } + new.reduce(0) { $0 + cost($1, true) }, isExtended: extra != nil)
    }

    /// The most useful first: the later a review is for its interval, the closer the card is to being forgotten. So one day
    /// late matters more after 1 day than after 30. Then missed cards, then the order cards are learned in.
    private func inOrder(_ reviews: [PendingReview], at now: StudyMoment, after days: Int = 0, _ order: CardOrder) -> [String] {
        reviews.map { ($0, $0.lateness(at: now, after: days)) }
            .sorted { a, b in
                if a.1 != b.1 { return a.1 > b.1 }
                if a.0.followsMiss != b.0.followsMiss { return a.0.followsMiss }
                return order.rank(a.0.cardID) < order.rank(b.0.cardID)
            }
            .map(\.0.cardID)
    }

    /// Adds one step to what is offered now: reviews that wait, or else new core cards.
    public func more(than offer: Offer, at now: StudyMoment) -> ExtraCards {
        let isWaiting = !offer.waiting.isEmpty
        return ExtraCards(
            day: now.localDay.description,
            total: offer.introduced + offer.new.count - offer.added + (isWaiting ? 0 : min(NewCardPlan.step, offer.later)),
            cards: offer.due + offer.new.prefix(offer.added) + offer.waiting.prefix(NewCardPlan.step))
    }

    /// The first that is ready, in the order of the offer, so stopping early leaves the least useful. `nil` when only misses
    /// still waiting for other cards are left, or nothing.
    public func next(in offer: Offer, at now: StudyMoment) -> FactCard? {
        let ready = Set(pending.filter { $0.isReady(at: now) }.map(\.cardID))
        return (offer.due.first(where: ready.contains) ?? offer.new.first).flatMap { byID[$0] }
    }

    /// Missed cards waiting for others to come first.
    public var waitingForRetry: [FactCard] { pending.filter { $0.cardsUntilRetry != nil }.compactMap { byID[$0.cardID] } }

    /// In how many days each review is expected: 0 if it is offered today, otherwise when it is due, or the first day after
    /// that with time for it.
    public func reviewDays(_ offer: Offer, at now: StudyMoment, order: CardOrder? = nil) -> [String: Int] {
        let order = order ?? library.order, waiting = Set(offer.waiting)
        var days = Dictionary(uniqueKeysWithValues: offer.due.map { ($0, 0) })
        var carried = pending.filter { waiting.contains($0.cardID) }
        var coming = Dictionary(grouping: pending.filter { days[$0.cardID] == nil && !waiting.contains($0.cardID) }) { max(1, $0.daysUntilDue(at: now)) }
        var day = 1
        while !carried.isEmpty || !coming.isEmpty {
            let reviews = carried + (coming.removeValue(forKey: day) ?? [])
            var left = Self.dailySeconds
            let today = inOrder(reviews, at: now, after: day, order).prefix { left -= Self.seconds(byID[$0], isNew: false); return left >= 0 }
            for id in today { days[id] = day }
            carried = reviews.filter { days[$0.cardID] == nil }
            day += 1
        }
        return days
    }

    /// Core cards with a typed answer that are due, not counting a miss from today that waits for its retry.
    public func typedCoreDue(at now: StudyMoment) -> [String] {
        pending.filter { $0.daysUntilDue(at: now) == 0 && byID[$0.cardID]?.isCore == true && byID[$0.cardID]?.typedItem != nil }.map(\.cardID)
    }

    /// Cards typed right at such a moment. As for topic labels, only the first answer of a day counts, so typing one just after
    /// seeing it does not, and neither does the student's own rating. One hidden, skipped or withdrawn since then still counts.
    public func answeredRight(where counts: (StudyMoment) -> Bool) -> Set<String> {
        var (last, right) = ([String: StudyMoment](), Set<String>())
        for review in record.reviews {
            let isFresh = last[review.cardID].map { TopicStrengths.isLaterDay(review.moment, than: $0) } ?? true
            last[review.cardID] = review.moment
            if isFresh, case .typed(_, isRight: true) = review.response, counts(review.moment) { right.insert(review.cardID) }
        }
        return right
    }

    /// When a card was last answered.
    public func lastReviewed(_ cardID: String) -> StudyMoment? { record.reviews.last { $0.cardID == cardID }?.moment }

    /// Whether an answer now would be the first of its day, as `answeredRight` needs.
    public func isFresh(_ cardID: String, at now: StudyMoment) -> Bool { lastReviewed(cardID).map { TopicStrengths.isLaterDay(now, than: $0) } ?? true }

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
            case .claimed: results.rated[.matched, default: 0] += 1
            }
        }
        let core = library.cards.filter { $0.isCore && isScheduled($0) }
        results.core = Tally(correct: core.count { seen.contains($0.id) }, total: core.count)
        return results
    }
}
