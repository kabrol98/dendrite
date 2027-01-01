import Foundation
import GRDB
import Testing
@testable import DendriteCore
@testable import DendriteStoreSQLite

private let curriculum = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../../curriculum").standardized

/// The same order each run.
private struct Dice: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return state ^ (state >> 31)
    }
}

@Suite struct TimedSectionTests {
    private static let shipped: (syllabus: Syllabus, passages: [Passage], questions: [BankQuestion]) = {
        func files(_ folder: String) throws -> [Data] {
            try FileManager.default.contentsOfDirectory(at: curriculum.appending(path: folder), includingPropertiesForKeys: nil)
                .filter { $0.pathExtension == "json" }.sorted { $0.lastPathComponent < $1.lastPathComponent }.map { try Data(contentsOf: $0) }
        }
        let syllabus = try! Syllabus(Data(contentsOf: curriculum.appending(path: "syllabus.json")))
        return (syllabus, try! Passages(syllabus: syllabus, files: files("passages"), checkingWording: false).passages,
                try! StarterQuestions(syllabus: syllabus, files: files("questions"), checkingWording: false).questions)
    }()

    private func pool(_ section: ExamSection, _ record: PassageRecord = PassageRecord(), bank: BankSnapshot? = nil) -> SectionPool {
        SectionPool(section, passages: Self.shipped.passages, record: record, bank: QuestionBank(bank ?? BankSnapshot(questions: Self.shipped.questions)), syllabus: Self.shipped.syllabus)
    }

    // MARK: Making a section

    @Test func whatIsSetAsideIsNotTaken() {
        let bank = QuestionBank(BankSnapshot(questions: Self.shipped.questions)), all = pool(.bioBiochem).questions.map(\.id)
        let left = SectionPool(.bioBiochem, passages: Self.shipped.passages, record: PassageRecord(), bank: bank, syllabus: Self.shipped.syllabus, taken: [all[0], all[1]])
        #expect(left.questions.map(\.id) == Array(all.dropFirst(2)))
    }

    /// On everything that ships, until nothing is left.
    @Test(arguments: [ExamSection.bioBiochem, .chemPhys, .psychSoc], SectionLength.allCases) func everySectionHasItsExactNumberAndNothingTwice(_ section: ExamSection, _ length: SectionLength) throws {
        var record = PassageRecord(), dice = Dice(state: 7), seen: Set<String> = [], made = 0
        let promised = pool(section).left(length)
        let sections = Dictionary(uniqueKeysWithValues: Self.shipped.syllabus.categories.map { ($0.id, $0.section) })
        let topics = Dictionary(uniqueKeysWithValues: Self.shipped.syllabus.topics.map { ($0.id, sections[$0.categoryID]) })
        let topicOf = Dictionary(uniqueKeysWithValues: Self.shipped.questions.map { ($0.id, $0.topicID) })
        while let ids = pool(section, record).section(length, using: &dice) {
            let passages = ids.compactMap(Passage.id(ofQuestion:)), singles = ids.filter { Passage.id(ofQuestion: $0) == nil }
            #expect(ids.count == length.questions && Set(ids).count == ids.count && seen.isDisjoint(with: ids))
            #expect(Set(passages).count == length.passages && passages.allSatisfy { $0.hasPrefix(section.rawValue.lowercased()) })
            #expect(singles.allSatisfy { topics[topicOf[$0]!] == section.rawValue } && abs(singles.count - length.singles) <= (length == .full ? 4 : 2), "\(singles.count) single questions")
            #expect(Set(singles.map { topicOf[$0]! }).count == singles.count, "one on each topic")
            // A passage's questions are all there, together and in order.
            for id in Set(passages) {
                let own = try #require(Self.shipped.passages.first { $0.id == id }).questions.map(\.id), first = try #require(ids.firstIndex(of: own[0]))
                #expect(Array(ids[first..<(first + own.count)]) == own)
            }
            seen.formUnion(ids)
            made += 1
            let session = PassageSession(id: "t\(made)", kind: .timed, section: section.rawValue, started: noon(1))
            record.save(session, uses: session.reserve([], questionIDs: ids))
            #expect(pool(section, record).left(length) == max(0, promised - made), "the number left is true")
        }
        #expect(made == promised && made == pool(section).passages.count / length.passages)
    }

    /// With few single questions left, the number promised is the most the passages allow, and it goes down by one each time.
    @Test(arguments: [ExamSection.bioBiochem, .chemPhys, .psychSoc], SectionLength.allCases) func theNumberLeftHoldsWithFewSingleQuestions(_ section: ExamSection, _ length: SectionLength) throws {
        let all = pool(section), counts = all.passages.map(\.questions.count).sorted(by: >)
        for available in 0...60 {
            let bank = BankSnapshot(questions: Array(all.questions.prefix(available)))
            // Sections made of the longest passages need the fewest single questions.
            let most = (1...(counts.count / length.passages)).last { $0 * length.questions - counts.prefix($0 * length.passages).reduce(0, +) <= available } ?? 0
            var record = PassageRecord(), dice = Dice(state: UInt64(available)), left = pool(section, bank: bank).left(length)
            #expect(left == most, "\(available) single questions")
            while left > 0 {
                let ids = try #require(pool(section, record, bank: bank).section(length, using: &dice), "\(available) single questions, \(left) left")
                #expect(ids.count == length.questions && Set(ids).count == ids.count)
                let session = PassageSession(id: "t\(left)", kind: .timed, section: section.rawValue, started: noon(1))
                record.save(session, uses: session.reserve([], questionIDs: ids))
                left -= 1
                #expect(pool(section, record, bank: bank).left(length) == left, "\(available) single questions")
            }
            #expect(pool(section, record, bank: bank).section(length, using: &dice) == nil)
        }
    }

    @Test func aSectionStartsAndEndsSensibly() throws {
        var dice = Dice(state: 1)
        let ids = try #require(pool(.chemPhys).section(.full, using: &dice))
        let kinds = ids.map { Passage.id(ofQuestion: $0) != nil }
        #expect(kinds.first == true && kinds.last == false)
        #expect(zip(kinds, kinds.dropFirst()).count { $0 && !$1 } == 4, "single questions come in four groups")
    }

    @Test func itSaysWhenThereIsNotEnough() throws {
        let all = Self.shipped.passages.filter { $0.section == "BB" }
        func used(leaving left: Int) -> PassageRecord {
            let session = PassageSession(id: "p", kind: .practice, section: "BB", started: noon(1))
            return PassageRecord(sessions: [session], uses: session.reserve(Array(all.dropLast(left))))
        }
        var dice = Dice(state: 3)
        #expect(pool(.bioBiochem, used(leaving: 10)).left(.full) == 1)
        #expect(pool(.bioBiochem, used(leaving: 9)).left(.full) == 0 && pool(.bioBiochem, used(leaving: 9)).section(.full, using: &dice) == nil)
        #expect(pool(.bioBiochem, used(leaving: 9)).left(.half) == 1 && pool(.bioBiochem, used(leaving: 9)).section(.half, using: &dice)?.count == 30)
        #expect(pool(.bioBiochem, used(leaving: 4)).left(.half) == 0 && pool(.bioBiochem, used(leaving: 4)).section(.half, using: &dice) == nil)
        // Passages, but almost no single questions.
        let few = BankSnapshot(questions: Array(Self.shipped.questions.filter { $0.topicID == "enzymes" }.prefix(2)))
        #expect(pool(.bioBiochem, bank: few).left(.full) == 0 && pool(.bioBiochem, bank: few).section(.full, using: &dice) == nil)
        #expect(pool(.bioBiochem, bank: BankSnapshot()).passages.count == all.count)
    }

    @Test func nothingShownAnsweredOrHiddenIsTaken() throws {
        let questions = Self.shipped.questions.filter { $0.topicID == "enzymes" }
        var bank = BankSnapshot(questions: questions, flags: [questions[0].id: noon(1)])
        bank.uses = [QuestionUse(sessionID: "s", questionID: questions[1].id, used: noon(1)), QuestionUse(sessionID: "s", questionID: questions[2].id, optionID: "a", used: noon(1))]
        bank.unreadableUses = ["s": [questions[3].id]]
        let passage = try #require(Self.shipped.passages.first { $0.section == "BB" })
        bank.flags[passage.questions[1].id] = noon(1)
        let pool = pool(.bioBiochem, bank: bank)
        #expect(Set(pool.questions.map(\.id)) == Set(questions.dropFirst(4).map(\.id)) && !pool.passages.contains { $0.id == passage.id } && pool.passages.count == Self.shipped.passages.count { $0.section == "BB" } - 1)
    }

    // MARK: The clock

    @Test func theClockIgnoresTheDateUntilARestart() {
        let start = ClockReading(boot: "a", uptime: 100, wall: 1_000_000), clock = SectionClock(start, elapsed: 5_000)
        #expect(clock.elapsed(at: ClockReading(boot: "a", uptime: 160, wall: -9_000_000)) == 65_000)
        #expect(clock.elapsed(at: ClockReading(boot: "a", uptime: 160, wall: .max)) == 65_000)
        // After a restart only the date is left to go by.
        #expect(clock.elapsed(at: ClockReading(boot: "b", uptime: 3, wall: 1_030_000)) == 35_000)
        #expect(clock.elapsed(at: ClockReading(boot: "b", uptime: 3, wall: 900_000)) == 5_000, "set back, it adds nothing")
        #expect(SectionClock(ClockReading(boot: "", uptime: 0, wall: .min), elapsed: 0).elapsed(at: ClockReading(boot: "b", uptime: 0, wall: .max)) >= 0, "damaged numbers don't crash")
    }

    @Test func thisMachinesClockRuns() {
        let first = ClockReading.current(at: noon(1)), second = ClockReading.current(at: noon(1))
        #expect(!first.boot.isEmpty && first.boot == second.boot && first.uptime > 0 && second.uptime >= first.uptime && first.wall == noon(1).millisecondsSince1970)
    }

    // MARK: Saving

    @Test(arguments: StoreContractTests.Kind.allCases) func anAnswerItsMarkAndTheClockAreSavedTogether(_ kind: StoreContractTests.Kind) throws {
        try StoreContractTests().withStore(kind) { store in
            var session = PassageSession(id: "t", kind: .timed, section: "BB", limitMilliseconds: 5_700_000, started: noon(1))
            try store.startPassages(session, reserving: session.reserve([], questionIDs: ["one", "two"]))
            session.activeMilliseconds = 4_000
            var mark = PassageMark(sessionID: "t", questionID: "one", milliseconds: 4_000, isFlagged: true)
            try store.saveTimed(session, use: QuestionUse(sessionID: "t", questionID: "one", optionID: "b", used: noon(1, 1)), mark: mark, with: SettingChange(key: "timed.place", value: Data("x".utf8)))
            var record = try store.passages()
            #expect(record.marks == [mark] && record.sessions == [session] && record.uses.map(\.optionID) == ["b", nil] && record.uses.map(\.questionID) == ["one", "two"])
            #expect(try store.setting("timed.place") == Data("x".utf8))
            (mark.reason, mark.isFlagged) = (.misread, false)
            session.ended = noon(1, 2)
            try store.saveTimed(session, use: nil, mark: mark, with: SettingChange(key: "timed.place", value: nil))
            record = try store.passages()
            #expect(record.marks == [mark] && record.sessions == [session] && record.heldQuestionIDs.isEmpty && record.unreadable == 0)
            #expect(try store.setting("timed.place") == nil)
            try store.deleteAll()
            #expect(try store.passages() == PassageRecord())
        }
    }

    @Test func aDatabaseWithOnlyVersion9GetsVersion10() throws {
        let file = try TemporaryDatabase()
        do {
            let old = try DatabaseQueue(path: file.path)
            try Schema.migrator.migrate(old, upTo: Schema.v9)
            try old.write {
                try $0.execute(sql: """
                    INSERT INTO passage_sessions (id, kind, section, active_ms, started_ms, started_zone, started_day) VALUES ('p', 'practice', 'BB', 0, 1796144400000, 'America/New_York', '2026-12-01');
                    INSERT INTO passage_uses (session_id, passage_id, question_id, was_hinted, option_id, used_ms, used_zone, used_day) VALUES ('p', 'bb.p.sums', 'bb.p.sums.q1', 0, 'a', 1796144400000, 'America/New_York', '2026-12-01');
                    """)
                #expect(try !$0.tableExists("passage_marks"))
            }
            try old.close()
        }
        let store = try SQLiteStudyStore(path: file.path), record = try store.passages()
        #expect(record.sessions.map(\.id) == ["p"] && record.uses.map(\.optionID) == ["a"] && record.marks.isEmpty && record.unreadable == 0)
        let mark = PassageMark(sessionID: "p", questionID: "bb.p.sums.q1", milliseconds: 1)
        try store.saveTimed(record.sessions[0], use: nil, mark: mark, with: nil)
        #expect(try store.passages().marks == [mark])
    }

    @Test(arguments: ["reason = 'bored'", "active_ms = -1", "active_ms = 'long'", "is_flagged = 7"]) func aMarkThatCannotBeReadIsKeptAndCounted(_ change: String) throws {
        let file = try TemporaryDatabase(), store = try SQLiteStudyStore(path: file.path)
        let session = PassageSession(id: "t", kind: .timed, section: "BB", started: noon(1))
        try store.saveTimed(session, use: nil, mark: PassageMark(sessionID: "t", questionID: "one"), with: nil)
        try store.database.write { try $0.execute(sql: "UPDATE passage_marks SET \(change)") }
        let record = try store.passages()
        #expect(record.marks.isEmpty && record.unreadable == 1 && record.sessions == [session])
    }
}
