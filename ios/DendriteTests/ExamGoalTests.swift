import DendriteCore
import Foundation
import Testing
@testable import Dendrite

/// Goals from session questions, topics to work on and fact cards. Made-up sums and cards. The clock starts on Wednesday, December 30, 2026, at 3 PM.
/// "enzymes" has eight questions, "protein_structure" three and "transcription" two.
@MainActor struct ExamGoalTests {
    let clock = StudyClock()
    let store = InMemoryStudyStore()

    private func launch(cards: Int = 0) throws -> ScreenModels {
        let file = try JSONSerialization.data(withJSONObject: [
            "schema_version": 1, "category": "1A", "sources": [["id": "s", "title": "Made-up page", "url": "https://openstax.org/made-up"]], "drawings_needed": [],
            "cards": (0..<cards).map { ["id": "1A.t\($0)", "topic": "enzymes", "kind": "typed", "prompt": "Made-up \($0)?", "answer": "Zymogen", "accepted_answers": ["Zymogen"], "explanation": "Made up.", "sources": ["s"], "core": true] as [String: Any] }
                + [["id": "1A.r", "topic": "enzymes", "kind": "reveal", "prompt": "Made-up rated?", "answer": "Zymogen", "explanation": "Made up.", "sources": ["s"], "core": true]],
        ] as [String: Any])
        let library = cards == 0 ? nil : try CardLibrary(syllabus: #require(CardLibrary.bundledSyllabus()), cardFiles: [file])
        let study = try StudyModel(store: store, deck: StudyModel.bundledDeck(), starter: .demo(), factCards: library, now: { [clock] in clock.now })
        return ScreenModels(study: study, account: Harness().app())
    }
    private func day(_ text: String) -> LocalDay { LocalDay(text)! }

    /// One whole session on a topic, or the review of missed questions. `answers` says whether each is right.
    private func session(_ models: ScreenModels, _ topic: String?, _ answers: [Bool], hinted: Bool = false) throws {
        if let topic { models.practice.start(topic, .freestyle) } else { models.practice.startReview() }
        for (index, isRight) in answers.enumerated() {
            if index > 0 { models.practice.next() }
            let content = try #require(models.practice.question).content
            if hinted { models.practice.showHint() }
            models.practice.answer(isRight ? content.keyID : content.options.first { $0.id != content.keyID }!.id)
        }
        #expect(models.practice.finish())
        models.practice.closeReport()
    }
    private func log(_ topic: String, exam: String, on day: String, _ reason: MistakeReason = .didNotKnow) throws {
        try store.saveMistake(
            ExamMistake(id: UUID().uuidString, examID: exam, section: .bioBiochem, topicID: topic, reason: reason, logged: clock.now),
            on: LoggedExam(id: exam, name: exam, day: self.day(day)))
    }
    private func review(_ id: String, _ response: FactReview.Response) throws {
        try store.append(FactReview(id: UUID().uuidString, cardID: id, response: response, moment: clock.now))
    }
    private func goal(_ models: ScreenModels, _ place: GoalPlace) throws -> (goal: PrepGoal, exam: PracticeExam) {
        let exam = try #require(models.exams.next)
        return (try #require(exam.goals.first { $0.check?.place == place.rawValue }), exam)
    }
    private func progress(_ models: ScreenModels, _ place: GoalPlace) throws -> StudyModel.GoalProgress {
        let (goal, exam) = try goal(models, place)
        return models.exams.progress(of: goal, in: exam)
    }
    private func step(_ models: ScreenModels, _ place: GoalPlace) throws -> ExamPlanModel.GoalStep {
        let (goal, exam) = try goal(models, place)
        return models.exams.step(for: goal, in: exam)
    }

    // MARK: Order

    @Test func theFirstThreeWithSomethingToDoAreChosen() {
        #expect(GoalChoice.allCases == [.missedQuestions, .topic, .factCards, .startedLesson, .aminoAcidReview, .newAminoAcids, .missedLessonQuestions, .newLesson])
        for mask in 0..<(1 << 8) {
            let present = GoalChoice.allCases.enumerated().filter { mask >> $0.offset & 1 == 1 }.map(\.element)
            let options = Dictionary(uniqueKeysWithValues: present.map { ($0, PrepGoal(title: "\($0)")) })
            #expect(GoalChoice.choose(from: options).map(\.title) == present.prefix(3).map { "\($0)" })
        }
    }

    @Test func aTopicFromTheLastExamGoesFirstIfItHasNewQuestions() {
        func topic(_ id: String, _ unused: Int, _ isFromLastExam: Bool) -> GoalChoice.Topic {
            .init(id: id, name: id, unused: unused, isFromLastExam: isFromLastExam)
        }
        #expect(GoalChoice.topic(from: [topic("a", 5, false), topic("b", 5, true), topic("c", 5, true)])?.id == "b")
        #expect(GoalChoice.topic(from: [topic("a", 0, false), topic("b", 0, true), topic("c", 5, false), topic("d", 5, false)])?.id == "c")
        #expect(GoalChoice.topic(from: [topic("a", 0, true)]) == nil && GoalChoice.topic(from: []) == nil)
    }

    @Test func savedAnswersGiveMissedQuestionsThenATopicThenCards() throws {
        var models = try launch(cards: 2)
        try session(models, "enzymes", [false, false, false, false, false])
        try review("1A.t0", .typed("Zymogen", isRight: true))
        try review("1A.r", .rated(.matched))
        clock.advance(days: 1)
        models = try launch(cards: 2)
        models.tutor.showHint(models.tutor.lesson.steps[0])
        models.exams.add("Trial", on: day("2027-01-09"))
        let goals = try #require(models.exams.next).goals
        #expect(goals.map(\.title) == ["Get 5 missed questions right", "Get 3 new questions right on “How enzymes work”", "Type 1 fact card right"])
        #expect(goals[0].why == "5 were due when this was set." && goals[1].why == "It was on your list of topics to work on when this was set.")
        #expect(goals[2].check?.items == ["1A.t0"], "a card the student rates cannot complete a goal")
        clock.advance(minutes: 1)
        try session(models, nil, [true, true])
        #expect(try progress(models, .missedQuestions).done == 2 && progress(models, .topic("enzymes")).done == 0, "a review does not complete two goals")
    }

    @Test func theLatestLoggedExamDecidesTheTopic() throws {
        try log("enzymes", exam: "Old", on: "2026-12-20")
        try log("enzymes", exam: "Older", on: "2026-12-13")
        try log("transcription", exam: "New", on: "2026-12-27")
        try log("protein_structure", exam: "New", on: "2026-12-27", .misread)
        let models = try launch()
        #expect(models.strengths.overview?.toWorkOn.first?.id == "enzymes")
        models.exams.add("Trial", on: day("2027-01-09"))
        let (goal, _) = try goal(models, .topic("transcription"))
        #expect(goal.title == "Get 2 new questions right on “Transcription”", "no more than the topic has left")
        #expect(goal.why == "You logged a question on this from your practice exam on December 27.")
    }

    // MARK: Counting

    @Test func aTopicGoalCountsRightAnswersWithoutAHintSinceItWasSet() throws {
        let models = try launch()
        try session(models, "enzymes", [true])
        try log("enzymes", exam: "Old", on: "2026-12-27")
        let place = GoalPlace.topic("enzymes")
        clock.advance(minutes: 1)
        // The log was written behind the models' backs, so read it again.
        let later = try launch()
        later.exams.add("Trial", on: day("2027-01-02"))
        #expect(try progress(later, place) == .init(done: 0, needed: 3), "an answer from before does not count")
        clock.advance(minutes: 1)
        try session(later, "enzymes", [true], hinted: true)
        try session(later, "enzymes", [false])
        try session(later, "transcription", [true])
        #expect(try progress(later, place).done == 0)
        try session(later, "enzymes", [true, true])
        #expect(try progress(later, place).done == 2)
        #expect(try progress(launch(), place).done == 2, "the same after a relaunch")
        // A new question from a top-up counts too, and later days do.
        clock.advance(days: 1)
        let old = try #require(later.practice.bank.questions.first { $0.topicID == "enzymes" }).content
        let new = SessionQuestion(id: "made.up", subtopic: old.subtopic, prompt: "New sum", options: old.options, keyID: old.keyID, hint: old.hint, explanation: old.explanation, sources: old.sources)
        #expect(try later.practice.add([new], topicID: "enzymes") == 1)
        let session = PracticeSession(id: "s", topicID: "enzymes", length: .freestyle, started: clock.now, ended: clock.now)
        try store.saveSession(session, use: QuestionUse(sessionID: "s", questionID: "made.up", optionID: new.keyID, used: clock.now), hiding: nil)
        #expect(try progress(launch(), place) == .init(done: 3, needed: 3))
    }

    @Test func theExamDayCountsAndTheDayAfterDoesNot() throws {
        try log("enzymes", exam: "Old", on: "2026-12-20")
        let models = try launch(), place = GoalPlace.topic("enzymes")
        models.exams.add("Trial", on: day("2026-12-31"))
        let (goal, exam) = try goal(models, place)
        // 11:59 PM on the exam's day, then midnight.
        clock.advance(days: 1, minutes: 9 * 60 - 1)
        try session(models, "enzymes", [true])
        #expect(models.exams.progress(of: goal, in: exam).done == 1)
        clock.advance(minutes: 1)
        try session(models, "enzymes", [true, true])
        let after = models.exams.progress(of: goal, in: exam)
        #expect(after == .init(done: 1, needed: 3) && !after.isDone)
    }

    @Test func missedQuestionsCountOnceAnsweredRightWithoutAHint() throws {
        let models = try launch()
        try session(models, "enzymes", [false, false, false])
        clock.advance(days: 1)
        models.exams.add("Trial", on: day("2027-01-09"))
        try session(models, nil, [true, false])
        #expect(try progress(models, .missedQuestions) == .init(done: 1, needed: 3))
        try session(models, nil, [true], hinted: true)
        #expect(try progress(models, .missedQuestions).done == 1)
        #expect(try step(models, .missedQuestions).title == nil && step(models, .missedQuestions).note == "The rest come back tomorrow.")
        clock.advance(days: 1)
        models.practice.refresh()
        try session(models, nil, [true, true])
        #expect(try progress(models, .missedQuestions).isDone)
    }

    @Test func factCardsCountOnTheFirstTypedTryOfADay() throws {
        for card in 0..<6 { try review("1A.t\(card)", .typed("Zymogen", isRight: true)) }
        clock.advance(days: 1)
        let models = try launch(cards: 6)
        models.exams.add("Trial", on: day("2027-01-09"))
        clock.advance(minutes: 1)
        try review("1A.t0", .typed("Zymogen", isRight: true))
        try review("1A.t1", .shown)
        try review("1A.t2", .claimed("other"))
        try review("1A.t3", .typed("other", isRight: false))
        clock.advance(minutes: 10)
        try review("1A.t1", .typed("Zymogen", isRight: true))
        try review("1A.t3", .typed("Zymogen", isRight: true))
        #expect(try progress(launch(cards: 6), .factCards) == .init(done: 1, needed: 6), "an answer just seen is not recalled")
        clock.advance(days: 1)
        try review("1A.t1", .typed("Zymogen", isRight: true))
        #expect(try progress(launch(cards: 6), .factCards).done == 2)
        // Hidden and skipped cards stop counting, and the goal needs fewer.
        store.setMark(.flagged, "1A.t0", clock.now)
        store.setMark(.known, "1A.t4", clock.now)
        let after = try progress(launch(cards: 6), .factCards)
        #expect(after == .init(done: 1, needed: 6, missing: 2) && !after.isDone)
    }

    @Test func atMostTenAreAskedForFromAPile() throws {
        for card in 0..<14 { try review("1A.t\(card)", .typed("Zymogen", isRight: true)) }
        clock.advance(days: 1)
        let models = try launch(cards: 14)
        models.exams.add("Trial", on: day("2027-01-09"))
        let check = try #require(goal(models, .factCards).goal.check)
        #expect(check.needed == 10 && check.items.count == 14)
    }

    // MARK: Running out

    @Test func hidingQuestionsLowersWhatAGoalNeedsAndSaysSo() throws {
        let models = try launch()
        try session(models, "enzymes", [false, false])
        clock.advance(days: 1)
        models.exams.add("Trial", on: day("2027-01-09"))
        let (goal, exam) = try goal(models, .missedQuestions), items = try #require(goal.check?.items)
        models.practice.hide(items[1])
        #expect(try progress(models, .missedQuestions) == .init(done: 0, needed: 2, missing: 1))
        try session(models, nil, [true])
        #expect(try progress(models, .missedQuestions).isDone && step(models, .missedQuestions).note == "The rest were hidden or withdrawn.")
        models.practice.hide(items[0])
        let closed = try progress(models, .missedQuestions), count = models.exams.goalCount(exam)
        #expect(closed.isClosed && !closed.isDone && closed.done == 0 && count.total == exam.goals.count - 1)
        #expect(try step(models, .missedQuestions).title == nil && step(models, .missedQuestions).note?.hasPrefix("Nothing is left") == true)
        models.practice.bringBack(items[0])
        models.practice.bringBack(items[1])
        #expect(try progress(models, .missedQuestions) == .init(done: 1, needed: 2))
        #expect(models.exams.next?.goals == exam.goals, "what is saved never changed")
    }

    @Test func aTopicThatRunsOutIsHandled() throws {
        try log("transcription", exam: "Old", on: "2026-12-27")
        let models = try launch(), place = GoalPlace.topic("transcription")
        models.exams.add("Trial", on: day("2027-01-09"))
        let ids = models.practice.bank.questions.filter { $0.topicID == "transcription" }.map(\.id)
        try session(models, "transcription", [false, false])
        #expect(try step(models, place).title == nil && step(models, place).note == "The rest come back tomorrow.")
        models.practice.hide(ids[0])
        clock.advance(days: 1)
        #expect(try step(models, place).title == "Practice this topic")
        try session(models, "transcription", [true])
        #expect(try progress(models, place) == .init(done: 1, needed: 2, missing: 1) && progress(models, place).isDone)
    }

    @Test func aQuestionSettledBeforeTheGoalIsNotLeftForIt() throws {
        try session(launch(), "enzymes", [true])
        try log("enzymes", exam: "Old", on: "2026-12-30")
        clock.advance(days: 2)
        let models = try launch(), place = GoalPlace.topic("enzymes")
        models.exams.add("Trial", on: day("2027-01-09"))
        let open = models.practice.bank.unsettled.filter { $0.topicID == "enzymes" }.map(\.id)
        #expect(open.count == 7)
        open.dropFirst().forEach(models.practice.hide)
        #expect(try progress(models, place) == .init(done: 0, needed: 3, missing: 2))
    }

    // MARK: Days without new work

    @Test func noGoalsAreMadeOnAnExamDayOrTheDayAfter() throws {
        let models = try launch()
        models.exams.add("Today", on: day("2026-12-30"))
        models.exams.add("Next", on: day("2027-01-06"))
        #expect(models.exams.exams.allSatisfy { !$0.hasSuggestions })
        clock.advance(days: 1)
        models.exams.refresh()
        #expect(models.exams.next?.name == "Next" && models.exams.next?.hasSuggestions == false && models.exams.isRestDay)
        clock.advance(days: 1)
        models.exams.refresh()
        #expect(models.exams.next?.hasSuggestions == true && !models.exams.isRestDay)
    }

    @Test func goalsWithNewWorkRestOnAnExamDay() throws {
        let models = try launch()
        try session(models, "enzymes", [false, false, false, false, false])
        clock.advance(days: 1)
        models.exams.add("Trial", on: day("2027-01-01"))
        #expect(try step(models, .topic("enzymes")).title == "Practice this topic")
        #expect(try step(models, .aminoAcids(.structure)).title == "Practice amino acids")
        clock.advance(days: 1)
        models.exams.refresh()
        models.practice.refresh()
        for place in [GoalPlace.topic("enzymes"), .aminoAcids(.structure)] {
            #expect(try step(models, place).title == nil && step(models, place).note == "Nothing new today, because you have a practice exam.")
        }
        #expect(try step(models, .missedQuestions).title == "Review missed questions", "a review is not new work")
    }

    // MARK: Buttons

    @Test func eachButtonOpensTheRightPlace() throws {
        try review("1A.t0", .typed("Zymogen", isRight: true))
        let models = try launch(cards: 1), navigation = Navigation()
        try session(models, "enzymes", [false, false, false, false, false])
        clock.advance(days: 1)
        models.exams.add("Trial", on: day("2027-01-09"))
        _ = models.facts
        models.facts.refresh()
        try step(models, .factCards).run(navigation)
        #expect(navigation.destination == .recall && navigation.showsFacts)
        try step(models, .topic("enzymes")).run(navigation)
        #expect(navigation.showsPractice && models.practice.suggestedTopicID == "enzymes")

        models.practice.start("transcription", .five)
        #expect(try step(models, .topic("enzymes")).title == "Finish your open session")
        #expect(try step(models, .missedQuestions).note == "You have a session open on Transcription.")
        models.practice.finish()
        models.practice.closeReport()
        try step(models, .missedQuestions).run(navigation)
        #expect(models.practice.session?.coversAllTopics == true && models.practice.screen == .question)
        #expect(try step(models, .missedQuestions).title == "Resume")
    }

    @Test func placesAreSavedTheSameWayForever() {
        let places: [(GoalPlace, String)] = [
            (.lesson(.operons), "lesson.operons"), (.lesson(.geneExpression), "lesson.gene_expression"), (.aminoAcids(.structure), "structure"), (.aminoAcids(.code), "code"),
            (.missedQuestions, "questions.missed"), (.topic("enzymes"), "topic.enzymes"), (.factCards, "facts.due"),
        ]
        for (place, text) in places { #expect(place.rawValue == text && GoalPlace(rawValue: text) == place) }
        #expect(GoalPlace(rawValue: "later") == nil)
    }

    // MARK: Goals saved before

    /// A plan as version 0.1.3 wrote it, with two suggested goals and one of the student's own.
    private static let old = #"{"version":1,"exams":[{"id":"e","name":"Trial","day":"2027-01-09","goals":[{"id":"a","title":"Recall 2 amino acid structures","why":"None of the 20 had been recalled when this was set.","check":{"since":0,"items":["aa.asp.structure_to_name","aa.lys.structure_to_name"],"needed":2,"allowsHelp":false,"place":"structure"},"isTicked":false,"isDismissed":false},{"id":"b","title":"Work through the Operon control lesson","why":"Old words.","check":{"since":0,"items":["\#(OperonLesson.steps[0].id)"],"needed":1,"allowsHelp":true,"place":"lesson.operons"},"isTicked":false,"isDismissed":false},{"id":"c","title":"Mine","why":"","isTicked":true,"isDismissed":false}]}]}"#

    @Test func goalsFromAnOlderVersionKeepTheirWordingAndProgress() throws {
        store.saveSetting(ExamPlanModel.key, Data(Self.old.utf8))
        let models = try launch()
        // There is plenty else to suggest now.
        try session(models, "enzymes", [false, false, false, false, false])
        clock.advance(days: 1)
        models.exams.refresh()
        let exam = try #require(models.exams.next)
        #expect(!models.exams.isUnreadable && exam.goals.map(\.title) == ["Recall 2 amino acid structures", "Work through the Operon control lesson", "Mine"])
        #expect(store.setting(ExamPlanModel.key) == Data(Self.old.utf8), "not even written again")
        models.operons.showHint(OperonLesson.steps[0])
        models.operons.answer(OperonLesson.steps[0], OperonLesson.steps[0].item.keyID)
        #expect(try progress(models, .aminoAcids(.structure)) == .init(done: 0, needed: 2) && progress(models, .lesson(.operons)).isDone)
        #expect(models.exams.goalCount(exam) == (2, 3))
        let navigation = Navigation()
        try step(models, .aminoAcids(.structure)).run(navigation)
        #expect(navigation.destination == .recall && navigation.exercise == .structure)
    }

    @Test func aPlaceFromALaterVersionIsKeptAndSaysSo() throws {
        store.saveSetting(ExamPlanModel.key, Data(Self.old.replacing("\"structure\"", with: "\"later\"").utf8))
        let models = try launch(), exam = try #require(models.exams.next)
        #expect(models.exams.step(for: exam.goals[0], in: exam).title == nil && models.exams.step(for: exam.goals[0], in: exam).note != nil)
        models.exams.addGoal("Rest", to: exam.id)
        #expect(try launch().exams.next?.goals[0].check?.place == "later")
    }

    @Test func aStartedGoalStaysWhenAnEarlierExamIsAdded() throws {
        let models = try launch()
        try session(models, "enzymes", [false, false])
        clock.advance(days: 1)
        models.exams.add("Second", on: day("2027-01-09"))
        let goals = models.exams.exams[0].goals
        clock.advance(minutes: 1)
        try session(models, nil, [true])
        models.exams.add("First", on: day("2027-01-02"))
        #expect(models.exams.exams[1].goals == goals)
    }
}
