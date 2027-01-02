import DendriteCore
import DendriteStoreSQLite
import Foundation
import Testing
@testable import DendriteAppCore

/// What Today offers after the app closes partway through something. On the content that ships, each test in its own folder.
@MainActor final class OpenWorkTests {
    let clock = StudyClock()
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    private static let library = CardLibrary.bundled(nil)!

    init() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: folder) }

    /// Every model the screens use, on the same file, as after a relaunch.
    private func launch() async throws -> ScreenModels {
        var starter = try StarterBank.demo()
        starter.addShippedPassages()
        let study = try StudyModel(
            store: SQLiteStudyStore(path: folder.appending(path: "study").path(percentEncoded: false)), deck: StudyModel.bundledDeck(),
            groups: StudyModel.bundledGroups(), starter: starter, factCards: Self.library, now: { [clock] in clock.now })
        let models = ScreenModels(study: study, account: Harness().app())
        await models.guided.load()
        return models
    }
    private func step(_ models: ScreenModels) -> TodayStep {
        .next(lessons: models.lessons, sessions: models.practice, plan: models.plan, examLog: models.examLog, open: models.openWork.recent)
    }
    private func beginLesson(_ models: ScreenModels, _ topic: String) throws {
        let lesson = try #require(models.guided.lesson(on: topic)), model = try #require(models.guided.model(lesson.id))
        model.pick(model.question.item.keyID)
        model.check()
        models.openWork.opened(.guidedLesson(lesson.id))
    }
    private func beginRecall(_ models: ScreenModels, _ topic: String) {
        models.session.start(topicID: topic, nil, length: 5)
        models.openWork.opened(.session)
    }

    @Test func whatWasOpenedLastComesFirstAlsoAfterARelaunch() async throws {
        var models = try await launch()
        #expect(models.openWork.all.isEmpty)
        try beginLesson(models, "enzymes")
        models = try await launch()
        #expect(step(models) == .open(.guidedLesson("lesson.enzymes")))

        beginRecall(models, "protein_structure")
        models = try await launch()
        #expect(step(models) == .open(.recall(topicID: "protein_structure")))

        models.passages.start()
        models.openWork.opened(.passage)
        models = try await launch()
        let passage = try #require(models.passages.openPassage?.id)
        #expect(step(models) == .open(.passage(id: passage)))

        models.practice.start("enzymes", .five)
        models.openWork.opened(.practice)
        models = try await launch()
        #expect(step(models) == .resumeSession(topicID: "enzymes"))

        // Back to the lesson. The rest stays open behind it.
        models.openWork.opened(.guidedLesson("lesson.enzymes"))
        models = try await launch()
        #expect(step(models) == .open(.guidedLesson("lesson.enzymes")))
        #expect(models.openWork.all.map(\.key) == ["guided.lesson.enzymes", "session", "passage", "recall"])

        // What is finished is gone, whatever was opened last.
        models.openWork.opened(.passage)
        #expect(step(models) == .open(.passage(id: passage)))
        models.passages.finish()
        #expect(step(models) == .open(.guidedLesson("lesson.enzymes")))
    }

    @Test func theOlderLessonAndTheDailyReviewCountToo() async throws {
        let models = try await launch()
        let first = try #require(models.tutor.lesson.steps.first)
        models.tutor.answer(first, first.item.keyID)
        models.openWork.opened(.lesson(models.tutor.lesson))
        #expect(step(models) == .lesson(models.tutor.lesson, hasStarted: true))
        models.review.startReview()
        models.openWork.opened(.review)
        #expect(!models.openWork.all.contains(.review), "only opened")
        models.review.reveal()
        if models.review.isRevealed { models.review.rate(.matched) } else { models.review.next() }
        #expect(step(models) == .review && models.openWork.all.count == 2)
    }

    /// Opened by a version that kept no order.
    @Test func workFromAnEarlierVersionIsOfferedToo() async throws {
        var models = try await launch()
        try beginLesson(models, "enzymes")
        models.passages.start()
        #expect(models.passages.openPassage != nil)
        try models.practice.study.store.saveSetting(OpenWorkModel.key, nil)
        models = try await launch()
        let keys = models.openWork.all.map(\.key)
        #expect(keys == ["passage", "guided.lesson.enzymes"])
        #expect(models.openWork.recent.isEmpty && models.openWork.waiting(besides: step(models)).map(\.key) == keys, "only under Jump back in")
    }

    @Test func workGoesFirstOnlyTheDayItWasOpenedAndTheNext() async throws {
        var models = try await launch()
        let lesson = OpenWork.guidedLesson("lesson.enzymes")
        clock.advance(minutes: 8 * 60 + 59) // From 15:00 to 23:59.
        try beginLesson(models, "enzymes")
        // Two minutes later it is the next day, and a day after that the last moment it goes first has passed.
        clock.advance(minutes: 2)
        #expect(step(models) == .open(lesson))
        clock.advance(minutes: 60 * 24 - 3)
        models = try await launch()
        #expect(step(models) == .open(lesson), "the last minute of the next day")
        clock.advance(minutes: 2)
        models = try await launch()
        #expect(step(models) != .open(lesson) && models.openWork.recent.isEmpty)
        #expect(models.openWork.waiting(besides: step(models)) == [lesson])
        // Opening it again is enough, though it was the last one opened.
        models.openWork.opened(.guidedLesson("lesson.enzymes"))
        #expect(step(models) == .open(lesson))
    }

    @Test func anOpenStudySessionIsNeverLeftOutOfTheRows() async throws {
        let models = try await launch()
        models.practice.start("enzymes", .five)
        models.openWork.opened(.practice)
        for topic in ["enzymes", "protein_structure", "fluids", "circuits"] { try beginLesson(models, topic) }
        #expect(models.openWork.all.last == .session(topicID: "enzymes"))
        let rows = models.openWork.waiting(besides: step(models)).map(\.key)
        #expect(rows == ["session", "guided.lesson.fluids", "guided.lesson.protein_structure"])
    }

    @Test func aPracticeExamKeepsItsOwnRuleThatDayAndTheNext() async throws {
        let models = try await launch()
        try beginLesson(models, "enzymes")
        models.exams.add("Trial", on: clock.now.localDay.adding(days: 1))
        let open = TodayStep.open(.guidedLesson("lesson.enzymes"))
        #expect(step(models) == open, "the day before")
        for _ in 0..<2 {
            clock.advance(days: 1)
            models.exams.refresh()
            #expect(step(models) == .logExam(try #require(models.exams.exams.first)))
        }
        clock.advance(days: 1)
        models.exams.refresh()
        models.openWork.opened(.guidedLesson("lesson.enzymes"))
        #expect(step(models) == open, "two days after")
    }

    private func beginGap(_ models: ScreenModels) throws {
        models.practice.start("enzymes", .freestyle)
        for isRight in [true, false, false, false, false] {
            let content = try #require(models.practice.question).content
            models.practice.answer(isRight ? content.keyID : content.options.first { $0.id != content.keyID }!.id)
            models.practice.next()
        }
        #expect(models.practice.finish())
        models.practice.closeReport()
        clock.advance(minutes: 5)
        #expect(models.gaps.start(try #require(models.gaps.material("enzymes")), .lesson))
    }

    /// The questions come after the lesson, and only the lesson was opened.
    @Test func workOnAGapGoesOnAfterItsLesson() async throws {
        let models = try await launch(), lesson = try #require(models.guided.lesson(on: "enzymes"))
        try beginGap(models)
        models.openWork.opened(.guidedLesson(lesson.id))
        #expect(!models.openWork.recent.contains(.gap(topicID: "enzymes")), "the lesson goes first")
        models.gaps.lessonFinished(on: "enzymes")
        #expect(step(models) == .open(.gap(topicID: "enzymes")))
    }

    @Test func aStudySessionGoesBeforeAGapThatWaitsForIt() async throws {
        let models = try await launch()
        try beginGap(models)
        models.gaps.lessonFinished(on: "enzymes")
        models.practice.start("protein_structure", .five)
        models.openWork.opened(.practice)
        models.openWork.opened(.gap)
        #expect(step(models) == .resumeSession(topicID: "protein_structure"))
        #expect(models.practice.finish())
        #expect(step(models) == .open(.gap(topicID: "enzymes")))
    }

    /// An edited backup can hold anything, and a clock can be set back.
    @Test func aStrangeRecordDoesNoHarm() async throws {
        var models = try await launch()
        try beginLesson(models, "enzymes")
        let entry = #"{"key":"guided.lesson.enzymes","day":"DAY"}"#, today = clock.now.localDay
        func save(_ days: [LocalDay]) throws {
            let list = "[" + days.map { entry.replacing("DAY", with: $0.description) }.joined(separator: ",") + "]"
            try models.practice.study.store.saveSetting(OpenWorkModel.key, Data(list.utf8))
        }
        try save([today, today])
        models = try await launch()
        #expect(step(models) == .open(.guidedLesson("lesson.enzymes")))
        try save([today.adding(days: 3)])
        models = try await launch()
        #expect(models.openWork.all.count == 1 && models.openWork.recent.isEmpty)
    }
}
