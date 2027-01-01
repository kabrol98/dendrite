import Foundation
import Testing
@testable import DendriteCore

/// What going over missed questions with the answers in view changes, and what it must leave alone.
@Suite struct DiscussionTests {
    private func bank(_ uses: [(String, String, String, StudyMoment)], discussed: Discussions = Discussions()) -> QuestionBank {
        var record = BankSnapshot(questions: (1...8).map { sum("q\($0)") })
        for (session, question, option, moment) in uses {
            record.save(PracticeSession(id: session, topicID: "t", length: .freestyle, started: moment, ended: moment),
                        use: QuestionUse(sessionID: session, questionID: question, optionID: option, used: moment))
        }
        return QuestionBank(record, discussed: discussed)
    }
    private func away(_ bank: QuestionBank, _ id: String, _ now: StudyMoment) -> Int? { bank.reviews(at: now).first { $0.question.id == id }?.daysAway }

    @Test func aDiscussedQuestionComesBackTheNextDay() {
        var discussed = Discussions()
        discussed.add(["q1"], at: noon(5))
        let uses = [("s", "q1", "b", noon(1)), ("s", "q2", "b", noon(1))], bank = bank(uses, discussed: discussed)
        #expect(away(bank, "q1", noon(5, 1)) == 1 && away(bank, "q2", noon(5, 1)) == 0)
        #expect(bank.standing("t", at: noon(5, 1)) == .init(unused: 6, due: 1, waiting: 1))
        #expect(bank.next(in: PracticeSession(id: "r", topicID: "t", length: .freestyle, isReviewOnly: true, started: noon(5)), at: noon(5, 1)) == .question(sum("q2")))
        #expect(away(bank, "q1", noon(6)) == 0)
        // Once it is answered again, the discussion is over.
        #expect(away(self.bank(uses + [("s2", "q1", "a", noon(6))], discussed: discussed), "q1", noon(6, 1)) == nil)
        // A clock that was ahead must not hold it back for months.
        discussed.add(["q2"], at: noon(25))
        #expect(away(self.bank(uses, discussed: discussed), "q2", noon(8)) == 0)
    }

    @Test func everyRightAnswerOnGapsComesBackOnceAWeekLater() {
        let id = PracticeSession.newGapID("1")
        let uses = [("s", "q1", "a", noon(1)), (id, "q2", "a", noon(2)), (id, "q3", "a", noon(2)), (id, "q4", "a", noon(2)), (id, "q5", "b", noon(2)), ("s3", "q6", "a", noon(3)), ("s3", "q7", "a", noon(3))]
        let bank = bank(uses)
        #expect(["q2", "q3", "q4"].map { away(bank, $0, noon(2, 5)) } == [7, 7, 7] && away(bank, "q5", noon(2, 5)) == 1)
        // The usual two checks per topic are still there, for answers from other sessions.
        #expect(away(bank, "q1", noon(3, 5)) == 5 && away(bank, "q6", noon(3, 5)) == 7 && away(bank, "q7", noon(3, 5)) == nil)
        #expect(bank.openSession == nil)
        #expect(away(self.bank(uses + [("s4", "q2", "a", noon(9))]), "q2", noon(20)) == nil)
    }

    @Test func anAnswerOnTheDayItWasDiscussedDoesNotCount() throws {
        var evidence = TopicStrengthTests.Evidence()
        evidence.session(noon(1), right: ["q1"], wrong: ["q2", "q3", "q4", "q5"])
        evidence.card("t1", .typed("no", isRight: false), noon(1))
        let before = try evidence.enzymes()
        evidence.discussed.add(["q2", "t1"], at: noon(5))
        evidence.session(noon(5, 30), right: ["q2"])
        evidence.card("t1", .typed("yes", isRight: true), noon(5, 30))
        var after = try evidence.enzymes()
        #expect(after.answers == before.answers && after.missed == before.missed && after.missed.contains(.question("q2")))
        // Going over it again later must not make that answer count after all.
        evidence.discussed.add(["q2", "t1"], at: noon(7))
        #expect(try evidence.enzymes().answers == before.answers)
        evidence.session(noon(8), right: ["q2"])
        evidence.card("t1", .typed("yes", isRight: true), noon(8))
        after = try evidence.enzymes()
        #expect(after.questions.correct == before.questions.correct + 1 && after.cards.correct == 1)
    }

    /// A missed card she goes over waits until the next day, and a right answer before then leaves its review where it was.
    @Test func aDiscussedCardWaitsAndKeepsItsDueDate() throws {
        func review(_ id: String, _ isRight: Bool, _ at: StudyMoment) -> FactReview { FactReview(id: "\(id) \(at.millisecondsSince1970)", cardID: id, response: .typed("x", isRight: isRight), moment: at) }
        let file = try JSONSerialization.data(withJSONObject: [
            "schema_version": 1, "category": "1A", "sources": [["id": "s", "title": "T", "url": "https://example.org/a"]], "drawings_needed": [],
            "cards": ["t1", "t2"].map { ["id": $0, "topic": "enzymes", "kind": "typed", "prompt": "Prompt \($0)?", "answer": "yes", "accepted_answers": ["yes"], "explanation": "E", "sources": ["s"], "core": true] as [String: Any] },
        ] as [String: Any])
        let cards = RecallCards(library: try CardLibrary(syllabus: syllabusJSON(), cardFiles: [file]))
        func schedule(_ reviews: [FactReview], _ discussed: Discussions = Discussions()) -> CardSchedule {
            var record = FactRecord()
            record.reviews = reviews
            return CardSchedule(cards: cards, record: record, discussed: discussed)
        }
        func due(_ schedule: CardSchedule, _ now: StudyMoment) -> [String] { schedule.offer(at: now, mcat: nil, practiceExams: []).due }
        let misses = [review("t1", false, noon(1)), review("t2", false, noon(1, 1))]
        var discussed = Discussions()
        discussed.add(["t1"], at: noon(1, 10))
        // No retry that day.
        var held = schedule(misses, discussed)
        #expect(due(schedule(misses), noon(1, 20)) == ["t1", "t2"] && due(held, noon(1, 20)) == ["t2"] && held.waitingForRetry(at: noon(1, 20)).map(\.id) == ["t2"])
        #expect(held.pending.map(\.dueDay) == schedule(misses).pending.map(\.dueDay) && Set(due(held, noon(2))) == ["t1", "t2"])
        #expect(held.reviewDays(held.offer(at: noon(1, 20), mcat: nil, practiceExams: []), at: noon(1, 20))["t1"] == 1)
        // A right answer given anyway moves nothing. A wrong one does.
        let right = schedule(misses + [review("t1", true, noon(1, 30))], discussed)
        #expect(right.pending.first { $0.cardID == "t1" } == held.pending.first { $0.cardID == "t1" } && due(right, noon(2)).contains("t1"))
        // Overdue, gone over, and answered right the same day: still due the next day.
        discussed = Discussions()
        discussed.add(["t1"], at: noon(5))
        held = schedule(misses + [review("t1", true, noon(5, 10))], discussed)
        #expect(!due(held, noon(5, 20)).contains("t1") && !held.typedDue(at: noon(5, 20)).contains("t1") && due(held, noon(6)).contains("t1"))
        let next = schedule(misses + [review("t1", true, noon(6))], discussed)
        #expect(!due(next, noon(7)).contains("t1"), "the day after, it counts again")
    }

    /// A right answer just after she went over a card earns nothing anywhere. A wrong one still counts.
    @Test func aRightAnswerAfterSeeingItEarnsNothing() throws {
        let cards = try loadCards()
        let drawing = cards.all.first { (card: RecallCard) -> Bool in card.exercise == .draw && card.topicID == "amino_acids" && card.prerequisites.count == 1 }
        let name = try #require(drawing?.prerequisites.first)
        let typed = cards.all.first { (card: RecallCard) -> Bool in card.fact?.isCore == true && card.isTyped }
        let fact = try #require(typed).id
        func schedule(_ isRight: Bool, seen: Bool) -> CardSchedule {
            var (record, discussed) = (FactRecord(), Discussions())
            if seen { discussed.add([name, fact], at: noon(5)) }
            record.reviews = [
                FactReview(id: "1", cardID: fact, response: .typed("x", isRight: false), moment: noon(1)),
                FactReview(id: "2", cardID: fact, response: .typed("x", isRight: isRight), moment: noon(5, 10)),
            ]
            let second: AttemptResponse = isRight ? right : wrong
            let history = StudyHistory([attempt("1", item: name, card: name, wrong, noon(1)), attempt("2", item: name, card: name, second, noon(5, 10))])
            return CardSchedule(cards: cards, record: record, history: history, discussed: discussed)
        }
        func ready(_ schedule: CardSchedule) -> Int { let offer = schedule.offer(at: noon(6), mcat: nil, practiceExams: []); return offer.available + offer.new.count }
        let plain = schedule(true, seen: false), seen = schedule(true, seen: true), missed = schedule(false, seen: true)
        #expect(ready(plain) == ready(missed) + 1 && ready(seen) == ready(missed), "its drawing waits for a name she recalled")
        #expect(plain.results.typed == Tally(correct: 2, total: 2) && seen.results.typed == Tally(correct: 0, total: 2) && missed.results.typed == Tally(correct: 0, total: 2))
        #expect(seen.results.core == plain.results.core && seen.answeredRight { _ in true }.isEmpty)
    }

    @Test func aDiscussedLessonQuestionWaitsToo() throws {
        var evidence = TopicStrengthTests.Evidence()
        evidence.observations = [attempt("1", topic: "enzymes", item: "lesson.enzymes.t1", wrong, noon(1)), attempt("2", topic: "enzymes", item: "lesson.enzymes.t1", right, noon(4, 30))]
        #expect(try evidence.enzymes().questions.correct == 1)
        evidence.discussed.add(["lesson.enzymes.t1"], at: noon(4))
        #expect(try evidence.enzymes().questions == Tally(correct: 0, total: 1))
    }

    @Test func examReasonsAreListedOnceAndOnlyWhileTheyStand() throws {
        var evidence = TopicStrengthTests.Evidence()
        evidence.mistake("enzymes", exam: 5, .reasoningSlip, logged: noon(5))
        evidence.mistake("kinetics", exam: 5, .reasoningSlip, logged: noon(5))
        evidence.mistake("enzymes", exam: 5, .misread, logged: noon(5))
        #expect(try evidence.enzymes().examReasons == [.reasoningSlip])
        evidence.mistake("enzymes", exam: 6, .didNotKnow, logged: noon(6))
        #expect(try evidence.enzymes().examReasons == [.didNotKnow, .reasoningSlip])
        evidence.observations = [exposure("l", "enzymes", noon(9))]
        #expect(try evidence.enzymes().examReasons.isEmpty)
    }

    @Test func discussionsSurviveBeingSaved() throws {
        var discussed = Discussions()
        discussed.add(["a", "b"], at: noon(5))
        discussed.add(["a"], at: noon(7))
        let read = try JSONDecoder().decode(Discussions.self, from: JSONEncoder().encode(discussed))
        #expect(read == discussed && read.last("a") == noon(7) && read.last("a", upTo: noon(6)) == noon(5) && read.last("b", upTo: noon(4)) == nil)
    }
}
