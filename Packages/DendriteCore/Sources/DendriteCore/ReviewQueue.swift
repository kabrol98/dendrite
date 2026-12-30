public struct ReviewPlan: Hashable, Sendable {
    public var dueDay: LocalDay
    /// Show again before `dueDay`, once this many other reviews have followed the card's last one.
    public var retryAfterCards: Int?

    public init(dueDay: LocalDay, retryAfterCards: Int? = nil) {
        self.dueDay = dueDay
        self.retryAfterCards = retryAfterCards
    }
}

/// Replaceable scheduling policy.
public protocol ReviewScheduler: Sendable {
    /// - Parameter history: one card's reviews, oldest first, never empty.
    /// - Returns: `nil` when the card needs no further review.
    func plan(for history: [Review]) -> ReviewPlan?
}

/// Anything but an independent success is retried after some other cards and checked on a
/// later day. Only an independent success on or after the check day clears it.
public struct RetryScheduler: ReviewScheduler {
    public var interveningCards: Int
    public var checkAfterDays: Int

    public init(interveningCards: Int = 3, checkAfterDays: Int = 1) {
        self.interveningCards = max(0, interveningCards)
        self.checkAfterDays = max(1, checkAfterDays)
    }

    public func plan(for history: [Review]) -> ReviewPlan? {
        guard let miss = history.lastIndex(where: { !$0.response.isIndependentSuccess }) else { return nil }
        let dueDay = history[miss].moment.localDay.adding(days: checkAfterDays)
        let successes = history[(miss + 1)...]
        if successes.contains(where: { $0.moment.localDay >= dueDay }) { return nil }
        return ReviewPlan(dueDay: dueDay, retryAfterCards: successes.isEmpty ? interveningCards : nil)
    }
}

public struct PendingReview: Hashable, Sendable {
    public let cardID: String
    /// The latest attempt that was not an independent success, or the latest review if none.
    public let reasonObservationID: String
    public let dueDay: LocalDay
    /// Other cards still to come before a same-day retry. `nil` once retried.
    public let cardsUntilRetry: Int?

    public func isReady(on day: LocalDay) -> Bool { cardsUntilRetry == 0 || dueDay <= day }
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
                    cardID: last.cardID, reasonObservationID: reason.observationID, dueDay: plan.dueDay,
                    cardsUntilRetry: plan.retryAfterCards.map { max(0, $0 - cardsSince) })
            }
    }

    /// The next ready review, otherwise the first of `cardIDs` never seen before.
    /// `nil` means nothing is ready; a retry still waiting for other cards is not forced early.
    public func nextCard(on day: LocalDay, from cardIDs: [String]) -> String? {
        pending.first { $0.isReady(on: day) }?.cardID ?? cardIDs.first { !reviewedCardIDs.contains($0) }
    }
}
