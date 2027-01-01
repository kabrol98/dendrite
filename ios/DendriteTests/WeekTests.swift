import DendriteCore
import DendriteStoreSQLite
import Foundation
import Testing
@testable import Dendrite

/// "Your week" and the short check-up in the app. The rules have their own tests in DendriteCore. Made-up sums and cards.
/// The clock starts on Wednesday, December 30, 2026, at 3 PM.
@MainActor final class WeekTests {
    let clock = StudyClock()
    let store = InMemoryStudyStore()
    let navigation = Navigation()
    private var studies: [ObjectIdentifier: StudyModel] = [:]
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)

    init() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: folder) }

    private func launch(_ other: (any StudyStore)? = nil, full: Bool = false, library: CardLibrary? = nil) throws -> ScreenModels {
        let file = try JSONSerialization.data(withJSONObject: [
            "schema_version": 1, "category": "1A", "sources": [["id": "s", "title": "Made-up page", "url": "https://openstax.org/made-up"]], "drawings_needed": [],
            "cards": (0..<12).map { ["id": "1A.t\($0)", "topic": "enzymes", "kind": "typed", "prompt": "Made-up \($0)?", "answer": "Zymogen", "accepted_answers": ["Zymogen"], "explanation": "Made up.", "sources": ["s"], "core": true] as [String: Any] },
        ] as [String: Any])
        let cards = try library ?? CardLibrary(syllabus: #require(CardLibrary.bundledSyllabus()), cardFiles: [file])
        let study = try StudyModel(store: other ?? store, deck: .empty(), starter: full ? .fullDemo() : .demo(), factCards: cards, now: { [clock] in clock.now })
        let models = ScreenModels(study: study, account: Harness().app())
        _ = models.plan
        studies[ObjectIdentifier(models)] = study
        return models
    }
    private func study(of models: ScreenModels) -> StudyModel { studies[ObjectIdentifier(models)]! }

    private func answer(_ models: ScreenModels, right: Bool) throws {
        let content = try #require(models.practice.question).content
        models.practice.answer(right ? content.keyID : content.options.first { $0.id != content.keyID }!.id)
    }
    private func session(_ models: ScreenModels, _ topic: String, _ answers: [Bool]) throws {
        models.practice.start(topic, .freestyle)
        for (index, right) in answers.enumerated() {
            if index > 0 { models.practice.next() }
            try answer(models, right: right)
        }
        #expect(models.practice.finish())
        models.practice.closeReport()
    }
    /// Two days after missing five questions on "enzymes".
    private func weak(_ other: (any StudyStore)? = nil) async throws -> ScreenModels {
        try session(launch(other), "enzymes", [false, false, false, false, false])
        clock.advance(days: 2)
        let models = try launch(other)
        await models.week.update()
        return models
    }
    private func item(_ activity: String, target: Int = 3, end: String? = nil) throws -> WeekItem {
        var fields: [String: Any] = ["activity": activity, "topic": "Made up", "why": "Made up.", "seconds": 300, "target": target]
        fields["end"] = end
        return try JSONDecoder().decode(WeekItem.self, from: JSONSerialization.data(withJSONObject: fields))
    }
    private func finishCheckUp(_ models: ScreenModels) throws {
        for _ in 0..<20 where models.practice.question != nil {
            if models.practice.current?.optionID == nil { try answer(models, right: false) }
            models.practice.next()
        }
    }

    // MARK: Opening

    @Test func aStudySessionOpensOnItsTopicAndBecomesDone() async throws {
        let models = try await weak(), week = models.week
        let item = try #require(week.plan?.items.first { $0.activity == .practice("enzymes") })
        #expect(item.why == "You missed 5 of your last 5 questions on this.")
        week.open(item, navigation)
        #expect(navigation.screen == .practice && navigation.backTitle == "Today")
        #expect(models.practice.session?.topicID == "enzymes" && models.practice.session?.length == .five)
        // Tapping it again goes on with the same one.
        let id = models.practice.session?.id
        week.open(item, navigation)
        #expect(models.practice.session?.id == id && week.rows([item])[0].detail.contains("Open now"))
        let plan = week.plan
        for index in 0..<3 {
            #expect(!week.rows([item])[0].isDone)
            if index > 0 { models.practice.next() }
            try answer(models, right: true)
        }
        #expect(week.rows([item])[0].isDone && week.rows([item])[0].detail == "Done")
        await week.update()
        #expect(week.plan == plan, "answers don't change today's plan")
        #expect(try launch().week.rows([item])[0].isDone, "the same after a relaunch")
    }

    @Test func dueQuestionsAreCountedAsTheyAreNow() async throws {
        let models = try await weak(), week = models.week
        #expect(week.dueQuestions == 5)
        // A plan made before an update of the app brought them back.
        func day(_ review: Int, _ questions: Int) throws -> WeekDay {
            try JSONDecoder().decode(WeekDay.self, from: Data(#"{"id":"2027-01-01","items":[],"reviewSeconds":\#(review),"questions":\#(questions)}"#.utf8))
        }
        let full = try day(1_780, 0), free = try day(600, 0)
        #expect(full.questionsFit && !week.questionsFit(full) && week.questionsFit(free))
        #expect(week.emptyText(full) == "Just your daily review. If you have time, some questions are due again.")
        #expect(week.emptyText(free) == "Just your daily review and the questions due again.")
        // Answering most of them doesn't move the rest.
        #expect(try !week.questionsFit(day(1_200, 11)))
        models.practice.start("transcription", .freestyle)
        #expect(week.dueQuestions == 0 && week.emptyText(full) == "Just your daily review.")
    }

    @Test func anotherOpenSessionIsNeverReplaced() async throws {
        let models = try await weak()
        models.practice.start("transcription", .freestyle)
        let id = models.practice.session?.id, item = try item("practice:enzymes")
        #expect(models.week.rows([item])[0].detail.contains("Finish your open session first") && models.week.checkUpState == .blocked)
        models.week.open(item, navigation)
        #expect(models.practice.session?.id == id && navigation.screen == .practice)
        await models.week.startCheckUp(navigation)
        #expect(models.practice.session?.id == id)
    }

    @Test func recallOpensASessionOfThatTopicsCards() async throws {
        let models = try await weak(), item = try item("recall:enzymes", target: 5)
        models.week.open(item, navigation)
        #expect(navigation.screen == .session && models.session.round.topicID == "enzymes" && models.session.round.cards.count == 5)
        #expect(models.session.round.cards.allSatisfy { $0.hasPrefix("1A.t") })
        models.session.text = "Zymogen"
        models.session.check()
        #expect(models.week.rows([item])[0].detail.contains("1 of 5 done"))
        // It goes on where it was.
        let cards = models.session.round.cards
        models.week.open(item, navigation)
        #expect(models.session.round.cards == cards)
    }

    @Test func aLessonOpensThatLesson() async throws {
        let models = try launch(library: #require(CardLibrary.bundled(nil)))
        await models.guided.load()
        let lesson = try #require(models.guided.lessons.first { $0.topicID == "enzymes" } ?? models.guided.lessons.first)
        models.week.open(try item("lesson:\(lesson.topicID)", target: 1, end: lesson.questions.last?.id), navigation)
        #expect(navigation.screen == .guidedLesson(lesson.id))
    }

    // MARK: Changing it

    @Test func aSkipLastsThroughARelaunchAndCanBeUndone() async throws {
        var models = try await weak()
        let before = try #require(models.week.plan), item = try #require(before.items.first)
        models.week.skip(item)
        #expect(models.week.notice?.canUndo == true && models.week.plan?.items.contains(item) == false)
        models.week.undo()
        #expect(models.week.plan == before && models.week.notice == nil)
        models.week.skip(item)
        let skipped = models.week.plan
        for day in 0..<14 {
            models = try launch()
            await models.week.update()
            let plan = try #require(models.week.plan)
            if day == 0 { #expect(plan == skipped) }
            #expect(!plan.items.contains { $0.id == item.id }, "day \(day)")
            clock.advance(days: 1)
        }
    }

    @Test func aSwapLastsThroughARelaunch() async throws {
        let models = try await weak(), before = try #require(models.week.plan), item = try #require(before.items.first)
        await models.week.swap(item)
        let after = try #require(models.week.plan), day = try #require(before.days.firstIndex { $0.items.contains(item) })
        #expect(models.week.notice?.canUndo == true && !after.items.contains { $0.id == item.id } && after.days[day].items.count == before.days[day].items.count)
        let again = try launch()
        await again.week.update()
        #expect(again.week.plan == after)
        #expect(!models.week.isBusy)
    }

    @Test func aFailedSaveKeepsThePlan() async throws {
        let failing = FailingStore()
        let models = try await weak(failing), plan = try #require(models.week.plan)
        failing.failsToSaveSettings = true
        models.week.skip(try #require(plan.items.first))
        #expect(models.week.plan == plan && study(of: models).saveFailed && models.week.notice == nil)
    }

    @Test func aNewExamChangesThePlanAtOnceAndANewDayMakesAnother() async throws {
        let models = try await weak(), first = try #require(models.week.plan)
        #expect(first.days[0].id == "2027-01-01")
        #expect(models.exams.add("Trial", on: try #require(LocalDay("2027-01-01"))))
        #expect(models.week.plan == nil, "the old one is out of date")
        await models.week.update()
        let second = try #require(models.week.plan)
        #expect(second.days.prefix(2).map(\.rest) == [.exam, .dayAfterExam] && second.days[0].items.isEmpty && second.days[1].items.isEmpty)
        clock.advance(days: 1)
        #expect(models.week.plan == nil)
        await models.week.update()
        #expect(models.week.plan?.days[0].id == "2027-01-02" && models.week.plan?.days[0].rest == .dayAfterExam)
    }

    @Test func anUndoOnAnOldScreenWritesNothing() async throws {
        let models = try await weak()
        models.week.skip(try #require(models.week.plan?.items.first))
        #expect(models.week.notice?.canUndo == true)
        study(of: models).eraseEverything()
        models.week.undo()
        #expect(store.setting(WeekModel.key) == nil && models.week.notice == nil)
    }

    @Test(arguments: [#"{"version":2,"plan":"new"}"#, "not JSON"]) func aPlanThatCannotBeReadIsSetAside(_ text: String) async throws {
        let old = Data(text.utf8)
        store.saveSetting(WeekModel.key, old)
        store.saveSetting(WeekModel.keptKey(1), Data("an older one".utf8))
        let week = try launch().week
        #expect(week.hasReplacedPlan && week.plan == nil && store.setting(WeekModel.key) == old, "opening changes nothing")
        await week.update()
        #expect(week.plan != nil && store.setting(WeekModel.keptKey(2)) == old && store.setting(WeekModel.keptKey(1)) == Data("an older one".utf8))
        let again = try launch().week
        #expect(again.plan == week.plan && !again.hasReplacedPlan)
    }

    @Test func nothingIsSavedOverAPlanThatCannotBeSetAside() async throws {
        let full = FailingStore(), old = Data("not JSON".utf8)
        try full.saveSetting(WeekModel.key, old)
        let models = try launch(full)
        full.failsToSaveSettings = true
        await models.week.update()
        #expect(try models.week.plan != nil && full.setting(WeekModel.key) == old)
        // The setting itself can't be read: it could hold anything.
        full.failsToSaveSettings = false
        let blind = try launch(full)
        _ = (blind.exams, blind.practice, blind.guided, blind.session)
        full.failsToReadSettings = true
        _ = blind.week
        full.failsToReadSettings = false
        await blind.week.update()
        #expect(try full.setting(WeekModel.key) == old && full.setting(WeekModel.keptKey(1)) == nil)
    }

    @Test func aLaterDayNeverShowsDone() async throws {
        let models = try await weak(), item = try item("practice:enzymes", target: 1)
        models.week.open(item, navigation)
        try answer(models, right: true)
        #expect(models.week.rows([item])[0].isDone && !models.week.rows([item], isToday: false)[0].isDone)
        #expect(models.week.rows([item], isToday: false)[0].detail == "About 5 min")
    }

    @Test func anItemGoesOnceItCannotBeOpened() async throws {
        let models = try await weak(), practice = try #require(models.week.plan?.items.first { $0.activity == .practice("enzymes") })
        for question in models.practice.bank.questions where question.topicID == "enzymes" { try store.setFlag(question.id, clock.now) }
        let later = try launch()
        #expect(later.week.plan?.items.contains(practice) == false)
        // This one has no lessons at all.
        let text = String(decoding: try #require(store.setting(WeekModel.key)), as: UTF8.self)
        store.saveSetting(WeekModel.key, Data(text.replacingOccurrences(of: "practice:enzymes", with: "lesson:no_such_topic").utf8))
        let gone = try launch()
        #expect(gone.week.plan?.items.contains { $0.id == "lesson:no_such_topic" } == true, "lessons are not read yet")
        await gone.week.update()
        #expect(gone.week.plan?.items.contains { $0.id == "lesson:no_such_topic" } == false)
    }

    @Test func laterDaysAreOneShortLine() throws {
        func day(_ review: Int, _ questions: Int) throws -> WeekDay {
            try JSONDecoder().decode(WeekDay.self, from: Data(#"{"id":"2027-01-05","reviewSeconds":\#(review),"questions":\#(questions),"items":[]}"#.utf8))
        }
        #expect(try WeekModel.summary(day(1_700, 0)) == "Daily review")
        #expect(try WeekModel.summary(day(1_600, 2)) == "Daily review · 2 questions due again")
        #expect(try WeekModel.summary(day(1_790, 1)) == "Daily review · 1 question due again if you have time")
        #expect(try WeekModel.summary(day(0, 0)) == "Nothing planned")
    }

    // MARK: Check-up

    @Test func aCheckUpThatCannotBeSavedLeavesNothing() async throws {
        let failing = FailingStore(), models = try launch(failing, full: true)
        failing.failsToStartSessions = true
        await models.week.startCheckUp(navigation)
        #expect(try failing.bank().sessions.isEmpty && failing.bank().uses.isEmpty && models.practice.session == nil && navigation.screen == nil)
        #expect(study(of: models).saveFailed && models.week.checkUpState == .ready)
        failing.failsToStartSessions = false
        await models.week.startCheckUp(navigation)
        #expect(try failing.bank().uses.count == 10 && models.week.checkUpState == .open(0, of: 10))
    }

    @Test func theCheckUpResumesAfterARelaunchAndReports() async throws {
        var models = try launch(full: true)
        #expect(models.week.checkUpState == .ready)
        await models.week.startCheckUp(navigation)
        #expect(navigation.screen == .practice && models.week.checkUpState == .open(0, of: 10) && models.practice.questionCount == 10)
        let asked = models.practice.bank.uses(in: try #require(models.practice.session).id).map(\.questionID)
        for _ in 0..<4 {
            try answer(models, right: true)
            models.practice.next()
        }
        let current = models.practice.question?.id

        models = try launch(full: true)
        #expect(models.practice.session?.isCheckUp == true && models.practice.question?.id == current && models.practice.number == 5)
        #expect(models.week.checkUpState == .open(4, of: 10))
        #expect(models.practice.bank.uses(in: models.practice.session!.id).map(\.questionID) == asked)
        try finishCheckUp(models)
        let report = try #require(models.practice.report)
        #expect(models.practice.session?.ended != nil && report.items.count == 10 && Set(report.items.map(\.question.topicID)).count == 10)
        let results = await models.practice.checkUpResults(report)
        #expect(results.count == 10 && results.allSatisfy { $0.verdict == .notEnough }, "one answer never decides a topic")
        #expect(models.week.canShowResults && models.week.lastCheckUp == clock.now.localDay)

        let shared = SharedProgress(ShareRecords(study: study(of: models), sessions: models.practice, plan: models.plan, exams: models.exams))
        #expect(shared.sessions.map(\.isCheckUp) == [true] && shared.sessions[0].topic == nil && shared.features.checkUps == 1 && shared.features.studySessions == 0)
        #expect(shared.text.contains("Short check-ups: 1"))

        // Suggested at most once a week.
        for day in 1...7 {
            clock.advance(days: 1)
            models = try launch(full: true)
            await models.week.update()
            let isSuggested = models.week.plan?.days[0].items.contains { $0.activity == .checkUp } == true
            if day < 7 { #expect(!isSuggested, "day \(day)") }
        }
    }

    // MARK: Backups and erasing

    private func sqlite(_ name: String) throws -> SQLiteStudyStore { try SQLiteStudyStore(path: folder.appending(path: name).path(percentEncoded: false)) }
    private func export(_ study: StudyModel) async throws -> URL {
        let model = BackupModel(study: study, folder: folder.appending(path: "work"))
        await model.prepare()
        let saved = folder.appending(path: UUID().uuidString)
        try FileManager.default.copyItem(at: #require(model.document).url, to: saved)
        model.finishSaving(saved: true)
        return saved
    }
    private func restore(_ file: URL, into study: StudyModel) async throws {
        let model = BackupModel(study: study, folder: folder.appending(path: "work"))
        await model.open(.success(file))
        _ = try #require(model.pending)
        model.restore()
        #expect(study.generation == 1)
    }

    @Test func aBackupKeepsThePlanAndAnOldOneRestoresWithoutIt() async throws {
        let old = try launch(sqlite("old"))
        try session(old, "enzymes", [false, false, false, false, false])
        #expect(try study(of: old).store.setting(WeekModel.key) == nil)
        let without = try await export(study(of: old))
        clock.advance(days: 2)
        let planned = try launch(study(of: old).store)
        await planned.week.update()
        planned.week.skip(try #require(planned.week.plan?.items.first))
        let plan = try #require(planned.week.plan), with = try await export(study(of: planned))

        let target = try launch(sqlite("new"))
        try await restore(with, into: study(of: target))
        let same = ScreenModels(study: study(of: target), account: Harness().app())
        #expect(same.week.plan == plan)

        let other = try launch(sqlite("other"))
        await other.week.update()
        try await restore(without, into: study(of: other))
        #expect(try study(of: other).store.setting(WeekModel.key) == nil)
        let fresh = ScreenModels(study: study(of: other), account: Harness().app())
        #expect(fresh.week.plan == nil)
        await fresh.week.update()
        #expect(fresh.week.plan?.items.isEmpty == false)
    }

    @Test func erasingRemovesThePlanAndAnOldModelCannotBringItBack() async throws {
        let models = try await weak(), item = try #require(models.week.plan?.items.first)
        #expect(store.setting(WeekModel.key) != nil)
        study(of: models).eraseEverything()
        models.week.skip(item)
        await models.week.update()
        #expect(store.setting(WeekModel.key) == nil)
    }
}
