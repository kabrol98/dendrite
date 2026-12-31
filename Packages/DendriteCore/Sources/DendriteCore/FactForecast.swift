/// How many core cards she would meet before the last two weeks if she carries on as she has been. An estimate, not a promise.
public struct FactForecast: Hashable, Sendable {
    public enum Basis: Hashable, Sendable {
        /// A first guess: fewer than three days of answers, so it assumes the full daily time.
        case assumed
        /// Her own average, days without practice included.
        case recent
        /// Fewer than three days of answers since a break, so it assumes the full daily time again.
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
    /// Days in a row without practice that make a break.
    static let breakDays = 4

    /// Plays the days ahead with the rules in `offer`. `nil` without an MCAT date ahead, when there is nothing to count against.
    public func forecast(at now: StudyMoment, mcat: LocalDay?, practiceExams: [LocalDay], order: CardOrder? = nil) -> FactForecast? {
        guard let mcat, mcat >= now.localDay else { return nil }
        let order = order ?? library.order, today = now.localDay, intervals = IntervalScheduler().intervalDays
        let (pace, basis) = recentPace(at: now, mcat: mcat, practiceExams: practiceExams)
        let started = Set(record.reviews.map(\.cardID)), core = scheduled.filter(\.isCore)
        let unseen = order.sorted(core.filter { !started.contains($0.id) })
        let cards = pending.map { review in
            Card(
                step: intervals.firstIndex(of: review.intervalDays) ?? 0, day: -max(0, review.daysWaited(at: now)),
                seconds: Self.seconds(card(review.cardID), isNew: false))
        }
        // Her own rate. It starts at 85% right, which 40 real answers replace.
        let recent = record.reviews.suffix(300), right = Double(recent.count { $0.response.outcome == .success })
        let assumed = Double(max(0, 40 - recent.count))
        let missRate = min(0.9, 1 - (right + assumed * 0.85) / (Double(recent.count) + assumed))
        let current = offer(at: now, mcat: mcat, practiceExams: practiceExams, order: order)
        let days = (0..<max(0, mcat.days(since: today) - NewCardPlan.finalDays)).map { today.adding(days: $0) }

        /// Plays every day once and returns how many cards are left at the end.
        func play(_ seed: UInt64) -> Int {
            var (unseen, cards, random) = (unseen[...], cards, seed)
            func isMissed() -> Bool {
                random = random &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                return Double(random >> 33) / Double(1 << 31) < missRate
            }
            /// A missed card comes back the same day until she gets it.
            func retries(_ seconds: Int) -> Int {
                var total = 0
                repeat { total += seconds } while isMissed()
                return total
            }
            for (day, date) in days.enumerated() where !unseen.isEmpty {
                var left = pace - (day == 0 ? current.spent : 0)
                let introduced = day == 0 ? current.introduced : 0
                let due = cards.indices.filter { day - cards[$0].day >= intervals[cards[$0].step] }
                    .map { (index: $0, lateness: Double(day - cards[$0].day) / Double(intervals[cards[$0].step])) }
                    .sorted { ($1.lateness, $0.index) < ($0.lateness, $1.index) }
                var isFull = false
                for (index, _) in due {
                    let seconds = cards[index].seconds
                    guard seconds <= left else { isFull = true; break }
                    let isMissed = isMissed()
                    left -= seconds + (isMissed ? retries(seconds) : 0)
                    (cards[index].step, cards[index].day) = (isMissed ? 0 : min(cards[index].step + 1, intervals.count - 1), day)
                }
                if isFull { continue }
                let plan = NewCardPlan(unseen: unseen.count + introduced, today: date, mcat: mcat, practiceExams: practiceExams)
                for _ in 0..<max(0, plan.limit - introduced) {
                    guard let next = unseen.first, Self.seconds(next, isNew: true) <= left else { break }
                    unseen.removeFirst()
                    let seconds = Self.seconds(next, isNew: false)
                    left -= Self.seconds(next, isNew: true) + (isMissed() ? retries(seconds) : 0)
                    cards.append(Card(step: 0, day: day, seconds: seconds))
                }
            }
            return unseen.count
        }
        // The seeds are fixed, so the same answers always give the same number. One run alone would jump about.
        let runs = 5, left = unseen.isEmpty ? 0 : (1...runs).reduce(0) { $0 + play(UInt64($1)) } / runs
        return FactForecast(met: core.count - left, total: core.count, minutesPerDay: max(1, (pace + 30) / 60), basis: basis)
    }

    private struct Card { var step: Int, day: Int; let seconds: Int }

    /// Seconds a day over the last two weeks, or since she began or came back from a break. Today isn't over, and exam days
    /// have few cards, so neither counts. Days without practice count as zero, but a break as a whole says nothing about the
    /// days after it.
    ///
    /// A full day never lowers this: days close to the daily time, and days when she met every new card on offer, count as full.
    private func recentPace(at now: StudyMoment, mcat: LocalDay, practiceExams: [LocalDay]) -> (seconds: Int, basis: FactForecast.Basis) {
        var (known, spent, introduced): (Set<String>, [Int: Int], [Int: Int]) = ([], [:], [:])
        for review in record.reviews {
            let isNew = known.insert(review.cardID).inserted, card = card(review.cardID), ago = now.days(since: review.moment)
            spent[ago, default: 0] += Self.seconds(card, isNew: isNew)
            if isNew, card?.isCore == true { introduced[ago, default: 0] += 1 }
        }
        var (unseen, total, days, practiced, missed) = (scheduled.count { $0.isCore && !known.contains($0.id) } + introduced[0, default: 0], 0, 0, 0, 0)
        // Zeros wait here until an earlier day with practice shows that they are not a break.
        var zeros = 0
        for ago in stride(from: 1, through: min(Self.recentDays, spent.keys.max() ?? 0), by: 1) {
            unseen += introduced[ago, default: 0]
            missed = spent[ago] == nil ? missed + 1 : 0
            if missed >= Self.breakDays { zeros = 0; break }
            let plan = NewCardPlan(unseen: unseen, today: now.localDay.adding(days: -ago), mcat: mcat, practiceExams: practiceExams)
            guard plan.pause == nil else { continue }
            guard let seconds = spent[ago] else { zeros += 1; continue }
            let isFull = seconds >= Self.dailySeconds - 60 || (plan.limit > 0 && introduced[ago, default: 0] >= plan.limit)
            total += isFull ? max(seconds, Self.dailySeconds) : seconds
            (days, practiced, zeros) = (days + zeros + 1, practiced + 1, 0)
        }
        guard practiced >= 3 else { return (Self.dailySeconds, missed >= Self.breakDays ? .restarting : .assumed) }
        return (total / (days + zeros), .recent)
    }
}
