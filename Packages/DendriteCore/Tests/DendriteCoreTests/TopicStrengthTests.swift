import DendriteCore
import Foundation
import Testing

/// Made-up answers on "enzymes", whose narrower topic is "kinetics", and on "cells".
@Suite struct TopicStrengthTests {
    /// Everything the labels are worked out from.
    struct Evidence {
        var questions = (1...30).map { sum("q\($0)", topic: "enzymes") } + [sum("c1", topic: "cells")]
        var bank = BankSnapshot()
        var facts = FactRecord()
        var observations: [StudyObservation] = []
        var curriculum = Curriculum()
        var mistakes = MistakeLog()

        /// One session, started at the first answer unless told otherwise.
        mutating func session(_ at: StudyMoment, started: StudyMoment? = nil, right: [String] = [], wrong: [String] = [], hinted: [String] = []) {
            let id = "s\(bank.sessions.count)"
            bank.save(PracticeSession(id: id, topicID: "enzymes", length: .freestyle, started: started ?? at, ended: at), use: nil)
            for (ids, option) in [(right, "a"), (wrong, "b"), (hinted, "a")] {
                for question in ids {
                    bank.uses.append(QuestionUse(sessionID: id, questionID: question, wasHinted: ids == hinted, optionID: option, used: at))
                }
            }
        }
        mutating func card(_ id: String, _ response: FactReview.Response, _ at: StudyMoment) {
            facts.reviews.append(FactReview(id: "f\(facts.reviews.count)", cardID: id, response: response, moment: at))
        }
        /// `exam` is a December day, and one exam's ID.
        mutating func mistake(_ topic: String?, exam: Int, _ reason: MistakeReason = .didNotKnow, logged: StudyMoment) {
            mistakes.save(
                ExamMistake(
                    id: "m\(mistakes.mistakes.count)", examID: "e\(exam)", section: topic == nil ? .cars : .bioBiochem, topicID: topic, reason: reason, logged: logged),
                on: LoggedExam(id: "e\(exam)", name: "E", day: noon(exam).localDay))
        }

        func strengths() throws -> TopicStrengths {
            var bank = bank
            bank.questions = questions
            let cards = (1...30).map { ["id": "t\($0)", "topic": "kinetics", "kind": "typed", "prompt": "P\($0)?", "answer": "yes", "accepted_answers": ["yes"], "explanation": "E", "sources": ["s"]] as [String: Any] }
            let file = try JSONSerialization.data(withJSONObject: [
                "schema_version": 1, "category": "1A", "sources": [["id": "s", "title": "T", "url": "https://example.org/a"]], "cards": cards, "drawings_needed": [],
            ] as [String: Any])
            let library = try CardLibrary(syllabus: syllabusJSON(), cardFiles: [file])
            return TopicStrengths(
                syllabus: library.syllabus, curriculum: curriculum, history: StudyHistory(observations), bank: QuestionBank(bank),
                facts: FactSchedule(library: library, record: facts), mistakes: mistakes)
        }
        func enzymes() throws -> TopicStrengths.Standing { try #require(strengths().standings.first { $0.id == "enzymes" }) }
    }

    private func ids(_ range: ClosedRange<Int>, _ prefix: String = "q") -> [String] { range.map { "\(prefix)\($0)" } }
    private let typedRight = FactReview.Response.typed("yes", isRight: true), typedWrong = FactReview.Response.typed("no", isRight: false)

    // MARK: Labels

    @Test(arguments: [
        (4, 0, false, TopicStrength.notEnough), (0, 4, false, .notEnough), (0, 5, false, .needsWork), (5, 4, false, .needsWork),
        (3, 2, false, .gettingThere), (3, 2, true, .gettingThere), (5, 0, false, .gettingThere), (4, 1, true, .strong), (7, 2, true, .gettingThere),
    ])
    func theLabelFollowsTheShareRightAndTheDays(_ right: Int, _ wrong: Int, _ twoDays: Bool, _ label: TopicStrength) throws {
        var evidence = Evidence()
        evidence.session(noon(1), right: Array(ids(1...30).prefix(right - (twoDays ? 1 : 0))), wrong: Array(ids(21...30).prefix(wrong)))
        if twoDays { evidence.session(noon(2), right: ["q20"]) }
        let standing = try evidence.enzymes()
        #expect(standing.strength == label && standing.answers == Tally(correct: right, total: right + wrong))
        #expect(standing.rightDays == (right == 0 ? 0 : twoDays ? 2 : 1))
    }

    @Test func topicsWithoutAnswersAreUnknownAndNotCovered() throws {
        let strengths = try Evidence().strengths()
        #expect(strengths.standings.map(\.id) == ["enzymes", "cells"], "broad topics only")
        #expect(strengths.standings.allSatisfy { $0.strength == .notEnough && !$0.isCovered && $0.rewatch == nil } && strengths.toWorkOn.isEmpty)
    }

    @Test func helpNeverCountsButTheTopicIsCovered() throws {
        var evidence = Evidence()
        evidence.session(noon(1), hinted: ids(1...6))
        for card in 1...3 { evidence.card("t\(card)", .shown, noon(1)) }
        // Later the same day, an answer that was shown is only repeated.
        for card in 1...3 { evidence.card("t\(card)", typedRight, noon(1, 30)) }
        evidence.observations = [attempt("o1", topic: "enzymes", item: "l", afterReveal, noon(1)), attempt("o2", topic: "enzymes", item: "m", hinted, noon(1))]
        let standing = try evidence.enzymes()
        #expect(standing.answers == Tally() && standing.isCovered && standing.strength == .notEnough && standing.rightDays == 0)
        // The next day it is recalled.
        evidence.card("t1", typedRight, noon(2))
        #expect(try evidence.enzymes().cards == Tally(correct: 1, total: 1))
    }

    @Test func theLatestAnswerToAQuestionCountsOnce() throws {
        var evidence = Evidence()
        evidence.session(noon(1), right: ["q1", "q2"], wrong: ["q3", "q4", "q5"])
        #expect(try evidence.enzymes().strength == .needsWork)
        evidence.session(noon(2), right: ["q3", "q4"], hinted: ["q5"])
        let standing = try evidence.enzymes()
        #expect(standing.questions == Tally(correct: 4, total: 5) && standing.missed == [.question("q5")], "a hint leaves the miss standing")
        #expect(standing.strength == .strong && standing.rightDays == 2)
        #expect(try evidence.strengths().sessionQuestions == Tally(correct: 4, total: 5))
    }

    @Test func hidingWithdrawingAndCorrectingAQuestionChangeTheResult() throws {
        var evidence = Evidence()
        evidence.session(noon(1), right: ids(1...3), wrong: ids(4...6))
        #expect(try evidence.enzymes().questions == Tally(correct: 3, total: 6))
        evidence.bank.flags["q4"] = noon(2)
        #expect(try evidence.enzymes().questions == Tally(correct: 3, total: 5))
        evidence.bank.flags = [:]
        evidence.questions[4].isRetired = true
        #expect(try evidence.enzymes().questions == Tally(correct: 3, total: 5))
        // The shipped key was wrong, and is now what the student chose.
        evidence.questions[3] = sum("q4", topic: "enzymes", key: "b")
        #expect(try evidence.enzymes().questions == Tally(correct: 4, total: 5))
        evidence.questions[3] = sum("q4", topic: "cells")
        #expect(try evidence.enzymes().questions == Tally(correct: 3, total: 4))
    }

    // MARK: Cards and questions together

    @Test func cardsAndQuestionsCountTogetherWithoutOneDrowningTheOther() throws {
        var evidence = Evidence()
        evidence.session(noon(1), wrong: ids(1...5))
        for card in 1...20 { evidence.card("t\(card)", typedRight, noon(card <= 10 ? 2 : 3)) }
        let standing = try evidence.enzymes()
        #expect(standing.questions == Tally(correct: 0, total: 5) && standing.cards == Tally(correct: 10, total: 10) && standing.strength == .gettingThere)
    }

    @Test func onlyTheLatestTenQuestionsCount() throws {
        var evidence = Evidence()
        evidence.session(noon(1), wrong: ids(1...10))
        #expect(try evidence.enzymes().strength == .needsWork)
        evidence.session(noon(20), right: ids(11...20))
        let standing = try evidence.enzymes()
        #expect(standing.questions == Tally(correct: 10, total: 10) && standing.missed.isEmpty && standing.lastAnswered == noon(20))
        #expect(standing.strength == .gettingThere, "one day only")
    }

    @Test func aminoAcidAndLessonAnswersCountAndSelfRatingsStayApart() throws {
        var evidence = Evidence()
        evidence.observations = [
            attempt("o1", topic: "enzymes", card: "x", right, noon(1)), attempt("o2", topic: "enzymes", item: "step", wrong, noon(1)),
            // Seen a minute ago.
            attempt("o3", topic: "enzymes", card: "x", wrong, noon(1, 1)),
            StudyObservation(id: "o4", topicID: "enzymes", source: .practice, occurred: noon(1), body: .drawingSelfGrade(itemID: "d", grade: .missed)),
        ]
        evidence.card("t1", .rated(.matched), noon(1))
        evidence.card("t2", typedWrong, noon(1))
        evidence.card("t3", .claimed("mine"), noon(1))
        let standing = try evidence.enzymes()
        #expect(standing.questions == Tally(correct: 0, total: 1) && standing.cards == Tally(correct: 1, total: 2))
        #expect(standing.rated == Tally(correct: 2, total: 3) && standing.missed.count == 2)
        // Taking "I was right" back makes it a miss again, and hiding the card removes it.
        _ = evidence.facts.setClaimed(false, "f2")
        #expect(try evidence.enzymes().cards == Tally(correct: 1, total: 3))
        evidence.facts.set(.flagged, "t3", noon(2))
        #expect(try evidence.enzymes().cards == Tally(correct: 1, total: 2))
    }

    // MARK: Days

    @Test func studyingPastMidnightIsOneDay() throws {
        // 23:50 in New York, then 00:10.
        let (late, early) = (moment("2026-12-02T04:50:00Z"), moment("2026-12-02T05:10:00Z"))
        #expect(late.localDay != early.localDay)
        var evidence = Evidence()
        evidence.session(late, right: ids(1...5))
        evidence.session(early, right: ["q6"])
        #expect(try evidence.enzymes().strength == .gettingThere)
        evidence.session(moment("2026-12-02T14:00:00Z"), right: ["q7"])
        #expect(try evidence.enzymes().strength == .strong)
    }

    @Test func oneSessionLeftOpenOvernightIsOneDay() throws {
        var evidence = Evidence()
        evidence.session(noon(1), wrong: ids(1...5))
        evidence.bank.uses.append(QuestionUse(sessionID: "s0", questionID: "q6", optionID: "b", used: noon(2)))
        #expect(try evidence.enzymes().strength == .needsWork && evidence.enzymes().rewatch == nil)
    }

    @Test func travelAloneIsNotAnotherDay() throws {
        // 20:00 in New York is 10:00 the next day in Tokyo, and seven hours later is still that day there.
        var evidence = Evidence()
        evidence.session(moment("2026-12-02T01:00:00Z"), right: ids(1...5))
        evidence.session(moment("2026-12-02T08:00:00Z", in: tokyo), right: ["q6"])
        #expect(try evidence.enzymes().rightDays == 1)
        evidence.session(moment("2026-12-02T16:00:00Z", in: tokyo), right: ["q7"])
        #expect(try evidence.enzymes().rightDays == 2)
    }

    // MARK: Rewatching

    @Test func rewatchingNeedsMissesOnTwoDays() throws {
        var evidence = Evidence()
        evidence.session(noon(1), wrong: ids(1...10))
        evidence.session(noon(1, 50), wrong: ids(11...20))
        #expect(try evidence.enzymes().rewatch == nil, "one bad day")
        evidence.session(noon(2), wrong: ["q1"])
        let rewatch = try #require(evidence.enzymes().rewatch)
        #expect(rewatch.days == 2 && rewatch.lesson == nil)
    }

    @Test func aLoggedLessonEndsTheSuggestionAndLaterMissesBringItBack() throws {
        var evidence = Evidence()
        evidence.session(noon(1), wrong: ids(1...3))
        evidence.session(noon(3), wrong: ids(1...3))
        #expect(try evidence.enzymes().rewatch?.days == 2)
        // Named as the narrower topic, in the student's own capitals.
        evidence.curriculum.topics = [Topic(id: "user.1", aliases: ["My video", "KINETICS "])]
        evidence.observations = [exposure("l1", "user.1", noon(2))]
        #expect(try evidence.enzymes().rewatch == nil, "only one day of misses since")
        evidence.session(noon(4), wrong: ["q4"])
        let rewatch = try #require(evidence.enzymes().rewatch)
        #expect(rewatch.days == 2 && rewatch.lesson == evidence.observations[0])
        evidence.observations.append(exposure("l2", "user.1", noon(4, 30)))
        #expect(try evidence.enzymes().rewatch == nil && evidence.enzymes().strength == .notEnough)
        // An unrelated lesson changes nothing.
        evidence.observations = [exposure("l3", "user.2", noon(5))]
        #expect(try evidence.enzymes().rewatch?.days == 3)
    }

    @Test func answeringWellAgainEndsTheSuggestion() throws {
        var evidence = Evidence()
        evidence.session(noon(1), wrong: ids(1...5))
        evidence.session(noon(2), wrong: ids(1...5))
        #expect(try evidence.enzymes().rewatch != nil)
        var better = evidence
        better.session(noon(3), right: ids(1...3))
        #expect(try better.enzymes().rewatch == nil, "60% right")
        // Still under 60%, but the misses left are all from one day.
        var settled = Evidence()
        settled.session(noon(1), wrong: ["q1"])
        settled.session(noon(2), wrong: ["q2", "q3"])
        #expect(try settled.enzymes().rewatch != nil)
        settled.session(noon(3), right: ["q1"])
        #expect(try settled.enzymes().rewatch == nil)
    }

    // MARK: Practice exams

    @Test func examMistakesPointToATopicWithoutBeingAnswers() throws {
        var evidence = Evidence()
        evidence.session(noon(1), right: ids(1...4))
        evidence.session(noon(2), right: ["q5"])
        evidence.mistake("kinetics", exam: 5, logged: noon(6))
        evidence.mistake("enzymes", exam: 5, .reasoningSlip, logged: noon(7))
        evidence.mistake("gone", exam: 5, logged: noon(6))
        evidence.mistake(nil, exam: 5, logged: noon(6))
        // These say nothing about the topic.
        evidence.mistake("enzymes", exam: 5, .misread, logged: noon(6))
        evidence.mistake("enzymes", exam: 5, .ranOutOfTime, logged: noon(6))
        var standing = try evidence.enzymes()
        #expect(standing.examMistakes == 2 && standing.exams == 1 && standing.strength == .strong && standing.answers.total == 5 && standing.needsAttention)
        // The exam's own day does not make up for it. Two later days do.
        evidence.session(noon(5, 30), right: ["q6"])
        evidence.session(noon(6), right: ["q7"])
        #expect(try evidence.enzymes().examMistakes == 2)
        evidence.session(noon(7), right: ["q8"])
        standing = try evidence.enzymes()
        #expect(standing.examMistakes == 0 && standing.exams == 0 && !standing.needsAttention)
    }

    @Test func anExamIsOneDayOfMissesHoweverLongItTookToLog() throws {
        var evidence = Evidence()
        evidence.mistake("enzymes", exam: 5, logged: noon(6))
        evidence.mistake("kinetics", exam: 5, logged: noon(8))
        let standing = try evidence.enzymes()
        #expect(standing.examMistakes == 2 && standing.exams == 1 && standing.rewatch == nil)
        #expect(!standing.isCovered && standing.strength == .notEnough && standing.needsAttention)

        var practiced = evidence
        practiced.session(noon(5, 50), wrong: ["q1"])
        #expect(try practiced.enzymes().rewatch == nil, "the evening of the exam")
        practiced.session(noon(9), wrong: ["q2"])
        #expect(try practiced.enzymes().rewatch?.days == 2)

        evidence.mistake("enzymes", exam: 12, .misread, logged: noon(12))
        #expect(try evidence.enzymes().rewatch == nil)
        evidence.mistake("enzymes", exam: 12, logged: noon(12))
        #expect(try evidence.enzymes().rewatch?.days == 2)
        evidence.curriculum.topics = [Topic(id: "enzymes")]
        evidence.observations = [exposure("l", "enzymes", noon(5))]
        #expect(try evidence.enzymes().rewatch == nil, "studied since the first exam")
    }

    @Test func theTopicsToWorkOnAreInOrder() throws {
        var evidence = Evidence()
        for _ in 1...3 { evidence.mistake("cells", exam: 5, logged: noon(6)) }
        #expect(try evidence.strengths().toWorkOn.map(\.id) == ["cells"])
        evidence.mistake("enzymes", exam: 5, logged: noon(6))
        #expect(try evidence.strengths().toWorkOn.map(\.id) == ["cells", "enzymes"], "more mistakes first")
        evidence.mistake("enzymes", exam: 12, logged: noon(12))
        #expect(try evidence.strengths().toWorkOn.map(\.id) == ["enzymes", "cells"], "more exams before more mistakes")
        evidence.session(noon(13), wrong: ["c1"])
        evidence.questions += (2...5).map { sum("c\($0)", topic: "cells") }
        evidence.session(noon(13, 5), wrong: ids(2...5, "c"))
        #expect(try evidence.strengths().toWorkOn.map(\.id) == ["cells", "enzymes"], "needs work before the rest")
    }
}
