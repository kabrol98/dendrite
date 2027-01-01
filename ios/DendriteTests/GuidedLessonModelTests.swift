import DendriteCore
import DendriteStoreSQLite
import Foundation
import SQLite3
import Testing
import UIKit
@testable import Dendrite

/// The guided lessons that ship, answered as on their screen.
@MainActor final class GuidedLessonModelTests {
    let clock = StudyClock()
    let service = FakeTutor()
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    private static let library = CardLibrary.bundled(nil)!
    private static let lessons = GuidedLessonShelf.bundled(library)

    init() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: folder) }

    /// Opening the same name again is a relaunch.
    private func study(_ name: String = "study") throws -> StudyModel {
        try StudyModel(
            store: SQLiteStudyStore(path: folder.appending(path: name + ".sqlite").path(percentEncoded: false)), deck: StudyModel.bundledDeck(),
            groups: StudyModel.bundledGroups(), starter: .bundled(), factCards: Self.library, now: { [clock] in clock.now })
    }
    private func models(_ study: StudyModel) async -> ScreenModels {
        let models = ScreenModels(study: study, account: Harness().app())
        await models.guided.load()
        return models
    }
    private func lesson(_ models: ScreenModels, _ topicID: String = "enzymes") throws -> GuidedLessonModel {
        try #require(models.guided.model("lesson." + topicID))
    }
    private func attempts(_ study: StudyModel) -> [DendriteCore.Attempt] {
        study.history.entries.compactMap { if case .attempt(let attempt) = $0.observation.body { attempt } else { nil } }
    }
    private func share(_ models: ScreenModels, _ topicID: String = "enzymes") throws -> Tally {
        let overview = try #require(models.strengths.overview)
        return try #require((overview.labeled.values.flatMap { $0 } + overview.unlabeled.flatMap(\.rows)).first { $0.id == topicID }).standing.answers
    }

    private func run(_ sql: String) throws {
        var database: OpaquePointer?
        defer { sqlite3_close(database) }
        try #require(sqlite3_open(folder.appending(path: "study.sqlite").path(percentEncoded: false), &database) == SQLITE_OK)
        try #require(sqlite3_exec(database, sql, nil, nil, nil) == SQLITE_OK)
    }

    // MARK: Loading

    @Test func everyLessonComesWithTheApp() async throws {
        let models = await models(try study())
        #expect(models.guided.lessons.count == 139 && models.guided.lessons == Self.lessons)
        let without = models.catalog.topics.map(\.id).filter { models.guided.lesson(on: $0) == nil }
        #expect(without == [FunctionalGroupDeck.topicID])
        #expect(models.guided.open.isEmpty && models.guided.detail(Self.lessons[0]).hasPrefix("Lesson · about "))
    }

    @Test func everyPictureIsInTheApp() {
        let pictures = Self.lessons.flatMap(\.steps).compactMap(\.picture)
        #expect(pictures.count == 40 && pictures.contains(where: \.afterAnswer))
        for picture in pictures { #expect(UIImage(named: picture.name) != nil, "\(picture.name)") }
    }

    @Test func aBrokenLessonLeavesTheOthers() throws {
        let urls = try #require(Bundle.main.urls(forResourcesWithExtension: "json", subdirectory: "lessons")).prefix(3)
        let files = try urls.map { try Data(contentsOf: $0) }
        #expect(GuidedLessonShelf.read(files + [Data("{}".utf8)], Self.library).count == 3)
    }

    // MARK: A step

    @Test func aStepGoesOnOnlyAfterTheAnswer() async throws {
        let study = try study(), model = try lesson(await models(study)), key = model.question.item.keyID
        #expect(model.position == "Step 1 of \(model.lesson.steps.count)" && !model.canCheck && model.canShowHint && !model.canShowAnswer && !model.canGoBack)
        model.next()
        #expect(model.isFirstStep, "nothing is answered")

        let wrong = model.question.options.map(\.id).filter { $0 != key }
        model.pick(wrong[0])
        model.check()
        #expect(model.reply?.kind == .wrong && model.reply?.text.hasPrefix("Not quite") == false && model.wasWrong(wrong[0]) && !model.isSettled)
        #expect(!model.canCheck && model.canShowAnswer)
        model.pick(wrong[0])
        #expect(!model.canCheck, "a crossed out choice can't be picked")
        model.pick(key)
        model.check()
        #expect(model.reply?.kind == .right && model.isSettled && model.isAnswer(key) && !model.canShowHint && !model.canShowAnswer)
        #expect(attempts(study).map(\.response) == [.answered(optionID: wrong[0], isCorrect: false, assistance: .none), .answered(optionID: key, isCorrect: true, assistance: .afterReveal)])

        model.next()
        #expect(model.position.hasPrefix("Step 2") && model.reply == nil && model.canGoBack)
        model.back()
        #expect(model.isFirstStep && model.reply?.kind == .right && model.wasWrong(wrong[0]), "as she left it")
    }

    /// The saved list of topics starts with six, and refuses answers on any other.
    @Test func everyLessonCanSaveAnAnswer() async throws {
        let study = try StudyModel(store: InMemoryStudyStore(), deck: StudyModel.bundledDeck(), factCards: Self.library, now: { [clock] in clock.now })
        let models = await models(study)
        for lesson in Self.lessons { try #require(models.guided.model(lesson.id)).answer(true) }
        #expect(!study.saveFailed && attempts(study).count == 139 && models.guided.open.count == 139)
        #expect(study.title(of: "enzymes") == models.catalog.topic("enzymes")?.name)
    }

    @Test func showingTheAnswerSavesNoAnswer() async throws {
        let study = try study(), model = try lesson(await models(study))
        model.showHint()
        #expect(model.hint == model.question.hint && !model.canShowHint)
        model.answer(false)
        model.showAnswer()
        #expect(model.reply?.kind == .shown && model.reply?.verdict == "The answer." && model.reply?.text.hasPrefix("Yes.") == false && model.isSettled)
        #expect(attempts(study).count == 1)
    }

    // MARK: Saving

    @Test func severalLessonsKeepTheirPlaceAfterARelaunch() async throws {
        let first = await models(try study())
        try lesson(first).answer(true)
        try lesson(first).next()
        try lesson(first).answer(false)
        try lesson(first).showHint()
        try lesson(first, "amino_acids").answer(true)

        let again = await models(try study()), enzymes = try lesson(again)
        #expect(again.guided.open.map(\.topicID) == ["amino_acids", "enzymes"], "the latest first")
        #expect(again.guided.detail(enzymes.lesson) == "Continue: step 2 of \(enzymes.lesson.steps.count)")
        #expect(enzymes.reply?.kind == .wrong && enzymes.hint != nil && !enzymes.isSettled)
        enzymes.back()
        #expect(enzymes.reply?.kind == .right)
        #expect(again.guided.detail(try lesson(again, "fluids").lesson).hasPrefix("Lesson"), "opening one doesn't start it")
    }

    @Test func aReplacedQuestionDoesNotLoseTheRest() async throws {
        let study = try study(), ids = try lesson(await models(study)).lesson.questions.map(\.id)
        let old = GuidedLessonShelf.Place(lessonID: "lesson.enzymes", questionID: "lesson.enzymes.gone", shown: [ids[0]])
        study.save("lessons.open", [old, .init(lessonID: "lesson.gone", questionID: "x")])
        let models = await models(try self.study())
        #expect(models.guided.open.count == 1)
        #expect(try lesson(models).question.id == ids[1])
    }

    @Test func anAnswerThatCannotBeSavedDoesNotShow() async throws {
        let store = FailingStore(), study = try StudyModel(store: store, deck: StudyModel.bundledDeck(), factCards: Self.library, now: { [clock] in clock.now })
        let model = try lesson(await models(study))
        store.failsToAppend = true
        model.answer(true)
        #expect(study.saveFailed && model.reply == nil && model.picked != nil)
    }

    /// Either the answer and the place are both saved, or neither is.
    @Test func anAnswerIsNotSavedWithoutItsPlace() async throws {
        let study = try study(), model = try lesson(await models(study)), question = model.question.id
        try run("CREATE TRIGGER full BEFORE INSERT ON settings WHEN NEW.key = 'lessons.open' BEGIN SELECT RAISE(ABORT, 'full'); END")
        model.answer(true)
        #expect(study.saveFailed && model.reply == nil && model.picked != nil && attempts(study).isEmpty)
        #expect(attempts(try self.study()).isEmpty)

        try run("DROP TRIGGER full")
        model.check()
        let again = try self.study(), resumed = try lesson(await models(again))
        #expect(attempts(again).count == 1 && resumed.question.id == question && resumed.isSettled)
    }

    /// She logged "Nucleic acids" as her own topic before the lesson added the app's.
    @Test func anAddedTopicNeverSharesAName() async throws {
        let study = try study(), models = await models(study)
        #expect(study.logLesson("nucleic acids") && study.logLesson("Nucleic acids (lesson)"))
        let own = try #require(study.topic(named: "Nucleic acids")).id
        try lesson(models, "nucleic_acids").answer(true)
        #expect(own.hasPrefix("user.") && study.topic(named: "Nucleic acids")?.id == own)
        #expect(study.title(of: "nucleic_acids") == "Nucleic acids (lesson 2)" && study.title(of: own) == "nucleic acids")
        #expect(study.history.entries.last?.observation.topicID == "nucleic_acids")
    }

    // MARK: On her own

    @Test func onlyTheFirstAnswersOnHerOwnCount() async throws {
        let study = try study(), models = await models(study), model = try lesson(models)
        model.finishSteps()
        #expect(model.step == nil && model.position == "On your own, 1 of 2" && !model.canShowHint && !model.canShowAnswer && !model.canGoBack)
        #expect(try share(models).total == 0, "steps don't count")
        model.answer(false)
        #expect(model.canShowHint && model.canShowAnswer)
        model.answer(true)
        model.next()
        model.answer(true)
        #expect(try share(models) == Tally(correct: 1, total: 2))
        #expect(!model.isOver)
        model.next()
        #expect(model.isOver && model.right == 1 && model.counted == 2 && model.position == "Done" && model.fraction == 1)
        #expect(models.guided.open.isEmpty)

        model.leave()
        #expect(model.isFirstStep && model.reply == nil && !model.isOver, "fresh the next time")
        model.finish()
        #expect(model.right == 2 && model.counted == 0)
        #expect(try share(models) == Tally(correct: 1, total: 2), "not twice in a day")
        model.leave()
        clock.advance(days: 1)
        model.finish()
        #expect(model.counted == 2)
        #expect(try share(models) == Tally(correct: 2, total: 2))
    }

    /// She went over one of its questions with the answer in view, so that one doesn't count today.
    @Test func aQuestionJustGoneOverDoesNotCountAtTheEnd() async throws {
        let study = try study(), models = await models(study), model = try lesson(models)
        #expect(models.practice.goOver([model.lesson.transfer[0].id]))
        model.finish()
        #expect(model.counted == 1)
        #expect(try share(models).total == model.counted)
    }

    @Test func aFinishedLessonIsGoneAfterARelaunch() async throws {
        try lesson(await models(try study())).finish()
        let models = await models(try study())
        #expect(models.guided.open.isEmpty)
        #expect(try lesson(models).isFirstStep && lesson(models).reply == nil)
    }

    @Test func itsCardsJoinTheReviewAndStart() async throws {
        let study = try study(), models = await models(study), model = try lesson(models), all = model.cards.map(\.id)
        #expect(all == model.lesson.nextCardIDs)
        #expect(study.setMark(.known, all[0], true))
        #expect(model.cards.map(\.id) == Array(all.dropFirst()))
        #expect(model.startCards(in: models.session))
        #expect(models.session.isPaused && models.session.round.cards == Array(all.dropFirst()) && models.session.title == models.plan.name(of: "enzymes"))
        #expect(model.cards.allSatisfy { study.schedule?.isScheduled($0) == true })
    }

    @Test func cardsThatCannotBeAddedOpenNoOtherSession() async throws {
        let study = try study(), models = await models(study)
        let model = try #require(models.guided.lessons.lazy.compactMap { models.guided.model($0.id) }
            .first { $0.cards.contains { study.schedule?.isScheduled($0) == false } })
        models.session.start(topicID: FunctionalGroupDeck.topicID, .name, length: 5)
        let before = models.session.round
        #expect(models.session.isPaused)
        try run("CREATE TRIGGER full BEFORE INSERT ON fact_marks BEGIN SELECT RAISE(ABORT, 'full'); END")
        #expect(!model.startCards(in: models.session) && study.saveFailed && models.session.round == before)
    }

    /// Repeated at 23:50 and finished after midnight.
    @Test func whatCountedStaysTheSameAfterMidnight() async throws {
        clock.date = try Date("2026-12-31T04:40:00Z", strategy: .iso8601)
        let study = try study(), models = await models(study), model = try lesson(models)
        model.finish()
        #expect(model.counted == 2)
        model.leave()
        clock.advance(minutes: 10)
        model.finishSteps()
        model.answer(true)
        model.next()
        model.answer(true)
        clock.advance(minutes: 20)
        model.next()
        #expect(model.isOver && model.counted == 0)
        #expect(try share(models).total == 2)
    }

    // MARK: Older data and privacy

    /// The two older lessons keep their own progress, answers and chat beside the new one on the same topic.
    @Test func olderLessonsAreAsTheyWereLeft() async throws {
        let old = try study()
        TutorModel(study: old, service: service).answer(GeneExpressionLesson.question, "yes")
        let operons = TutorModel(.operons, study: old, service: service)
        operons.answer(OperonLesson.steps[0], OperonLesson.steps[0].item.keyID)
        operons.draft = "What is a repressor?"
        operons.send()
        await operons.task?.value
        let saved = try [Lesson.geneExpression, .operons].map { try old.store.setting($0.rawValue) }

        let study = try study(), models = await models(study), new = try lesson(models, "gene_regulation")
        new.answer(true)
        #expect(models.tutor.progress.answers.count == 1 && models.operons.progress == operons.progress && models.operons.messages == operons.messages)
        #expect(try [Lesson.geneExpression, .operons].map { try study.store.setting($0.rawValue) } == saved)
        #expect(attempts(study).count == 3 && models.guided.open.map(\.id) == [new.lesson.id])
        #expect(TopicLessons.on(new.lesson.topicID) == [.geneExpression, .operons])
    }

    @Test func theTutorIsNotToldAboutGuidedLessons() async throws {
        let study = try study(), models = await models(study), model = try lesson(models, "gene_regulation")
        model.finish(right: false)
        #expect(study.tutorNotes.isEmpty)
        models.tutor.answer(GeneExpressionLesson.question, "yes")
        #expect(study.tutorNotes.count == 1)
    }

    private func backup(_ study: StudyModel) async throws -> URL {
        let model = BackupModel(study: study, folder: folder.appending(path: "work"))
        await model.prepare()
        let saved = folder.appending(path: UUID().uuidString)
        try FileManager.default.copyItem(at: #require(model.document).url, to: saved)
        model.finishSaving(saved: true)
        return saved
    }
    private func restore(_ file: URL, into study: StudyModel) async {
        let model = BackupModel(study: study, folder: folder.appending(path: "work"))
        await model.open(.success(file))
        model.restore()
    }

    @Test func backupsCarryThePlaceInALesson() async throws {
        let old = try study("old")
        try lesson(await models(old)).answer(false)
        let file = try await backup(old), new = try study("new")
        await restore(file, into: new)
        #expect(new.generation == 1)
        #expect(try lesson(await models(new)).reply?.kind == .wrong)
    }

    @Test func aBackupFromBeforeGuidedLessonsRestores() async throws {
        let old = try study("old")
        TutorModel(.operons, study: old, service: service).answer(OperonLesson.steps[0], OperonLesson.steps[0].item.keyID)
        #expect(try old.store.setting("lessons.open") == nil)
        let file = try await backup(old), new = try study("new"), before = await models(new)
        try lesson(before).answer(true)
        await restore(file, into: new)
        let after = await models(new)
        #expect(new.generation == 1 && after.guided.open.isEmpty && after.operons.solvedCount == 1 && attempts(new).count == 1)
        try lesson(before).answer(false)
        #expect(attempts(new).count == 1 && after.guided.open.isEmpty, "a screen from before the restore writes nothing")
    }

    // MARK: Getting around

    @Test func closingLeadsBackToWhereItWasOpened() async throws {
        let navigation = Navigation(), lesson = Self.lessons[0]
        navigation.openTopic(lesson.topicID)
        navigation.open(lesson)
        #expect(navigation.screen == .guidedLesson(lesson.id) && navigation.destination == .tutor)
        navigation.back()
        #expect(navigation.screen == .topic(lesson.topicID) && navigation.destination == .recall)
    }
}

private extension GuidedLessonModel {
    /// A choice that hasn't been tried yet, then Check.
    func answer(_ isRight: Bool) {
        let key = question.item.keyID
        pick(isRight ? key : question.options.map(\.id).first { $0 != key && !wasWrong($0) }!)
        check()
    }
    func finishSteps() { for _ in lesson.steps where step != nil { answer(true); next() } }
    func finish(right: Bool = true) {
        finishSteps()
        for _ in lesson.transfer where !isOver { if !right { answer(false) }; answer(true); next() }
        #expect(isOver, "\(position), \(String(describing: reply)), picked \(String(describing: picked))")
    }
}
