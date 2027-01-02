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
        var dismissed: [String: LocalDay] = [:]
        var discussed = Discussions()
        /// Otherwise a card is in the reviews only once it is added.
        var cardsAreCore = true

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

        func library() throws -> CardLibrary {
            let cards = (1...30).map { ["id": "t\($0)", "topic": "kinetics", "kind": "typed", "prompt": "P\($0)?", "answer": "yes", "accepted_answers": ["yes"], "explanation": "E", "sources": ["s"], "core": cardsAreCore] as [String: Any] }
            let file = try JSONSerialization.data(withJSONObject: [
                "schema_version": 1, "category": "1A", "sources": [["id": "s", "title": "T", "url": "https://example.org/a"]], "cards": cards, "drawings_needed": [],
            ] as [String: Any])
            return try CardLibrary(syllabus: syllabusJSON(), cardFiles: [file])
        }
        func strengths(before today: StudyMoment? = nil) throws -> TopicStrengths {
            var bank = bank
            bank.questions = questions
            let library = try library()
            return TopicStrengths(
                syllabus: library.syllabus, curriculum: curriculum, history: StudyHistory(observations), bank: QuestionBank(bank, discussed: discussed),
                cards: CardSchedule(cards: RecallCards(library: library), record: facts), mistakes: mistakes, dismissed: dismissed, discussed: discussed, before: today)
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

    /// Which topics' new cards come first.
    @Test func cardsAreNeededWhereTheLabelOrAnExamSaysSo() throws {
        func needing(_ change: (inout Evidence) -> Void) throws -> [String] {
            var evidence = Evidence()
            change(&evidence)
            return try evidence.strengths().needingCards
        }
        #expect(try needing { _ in }.isEmpty)
        #expect(try needing { $0.session(noon(1), wrong: ids(1...4)) }.isEmpty, "not enough answers is neither weak nor strong")
        #expect(try needing { $0.session(noon(1), wrong: ids(1...5)) } == ["enzymes"])
        #expect(try needing { $0.session(noon(1), right: ids(1...4), wrong: ids(5...6)) }.isEmpty, "getting there")
        #expect(try needing { $0.session(noon(1), hinted: ids(1...9)) }.isEmpty, "help never counts")
        #expect(try needing { $0.mistake("kinetics", exam: 1, logged: noon(2)) } == ["enzymes"], "one exam mistake is enough")
        #expect(try needing { $0.mistake("kinetics", exam: 1, .misread, logged: noon(2)) }.isEmpty)
        #expect(try needing { $0.mistake("cells", exam: 1, logged: noon(2)); $0.session(noon(1), wrong: ids(1...5)) } == ["enzymes", "cells"])
    }

    @Test func todayCountsFromTomorrow() throws {
        var evidence = Evidence()
        evidence.session(noon(3), wrong: ids(1...5))
        evidence.mistake("cells", exam: 2, logged: noon(3))
        #expect(try evidence.strengths(before: noon(3, 30)).needingCards.isEmpty)
        #expect(try Set(evidence.strengths(before: noon(4)).needingCards) == ["enzymes", "cells"])
        #expect(try evidence.strengths().needingCards.count == 2)
    }

    @Test func helpNeverCountsButTheTopicIsCovered() throws {
        var evidence = Evidence()
        evidence.session(noon(1), hinted: ids(1...6))
        evidence.card("t1", .rated(.matched), noon(1))
        // Later the same day, an answer that was seen is only repeated.
        evidence.card("t1", typedRight, noon(1, 30))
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

    @Test func onlyTheLatestTenCardsCount() throws {
        var evidence = Evidence()
        evidence.session(noon(1), wrong: ["q1"])
        for card in 1...20 { evidence.card("t\(card)", card <= 10 ? typedWrong : typedRight, noon(card <= 10 ? 2 : 3)) }
        let standing = try evidence.enzymes()
        #expect(standing.questions == Tally(correct: 0, total: 1) && standing.cards == Tally(correct: 10, total: 10))
    }

    /// Questions right out of five over two days, then cards right on the next two.
    @Test(arguments: [
        (0, 8, TopicStrength.needsWork), (2, 10, .needsWork), (3, 8, .gettingThere), (4, 8, .strong),
    ])
    func cardsNeverHideMissedQuestions(_ right: Int, _ cards: Int, _ label: TopicStrength) throws {
        var evidence = Evidence()
        evidence.session(noon(1), wrong: Array(ids(1...5).dropFirst(right).prefix(2)))
        evidence.session(noon(2), right: Array(ids(1...5).prefix(right)), wrong: Array(ids(1...5).dropFirst(right + 2)))
        for card in 1...cards { evidence.card("t\(card)", typedRight, noon(card <= 4 ? 3 : 4)) }
        let standing = try evidence.enzymes()
        #expect(standing.questions == Tally(correct: right, total: 5) && standing.cards == Tally(correct: cards, total: cards))
        #expect(standing.strength == label && standing.needsAttention == (label == .needsWork) && (standing.rewatch != nil) == (right <= 2 && right + 2 < 5))
    }

    /// Questions right out of a few, with eight cards right.
    @Test(arguments: [(0, 4, TopicStrength.needsWork), (0, 3, .needsWork), (0, 2, .strong), (1, 4, .gettingThere)])
    func aFewQuestionsHoldTheLabelDownOnlyWhenAllAreWrong(_ right: Int, _ questions: Int, _ label: TopicStrength) throws {
        var evidence = Evidence()
        evidence.session(noon(1), right: Array(ids(1...right + 1).prefix(right)), wrong: ids(right + 1...questions))
        evidence.session(noon(1), hinted: ["q9"])
        for card in 1...8 { evidence.card("t\(card)", typedRight, noon(card <= 4 ? 2 : 3)) }
        #expect(try evidence.enzymes().questions == Tally(correct: right, total: questions) && evidence.enzymes().strength == label)
    }

    @Test func showingACardsAnswerIsNotRight() throws {
        var evidence = Evidence()
        for day in 1...2 { for card in 1...5 { evidence.card("t\(card)", typedRight, noon(day)) } }
        #expect(try evidence.enzymes().strength == .strong)
        // Shown after an answer that day, which still stands.
        evidence.card("t1", .shown, noon(2, 30))
        #expect(try evidence.enzymes().strength == .strong)
        for day in 5...7 { for card in 1...5 { evidence.card("t\(card)", .shown, noon(day)) } }
        let standing = try evidence.enzymes()
        #expect(standing.cards == Tally(correct: 0, total: 5) && standing.strength == .needsWork && standing.rightDays == 0 && standing.missed.count == 5)
        #expect(standing.rewatch?.days == 3)

        // Amino acid cards too, but a skip shows nothing.
        evidence = Evidence()
        evidence.observations = [
            attempt("o1", topic: "enzymes", card: "x", right, noon(1)), attempt("o2", topic: "enzymes", card: "y", .revealed, noon(1)),
            attempt("o3", topic: "enzymes", card: "x", .skipped, noon(2)),
        ]
        #expect(try evidence.enzymes().cards == Tally(correct: 1, total: 2))
        evidence.observations.append(attempt("o4", topic: "enzymes", card: "x", .revealed, noon(2, 1)))
        #expect(try evidence.enzymes().cards == Tally(correct: 0, total: 2))
    }

    @Test func aRetryJustAfterMidnightDoesNotReplaceAMiss() throws {
        // 23:50 in New York, then 00:05 and 05:50.
        let (late, early, morning) = (moment("2026-12-02T04:50:00Z"), moment("2026-12-02T05:05:00Z"), moment("2026-12-02T10:50:00Z"))
        var evidence = Evidence()
        for card in 1...5 { evidence.card("t\(card)", typedWrong, late) }
        evidence.observations = [attempt("o1", topic: "enzymes", card: "x", wrong, late), attempt("o2", topic: "enzymes", card: "x", right, early)]
        var rested = evidence
        for card in 1...5 { evidence.card("t\(card)", typedRight, early) }
        #expect(try evidence.enzymes().cards == Tally(correct: 0, total: 6))
        for card in 1...5 { rested.card("t\(card)", typedRight, morning) }
        #expect(try rested.enzymes().cards == Tally(correct: 5, total: 6))
        // A question answered right never comes back, so that answer has to count.
        var question = Evidence()
        question.session(late, wrong: ["q1"])
        question.session(early, right: ["q1"])
        #expect(try question.enzymes().questions == Tally(correct: 1, total: 1))
    }

    @Test func cardsTakenOutOfTheReviewsAreLeftOut() throws {
        var evidence = Evidence()
        evidence.cardsAreCore = false
        evidence.session(noon(1), right: ids(1...5))
        for card in 1...4 {
            evidence.facts.set(.added, "t\(card)", noon(1))
            evidence.card("t\(card)", typedWrong, noon(2))
        }
        #expect(try evidence.enzymes().strength == .needsWork)
        for card in 1...4 { evidence.facts.set(.added, "t\(card)", nil) }
        #expect(try evidence.enzymes().answers == Tally(correct: 5, total: 5) && !evidence.enzymes().needsAttention)
    }

    @Test func skippedCardsAreLeftOut() throws {
        var evidence = Evidence()
        evidence.card("t1", typedWrong, noon(1))
        evidence.card("t2", typedWrong, noon(2))
        #expect(try evidence.enzymes().rewatch != nil)
        for card in ["t1", "t2"] { evidence.facts.set(.known, card, noon(3)) }
        let standing = try evidence.enzymes()
        #expect(standing.rewatch == nil && standing.answers == Tally() && standing.missed.isEmpty && standing.isCovered)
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

    @Test func anAnswerHasItsOwnDayWhenASessionIsPickedUpLater() throws {
        // Started at 23:00 in New York.
        var evidence = Evidence()
        evidence.session(moment("2026-12-02T04:00:00Z"), right: ids(1...5))
        func answer(_ id: String, _ at: StudyMoment) { evidence.bank.uses.append(QuestionUse(sessionID: "s0", questionID: id, optionID: "a", used: at)) }
        // 04:50 is later the same sitting. 05:00 is not.
        answer("q6", moment("2026-12-02T09:50:00Z"))
        #expect(try evidence.enzymes().rightDays == 1)
        answer("q7", moment("2026-12-02T10:00:00Z"))
        #expect(try evidence.enzymes().rightDays == 2 && evidence.enzymes().strength == .strong)

        // One session at 20:00 and another at 23:30, still going at 02:10.
        var evening = Evidence()
        evening.session(moment("2026-12-02T01:00:00Z"), right: ids(1...5))
        evening.session(moment("2026-12-02T07:10:00Z"), started: moment("2026-12-02T04:30:00Z"), right: ["q6"])
        #expect(try evening.enzymes().rightDays == 1)

        // One session with no end, picked up on eight days, with an exam before the last three.
        var freestyle = Evidence()
        freestyle.session(noon(1), right: ["q1"])
        for day in 2...8 { freestyle.bank.uses.append(QuestionUse(sessionID: "s0", questionID: "q\(day)", optionID: "a", used: noon(day))) }
        freestyle.mistake("enzymes", exam: 5, logged: noon(5))
        #expect(try freestyle.enzymes().rightDays == 8 && freestyle.enzymes().examMistakes == 0)
    }

    @Test func daysCountOnlyForWhatIsRightNow() throws {
        var evidence = Evidence()
        evidence.card("t1", typedRight, noon(1))
        evidence.card("t2", typedRight, noon(1))
        evidence.card("t1", typedWrong, noon(8))
        evidence.card("t2", typedWrong, noon(8))
        for card in 3...10 { evidence.card("t\(card)", typedRight, noon(8)) }
        var standing = try evidence.enzymes()
        #expect(standing.cards == Tally(correct: 8, total: 10) && standing.rightDays == 1 && standing.strength == .gettingThere)
        // Right again, a card brings its earlier days back.
        evidence.card("t1", typedRight, noon(8, 30))
        #expect(try evidence.enzymes().rightDays == 1, "the same day is only a repeat")
        evidence.card("t1", typedRight, noon(9))
        standing = try evidence.enzymes()
        #expect(standing.rightDays == 3 && standing.strength == .strong)
        // Cards that newer ones have pushed out of the label don't count either.
        for card in 11...20 { evidence.card("t\(card)", typedRight, noon(10)) }
        #expect(try evidence.enzymes().rightDays == 1)
    }

    @Test func oneRightThenFourTheNextDayIsStrong() throws {
        var evidence = Evidence()
        evidence.questions = Array(evidence.questions.prefix(5))
        evidence.session(noon(1), right: ["q1"], wrong: ids(2...5))
        evidence.session(noon(2), right: ids(2...5))
        #expect(try evidence.enzymes().strength == .strong)
    }

    @Test func rightOnOneDayWithNothingLeftIsRightSoFar() throws {
        var evidence = Evidence()
        evidence.cardsAreCore = false
        evidence.questions = Array(evidence.questions.prefix(5))
        evidence.session(noon(1), right: ids(1...5))
        #expect(try evidence.enzymes().strength == .rightSoFar && evidence.strengths().toWorkOn.isEmpty)
        // A new question, one that comes back, or a typed card in the reviews can still check it.
        var more = evidence
        more.questions.append(sum("q6", topic: "enzymes"))
        #expect(try more.enzymes().strength == .gettingThere)
        more.bank.flags["q6"] = noon(1)
        #expect(try more.enzymes().strength == .rightSoFar, "hidden")
        more = evidence
        more.facts.set(.added, "t1", noon(1))
        #expect(try more.enzymes().strength == .gettingThere)
        more.facts.set(.known, "t1", noon(1))
        #expect(try more.enzymes().strength == .rightSoFar)
        // Four of five right, and the last comes back tomorrow.
        var missed = Evidence()
        missed.questions = evidence.questions
        missed.session(noon(1), right: ids(1...4), wrong: ["q5"])
        #expect(try missed.enzymes().strength == .gettingThere)
        missed.session(noon(2), right: ["q5"])
        #expect(try missed.enzymes().strength == .strong)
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

    @Test func rewatchingNeedsTwoDifferentMisses() throws {
        var evidence = Evidence()
        evidence.session(noon(1), wrong: ["q1"])
        evidence.session(noon(2), wrong: ["q1"])
        #expect(try evidence.enzymes().rewatch == nil && evidence.enzymes().answers == Tally(correct: 0, total: 1))
        var other = evidence
        other.card("t1", typedWrong, noon(2))
        #expect(try other.enzymes().rewatch?.days == 2)
        evidence.mistake("enzymes", exam: 5, logged: noon(5))
        #expect(try evidence.enzymes().rewatch?.days == 3, "a question missed on an exam is another one")
    }

    @Test func aDismissedSuggestionWaitsForANewMissOnALaterDay() throws {
        var evidence = Evidence()
        evidence.session(noon(1), wrong: ids(1...3))
        evidence.session(noon(2), wrong: ids(1...3))
        evidence.dismissed = ["enzymes": noon(2).localDay]
        #expect(try evidence.enzymes().rewatch == nil)
        evidence.session(noon(2, 30), wrong: ["q4"])
        // 00:10 the same night.
        evidence.session(moment("2026-12-03T05:10:00Z"), wrong: ["q5"])
        #expect(try evidence.enzymes().rewatch == nil && evidence.enzymes().strength == .needsWork, "only the suggestion is dismissed")
        var exam = evidence
        exam.mistake("enzymes", exam: 2, logged: noon(4))
        #expect(try exam.enzymes().rewatch == nil)
        exam.mistake("enzymes", exam: 4, logged: noon(4))
        #expect(try exam.enzymes().rewatch != nil)
        evidence.session(noon(3), right: ["q6"])
        #expect(try evidence.enzymes().rewatch == nil)
        evidence.session(noon(4), wrong: ["q7"])
        #expect(try evidence.enzymes().rewatch?.days == 4)
        // With four or fewer answers the suggestion is the only reason the topic is listed, and dismissing it keeps the topic.
        var few = Evidence()
        few.session(noon(1), wrong: ids(1...2))
        few.session(noon(2), wrong: ids(3...4))
        few.dismissed = ["enzymes": noon(2).localDay]
        #expect(try few.enzymes().rewatch == nil && few.enzymes().isRewatchDismissed && few.strengths().toWorkOn.map(\.id) == ["enzymes"])
        few.session(noon(3), right: ids(1...4))
        #expect(try !few.enzymes().isRewatchDismissed && !few.enzymes().needsAttention)
        evidence.dismissed = ["cells": noon(9).localDay]
        #expect(try evidence.enzymes().rewatch != nil)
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

    @Test func aLaterLessonClearsAnExamMistake() throws {
        var evidence = Evidence()
        // Every question was used up before the exam.
        evidence.questions = Array(evidence.questions.prefix(5))
        evidence.session(noon(1), right: ids(1...5))
        evidence.mistake("enzymes", exam: 5, logged: noon(5))
        #expect(try evidence.enzymes().examMistakes == 1)
        evidence.curriculum.topics = [Topic(id: "enzymes")]
        evidence.observations = [exposure("l1", "enzymes", noon(5, 50))]
        #expect(try evidence.enzymes().examMistakes == 1, "the exam's own day")
        evidence.observations.append(exposure("l2", "enzymes", noon(6)))
        #expect(try evidence.enzymes().examMistakes == 0 && !evidence.enzymes().needsAttention)
        evidence.mistake("enzymes", exam: 12, logged: noon(12))
        #expect(try evidence.enzymes().examMistakes == 1 && evidence.enzymes().exams == 1, "a later exam is still open")
    }

    @Test func enoughRightAnswersSinceAnExamClearItForGood() throws {
        var evidence = Evidence()
        evidence.mistake("enzymes", exam: 5, logged: noon(5))
        evidence.session(noon(6), right: ids(1...4))
        #expect(try evidence.enzymes().examMistakes == 1, "four are too few")
        var poor = Evidence()
        poor.mistake("enzymes", exam: 5, logged: noon(5))
        poor.session(noon(6), wrong: ["q5", "q6"])
        poor.session(noon(6, 30), right: ids(1...4))
        #expect(try poor.enzymes().examMistakes == 1, "four of six")
        evidence.session(noon(6, 30), wrong: ["q5"])
        #expect(try evidence.enzymes().examMistakes == 0, "four of five")
        // Later misses, new questions and a card added to the reviews leave it cleared.
        evidence.session(noon(6, 40), wrong: ids(6...10))
        evidence.questions.append(sum("q31", topic: "enzymes"))
        evidence.cardsAreCore = false
        evidence.facts.set(.added, "t1", noon(7))
        #expect(try evidence.enzymes().examMistakes == 0)
        evidence.mistake("enzymes", exam: 12, logged: noon(12))
        #expect(try evidence.enzymes().examMistakes == 1 && evidence.enzymes().lastExam == noon(12).localDay)

        // Cards that cleared it and were then skipped.
        var cards = Evidence()
        cards.mistake("enzymes", exam: 5, logged: noon(5))
        for card in 1...5 { cards.card("t\(card)", typedRight, noon(6)) }
        cards.facts.set(.known, "t1", noon(7))
        #expect(try cards.enzymes().examMistakes == 0 && cards.enzymes().cards == Tally(correct: 4, total: 4))
    }

    @Test func theNightAfterAnExamIsStillItsDay() throws {
        // 00:10 in New York on the 6th, then 06:10.
        let (night, morning) = (moment("2026-12-06T05:10:00Z"), moment("2026-12-06T11:10:00Z"))
        var evidence = Evidence()
        evidence.mistake("enzymes", exam: 5, logged: noon(5))
        var missed = evidence
        missed.session(night, wrong: ["q1"])
        #expect(try missed.enzymes().rewatch == nil)
        missed.session(morning, wrong: ["q2"])
        #expect(try missed.enzymes().rewatch?.days == 2)

        evidence.session(night, right: ["q1"])
        evidence.session(noon(7), right: ["q2"])
        #expect(try evidence.enzymes().examMistakes == 1)
        evidence.session(noon(8), right: ["q3"])
        #expect(try evidence.enzymes().examMistakes == 0)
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
