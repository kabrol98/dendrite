import Foundation
import Testing
@testable import DendriteCore

/// Which topics get questions, on a made-up syllabus: `a1`, `a2` and `a3` in one category and `b1` in the next.
@Suite struct TopUpPlanTests {
    private let syllabus = try! Syllabus(Data("""
        {"schema_version": 1, "sections": [{"id": "S"}], "edges": [],
         "categories": [{"id": "1A", "section": "S", "name": "A"}, {"id": "1B", "section": "S", "name": "B"}],
         "topics": [{"id": "a1", "name": "First", "category": "1A", "parent": "1A", "disciplines": []},
                    {"id": "a1.x", "name": "Part of first", "category": "1A", "parent": "a1", "disciplines": []},
                    {"id": "a2", "name": "Second", "category": "1A", "parent": "1A", "disciplines": []},
                    {"id": "a3", "name": "Third", "category": "1A", "parent": "1A", "disciplines": []},
                    {"id": "b1", "name": "Fourth", "category": "1B", "parent": "1B", "disciplines": []}]}
        """.utf8))

    /// `counts` gives each topic's questions, with IDs such as `a1-0`. Their key is `a`.
    private func record(_ counts: [String: Int]) -> BankSnapshot {
        BankSnapshot(questions: counts.flatMap { topic, count in (0..<count).map { sum("\(topic)-\($0)", topic: topic) } })
    }

    private func use(_ id: String, answer option: String? = "a", hinted: Bool = false, _ at: StudyMoment) -> QuestionUse {
        QuestionUse(sessionID: "s-\(id)", questionID: id, wasHinted: hinted, optionID: option, used: at)
    }

    private func plan(_ record: BankSnapshot, lessons: [(topicID: String, at: StudyMoment)] = [], now: StudyMoment = noon(10)) -> TopUpPlan {
        TopUpPlan(bank: QuestionBank(record), syllabus: syllabus, lessons: lessons, now: now)
    }

    @Test func untouchedTopicsGetNothing() {
        let plan = plan(record(["a1": 5, "a2": 5]))
        #expect(plan.reasons.isEmpty && plan.topicIDs.isEmpty)
    }

    @Test func eachReasonIsFound() {
        var bank = record(["a1": 5, "a2": 5, "a3": 5, "b1": 5])
        bank.uses = [use("a1-0", noon(9))]
        #expect(plan(bank).reasons == ["a1": .justUsed, "a2": .next])
        #expect(plan(bank, lessons: [("a3", noon(8))]).reasons == ["a1": .justUsed, "a2": .next, "a3": .comingUp])
        // The last topic of a category is not followed by the next category.
        #expect(plan(bank, lessons: [("a3", noon(10))]).reasons == ["a1": .justUsed, "a3": .comingUp])
        bank.uses += [use("a1-1", answer: "b", noon(9)), use("a1-2", hinted: true, noon(9))]
        #expect(plan(bank).reasons["a1"] == .weak, "one of three right without help")
        #expect(plan(bank, lessons: [("a1", noon(9))]).reasons["a1"] == .comingUp)
    }

    /// Only the first answer to a question says anything about the topic.
    @Test func reviewsAndSeenQuestionsDoNotMakeATopicWeak() {
        var bank = record(["a1": 5])
        bank.uses = [use("a1-0", answer: "b", noon(8)), use("a1-1", answer: nil, noon(8))]
        bank.uses += (0..<3).map { QuestionUse(sessionID: "again\($0)", questionID: "a1-0", optionID: "b", used: noon(9)) }
        #expect(plan(bank).reasons["a1"] == .justUsed)
        bank.uses = [use("a1-1", answer: nil, noon(9))]
        #expect(plan(bank).reasons.isEmpty)
    }

    @Test func useAndLessonsCountForAWeekAndWeaknessStays() {
        var bank = record(["a1": 5, "a2": 5])
        bank.uses = [use("a1-0", noon(3))]
        #expect(plan(bank, lessons: [("a2", noon(3))]).reasons == ["a1": .justUsed, "a2": .comingUp, "a3": .next])
        bank.uses = [use("a1-0", noon(2))]
        #expect(plan(bank, lessons: [("a2", noon(2))]).reasons.isEmpty)
        bank.uses = (0..<3).map { use("a1-\($0)", answer: "b", noon(1)) }
        #expect(plan(bank).reasons == ["a1": .weak])
    }

    @Test func aTopicStopsAtFifteenUntilItRunsLow() {
        for (count, used, isDue) in [(5, 1, true), (10, 1, true), (11, 1, false), (15, 10, false), (15, 11, true), (20, 15, false), (20, 16, true)] {
            var bank = record(["a3": count])
            bank.uses = (0..<used).map { use("a3-\($0)", noon(9)) }
            #expect(plan(bank).topicIDs == (isDue ? ["a3"] : []), "\(count) questions, \(used) used")
        }
        // Hidden questions leave room for others.
        var bank = record(["a3": 11])
        bank.uses = [use("a3-0", noon(9))]
        bank.flags["a3-5"] = noon(9)
        #expect(plan(bank).topicIDs == ["a3"])
    }

    @Test func runningLowComesFirstThenTheReason() {
        var bank = record(["a1": 10, "a2": 5, "a3": 10, "b1": 10])
        bank.uses = [use("a2-0", noon(9)), use("b1-0", noon(9))] + (0..<3).map { use("a1-\($0)", answer: "b", noon(1)) }
        let plan = plan(bank, lessons: [("a3", noon(8))])
        #expect(plan.topicIDs == ["a2", "a3", "a1", "b1"])
    }

    @Test func loggedLessonsFindTheirTopic() {
        #expect(syllabus.broadTopic(of: "a1.x")?.id == "a1" && syllabus.broadTopic(of: "a2")?.id == "a2")
        #expect(syllabus.broadTopic(of: "user.1", names: ["Something", " part of  FIRST "])?.id == "a1")
        #expect(syllabus.broadTopic(of: "user.1", names: ["Something"]) == nil)
    }
}

/// The limits, against a clock that can be changed.
@Suite struct TopUpRecordTests {
    private static let start: Int64 = 1_798_000_000_000
    private func at(_ hours: Double) -> StudyMoment {
        StudyMoment(Date(timeIntervalSince1970: Double(Self.start) / 1000 + hours * 3600), in: .gmt)
    }

    private func full(_ hours: Double = 0) -> TopUpRecord {
        var record = TopUpRecord(isOn: true)
        for n in 0..<4 { record.start("b\(n)", at(hours)); record.finish("b\(n)", added: 5) }
        return record
    }

    /// Sets the clock to each time in turn, as the app does when something happens.
    private func canStart(_ record: TopUpRecord, _ hours: Double...) -> [Bool] {
        var record = record
        return hours.map { record.settle(at($0)); return record.canStart(at($0)) }
    }

    @Test func fourBatchesInAnyTwentyFourHours() {
        var record = TopUpRecord(isOn: true)
        for hour in [0, 10, 11, 23.0] {
            #expect(record.canStart(at(hour)))
            record.start("\(hour)", at(hour))
            record.finish("\(hour)", added: 5)
        }
        #expect(!record.canStart(at(23.9)) && record.added(at(23.9)) == 20)
        #expect(record.canStart(at(24)) && record.count(at(24)) == 3 && record.added(at(24)) == 15)
        record.start("later", at(24))
        #expect(!record.canStart(at(33)) && record.canStart(at(34)))
    }

    @Test func changingTheClockNeverFreesABatch() {
        #expect(canStart(full(), -24, 0.1, 23, 24) == [false, false, false, true], "back a day, then right again")
        #expect(canStart(full(), -1000, -999, -977, 0.2) == [false, false, false, false])
        #expect(canStart(full(), -24, -48, -25) == [false, false, false], "back twice")
        // Forward cannot be told from time passing, but going back counts the old ones again.
        #expect(canStart(full(), 25, 1) == [true, false])
    }

    /// The clock was years ahead during the batches. Once it is right, a day is enough, and they do not count a second time.
    @Test func aWrongClockCannotStopItForGood() {
        #expect(canStart(full(80_000), 0, 23, 24, 25) == [false, false, true, true])
        #expect(canStart(full(48), 0, 24, 48, 49) == [false, true, true, true])
        var record = TopUpRecord(isOn: true)
        record.pause(for: .usageLimit, at(80_000))
        record.fail("t", at(80_000))
        record.settle(at(0))
        #expect(record.pause(at(0)) == .usageLimit && record.hasFailed("t", at(0)))
        record.settle(at(24))
        #expect(record.pause(at(24)) == nil && !record.hasFailed("t", at(24)) && record.canStart(at(24)))
    }

    @Test func pausesLastADayAcrossClockChanges() {
        var record = TopUpRecord(isOn: true)
        record.pause(for: .usageLimit, at(0))
        #expect(canStart(record, 23.9, -24, 0.1, 24) == [false, false, false, true])
    }

    @Test func resultsBelongToTheirOwnBatch() {
        var record = full()
        record.giveBack("unknown")
        record.finish("unknown", added: 5)
        #expect(record.count(at(1)) == 4 && record.added(at(1)) == 20)
        record.giveBack("b1")
        record.giveBack("b1")
        #expect(record.count(at(1)) == 3)
    }

    @Test func aBatchThatStoppedEarlyHoldsTheNextForAnHour() {
        var record = TopUpRecord(isOn: true)
        record.start("a", at(0))
        #expect(canStart(record, 0.9, -5, 1) == [false, false, true])
        record.finish("a")
        #expect(record.canStart(at(0)))
    }

    /// How much was used is unknown, so it counts as full for a day from when it was found.
    @Test func anUnreadableRecordIsFullForADay() {
        var record = TopUpRecord.unreadable
        #expect(!record.isOn)
        record.isOn = true
        #expect(canStart(record, 0, 23.9, -5, 24) == [false, false, false, true])
    }

    /// A newer version may have added something. The switch and the limit are still read.
    @Test func unknownFieldsAreIgnored() throws {
        let text = String(decoding: try JSONEncoder().encode(full()), as: UTF8.self)
        let newer = text.replacing("{", with: #"{"later": {"x": 1}, "#, maxReplacements: 1)
        #expect(try JSONDecoder().decode(TopUpRecord.self, from: Data(newer.utf8)) == full())
    }

    /// Numbers that only a damaged file holds neither crash nor remove the limit.
    @Test func impossibleTimesCountFromNow() throws {
        let text = String(decoding: try JSONEncoder().encode(full()), as: UTF8.self)
        for bad in [Int64.min, -1, .max] {
            let damaged = text.replacing("\(Self.start)", with: "\(bad)")
            #expect(damaged != text)
            let record = try JSONDecoder().decode(TopUpRecord.self, from: Data(damaged.utf8))
            #expect(canStart(record, 0, 23, 24) == [false, false, true], "\(bad)")
        }
    }
}

@Suite struct GeneratedQuestionStoreTests {
    @Test(arguments: StoreContractTests.Kind.allCases) func aBatchIsAddedWholeOrNotAtAll(_ kind: StoreContractTests.Kind) throws {
        try StoreContractTests().withStore(kind) { store in
            try fillBank(store)
            let before = try store.bank()
            let added = try store.addGeneratedQuestions([sum("g1").content, sum("g2").content], topicID: "t")
            var bank = try store.bank()
            #expect(added.map(\.origin) == [.generated, .generated] && bank.questions == before.questions + added)
            #expect(bank.uses == before.uses && bank.flags == before.flags && bank.sessions == before.sessions)

            // One bad question, or one that exists, stops the whole batch.
            let blank = SessionQuestion(id: "g4", subtopic: "S", prompt: " ", options: [], keyID: "a", hint: "h", explanation: "e", sources: [])
            #expect(throws: StudyStoreError.corruptRecord("g4")) { try store.addGeneratedQuestions([sum("g3").content, blank], topicID: "t") }
            #expect(throws: StudyStoreError.duplicateID("q1")) { try store.addGeneratedQuestions([sum("g3").content, sum("q1").content], topicID: "t") }
            #expect(throws: StudyStoreError.duplicateID("g3")) { try store.addGeneratedQuestions([sum("g3").content, sum("g3").content], topicID: "t") }
            #expect(try store.bank() == bank)

            // A new set of shipped questions leaves them alone.
            try store.saveStarterQuestions([sum("q1")])
            bank = try store.bank()
            #expect(QuestionBank(bank).questions.map(\.id) == ["q1", "g1", "g2"])
        }
    }
}
