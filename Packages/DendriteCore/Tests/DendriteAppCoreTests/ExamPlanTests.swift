import DendriteCore
import DendriteStoreSQLite
import Foundation
import Testing
@testable import DendriteAppCore

/// Made-up exams. The clock starts on Wednesday, December 30, 2026.
@MainActor struct ExamPlanTests {
    let clock = StudyClock()
    let store = InMemoryStudyStore()

    private func study(_ store: (any StudyStore)? = nil) throws -> StudyModel {
        try StudyModel(store: store ?? self.store, deck: StudyModel.bundledDeck(), now: { [clock] in clock.now })
    }
    private func day(_ text: String) -> LocalDay { LocalDay(text)! }
    private func answer(_ recall: RecallSession, _ exercise: RecallExercise = .name, right: Bool = true) {
        if recall.card == nil { recall.start(topicID: AminoAcidDeck.topicID, exercise, length: 20) }
        recall.answerAndMoveOn(right)
    }
    private func solve(_ lesson: Lesson, _ study: StudyModel, missing: Int = 0) {
        let tutor = TutorModel(lesson, study: study, service: FakeTutor())
        for (index, step) in lesson.steps.enumerated() {
            if index < missing { tutor.answer(step, step.options.first { $0.id != step.item.keyID }!.id) }
            tutor.answer(step, step.item.keyID)
        }
    }

    // MARK: Exams

    @Test func aNewPlanIsEmptyAndExamsCanBeAddedRenamedMovedAndDeleted() throws {
        let plan = ExamPlanModel(study: try study())
        #expect(plan.exams.isEmpty && plan.next == nil && store.setting(ExamPlanModel.key) == nil)
        plan.add(" Trial\nA ", on: day("2027-01-09"))
        plan.add("Trial B", on: day("2027-01-16"))
        plan.add("Trial C", on: day("2027-01-02"))
        #expect(plan.exams.map(\.name) == ["Trial C", "Trial A", "Trial B"] && plan.next?.name == "Trial C")
        let id = try #require(plan.exams.first).id
        plan.move(id, to: day("2027-02-06"))
        plan.rename(id, "Moved")
        plan.rename(id, "  ")
        #expect(plan.exams.map(\.name) == ["Trial A", "Trial B", "Moved"])
        plan.delete(try #require(plan.next).id)
        #expect(plan.exams.map(\.name) == ["Trial B", "Moved"])
        plan.add(" ", on: day("2027-03-01"))
        #expect(plan.exams.last?.name == "Practice exam")
        #expect(ExamPlanModel(study: try study()).plan == plan.plan, "a relaunch shows the same")
    }

    @Test func theNextEntryIsFilledIn() throws {
        let plan = ExamPlanModel(study: try study())
        #expect(plan.suggestedDay == day("2027-01-02") && plan.suggestedDay.weekday == "Saturday" && plan.suggestedName == "Practice exam 1")
        for _ in 1...3 { plan.add(plan.suggestedName, on: plan.suggestedDay) }
        #expect(plan.exams.map(\.name) == ["Practice exam 1", "Practice exam 2", "Practice exam 3"])
        #expect(plan.exams.map(\.day.description) == ["2027-01-02", "2027-01-09", "2027-01-16"])
        plan.add("Trial 9", on: day("2027-01-30"))
        #expect(plan.suggestedDay == day("2027-02-13") && plan.suggestedName == "Trial 10")
        // On a Saturday, the first suggestion is the next one.
        clock.advance(days: 3)
        #expect(ExamPlanModel(study: try study(InMemoryStudyStore())).suggestedDay == day("2027-01-09"))
    }

    @Test func examsOnOrAfterTheMCATAndSameDayClashesArePointedOutOnly() throws {
        let study = try study()
        let plan = ExamPlanModel(study: study)
        #expect(plan.notices(for: day("2027-03-18")).isEmpty)
        #expect(plan.notices(for: day("2027-03-19")) == ["This is the day of your MCAT."])
        #expect(plan.notices(for: day("2027-03-20")) == ["This is after your MCAT on March 19."])
        plan.add("Trial A", on: day("2027-03-20"))
        plan.add("Trial B", on: day("2027-03-20"))
        #expect(plan.exams.map(\.name) == ["Trial A", "Trial B"], "saved, in the order added")
        #expect(plan.notices(for: day("2027-03-20"), except: plan.exams[0].id) == ["This is after your MCAT on March 19.", "Same day as Trial B."])
        plan.moveMCAT(to: day("2027-04-02"))
        #expect(study.preferences.examDay == "2027-04-02" && plan.notices(for: day("2027-03-20"), except: plan.exams[0].id) == ["Same day as Trial B."])
    }

    @Test func daysLeftFollowTheLocalDay() throws {
        let plan = ExamPlanModel(study: try study())
        plan.add("Trial", on: day("2027-01-01"))
        #expect(plan.countdown(to: day("2027-01-01")) == "2 days left")
        // 23:59, then midnight, in New York.
        clock.date = try Date("2026-12-31T04:59:00Z", strategy: .iso8601)
        plan.refresh()
        #expect(plan.countdown(to: day("2027-01-01")) == "2 days left")
        clock.advance(minutes: 1)
        plan.refresh()
        #expect(plan.countdown(to: day("2027-01-01")) == "Tomorrow")
        // The same instant is still December 30 in Los Angeles, and the exam has not moved.
        clock.zone = try #require(TimeZone(identifier: "America/Los_Angeles"))
        plan.refresh()
        #expect(plan.countdown(to: day("2027-01-01")) == "2 days left" && plan.next?.day == day("2027-01-01"))
        clock.zone = try #require(TimeZone(identifier: "Pacific/Kiritimati"))
        clock.advance(days: 1)
        plan.refresh()
        #expect(plan.countdown(to: day("2027-01-01")) == "Today")
        #expect(String(decoding: try #require(store.setting(ExamPlanModel.key)), as: UTF8.self).contains(#""day":"2027-01-01""#))
    }

    @Test func theDayAfterAnExamMovesOnToTheNext() throws {
        let study = try study()
        let plan = ExamPlanModel(study: study)
        plan.add("Trial 1", on: day("2027-01-02"))
        plan.add("Trial 2", on: day("2027-01-09"))
        #expect(plan.next?.hasSuggestions == true && plan.later[0].goals.isEmpty)
        clock.advance(days: 3)
        plan.refresh()
        #expect(plan.next?.name == "Trial 1" && plan.countdown(to: day("2027-01-02")) == "Today" && plan.past.isEmpty)
        clock.advance(days: 1)
        plan.refresh()
        #expect(plan.next?.name == "Trial 2" && plan.next?.hasSuggestions == false && plan.past.map(\.name) == ["Trial 1"], "no goals on the day after an exam")
        #expect(plan.countdown(to: day("2027-01-02")) == nil)
        clock.advance(days: 1)
        plan.refresh()
        // Practice after an exam does not count toward it.
        answer(topicSession(study, .name))
        #expect(plan.progress(of: plan.past[0].goals[0], in: plan.past[0]).done == 0)
        let next = try #require(plan.next)
        #expect(plan.progress(of: next.goals[0], in: next).done == 1)
        clock.advance(days: 30)
        plan.refresh()
        #expect(plan.next == nil && plan.past.map(\.name) == ["Trial 2", "Trial 1"])
    }

    // MARK: Goals

    @Test func anEmptyHistorySuggestsAStartAndClaimsNothing() throws {
        let goals = try study().suggestedGoals()
        #expect(goals.map(\.title) == ["Recall 5 amino acid structures", "Work through the Gene regulation lesson"])
        #expect(goals.map(\.why) == ["None of the 20 had been recalled when this was set.", "You had not answered its 2 questions when this was set. Hints are fine."])
    }

    @Test func aLoggedLessonAloneChangesNoGoal() throws {
        let study = try study()
        let before = study.suggestedGoals().map(\.title)
        study.logLesson("Gene expression")
        study.logLesson("Amino acids")
        #expect(study.suggestedGoals().map(\.title) == before)
    }

    @Test func missedAndDueCardsAreSuggestedAndCompleteWithoutHelpOnly() throws {
        let study = try study()
        let recall = topicSession(study, .name)
        answer(recall, right: false)
        answer(recall)
        clock.advance(days: 1)
        let plan = ExamPlanModel(study: study)
        plan.add("Trial", on: day("2027-01-09"))
        let goal = try #require(plan.next?.goals.first)
        #expect(goal.title == "Get 2 amino acid structures right" && goal.why == "When this was set: 1 missed last time, 1 due for review.")
        #expect(goal.check?.place == "structure")
        clock.advance(minutes: 1)
        let other = try #require(study.deck.questions[.structure]?.last).item
        study.record(other.grade(.answer(other.acceptedAnswers[0])), topicID: AminoAcidDeck.topicID)
        func done() -> Int { plan.next.map { plan.progress(of: $0.goals[0], in: $0).done } ?? -1 }
        #expect(done() == 0, "another card does not count")
        recall.start(topicID: AminoAcidDeck.topicID, .name, length: 2)
        recall.reveal()
        recall.next()
        #expect(done() == 0, "a shown answer does not count")
        answer(recall)
        recall.retryMissed()
        answer(recall)
        #expect(done() == 2)
        recall.start(topicID: AminoAcidDeck.topicID, .name, length: 2)
        study.record(study.deck.questions[.structure]![0].item.grade(.reveal), topicID: AminoAcidDeck.topicID)
        #expect(done() == 2, "a later miss does not undo it")
    }

    @Test func missedLessonQuestionsNeedAnUnassistedAnswer() throws {
        let study = try study()
        solve(.operons, study, missing: 2)
        let goal = try #require(study.suggestedGoals().dropFirst().first)
        #expect(goal.title == "Retry 2 Operon control questions without help" && goal.check?.items == OperonLesson.steps.prefix(2).map(\.id))
        clock.advance(minutes: 1)
        let tutor = TutorModel(.operons, study: study, service: FakeTutor())
        tutor.startAgain()
        tutor.showHint(OperonLesson.steps[0])
        tutor.answer(OperonLesson.steps[0], OperonLesson.steps[0].item.keyID)
        #expect(study.progress(of: goal, before: day("2027-01-09")).done == 0)
        tutor.answer(OperonLesson.steps[1], OperonLesson.steps[1].item.keyID)
        #expect(study.progress(of: goal, before: day("2027-01-09")).done == 1)
        tutor.startAgain()
        tutor.answer(OperonLesson.steps[0], OperonLesson.steps[0].item.keyID)
        #expect(study.progress(of: goal, before: day("2027-01-09")).isDone)
        #expect(!study.suggestedGoals().contains { $0.title.hasPrefix("Retry") })
    }

    @Test func aStartedLessonIsSuggestedAndFinishingItCountsWithHints() throws {
        let study = try study()
        let tutor = TutorModel(.operons, study: study, service: FakeTutor())
        tutor.answer(OperonLesson.steps[0], OperonLesson.steps[0].item.keyID)
        let goal = try #require(study.suggestedGoals().first)
        #expect(goal.title == "Finish the Operon control lesson" && goal.why.hasPrefix("1 of 6 questions"))
        for step in OperonLesson.steps.dropFirst() { tutor.showHint(step); tutor.answer(step, step.item.keyID) }
        #expect(study.progress(of: goal, before: day("2027-01-09")) == .init(done: 5, needed: 5))
    }

    @Test func theMilestoneMovesFromStructuresToCodesAndThenNothingIsLeft() throws {
        let study = try study()
        let structure = topicSession(study, .name)
        for _ in 0..<18 { answer(structure) }
        #expect(study.suggestedGoals()[0].title == "Recall 2 more amino acid structures" && study.suggestedGoals()[0].why.hasPrefix("18 of the 20"))
        for _ in 0..<2 { answer(structure) }
        #expect(study.suggestedGoals()[0].title == "Recall 5 amino acid codes")
        let code = topicSession(study, .code)
        for _ in 0..<40 { answer(code, .code) }
        Lesson.allCases.forEach { solve($0, study) }
        #expect(study.suggestedGoals().isEmpty)
        let plan = ExamPlanModel(study: study)
        plan.add("Trial", on: day("2026-12-31"))
        #expect(plan.next?.goals.isEmpty == true && plan.goalCount(plan.exams[0]).total == 0)
    }

    @Test func atMostThreeGoalsAreSuggested() throws {
        let study = try study()
        answer(topicSession(study, .code), right: false)
        solve(.geneExpression, study, missing: 1)
        TutorModel(.operons, study: study, service: FakeTutor()).answer(OperonLesson.steps[0], OperonLesson.steps[0].item.keyID)
        #expect(study.suggestedGoals().map { $0.check?.place } == [Lesson.operons.rawValue, "code", "structure"])
    }

    @Test func goalsAreSetOnceWhenTheExamIsNextAndClose() throws {
        let study = try study()
        let plan = ExamPlanModel(study: study)
        plan.add("Trial", on: day("2027-01-14"))
        #expect(plan.next?.goals.isEmpty == true, "15 days away")
        clock.advance(days: 1)
        plan.refresh()
        let goals = try #require(plan.next).goals
        #expect(goals.count == 2)
        let recall = topicSession(study, .name)
        answer(recall, right: false)
        for _ in 0..<5 { answer(recall) }
        clock.advance(days: 2)
        let reopened = ExamPlanModel(study: try self.study())
        let next = try #require(reopened.next)
        #expect(next.goals.map(\.title) == goals.map(\.title) && next.goals.map(\.check) == goals.map(\.check) && next.goals.map(\.isTicked) == [true, false])
        #expect(reopened.goalCount(next) == (1, 2))
    }

    @Test func dismissedGoalsStayAwayUntilBroughtBack() throws {
        let plan = ExamPlanModel(study: try study())
        plan.add("Trial", on: day("2027-01-02"))
        let id = plan.exams[0].id
        plan.exams[0].goals.forEach { plan.dismissGoal($0.id, in: id) }
        #expect(plan.exams[0].activeGoals.isEmpty)
        let reopened = ExamPlanModel(study: try study())
        #expect(reopened.exams[0].activeGoals.isEmpty && reopened.exams[0].goals.count == 2)
        reopened.bringBackGoals(in: id)
        #expect(reopened.exams[0].activeGoals.count == 2)
    }

    @Test func ownGoalsAreAddedEditedTickedAndDeleted() throws {
        let plan = ExamPlanModel(study: try study())
        plan.add("Trial", on: day("2027-01-02"))
        let id = plan.exams[0].id
        plan.addGoal("  ", to: id)
        plan.addGoal("Pack a snack", to: id)
        let (suggested, own) = (plan.exams[0].goals[0], try #require(plan.exams[0].goals.last))
        #expect(plan.exams[0].goals.count == 3 && own.check == nil)
        plan.renameGoal(own.id, in: id, "Pack two snacks")
        plan.toggleGoal(own.id, in: id)
        #expect(plan.exams[0].goals.last?.title == "Pack two snacks" && plan.goalCount(plan.exams[0]) == (1, 3))
        plan.toggleGoal(suggested.id, in: id)
        plan.renameGoal(suggested.id, in: id, "No")
        plan.deleteGoal(suggested.id, in: id)
        #expect(plan.exams[0].goals.first == suggested, "suggested goals follow the history only")
        plan.toggleGoal(own.id, in: id)
        plan.deleteGoal(own.id, in: id)
        #expect(plan.exams[0].goals.count == 2)
    }

    @Test func anEarlierExamAddedLaterTakesOverUntouchedGoals() throws {
        let plan = ExamPlanModel(study: try study())
        plan.add("Second", on: day("2027-01-09"))
        plan.addGoal("Mine", to: plan.exams[0].id)
        plan.add("First", on: day("2027-01-02"))
        #expect(plan.exams.map(\.name) == ["First", "Second"] && plan.exams[0].hasSuggestions)
        #expect(plan.exams[1].goals.map(\.title) == ["Mine"])
        // A dismissed goal means the student has seen them, so they stay.
        plan.dismissGoal(plan.exams[0].goals[0].id, in: plan.exams[0].id)
        plan.add("Zeroth", on: day("2026-12-31"))
        #expect(plan.exams[1].goals.count == 2 && plan.exams[1].activeGoals.count == 1)
    }

    // MARK: Storage

    @Test func erasingRemovesThePlanAndALateSaveCannotBringItBack() throws {
        let study = try study()
        let old = ExamPlanModel(study: study)
        old.add("Trial", on: day("2027-01-02"))
        study.eraseEverything()
        #expect(ExamPlanModel(study: study).exams.isEmpty)
        #expect(!old.add("Late", on: day("2027-01-09")))
        old.refresh()
        #expect(store.setting(ExamPlanModel.key) == nil)
    }

    @Test(arguments: [#"{"version":2,"exams":"new"}"#, #"{"version":1,"exams":[{"id":"a","name":"Trial","day":"2027-02-30","goals":[]}]}"#, "not json"])
    func anUnreadablePlanIsLeftAloneUntilReplaced(saved: String) throws {
        store.saveSetting(ExamPlanModel.key, Data(saved.utf8))
        let plan = ExamPlanModel(study: try study())
        #expect(plan.isUnreadable && plan.exams.isEmpty && !plan.add("Trial", on: day("2027-01-02")))
        plan.refresh()
        #expect(store.setting(ExamPlanModel.key) == Data(saved.utf8))
        plan.startNewPlan()
        #expect(!plan.isUnreadable && plan.add("Trial", on: day("2027-01-02")))
        #expect(try ExamPlanModel(study: study()).exams.map(\.name) == ["Trial"])
    }

    /// A read can fail once, and sharing waits for the plan.
    @Test func aPlanThatCanBeReadAgainComesBack() throws {
        try ExamPlanModel(study: study()).add("Trial", on: day("2027-01-02"))
        let saved = try #require(store.setting(ExamPlanModel.key))
        store.saveSetting(ExamPlanModel.key, Data("not json".utf8))
        let plan = ExamPlanModel(study: try study())
        #expect(plan.isUnreadable)
        store.saveSetting(ExamPlanModel.key, saved)
        plan.refresh()
        #expect(!plan.isUnreadable && plan.exams.map(\.name) == ["Trial"])
    }

    @Test func aBackupCarriesThePlanAndAnOlderOneClearsIt() async throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func open(_ name: String) throws -> StudyModel { try study(SQLiteStudyStore(path: folder.appending(path: name + ".sqlite").path(percentEncoded: false))) }
        func restore(_ source: StudyModel, into target: StudyModel) async throws {
            let file = folder.appending(path: UUID().uuidString)
            try #require(source.store as? SQLiteStudyStore).writeBackup(to: file)
            let model = BackupModel(study: target, folder: folder.appending(path: "work"))
            await model.open(.success(file))
            model.restore()
            #expect(target.generation > 0 && model.notice == nil)
        }
        let (source, target, older) = (try open("source"), try open("target"), try open("older"))
        let saved = ExamPlanModel(study: source)
        saved.add("Trial", on: day("2027-01-02"))
        saved.dismissGoal(saved.exams[0].goals[0].id, in: saved.exams[0].id)
        let replaced = ExamPlanModel(study: target)
        replaced.add("Replaced", on: day("2027-01-05"))
        try await restore(source, into: target)
        #expect(!replaced.add("Late", on: day("2027-01-09")))
        #expect(ExamPlanModel(study: target).plan == saved.plan)
        #expect(ExamPlanModel(study: try open("target")).plan == saved.plan)
        // A backup made before there were plans.
        #expect(try older.store.setting(ExamPlanModel.key) == nil)
        try await restore(older, into: target)
        #expect(ExamPlanModel(study: target).exams.isEmpty && !target.saveFailed)
    }
}
