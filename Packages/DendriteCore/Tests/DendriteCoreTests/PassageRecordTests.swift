@testable import DendriteStoreSQLite
import Foundation
import GRDB
import Testing
@testable import DendriteCore

private let q = (1...4).map { "bb.p.sums.q\($0)" }

/// A made-up passage whose keys are all `a`.
private func passage(_ name: String = "sums", section: String = "BB", topic: String = "enzymes") -> Passage {
    let id = "\(section.lowercased()).p.\(name)"
    return Passage(id: id, section: section, title: name, blocks: [.text("Made up.")], questions: (1...4).map {
        Passage.Question(topicID: topic, needsPassage: true, content: sum("\(id).q\($0)", topic: topic).content)
    })
}

private func use(_ session: String, _ question: String, _ option: String?, hinted: Bool = false, _ at: StudyMoment) -> QuestionUse {
    QuestionUse(sessionID: session, questionID: question, wasHinted: hinted, optionID: option, used: at)
}

private func use(_ session: String, _ question: String, _ at: StudyMoment) -> QuestionUse { use(session, question, nil, at) }

/// A finished passage session with a right and a wrong answer, one question left and one hidden, and the miss returning in an ordinary one.
func fillPassages(_ store: some StudyStore) throws {
    var first = PassageSession(id: "p1", kind: .practice, section: "BB", started: noon(4))
    try store.startPassages(first, reserving: first.reserve([passage()]))
    try store.savePassages(first, use: use("p1", q[0], "a", noon(4, 1)), hiding: nil)
    first.ended = noon(4, 3)
    try store.savePassages(first, use: use("p1", q[1], "b", noon(4, 2)), hiding: (q[2], noon(4, 3)))
    try store.saveTimed(first, use: nil, mark: PassageMark(sessionID: "p1", questionID: q[1], milliseconds: 1_500, isFlagged: true, reason: .misread), with: nil)
    try store.saveSession(session("r1", .five, at: noon(5)), use: use("r1", q[1], noon(5, 1)))
}

@Suite struct PassageRecordTests {
    @Test(arguments: StoreContractTests.Kind.allCases) func everythingRoundTrips(_ kind: StoreContractTests.Kind) throws {
        try StoreContractTests().withStore(kind) { store in
            #expect(try store.passages() == PassageRecord())
            try fillPassages(store)
            let record = try store.passages()
            #expect(record.sessions.map(\.ended) == [noon(4, 3)] && record.sessions[0].kind == .practice && record.sessions[0].limitMilliseconds == nil)
            #expect(record.uses(in: "p1").map(\.questionID) == q && record.uses(in: "p1").map(\.optionID) == ["a", "b", nil, nil])
            #expect(record.uses.last == use("r1", q[1], noon(5, 1)) && record.flags == [q[2]: noon(4, 3)])
            #expect(try store.bank().uses.isEmpty && store.bank().flags.isEmpty && store.bank().sessions.count == 1)
            #expect(throws: StudyStoreError.duplicateID("p1")) { try store.startPassages(record.sessions[0], reserving: []) }
            try store.setFlag(q[2], nil)
            #expect(try store.passages().flags.isEmpty)
            try store.deleteAll()
            #expect(try store.passages() == PassageRecord())
        }
    }

    /// What timed sections need: nothing seen before, and nothing saved if that fails.
    @Test(arguments: StoreContractTests.Kind.allCases) func aSessionStartedWithAPassageQuestionKeepsItWithThePassages(_ kind: StoreContractTests.Kind) throws {
        try StoreContractTests().withStore(kind) { store in
            try store.startSession(session("s", .five, at: noon(5)), uses: [use("s", q[1], noon(5))])
            #expect(try store.passages().uses == [use("s", q[1], noon(5))] && store.bank().uses.isEmpty && store.bank().sessions.map(\.id) == ["s"])
        }
    }

    @Test(arguments: StoreContractTests.Kind.allCases) func aTimedSectionNeverRepeatsAQuestion(_ kind: StoreContractTests.Kind) throws {
        try StoreContractTests().withStore(kind) { store in
            try fillPassages(store)
            let all = [passage(), passage("more"), passage("cells"), passage("acids", section: "CP")]
            #expect(try store.passages().unused(all, section: "BB").map(\.id) == ["bb.p.more", "bb.p.cells"])
            let timed = PassageSession(id: "t1", kind: .timed, section: "BB", limitMilliseconds: 60_000, started: noon(6))
            let before = try store.passages()
            #expect(throws: StudyStoreError.questionInUse(q[0])) { try store.startPassages(timed, reserving: timed.reserve([all[1], all[0]])) }
            #expect(try store.passages() == before)
            try store.startPassages(timed, reserving: timed.reserve([all[1]], questionIDs: ["1a.q.alone"]))
            let record = try store.passages()
            #expect(record.unused(all).map(\.id) == ["bb.p.cells", "cp.p.acids"] && record.usedQuestionIDs.contains("1a.q.alone"))
            #expect(record.sessions.last == timed)
        }
    }

    /// Nor one she answered or took a hint on in an ordinary session. Only seeing it is no use of it.
    @Test(arguments: StoreContractTests.Kind.allCases) func aTimedSectionNeverTakesAnAnsweredQuestion(_ kind: StoreContractTests.Kind) throws {
        try StoreContractTests().withStore(kind) { store in
            try store.saveStarterQuestions(["a", "b", "c"].map { sum($0, topic: "enzymes") })
            try store.saveSession(session("s1", .five, at: noon(4)), use: use("s1", "a", "b", noon(4)))
            try store.saveSession(session("s1", .five, at: noon(4)), use: use("s1", "b", nil, hinted: true, noon(4)))
            try store.saveSession(session("s1", .five, at: noon(4)), use: use("s1", "c", noon(4)))
            let timed = PassageSession(id: "t1", kind: .timed, section: "BB", limitMilliseconds: 60_000, started: noon(6))
            for id in ["a", "b"] {
                #expect(throws: StudyStoreError.questionInUse(id)) { try store.startPassages(timed, reserving: timed.reserve([], questionIDs: ["c", id])) }
                #expect(try store.passages() == PassageRecord())
            }
            try store.startPassages(timed, reserving: timed.reserve([], questionIDs: ["c"]))
            #expect(try store.passages().heldQuestionIDs == ["c"])
        }
    }

    @Test func aQuestionWaitingInATimedSectionIsNotOfferedElsewhere() {
        let own = BankSnapshot(questions: ["a", "b"].map { sum($0, topic: "enzymes") })
        var record = PassageRecord(sessions: [PassageSession(id: "t1", kind: .timed, section: "BB", started: noon(4))], uses: [use("t1", "a", "b", noon(4, 1))])
        let held = bank(record, own), practice = session("s1", topic: "enzymes", .five, at: noon(5))
        #expect(held.standing("enzymes", at: noon(5)) == .init(unused: 1) && held.reviews(at: noon(20)).isEmpty && held.next(in: practice, at: noon(5)) == .question(held.question("b")!))
        #expect(held.unsettled.map(\.id) == ["b"])
        // Once the section has ended, the miss comes back.
        record.sessions[0].ended = noon(4, 2)
        #expect(record.heldQuestionIDs.isEmpty && bank(record, own).reviews(at: noon(5)).map(\.question.id) == ["a"])
    }

    /// A damaged or newer row can't say whether the section has ended, so its answers count for nothing and its questions stay with it.
    @Test(arguments: ["active_ms = -1", "kind = 'exam'", "ended_ms = 5", "started_day = ''"]) func aSectionThatCannotBeReadKeepsItsQuestions(_ damage: String) throws {
        let folder = try TemporaryDatabase(), store = try SQLiteStudyStore(path: folder.path)
        try store.saveStarterQuestions(["a", "b", "c"].map { sum($0, topic: "enzymes") })
        let timed = PassageSession(id: "t", kind: .timed, section: "BB", started: noon(4))
        try store.startPassages(timed, reserving: timed.reserve([passage()], questionIDs: ["a", "b"]))
        try store.savePassages(timed, use: use("t", "a", "b", noon(4, 1)), hiding: nil)
        try store.savePassages(timed, use: use("t", q[0], "b", noon(4, 1)), hiding: nil)
        try store.database.write { try $0.execute(sql: "UPDATE passage_sessions SET \(damage)") }
        let record = try store.passages(), bank = QuestionBank(try store.bank().including([passage()], record))
        #expect(record.sessions.isEmpty && record.unreadable == 1 && record.heldQuestionIDs == Set(q + ["a", "b"]) && record.timedQuestionIDs == record.heldQuestionIDs)
        #expect(bank.record.uses.isEmpty && bank.reviews(at: noon(9)).isEmpty && bank.unused.map(\.id) == ["c"] && bank.used { _ in true }.isEmpty)
    }

    /// One passage at a time counts as it goes, so its answers do even then.
    @Test func aPassageThatCannotBeReadStillCounts() throws {
        let folder = try TemporaryDatabase(), store = try SQLiteStudyStore(path: folder.path), practice = PassageSession(id: "p", kind: .practice, section: "BB", started: noon(4))
        try store.startPassages(practice, reserving: practice.reserve([passage()]))
        try store.savePassages(practice, use: use("p", q[0], "b", noon(4, 1)), hiding: nil)
        try store.database.write { try $0.execute(sql: "UPDATE passage_sessions SET active_ms = -1") }
        let record = try store.passages()
        #expect(record.unreadable == 1 && record.heldQuestionIDs.isEmpty && bank(record).reviews(at: noon(5)).map(\.question.id) == [q[0]])
    }

    /// She may have seen it, so it isn't new any more, but there is no answer to bring it back for either.
    @Test func aTimedQuestionWithoutAnAnswerIsNotNewAfterwards() {
        let own = BankSnapshot(questions: ["a", "b", "c"].map { sum($0, topic: "enzymes") })
        var record = PassageRecord(
            sessions: [PassageSession(id: "t1", kind: .timed, section: "BB", started: noon(4), ended: noon(4, 9))], uses: [use("t1", "a", noon(4)), use("t1", "b", "b", noon(4, 1))])
        record.unreadableUses = ["t1": ["c"]]
        let bank = bank(record, own), practice = session("s1", topic: "enzymes", .five, at: noon(4, 20))
        #expect(bank.standing("enzymes", at: noon(4, 20)) == .init(waiting: 1) && bank.next(in: practice, at: noon(4, 20)) == .nothingLeft)
        #expect(bank.reviews(at: noon(30)).map(\.question.id) == ["b"] && bank.record.uses.map(\.questionID) == ["b"])
        #expect(bank.unsettled.map(\.id) == ["b"] && bank.unused.isEmpty)
    }

    /// The iPad's date was moved back between the section and the review.
    @Test func aReviewSettlesATimedMissWhateverTheDateSaid() {
        let own = BankSnapshot(questions: [sum("a", topic: "enzymes")], uses: [use("s1", "a", "a", noon(2))])
        let record = PassageRecord(
            sessions: [PassageSession(id: "t1", kind: .timed, section: "BB", started: noon(4), ended: noon(4, 9))],
            uses: [use("t1", "a", "b", noon(4, 1)), use("t1", q[0], "b", noon(4, 2)), use("s1", q[0], "a", noon(2, 1))])
        let bank = bank(record, own)
        #expect(bank.reviews(at: noon(20)).isEmpty && bank.record.uses.map(\.sessionID) == ["t1", "s1", "t1", "s1"])
        #expect(bank.record.uses.filter { $0.sessionID == "t1" }.allSatisfy(bank.isNew))
    }

    /// A passage opened on day 4 and left open, with the same question missed there after it was settled elsewhere.
    @Test func theLatestAnswerCountsNotTheLatestStart() {
        var record = PassageRecord(
            sessions: [PassageSession(id: "p1", kind: .practice, section: "BB", started: noon(1)), PassageSession(id: "p2", kind: .practice, section: "BB", started: noon(4))],
            uses: [use("p1", q[0], "b", noon(1)), use("p2", q[0], "b", noon(7)), use("s1", q[0], "a", noon(5))])
        #expect(bank(record).reviews(at: noon(8)).map(\.last.sessionID) == ["p2"])
        record.uses[1].used = noon(4)
        #expect(bank(record).reviews(at: noon(8)).isEmpty, "the right answer came last")
        // Two passages, answered in the other order.
        record.uses = [use("p1", q[0], "b", noon(6)), use("p2", q[0], "a", noon(5))]
        #expect(bank(record).reviews(at: noon(8)).map(\.last.sessionID) == ["p1"])
    }

    @Test func aQuestionsIDNamesItsPassage() {
        #expect(Passage.id(ofQuestion: "bb.p.sums.q1") == "bb.p.sums")
        for id in ["1a.q.sum", "bb.p.sums", "bb.p.sums.x1", "bb.p.sums.q", "bb.p.a.b.q1", "", UUID().uuidString] { #expect(Passage.id(ofQuestion: id) == nil, "\(id)") }
    }

    // MARK: In the question bank

    private func bank(_ record: PassageRecord, _ own: BankSnapshot = BankSnapshot()) -> QuestionBank { QuestionBank(own.including([passage()], record)) }

    private func answered(_ option: String?, hinted: Bool = false, kind: PassageSession.Kind = .practice, ended: StudyMoment? = noon(4, 9)) -> PassageRecord {
        PassageRecord(
            sessions: [PassageSession(id: "p1", kind: kind, section: "BB", started: noon(4), ended: ended)],
            uses: [use("p1", q[0], option, hinted: hinted, noon(4, 1)), use("p1", q[1], noon(4))])
    }

    @Test func aMissReturnsTheNextDayAndARightAnswerNever() {
        for (record, returns) in [(answered("b"), true), (answered("a", hinted: true), true), (answered(nil, hinted: true), true), (answered("a"), false), (answered(nil), false)] {
            let bank = bank(record)
            #expect(bank.reviews(at: noon(4, 30)).map(\.daysAway) == (returns ? [1] : []))
            #expect(bank.reviews(at: noon(5)).map(\.question.id) == (returns ? [q[0]] : []))
            // Even after the week when a standalone question would have its check.
            #expect(bank.reviews(at: noon(14)).count == (returns ? 1 : 0))
            #expect(bank.standing("enzymes", at: noon(5)).unused == 0 && bank.counts.isEmpty, "the other questions are not offered without their passage")
        }
    }

    @Test func aReturningQuestionIsSettledInAnOrdinarySession() {
        var record = answered("b")
        let review = session("s1", topic: PracticeSession.allTopics, at: noon(5))
        #expect(bank(record).next(in: review, at: noon(5)) == .question(bank(record).question(q[0])!))
        record.uses.append(use("s1", q[0], noon(5, 1)))
        #expect(bank(record, BankSnapshot(sessions: [review])).uses(in: "s1").count == 1, "shown but not answered, for a relaunch")
        record.uses[2].optionID = "a"
        #expect(bank(record).reviews(at: noon(9)).isEmpty)
        // A miss before it in the same list does not count as the latest.
        record.uses[2].optionID = "b"
        #expect(bank(record).reviews(at: noon(6)).first?.last.sessionID == "s1")
    }

    /// Its time in Your week has no passage in it. The ID says so, and lasts through a relaunch.
    @Test func aPlannedSessionNeverAsksAboutAPassage() throws {
        let own = BankSnapshot(questions: [sum("1a.q.own", topic: "enzymes")])
        func bank(_ sessions: [PracticeSession] = []) -> QuestionBank { QuestionBank(BankSnapshot(questions: own.questions, sessions: sessions).including([passage()], answered("b"))) }
        func session(_ id: String) -> PracticeSession { PracticeSession(id: id, topicID: "enzymes", length: .five, started: noon(5)) }
        let planned = session(PracticeSession.newPlannedID("s1")), standalone = own.questions[0]
        #expect(bank().reviews(at: noon(5)).map(\.question.id) == [q[0]])
        #expect(bank().next(in: session("s1"), at: noon(5)) == .question(bank().question(q[0])!), "an ordinary one still does")
        #expect(bank().next(in: planned, at: noon(5)) == .question(standalone))
        let saved = try #require(bank([planned]).openSession)
        #expect(bank([planned]).next(in: saved, at: noon(5)) == .question(standalone))
        #expect(QuestionBank(BankSnapshot().including([passage()], answered("b"))).next(in: planned, at: noon(5)) == .nothingLeft)
        #expect(!planned.coversAllTopics && !planned.isCheckUp && !planned.isOnGaps)
    }

    /// The next day she reads the passage again, answers the question, and then does so a day later.
    @Test func aRightAnswerAfterSeeingItThatDaySettlesNothing() {
        var discussed = Discussions(), record = answered("b")
        discussed.add([q[0]], at: noon(5))
        func bank() -> QuestionBank { QuestionBank(BankSnapshot().including([passage()], record), discussed: discussed) }
        #expect(bank().reviews(at: noon(5, 1)).map(\.daysAway) == [1])
        record.uses.append(use("s1", q[0], "a", noon(5, 2)))
        #expect(bank().reviews(at: noon(5, 3)).map(\.daysAway) == [1] && bank().reviews(at: noon(6)).map(\.daysAway) == [0] && bank().answeredRight { _ in true }.isEmpty)
        record.uses.append(use("s2", q[0], "a", noon(6)))
        #expect(bank().reviews(at: noon(7)).isEmpty && bank().answeredRight { _ in true } == [q[0]])
        // A passage repeated on the day it was answered gives its answers away too.
        record = answered("b")
        record.sessions.append(PassageSession(id: "p2", kind: .practice, section: "BB", started: noon(4, 10)))
        record.uses.append(use("p2", q[0], "a", noon(4, 11)))
        #expect(self.bank(record).reviews(at: noon(5)).map(\.question.id) == [q[0]])
    }

    /// The short way must end up where reading everything again does.
    @Test func addingOneAnswerIsLikeReadingEverythingAgain() throws {
        let passage = passage(), own = BankSnapshot(questions: [sum("x", topic: "enzymes")], sessions: [session("s1", .five, at: noon(4))], uses: [use("s1", "x", "b", noon(4, 2))])
        var record = PassageRecord(sessions: [PassageSession(id: "p1", kind: .practice, section: "BB", started: noon(4))], uses: PassageSession(id: "p1", kind: .practice, section: "BB", started: noon(4)).reserve([passage]))
        var short = own.including([passage], record)
        let steps = [use("p1", q[0], nil, hinted: true, noon(4, 3)), use("p1", q[0], "a", hinted: true, noon(4, 4)), use("p1", q[1], "a", noon(5)), use("p1", q[2], "c", noon(5))]
        for step in steps {
            record.save(step)
            let isAdded = short.add(step, to: try #require(passage.questions.first { $0.id == step.questionID }), in: record.sessions[0])
            #expect(isAdded && short == own.including([passage], record))
        }
        let before = short, isAdded = short.add(use("p1", q[3], "a", noon(4)), to: passage.questions[3], in: record.sessions[0])
        #expect(!isAdded && short == before, "the clock was set back")
    }

    /// A used-up passage can be repeated at once, with its answers fresh in mind. A slip then is no miss.
    @Test func onlyTheFirstAnswerOfADayCounts() {
        var record = answered("a")
        record.sessions.append(PassageSession(id: "p2", kind: .practice, section: "BB", started: noon(4, 10)))
        record.uses.append(use("p2", q[0], "b", noon(4, 11)))
        #expect(bank(record).reviews(at: noon(9)).isEmpty && bank(record).unsettled.isEmpty && bank(record).answeredRight { _ in true } == [q[0]])
        record.uses[2].used = noon(5)
        #expect(bank(record).reviews(at: noon(6)).map(\.question.id) == [q[0]], "the next day it is one")
        // Missed first, then wrong again: the first miss is the one it comes back for.
        record = answered("b")
        record.uses.append(use("p2", q[0], "c", noon(4, 11)))
        #expect(bank(record).reviews(at: noon(5)).map(\.last.sessionID) == ["p1"])
    }

    @Test func aTimedSectionCountsOnceItHasEnded() {
        #expect(bank(answered("b", kind: .timed, ended: nil)).questions.isEmpty)
        #expect(bank(answered("b", kind: .timed)).reviews(at: noon(5)).count == 1)
    }

    @Test func aHiddenQuestionIsListedAndNeverReturnsAsNew() {
        var record = answered(nil)
        record.flags = [q[3]: noon(4)]
        #expect(bank(record).hidden.map(\.id) == [q[3]] && bank(record).questions.isEmpty)
        // Brought back on screen, before the saved record is read again.
        var shown = bank(record).record
        shown.flags = [:]
        #expect(QuestionBank(shown).standing("enzymes", at: noon(5)) == .init() && QuestionBank(shown).unsettled.isEmpty)
        #expect(QuestionBank(BankSnapshot().including([], answered("b"))).reviews(at: noon(5)).isEmpty, "a withdrawn passage")
    }

    /// The passage as an update left it: q1 and q2 are replaced in place by q5 and q6.
    private var updated: Passage {
        let old = passage(), new = ["q5", "q6"].map { Passage.Question(topicID: "enzymes", needsPassage: true, content: sum("bb.p.sums.\($0)", topic: "enzymes").content) }
        return Passage(id: old.id, section: old.section, title: old.title, blocks: old.blocks, questions: new + old.questions.suffix(2))
    }

    /// As with a withdrawn question of the bank: not asked, listed or counted, and the answer stays.
    @Test func aWithdrawnQuestionIsGoneButItsAnswerStays() {
        for option in ["a", "b"] {
            var record = answered(option)
            record.flags = [q[1]: noon(4)]
            let snapshot = BankSnapshot().including([updated], record, released: [q[0]: .init(topic: "enzymes", key: "a"), q[3]: .init(topic: "enzymes", key: "a")])
            let bank = QuestionBank(snapshot)
            #expect(bank.questions.isEmpty && bank.hidden.isEmpty && bank.reviews(at: noon(9)).isEmpty && bank.unsettled.isEmpty && bank.uses(in: "p1").isEmpty)
            #expect(bank.result(of: record.uses[0]) == nil && snapshot.uses.contains(record.uses[0]) && snapshot.withdrawn.keys.sorted() == [q[0]])
            #expect(bank.answeredRight { _ in true } == (option == "a" ? [q[0]] : []), "it was right when it was given")
        }
    }

    @Test func anUpdatedPassageHasOnlyItsNewQuestionsLeft() {
        let other = passage("more")
        var record = answered("a")
        record.uses = PassageSession(id: "p1", kind: .practice, section: "BB", started: noon(4)).reserve([passage()])
        #expect(record.updated([passage(), other]).isEmpty, "nothing was updated")
        #expect(record.updated([updated, other]).map { $0.new.map(\.id) } == [["bb.p.sums.q5", "bb.p.sums.q6"]])
        #expect(record.unused([updated, other]).map(\.id) == [other.id], "she knows the passage, so a timed section can't take it")
        record.flags = ["bb.p.sums.q5": noon(4)]
        #expect(record.updated([updated]).map { $0.new.map(\.id) } == [["bb.p.sums.q6"]])
        record.unreadableUses = ["x": ["bb.p.sums.q6"]]
        #expect(record.updated([updated]).isEmpty)
        // One waiting in a timed section has to stay out of sight.
        var timed = answered("a", kind: .timed, ended: nil)
        #expect(timed.updated([updated]).isEmpty)
        timed.sessions[0].ended = noon(5)
        #expect(timed.updated([updated]).count == 1)
    }

    @Test func bothListsKeepTheirOrderWhenMerged() {
        let own = BankSnapshot(uses: [use("s1", "x", noon(4, 5)), use("s1", "y", noon(4, 3))])
        let record = PassageRecord(uses: [use("s1", q[0], noon(4, 4)), use("s1", q[1], noon(4, 1)), use("s1", q[2], noon(4, 9))])
        #expect(own.including([passage()], record).uses.map(\.questionID) == [q[0], q[1], "x", "y", q[2]])
    }

    /// Two right days on a topic, one in a passage and one in an ordinary session, make it strong.
    @Test func answersCountTowardsTheTopicsLabel() throws {
        var evidence = TopicStrengthTests.Evidence()
        evidence.session(noon(1), right: ["q1", "q2"])
        #expect(try evidence.enzymes().strength == .notEnough)
        let record = PassageRecord(
            sessions: [PassageSession(id: "p1", kind: .practice, section: "BB", started: noon(4))],
            uses: [use("p1", q[0], "a", noon(4, 1)), use("p1", q[1], "a", noon(4, 2)), use("p1", q[2], "a", noon(4, 3)), use("p1", q[3], "b", hinted: true, noon(4, 4))])
        evidence.questions += passage().questions.map { BankQuestion(topicID: $0.topicID, origin: .starter, content: $0.content)! }
        evidence.bank = evidence.bank.including([], record)
        let standing = try evidence.enzymes()
        #expect(standing.questions == Tally(correct: 5, total: 5) && standing.rightDays == 2 && standing.strength == .strong)
    }

    @Test func allShippedPassagesLoadQuickly() throws {
        let curriculum = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../../curriculum").standardized
        let syllabus = try Syllabus(Data(contentsOf: curriculum.appending(path: "syllabus.json")))
        let files = try FileManager.default.contentsOfDirectory(at: curriculum.appending(path: "passages"), includingPropertiesForKeys: nil).map { try Data(contentsOf: $0) }
        let time = try ContinuousClock().measure { _ = try Passages(syllabus: syllabus, files: files, checkingWording: false) }
        print("Loaded \(files.count) passages in \(time)")
        #expect(time < .seconds(5))
    }
}
