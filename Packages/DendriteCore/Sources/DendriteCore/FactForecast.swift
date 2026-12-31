/// How many core cards she would meet before the last two weeks if she carries on as she has been. An estimate, not a promise.
public struct FactForecast: Hashable, Sendable {
    public enum Basis: Hashable, Sendable {
        /// Too few days of answers yet, so it assumes the full daily time.
        case assumed
        /// Her own average, days without practice included.
        case recent
        /// No practice in the last two weeks, so it assumes the full daily time again.
        case restarting
    }

    /// Core cards she would have answered at least once, out of all that are not hidden or known already.
    public let met, total: Int
    public let minutesPerDay: Int
    public let basis: Basis
    public var meetsAll: Bool { met >= total }
}

extension FactSchedule {
    /// Days of answers that `forecast` looks back over.
    static let recentDays = 14

    /// Plays the days ahead with the rules in `offer`. `nil` without an MCAT date ahead, when there is nothing to count against.
    public func forecast(at now: StudyMoment, mcat: LocalDay?, practiceExams: [LocalDay], order: CardOrder? = nil) -> FactForecast? {
        guard let mcat, mcat >= now.localDay else { return nil }
        let order = order ?? library.order, today = now.localDay, intervals = IntervalScheduler().intervalDays
        let (pace, basis) = recentPace(at: now, mcat: mcat, practiceExams: practiceExams)
        let started = Set(record.reviews.map(\.cardID)), core = scheduled.filter(\.isCore)
        var unseen = order.sorted(core.filter { !started.contains($0.id) })[...]

        struct Card { var step: Int, day: Int; let seconds: Int }
        var cards = pending.map { review in
            Card(
                step: intervals.firstIndex(of: review.intervalDays) ?? 0, day: -max(0, review.daysWaited(at: now)),
                seconds: Self.seconds(card(review.cardID), isNew: false))
        }
        // Misses fall at even steps, at her own rate. A few made-up answers keep the first real ones from deciding it.
        let recent = record.reviews.suffix(300), right = recent.count { $0.response.outcome == .success }
        let missRate = 1 - Double(right + 17) / Double(recent.count + 20)
        var misses = 0.5
        func isMissed() -> Bool {
            misses += missRate
            guard misses >= 1 else { return false }
            misses -= 1
            return true
        }

        let current = offer(at: now, mcat: mcat, practiceExams: practiceExams, order: order)
        for day in 0..<max(0, mcat.days(since: today) - NewCardPlan.finalDays) where !unseen.isEmpty {
            var left = pace - (day == 0 ? current.spent : 0)
            let introduced = day == 0 ? current.introduced : 0
            let due = cards.indices.filter { day - cards[$0].day >= intervals[cards[$0].step] }
                .map { (index: $0, lateness: Double(day - cards[$0].day) / Double(intervals[cards[$0].step])) }
                .sorted { ($1.lateness, $0.index) < ($0.lateness, $1.index) }
            var isFull = false
            for (index, _) in due {
                guard cards[index].seconds <= left else { isFull = true; break }
                left -= cards[index].seconds
                if isMissed() { cards[index].step = 0; left -= cards[index].seconds } else { cards[index].step = min(cards[index].step + 1, intervals.count - 1) }
                cards[index].day = day
            }
            if isFull { continue }
            let plan = NewCardPlan(unseen: unseen.count + introduced, today: today.adding(days: day), mcat: mcat, practiceExams: practiceExams)
            for _ in 0..<max(0, plan.limit - introduced) {
                guard let next = unseen.first, Self.seconds(next, isNew: true) <= left else { break }
                unseen.removeFirst()
                let seconds = Self.seconds(next, isNew: false)
                left -= Self.seconds(next, isNew: true) + (isMissed() ? seconds : 0)
                cards.append(Card(step: 0, day: day, seconds: seconds))
            }
        }
        return FactForecast(met: core.count - unseen.count, total: core.count, minutesPerDay: max(1, (pace + 30) / 60), basis: basis)
    }

    /// Seconds a day over the last two weeks, or since she began. Today isn't over, and exam days have few cards, so neither
    /// counts. A day when she met every new card on offer counts as a full one: she ran out of cards, not of time.
    private func recentPace(at now: StudyMoment, mcat: LocalDay, practiceExams: [LocalDay]) -> (seconds: Int, basis: FactForecast.Basis) {
        var (known, spent, introduced): (Set<String>, [Int: Int], [Int: Int]) = ([], [:], [:])
        for review in record.reviews {
            let isNew = known.insert(review.cardID).inserted, card = card(review.cardID), ago = now.days(since: review.moment)
            spent[ago, default: 0] += Self.seconds(card, isNew: isNew)
            if isNew, card?.isCore == true { introduced[ago, default: 0] += 1 }
        }
        let started = Set(record.reviews.map(\.cardID))
        var (unseen, total, days) = (scheduled.count { $0.isCore && !started.contains($0.id) } + introduced[0, default: 0], 0, 0)
        for ago in stride(from: 1, through: min(Self.recentDays, spent.keys.max() ?? 0), by: 1) {
            unseen += introduced[ago, default: 0]
            let plan = NewCardPlan(unseen: unseen, today: now.localDay.adding(days: -ago), mcat: mcat, practiceExams: practiceExams)
            guard plan.pause == nil else { continue }
            let isFull = plan.limit > 0 && introduced[ago, default: 0] >= plan.limit
            total += max(spent[ago, default: 0], isFull ? Self.dailySeconds : 0)
            days += 1
        }
        guard days >= 3 else { return (Self.dailySeconds, .assumed) }
        return total / days < 60 ? (Self.dailySeconds, .restarting) : (total / days, .recent)
    }
}
