/// How many core cards she would meet before the last two weeks if she carries on as she has been. An estimate, not a promise.
public struct FactForecast: Hashable, Sendable {
    public enum Basis: Hashable, Sendable {
        /// A first guess: fewer than three days of answers, so it also counts on days of the full daily time.
        case assumed
        /// Her own average, days without practice included.
        case recent
        /// Away for longer than usual, or just back. The number is what her usual rhythm would give.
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
    static let recentDays = 21

    /// Plays the days ahead with the rules in `offer`. `nil` without an MCAT date ahead, when there is nothing to count against.
    public func forecast(at now: StudyMoment, mcat: LocalDay?, practiceExams: [LocalDay], order: CardOrder? = nil) -> FactForecast? {
        guard let mcat, mcat >= now.localDay else { return nil }
        let order = order ?? library.order, today = now.localDay, intervals = IntervalScheduler().intervalDays
        let rhythm = recentRhythm(at: now, mcat: mcat, practiceExams: practiceExams)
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
                // Spreads her days with practice evenly.
                guard Int(Double(day + 1) * rhythm.share + 0.5) > Int(Double(day) * rhythm.share + 0.5) else { continue }
                var left = rhythm.session - (day == 0 ? current.spent : 0)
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
        return FactForecast(
            met: core.count - left, total: core.count, minutesPerDay: max(1, Int((Double(rhythm.session) * rhythm.share / 60).rounded())), basis: rhythm.basis)
    }

    private struct Card { var step: Int, day: Int; let seconds: Int }

    private struct Rhythm {
        /// Seconds on a day with practice, and the share of days that have any.
        let session: Int, share: Double
        let basis: FactForecast.Basis
    }

    /// Her last three weeks, without today, which isn't over. The longest gap counts only as long as the second longest. So one
    /// break changes nothing, however long it is, and gaps that keep coming back count in full.
    private func recentRhythm(at now: StudyMoment, mcat: LocalDay, practiceExams: [LocalDay]) -> Rhythm {
        var (known, spent, introduced): (Set<String>, [Int: Int], [Int: Int]) = ([], [:], [:])
        for review in record.reviews {
            let isNew = known.insert(review.cardID).inserted, card = card(review.cardID), ago = now.days(since: review.moment)
            spent[ago, default: 0] += Self.seconds(card, isNew: isNew)
            if isNew, card?.isCore == true { introduced[ago, default: 0] += 1 }
        }
        var unseen = scheduled.count { $0.isCore && !known.contains($0.id) } + introduced[0, default: 0]
        var (sessions, practiced, gaps, sinceLongest): ([Int], Int, [Int], Int) = ([], 0, [0], 0)
        for ago in stride(from: 1, through: min(Self.recentDays, spent.keys.max() ?? 0), by: 1) {
            unseen += introduced[ago, default: 0]
            guard let seconds = spent[ago] else {
                gaps[gaps.count - 1] += 1
                if gaps.last == gaps.max() { sinceLongest = practiced }
                continue
            }
            practiced += 1
            gaps.append(0)
            let plan = NewCardPlan(unseen: unseen, today: now.localDay.adding(days: -ago), mcat: mcat, practiceExams: practiceExams)
            // Exam days have few cards, so they say nothing about her time.
            guard plan.pause == nil else { continue }
            // A day when she met every new card on offer is a full one: she ran out of cards, not of time.
            let isFull = seconds >= Self.dailySeconds - 60 || (plan.limit > 0 && introduced[ago, default: 0] >= plan.limit)
            sessions.append(isFull ? max(seconds, Self.dailySeconds) : seconds)
        }
        gaps.sort(by: >)
        let longest = gaps[0], usual = gaps.count > 1 ? gaps[1] : 0
        let days = practiced + gaps.reduce(0, +) - longest + usual
        // Until there are three days with practice, full days make up for the missing ones.
        let assumed = max(0, 3 - practiced), assumedSessions = max(0, 3 - sessions.count)
        return Rhythm(
            session: (sessions.reduce(0, +) + assumedSessions * Self.dailySeconds) / (sessions.count + assumedSessions),
            share: Double(practiced + assumed) / Double(days + assumed),
            basis: longest - usual >= 4 && sinceLongest < 3 ? .restarting : assumed > 0 ? .assumed : .recent)
    }
}
