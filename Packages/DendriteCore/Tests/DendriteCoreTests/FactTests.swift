@testable import DendriteCore
import Foundation
import GRDB
import Testing
@testable import DendriteStoreSQLite

private func review(_ card: String, _ response: FactReview.Response, _ at: StudyMoment, id: String? = nil) -> FactReview {
    FactReview(id: id ?? "\(card) \(at.millisecondsSince1970)", cardID: card, response: response, moment: at)
}
private let known = FactReview.Response.typed("yes", isRight: true), missed = FactReview.Response.typed("no", isRight: false)

func fillFacts(_ store: some StudyStore) throws {
    try store.append(review("c1", .typed("Glycogen ", isRight: true), noon(7), id: "f1"))
    try store.append(review("c2", .rated(.partial), noon(7, 1), id: "f2"))
    try store.append(review("c3", .shown, noon(7, 2), id: "f3"))
    try store.setMark(.known, "c1", noon(7, 3))
    try store.setMark(.flagged, "c1", noon(7, 4))
    try store.setMark(.added, "c2", noon(7, 5))
}

private func makeLibrary() throws -> CardLibrary { try library(typed: 1) }

/// `typed` and `rated` core cards named t1, r1 and so on, then `extra` typed cards outside the core named x1 and on.
private func library(typed: Int = 0, rated: Int = 0, extra: Int = 0, demoted: Set<String> = []) throws -> CardLibrary {
    func card(_ id: String, isTyped: Bool, isCore: Bool) -> [String: Any] {
        var card: [String: Any] = [
            "id": id, "topic": "enzymes", "kind": isTyped ? "typed" : "reveal", "prompt": "Prompt \(id)?", "answer": "yes",
            "explanation": "E", "sources": ["s"], "core": isCore && !demoted.contains(id), "was_core": demoted.contains(id),
        ]
        if isTyped { card["accepted_answers"] = ["yes"] }
        return card
    }
    func ids(_ prefix: String, _ count: Int) -> [String] { count == 0 ? [] : (1...count).map { "\(prefix)\($0)" } }
    let cards = ids("t", typed).map { card($0, isTyped: true, isCore: true) } + ids("r", rated).map { card($0, isTyped: false, isCore: true) }
        + ids("x", extra).map { card($0, isTyped: true, isCore: false) }
    let file = try JSONSerialization.data(withJSONObject: [
        "schema_version": 1, "category": "1A", "sources": [["id": "s", "title": "T", "url": "https://example.org/a"]], "cards": cards,
        "drawings_needed": [],
    ] as [String: Any])
    return try CardLibrary(syllabus: syllabusJSON(), cardFiles: [file])
}

@Suite struct FactStoreTests {
    @Test(arguments: StoreContractTests.Kind.allCases) func everythingRoundTrips(_ kind: StoreContractTests.Kind) throws {
        try StoreContractTests().withStore(kind) { store in
            let (before, bank) = (try store.snapshot(), try store.bank())
            try fillFacts(store)
            var record = try store.facts()
            #expect(record.reviews.map(\.response) == [.typed("Glycogen ", isRight: true), .rated(.partial), .shown])
            #expect(record.reviews.map(\.moment) == [noon(7), noon(7, 1), noon(7, 2)] && record.unreadable == 0)
            #expect(record.marks == [.known: ["c1": noon(7, 3)], .flagged: ["c1": noon(7, 4)], .added: ["c2": noon(7, 5)]])
            #expect(throws: StudyStoreError.duplicateID("f1")) { try store.append(review("c9", .shown, noon(8), id: "f1")) }
            try store.setMark(.known, "c1", nil)
            try store.setMark(.flagged, "c1", noon(8))
            record = try store.facts()
            #expect(record.reviews.count == 3 && record.marks == [.flagged: ["c1": noon(8)], .added: ["c2": noon(7, 5)]])
            try store.append(review("c4", missed, noon(9), id: "f4"))
            try store.append(review("c5", .claimed("mine"), noon(9, 1), id: "f5"))
            try store.setClaimed(true, "f4")
            #expect(try store.facts().reviews.suffix(2).map(\.response) == [.claimed("no"), .claimed("mine")])
            try store.setClaimed(false, "f4")
            #expect(try store.facts().reviews.map(\.response) == record.reviews.map(\.response) + [missed, .claimed("mine")])
            for id in ["f1", "f2", "f3", "none"] {
                #expect(throws: StudyStoreError.unknownReview(id), "only a typed miss") { try store.setClaimed(true, id) }
            }
            #expect(try store.snapshot() == before && store.bank() == bank, "the study history and the bank are separate")
            try store.deleteAll()
            #expect(try store.facts() == FactRecord())
        }
    }

    /// Otherwise trying again would save the answer twice.
    @Test func anAnswerAndItsMarkAreSavedTogetherOrNotAtAll() throws {
        let file = try TemporaryDatabase(), store = try SQLiteStudyStore(path: file.path)
        try store.append(review("c1", missed, noon(7), id: "f1"), with: (.added, "c1", noon(7)))
        try store.setClaimed(true, "f1", with: (.added, "c1", nil))
        #expect(try store.facts().marks.isEmpty && store.facts().reviews.map(\.response) == [.claimed("no")])
        let before = try store.facts()
        try store.database.write { try $0.execute(sql: "CREATE TRIGGER full BEFORE INSERT ON fact_marks BEGIN SELECT RAISE(ABORT, 'full'); END") }
        #expect(throws: (any Error).self) { try store.append(review("c2", missed, noon(8), id: "f2"), with: (.added, "c2", noon(8))) }
        #expect(throws: (any Error).self) { try store.setClaimed(false, "f1", with: (.added, "c1", noon(8))) }
        #expect(try store.facts() == before)
    }

    /// The update from the version with the question bank only adds tables.
    @Test func theMigrationKeepsVersion4() throws {
        let file = try TemporaryDatabase()
        let old = try DatabaseQueue(path: file.path)
        try Schema.migrator.migrate(old, upTo: Schema.v4)
        try old.write { db in
            try db.execute(sql: "INSERT INTO settings VALUES ('draft', x'01'); INSERT INTO topics VALUES ('a', 0, '[]', '[]')")
        }
        let shape = "SELECT name, sql FROM sqlite_master WHERE name NOT LIKE '%fact_%' AND name NOT LIKE '%mistake_%' AND name NOT LIKE '%passage_%'"
        let before = try old.read { try Row.fetchSet($0, sql: shape) }
        try old.close()
        let store = try SQLiteStudyStore(path: file.path)
        #expect(try store.database.read { try Row.fetchSet($0, sql: shape) } == before)
        #expect(try store.setting("draft") == Data([1]) && store.snapshot().curriculum.topics.count == 1 && store.facts() == FactRecord())
    }

    @Test func unreadableRowsAreCountedAndKeptInABackup() throws {
        let file = try TemporaryDatabase(), store = try SQLiteStudyStore(path: file.path)
        try fillFacts(store)
        try store.database.write { db in
            try db.execute(sql: """
                UPDATE fact_reviews SET kind = 'sung' WHERE id = 'f2';
                UPDATE fact_reviews SET reviewed_ms = 'soon' WHERE id = 'f3';
                UPDATE fact_marks SET mark = 'loved' WHERE card_id = 'c2';
                """)
        }
        let record = try store.facts()
        #expect(record.unreadable == 3 && record.reviews.map(\.id) == ["f1"] && record.marks.count == 2)
        // A card stays hidden when only the time is lost, and comes back when she says so.
        try store.database.write { try $0.execute(sql: "INSERT INTO fact_marks VALUES ('c7', 'flagged', 'soon', 'GMT', 'never')") }
        #expect(try store.facts().marks[.flagged]?["c7"] == BankSnapshot.unknownTime && store.facts().unreadable == 3)
        try store.setMark(.flagged, "c7", nil)
        #expect(try store.facts() == record)
        let saved = file.directory.appending(path: "saved")
        try store.writeBackup(to: saved)
        let backup = try StudyBackup(reading: saved, in: file.directory.appending(path: "work"))
        #expect(backup.summary.unreadable == 3 && backup.summary.answers == 1 && backup.summary.latestActivity == noon(7, 4))
        try store.deleteAll()
        try store.replaceEverything(with: backup)
        #expect(try store.facts() == record)
        #expect(try store.database.read { try Int.fetchOne($0, sql: "SELECT count(*) FROM fact_reviews") } == 3)
    }
}

@Suite struct NewCardPlanTests {
    private func day(_ text: String) -> LocalDay { LocalDay(text)! }
    private func plan(_ unseen: Int, _ today: String, mcat: String? = "2030-06-30", exams: [String] = []) -> NewCardPlan {
        NewCardPlan(unseen: unseen, today: day(today), mcat: mcat.map(day), practiceExams: exams.map(day))
    }

    @Test func examDaysAndTheDayAfterHaveNone() {
        let exams = ["2030-05-04", "2030-05-11"]
        #expect(plan(100, "2030-05-03", exams: exams).limit > 0)
        #expect(plan(100, "2030-05-11", exams: exams).pause == .practiceExam && plan(100, "2030-05-11", exams: exams).limit == 0)
        #expect(plan(100, "2030-05-04", exams: exams).pause == .practiceExam && plan(100, "2030-05-04", exams: exams).limit == 0)
        #expect(plan(100, "2030-05-05", exams: exams).pause == .dayAfterPracticeExam && plan(100, "2030-05-05", exams: exams).limit == 0)
        #expect(plan(100, "2030-05-06", exams: exams).pause == nil)
        #expect(plan(100, "2030-05-05", exams: ["2030-05-04", "2030-05-05"]).pause == .practiceExam)
    }

    @Test func theLastTwoWeeksHaveNone() {
        #expect(plan(100, "2030-06-15").limit > 0)
        for today in ["2030-06-16", "2030-06-29", "2030-06-30"] { #expect(plan(100, today).limit == 0 && plan(100, today).pause == .finalWeeks) }
        // The date has passed, or was never set.
        #expect(plan(100, "2030-07-01").limit == NewCardPlan.minimum && plan(100, "2030-06-20", mcat: nil).limit == NewCardPlan.minimum)
    }

    @Test func theLimitStaysInItsRange() {
        #expect(plan(4, "2030-04-01").limit == 4 && plan(0, "2030-04-01").limit == 0)
        #expect(plan(30, "2030-04-01").limit == NewCardPlan.minimum && plan(5000, "2030-04-01").limit == NewCardPlan.maximum)
    }

    /// Plays every day until the MCAT, with an exam each second week, and some days missed.
    @Test(arguments: [(102, []), (800, []), (800, Array(20..<27))]) func everyCardIsIntroducedWithTimeToSpare(_ deck: Int, _ missedDays: [Int]) {
        let start = day("2030-04-10"), mcat = day("2030-06-30"), exams = [12, 26, 40, 54, 61].map { start.adding(days: $0) }
        var (left, last, most) = (deck, start, 0)
        for offset in 0..<mcat.days(since: start) where left > 0 && !missedDays.contains(offset) {
            let today = start.adding(days: offset)
            let limit = NewCardPlan(unseen: left, today: today, mcat: mcat, practiceExams: exams).limit
            if limit > 0 { last = today }
            (left, most) = (left - limit, max(most, limit))
        }
        #expect(left == 0 && most <= 25)
        #expect(mcat.days(since: last) >= NewCardPlan.finalDays + (missedDays.isEmpty ? 7 : 3), "\(last)")
    }
}

@Suite struct CardScheduleTests {
    private var record = FactRecord()
    private let exams: [LocalDay] = []

    private func schedule(_ library: CardLibrary) -> CardSchedule { CardSchedule(cards: RecallCards(library: library), record: record) }
    private func offer(_ schedule: CardSchedule, _ at: StudyMoment, exams: [LocalDay] = [], extra: ExtraCards? = nil) -> CardSchedule.Offer {
        schedule.offer(at: at, mcat: nil, practiceExams: exams, extra: extra)
    }
    private mutating func answer(_ id: String, _ response: FactReview.Response, _ at: StudyMoment) { record.reviews.append(review(id, response, at)) }

    @Test mutating func typedAndRatedCardsFollowTheSameIntervals() throws {
        let library = try library(typed: 1, rated: 1)
        for (id, response) in [("t1", known), ("r1", .rated(.matched))] {
            for day in [1, 2, 5, 12, 26] {
                #expect(offer(schedule(library), noon(day)).due.contains(id) == (day > 1))
                answer(id, response, noon(day))
                #expect(!offer(schedule(library), noon(day, 1)).due.contains(id))
            }
        }
        #expect(schedule(library).pending.map(\.intervalDays) == [30, 30])
        // An early success moves nothing.
        answer("r1", .rated(.matched), noon(27))
        #expect(schedule(library).pending.map(\.dueDay) == [noon(26).localDay.adding(days: 30), noon(26).localDay.adding(days: 30)])
    }

    @Test mutating func aMissReturnsAfterThreeOthersAndPartlyTheNextDay() throws {
        let library = try library(typed: 2, rated: 6)
        answer("r1", .rated(.missed), noon(1))
        answer("t1", .shown, noon(1, 1))
        answer("r2", .rated(.partial), noon(1, 2))
        #expect(schedule(library).next(in: offer(schedule(library), noon(1, 3)), at: noon(1, 3))?.id == "t2", "one more card first")
        answer("t2", known, noon(1, 3))
        #expect(schedule(library).next(in: offer(schedule(library), noon(1, 4)), at: noon(1, 4))?.id == "r1", "ahead of new cards")
        #expect(Set(offer(schedule(library), noon(1, 4)).due) == ["r1", "t1"] && schedule(library).waitingForRetry(at: noon(1, 4)).map(\.id) == ["r1", "t1"])
        #expect(Set(offer(schedule(library), noon(2)).due) == ["r1", "t1", "r2", "t2"])
    }

    /// Four cards missed every time keep each other waiting for three others, so no new one comes until she gets one of them.
    @Test mutating func cardsMissedEveryTimeHoldUpNewOnesOnlyUntilSheGetsOne() throws {
        let library = try library(typed: 40)
        var (shown, minute): ([String], Int) = ([], 0)
        func next(_ self: Self) -> String? { self.schedule(library).next(in: self.offer(self.schedule(library), noon(1, minute)), at: noon(1, minute))?.id }
        for _ in 0..<20 {
            let id = try #require(next(self))
            shown.append(id)
            answer(id, missed, noon(1, minute))
            minute += 1
        }
        #expect(shown == (0..<20).map { "t\($0 % 4 + 1)" })
        #expect(offer(schedule(library), noon(1, minute)).new.count == 6, "the day still has new cards")
        for id in ["t1", "t2", "t3", "t4", "t5"] {
            #expect(next(self) == id)
            answer(id, known, noon(1, minute))
            minute += 1
        }
    }

    @Test mutating func dueCardsComeFirstAndDoNotUseTheLimit() throws {
        let library = try library(typed: 40)
        for n in 1...12 { answer("t\(n)", known, noon(1, n)) }
        let schedule = schedule(library), offer = offer(schedule, noon(2))
        #expect(offer.due.count == 12 && offer.new == (13...22).map { "t\($0)" } && offer.later == 18 && offer.count == 22)
        #expect(schedule.next(in: offer, at: noon(2))?.id == "t1")
    }

    @Test mutating func theLimitCountsTodayOnlyAndStartsAgainAtMidnight() throws {
        let library = try library(typed: 40)
        for n in 1...4 { answer("t\(n)", n == 2 ? missed : known, moment("2026-12-02T04:5\(n):00Z")) }
        // 11:58 pm in New York, then a minute past midnight.
        #expect(offer(schedule(library), moment("2026-12-02T04:58:00Z")).new.count == 6)
        #expect(offer(schedule(library), moment("2026-12-02T05:01:00Z")).new.count == 10)
        // Practicing one of them again introduces nothing.
        answer("t1", known, moment("2026-12-02T04:58:00Z"))
        #expect(offer(schedule(library), moment("2026-12-02T04:59:00Z")).introduced == 4)
    }

    /// The day's number is set by what was left in the morning, so it does not shrink as cards are learned.
    @Test mutating func learningTodaysCardsDoesNotChangeTodaysLimit() throws {
        let library = try library(typed: 40), mcat = noon(1).localDay.adding(days: 17)
        #expect(schedule(library).offer(at: noon(1), mcat: mcat, practiceExams: []).new.count == 20)
        for n in 1...10 { answer("t\(n)", known, noon(1, n)) }
        let offer = schedule(library).offer(at: noon(1, 11), mcat: mcat, practiceExams: [])
        #expect(offer.introduced == 10 && offer.new.count == 10 && offer.plan.limit == 20)
    }

    @Test mutating func aClaimedAnswerIsARatingAndCanBeTakenBack() throws {
        let library = try library(typed: 2)
        answer("t1", missed, noon(1))
        let before = record, missedPending = schedule(library).pending
        #expect(schedule(library).claim(on: "t1") == nil && schedule(library).waitingForRetry(at: noon(1, 4)).count == 1)
        let id = "t1 \(noon(1).millisecondsSince1970)"
        var isDone = record.setClaimed(true, id)
        #expect(isDone)
        let claimed = schedule(library)
        #expect(claimed.waitingForRetry(at: noon(1, 4)).isEmpty && claimed.claim(on: "t1") != nil && !claimed.pending[0].followsMiss)
        #expect(claimed.results.typed == Tally() && claimed.results.rated == [.matched: 1] && claimed.results.core.correct == 1)
        #expect(offer(claimed, noon(1, 1)).due.isEmpty && offer(claimed, noon(2)).due == ["t1"])
        isDone = record.setClaimed(false, id)
        #expect(isDone && record == before && schedule(library).pending == missedPending)
        answer("t2", known, noon(1, 2))
        isDone = record.setClaimed(true, "t2 \(noon(1, 2).millisecondsSince1970)") || record.setClaimed(true, "none")
        #expect(!isDone)
    }

    @Test mutating func anExamPausesNewCardsButNotDueOnes() throws {
        let library = try library(typed: 40)
        answer("t1", known, noon(1))
        let exams = [noon(2).localDay]
        for (now, pause) in [(moment("2026-12-02T05:01:00Z"), NewCardPlan.Pause.practiceExam), (moment("2026-12-04T04:59:00Z"), .dayAfterPracticeExam)] {
            let offer = offer(schedule(library), now, exams: exams)
            #expect(offer.new.isEmpty && offer.due == ["t1"] && offer.plan.pause == pause)
        }
        #expect(offer(schedule(library), moment("2026-12-02T04:59:00Z"), exams: exams).new.count == 9)
        #expect(offer(schedule(library), moment("2026-12-04T05:01:00Z"), exams: exams).new.count == 10)
    }

    @Test mutating func askingForMoreWorksOnAnyDayUntilMidnight() throws {
        let library = try library(typed: 25)
        for n in 1...10 { answer("t\(n)", known, noon(1, n)) }
        var schedule = schedule(library), now = noon(1, 20)
        #expect(offer(schedule, now).new.isEmpty)
        var extra = schedule.more(than: offer(schedule, now), at: now)
        #expect(offer(schedule, now, extra: extra).new.count == 10)
        answer("t11", known, noon(1, 21))
        schedule = self.schedule(library)
        now = noon(1, 22)
        #expect(offer(schedule, now, extra: extra).new.count == 9)
        extra = schedule.more(than: offer(schedule, now, extra: extra), at: now)
        #expect(offer(schedule, now, extra: extra).new.count == 14 && offer(schedule, now, extra: extra).later == 0)
        #expect(offer(schedule, noon(2), extra: extra).new.count == 10, "back to the plan the next day")
        let exam = offer(schedule, noon(3), exams: [noon(3).localDay])
        #expect(offer(schedule, noon(3), exams: [noon(3).localDay], extra: schedule.more(than: exam, at: noon(3))).new.count == 10)
    }

    @Test mutating func onlyCoreAndAddedCardsAreScheduled() throws {
        let library = try library(typed: 1, extra: 3)
        #expect(offer(schedule(library), noon(1)).new == ["t1"])
        record.set(.added, "x2", noon(1))
        #expect(offer(schedule(library), noon(1)).new == ["x2", "t1"])
        #expect(offer(schedule(library), noon(1), exams: [noon(1).localDay]).new == ["x2"], "she asked for that one")
        answer("x2", known, noon(1))
        #expect(offer(schedule(library), noon(1, 1)).introduced == 0 && offer(schedule(library), noon(2)).due == ["x2"])
        record.set(.added, "x2", nil)
        #expect(offer(schedule(library), noon(2)).due.isEmpty && schedule(library).pending.isEmpty)
    }

    /// The same cards in a later version, where t1 to t3 have left the core.
    @Test mutating func aStartedCardThatLeavesTheCoreKeepsComingUp() throws {
        let before = try library(typed: 8), after = try library(typed: 8, demoted: ["t1", "t2", "t3"])
        for id in ["t1", "t2", "t4"] { answer(id, known, noon(1)) }
        record.set(.known, "t2", noon(1, 1))
        #expect(offer(schedule(before), noon(2)).due == ["t1", "t4"])

        var now = schedule(after)
        #expect(Set(offer(now, noon(2)).due) == ["t1", "t4"] && now.pending == schedule(before).pending, "on the same day as before")
        #expect(!offer(now, noon(2)).new.contains("t3"), "never started, so it is like any other card outside the core")
        #expect(now.results.typed == schedule(before).results.typed)

        // It takes time, but the core counts leave it out everywhere.
        let forecast = try #require(now.forecast(at: noon(2), mcat: LocalDay("2030-06-30"), practiceExams: []))
        #expect(now.results.core == Tally(correct: 1, total: 5) && forecast.total == 5 && forecast.met == 5)
        #expect(offer(now, noon(2)).new.count + offer(now, noon(2)).later == 4 && offer(now, noon(1, 2)).introduced == 1)

        // Skipping and bringing back work as for a core card.
        record.set(.known, "t2", nil)
        record.set(.known, "t1", noon(2))
        now = schedule(after)
        #expect(Set(offer(now, noon(2)).due) == ["t2", "t4"] && now.cards(marked: .known).map(\.id) == ["t1"])
    }

    // MARK: The day's time

    /// 264 due at once after a break, as a week away can cause.
    @Test mutating func aBacklogIsSpreadAndNothingIsLost() throws {
        let library = try library(typed: 164, rated: 140)
        for n in 1...164 { answer("t\(n)", known, noon(1)) }
        for n in 1...100 { answer("r\(n)", .rated(.matched), noon(1)) }
        var schedule = schedule(library), offer = offer(schedule, noon(9))
        let before = schedule.pending
        #expect(offer.seconds <= 1_800 && offer.seconds > 1_740 && offer.new.isEmpty && offer.later == 40)
        #expect(Set(offer.due + offer.waiting).count == 264 && offer.due.count + offer.waiting.count == 264)
        let days = schedule.reviewDays(offer, at: noon(9))
        #expect(days.count == 264 && offer.due.allSatisfy { days[$0] == 0 } && offer.waiting.allSatisfy { days[$0]! > 0 })
        for (day, ids) in Dictionary(grouping: days.keys, by: { days[$0]! }) {
            #expect(ids.reduce(0) { $0 + CardSchedule.seconds(schedule.card($1), isNew: false) } <= 1_800, "day \(day)")
        }
        #expect(schedule.pending == before, "due dates stay")

        // Doing the day's cards leaves none, until she asks.
        let first = offer.due
        while let next = schedule.next(in: offer, at: noon(9)), record.reviews.count < 1_000 {
            answer(next.id, next.isTyped == false ? .rated(.matched) : known, noon(9))
            schedule = self.schedule(library)
            offer = self.offer(schedule, noon(9))
        }
        #expect(record.reviews.dropFirst(264).map(\.cardID) == first && offer.count == 0 && offer.waiting.count == 264 - first.count)
        let extra = schedule.more(than: offer, at: noon(9))
        #expect(self.offer(schedule, noon(9), extra: extra).due == Array(offer.waiting.prefix(10)) && self.offer(schedule, noon(9), extra: extra).isExtended)
        #expect(self.offer(schedule, noon(10), extra: extra).seconds <= 1_800, "only for that day")
    }

    @Test mutating func theMostOverdueForItsIntervalComesFirst() throws {
        let library = try library(typed: 4)
        // t1 is due after 7 days, t2 and t3 after 1, t4 after 3. On day 12 they have waited 8, 5, 5 and 9.
        for day in [1, 2, 5] { answer("t1", known, noon(day)) }
        for day in [1, 2] { answer("t4", known, noon(day)) }
        answer("t2", known, noon(7))
        answer("t3", missed, noon(7))
        let schedule = schedule(library), offer = offer(schedule, noon(12))
        #expect(offer.due == ["t3", "t2", "t4", "t1"], "a miss wins a tie")
        #expect(schedule.next(in: offer, at: noon(12))?.id == "t3")
    }

    @Test mutating func newCardsUseOnlyTheTimeLeft() throws {
        let library = try library(typed: 120)
        for n in 1...85 { answer("t\(n)", known, noon(1)) }
        // 85 reviews take 1,700 seconds, which leaves time for two new cards.
        #expect(offer(schedule(library), noon(2)).due.count == 85 && offer(schedule(library), noon(2)).new == ["t86", "t87"])
        for n in 1...20 { answer("t\(n)", known, noon(2)) }
        #expect(offer(schedule(library), noon(2, 1)).count == 67, "answering takes nothing else away")
    }

    @Test mutating func aRetryAndACardAddedTodayAreNeverHeldBack() throws {
        let library = try library(typed: 91, extra: 2)
        for n in 1...90 { answer("t\(n)", known, noon(1)) }
        for n in 1...89 { answer("t\(n)", known, noon(2)) }
        answer("t90", missed, noon(2))
        record.set(.added, "x1", noon(2))
        let today = offer(schedule(library), noon(2, 1))
        #expect(today.due == ["t90"] && today.new == ["x1"] && today.waiting.isEmpty && today.later == 1)
        // The next day it takes its turn, ahead of core cards.
        record.set(.added, "x2", noon(1))
        #expect(offer(schedule(library), noon(2, 1)).waiting == ["x2"])
        #expect(offer(schedule(library), noon(3)).new.prefix(2) == ["x1", "x2"])
    }

    @Test mutating func retriesUseTheDaysTimeToo() throws {
        let library = try library(typed: 100)
        for n in 1...100 { answer("t\(n)", known, noon(1)) }
        for n in 1...10 { answer("t\(n)", missed, noon(2)) }
        // 90 reviews fit in a day. Ten are done and ten come back, so 70 others fit.
        let offer = offer(schedule(library), noon(2, 1))
        #expect(offer.due.count == 80 && offer.waiting.count == 20 && offer.spent + offer.seconds == 1_800)
    }

    /// Misses take time, but not from the ten she asked for.
    @Test mutating func askingForTenGivesTen() throws {
        let library = try library(rated: 100)
        for n in 1...100 { answer("r\(n)", .rated(.matched), noon(1)) }
        var offer = offer(schedule(library), noon(9)), minute = 0
        while let next = schedule(library).next(in: offer, at: noon(9, minute)), record.reviews.count < 1_000 {
            answer(next.id, .rated(.matched), noon(9, minute))
            offer = self.offer(schedule(library), noon(9, minute))
        }
        minute = 1
        let extra = schedule(library).more(than: offer, at: noon(9, minute)), asked = Array(offer.waiting.prefix(10))
        offer = self.offer(schedule(library), noon(9, minute), extra: extra)
        #expect(offer.due == asked && asked.count == 10)
        var shown: Set<String> = []
        while let next = schedule(library).next(in: offer, at: noon(9, minute)), shown.count < 50 {
            // Each is missed the first time.
            answer(next.id, .rated(shown.insert(next.id).inserted ? .missed : .matched), noon(9, minute))
            offer = self.offer(schedule(library), noon(9, minute), extra: extra)
        }
        #expect(shown == Set(asked) && offer.due.allSatisfy(asked.contains) && offer.waiting.count == 45)
    }

    @Test func anOlderSavedRequestStillLoads() throws {
        let old = try JSONDecoder().decode(ExtraCards.self, from: Data(#"{"day":"2026-12-01","total":15}"#.utf8))
        #expect(old == ExtraCards(day: "2026-12-01", total: 15) && old.cards == nil)
        #expect(offer(schedule(try library(typed: 40)), noon(1), extra: old).new.count == 15)
    }

    // MARK: The forecast

    @Test mutating func theForecastFollowsHerOwnPace() throws {
        let library = try library(typed: 300), mcat = noon(1).localDay.adding(days: 50)
        func forecast(_ day: Int, _ mcat: LocalDay?) -> CardForecast? { schedule(library).forecast(at: noon(day), mcat: mcat, practiceExams: []) }
        #expect(forecast(1, nil) == nil && forecast(1, noon(1).localDay.adding(days: -1)) == nil)
        #expect(forecast(1, noon(1).localDay.adding(days: 14))?.met == 0, "the last two weeks have no new cards")
        let start = try #require(forecast(1, mcat))
        #expect(start.basis == .assumed && start.minutesPerDay == 30 && start.total == 300)
        // Five new cards a day, a little over three minutes, on three days of the last six.
        for day in 1...3 { for n in 1...5 { answer("t\(day * 5 + n)", known, noon(day)) } }
        let slow = try #require(forecast(7, mcat))
        #expect(slow.basis == .recent && slow.minutesPerDay == 3 && slow.met < start.met / 2 && slow.met > 15)
        #expect(forecast(25, mcat)?.basis == .restarting)
        #expect(forecast(1, noon(1).localDay.adding(days: 300))?.meetsAll == true)
    }

    @Test mutating func workAfterABreakNeverLowersThePace() throws {
        let library = try library(typed: 400), mcat = noon(1).localDay.adding(days: 90)
        func forecast(_ day: Int) -> CardForecast { schedule(library).forecast(at: noon(day), mcat: mcat, practiceExams: [])! }
        for n in 1...45 { answer("t\(n)", known, noon(1)); answer("t\(n + 45)", known, noon(2)); answer("t\(n + 90)", known, noon(3)) }
        // The first gap never counts. From four days on, the wording says that she was away.
        #expect(forecast(7).basis == .recent && forecast(8).basis == .restarting && [4, 7, 8].allSatisfy { forecast($0).minutesPerDay == 30 })
        let back = forecast(12)
        #expect(back.basis == .restarting && back.minutesPerDay == 30 && back.met > 135)
        for day in 12...16 {
            let today = offer(schedule(library), noon(day))
            for id in today.due + today.new { answer(id, known, noon(day)) }
            let next = forecast(day + 1)
            #expect(next.basis == (day < 14 ? .restarting : .recent) && next.minutesPerDay == 30 && next.met >= 135, "day \(day)")
        }
    }

    /// A second gap of two days makes the first one part of her rhythm.
    @Test mutating func theLongestGapCountsLikeTheSecondLongest() throws {
        let library = try library(typed: 400), mcat = noon(1).localDay.adding(days: 90)
        func minutes(_ day: Int) -> Int { schedule(library).forecast(at: noon(day), mcat: mcat, practiceExams: [])!.minutesPerDay }
        var n = 0
        for day in [1, 2, 3, 9, 10, 11] { for _ in 1...25 { n += 1; answer("t\(n)", known, noon(day)) } }
        #expect(minutes(12) == 30, "one gap doesn’t count")
        #expect(minutes(13) == 23 && minutes(14) == 18, "six days of practice, and two gaps as long as the one she is in")
        for _ in 1...25 { n += 1; answer("t\(n)", known, noon(14)) }
        #expect(minutes(15) == 19, "seven days of practice, and two gaps of 2")
        // Off for 6 days, after 5 before: longer than usual, but not a break.
        #expect(schedule(library).forecast(at: noon(21), mcat: mcat, practiceExams: [])?.basis == .recent)
    }

    /// She ran out of cards, not of time.
    @Test mutating func daysWithEveryNewCardCountAsFull() throws {
        let library = try library(typed: 100), mcat = noon(1).localDay.adding(days: 120)
        for day in 1...4 { for n in 1...10 { answer("t\((day - 1) * 10 + n)", known, noon(day)) } }
        let forecast = try #require(schedule(library).forecast(at: noon(5), mcat: mcat, practiceExams: []))
        #expect(forecast.minutesPerDay == 30 && forecast.basis == .recent && forecast.meetsAll)
    }

    @Test mutating func skippingAndHidingLeaveTheScheduleUntilUndone() throws {
        let library = try library(typed: 12, rated: 2)
        answer("t1", known, noon(1))
        answer("r1", .rated(.partial), noon(1, 1))
        answer("t2", missed, noon(1, 2))
        let before = offer(schedule(library), noon(2)), results = schedule(library).results
        #expect(results.typed == Tally(correct: 1, total: 2) && results.rated == [.partial: 1] && results.core == Tally(correct: 3, total: 14))

        record.set(.known, "t1", noon(2))
        record.set(.known, "t3", noon(2, 1))
        var offer = offer(schedule(library), noon(2, 2))
        #expect(!offer.due.contains("t1") && !offer.new.contains("t3") && offer.new.count == 10, "another card takes its place")
        #expect(schedule(library).results.typed == results.typed, "a skipped card keeps its results")
        #expect(schedule(library).cards(marked: .known).map(\.id) == ["t3", "t1"])

        record.set(.flagged, "t1", noon(2, 3))
        record.set(.flagged, "r1", noon(2, 4))
        offer = self.offer(schedule(library), noon(2, 5))
        #expect(offer.due == ["t2"] && schedule(library).pending.map(\.cardID) == ["t2"])
        #expect(schedule(library).results.typed == Tally(correct: 0, total: 1) && schedule(library).results.rated.isEmpty)
        #expect(schedule(library).cards(marked: .known).map(\.id) == ["t3"] && schedule(library).cards(marked: .flagged).map(\.id) == ["r1", "t1"])

        for (mark, id) in [(FactMark.known, "t1"), (.known, "t3"), (.flagged, "t1"), (.flagged, "r1")] { record.set(mark, id, nil) }
        #expect(self.offer(schedule(library), noon(2)) == before && schedule(library).results == results && record.marks.isEmpty)
    }

    @Test mutating func recordsForCardsThatNoLongerShipAreIgnored() throws {
        let library = try library(typed: 1)
        answer("gone", missed, noon(1))
        record.set(.added, "gone", noon(1))
        record.set(.flagged, "gone too", noon(1))
        let schedule = schedule(library)
        #expect(offer(schedule, noon(2)).due.isEmpty && schedule.pending.isEmpty && schedule.cards(marked: .flagged).isEmpty)
        #expect(schedule.results.typed.total == 0 && offer(schedule, noon(1)).introduced == 0)
    }
}

@Suite struct TypedAnswerTests {
    private let library: CardLibrary, deck: AminoAcidDeck, answers: TypedAnswers

    init() throws {
        (library, deck) = (try loadLibrary(), try loadDeck())
        answers = TypedAnswers(library: library, deck: deck)
    }

    private func read(_ text: String, _ accepted: String...) throws -> TypedAnswers.Reading {
        answers.read(text, for: try TypedItem(id: "q", skill: "s", format: "typed", acceptedAnswers: accepted))
    }

    @Test(arguments: [
        ("glycogin", "Glycogen"), ("glycogne", "Glycogen"), ("zwiterion", "Zwitterion"), ("Phosphofructokinse-1", "Phosphofructokinase-1"),
        ("hydrogn bond", "Hydrogen bond"), ("lactate dehydrogenasse", "Lactate dehydrogenase"),
        ("emulsificaton", "Emulsification"), ("oxaloacetat", "Oxaloacetate"), ("succinyl coa", "Succinyl-CoA"), ("active  site", "Active site"),
        ("activesite", "Active site"), ("−30.5", "-30.5"), ("transferases", "Transferase"), ("riboflavinn", "Riboflavin"),
    ]) func smallMistakesAreRight(_ typed: String, _ answer: String) throws {
        guard case .right = try read(typed, answer) else { Issue.record("\(typed) for \(answer)"); return }
    }

    @Test(arguments: [
        ("glucagon", "Glycogen"), ("glycogen", "Glucagon"), ("glycerol", "Glyceral"), ("lactase", "Lactose"), ("lactose", "Lactate"),
        ("malate dehydrogenase", "Lactate dehydrogenase"), ("phosphofructokinase-2", "Phosphofructokinase-1"), ("complex iii", "Complex II"),
        ("uncompetitive", "Competitive"), ("uncompetitive", "Noncompetitive"), ("glucose 1-phosphate", "Glucose 6-phosphate"),
        ("+1", "-1"), ("30.5", "-30.5"), ("lyase", "Lipase"), ("lipase", "Ligase"), ("amylose", "Amylase"), ("GLUT2", "GLUT4"), ("vitamin b2", "Vitamin B6"),
        ("vitamin d", "Vitamin C"), ("cytochrome b", "Cytochrome c"), ("alpha-amylose", "alpha-amylase"), ("exothermic", "Endothermic"),
        ("intramolecular", "Intermolecular"), ("urea", "Uria"), ("transamination of alanine", "Transamination"), ("banana", "Glycogen"),
        ("inner membrane space", "Intermembrane space"), ("pyruvate decarboxylase", "Pyruvate carboxylase"), ("acyl-coa carboxylase", "Acetyl-CoA carboxylase"),
    ]) func anotherTermIsWrong(_ typed: String, _ answer: String) throws { #expect(try read(typed, answer) == .wrong) }

    /// Different ways to write the same thing.
    @Test(arguments: [
        ("+ 1", "+1"), ("1 +", "1+"), ("- 1", "-1"), ("− 30.5 kJ/mol", "-30.5 kj/mol"), ("-30.5kJ/mol", "-30.5 kj/mol"), ("5.7kJ/mol", "5.7 kj/mol"),
        ("5.7 kJ / mol", "5.7 kj/mol"), ("5.7 kJ per mole", "5.7 kj/mol"), ("B-3", "b3"), ("b 3", "b3"), ("vitamin B-3", "vitamin b3"), ("Vitamin B 6", "Vitamin B6"),
        ("∆G<0", "ΔG < 0"), ("Δg <0", "ΔG < 0"), ("less than  0", "less than 0"), ("GLUT-4", "GLUT4"), ("30kg/m2", "30 kg/m2"), ("Fe 2+", "fe2+"),
        ("disulfide bonds", "Disulfide bond"), ("fatty acids", "Fatty acid"), ("catalytic sites", "Catalytic site"), ("hydride ions", "Hydride ion"),
        ("disulfide bond", "Disulfide bonds"),
        // Any unit, with or without its space.
        ("15cm", "15 cm"), ("15 cm", "15cm"), ("0.4M", "0.4 M"), ("-70mV", "-70 mV"), ("22.4L", "22.4 L"), ("-3.4eV", "−3.4 eV"), ("760mmHg", "760 mmHg"),
        ("2Ω", "2 Ω"), ("2µF", "2 μF"), ("50 %", "50%"), ("109.5 °", "109.5°"), ("0N/C", "0 N/C"), ("4.2L/min", "4.2 L/min"), ("7rounds", "7 rounds"),
        ("6months", "6 months"), ("2CO2", "2 CO₂"), ("+2D", "+2 D"), ("2×10^8m/s", "2 × 10⁸ m/s"), (".06V", ".06 V"), ("12cM", "12 cM"),
        // Powers.
        ("4s^3", "4s³"), ("4s³", "4s^3"), ("x^2", "x²"), ("2 ^ 4", "2⁴"), ("10⁻⁷", "10^-7"), ("10^(-7)", "10⁻⁷"), ("10**-7", "10^-7"), ("30 kg/m^2", "30 kg/m²"), ("sp^3", "sp³"),
        // Multiplication and e-notation.
        ("3 x 10^8", "3 × 10⁸"), ("3*10^8", "3 × 10⁸"), ("3·10^8", "3 × 10⁸"), ("3e8", "3 × 10^8"), ("3E8", "3 × 10⁸"), ("3e+8 m/s", "3 × 10⁸ m/s"), ("4.2e-3", "4.2 × 10⁻³"),
        ("3 × 10⁸", "3e8"), ("1e-7", "10^-7"), ("1 × 10⁻⁷", "1e-7"),
        // Subscripts, charges and mass numbers.
        ("H2O", "H₂O"), ("H₂O", "H2O"), ("pKₐ", "pKa"), ("Ca2+", "Ca²⁺"), ("Ca²⁺", "Ca2+"), ("Ca^2+", "Ca²⁺"), ("Ca^{2+}", "Ca²⁺"), ("CO3^2-", "CO₃²⁻"), ("CO32-", "CO₃²⁻"),
        ("CN^-", "CN⁻"), ("Na+", "Na⁺"), ("234Th", "²³⁴Th"), ("^234Th", "²³⁴Th"), ("1H nuclei", "¹H nuclei"), ("[Ar] 3d^6", "[Ar] 3d⁶"),
        // Signs and deltas in words.
        ("minus 30.5", "-30.5"), ("negative 30.5 kJ/mol", "-30.5 kJ/mol"), ("plus 7", "+7"), ("-30.5", "minus 30.5"), ("about minus 70 mV", "about -70 mV"),
        ("dG < 0", "ΔG < 0"), ("delta G<0", "ΔG < 0"), ("dH is negative", "ΔH is negative"), ("delta-G°'", "ΔG°'"), ("Δ G", "ΔG"),
        // Articles and a final period.
        ("NADPH.", "NADPH"), ("30.5.", "30.5"), ("a zwitterion", "Zwitterion"), ("an amide", "Amide"), ("The cytosol.", "Cytosol"), ("in the cytosol", "Cytosol"), ("12 m.u.", "12 m.u"),
        ("the A site", "A site"), ("A site", "a site"), ("A band", "A band"),
        // The same number and unit.
        (".2", "0.2"), ("0.20", "0.2"), ("20.0%", "20%"), ("42.0 percent", "42%"), ("-70.0", "-70"), ("4.0", "4"), ("500.0 N", "500 N"), ("4,200.0 J", "4,200 J"), ("0.4", "0.40"), ("-.5", "-0.5"),
        ("2.00 × 10⁸", "2 × 10⁸"), ("4.2 liter/min", "4.2 L/min"), ("4.2 L min⁻¹", "4.2 L/min"), ("0.4 moles/L", "0.4 mol/L"), ("0.4 mol L^-1", "0.4 mol/L"), ("4.2 litres per minute", "4.2 L/min"), ("5.7 kilojoules per mole", "5.7 kJ/mol"), ("-30.5 kj mol^-1", "-30.5 kJ/mol"),
        ("-30.5 kJ mol⁻¹", "-30.5 kJ/mol"), ("-30.5 kJ mol-1", "-30.5 kJ/mol"), ("-3.4 electron volts", "-3.4 eV"), ("2×10^8 meters per second", "2 × 10⁸ m/s"), ("0 m s⁻¹", "0 m/s"),
        ("about -30.5", "-30.5"), ("~2.5", "2.5"), ("approximately 7 rounds", "7 rounds"), ("—30.5", "-30.5"), ("— 1", "-1"), ("2 uF", "2 µF"), ("109.5 degrees", "109.5°"),
    ]) func theSameAnswerWrittenAnotherWayIsRight(_ typed: String, _ answer: String) throws {
        #expect(try read(typed, answer) == .right(spelling: nil))
    }

    /// Alike on the page, but another value, unit or term.
    @Test(arguments: [
        ("24", "2^4"), ("2^4", "24"), ("24", "2⁴"), ("2⁴", "24"), ("10-7", "10^-7"), ("10^7", "10^-7"), ("10-7", "10⁻⁷"), ("10^-7", "10^7"), ("107", "10⁷"), ("10^-7", "10-7"),
        ("3 × 10^8", "3 × 10^-8"), ("3e8", "3e-8"), ("3e8", "3 × 10⁹"), ("38", "3e8"), ("3 × 108", "3 × 10⁸"), ("3.108", "3·10⁸"), ("2.5", "2·5"), ("310", "3 × 10"),
        ("x2", "x²"), ("2x", "x²"), ("H²O", "H₂O"), ("102", "10₂"), ("Ca+", "Ca²⁺"), ("Ca2-", "Ca²⁺"), ("Ca2", "Ca²⁺"), ("CO₃⁻", "CO₃²⁻"), ("Fe3+", "Fe²⁺"), ("235Th", "²³⁴Th"),
        ("15 mm", "15 cm"), ("15m", "15 cm"), ("16cm", "15 cm"), ("1.5cm", "15 cm"), ("0.4mM", "0.4 M"), ("-70V", "-70 mV"), ("70mV", "-70 mV"), ("5.7 kcal", "5.7 kJ"),
        ("2 mg", "2 g"), ("2 mg", "2 kg"), ("15 centiliters", "15 centimeters"), ("15 millimeters", "15 centimeters"), ("2 microfarads", "2 millifarads"), ("50°", "50%"),
        ("30.5", "minus 30.5"), ("plus 30.5", "-30.5"), ("dH < 0", "ΔG < 0"), ("dG > 0", "ΔG < 0"), ("2DG", "ΔG"), ("G", "ΔG"),
        ("A site", "P site"), ("a site", "Site"), ("A band", "Band"), ("site", "A site"), ("the", "The cell"), (".", "NADPH"), ("a", "A site"), ("in the nucleus", "Cytosol"),
        ("demulsification", "Emulsification"), ("hemiketals", "Hemiacetal"), ("hemiketal", "Hemiacetal"), ("transamidation", "Transamination"), ("methanol", "Ethanol"), ("propanal", "Propanol"),
        ("hyperkalemia", "Hypercalcemia"), ("repression", "Regression"), ("conductance", "Inductance"), ("isotonic", "Isotopic"), ("translocation", "Translation"),
        ("translocations", "Translation"), ("methanol", "Ethanols"),
        // Codes, amounts, unit prefixes and chemical groups.
        ("AUGCGU", "AUGCCU"), ("AUGCCA", "AUGCCU"), ("AUCCCU", "AUGCCU"), ("AUGCC", "AUGCCU"), ("CUGCCU", "AUGCCU"), ("GATTAC", "GATTACA"), ("5'-AUGCCA-3'", "5'-AUGCCU-3'"), ("HCOOH", "RCOOH"),
        ("fifteenfold", "sixteenfold"), ("sixtyfold", "sixteenfold"), ("ninetyfold", "ninefold"), ("fourteen", "fifteen"), ("sixty", "sixteen"), ("seventeen", "seventy"), ("sixth", "sixty"),
        ("phosphotriester", "phosphodiester"), ("phosphoester", "phosphodiester"), ("phosphotriester bond", "phosphodiester bond"), ("phosphomonoester", "phosphodiester"),
        ("hexadecenoic acid", "hexadecanoic acid"), ("heptadecanoic acid", "hexadecanoic acid"), ("tetradecanoic acid", "hexadecanoic acid"), ("trisaccharide", "disaccharide"), ("triploid", "diploid"),
        ("2 picofarads", "2 microfarads"), ("2 nanofarads", "2 microfarads"), ("15 decimeters", "15 centimeters"), ("5 megajoules", "5 kilojoules"), ("5 joules", "5 kilojoules"),
        // Another prefix or ending.
        ("diabatic", "adiabatic"), ("sphinganine", "sphingosine"), ("keratan", "keratin"), ("racemase", "racemate"), ("glocalization", "globalization"), ("epigenesis", "epigenetics"),
        ("inductivity", "conductivity"), ("nociception", "nociceptor"), ("hypothalamic", "hypothalamus"), ("niacinamidase", "niacinamide"), ("peptidoglycanase", "peptidoglycan"), ("cohost", "cohort"),
        ("glycosin", "glycoside"), ("thymol", "thymine"), ("cytosol", "cytosine"), ("isocitrase", "isocitrate"), ("pyruvase", "pyruvate"), ("aldosterol", "aldosterone"), ("riboflavone", "riboflavin"),
        ("anharmonic", "harmonic"), ("nonsense", "sense"), ("apolar", "polar"), ("albuminase", "albuminate"), ("biogenetics", "biogenesis"),
        ("isotype", "isotope"), ("fluorene", "fluorine"), ("fluoride", "fluorine"), ("chloride", "chlorine"), ("x-4", "x4"), ("x -4", "x4"), ("biliary", "ciliary"), ("glucosidic", "glycosidic"),
        // Numbers and units again.
        ("0.02", "0.2"), ("20", "2.0"), ("4.05", "4.5"), ("40", "4.0"), ("4.01", "4"), ("—30.5", "30.5"), ("about 31", "30.5"), ("about -4", "4"), ("0.4 meters", "0.4 M"), ("2 newtons", "2 N"), ("12 centimeters", "12 cM"),
        ("2 days", "2 D"), ("5.7 joules", "5.7 kJ"), ("4.2 mL/min", "4.2 L/min"), ("4.2 liters per second", "4.2 L/min"), ("2 × 10⁸ m", "2 × 10⁸ m/s"), ("2 millivolts", "2 V"), ("10^-7.0", "10^7"),
    ]) func lookAlikesStayDifferent(_ typed: String, _ answer: String) throws {
        #expect(try read(typed, answer) == .wrong)
        // Both ways round, except where only the answer has an article to lose.
        if !answer.hasPrefix("The"), !typed.hasPrefix("in the") { #expect(try read(answer, typed) == .wrong) }
    }

    /// An everyday word in place of an answer is more likely the keyboard's than hers, so it asks again.
    @Test func everydayWordsAskAgain() throws {
        for (typed, answer) in [("barge", "large"), ("spice", "space"), ("tendons and tender", "tendons and gender"), ("clays", "class")] { #expect(try read(typed, answer) == .unclear, "\(typed)") }
    }

    /// Every number in the deck with one character changed, and every unit exchanged for another, is wrong unless the value is one the card accepts.
    @Test(arguments: 0..<8) func anotherNumberOrUnitIsNeverRight(_ part: Int) {
        /// "−3.4 eV" as its value and "ev".
        func split(_ text: String) -> (value: Double, unit: String)? {
            let plain = text.lowercased().replacingOccurrences(of: "−", with: "-").replacingOccurrences(of: "–", with: "-").replacingOccurrences(of: ",", with: "")
            guard let number = plain.range(of: #"^[+-]?(\d+\.?\d*|\.\d+)"#, options: .regularExpression), let value = Double(plain[number]) else { return nil }
            return (value, plain[number.upperBound...].trimmingCharacters(in: .whitespaces))
        }
        let units = ["mm", "cm", "m", "km", "nm", "mg", "g", "kg", "j", "kj", "kcal", "ev", "mv", "v", "ml", "l", "atm", "pa", "torr", "n", "ω", "μf", "nf", "d", "m/s", "km/s", "l/min", "kj/mol", "j/mol", "kcal/mol", "%", "°", "s", "molar", "grams", "volts", "joules", "liters"]
        var tried = 0
        for (index, item) in library.cards.compactMap(\.typedItem).enumerated() where index % 8 == part {
            let accepted = item.acceptedAnswers.compactMap(split), read = answers.reader(for: item)
            for answer in Set(item.acceptedAnswers.map { $0.lowercased().replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "−", with: "-") }) {
                guard let (value, unit) = split(answer), unit.allSatisfy({ $0.isLetter || "/%° ".contains($0) }) else { continue }
                let number = Array(answer.lowercased().replacingOccurrences(of: "−", with: "-").replacingOccurrences(of: "–", with: "-").prefix { "+-0123456789.,".contains($0) })
                var changed: Set<String> = []
                for index in 0...number.count {
                    for character in "0123456789.-" {
                        changed.insert(String(number[..<index] + [character] + number[index...]))
                        if index < number.count { changed.insert(String(number[..<index] + [character] + number[(index + 1)...])) }
                    }
                    if index < number.count { changed.insert(String(number[..<index] + number[(index + 1)...])) }
                }
                for text in changed {
                    guard let (other, rest) = split("\(text) \(unit)"), rest == unit, !accepted.contains(where: { $0.value == other }) else { continue }
                    tried += 1
                    if case .right = read(TypedAnswers.Typed("\(text) \(unit)")) { Issue.record("\(item.id) takes “\(text) \(unit)” for \(answer)") }
                }
                guard !unit.isEmpty else { continue }
                let short = ["grams": "g", "volts": "v", "volt": "v", "joules": "j", "liters": "l", "molar": "m", "µf": "μf"]
                for other in units where !accepted.contains(where: { $0.value == value && (short[$0.unit] ?? $0.unit) == (short[other] ?? other) }) {
                    tried += 1
                    if case .right = read(TypedAnswers.Typed("\(value) \(other)")) { Issue.record("\(item.id) takes “\(value) \(other)” for \(answer)") }
                }
            }
        }
        #expect(tried > 1000)
    }

    /// Exchanging one amount, unit prefix, chemical group or root for another never passes as a slip.
    private static let starts: [[String]] = [
        ["mono", "di", "tri", "tetra", "penta", "hexa", "hepta", "octa", "nona", "deca"], ["pico", "nano", "micro", "milli", "centi", "deci", "kilo", "mega"],
        ["two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "fifteen", "sixteen", "sixty", "seventy", "hundred"],
        ["hypo", "hyper"], ["inter", "intra", "extra"], ["endo", "exo", "ecto"], ["gluco", "glyco", "galacto", "fructo"], ["hemi", "homo", "hemo", "hetero"], ["poly", "oligo"], ["osteo", "chondro"],
    ]
    private static let insides: [[String]] = [
        ["amide", "amine", "imide", "imine"], ["methyl", "ethyl", "propyl", "butyl"], ["anoic", "enoic"], ["fluor", "chlor", "brom"], ["hydroxy", "hydro", "carboxy", "carbonyl"], ["phospho", "sulfo"],
        ["blast", "clast", "cyte"], ["genesis", "lysis"],
    ]
    private static let endings: [[String]] = [["ase", "ose"], ["ate", "ite", "ide"], ["ane", "ene", "yne"], ["uria", "emia"]]
    @Test func partsOfTheSameKindAreNeverTyposOfEachOther() throws {
        let targets = Set(library.cards.compactMap(\.typedItem).flatMap { $0.acceptedAnswers.flatMap(TypedAnswers.words(in:)) })
        for target in targets {
            let read = answers.reader(for: try TypedItem(id: "q", skill: "s", format: "typed", acceptedAnswers: [target]))
            let places: [(kinds: [[String]], options: String.CompareOptions)] = [(Self.starts, .anchored), (Self.insides, []), (Self.endings, [.anchored, .backwards])]
            for (kinds, options) in places {
                for kind in kinds {
                    for part in kind {
                        guard let place = target.range(of: part, options: options) else { continue }
                        for other in kind where other != part {
                            let word = target.replacingCharacters(in: place, with: other)
                            if case .right = read(TypedAnswers.Typed(word)) { Issue.record("“\(word)” is taken for \(target)") }
                        }
                    }
                }
            }
        }
    }

    /// One slip in each longer word of every typed answer: a letter lost, doubled, swapped with the next, or a wrong vowel.
    /// Most must still be right, however strict the rules for other terms become.
    @Test func ordinarySlipsAreStillRight() throws {
        var right = 0, unclear = 0, wrong: [String] = []
        let targets = Set(library.cards.filter { $0.typedItem != nil }.flatMap { TypedAnswers.words(in: $0.answer) }).filter { $0.count > 5 && $0.allSatisfy(\.isASCII) }.sorted()
        // Every fourth word keeps this quick.
        for (index, target) in targets.enumerated() where index % 4 == 0 {
            let read = answers.reader(for: try TypedItem(id: "q", skill: "s", format: "typed", acceptedAnswers: [target]))
            let letters = Array(target), vowels = Array("aeiou")
            for place in [1 + index % (letters.count - 2), letters.count - 2 - index % 3] {
                var lost = letters, doubled = letters, swapped = letters, changed = letters
                lost.remove(at: place)
                doubled.insert(letters[place], at: place)
                swapped.swapAt(place, place + 1)
                if let vowel = letters.indices.filter({ vowels.contains(letters[$0]) }).min(by: { abs($0 - place) < abs($1 - place) }) { changed[vowel] = vowels[(vowels.firstIndex(of: letters[vowel])! + 1 + index % 4) % 5] }
                for slip in [lost, doubled, swapped, changed] where slip != letters {
                    switch read(TypedAnswers.Typed(String(slip))) {
                    case .right: right += 1
                    case .unclear: unclear += 1
                    case .wrong: wrong.append("\(target)→\(String(slip))")
                    }
                }
            }
        }
        print("SLIPS right \(right), ask again \(unclear), wrong \(wrong.count): \(wrong.joined(separator: " "))")
        #expect(right > 500 && Double(right) > 0.9 * Double(right + unclear + wrong.count))
    }

    /// Every base sequence with one or two letters changed.
    @Test func aBaseSequenceMustBeExact() {
        for item in library.cards.compactMap(\.typedItem) {
            let read = answers.reader(for: item)
            for answer in item.acceptedAnswers where answer.count > 4 && answer.lowercased().allSatisfy({ "acgtu".contains($0) }) {
                let bases = Array(answer.uppercased())
                for first in bases.indices {
                    for second in first..<bases.count {
                        for a in "ACGU" {
                            for b in "ACGU" {
                                var changed = bases
                                (changed[first], changed[second]) = (a, b)
                                if changed != bases { #expect(read(TypedAnswers.Typed(String(changed))) == .wrong) }
                            }
                        }
                    }
                    var shorter = bases
                    shorter.remove(at: first)
                    #expect(read(TypedAnswers.Typed(String(shorter))) == .wrong)
                }
            }
        }
    }

    /// An answer with its abbreviation is right only when the card accepts both.
    @Test func anAbbreviationInParenthesesMustBeRightToo() throws {
        for typed in ["Myoglobin (Mb)", "myoglobin(mb)", "Mb (myoglobin)", "a myoglobin (Mb)."] { #expect(try read(typed, "Myoglobin", "Mb") == .right(spelling: nil), "\(typed)") }
        #expect(try read("myoglobn (Mb)", "Myoglobin", "Mb") == .right(spelling: "Myoglobin"))
        for typed in ["myoglobin (Hb)", "hemoglobin (Mb)", "myoglobin ()", "(Mb)", "myoglobin (Mb) (Hb)"] { #expect(try read(typed, "Myoglobin", "Mb") == .wrong, "\(typed)") }
        #expect(try read("myoglobin (Mb)", "Myoglobin") == .wrong)
    }

    /// Case is ignored, so a card must never need it to tell a unit from another, such as mM from MM or mg from Mg.
    @Test func noAcceptedUnitDependsOnCapitals() {
        for item in library.cards.compactMap(\.typedItem) {
            for answer in item.acceptedAnswers { #expect(answer.range(of: #"\d\s*(M[MgVJWN]|G[gJ]|Mol|PM|NM)\b"#, options: .regularExpression) == nil, "\(item.id): \(answer)") }
        }
    }

    /// The shipped cards, as a student would answer them: right, then wrong.
    private static let fair: [(String, [String], [String])] = [
        ("1a.peptide_net_charge", ["+ 1"], ["- 1", "1", "+ 2"]),
        ("1d.atp_hydrolysis_value", ["-30.5kJ/mol", "- 30.5 kJ/mol"], ["30.5kJ/mol", "+30.5kJ/mol", "-30.5 kcal/mol"]),
        ("1d.tenfold_k_energy", ["5.7kJ/mol"], ["57kJ/mol"]),
        ("1a.vitamin_for_nad", ["B-3", "vitamin B-3", "Vitamin B 3"], ["B-2", "vitamin B-6"]),
        ("1d.spontaneous_sign", ["less than 0", "ΔG < 0", "∆G<0", "negative sign"], ["greater than 0", "ΔG > 0", "positive sign", "ΔH < 0", "0"]),
        ("1d.enthalpy_sign_heat_release", ["less than 0", "ΔH < 0", "negative sign"], ["ΔH > 0", "positive"]),
        ("1d.sign_from_large_k", ["ΔG°' < 0", "less than 0", "negative sign"], ["ΔG > 0"]), ("1a.charge_above_pi", ["negative sign", "less than 0"], ["positive sign"]),
        ("1a.active_site_name", ["catalytic sites"], ["allosteric sites"]),
        ("1a.muscle_oxygen_store", ["myoglobin (Mb)", "Mb."], ["myoglobin (Hb)"]), ("1d.malate_product", ["oxaloacetate (OAA)"], ["oxaloacetate (AcCoA)"]),
        ("1a.heme_iron_state", ["+2 charge", "a +2 charge", "Fe^2+"], ["+3 charge", "Fe³⁺"]),
        ("1d.obesity_bmi_cutoff", ["BMI 30", "30 or more", "30kg/m^2"], ["BMI 25", "30 kg", "25 or more"]),
        ("1d.palmitate_rounds", ["7"], ["7 or more", "BMI 7", "+7 charge"]), ("1d.atp_hydrolysis_value", ["minus 30.5"], ["-30.5 or more"]),
        ("4d.index_speed_calc", ["2·10⁸ m/s", "2E8m/s", "2 × 10⁸m/s"], ["2 × 10⁹ m/s", "2 × 10⁻⁸ m/s", "2 × 108"]), ("1d.aldohexose_stereoisomers", ["2 ^ 4"], ["24", "2^3"]),
        ("1b.transcribe_a_template", ["AUG CCU", "5'-AUGCCU-3'"], ["AUGCGU", "AUGCCA", "AUCCCU", "AUGCC", "CUGCCU", "AUG CCA", "5'-AUGCCA-3'"]),
        ("4b.poiseuille_radius", ["16 times greater", "16.0"], ["fifteenfold", "16 times smaller", "1/16", "increases by 15"]), ("1b.nucleotide_link", ["phosphodiester linkage"], ["phosphotriester bond", "phosphoester bond"]),
        ("4c.series_capacitors_calc", ["2.0 microfarads"], ["2 picofarads", "2 farads"]), ("1d.fatty_acid_synthase_product", ["hexadecanoic acid"], ["hexadecenoic acid", "heptadecanoic acid", "octadecanoic acid"]),
        ("1b.base_percentages", [".2", "20.0%"], ["2.0%", "0.02", ".20%", "30.0%"]), ("4a.gravity_distance_scaling", ["1/4 as much", "1 out of 4"], ["4 times greater", "4 times as much", "1/2 as much"]),
        ("4a.second_law_scaling", ["4 times larger", "x4", "x 4"], ["x-4", "1/4 as much", "4 times smaller", "increases by 4%"]), ("4e.permanganate_oxidation_state", ["Mn7+"], ["Mn2+", "Mn7-", "-7", "+7 charge"]),
        ("1a.heme_iron_state", ["iron II"], ["iron III", "iron I"]), ("1a.glycine_charge_high_ph", ["—1", "-1 net charge", "-1.0"], ["1", "+1 net charge"]), ("1c.two_carriers_child", ["1 out of 4", "25.0%"], ["3 out of 4", "1 out of 2"]),
        ("3b.cardiac_output_calculation", ["4200 mL/min", "4.2 L min⁻¹"], ["4.2 mL/min", "4200 L/min", "420 mL/min"]), ("5a.dilution_calc", ["400 mM", "0.4 moles/L"], ["0.4 mM", "400 M", "40 mM"]),
        ("4e.percent_yield_calc", ["0.8"], ["0.08", "8%"]), ("1d.pfk1_product", ["fructose 1,6-biphosphate"], ["fructose 2,6-biphosphate", "fructose 6-phosphate", "fructose 1,6-triphosphate"]),
        ("4c.wire_radius_resistance", ["decreases by a factor of 4"], ["increases by a factor of 4", "4 times bigger", "factor of 4"]), ("4b.charles_celsius_trap", ["doubled", "increases by a factor of 2"], ["tripled", "decreases by a factor of 2"]),
        ("5e.no_heat_process", ["adiabatic"], ["diabatic", "isothermal"]), ("5d.sphingolipid_backbone", ["sphingosine"], ["sphinganine"]), ("5b.equal_enantiomer_mix", ["racemate"], ["racemase"]),
        ("4d.thin_lens_calc", ["15cm"], ["15 m", "15mm", "-15 cm"]), ("5a.dilution_calc", ["0.4M"], ["0.4 mM"]), ("4e.hydrogen_level_energy", ["-3.4eV"], ["3.4 eV", "-3.4 J"]),
        ("5a.conjugate_base_formula", ["CO3^2-"], ["carbonate", "HCO3-"]), ("3b.universal_donor_type", ["O negative"], ["AB negative"]),
        ("5d.vision_vitamin", ["vitamin-A", "retinol"], ["vitamin D", "vitamin E", "retinal"]), ("5d.calcium_absorption_vitamin", ["vitamin D3"], ["vitamin A", "vitamin B3"]),
        ("5d.membrane_antioxidant_vitamin", ["vitamin-E"], ["vitamin D", "vitamin C"]), ("5d.cyanide_addition_product", ["cyanohydrins"], ["cyanide", "hydrate"]),
        ("1a.reducing_agent_target", ["disulfide bonds", "disulphide bridges", "S-S bonds"], ["peptide bonds", "sulfide", "disulfate"]),
        ("1a.lineweaver_burk_shared_y", ["competitive"], ["noncompetitive", "uncompetitive", "non-competitive"]), ("1a.catalytic_efficiency_ratio", ["kcat / Km"], ["Km/kcat", "kcat"]),
        ("1a.rate_at_three_km", ["75.0"], ["25", "7.5"]), ("1b.rna_only_base", ["uracils"], ["uridine", "thymine"]), ("1c.testis_gene", ["the SRY gene", "TDF"], ["SOX9", "TGF"]),
        ("2a.particle_count_properties", ["colligative"], ["cohesive"]), ("2b.infectious_rna", ["viroids"], ["virion", "virus", "prion", "virusoid"]),
        ("2c.implantation_site", ["the endometrium", "uterine lining"], ["uterus", "myometrium", "endometriosis"]), ("3a.milk_making_hormone", ["prolactin"], ["oxytocin", "progesterone", "lactin"]),
        ("3b.pepsinogen_cells", ["chief"], ["parietal cells", "mucous cells"]), ("3b.site_covering_protein", ["tropomyosin"], ["troponin", "myosin", "tropomodulin"]),
        ("3b.b_cell_maturation_site", ["the bone marrow"], ["thymus", "spleen", "bone"]), ("3b.bone_to_bone_tissue", ["ligaments"], ["tendon", "ligand", "ligase"]),
        ("4a.work_from_power", ["500 J", "500 joules"], ["500 W", "5", "50 J"]), ("4c.ohms_law_calc", ["3 A", "3.0 amps"], ["3 V", "48", "0.33"]),
        ("4e.particles_per_mole", ["6.02e23", "6.02 x 10^23 molecules"], ["6.02 x 10^-23", "6.02 x 10^22"]), ("4e.theoretical_yield_calc", ["4 moles"], ["10", "6"]),
        ("5a.water_ion_product", ["1e-14", "10^-14"], ["10^14", "10^-7", "14"]), ("5e.engine_efficiency_calc", ["30 %", "0.3"], ["70%", "0.7"]), ("5e.carnot_limit_calc", ["50 percent"], ["200%", "5%"]),
        ("6a.two_eye_depth_cue", ["binocular disparity"], ["convergence", "motion parallax"]), ("6a.three_cone_theory", ["trichromatic"], ["opponent process", "dichromatic", "monochromatic"]),
        ("6b.one_view_child", ["egocentric"], ["ethnocentrism", "egotism"]), ("6b.representativeness_example", ["representativeness"], ["availability heuristic", "reproductive heuristic"]),
        ("7c.discrimination", ["discrimination"], ["generalization", "stimulus generalization"]),
    ]
    @Test(arguments: fair) func fairAnswersOnTheShippedCardsAreRight(_ id: String, _ right: [String], _ wrong: [String]) throws {
        let item = try #require(library.cards.first { $0.id == id }?.typedItem)
        for text in right { #expect(answers.read(text, for: item) == .right(spelling: nil), "\(text)") }
        for text in wrong { #expect(answers.read(text, for: item) == .wrong, "\(text)") }
    }

    /// Made-up cards that use none of these words, so only the word parts can tell them apart.
    private static let opposites: [(String, String)] = [
        ("hypotonicity", "hypertonicity"), ("hypopolarized", "hyperpolarized"), ("intercellular", "intracellular"), ("intracellular", "extracellular"),
        ("macroevolution", "microevolution"), ("oxyhemoglobin", "deoxyhemoglobin"), ("osteoblast", "osteoclast"), ("osteoblasts", "osteoclast"),
        ("lipophilicity", "lipophobicity"), ("endoskeleton", "exoskeleton"), ("cellulase", "cellulose"), ("propane", "propene"), ("chlorate", "chlorite"),
        ("dipeptides", "tripeptides"), ("deacetylation", "reacetylation"), ("unsegmented", "segmented"), ("invertebrate", "vertebrate"), ("exhalation", "inhalation"),
        ("glutarate", "glutamate"), ("ketoglutamate", "ketoglutarate"), ("phosphocreatinine", "phosphocreatine"), ("thiazine", "thiamine"), ("asymmetric", "symmetric"), ("acellular", "cellular"),
        ("guanoside", "guanotide"), ("arginocreatinine", "arginocreatine"), ("catabolite", "anabolite"),
    ]
    @Test(arguments: opposites) func anOppositeIsNeverATypo(_ one: String, _ other: String) throws {
        let bare = try TypedAnswers(library: makeLibrary(), deck: deck)
        for (typed, answer) in [(one, other), (other, one)] {
            for (typed, answer) in [(typed, answer), ("the \(typed) cell", "the \(answer) cell")] {
                #expect(bare.read(typed, for: try TypedItem(id: "q", skill: "s", format: "typed", acceptedAnswers: [answer])) == .wrong, "\(typed) for \(answer)")
            }
        }
    }

    /// The same words still allow an ordinary slip. Half of an opposite asks again.
    @Test func wordsWithOppositesStillAllowSlips() throws {
        for (typed, answer) in [
            ("hypertonicty", "hypertonicity"), ("osteoclsat", "osteoclast"), ("intracelullar", "intracellular"), ("deoxyribse", "deoxyribose"), ("insuln", "insulin"),
            ("insulim", "insulin"), ("cellulaze", "cellulase"), ("dehydrogenaze", "dehydrogenase"), ("coenzime", "coenzyme"), ("hydroxilase", "hydroxylase"),
        ] { #expect(try read(typed, answer) == .right(spelling: answer), "\(typed)") }
        for (typed, answer) in [("mylase", "amylase"), ("purone", "purine"), ("carnitane", "carnitine"), ("glycin", "glycine"), ("insuline", "insulin"), ("hypetonicity", "hypertonicity"), ("intrcellular", "intracellular"), ("osteolast", "osteoclast")] {
            #expect(try read(typed, answer) == .unclear, "\(typed)")
        }
    }

    /// One letter from either word, so neither can be assumed.
    @Test func aTypoBetweenTwoTermsAsksAgain() throws {
        #expect(try read("lactese", "Lactose") == .unclear && read("amylise", "Amylase") == .unclear)
        #expect(try read("lactosse", "Lactose") == .right(spelling: "Lactose"))
    }

    /// The whole deck: no card takes a term that belongs to another card, an amino acid or a lookalike for a misspelling.
    /// Split into parts only so that they run side by side. Together they cover every card.
    @Test(arguments: 0..<8) func noAcceptedTypoIsADifferentTerm(_ part: Int) {
        let typed = library.cards.compactMap(\.typedItem)
        let terms = Set((typed.flatMap(\.acceptedAnswers) + deck.aminoAcids.flatMap(\.names) + TypedAnswers.lookalikes + TypedAnswers.everyday).map { $0.lowercased() })
        #expect(typed.count > 100 && terms.count > 700)
        let prepared = terms.map { (term: $0, typed: TypedAnswers.Typed($0)) }
        for (index, item) in typed.enumerated() where index % 8 == part {
            let own = Set(item.acceptedAnswers.map { $0.lowercased() }), read = answers.reader(for: item)
            for (term, typed) in prepared where !own.contains(term) && !own.contains(term + "s") && !(term.last == "s" && own.contains(String(term.dropLast()))) {
                if case .right(let spelling?) = read(typed) { Issue.record("\(item.id) takes “\(term)” for \(spelling)") }
            }
        }
    }

    /// Words the check below found and a person need not see again: other forms of the answer, and slips in the texts themselves.
    private static let harmless = Set("""
        accelerating bodied carbonated cerebellar chang collectively communicating compressing compressive conformed cultured cycled decreased \
        developmental discriminating dissociate doubly eanode ecathode electromagnet electromagnetism electromagnets enhance enhanced \
        enhances environmentally equivalently externa facilitate facilitates facilitating functionally fundamentally generalize \
        generating generative generators geographically glassy graded horizontally hydrog hypotheses hypothesize imaged increased \
        influenced instantaneously intelligent interferes interfering intermediary isomerizes krista matric maxima maximus myocardial \
        ntotal osteoblastic perceive perceives phased pheromonal phosphor psychologically ptotal qreaction qsolution ratef \
        referenced relativistic restricting sarcoplasm sequenced spontaneously structurally structured substituting successively \
        tetrahedra tinitial transduce transformational transported ψtotal
        """.split(separator: " ").map(String.init))

    /// Prints each word in a folder of science texts that a card would take for a misspelling of its answer. Run it after adding cards:
    /// `DENDRITE_TEXTS=folder Packages/DendriteCore/test.sh --filter noScienceWordPassesAsATypo`. A real term goes in `lookalikes`,
    /// another real word in `everyday`, and another form of the answer in `harmless`.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["DENDRITE_TEXTS"] != nil), arguments: 0..<8) func noScienceWordPassesAsATypo(_ part: Int) throws {
        let folder = URL(filePath: try #require(ProcessInfo.processInfo.environment["DENDRITE_TEXTS"]))
        let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL }.filter { $0.pathExtension == "txt" } ?? []
        var uses: [String: Int] = [:]
        for file in files { for word in TypedAnswers.words(in: try String(contentsOf: file, encoding: .utf8)) { uses[word, default: 0] += 1 } }
        // Rarer words are mostly names and slips in the texts themselves.
        let texts = Set(uses.filter { $0.value >= 5 }.keys)
        try #require(texts.count > 1000, "no .txt files with enough words in \(folder.path())")
        /// The letters a word uses, one bit each. Two slips change at most four of them.
        func letters(_ word: String) -> UInt32 { word.unicodeScalars.reduce(0) { $0 | 1 << ($1.value % 32) } }
        let known = Set(library.cards.flatMap { TypedAnswers.words(in: "\($0.prompt) \($0.answer) \($0.explanation)") } + TypedAnswers.lookalikes)
        let others = Dictionary(grouping: texts.subtracting(known).subtracting(Self.harmless).map { (word: $0, letters: letters($0), typed: TypedAnswers.Typed($0)) }, by: \.word.count)
        let targets = Set(library.cards.compactMap(\.typedItem).flatMap { $0.acceptedAnswers.flatMap(TypedAnswers.words(in:)) }).sorted()
        for (index, target) in targets.enumerated() where index % 8 == part {
            let read = answers.reader(for: try TypedItem(id: "q", skill: "s", format: "typed", acceptedAnswers: [target])), own = letters(target)
            let near = (target.count - 2...target.count + 2).flatMap { others[$0] ?? [] }.filter {
                guard (own ^ $0.letters).nonzeroBitCount <= 4, case .right(_?) = read($0.typed) else { return false }
                return true
            }
            if !near.isEmpty { Issue.record("NEAR \(target): \(near.map(\.word).sorted().joined(separator: " "))") }
        }
    }

    @Test func everyAcceptedAnswerIsReadAsWritten() {
        for card in library.cards {
            guard let item = card.typedItem else { continue }
            for answer in item.acceptedAnswers + [card.answer] { #expect(answers.read(" \(answer.uppercased()) ", for: item) == .right(spelling: nil) || answers.read(answer, for: item) == .right(spelling: nil)) }
            #expect(answers.read("", for: item) == .wrong)
        }
    }
}
