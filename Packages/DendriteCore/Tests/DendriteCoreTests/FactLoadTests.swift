import Foundation
import Testing
@testable import DendriteCore

/// Plays a made-up student through 77 days with the shipped cards. She is right 85% of the time, from a fixed seed.
/// The exam dates are made up. Times are the same estimates the schedule uses.
struct Student {
    struct Outcome { var met = 0, minutes: [Double] = [], mostDue = 0, order: [String] = [], forecasts: [Int: FactForecast] = [:] }

    static let start = LocalDay("2030-04-10")!, days = 77, exams = [14, 28, 42, 49, 56, 63, 70].map { start.adding(days: $0) }
    static var mcat: LocalDay { start.adding(days: days) }

    let library: CardLibrary
    var missed: Set<Int> = []
    /// She stops once this much time has passed.
    var limit = Int.max
    var seed: UInt64 = 1

    static func noon(_ day: Int, _ second: Int = 0) -> StudyMoment {
        let morning = start.adding(days: day)
        let at = moment("\(morning)T14:00:00Z")
        return StudyMoment(at.instant.addingTimeInterval(Double(second)), in: .gmt)
    }

    func play() -> Outcome {
        var (record, outcome, random, seen) = (FactRecord(), Outcome(), seed, Set<String>())
        func isRight() -> Bool {
            random = random &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Double(random >> 33) / Double(1 << 31) < 0.85
        }
        for day in 0..<Self.days {
            var time = 0
            studying: while !missed.contains(day) {
                let now = Self.noon(day, time), schedule = FactSchedule(library: library, record: record)
                let offer = schedule.offer(at: now, mcat: Self.mcat, practiceExams: Self.exams)
                if time == 0 {
                    outcome.mostDue = max(outcome.mostDue, offer.due.count)
                    if day % 7 == 3 { outcome.forecasts[day] = schedule.forecast(at: now, mcat: Self.mcat, practiceExams: Self.exams) }
                }
                let batch = (offer.due + offer.new).prefix(15)
                if batch.isEmpty { break }
                for id in batch {
                    if time >= limit { break studying }
                    let card = schedule.card(id)!, right = isRight(), isTyped = card.typedItem != nil
                    record.reviews.append(FactReview(
                        id: "\(record.reviews.count)", cardID: id, response: isTyped ? .typed("", isRight: right) : .rated(right ? .matched : .missed),
                        moment: Self.noon(day, time)))
                    let isNew = seen.insert(id).inserted
                    if isNew { outcome.order.append(id) }
                    time += isNew ? (isTyped ? 40 : 60) : (isTyped ? 20 : 40)
                }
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
        Case(testDescription: "every day", share: 0.55),
        Case(testDescription: "7 days missed", missed: Set(30..<37), share: 0.5),
        Case(testDescription: "days missed before exams", missed: [11, 12, 13, 25, 26, 27, 39, 40, 41], share: 0.48),
        Case(testDescription: "stops at 30 min", limit: 1_800, share: 0.55),
        Case(testDescription: "stops at 15 min", limit: 900, share: 0.28),
    ]

    /// Shares, not counts, because the cards still change. The numbers are printed for docs/learning.md.
    @Test(arguments: cases) func aDayStaysShortAndTheForecastHolds(_ test: Case) throws {
        let library = try loadLibrary(), core = library.cards.filter(\.isCore)
        let outcome = Student(library: library, missed: test.missed, limit: test.limit).play()
        let studied = outcome.minutes.filter { $0 > 0 }, average = studied.reduce(0, +) / Double(studied.count), most = studied.max() ?? 0
        let share = Double(outcome.met) / Double(core.count)
        print("\(test.testDescription): met \(outcome.met) of \(core.count), average \(average.rounded()) min, most \(most.rounded()), most due at once \(outcome.mostDue)")
        // Only same-day retries go past 30 minutes.
        #expect(average <= 30 && most <= 36 && outcome.mostDue <= 90)
        #expect(share >= test.share)

        for (day, forecast) in outcome.forecasts {
            #expect(!forecast.meetsAll, "day \(day)")
            // Someone who keeps the same pace gets what the app said. A break changes the pace.
            if test.missed.isEmpty { #expect(abs(forecast.met - outcome.met) * 100 <= outcome.met * 12, "day \(day): \(forecast.met)") }
        }
        // Whenever she stops, each exam section is about equally far along.
        let section = Dictionary(uniqueKeysWithValues: library.syllabus.categories.map { ($0.id, $0.section) }), met = Set(outcome.order)
        let sections = Dictionary(grouping: core) { section[$0.categoryID]! }
        #expect(sections.count == 3)
        for (name, cards) in sections { #expect(abs(Double(cards.count { met.contains($0.id) }) / Double(cards.count) - share) < 0.05, "\(name)") }
    }
}
