import DendriteCore
import DendriteStoreSQLite
import Foundation
import SQLite3
import Testing
@testable import DendriteAppCore

/// Goals from session questions, topics to work on and fact cards. Made-up sums and cards. The clock starts on Wednesday, December 30, 2026, at 3 PM.
/// "enzymes" has eight questions, "protein_structure" three and "transcription" two.
@MainActor struct ExamGoalTests {
    let clock = StudyClock()
    let store = InMemoryStudyStore()

    private func launch(cards: Int = 0, rated: Int = 0, starter: StarterBank? = nil) throws -> ScreenModels {
        let file = try JSONSerialization.data(withJSONObject: [
            "schema_version": 1, "category": "1A", "sources": [["id": "s", "title": "Made-up page", "url": "https://openstax.org/made-up"]], "drawings_needed": [],
            "cards": (0..<cards).map { ["id": "1A.t\($0)", "topic": "enzymes", "kind": "typed", "prompt": "Made-up \($0)?", "answer": "Zymogen", "accepted_answers": ["Zymogen"], "explanation": "Made up.", "sources": ["s"], "core": true] as [String: Any] }
                + [["id": "1A.r", "topic": "enzymes", "kind": "reveal", "prompt": "Made-up rated?", "answer": "Zymogen", "explanation": "Made up.", "sources": ["s"], "core": true]]
                + (0..<rated).map { ["id": "1A.r\($0)", "topic": "enzymes", "kind": "reveal", "prompt": "Made-up rated \($0)?", "answer": "Zymogen", "explanation": "Made up.", "sources": ["s"], "core": true] },
        ] as [String: Any])
        let library = cards == 0 ? nil : try CardLibrary(syllabus: #require(CardLibrary.bundledSyllabus()), cardFiles: [file])
        let study = try StudyModel(store: store, deck: StudyModel.bundledDeck(), starter: starter ?? .demo(), factCards: library, now: { [clock] in clock.now })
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
        #expect(GoalChoice.allCases == [.missedQuestions, .topic, .dueCards, .startedLesson, .aminoAcidReview, .newAminoAcids, .missedLessonQuestions, .newLesson])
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
        #expect(goals.map(\.title) == ["Get 5 missed questions right", "Get 3 new questions right on “How enzymes work”", "Get 1 due card right"])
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
        #expect(try progress(launch(), place) == .init(done: 3, needed: 3, wasFinished: true))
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
        #expect(try progress(launch(cards: 6), .dueCards) == .init(done: 1, needed: 6), "an answer just seen is not recalled")
        clock.advance(days: 1)
        try review("1A.t1", .typed("Zymogen", isRight: true))
        #expect(try progress(launch(cards: 6), .dueCards).done == 2)
        // A right answer keeps counting when its card is hidden. A skipped one lowers what is needed only if there are too few left.
        store.setMark(.flagged, "1A.t0", clock.now)
        store.setMark(.known, "1A.t4", clock.now)
        let after = try progress(launch(cards: 6), .dueCards)
        #expect(after.done == 2 && after.missing == 1 && !after.isDone)
    }

    @Test func atMostTenAreAskedForFromAPile() throws {
        for card in 0..<14 { try review("1A.t\(card)", .typed("Zymogen", isRight: true)) }
        clock.advance(days: 1)
        let models = try launch(cards: 14)
        models.exams.add("Trial", on: day("2027-01-09"))
        let check = try #require(goal(models, .dueCards).goal.check)
        #expect(check.needed == 10 && check.items.count == 14)
    }

    /// The tour can open the exams before any screen that shows cards, as after a restore.
    @Test func aCardGoalCanBeOpenedBeforeAnyOtherScreen() throws {
        for card in 0..<14 { try review("1A.t\(card)", .typed("Zymogen", isRight: true)) }
        clock.advance(days: 1)
        try launch(cards: 14).exams.add("Trial", on: day("2027-01-09"))
        let step = try step(launch(cards: 14), .dueCards)
        #expect(step.title == "Open today’s review" && step.note != ExamPlanModel.unreadableNote)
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
        #expect(try progress(models, .missedQuestions).isDone, "it was right when it was given")
        models.practice.bringBack(items[0])
        models.practice.bringBack(items[1])
        #expect(try progress(models, .missedQuestions) == .init(done: 1, needed: 2) && progress(launch(), .missedQuestions) == .init(done: 1, needed: 2), "it was done only because one was hidden")
        #expect(models.exams.next?.goals.map(\.title) == exam.goals.map(\.title) && models.exams.next?.goals.map(\.check) == exam.goals.map(\.check))
    }

    @Test func aGoalWithNothingLeftIsLeftOutOfTheCount() throws {
        let models = try launch()
        try session(models, "enzymes", [false])
        clock.advance(days: 1)
        models.exams.add("Trial", on: day("2027-01-09"))
        let (goal, exam) = try goal(models, .missedQuestions), total = exam.goals.count
        models.practice.hide(try #require(goal.check?.items.first))
        #expect(try progress(models, .missedQuestions).isClosed && !progress(models, .missedQuestions).isDone && models.exams.goalCount(exam).total == total - 1)
        #expect(try step(models, .missedQuestions).title == nil && step(models, .missedQuestions).note == "Nothing is left to do for this goal. Its question was hidden or withdrawn.")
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

    // MARK: Finished stays finished, open stays possible

    @Test(arguments: [FactMark.known, .flagged]) func aFinishedFactGoalSurvivesSkippingAndHiding(mark: FactMark) throws {
        for card in 0..<14 { try review("1A.t\(card)", .typed("Zymogen", isRight: true)) }
        clock.advance(days: 1)
        var models = try launch(cards: 14)
        models.exams.add("Trial", on: day("2027-01-09"))
        let (goal, exam) = try goal(models, .dueCards), items = try #require(goal.check?.items)
        clock.advance(minutes: 1)
        for id in items.prefix(10) { try review(id, .typed("Zymogen", isRight: true)) }
        #expect(try progress(launch(cards: 14), .dueCards).isDone)
        for id in items.prefix(10).suffix(3) { store.setMark(mark, id, clock.now) }
        #expect(try progress(launch(cards: 14), .dueCards).isDone)
        #expect(try progress(launch(cards: 2), .dueCards).isDone, "the cards were withdrawn")
        clock.advance(days: 30)
        models = try launch(cards: 14)
        #expect(models.exams.progress(of: goal, in: exam).isDone)
    }

    /// Reviewed on December 23 and 24 and 27, so it is due on a 7-day interval from then.
    private func onSevenDays(_ id: String) throws {
        let now = clock.date
        for days in [11, 10, 7] {
            clock.date = now - Double(days) * 86_400
            try review(id, .typed("Zymogen", isRight: true))
        }
        clock.date = now
    }

    @Test func aCardMovedPastTheExamByIWasRightLowersTheGoal() throws {
        try onSevenDays("1A.t0")
        try onSevenDays("1A.t1")
        let models = try launch(cards: 2)
        models.exams.add("Trial", on: day("2027-01-04"))
        #expect(try goal(models, .dueCards).goal.check?.needed == 2)
        clock.advance(minutes: 1)
        models.daily.refresh()
        models.daily.text = "other"
        models.daily.check()
        models.daily.claim()
        models.daily.next()
        #expect(try !progress(models, .dueCards).isDone && progress(models, .dueCards).missing == 1)
        #expect(try step(models, .dueCards).title == "Open today’s review")
        models.daily.text = "Zymogen"
        models.daily.check()
        models.daily.next()
        #expect(try progress(models, .dueCards).isDone && step(models, .dueCards).note?.contains("after the exam") == true)
    }

    @Test func aCardAnsweredTooSoonAfterMidnightLowersTheGoal() throws {
        clock.advance(minutes: 8 * 60 + 50) // 11:50 PM
        try review("1A.t0", .typed("Zymogen", isRight: true))
        clock.advance(minutes: 15)
        let models = try launch(cards: 1)
        models.exams.add("Trial", on: day("2027-01-02"))
        #expect(try step(models, .dueCards).title == nil && step(models, .dueCards).note != nil, "an answer now would not count")
        clock.advance(minutes: 6)
        models.daily.refresh()
        models.daily.text = "Zymogen"
        models.daily.check()
        models.daily.next()
        #expect(try progress(models, .dueCards).isClosed && step(models, .dueCards).note?.contains("after the exam") == true)
    }

    @Test func aMissOnTheExamsOwnDayDoesNotFinishAGoal() throws {
        for card in 0..<2 { try review("1A.t\(card)", .typed("Zymogen", isRight: true)) }
        clock.advance(days: 1)
        var models = try launch(cards: 2)
        models.exams.add("Trial", on: day("2027-01-01"))
        clock.advance(days: 1)
        try review("1A.t0", .typed("Zymogen", isRight: true))
        try review("1A.t1", .typed("other", isRight: false))
        models = try launch(cards: 2)
        #expect(try !progress(models, .dueCards).isDone && step(models, .dueCards).note?.contains("after the exam") == true)
        let (goal, exam) = try goal(models, .dueCards)
        clock.advance(days: 5)
        #expect(try !launch(cards: 2).exams.progress(of: goal, in: exam).isDone, "nor does time passing")
    }

    @Test func aCardLeftUntilAfterTheExamDoesNotFinishAGoal() throws {
        for card in 0..<2 { try review("1A.t\(card)", .typed("Zymogen", isRight: true)) }
        clock.advance(days: 1)
        let models = try launch(cards: 2)
        models.exams.add("Trial", on: day("2027-01-01"))
        let (goal, exam) = try goal(models, .dueCards)
        clock.advance(minutes: 1)
        try review("1A.t0", .typed("Zymogen", isRight: true))
        clock.advance(days: 5)
        #expect(try launch(cards: 2).exams.progress(of: goal, in: exam) == .init(done: 1, needed: 2))
    }

    @Test func factGoalsFitTheDailyTime() throws {
        // 110 rated cards wait longer for their interval, so they fill both days.
        clock.advance(days: -4)
        for card in 0..<110 { try review("1A.r\(card)", .rated(.matched)) }
        clock.advance(days: 3)
        for card in 0..<3 { try review("1A.t\(card)", .typed("Zymogen", isRight: true)) }
        clock.advance(days: 1)
        let models = try launch(cards: 3, rated: 110)
        models.exams.add("Trial", on: day("2026-12-31"))
        #expect(try #require(models.exams.next).goals.allSatisfy { $0.check?.place != GoalPlace.dueCards.rawValue })
        // With more days they are expected, but not today.
        models.exams.move(models.exams.exams[0].id, to: day("2027-01-20"))
        models.exams.delete(models.exams.exams[0].id)
        models.exams.add("Later", on: day("2027-01-09"))
        #expect(try goal(models, .dueCards).goal.check?.needed == 3)
        #expect(try step(models, .dueCards).title == nil && step(models, .dueCards).note?.contains("waiting") == true)
    }

    @Test func aCorrectedKeyThatSettlesAQuestionLowersTheGoal() throws {
        var file = try JSONSerialization.jsonObject(with: StarterBank.demoFile("1A", ["enzymes": 8])) as! [String: Any], questions = file["questions"] as! [[String: Any]]
        let key = questions[0]["key"] as! String, wrong = key == "a" ? "b" : "a"
        questions[0]["key"] = wrong
        file["questions"] = questions
        let before = try StarterBank(files: [JSONSerialization.data(withJSONObject: file)])
        var models = try launch(starter: before)
        models.practice.start("enzymes", .freestyle)
        models.practice.answer(key)
        models.practice.next()
        let second = try #require(models.practice.question).content
        models.practice.answer(second.options.first { $0.id != second.keyID }!.id)
        models.practice.finish()
        models.practice.closeReport()
        clock.advance(days: 1)
        models.exams.add("Trial", on: day("2027-01-09"))
        #expect(try goal(models, .missedQuestions).goal.check?.needed == 2)
        models = try launch(starter: StarterBank(files: [StarterBank.demoFile("1A", ["enzymes": 8])]))
        #expect(try progress(models, .missedQuestions).missing == 1)
        try session(models, nil, [true])
        #expect(try progress(models, .missedQuestions).isDone && step(models, .missedQuestions).note?.contains("no longer need") == true)
    }

    @Test func rightAnswersWhileTheClockWasBehindLowerTheGoal() throws {
        let models = try launch()
        try session(models, "enzymes", [false])
        clock.advance(days: 1)
        models.exams.add("Trial", on: day("2027-01-09"))
        clock.date -= 3 * 86_400
        try session(models, nil, [true])
        clock.date += 3 * 86_400
        #expect(try progress(models, .missedQuestions).isClosed && step(models, .missedQuestions).note?.contains("no longer need") == true)
    }

    @Test func theTopicButtonIsForQuestionsThatCount() throws {
        let models = try launch()
        try session(models, "enzymes", [false, false, false, false, false])
        clock.advance(days: 1)
        models.exams.add("Trial", on: day("2027-01-09"))
        let ids = models.practice.bank.questions.filter { $0.topicID == "enzymes" }.map(\.id)
        ids.dropFirst(6).forEach(models.practice.hide)
        clock.advance(minutes: 1)
        // Two missed ones come first, then the only new one.
        try session(models, "enzymes", [true, true, false])
        #expect(models.practice.bank.standing("enzymes", at: clock.now).due > 0)
        #expect(try step(models, .topic("enzymes")).title == nil && step(models, .topic("enzymes")).note?.hasSuffix("The rest come back tomorrow.") == true)
    }

    @Test func retryingAFinishedLessonIsNotNewWork() throws {
        let study = try launch().tutor.lesson, items = study.steps.map(\.id)
        let models = try launch()
        for step in models.tutor.lesson.steps { models.tutor.answer(step, step.item.keyID) }
        let retry = PrepGoal.Check(since: 0, items: items, needed: 1, place: Lesson.geneExpression.rawValue)
        #expect(!models.tutor.lesson.steps.isEmpty && !models.exams.study.addsNewWork(retry))
        #expect(models.exams.study.addsNewWork(.init(since: 0, items: OperonLesson.steps.map(\.id), needed: 1, place: Lesson.operons.rawValue)))
    }

    @Test(arguments: ["fact_reviews", "bank_uses"]) func answersThatCannotBeReadAreNotCalledZero(table: String) throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString), path = folder.appending(path: "study.sqlite").path(percentEncoded: false)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let place = table == "bank_uses" ? GoalPlace.missedQuestions : .dueCards
        let saved = ExamPlan(exams: [PracticeExam(name: "Trial", day: day("2027-01-09"), goals: [PrepGoal(title: "Goal", check: .init(since: 0, items: ["a"], needed: 1, place: place.rawValue))])])
        let study = try StudyModel(store: SQLiteStudyStore(path: path), deck: StudyModel.bundledDeck(), starter: .demo(), factCards: CardLibrary.bundled(nil), now: { [clock] in clock.now })
        try study.store.saveSetting(ExamPlanModel.key, JSONEncoder().encode(saved))
        var database: OpaquePointer?
        #expect(sqlite3_open(path, &database) == SQLITE_OK && sqlite3_exec(database, "ALTER TABLE \(table) RENAME TO gone", nil, nil, nil) == SQLITE_OK)
        sqlite3_close(database)
        let models = ScreenModels(
            study: try StudyModel(store: study.store, deck: study.deck, starter: .demo(), factCards: study.factCards, now: { [clock] in clock.now }), account: Harness().app())
        _ = models.plan
        #expect(try step(models, place).title == nil && step(models, place).note?.contains("can’t be read") == true)
        #expect(models.exams.goalCount(try #require(models.exams.next)).total == 0)
    }

    /// At launch the exams are checked before the review exists. The bank that is loaded already is enough then.
    @Test func theLoadedQuestionsAreNotReadAgainAtLaunch() throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString), path = folder.appending(path: "study.sqlite").path(percentEncoded: false)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let study = try StudyModel(store: SQLiteStudyStore(path: path), deck: StudyModel.bundledDeck(), starter: .demo(), now: { [clock] in clock.now })
        let models = ScreenModels(study: study, account: Harness().app())
        #expect(!models.practice.isUnreadable)
        var database: OpaquePointer?
        #expect(sqlite3_open(path, &database) == SQLITE_OK && sqlite3_exec(database, "ALTER TABLE bank_uses RENAME TO gone", nil, nil, nil) == SQLITE_OK)
        sqlite3_close(database)
        models.exams.refresh()
        #expect(study.goalRecord().bank == nil && models.exams.record.bank != nil)
    }

    @Test func undoingLooksWrongReopensTheGoal() throws {
        let models = try launch()
        try session(models, "enzymes", [false, false])
        clock.advance(days: 1)
        models.exams.add("Trial", on: day("2027-01-02"))
        models.practice.startReview()
        models.practice.answer(try #require(models.practice.question).content.keyID)
        models.practice.next()
        let content = try #require(models.practice.question).content
        models.practice.hide(content.id)
        #expect(try progress(models, .missedQuestions).isDone)
        models.practice.undoHide()
        models.practice.answer(content.options.first { $0.id != content.keyID }!.id)
        #expect(try !progress(models, .missedQuestions).isDone && !progress(launch(), .missedQuestions).isDone)
        #expect(models.exams.next.map(models.exams.goalCount)?.done == 0)
    }

    @Test func undoingIWasRightReopensTheGoal() throws {
        try onSevenDays("1A.t0")
        try onSevenDays("1A.t1")
        let models = try launch(cards: 2)
        models.exams.add("Trial", on: day("2027-01-04"))
        clock.advance(minutes: 1)
        models.daily.refresh()
        models.daily.text = "Zymogen"
        models.daily.check()
        models.daily.next()
        models.daily.text = "other"
        models.daily.check()
        models.daily.claim()
        #expect(try progress(models, .dueCards).isDone)
        models.daily.press("Undo “I was right”")
        #expect(try !progress(models, .dueCards).isDone && !progress(launch(cards: 2), .dueCards).isDone)
        #expect(try step(models, .dueCards).note == "The rest come back tomorrow.")
    }

    @Test func aLoweredGoalStaysDoneOnceTheExamIsOver() throws {
        let models = try launch()
        try session(models, "enzymes", [false, false])
        clock.advance(days: 1)
        models.exams.add("Trial", on: day("2027-01-09"))
        let id = try #require(models.exams.next).id, items = try #require(goal(models, .missedQuestions).goal.check?.items)
        try session(models, nil, [true])
        for item in items { models.practice.hide(item) }
        // Not opened again until after the exam.
        clock.advance(days: 20)
        let later = try launch()
        for item in items { later.practice.bringBack(item) }
        let exam = try #require(later.exams.exam(id)), goal = try #require(exam.goals.first { $0.check?.place == GoalPlace.missedQuestions.rawValue })
        #expect(later.exams.progress(of: goal, in: exam).isDone)
    }

    @Test func aUsedUpReviewMakesWayWhenQuestionsAreDueAgain() throws {
        let models = try launch()
        try session(models, "enzymes", [false, false])
        clock.advance(days: 1)
        models.exams.add("Trial", on: day("2027-01-09"))
        models.practice.startReview()
        for _ in 0..<2 {
            let content = try #require(models.practice.question).content
            models.practice.answer(content.options.first { $0.id != content.keyID }!.id)
            models.practice.next()
        }
        #expect(models.practice.screen == .outOfQuestions(reviews: 0))
        models.practice.refresh()
        #expect(models.practice.screen == .outOfQuestions(reviews: 0), "nothing is due on the same day")
        clock.advance(days: 1)
        models.practice.refresh()
        #expect(models.practice.screen == .report && models.practice.report?.items.count == 2)
        #expect(TodayStep.next(lessons: [], sessions: models.practice, plan: models.plan, examLog: models.examLog) == .reviewDue(2))
        #expect(try step(models, .missedQuestions).title == "Review questions")
        models.practice.startReview()
        #expect(models.practice.question != nil)
    }

    @Test func anExamTooSoonAfterAnotherSaysItGetsNoGoals() throws {
        let models = try launch()
        for date in ["2027-01-05", "2027-01-07", "2027-01-10"] { models.exams.add(date, on: day(date)) }
        #expect(models.exams.exams.map { models.exams.examJustBefore($0)?.name } == [nil, "2027-01-05", nil])
        clock.advance(days: 8)
        models.exams.refresh()
        #expect(models.exams.exam(models.exams.exams[1].id)?.hasSuggestions == false)
    }

    /// Also when noting it right after the answer failed.
    @Test(arguments: [true, false]) func movingTheExamEarlierKeepsAFinishedGoal(isNoted: Bool) throws {
        let models = try launch()
        if !isNoted { _ = models.exams; models.exams.study.onAnswer = {} }
        try session(models, "enzymes", [false])
        clock.advance(days: 1)
        models.exams.add("Trial", on: day("2027-01-09"))
        let id = try #require(models.exams.next).id
        clock.advance(days: 2)
        models.practice.refresh()
        try session(models, nil, [true])
        #expect(try progress(models, .missedQuestions).isDone)
        models.exams.move(id, to: day("2027-01-01"))
        let exam = try #require(models.exams.exam(id)), goal = try #require(exam.goals.first { $0.check?.place == GoalPlace.missedQuestions.rawValue })
        #expect(models.exams.progress(of: goal, in: exam).isDone)
    }

    /// Plays made-up days, then answers everything right until the exam.
    @Test(arguments: 0..<40) func whateverHappensFinishedStaysFinishedAndOpenStaysPossible(seed: Int) throws {
        var random = Seeded(seed: UInt64(seed))
        try log("enzymes", exam: "Old", on: "2026-12-20")
        for card in 0..<12 where Bool.random(using: &random) { try Int.random(in: 0..<3, using: &random) == 0 ? onSevenDays("1A.t\(card)") : review("1A.t\(card)", .typed("Zymogen", isRight: true)) }
        var models = try launch(cards: 12, rated: 4), finished: Set<String> = [], latest = clock.date, trail: [String] = []
        try session(models, "enzymes", (0..<3).map { _ in Bool.random(using: &random) })
        clock.advance(days: 1)
        models.practice.refresh()
        models.exams.add("Trial", on: clock.now.localDay.adding(days: Int.random(in: 4...10, using: &random)))

        func check() {
            for exam in models.exams.exams {
                for goal in exam.goals where goal.check != nil {
                    let progress = models.exams.progress(of: goal, in: exam), step = models.exams.step(for: goal, in: exam)
                    if finished.contains(goal.id) { #expect(progress.isDone, "\(goal.title) un-finished: \(progress) after \(trail.suffix(6))") }
                    if progress.done >= progress.needed { finished.insert(goal.id) }
                    if !progress.isDone { #expect(step.title != nil || step.note != nil, "\(goal.title): \(trail.suffix(6))") }
                }
            }
        }
        func settle() {
            models.practice.refresh(); models.daily.refresh(); models.exams.refresh()
            latest = max(latest, clock.date)
        }
        func answerFact(_ choice: Int) {
            guard let card = models.daily.card else {
                if models.daily.session.card != nil { models.daily.session.answerAndMoveOn(choice != 0) }
                return
            }
            if card.typedItem == nil { models.daily.reveal(); models.daily.rate(choice == 0 ? .missed : .matched); return }
            if choice == 1 { models.daily.reveal(); models.daily.next(); return }
            models.daily.text = choice == 0 || choice == 2 ? "banana" : "Zymogen"
            models.daily.check()
            if choice == 2 { models.daily.claim() }
            models.daily.next()
        }
        func answerQuestion(right: Bool) {
            guard let content = models.practice.question?.content else { return }
            models.practice.answer(right ? content.keyID : content.options.first { $0.id != content.keyID }!.id)
            models.practice.next()
        }
        func endSession() { if models.practice.session?.ended == nil { models.practice.finish() }; models.practice.closeReport() }

        for _ in 0..<60 {
            let action = Int.random(in: 0..<16, using: &random)
            trail.append("\(action) at \(clock.now.localDay)")
            switch action {
            case 0...3: answerFact(Int.random(in: 0..<6, using: &random))
            case 4: models.practice.startReview()
            case 5: models.practice.start("enzymes", .freestyle)
            case 6, 7: answerQuestion(right: Bool.random(using: &random))
            case 8: endSession()
            case 9: if let question = models.practice.bank.questions.randomElement(using: &random) { models.practice.hide(question.id) }
            case 10: if let question = models.practice.bank.hidden.randomElement(using: &random) { models.practice.bringBack(question.id) }
            case 11: models.daily.set(Bool.random(using: &random) ? .known : .flagged, "1A.t\(Int.random(in: 0..<12, using: &random))", Bool.random(using: &random))
            case 12:
                clock.advance(minutes: [5, 30, 400, 700].randomElement(using: &random)!)
                settle()
            case 13:
                clock.advance(days: 1)
                settle()
            case 14:
                if let exam = models.exams.next { models.exams.move(exam.id, to: max(clock.now.localDay, exam.day.adding(days: Int.random(in: -3...3, using: &random)))) }
            default:
                if Int.random(in: 0..<3, using: &random) == 0 { clock.date -= 5_400; settle() } else { models = try launch(cards: 12, rated: 4) }
            }
            check()
        }

        // Whatever is open now can be finished by getting everything right.
        clock.date = max(clock.date, latest)
        clock.advance(days: 1)
        settle()
        guard let exam = models.exams.exams.last(where: \.hasSuggestions), exam.day >= clock.now.localDay else { return }
        models.exams.move(exam.id, to: max(exam.day, clock.now.localDay.adding(days: 2)))
        let id = exam.id
        while let exam = models.exams.exam(id), clock.now.localDay <= exam.day {
            settle()
            endSession()
            let open = exam.goals.filter { [.missedQuestions, .topic("enzymes"), .dueCards].contains(GoalPlace(rawValue: $0.check?.place ?? "")) }
            let before = open.map { models.exams.progress(of: $0, in: exam) }, steps = open.map { models.exams.step(for: $0, in: exam) }
            models.practice.startReview()
            while models.practice.question != nil { answerQuestion(right: true) }
            endSession()
            models.practice.start("enzymes", .freestyle)
            while models.practice.question != nil { answerQuestion(right: true) }
            endSession()
            while models.daily.session.card != nil || models.daily.moreCount > 0 { if models.daily.session.card == nil { models.daily.askForMore() }; answerFact(5) }
            check()
            for (goal, (before, step)) in zip(open, zip(before, steps)) where step.title != nil {
                #expect(models.exams.progress(of: goal, in: exam).done > before.done, "“\(step.title!)” led nowhere for \(goal.title)")
            }
            clock.advance(days: 1)
        }
        clock.advance(days: -1)
        settle()
        let last = try #require(models.exams.exam(id))
        for goal in last.goals where [.missedQuestions, .topic("enzymes"), .dueCards].contains(GoalPlace(rawValue: goal.check?.place ?? "")) {
            let progress = models.exams.progress(of: goal, in: last)
            #expect(progress.isDone || progress.isClosed, "\(goal.title) cannot be finished: \(progress), \(models.exams.step(for: goal, in: last).note ?? "no note")")
        }
        clock.advance(days: 9)
        settle()
        check()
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
        #expect(try step(models, .missedQuestions).title == "Review questions", "a review is not new work")
    }

    // MARK: Buttons

    @Test func eachButtonOpensTheRightPlace() throws {
        try review("1A.t0", .typed("Zymogen", isRight: true))
        let models = try launch(cards: 1), navigation = Navigation()
        try session(models, "enzymes", [false, false, false, false, false])
        clock.advance(days: 1)
        models.exams.add("Trial", on: day("2027-01-09"))
        models.plan.refresh()
        try step(models, .dueCards).run(navigation)
        #expect(navigation.destination == .recall && navigation.screen == .review)
        try step(models, .topic("enzymes")).run(navigation)
        #expect(navigation.screen == .practice && models.practice.suggestedTopicID == "enzymes")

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
            (.missedQuestions, "questions.missed"), (.topic("enzymes"), "topic.enzymes"), (.dueCards, "facts.due"),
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
        #expect(navigation.destination == .recall && navigation.screen == .topic(AminoAcidDeck.topicID, .name))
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

/// The same numbers for the same seed.
private struct Seeded: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed &* 0x9E37_79B9_7F4A_7C15 &+ 1 }
    mutating func next() -> UInt64 {
        state = state &+ 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}
