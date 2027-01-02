import DendriteCore
import Foundation

/// Why a card comes back, from the recorded history. The wording never names the card, so it cannot give an answer away.
public enum ReviewReason: Hashable {
    public enum Kind: Hashable { case typed, drawing, ratedCard, claimed, question }
    /// What counted as the miss. The last two are the student's own ratings.
    public enum Miss: Hashable { case wrong, shown, skipped, helped, ratedPartly, ratedMissed }

    /// `daysAgo` is `nil` when the miss carries a date still to come.
    case check(Miss, kind: Kind, daysAgo: Int?)
    /// Missed today and waiting for a few other cards.
    case retry(Miss, kind: Kind, daysAgo: Int?)
    case routine(daysAgo: Int, interval: Int, kind: Kind)
    case clockMovedBack(kind: Kind)

    public init(_ review: PendingReview, observation: StudyObservation?, now: StudyMoment) {
        var kind = Kind.typed
        let miss: Miss
        switch observation?.body {
        case .drawingSelfGrade(_, let grade): (miss, kind) = (grade == .partial ? .ratedPartly : .ratedMissed, .drawing)
        case .attempt(let attempt):
            miss = switch attempt.response {
            case .revealed: .shown
            case .skipped: .skipped
            case .answered(_, isCorrect: true, _): .helped
            default: .wrong
            }
        default: miss = .wrong
        }
        self.init(review, miss, kind, occurred: observation?.occurred, now: now)
    }

    public init(_ review: PendingReview, fact: FactReview?, now: StudyMoment) {
        switch fact?.response {
        case .rated(let grade): self.init(review, grade == .partial ? .ratedPartly : .ratedMissed, .ratedCard, occurred: fact?.moment, now: now)
        case .claimed: self.init(review, .wrong, .claimed, occurred: fact?.moment, now: now)
        case .shown: self.init(review, .shown, .typed, occurred: fact?.moment, now: now)
        default: self.init(review, .wrong, .typed, occurred: fact?.moment, now: now)
        }
    }

    private init(_ review: PendingReview, _ miss: Miss, _ kind: Kind, occurred: StudyMoment?, now: StudyMoment) {
        let waited = review.daysWaited(at: now)
        guard waited >= 0 else { self = .clockMovedBack(kind: kind); return }
        guard review.followsMiss else { self = .routine(daysAgo: waited, interval: review.intervalDays, kind: kind); return }
        let days = occurred.map { now.days(since: $0) }.flatMap { $0 < 0 ? nil : $0 }
        self = review.cardsUntilRetry != nil && review.daysUntilDue(at: now) > 0 ? .retry(miss, kind: kind, daysAgo: days) : .check(miss, kind: kind, daysAgo: days)
    }

    /// A session question comes back after a miss or an opened hint, and some once after a right answer.
    public init(_ review: QuestionBank.Review, now: StudyMoment) {
        let days = now.days(since: review.last.used)
        if review.isCheck, days >= 0 { self = .routine(daysAgo: days, interval: days + review.daysAway, kind: .question); return }
        let isWrong = review.last.optionID.map { $0 != review.question.content.keyID } ?? false
        self = days < 0 ? .clockMovedBack(kind: .question) : .check(isWrong ? .wrong : .helped, kind: .question, daysAgo: days)
    }

    @MainActor private static func ago(_ days: Int?) -> String { days.map { StudyModel.ago($0) } ?? "earlier" }
    private static func after(_ days: Int) -> String { "\(days) \(days == 1 ? "day" : "days") later" }

    fileprivate static func items(_ count: Int, _ kind: Kind) -> String { "\(count) \(kind == .drawing ? "drawing" : kind == .question ? "question" : "card")\(count == 1 ? "" : "s")" }

    /// For the card that is showing.
    @MainActor public var sentence: String {
        switch self {
        case .check(let miss, _, let days): "You \(miss.this) \(Self.ago(days)), so it’s back for a check."
        case .retry(let miss, _, let days): "You \(miss.this) \(Self.ago(days)), so here’s another try."
        case .routine(let days, _, .claimed): "You said you had this right \(Self.ago(days)), so it’s due for a check."
        case .routine(let days, _, let kind) where kind != .typed && kind != .question: "You marked this “Got it” \(Self.ago(days)), so it’s due for a check."
        case .routine(let days, _, _): "You got this right \(Self.ago(days)) without help, so it’s due for a check."
        case .clockMovedBack(let kind): "The iPad’s date has moved back since you \(kind == .drawing ? "drew" : "answered") this, so it’s ready now."
        }
    }

    /// For several cards with the same reason.
    @MainActor public func sentence(for count: Int, isReady: Bool) -> String {
        let back = count == 1 ? (isReady ? "it’s back" : "it will be back") : (isReady ? "they’re back" : "they’ll be back")
        return switch self {
        case .check(let miss, let kind, let days): "You \(miss.several(count, kind)) \(Self.ago(days)), so \(back) for a check."
        case .retry(let miss, let kind, let days): "You \(miss.several(count, kind)) \(Self.ago(days)). \(count == 1 ? "It comes" : "They come") back after a few other cards."
        case .routine(let days, let interval, .claimed): "You said you had \(Self.items(count, .claimed)) right \(Self.ago(days)). The next check is \(Self.after(interval))."
        case .routine(let days, let interval, let kind) where kind != .typed && kind != .question: "You marked \(Self.items(count, kind)) “Got it” \(Self.ago(days)). The next check is \(Self.after(interval))."
        case .routine(let days, let interval, let kind): "You got \(kind == .question ? Self.items(count, kind) : "\(count)") right \(Self.ago(days)) without help. The next check is \(Self.after(interval))."
        case .clockMovedBack(let kind): "The iPad’s date has moved back since you \(kind == .drawing ? "drew" : "answered") \(kind == .question ? Self.items(count, kind) : "\(count)"), so \(count == 1 ? "it’s" : "they’re") ready now."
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
        case .ratedPartly: "marked this “Partly”"
        case .ratedMissed: "marked this “Missed it”"
        }
    }
    func several(_ count: Int, _ kind: ReviewReason.Kind) -> String {
        switch self {
        case .wrong: "missed \(kind == .question ? ReviewReason.items(count, kind) : "\(count)")"
        case .shown: "looked at \(count) \(count == 1 ? "answer" : "answers")"
        case .skipped: "skipped \(count)"
        case .helped: kind == .question ? "used a hint on \(ReviewReason.items(count, kind))" : "needed help with \(count)"
        case .ratedPartly: "marked \(ReviewReason.items(count, kind)) “Partly”"
        case .ratedMissed: "marked \(ReviewReason.items(count, kind)) “Missed it”"
        }
    }
}

/// The reviews that fall on one day, without naming any card.
public struct ReviewDay: Identifiable, Equatable {
    /// 0 is today, including anything overdue.
    public let daysAway: Int
    public let day: LocalDay
    public let count: Int
    /// How many of them are practice questions, which come back in study sessions. The rest are cards.
    public var questions = 0
    /// One sentence per reason, the most common first.
    public let reasons: [String]
    public var id: Int { daysAway }
    public var text: String { Self.text(count, questions: questions) }
    public static func text(_ count: Int, questions: Int) -> String {
        [(count - questions, "card"), (questions, "question")].filter { $0.0 > 0 }.map { TopicCatalog.items($0.0, $0.1) }.joined(separator: " · ")
    }
    public var title: String {
        switch daysAway {
        case 0: "Today"
        case 1: "Tomorrow"
        default: day.friendly
        }
    }
}

extension StudyModel {
    public static let newCardReason = "This card is new."
    public static let newDrawingReason = "You haven’t drawn this one yet."

    /// Works before the answer only: recording one changes the schedule.
    public func reviewReason(for card: RecallCard) -> String {
        guard let review = schedule?.queue.pending.first(where: { $0.cardID == card.id }) else {
            return card.exercise == .draw ? Self.newDrawingReason : Self.newCardReason
        }
        if schedule?.isHeld(card.id, at: now()) == true { return "Extra practice. You went over this today, so a right answer doesn’t count." }
        return reviewReason(review) { self.reason(review, now: $0) }
    }

    /// Structure cards are in the study history, which also knows about hints and skips.
    private func reason(_ review: PendingReview, now: StudyMoment) -> ReviewReason {
        if let fact = schedule?.record.reviews.last(where: { $0.id == review.reasonObservationID }) { return ReviewReason(review, fact: fact, now: now) }
        return ReviewReason(review, observation: history.entries.first { $0.observation.id == review.reasonObservationID }?.observation, now: now)
    }

    /// For any kind of card. `reason` is only asked when the review is due.
    public func reviewReason(_ review: PendingReview, _ reason: (StudyMoment) -> ReviewReason) -> String {
        let moment = now()
        if !review.isReady(at: moment), review.cardsUntilRetry == nil {
            let days = review.daysUntilDue(at: moment)
            return "Extra practice. This isn’t due until \(days == 1 ? "tomorrow" : moment.localDay.adding(days: days).friendly)."
        }
        return reason(moment).sentence
    }

    /// Reviews by day, soonest first, session questions included. New cards are never due, so they are left out.
    /// `expected` holds the day each card is likely to be offered, when that is later than its due day.
    public func upcomingReviews(expected: [String: Int], questions: [QuestionBank.Review] = []) -> [ReviewDay] {
        let moment = now()
        let observations = Dictionary(history.entries.map { ($0.observation.id, $0.observation) }) { first, _ in first }
        let facts = Dictionary((schedule?.record.reviews ?? []).map { ($0.id, $0) }) { first, _ in first }
        var days: [Int: [ReviewReason: Int]] = [:]
        for review in schedule?.pending ?? [] {
            let id = review.reasonObservationID
            let reason = facts[id].map { ReviewReason(review, fact: $0, now: moment) } ?? ReviewReason(review, observation: observations[id], now: moment)
            // A waiting retry can be practiced today.
            let away = expected[review.cardID] ?? (review.cardsUntilRetry != nil ? 0 : review.daysUntilDue(at: moment))
            days[away, default: [:]][reason, default: 0] += 1
        }
        for review in questions { days[review.daysAway, default: [:]][ReviewReason(review, now: moment), default: 0] += 1 }
        return Self.reviewDays(days, questions: Dictionary(grouping: questions, by: \.daysAway).mapValues(\.count), from: moment)
    }

    private static func reviewDays(_ days: [Int: [ReviewReason: Int]], questions: [Int: Int], from moment: StudyMoment) -> [ReviewDay] {
        days.sorted { $0.key < $1.key }.map { away, reasons in
            let sentences = reasons.map { (count: $0.value, text: $0.key.sentence(for: $0.value, isReady: away == 0)) }
                .sorted { ($1.count, $0.text) < ($0.count, $1.text) }
            return ReviewDay(daysAway: away, day: moment.localDay.adding(days: away), count: reasons.values.reduce(0, +), questions: questions[away] ?? 0, reasons: sentences.map(\.text))
        }
    }
}
