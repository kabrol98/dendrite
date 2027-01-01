/// The most new cards to introduce in a day. Reviews come first, so there can be fewer: see `CardSchedule.offer`.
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
    ///   - unseen: cards not started when the day began.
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
    /// New cards to introduce that day in all, not counting facts she added.
    public let total: Int
    /// Cards offered that day however long it takes: those on offer when she asked, and the ones she asked for.
    public var cards: [String]?
}

/// What to review and what the answers show, for every kind of card in one queue. All of it is derived from the stored
/// answers, so undoing a mark, relaunching or restoring needs no special handling.
public struct CardSchedule: Sendable {
    /// About 30 minutes of cards a day. What does not fit waits for a later day.
    public static let dailySeconds = 1_800

    /// What the student can be shown at one moment. Counts and the next card both come from it, so they agree.
    public struct Offer: Hashable, Sendable {
        /// Missed today and waiting for a few other cards, then the due ones that fit today, the most useful first.
        public let due: [String]
        /// Never answered: the facts the student added, then the plan's.
        public let new: [String]
        /// Due reviews that do not fit today, the most useful first, then facts she added on an earlier day.
        public let waiting: [String]
        public let plan: NewCardPlan
        /// New cards answered today, not counting facts she added.
        public let introduced: Int
        /// Cards not started and not offered yet.
        public let later: Int
        /// How many of those could be offered now. A drawing or molecule waits until its groups have been named right.
        public let available: Int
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

    public let cards: RecallCards
    /// Answers to fact cards, and the student's marks.
    public private(set) var record: FactRecord
    private let discussed: Discussions
    /// Every answer to any card, in the order given.
    public private(set) var answers: [FactReview] = []
    /// Reviews of every kind of card, since they are practiced in one round.
    public private(set) var queue = ReviewQueue(reviews: [])
    /// In the reviews, or waiting to be introduced, and neither known already nor hidden.
    public private(set) var scheduled: [RecallCard] = []
    /// Reviews of scheduled cards, due or not, least recently reviewed first.
    public private(set) var pending: [PendingReview] = []
    private var seen: Set<String> = [], namedRight: Set<String> = [], scheduledIDs: Set<String> = []
    /// Scheduled cards without an answer, in the order of `scheduled`.
    private var unseen: [RecallCard] = []
    /// The first answer to each core card, in order.
    private var introductions: [(id: String, isStructure: Bool, moment: StudyMoment)] = []
    /// First answers to any card, and answers to one that was not due, new or waiting for a retry, by position in `answers`.
    private var firstAnswers: Set<Int> = [], extraPractice: Set<Int> = []
    /// How many answers each card has.
    private var counts: [String: Int] = [:]
    private var tracker = ReviewTracker()
    private let history: StudyHistory
    /// When the latest answer in `history` was given, by the clock.
    private let historyEnd: Int64?

    public init(cards: RecallCards, record: FactRecord = FactRecord(), history: StudyHistory = StudyHistory([]), discussed: Discussions = Discussions()) {
        (self.cards, self.record, self.history, self.discussed) = (cards, record, history, discussed)
        let others = history.cardAnswers
        historyEnd = others.map(\.moment.millisecondsSince1970).max()
        for answer in Self.joined(others, record.reviews) { _ = take(answer) }
        updateScheduled()
        updatePending()
    }

    /// The same as a new schedule with this answer at the end of the record, without going through all the others again.
    mutating func append(_ answer: FactReview) {
        // By time it belongs before others, so everything after it changes.
        if let historyEnd, historyEnd > answer.moment.millisecondsSince1970 {
            record.reviews.append(answer)
            self = CardSchedule(cards: cards, record: record, history: history, discussed: discussed)
            return
        }
        record.reviews.append(answer)
        if take(answer) { updateScheduled() }
        updatePending()
    }

    /// Returns whether it can change which cards are scheduled: a first answer, or the first right one.
    private mutating func take(_ answer: FactReview) -> Bool {
        let isNew = seen.insert(answer.cardID).inserted
        counts[answer.cardID, default: 0] += 1
        if isNew {
            firstAnswers.insert(answers.count)
            if let card = cards.card(answer.cardID), card.isCore { introductions.append((card.id, card.isStructure, answer.moment)) }
        }
        let isAfterSeeing = isAfterSeeing(answer)
        if !isNew && isAfterSeeing || tracker.take(answer.review) { extraPractice.insert(answers.count) }
        answers.append(answer)
        guard !isAfterSeeing, case .typed(_, isRight: true) = answer.response else { return isNew }
        return namedRight.insert(answer.cardID).inserted || isNew
    }

    private mutating func updateScheduled() {
        let (record, seen, right) = (record, seen, namedRight)
        let met = Set(cards.all.filter { $0.isStructure && $0.subjects.count == 1 && seen.contains($0.id) }.flatMap(\.subjects))
        scheduled = cards.all.filter { Self.isScheduled($0, record, seen, met: met, right) }
        scheduledIDs = Set(scheduled.map(\.id))
        unseen = scheduled.filter { !seen.contains($0.id) }
    }

    private mutating func updatePending() {
        queue = tracker.queue
        let ids = scheduledIDs
        pending = queue.pending.filter { ids.contains($0.cardID) }
    }

    /// Joins the two stores by time. Each keeps its own order, so a clock that was wrong cannot change a card's review.
    private static func joined(_ a: [FactReview], _ b: [FactReview]) -> [FactReview] {
        var (a, b, joined) = (a[...], b[...], [FactReview]())
        joined.reserveCapacity(a.count + b.count)
        while let first = a.first, let second = b.first {
            joined.append(first.moment.millisecondsSince1970 <= second.moment.millisecondsSince1970 ? a.removeFirst() : b.removeFirst())
        }
        return joined + a + b
    }

    /// A right answer to a card she had just gone over. It proves nothing, so it earns nothing here and the card's review stays as it
    /// was. Only a first answer starts the reviews all the same, or the card would never come back.
    private func isAfterSeeing(_ answer: FactReview) -> Bool {
        answer.review.outcome == .success && isHeld(answer.cardID, at: answer.moment)
    }

    private static func isScheduled(_ card: RecallCard, _ record: FactRecord, _ seen: Set<String>, met: Set<String>, _ right: Set<String>) -> Bool {
        if let fact = card.fact {
            return (fact.isCore || record.marks[.added]?[fact.id] != nil || (fact.wasCore && seen.contains(fact.id)))
                && record.marks[.known]?[fact.id] == nil && record.marks[.flagged]?[fact.id] == nil
        }
        // An equation or pathway joins once she has practiced it.
        if card.isDrill { return seen.contains(card.id) && record.marks[.known]?[card.id] == nil && record.marks[.flagged]?[card.id] == nil }
        // Another group joins once she has named or drawn it, and another molecule once she has named all its groups.
        return card.isCore || seen.contains(card.id)
            || (card.exercise == .find ? card.prerequisites.allSatisfy(right.contains) : !card.subjects.isDisjoint(with: met))
    }

    /// Whether the daily review can introduce it: a drawing or a molecule comes after its names.
    private func isUnlocked(_ card: RecallCard) -> Bool { card.prerequisites.allSatisfy(namedRight.contains) }
    /// Introduced by the plan, rather than added by the student.
    private static func isPlanned(_ card: RecallCard) -> Bool { card.isCore || card.isStructure }

    public func card(_ id: String) -> RecallCard? { cards.card(id) }
    public func has(_ mark: FactMark, _ cardID: String) -> Bool { record.marks[mark]?[cardID] != nil }
    public func isSeen(_ cardID: String) -> Bool { seen.contains(cardID) }
    public func isScheduled(_ card: RecallCard) -> Bool { scheduledIDs.contains(card.id) }
    /// She went over it today with its answer in view, so it waits until tomorrow. Its due date stays.
    public func isHeld(_ cardID: String, at now: StudyMoment) -> Bool {
        discussed.holds(cardID, at: now)
    }
    /// Started, and no longer core. It keeps coming up, but doesn't count as a core card.
    public func isKept(_ card: FactCard) -> Bool { card.wasCore && !card.isCore && seen.contains(card.id) }

    /// Equation and pathway cards on a topic that she last rated "Missed it", the latest last. They have no typed answer, so topic labels
    /// leave them out. As for those, a rating counts only if she hadn't seen the answer that day.
    public func ratedMissed(topicID: String) -> [String] {
        var (last, missed) = ([String: StudyMoment](), [String]())
        for review in record.reviews {
            guard let card = card(review.cardID), card.isDrill, !card.isTyped, card.topicID == topicID, isScheduled(card) else { continue }
            defer { last[card.id] = review.moment }
            guard last[card.id].map({ TopicStrengths.isLaterDay(review.moment, than: $0) }) ?? true, !isHeld(card.id, at: review.moment) else { continue }
            missed.removeAll { $0 == card.id }
            if review.response == .rated(.missed) { missed.append(card.id) }
        }
        return missed.suffix(TopicStrengths.latest)
    }

    /// Facts with a mark, the latest first. A hidden card is listed as hidden only.
    public func cards(marked mark: FactMark) -> [RecallCard] {
        let marks = record.marks[mark] ?? [:]
        return marks.keys.compactMap(card).filter { mark == .flagged || !has(.flagged, $0.id) }
            .sorted { (marks[$0.id]!.millisecondsSince1970, $1.id) > (marks[$1.id]!.millisecondsSince1970, $0.id) }
    }

    /// The latest answer to a card, if the student says it was right.
    public func claim(on cardID: String) -> FactReview? {
        guard let last = record.reviews.last(where: { $0.cardID == cardID }), case .claimed = last.response else { return nil }
        return last
    }

    /// Reviews come first, then new cards, until the day's time is used up. Three things are never held back: a card missed
    /// today, a fact she added today, and what she asked for today. Nothing here changes a due date: a review that waits stays due.
    ///
    /// - Parameter order: which new cards come first. The cards' own order if `nil`.
    public func offer(
        at now: StudyMoment, mcat: LocalDay?, practiceExams: [LocalDay], extra: ExtraCards? = nil, order: CardOrder? = nil
    ) -> Offer {
        let order = order ?? cards.order, extra = extra?.day == now.localDay.description ? extra : nil
        let today = day(now)
        let planned = order.sorted(unseen.filter(Self.isPlanned)), ready = planned.filter(isUnlocked)
        let core = inTurns(ready, order, at: now, today)
        let own = unseen.filter { !Self.isPlanned($0) }.map(\.id)
        let isFromToday = { (id: String) in record.marks[.added]?[id].map { now.days(since: $0) <= 0 } ?? false }

        var left = Self.dailySeconds - today.spent
        func cost(_ id: String, _ isNew: Bool) -> Int { Self.seconds(card(id), isNew: isNew) }
        /// As many as fit, without passing over a longer one for a shorter one.
        func take(_ ids: some Collection<String>, isNew: Bool) -> [String] {
            Array(ids.prefix { id in
                let fits = cost(id, isNew) <= left
                if fits { left -= cost(id, isNew) }
                return fits
            })
        }
        let asked = Set(extra?.cards ?? []), pending = pending.filter { !isHeld($0.cardID, at: now) }
        let retries = pending.filter { $0.isSameDayRetry(at: now) }.map(\.cardID), fresh = own.filter { isFromToday($0) || asked.contains($0) }
        let isDue = inOrder(pending.filter { !$0.isSameDayRetry(at: now) && $0.isReady(at: now) }, at: now, order)
        let kept = isDue.filter(asked.contains), due = isDue.filter { !asked.contains($0) }
        left -= (retries + kept).reduce(0) { $0 + cost($1, false) } + fresh.reduce(0) { $0 + cost($1, true) }
        let reviews = take(due, isNew: false)
        let older = own.filter { !fresh.contains($0) }
        let added = reviews.count == due.count ? take(older, isNew: true) : []
        let waiting = Array(due.dropFirst(reviews.count) + older.dropFirst(added.count))

        let plan = NewCardPlan(unseen: planned.count + today.introduced, today: now.localDay, mcat: mcat, practiceExams: practiceExams)
        let fitting = waiting.isEmpty ? take(core.prefix(max(0, plan.limit - today.introduced)), isNew: true).count : 0
        let chosen = core.prefix(max(fitting, (extra?.total ?? 0) - today.introduced))
        let (dueToday, new) = (retries + kept + reviews, fresh + added + chosen)
        return Offer(
            due: dueToday, new: new, waiting: waiting, plan: plan, introduced: today.introduced, later: planned.count - chosen.count,
            available: core.count - chosen.count, added: fresh.count + added.count, spent: today.spent,
            seconds: dueToday.reduce(0) { $0 + cost($1, false) } + new.reduce(0) { $0 + cost($1, true) }, isExtended: extra != nil)
    }

    static func seconds(_ card: RecallCard?, isNew: Bool) -> Int { card?.seconds(isNew: isNew) ?? (isNew ? 60 : 40) }

    /// What has been done on one day.
    struct Day {
        var spent = 0, introduced = 0, structures = 0
        mutating func add(_ other: Day) { (spent, introduced, structures) = (spent + other.spent, introduced + other.introduced, structures + other.structures) }
    }
    private func day(_ now: StudyMoment) -> Day { days(until: now, back: 0)[0] ?? Day() }

    /// By how many days ago. The first answer introduces a card, even one that was skipped or hidden after that.
    func days(until now: StudyMoment, back: Int) -> [Int: Day] {
        // A quick check first, since working out a calendar day takes time.
        let start = now.millisecondsSince1970 - Int64(back + 2) * 86_400_000
        var days: [Int: Day] = [:]
        for index in answers.indices where answers[index].moment.millisecondsSince1970 > start && !extraPractice.contains(index) {
            let answer = answers[index], (isNew, card) = (firstAnswers.contains(index), card(answer.cardID))
            let isIntroduced = isNew && card.map(Self.isPlanned) == true
            let change = Day(spent: Self.seconds(card, isNew: isNew), introduced: isIntroduced ? 1 : 0, structures: isIntroduced && card!.isStructure ? 1 : 0)
            days[now.days(since: answer.moment), default: Day()].add(change)
        }
        return days
    }

    /// Whether the last answers were right, without extra practice, which says little about the reviews.
    func recentOutcomes(_ count: Int) -> [Bool] {
        answers.indices.reversed().lazy.filter { !extraPractice.contains($0) && !isAfterSeeing(answers[$0]) }.prefix(count).map { answers[$0].response.outcome == .success }
    }

    /// Cards still to come from the plan, in order, whether or not their names are known yet.
    func unseen(_ order: CardOrder, at now: StudyMoment) -> [RecallCard] {
        inTurns(order.sorted(unseen.filter(\.isCore)), order, at: now, day(now)).compactMap(card)
    }

    /// New cards as they come: topics that need work get their turns among the facts and among the structures, and a third are
    /// structures. Only cards that can come use up a turn.
    private func inTurns(_ cards: [RecallCard], _ order: CardOrder, at now: StudyMoment, _ today: Day) -> [String] {
        func turns(_ isStructure: Bool) -> [String] {
            let met = introductions.filter { $0.isStructure == isStructure }
            // Anything older than two days is not from today, whatever the time zone.
            let isEarlier = met.map { now.millisecondsSince1970 - $0.moment.millisecondsSince1970 > 2 * 86_400_000 || now.days(since: $0.moment) >= 1 }
            return order.takingTurns(
                cards.filter { $0.isStructure == isStructure }.map(\.id), earlier: zip(met, isEarlier).filter(\.1).map(\.0.id),
                today: zip(met, isEarlier).filter { !$0.1 }.map(\.0.id))
        }
        return CardOrder.thirds(turns(false), turns(true), givenFacts: today.introduced - today.structures, givenStructures: today.structures)
    }

    /// The most useful first: the later a review is for its interval, the closer the card is to being forgotten. So one day
    /// late matters more after 1 day than after 30. Then missed cards, then the order cards are learned in.
    func inOrder(_ reviews: [PendingReview], at now: StudyMoment, after days: Int = 0, _ order: CardOrder) -> [String] {
        reviews.map { ($0, $0.lateness(at: now, after: days)) }
            .sorted { a, b in
                if a.1 != b.1 { return a.1 > b.1 }
                if a.0.followsMiss != b.0.followsMiss { return a.0.followsMiss }
                return order.rank(a.0.cardID) < order.rank(b.0.cardID)
            }
            .map(\.0.cardID)
    }

    /// Whether a core card on a topic that needs work is still to come.
    public func hasWeakCardsLeft(_ order: CardOrder) -> Bool { unseen.contains { $0.isCore && order.isWeak($0.id) } }

    /// Adds one step to what is offered now: reviews that wait, or else new cards.
    public func more(than offer: Offer, at now: StudyMoment) -> ExtraCards {
        let isWaiting = !offer.waiting.isEmpty
        return ExtraCards(
            day: now.localDay.description,
            total: offer.introduced + offer.new.count - offer.added + (isWaiting ? 0 : min(NewCardPlan.step, offer.available)),
            cards: offer.due + offer.new.prefix(offer.added) + offer.waiting.prefix(NewCardPlan.step))
    }

    /// The first review that is ready, or else the first new card, in the order of the offer, so stopping early leaves the
    /// least useful. Another topic goes ahead when the last card was on this one. `nil` when only misses still waiting for
    /// other cards are left, or nothing.
    public func next(in offer: Offer, at now: StudyMoment) -> RecallCard? {
        let ready = Set(pending.filter { $0.isReady(at: now) && !isHeld($0.cardID, at: now) }.map(\.cardID)), due = offer.due.filter(ready.contains)
        let last = answers.last.flatMap { card($0.cardID) }, first = Self.next(among: (due.isEmpty ? offer.new : due).compactMap(card), after: last)
        // With only such cards due, a new one goes between.
        if let last, let first, last.givesAway(first), let new = Self.next(among: offer.new.compactMap(card), after: last), !last.givesAway(new) { return new }
        return first
    }

    /// Prefers another topic than the last card's, or at least not the same group, whose name it could give away.
    static func next(among cards: [RecallCard], after last: RecallCard?) -> RecallCard? {
        // The last chance to ask for the enzymes before the steps in order name them.
        if let order = cards.first(where: { $0.exercise == .order }), cards.count > 1, cards.allSatisfy({ $0 == order || order.givesAway($0) }) {
            return next(among: cards.filter { $0 != order }, after: last)
        }
        guard let last else { return cards.first }
        return cards.first { $0.topicID != last.topicID } ?? cards.first { $0.subjects.isDisjoint(with: last.subjects) } ?? cards.first
    }

    /// Missed cards waiting for others to come first.
    public func waitingForRetry(at now: StudyMoment) -> [RecallCard] {
        pending.filter { $0.cardsUntilRetry != nil && !isHeld($0.cardID, at: now) }.compactMap { card($0.cardID) }
    }

    /// In how many days each review is expected: 0 if it is offered today, otherwise when it is due, or the first day after
    /// that with time for it.
    /// - Parameter resting: days from today on which she is expected to do none. What is due then waits for the next other day.
    public func reviewDays(_ offer: Offer, at now: StudyMoment, order: CardOrder? = nil, resting: Set<Int> = []) -> [String: Int] {
        let order = order ?? cards.order, waiting = Set(offer.waiting)
        let offered = Set(offer.due), rests = resting.contains(0)
        var days = rests ? [:] : Dictionary(uniqueKeysWithValues: offer.due.map { ($0, 0) })
        var carried = pending.filter { waiting.contains($0.cardID) || rests && offered.contains($0.cardID) }
        var coming = Dictionary(grouping: pending.filter { !offered.contains($0.cardID) && !waiting.contains($0.cardID) }) { max(1, $0.daysUntilDue(at: now)) }
        var day = 1
        while !carried.isEmpty || !coming.isEmpty {
            let reviews = carried + (coming.removeValue(forKey: day) ?? [])
            if resting.contains(day) { carried = reviews; day += 1; continue }
            var left = Self.dailySeconds
            let today = inOrder(reviews, at: now, after: day, order).prefix { left -= Self.seconds(card($0), isNew: false); return left >= 0 }
            for id in today { days[id] = day }
            carried = reviews.filter { days[$0.cardID] == nil }
            day += 1
        }
        return days
    }

    /// Typed core facts and functional group cards that are due, not counting a miss from today that waits for its retry.
    /// Amino acids have goals of their own.
    public func typedDue(at now: StudyMoment) -> [String] {
        pending.filter { $0.daysUntilDue(at: now) == 0 && !isHeld($0.cardID, at: now) }.compactMap { card($0.cardID) }
            .filter { card in if case .aminoAcid = card.kind { false } else { card.isCore && card.isTyped } }.map(\.id)
    }

    /// Cards typed right at such a moment. As for topic labels, only the first answer of a day counts, so typing one just after
    /// seeing it does not, and neither does the student's own rating. One hidden, skipped or withdrawn since then still counts.
    public func answeredRight(where counts: (StudyMoment) -> Bool) -> Set<String> {
        var (last, right) = ([String: StudyMoment](), Set<String>())
        for answer in answers {
            let isFresh = last[answer.cardID].map { TopicStrengths.isLaterDay(answer.moment, than: $0) } ?? true && !isAfterSeeing(answer)
            last[answer.cardID] = answer.moment
            if isFresh, case .typed(_, isRight: true) = answer.response, counts(answer.moment) { right.insert(answer.cardID) }
        }
        return right
    }

    /// How many answers a card has. An equation's or a pathway's next question follows from it.
    public func timesAnswered(_ cardID: String) -> Int { counts[cardID] ?? 0 }

    /// When a card was last answered.
    public func lastReviewed(_ cardID: String) -> StudyMoment? { answers.last { $0.cardID == cardID }?.moment }

    /// Whether an answer now would be the first of its day, as `answeredRight` needs.
    public func isFresh(_ cardID: String, at now: StudyMoment) -> Bool { lastReviewed(cardID).map { TopicStrengths.isLaterDay(now, than: $0) } ?? true }

    /// Hidden cards are left out. Ratings are never mixed into the typed answers. A right answer just after she went over a card leaves
    /// what she did before in place.
    public var results: Results {
        var latest: [String: FactReview.Response] = [:]
        for answer in answers where !has(.flagged, answer.cardID) && card(answer.cardID) != nil && !isAfterSeeing(answer) { latest[answer.cardID] = answer.response }
        var results = Results()
        for response in latest.values {
            switch response {
            case .typed(_, let isRight): results.typed.total += 1; results.typed.correct += isRight ? 1 : 0
            case .shown: results.typed.total += 1
            case .rated(let grade): results.rated[grade, default: 0] += 1
            case .claimed: results.rated[.matched, default: 0] += 1
            }
        }
        let core = scheduled.filter(\.isCore)
        results.core = Tally(correct: core.count { seen.contains($0.id) }, total: core.count)
        return results
    }
}
