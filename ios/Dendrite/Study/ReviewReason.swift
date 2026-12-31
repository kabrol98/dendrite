import DendriteCore
import Foundation

/// Why a card comes back, from the recorded history. The wording never names the card, so it cannot give an answer away.
enum ReviewReason: Hashable {
    /// What counted as the miss.
    enum Miss: Hashable { case wrong, shown, skipped, helped }

    /// `daysAgo` is `nil` when the miss carries a date still to come.
    case check(Miss, daysAgo: Int?)
    /// Missed today and waiting for a few other cards.
    case retry(Miss, daysAgo: Int?)
    case routine(daysAgo: Int, interval: Int)
    case clockMovedBack

    init(_ review: PendingReview, response: AttemptResponse?, occurred: StudyMoment?, now: StudyMoment) {
        let waited = review.daysWaited(at: now)
        guard waited >= 0 else { self = .clockMovedBack; return }
        guard review.followsMiss else { self = .routine(daysAgo: waited, interval: review.intervalDays); return }
        let miss: Miss = switch response {
        case .revealed: .shown
        case .skipped: .skipped
        case .answered(_, isCorrect: true, _): .helped
        default: .wrong
        }
        let days = occurred.map { now.days(since: $0) }.flatMap { $0 < 0 ? nil : $0 }
        self = review.cardsUntilRetry != nil && review.daysUntilDue(at: now) > 0 ? .retry(miss, daysAgo: days) : .check(miss, daysAgo: days)
    }

    @MainActor private static func ago(_ days: Int?) -> String { days.map { StudyModel.ago($0) } ?? "earlier" }
    private static func after(_ days: Int) -> String { "after \(days) \(days == 1 ? "day" : "days")" }

    /// For the card that is showing.
    @MainActor var sentence: String {
        switch self {
        case .check(let miss, let days): "You \(miss.this) \(Self.ago(days)), so it’s back for a check."
        case .retry(let miss, let days): "You \(miss.this) \(Self.ago(days)), so here’s another try."
        case .routine(let days, let interval): "You got this right \(Self.ago(days)) without help. The next check is due \(Self.after(interval))."
        case .clockMovedBack: "The iPad’s date has moved back since you answered this, so it’s ready now."
        }
    }

    /// For several cards with the same reason.
    @MainActor func sentence(for count: Int, isReady: Bool) -> String {
        let back = count == 1 ? (isReady ? "it’s back" : "it will be back") : (isReady ? "they’re back" : "they’ll be back")
        return switch self {
        case .check(let miss, let days): "You \(miss.several(count)) \(Self.ago(days)), so \(back) for a check."
        case .retry(let miss, let days): "You \(miss.several(count)) \(Self.ago(days)). \(count == 1 ? "It comes" : "They come") back after a few other cards."
        case .routine(let days, let interval): "You got \(count) right \(Self.ago(days)) without help. The next check is due \(Self.after(interval))."
        case .clockMovedBack: "The iPad’s date has moved back since you answered \(count), so \(count == 1 ? "it’s" : "they’re") ready now."
        }
    }
}

private extension ReviewReason.Miss {
    var this: String {
        switch self {
        case .wrong: "missed this"
        case .shown: "looked at the answer"
        case .skipped: "skipped this"
        case .helped: "needed help with this"
        }
    }
    func several(_ count: Int) -> String {
        switch self {
        case .wrong: "missed \(count)"
        case .shown: "looked at \(count) \(count == 1 ? "answer" : "answers")"
        case .skipped: "skipped \(count)"
        case .helped: "needed help with \(count)"
        }
    }
}

/// The reviews that fall on one day, without naming any card.
struct ReviewDay: Identifiable, Equatable {
    /// 0 is today, including anything overdue.
    let daysAway: Int
    let day: LocalDay
    let count: Int
    /// One sentence per reason, the most common first.
    let reasons: [String]
    var id: Int { daysAway }
    var title: String {
        switch daysAway {
        case 0: "Today"
        case 1: "Tomorrow"
        default: day.friendly
        }
    }
}

extension StudyModel {
    static let newCardReason = "This card is new."

    /// Works before the answer only: recording one changes the schedule.
    func reviewReason(for cardID: String) -> String {
        guard let review = queue.pending.first(where: { $0.cardID == cardID }) else { return Self.newCardReason }
        let moment = now()
        if !review.isReady(at: moment), review.cardsUntilRetry == nil {
            let days = review.daysUntilDue(at: moment)
            return "Extra practice. This isn’t due until \(days == 1 ? "tomorrow" : moment.localDay.adding(days: days).friendly)."
        }
        let observation = history.entries.first { $0.observation.id == review.reasonObservationID }?.observation
        return Self.reason(review, observation, moment).sentence
    }

    private static func reason(_ review: PendingReview, _ observation: StudyObservation?, _ now: StudyMoment) -> ReviewReason {
        var response: AttemptResponse?
        if case .attempt(let attempt) = observation?.body { response = attempt.response }
        return ReviewReason(review, response: response, occurred: observation?.occurred, now: now)
    }

    private var typedCardIDs: Set<String> { Set(deck.questions.values.joined().map(\.id)) }

    var newCardCount: Int { typedCardIDs.subtracting(queue.pending.map(\.cardID)).count }

    /// Reviews by day, soonest first. New cards are never due, so they are left out.
    var upcomingReviews: [ReviewDay] {
        let (moment, cards) = (now(), typedCardIDs)
        let observations = Dictionary(history.entries.map { ($0.observation.id, $0.observation) }) { first, _ in first }
        var days: [Int: [ReviewReason: Int]] = [:]
        for review in queue.pending where cards.contains(review.cardID) {
            let reason = Self.reason(review, observations[review.reasonObservationID], moment)
            // A waiting retry can be practiced today.
            let away = review.cardsUntilRetry != nil ? 0 : review.daysUntilDue(at: moment)
            days[away, default: [:]][reason, default: 0] += 1
        }
        return days.sorted { $0.key < $1.key }.map { away, reasons in
            let sentences = reasons.map { (count: $0.value, text: $0.key.sentence(for: $0.value, isReady: away == 0)) }
                .sorted { ($1.count, $0.text) < ($0.count, $1.text) }
            return ReviewDay(daysAway: away, day: moment.localDay.adding(days: away), count: reasons.values.reduce(0, +), reasons: sentences.map(\.text))
        }
    }
}
