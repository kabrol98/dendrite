public struct ReviewPlan: Hashable, Sendable {
    /// The review is due `dueAfterDays` calendar days after this moment.
    public var anchor: StudyMoment
    public var dueAfterDays: Int
    /// Show again before the due day, once this many other reviews have followed the card's last one.
    public var retryAfterCards: Int?

    public init(anchor: StudyMoment, dueAfterDays: Int, retryAfterCards: Int? = nil) {
        self.anchor = anchor
        self.dueAfterDays = dueAfterDays
        self.retryAfterCards = retryAfterCards
    }
}

/// Replaceable scheduling policy.
public protocol ReviewScheduler: Sendable {
    /// - Parameter history: one card's reviews in the order they were logged, never empty. Their times
    ///   can go backwards if the device clock was changed.
    /// - Returns: `nil` when the card needs no further review.
    func plan(for history: [Review]) -> ReviewPlan?
}

/// Anything but an independent success is retried after some other cards and checked on a
/// later day. Only an independent success on or after the check day clears it. The check counts
/// from the earliest moment since the miss, in case the miss was logged with the clock ahead.
public struct RetryScheduler: ReviewScheduler {
    public var interveningCards: Int
    public var checkAfterDays: Int

    public init(interveningCards: Int = 3, checkAfterDays: Int = 1) {
        self.interveningCards = max(0, interveningCards)
        self.checkAfterDays = max(1, checkAfterDays)
    }

    public func plan(for history: [Review]) -> ReviewPlan? {
        guard let miss = history.lastIndex(where: { !$0.response.isIndependentSuccess }) else { return nil }
        var anchor = history[miss].moment
        let successes = history[(miss + 1)...]
        for moment in successes.map(\.moment) {
            if moment.days(since: anchor) >= checkAfterDays { return nil }
            if moment.millisecondsSince1970 < anchor.millisecondsSince1970 { anchor = moment }
        }
        return ReviewPlan(
            anchor: anchor, dueAfterDays: checkAfterDays,
            retryAfterCards: successes.isEmpty ? interveningCards : nil)
    }
}

public struct PendingReview: Hashable, Sendable {
    public let cardID: String
    /// The latest attempt that was not an independent success, or the latest review if none.
    public let reasonObservationID: String
    fileprivate let plan: ReviewPlan
    /// Other cards still to come before a same-day retry. `nil` once retried.
    public let cardsUntilRetry: Int?

    /// For display, in the zone the card was studied in. After travel, `isReady` decides.
    public var dueDay: LocalDay { plan.anchor.localDay.adding(days: plan.dueAfterDays) }

    public func isReady(at now: StudyMoment) -> Bool {
        let days = now.days(since: plan.anchor)
        // A negative count means the clock was ahead at the time. Waiting could take months.
        return cardsUntilRetry == 0 || days >= plan.dueAfterDays || days < 0
    }
}

/// Derived from persisted reviews, so restarts and corrections need no special handling.
public struct ReviewQueue: Sendable {
    /// Least recently reviewed first.
    public let pending: [PendingReview]
    private let reviewedCardIDs: Set<String>

    public init(history: StudyHistory, scheduler: some ReviewScheduler = RetryScheduler()) {
        let reviews = history.reviews
        var indices: [String: [Int]] = [:]
        for (index, review) in reviews.enumerated() { indices[review.cardID, default: []].append(index) }
        reviewedCardIDs = Set(indices.keys)
        pending = indices.values
            .sorted { $0.last! < $1.last! }
            .compactMap { cardIndices in
                let cardReviews = cardIndices.map { reviews[$0] }
                guard let plan = scheduler.plan(for: cardReviews) else { return nil }
                let last = cardReviews.last!
                let reason = cardReviews.last { !$0.response.isIndependentSuccess } ?? last
                let cardsSince = reviews.count - 1 - cardIndices.last!
                return PendingReview(
                    cardID: last.cardID, reasonObservationID: reason.observationID, plan: plan,
                    cardsUntilRetry: plan.retryAfterCards.map { max(0, $0 - cardsSince) })
            }
    }

    /// The next ready review among `cardIDs`, otherwise the first of `cardIDs` never seen before.
    /// `nil` means nothing is ready; a retry still waiting for other cards is not forced early.
    public func nextCard(at now: StudyMoment, from cardIDs: [String]) -> String? {
        let requested = Set(cardIDs)
        return pending.first { requested.contains($0.cardID) && $0.isReady(at: now) }?.cardID
            ?? cardIDs.first { !reviewedCardIDs.contains($0) }
    }
}
