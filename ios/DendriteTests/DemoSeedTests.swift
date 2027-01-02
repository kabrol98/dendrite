import DendriteCore
import DendriteStoreSQLite
import Foundation
import Testing
@testable import Dendrite

/// Verifies every `-demo -seed <scenario>` state populates cleanly, is deterministic, leaves zero unreadable
/// records, and round-trips through `BackupModel`.
@MainActor final class DemoSeedTests {
    private let clock = StudyClock()
    private let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    private static let starter: StarterBank = {
        var bank = try! StarterBank.demo()
        bank.addShippedPassages()
        return bank
    }()
    private static let facts = CardLibrary.bundled(starter.syllabus)
    private static let deck = try! StudyModel.bundledDeck()
    private static let groups = try? StudyModel.bundledGroups()
    private static let equations = try? StudyModel.bundledEquations(starter.syllabus)
    private static let pathways = try? StudyModel.bundledPathways(starter.syllabus)

    init() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: folder) }

    private func study(named name: String) throws -> StudyModel {
        let path = folder.appending(path: "\(name).sqlite").path(percentEncoded: false)
        return try StudyModel(
            store: SQLiteStudyStore(path: path),
            deck: Self.deck,
            groups: Self.groups,
            starter: Self.starter,
            factCards: Self.facts,
            equations: Self.equations,
            pathways: Self.pathways,
            now: { [clock] in clock.now }
        )
    }

    // MARK: - Argument parsing

    @Test func argumentParsingRequiresDemoAndValidScenario() {
        for scenario in DemoSeed.Scenario.allCases {
            #expect(DemoSeed.scenario(in: ["Dendrite", "-demo", "-seed", scenario.rawValue]) == scenario)
        }
        #expect(DemoSeed.scenario(in: ["Dendrite", "-seed", "weak-topic"]) == nil, "-demo is required")
        #expect(DemoSeed.scenario(in: ["Dendrite", "-demo", "-seed"]) == nil, "missing value")
        #expect(DemoSeed.scenario(in: ["Dendrite", "-demo", "-seed", "not-a-scenario"]) == nil)
        #expect(DemoSeed.scenario(in: ["Dendrite", "-demo"]) == nil)
    }

    // MARK: - Scenario invariants

    @Test func emptyScenarioLeavesFreshFirstLaunchStore() throws {
        let model = try study(named: "empty")
        // Seed something first, then verify `empty` resets completely including tour state.
        try DemoSeed.apply(.v013History, to: model)
        try DemoSeed.apply(.empty, to: model)

        let reopened = try study(named: "empty")
        let models = ScreenModels(study: reopened, account: Harness().app())
        #expect(models.tour.isShowing)
        #expect(reopened.history.entries.isEmpty)
        #expect(try reopened.store.facts().reviews.isEmpty)
        #expect(try reopened.store.bank().sessions.isEmpty)
        #expect(try reopened.store.bank().uses.isEmpty)
        #expect(try reopened.store.passages().sessions.isEmpty)
        #expect(models.exams.exams.isEmpty)
        #expect(models.exams.mistakes.log.mistakes.isEmpty)
        #expect(try reopened.store.setting(TourModel.key) == nil)
    }

    @Test func v013HistoryPopulatesMigratedStudentState() throws {
        let model = try study(named: "v013")
        try DemoSeed.apply(.v013History, to: model)

        let reopened = try study(named: "v013")
        let models = ScreenModels(study: reopened, account: Harness().app())
        #expect(!models.tour.isShowing)
        #expect(reopened.milestone(.structure).known >= 4)
        #expect(reopened.milestone(.structure).retained >= 4)
        #expect(reopened.milestone(.code).known >= 6)
        #expect(reopened.drawingGrades.count >= 4)
        #expect(reopened.lessons.count >= 3)
        #expect(models.tutor.messages.count >= 2)
        #expect(models.chat(on: "enzymes").messages.count >= 2)
        #expect(models.practice.bank.record.sessions.count >= 1)
        #expect(models.exams.exams.count == 2)
        #expect(models.exams.scores.scores.results.count == 1)
        #expect(models.exams.mistakes.log.mistakes.count >= 1)
    }

    @Test func weakTopicSurfacesNeedsWorkMissedQuestionsAndDueRecall() async throws {
        let model = try study(named: "weak")
        try DemoSeed.apply(.weakTopic, to: model)

        let reopened = try study(named: "weak")
        let models = ScreenModels(study: reopened, account: Harness().app())
        await models.gaps.load()

        #expect(!models.tour.isShowing)
        let weakest = try #require(models.strengths.strengths?.weakest)
        #expect(!weakest.isEmpty && weakest[0].strength == .needsWork)
        #expect(models.practice.dueCount >= 4)
        #expect(try #require(models.plan.offer).due.count >= 4)

        let step = TodayStep.next(
            lessons: models.lessons, sessions: models.practice, plan: models.plan,
            examLog: models.examLog, open: models.openWork.recent)
        #expect(step == .reviewDue(models.practice.dueCount))
        #expect(models.gaps.offer(on: weakest[0].id)?.kind == .work)
    }

    @Test func examTomorrowHasUpcomingExamPrepGoalsAndPriorMistakes() throws {
        let model = try study(named: "exam")
        try DemoSeed.apply(.examTomorrow, to: model)

        let reopened = try study(named: "exam")
        let models = ScreenModels(study: reopened, account: Harness().app())
        #expect(!models.tour.isShowing)

        let nextExam = try #require(models.exams.next)
        #expect(nextExam.day == clock.now.localDay.adding(days: 1))
        #expect(models.exams.countdown(to: nextExam.day) == "Tomorrow")
        #expect(nextExam.activeGoals.count >= 2)
        #expect(models.exams.past.count == 1)
        #expect(models.exams.mistakes.log.mistakes.count >= 3)
        #expect(models.exams.scores.scores.results.count == 1)
    }

    @Test func openWorkSurfacesOpenSessionPassageAndGuidedLesson() async throws {
        let model = try study(named: "open")
        try DemoSeed.apply(.openWork, to: model)

        let reopened = try study(named: "open")
        let models = ScreenModels(study: reopened, account: Harness().app())
        await models.guided.load()

        #expect(!models.tour.isShowing)
        let allOpen = models.openWork.all
        #expect(allOpen.contains { if case .session = $0 { true } else { false } })
        #expect(allOpen.contains { if case .passage = $0 { true } else { false } })
        #expect(allOpen.contains { if case .guidedLesson = $0 { true } else { false } })
        #expect(models.openWork.recent.count >= 3)

        let step = TodayStep.next(
            lessons: models.lessons, sessions: models.practice, plan: models.plan,
            examLog: models.examLog, open: models.openWork.recent)
        if case .resumeSession = step {} else {
            Issue.record("Expected Today to offer the open study session first, got \(step)")
        }
        let jumpBack = models.openWork.waiting(besides: step)
        #expect(jumpBack.contains { if case .passage = $0 { true } else { false } })
        #expect(jumpBack.contains { if case .guidedLesson = $0 { true } else { false } })
    }

    @Test func longHistoryPopulatesAboutTwoThousandSyntheticAnswers() throws {
        let model = try study(named: "long")
        try DemoSeed.apply(.longHistory, to: model)

        let reopened = try study(named: "long")
        let models = ScreenModels(study: reopened, account: Harness().app())
        #expect(!models.tour.isShowing)

        let attemptAndDrawingCount = reopened.history.entries.count {
            switch $0.observation.body {
            case .attempt, .drawingSelfGrade: true
            case .exposure, .retraction: false
            }
        }
        let factCount = try reopened.store.facts().reviews.count
        let bankUseCount = try reopened.store.bank().uses.count
        let totalAnswers = attemptAndDrawingCount + factCount + bankUseCount
        #expect(totalAnswers >= 1_900 && totalAnswers <= 2_100, "Expected ~2,000 answers, got \(totalAnswers)")
        #expect(models.strengths.overview != nil)
        #expect(models.plan.offer != nil)
    }

    // MARK: - Determinism, readability, and backup round-trip

    @Test(arguments: DemoSeed.Scenario.allCases)
    func everyScenarioIsDeterministicReadableAndBackupRoundTrips(_ scenario: DemoSeed.Scenario) async throws {
        let first = try study(named: "det-a-\(scenario.rawValue)")
        let second = try study(named: "det-b-\(scenario.rawValue)")
        try DemoSeed.apply(scenario, to: first)
        try DemoSeed.apply(scenario, to: second)

        let firstReopened = try study(named: "det-a-\(scenario.rawValue)")
        let secondReopened = try study(named: "det-b-\(scenario.rawValue)")

        // Determinism across two independent runs (verified before opening UI models).
        #expect(try firstReopened.store.snapshot() == secondReopened.store.snapshot())
        #expect(try firstReopened.store.facts() == secondReopened.store.facts())
        #expect(try firstReopened.store.bank() == secondReopened.store.bank())
        #expect(try firstReopened.store.passages() == secondReopened.store.passages())
        #expect(try firstReopened.store.mistakeLog() == secondReopened.store.mistakeLog())
        #expect(firstReopened.preferences == secondReopened.preferences)
        #expect(try firstReopened.store.messages(in: "topic.enzymes") == secondReopened.store.messages(in: "topic.enzymes"))
        #expect(try firstReopened.store.messages(in: "seed.v013.conv.gene_expression") == secondReopened.store.messages(in: "seed.v013.conv.gene_expression"))
        #expect((firstReopened.load(WhatsNewModel.key) as WhatsNewRecord?) == (secondReopened.load(WhatsNewModel.key) as WhatsNewRecord?))

        for key in [TourModel.key, ExamPlanModel.key, ExamScores.key, OpenWorkModel.key, "lessons.open", "passage.place"] {
            #expect(try firstReopened.store.setting(key) == secondReopened.store.setting(key), "Setting \(key) differed for \(scenario.rawValue)")
        }

        // Zero unreadable records across every model.
        let models = ScreenModels(study: firstReopened, account: Harness().app())
        let backup = BackupModel(study: firstReopened, folder: folder.appending(path: "work-\(scenario.rawValue)"))
        backup.countUnreadable()
        #expect(backup.unreadable == 0)
        #expect(!models.practice.isUnreadable)
        #expect(!models.exams.isUnreadable)
        #expect(!models.exams.mistakes.isUnreadable)
        #expect(!models.exams.scores.isUnreadable)
        #expect(!models.plan.isUnreadable)

        // BackupModel export + restore round-trip.
        await backup.prepare()
        let document = try #require(backup.document)
        let exported = folder.appending(path: "export-\(scenario.rawValue).dendritebackup")
        try FileManager.default.copyItem(at: document.url, to: exported)
        backup.finishSaving(saved: true)
        #expect(backup.didSave)

        let target = try study(named: "restored-\(scenario.rawValue)")
        let restoreModel = BackupModel(study: target, folder: folder.appending(path: "restore-\(scenario.rawValue)"))
        await restoreModel.open(.success(exported))
        #expect(restoreModel.pending != nil && restoreModel.notice == nil)
        restoreModel.restore()
        #expect(restoreModel.pending == nil && restoreModel.notice == nil && restoreModel.unreadable == 0)
        #expect(target.generation == 1)

        // Restored database matches the seeded source.
        #expect(try target.store.snapshot() == firstReopened.store.snapshot())
        #expect(try target.store.facts() == firstReopened.store.facts())
        #expect(try target.store.bank() == firstReopened.store.bank())
        #expect(try target.store.passages() == firstReopened.store.passages())
        #expect(try target.store.mistakeLog() == firstReopened.store.mistakeLog())
        #expect(target.preferences == firstReopened.preferences)
    }
}
