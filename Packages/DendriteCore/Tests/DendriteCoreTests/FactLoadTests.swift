import Foundation
import Testing
@testable import DendriteCore

/// Plays a made-up student through 77 days with the shipped cards. She is right 85% of the time, from a fixed seed.
/// The exam dates are made up. Times are the same estimates the schedule uses.
struct Student {
    struct Outcome { var met = 0, minutes: [Double] = [], mostDue = 0, order: [String] = [], forecasts: [Int: CardForecast] = [:] }

    static let start = LocalDay("2030-04-10")!, days = 77, exams = [14, 28, 42, 49, 56, 63, 70].map { start.adding(days: $0) }
    static var mcat: LocalDay { start.adding(days: days) }

    let cards: RecallCards
    var missed: Set<Int> = []
    /// She stops once this much time has passed.
    var limit = Int.max
    var seed: UInt64 = 1
    var right = 0.85
    /// Broad topics on which she missed five practice questions the day before she starts, and is right on 60% of the cards.
    var struggles: Set<String> = []
    /// Whether topics that need work go first, as in the app.
    var putsWeakTopicsFirst = true
    /// `nil` is the app's own rule.
    var weakEvery: Int?
    /// Topics of lessons logged on the first day.
    var watched: Set<String> = []
    /// Days on which to note the forecast.
    var notes: Set<Int> = Set(stride(from: 3, to: 77, by: 7))

    static func noon(_ day: Int, _ second: Int = 0) -> StudyMoment {
        let morning = start.adding(days: day)
        let at = moment("\(morning)T14:00:00Z")
        return StudyMoment(at.instant.addingTimeInterval(Double(second)), in: .gmt)
    }

    func play() -> Outcome {
        var (outcome, random, seen) = (Outcome(), seed, Set<String>())
        let broad = TopicStrengths.LessonTopics(cards.library!.syllabus).broad
        func isRight(_ card: RecallCard) -> Bool {
            random = random &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Double(random >> 33) / Double(1 << 31) < (struggles.contains(broad[card.topicID]!) ? 0.6 : right)
        }
        var practice = BankSnapshot()
        for topic in struggles.sorted() {
            let at = Self.noon(-1), questions = (1...5).map { sum("\(topic).\($0)", topic: topic) }
            practice.questions += questions
            practice.sessions.append(PracticeSession(id: topic, topicID: topic, length: .freestyle, started: at, ended: at))
            practice.uses += questions.map { QuestionUse(sessionID: topic, questionID: $0.id, optionID: "b", used: at) }
        }
        let bank = QuestionBank(practice)
        var schedule = CardSchedule(cards: cards)
        for day in 0..<Self.days {
            var (time, count) = (0, 0)
            let morning = schedule
            let weak = !putsWeakTopicsFirst ? [] : TopicStrengths(
                syllabus: cards.library!.syllabus, curriculum: Curriculum(), history: StudyHistory([]), bank: bank, cards: morning,
                mistakes: MistakeLog(), before: Self.noon(day)).needingCards
            let order = CardOrder(cards.all, library: cards.library, watched: watched, weak: weak, weakEvery: weakEvery)
            // On a day off she only opens the app.
            if notes.contains(day) {
                outcome.forecasts[day] = morning.forecast(at: Self.noon(day), mcat: Self.mcat, practiceExams: Self.exams, order: order)
            }
            // One card at a time, chosen again after every answer, as the review does.
            while !missed.contains(day), time < limit {
                count += 1
                guard count <= 1_000 else { Issue.record("day \(day) never ends"); break }
                let now = Self.noon(day, time)
                let offer = schedule.offer(at: now, mcat: Self.mcat, practiceExams: Self.exams, order: order)
                if time == 0 { outcome.mostDue = max(outcome.mostDue, offer.due.count) }
                // With nothing else left, she retries the misses that were waiting for other cards.
                guard let card = schedule.next(in: offer, at: now) ?? schedule.waitingForRetry(at: now).first(where: { offer.due.contains($0.id) }) else { break }
                let right = isRight(card)
                schedule.append(FactReview(
                    id: "\(schedule.answers.count)", cardID: card.id, response: card.isTyped ? .typed("", isRight: right) : .rated(right ? .matched : .missed), moment: now))
                let isNew = seen.insert(card.id).inserted
                if isNew { outcome.order.append(card.id) }
                time += CardSchedule.seconds(card, isNew: isNew)
            }
            outcome.minutes.append(Double(time) / 60)
        }
        outcome.met = seen.count
        return outcome
    }
}

@Suite struct FactLoadTests {
    struct Case: CustomTestStringConvertible, Sendable {
        let testDescription: String
        var missed: Set<Int> = []
        var limit = Int.max
        /// The least share of the core cards she should meet.
        let share: Double
    }

    static let cases = [
        Case(testDescription: "every day", share: 0.47),
        Case(testDescription: "7 days missed", missed: Set(30..<37), share: 0.44),
        Case(testDescription: "days missed before exams", missed: [11, 12, 13, 25, 26, 27, 39, 40, 41], share: 0.44),
        Case(testDescription: "stops at 30 min", limit: 1_800, share: 0.47),
        Case(testDescription: "stops at 15 min", limit: 900, share: 0.25),
    ]

    /// Shares, not counts, because the cards still change. The numbers are printed for docs/learning.md.
    @Test(arguments: cases) func aDayStaysShortAndTheForecastHolds(_ test: Case) throws {
        let cards = try loadCards(), core = cards.all.filter(\.isCore)
        let outcome = Student(cards: cards, missed: test.missed, limit: test.limit).play()
        let studied = outcome.minutes.filter { $0 > 0 }, average = studied.reduce(0, +) / Double(studied.count), most = studied.max() ?? 0
        let share = Double(outcome.met) / Double(core.count)
        print("\(test.testDescription): met \(outcome.met) of \(core.count), \(Set(outcome.order).intersection(core.filter(\.isStructure).map(\.id)).count) of \(core.count(where: \.isStructure)) structures, average \(average.rounded()) min, most \(most.rounded()), most due at once \(outcome.mostDue)")
        // Only same-day retries go past 30 minutes.
        #expect(average <= 30 && most <= 36 && outcome.mostDue <= 90)
        #expect(share >= test.share)

        for (day, forecast) in outcome.forecasts {
            #expect(!forecast.meetsAll, "day \(day)")
            // Someone who keeps the same pace gets what the app said. A break changes the pace.
            if test.missed.isEmpty { #expect(abs(forecast.met - outcome.met) * 100 <= outcome.met * 12, "day \(day): \(forecast.met)") }
        }
        // Whenever she stops, each exam section is about equally far along.
        let section = Dictionary(uniqueKeysWithValues: cards.library!.syllabus.categories.map { ($0.id, $0.section) }), met = Set(outcome.order)
        let facts = core.compactMap(\.fact), factShare = Double(facts.count { met.contains($0.id) }) / Double(facts.count)
        let sections = Dictionary(grouping: facts) { section[$0.categoryID]! }
        #expect(sections.count == 3)
        for (name, cards) in sections { #expect(abs(Double(cards.count { met.contains($0.id) }) / Double(cards.count) - factShare) < 0.05, "\(name)") }
    }
}

/// A student who struggles with every broad topic of a few categories. The numbers are printed for docs/learning.md.
@Suite struct WeakTopicLoadTests {
    @Test(arguments: [["1D"], ["1A", "5D", "7C", "9A"]]) func weakTopicsComeSoonerAndBlockNothing(_ categories: [String]) throws {
        let cards = try loadCards(), syllabus = cards.library!.syllabus
        let struggles = Set(syllabus.topics.filter { $0.parentID == nil && categories.contains($0.categoryID) }.map(\.id))
        let facts = cards.all.filter(\.isCore).compactMap(\.fact), hard = facts.filter { categories.contains($0.categoryID) }
        let hardIDs = Set(hard.map(\.id)), section = Dictionary(uniqueKeysWithValues: syllabus.categories.map { ($0.id, $0.section) })
        func play(_ isFirst: Bool) -> Student.Outcome { Student(cards: cards, struggles: struggles, putsWeakTopicsFirst: isFirst).play() }
        let (plain, weak) = (play(false), play(true))
        func met(_ outcome: Student.Outcome) -> Int { outcome.order.count(where: hardIDs.contains) }
        /// How many cards she meets before half of the hard facts are behind her.
        func half(_ outcome: Student.Outcome) -> String {
            let places = outcome.order.indices.filter { hardIDs.contains(outcome.order[$0]) }
            return places.count * 2 < hard.count ? "never" : "\(places[(hard.count + 1) / 2 - 1] + 1)"
        }
        func average(_ outcome: Student.Outcome) -> Double { (outcome.minutes.reduce(0, +) / Double(outcome.minutes.count)).rounded() }
        func shares(_ outcome: Student.Outcome) -> [String: Double] {
            let met = Set(outcome.order)
            return Dictionary(grouping: facts.filter { !hardIDs.contains($0.id) }) { section[$0.categoryID]! }
                .mapValues { Double($0.count { met.contains($0.id) }) / Double($0.count) }
        }
        print("weak in \(categories.joined(separator: " ")): \(met(plain)) then \(met(weak)) of \(hard.count) weak facts, half after \(half(plain)) then \(half(weak)) cards, met \(plain.met) then \(weak.met), average \(average(plain)) then \(average(weak)) min, most \(weak.minutes.max()!.rounded()), most due \(weak.mostDue), other facts \(shares(plain).sorted { $0.key < $1.key }.map { "\($0.key) \(Int($0.value * 100))%" }) then \(shares(weak).sorted { $0.key < $1.key }.map { "\($0.key) \(Int($0.value * 100))%" }), forecasts \(weak.forecasts.sorted { $0.key < $1.key }.map(\.value.met))")
        #expect(met(weak) * 10 >= met(plain) * 16)
        #expect(average(weak) <= 32 && weak.minutes.max()! <= 40 && weak.mostDue <= 90)
        // The other topics lose about a third at most, and every exam section gets its share.
        let (others, before) = (shares(weak), shares(plain)), mean = others.values.reduce(0, +) / Double(others.count)
        for (name, share) in others { #expect(share >= before[name]! * 0.58 && abs(share - mean) < 0.05, "\(name)") }
        // The forecast can be too low while she works on what is hard for her, but it doesn't promise too much.
        for (day, forecast) in weak.forecasts where day >= 7 { #expect(forecast.met * 100 >= weak.met * 62 && forecast.met * 100 <= weak.met * 120, "day \(day): \(forecast.met)") }
    }
}

/// The forecast against what she actually meets. The numbers are printed for docs/learning.md.
@Suite struct ForecastTests {
    struct Habit: CustomTestStringConvertible, Sendable {
        let testDescription: String
        let studies: @Sendable (Int) -> Bool
    }
    static let habits = [
        Habit(testDescription: "weekdays") { $0 % 7 < 5 }, Habit(testDescription: "weekends") { $0 % 7 < 2 },
        Habit(testDescription: "every other day") { $0 % 2 == 0 }, Habit(testDescription: "every fifth day") { $0 % 5 == 0 },
    ]

    /// Gaps that keep coming back are how she studies, not breaks.
    @Test(arguments: habits) func aHabitCountsInFull(_ habit: Habit) throws {
        let days = [28, 35, 42, 49, 62], missed = Set((0..<Student.days).filter { !habit.studies($0) })
        let outcome = Student(cards: try loadCards(), missed: missed, notes: Set(days)).play()
        print("\(habit.testDescription): \(days.map { outcome.forecasts[$0]!.met }), met \(outcome.met)")
        for day in days {
            let forecast = outcome.forecasts[day]!
            #expect(abs(forecast.met - outcome.met) * 100 <= outcome.met * 25 && forecast.basis == .recent, "day \(day): \(forecast.met)")
        }
    }

    /// One break says nothing about the days after it, and the number moves gently while she is away.
    @Test(arguments: [(3, 5), (20, 3), (20, 7), (20, 14), (45, 7)]) func aBreakDoesNotDecideTheForecast(_ start: Int, _ length: Int) throws {
        let back = start + length, days = Array(start...(back + 4))
        let outcome = Student(cards: try loadCards(), missed: Set(start..<back), notes: Set(days)).play()
        let forecasts = days.map { outcome.forecasts[$0]! }
        print("\(length) days off from day \(start): \(forecasts.map(\.met)), met \(outcome.met)")
        for (one, next) in zip(forecasts, forecasts.dropFirst()) where start > 7 { #expect(abs(next.met - one.met) * 100 <= one.met * 10, "\(one.met) then \(next.met)") }
        for forecast in forecasts.dropFirst(length) {
            #expect(abs(forecast.met - outcome.met) * 100 <= outcome.met * 20 && forecast.minutesPerDay >= 29, "\(forecast.met)")
        }
        #expect((forecasts[length].basis == .restarting) == (length >= 4) && forecasts.last?.basis == .recent)
    }

    @Test(arguments: [0.7, 0.95]) func theForecastLearnsHowOftenSheIsRight(_ right: Double) throws {
        let days = [0, 1, 2, 3, 7, 14, 28], outcome = Student(cards: try loadCards(), right: right, notes: Set(days)).play()
        print("\(right) right: \(days.map { outcome.forecasts[$0]!.met }), met \(outcome.met)")
        for day in days.dropFirst(3) { #expect(abs(outcome.forecasts[day]!.met - outcome.met) * 100 <= outcome.met * 20, "day \(day)") }
        #expect(outcome.forecasts[0]?.basis == .assumed && outcome.forecasts[2]?.basis == .assumed && outcome.forecasts[3]?.basis == .recent)
    }
}
