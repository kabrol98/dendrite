public struct ReviewPlan: Hashable, Sendable {
    /// The review is due `dueAfterDays` calendar days after this moment.
    public var anchor: StudyMoment
    public var dueAfterDays: Int
    /// Show again before the due day, once this many other reviews have followed the card's last one.
    public var retryAfterCards: Int?
    /// The review checks a card whose last miss has not been cleared yet, rather than a known card.
    public var followsMiss: Bool

    public init(
        anchor: StudyMoment, dueAfterDays: Int, retryAfterCards: Int? = nil, followsMiss: Bool = false
    ) {
        self.anchor = anchor
        self.dueAfterDays = dueAfterDays
        self.retryAfterCards = retryAfterCards
        self.followsMiss = followsMiss
    }
}

/// Replaceable scheduling policy.
public protocol ReviewScheduler: Sendable {
    /// - Parameter history: one card's reviews in the order they were logged, never empty. Their times
    ///   can go backwards if the device clock was changed.
    /// - Returns: `nil` when the card needs no further review.
    func plan(for history: [Review]) -> ReviewPlan?
}

/// Brings every reviewed card back at growing intervals. A success given when the card is due starts
/// the next interval, and the last interval repeats. An earlier success changes nothing. Anything
/// else starts the intervals over, so the first one is also the wait before a missed card is checked.
/// A miss is also retried after some other cards. A partial success is not.
///
/// Days count from the answer that started the interval. If a later answer has an earlier time,
/// the clock was ahead before, so they count from that answer instead.
public struct IntervalScheduler: ReviewScheduler {
    /// In days, never empty and each at least 1.
    public let intervalDays: [Int]
    public let interveningCards: Int

    public init(intervalDays: [Int] = [1, 3, 7, 14, 30], interveningCards: Int = 3) {
        self.intervalDays = intervalDays.isEmpty ? [1] : intervalDays.map { max(1, $0) }
        self.interveningCards = max(0, interveningCards)
    }

    public func plan(for history: [Review]) -> ReviewPlan? {
        guard let first = history.first else { return nil }
        var state = State(first)
        for review in history.dropFirst() { state.take(review, intervalDays) }
        return state.plan(self)
    }

    /// Where one card stands after some of its reviews.
    struct State: Sendable {
        private var anchor: StudyMoment
        private var step = 0
        private var followsMiss: Bool
        private(set) var awaitsRetry: Bool

        init(_ first: Review) {
            (anchor, followsMiss, awaitsRetry) = (first.moment, first.outcome != .success, first.outcome == .miss)
        }

        mutating func take(_ review: Review, _ intervalDays: [Int]) {
            let moment = review.moment
            if review.outcome != .success {
                (anchor, step, followsMiss) = (moment, 0, true)
            } else if moment.days(since: anchor) >= intervalDays[step] {
                (anchor, step, followsMiss) = (moment, min(step + 1, intervalDays.count - 1), false)
            } else if moment.millisecondsSince1970 < anchor.millisecondsSince1970 {
                anchor = moment
            }
            awaitsRetry = review.outcome == .miss
        }

        /// Neither due nor waiting for a retry then.
        func isEarly(_ moment: StudyMoment, _ intervalDays: [Int]) -> Bool {
            !awaitsRetry && 0..<intervalDays[step] ~= moment.days(since: anchor)
        }

        func plan(_ scheduler: IntervalScheduler) -> ReviewPlan {
            ReviewPlan(
                anchor: anchor, dueAfterDays: scheduler.intervalDays[step],
                retryAfterCards: awaitsRetry ? scheduler.interveningCards : nil, followsMiss: followsMiss)
        }
    }
}

/// A card's next review, whether it follows a miss or is routine.
public struct PendingReview: Hashable, Sendable {
    public let cardID: String
    /// The latest miss or partial success if the review follows one, otherwise the latest review.
    public let reasonObservationID: String
    fileprivate let plan: ReviewPlan
    /// Other cards still to come before a same-day retry. `nil` if no retry is waiting.
    public let cardsUntilRetry: Int?

    /// `true` until a missed or partly known card passes its check on a later day. `false` for a routine review.
    public var followsMiss: Bool { plan.followsMiss }

    /// For display, in the zone the card was studied in. After travel, `isReady` decides.
    public var dueDay: LocalDay { plan.anchor.localDay.adding(days: plan.dueAfterDays) }

    /// Days from the answer that started the wait to the review.
    public var intervalDays: Int { plan.dueAfterDays }

    /// Calendar days since the answer that started the wait, as `isReady` counts them. For a routine
    /// review that is the success being followed up, which extra practice since then does not change.
    /// Negative if the clock was moved back.
    public func daysWaited(at now: StudyMoment) -> Int { now.days(since: plan.anchor) }

    /// Days until the review is due, 0 once it is. Agrees with `isReady` after travel, unlike `dueDay`.
    /// Ignores a retry, which can come sooner.
    public func daysUntilDue(at now: StudyMoment) -> Int {
        let days = daysWaited(at: now)
        return days < 0 ? 0 : max(0, plan.dueAfterDays - days)
    }

    public func isReady(at now: StudyMoment) -> Bool {
        let days = daysWaited(at: now)
        // A negative count means the clock was ahead at the time. Waiting could take months.
        return cardsUntilRetry == 0 || days >= plan.dueAfterDays || days < 0
    }

    /// Whether the student can be offered this now, counting a retry that still waits for other cards.
    public func isOffered(at now: StudyMoment) -> Bool { cardsUntilRetry != nil || isReady(at: now) }

    /// Missed, and offered again before its due day.
    func isSameDayRetry(at now: StudyMoment) -> Bool { cardsUntilRetry != nil && daysUntilDue(at: now) > 0 }

    /// Days waited for each day of the interval, `days` from now: 1 when it falls due. The clock moved back counts as 1.
    func lateness(at now: StudyMoment, after days: Int) -> Double {
        let waited = daysWaited(at: now)
        return waited < 0 ? 1 : Double(waited + days) / Double(intervalDays)
    }

    /// Ready as a retry before its due day.
    fileprivate func isRetryReady(at now: StudyMoment) -> Bool {
        cardsUntilRetry == 0 && now.days(since: plan.anchor) < plan.dueAfterDays
    }
}

/// Derived from persisted reviews, so restarts and corrections need no special handling.
public struct ReviewQueue: Sendable {
    /// Every scheduled card, due or not, least recently reviewed first.
    public let pending: [PendingReview]
    private let reviewedCardIDs: Set<String>

    public init(history: StudyHistory, scheduler: some ReviewScheduler = IntervalScheduler()) {
        self.init(reviews: history.reviews, scheduler: scheduler)
    }

    /// - Parameter reviews: in the order they were logged. A retry waits for other reviews in this list
    ///   only, so give each kind of practice with its own round its own queue.
    public init(reviews: [Review], scheduler: some ReviewScheduler = IntervalScheduler()) {
        var indices: [String: [Int]] = [:]
        for (index, review) in reviews.enumerated() { indices[review.cardID, default: []].append(index) }
        reviewedCardIDs = Set(indices.keys)
        pending = indices.values
            .sorted { $0.last! < $1.last! }
            .compactMap { cardIndices in
                let cardReviews = cardIndices.map { reviews[$0] }
                guard let plan = scheduler.plan(for: cardReviews) else { return nil }
                let last = cardReviews.last!
                let miss = cardReviews.last { $0.outcome != .success }
                let reason = plan.followsMiss ? miss ?? last : last
                let cardsSince = reviews.count - 1 - cardIndices.last!
                return PendingReview(
                    cardID: last.cardID, reasonObservationID: reason.observationID, plan: plan,
                    cardsUntilRetry: plan.retryAfterCards.map { max(0, $0 - cardsSince) })
            }
    }

    fileprivate init(pending: [PendingReview], reviewedCardIDs: Set<String>) { (self.pending, self.reviewedCardIDs) = (pending, reviewedCardIDs) }

    /// Those of `cardIDs` that can be practiced now: due, waiting for a retry, or never seen before.
    public func offeredCardIDs(at now: StudyMoment, from cardIDs: [String]) -> [String] {
        let waiting = Set(pending.filter { !$0.isOffered(at: now) }.map(\.cardID))
        return cardIDs.filter { !waiting.contains($0) }
    }

    /// The next ready review among `cardIDs`, otherwise the first of `cardIDs` never seen before.
    /// Retries go first, so that a backlog of due reviews cannot hold them up.
    /// `nil` means nothing is ready; a retry still waiting for other cards is not forced early.
    public func nextCard(at now: StudyMoment, from cardIDs: [String]) -> String? {
        let requested = Set(cardIDs)
        let ready = pending.filter { requested.contains($0.cardID) && $0.isReady(at: now) }
        return (ready.first { $0.isRetryReady(at: now) } ?? ready.first)?.cardID
            ?? cardIDs.first { !reviewedCardIDs.contains($0) }
    }
}

/// `ReviewQueue(reviews:)` with the usual intervals, one review at a time. It also tells which ones were extra practice.
struct ReviewTracker: Sendable {
    private struct Card {
        var state: IntervalScheduler.State
        /// Its latest review, by position.
        var last: Int
        var lastID: String
        /// Its latest review that was not a success.
        var missID: String?
    }
    private let scheduler = IntervalScheduler()
    private var cards: [String: Card] = [:]
    private var count = 0

    /// Returns whether the card was not due, new or waiting for a retry.
    mutating func take(_ review: Review) -> Bool {
        defer { count += 1 }
        let missID = review.outcome == .success ? nil : review.observationID
        guard var card = cards[review.cardID] else {
            cards[review.cardID] = Card(state: .init(review), last: count, lastID: review.observationID, missID: missID)
            return false
        }
        let isExtra = card.state.isEarly(review.moment, scheduler.intervalDays)
        card.state.take(review, scheduler.intervalDays)
        (card.last, card.lastID, card.missID) = (count, review.observationID, missID ?? card.missID)
        cards[review.cardID] = card
        return isExtra
    }

    var queue: ReviewQueue {
        ReviewQueue(pending: cards.sorted { $0.value.last < $1.value.last }.map { id, card in
            let plan = card.state.plan(scheduler)
            return PendingReview(
                cardID: id, reasonObservationID: plan.followsMiss ? card.missID ?? card.lastID : card.lastID, plan: plan,
                cardsUntilRetry: plan.retryAfterCards.map { max(0, $0 - (count - 1 - card.last)) })
        }, reviewedCardIDs: Set(cards.keys))
    }
}
