import DendriteCore
import Foundation
import Testing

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
