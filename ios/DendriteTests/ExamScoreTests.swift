import DendriteCore
import DendriteStoreSQLite
import Foundation
import SQLite3
import SwiftUI
import Testing
import UIKit
@testable import Dendrite

/// Made-up exams and scores. The clock starts on Wednesday, December 30, 2026, at 15:00.
@MainActor final class ExamScoreTests {
    private let clock = StudyClock()
    private let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)

    init() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: folder) }

    private func path(_ name: String) -> String { folder.appending(path: name + ".sqlite").path(percentEncoded: false) }
    /// Opening the same name again is a relaunch.
    private func study(_ name: String = "live") throws -> StudyModel {
        try StudyModel(store: SQLiteStudyStore(path: path(name)), deck: StudyModel.bundledDeck(), starter: .demo(), now: { [clock] in clock.now })
    }
    private func plan(_ name: String = "live") throws -> ExamPlanModel { ExamPlanModel(study: try study(name)) }
    private func day(_ text: String) -> LocalDay { LocalDay(text)! }

    @discardableResult
    private func add(_ plan: ExamPlanModel, _ name: String, _ on: String, _ scores: [Int] = []) throws -> String {
        plan.add(name, on: day(on))
        let exam = try #require(plan.plan.exams.last)
        if !scores.isEmpty {
            let editor = try #require(ScoreEditor(plan, examID: exam.id))
            for (section, score) in zip(ExamSection.allCases, scores) { editor.draft[section] = "\(score)" }
            #expect(editor.save())
        }
        return exam.id
    }
    private func numbers(_ plan: ExamPlanModel, _ id: String) -> [Int?] { ExamSection.allCases.map { plan.scores.result(id)?.sections[$0] } }

    // MARK: Entering

    @Test func scoresAreEnteredChangedAndDeletedAndARelaunchShowsTheSame() throws {
        let plan = try plan(), id = try add(plan, "Trial", "2026-12-30")
        let editor = try #require(ScoreEditor(plan, examID: id))
        #expect(!editor.canSave && editor.totalText == "Needs all four")
        for (section, text) in zip(ExamSection.allCases, ["124", "126", "127", "128"]) { editor.draft[section] = text }
        #expect(editor.totalText == "505")
        editor.draft[right: .physics] = "9"
        #expect(!editor.canSave, "half a count")
        editor.draft[total: .physics] = "15"
        #expect(editor.save())
        let reopened = try self.plan()
        #expect(numbers(reopened, id) == [124, 126, 127, 128] && reopened.scores.result(id)?.subjectText == "Physics 9 of 15" && reopened.scores.draft(id) == nil)
        let change = try #require(ScoreEditor(reopened, examID: id))
        #expect(!change.hasUnsaved)
        change.draft[.cars] = ""
        #expect(change.save() && reopened.scores.result(id)?.total == nil && reopened.scores.result(id)?.missingText == "No total without CARS")
        #expect(try #require(ScoreEditor(reopened, examID: id)).delete())
        #expect(try self.plan().scores.scores.results.isEmpty)
    }

    @Test func aFieldTakesOnlyDigitsAndSaysWhatIsWrong() {
        var draft = ScoreDraft()
        draft[.cars] = "1a2 6789"
        #expect(draft[.cars] == "126" && draft.isValid)
        draft[.cars] = "12"
        #expect(draft.problem(.cars, isTyping: true) == nil && draft.problem(.cars, isTyping: false) != nil && !draft.isValid)
        for text in ["117", "133"] { draft[.cars] = text; #expect(draft.problem(.cars, isTyping: true)?.contains("118 to 132") == true) }
        draft[.cars] = ""
        draft[right: .biology] = "9"
        #expect(draft.problem(.biology, isTyping: false)?.contains("both") == true)
        draft[total: .biology] = "8"
        #expect(draft.problem(.biology, isTyping: false)?.contains("more than") == true)
        draft[right: .biology] = "0"
        draft[total: .biology] = "0"
        #expect(draft.problem(.biology, isTyping: false)?.contains("at least 1") == true)
    }

    @Test func onlyAnExamThatWasTakenCanHaveThem() throws {
        let plan = try plan()
        try add(plan, "Ahead", "2026-12-31")
        #expect(!plan.canEnterScores(plan.exams[0]) && plan.examToScore == nil)
        clock.advance(days: 1)
        plan.refresh()
        #expect(plan.canEnterScores(plan.exams[0]) && plan.examToScore?.name == "Ahead")
    }

    @Test func scoresSheStartedAreNamedUntilTheyAreSavedOrDiscarded() throws {
        let plan = try plan(), id = try add(plan, "Trial", "2026-12-30"), exam = try #require(plan.exam(id))
        #expect(plan.unfinishedScores(exam) == nil)
        try #require(ScoreEditor(plan, examID: id)).draft[.chemPhys] = "12"
        let reopened = try self.plan()
        #expect(reopened.examToScore == exam && reopened.unfinishedScores(exam) == "Finish your scores from Trial")
        #expect(try #require(ScoreEditor(reopened, examID: id)).discard())
        #expect(reopened.unfinishedScores(exam) == nil)
        let editor = try #require(ScoreEditor(reopened, examID: id))
        editor.draft[.chemPhys] = "124"
        #expect(reopened.unfinishedScores(exam) != nil && editor.save() && reopened.unfinishedScores(exam) == nil)
    }

    @Test func anUnfinishedEntryOutlastsTheAppAndGoesWhenDiscarded() throws {
        let plan = try plan(), id = try add(plan, "Trial", "2026-12-30")
        try #require(ScoreEditor(plan, examID: id)).draft[.chemPhys] = "12"
        let editor = try #require(ScoreEditor(self.plan(), examID: id))
        #expect(editor.draft[.chemPhys] == "12" && editor.hasUnsaved && !editor.canSave)
        #expect(editor.discard())
        #expect(try self.plan().scores.draft(id) == nil)
    }

    @Test func aFailedSaveKeepsWhatWasTyped() throws {
        let plan = try plan(), id = try add(plan, "Trial", "2026-12-30", [124, 125, 126, 127])
        let editor = try #require(ScoreEditor(plan, examID: id))
        editor.draft[.cars] = "130"
        try Lock(path("live")).hold {
            #expect(!editor.save() && editor.problem == .save && editor.draft[.cars] == "130")
            #expect(!plan.delete(id) && plan.exam(id) != nil)
        }
        #expect(numbers(plan, id)[1] == 125)
        #expect(editor.save() && numbers(plan, id)[1] == 130)
    }

    // MARK: Drafts that can't be read or cleared

    private func failing() throws -> (FailingStore, StudyModel) {
        let store = FailingStore()
        return (store, try StudyModel(store: store, deck: StudyModel.bundledDeck(), starter: .demo(), now: { [clock] in clock.now }))
    }
    private func draft(_ cars: String) -> ScoreDraft { var draft = ScoreDraft(); draft[.cars] = cars; return draft }

    @Test func draftsSurviveAReadThatFailsOnce() throws {
        let (store, study) = try failing(), first = ExamPlanModel(study: study)
        let id = try add(first, "Trial", "2026-12-30"), other = try add(first, "Other", "2026-12-20", [120])
        #expect(first.scores.keep(draft("12"), for: id))
        store.failsToReadSettings = true
        let plan = ExamPlanModel(study: study)
        #expect(!plan.scores.keep(draft("13"), for: other), "nothing is written over what wasn't read")
        store.failsToReadSettings = false
        #expect(!plan.scores.keep(draft("13"), for: other))
        plan.refresh()
        #expect(plan.scores.draft(id) == draft("12") && plan.scores.keep(draft("13"), for: other))
        #expect(ExamPlanModel(study: study).scores.draft(id) == draft("12"))
    }

    @Test func aDraftThatCannotBeReadStaysBesideTheOthers() throws {
        let (store, study) = try failing(), first = ExamPlanModel(study: study)
        let id = try add(first, "Trial", "2026-12-30"), odd = try add(first, "Odd", "2026-12-20"), key = ExamScoresModel.draftsKey
        #expect(first.scores.keep(draft("12"), for: id))
        let data = try #require(try store.setting(key))
        var saved = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        saved[odd] = ["sections": "from a newer version"]
        try store.saveSetting(key, JSONSerialization.data(withJSONObject: saved))
        let plan = ExamPlanModel(study: study)
        #expect(plan.scores.draft(id) == draft("12") && plan.scores.draft(odd) == nil)
        #expect(plan.scores.keep(draft("125"), for: id))
        func kept() throws -> [String] { try (JSONSerialization.jsonObject(with: store.setting(key) ?? Data("{}".utf8)) as? [String: Any] ?? [:]).keys.sorted() }
        #expect(try kept() == [id, odd].sorted())
        #expect(try #require(ScoreEditor(plan, examID: id)).save())
        #expect(try kept() == [odd])
        #expect(plan.deleteWarning(odd).contains("started") && plan.delete(odd))
        #expect(try kept().isEmpty)
    }

    /// A read that failed once must not cost her good scores.
    @Test func startingOverKeepsScoresThatCanBeReadAfterAll() throws {
        let (store, study) = try failing(), id = try add(ExamPlanModel(study: study), "Trial", "2026-12-30", [124])
        store.failsToReadSettings = true
        let scores = ExamScoresModel(study: study)
        #expect(scores.isUnreadable && !scores.startOver())
        store.failsToReadSettings = false
        #expect(scores.startOver() && scores.result(id)?.sections[.chemPhys] == 124)
    }

    @Test func aFailedDiscardKeepsTheEntryOpen() throws {
        let (store, study) = try failing(), plan = ExamPlanModel(study: study), id = try add(plan, "Trial", "2026-12-30")
        let editor = try #require(ScoreEditor(plan, examID: id))
        editor.draft[.cars] = "12"
        store.failsToSaveSettings = true
        #expect(!editor.discard() && editor.problem == .discard && editor.draft[.cars] == "12")
        // Emptying the field by hand fails the same way, and what was kept would come back.
        editor.draft[.cars] = ""
        #expect(!editor.hasUnsaved && !editor.isKept && !editor.discard())
        store.failsToSaveSettings = false
        #expect(editor.discard() && ExamPlanModel(study: study).scores.draft(id) == nil)
    }

    @Test func bothWarningsNameAnEntryThatWasStarted() throws {
        let plan = try plan(), id = try add(plan, "Trial", "2026-12-30"), scored = try add(plan, "Scored", "2026-12-20", [120])
        #expect(!plan.deleteWarning(id).contains("started") && !plan.newPlanWarning.contains("started"))
        #expect(plan.scores.keep(draft("12"), for: scored))
        // Scores outlast a new plan, and so does a change started on them.
        #expect(plan.deleteWarning(scored).contains("scores you started entering") && !plan.newPlanWarning.contains("started"))
        #expect(plan.scores.keep(draft("12"), for: id))
        #expect(plan.deleteWarning(id).contains("scores you started") && plan.newPlanWarning.contains("scores you started"))
    }

    // MARK: The exam

    /// The new name could not be copied to the scores. Trying again must not bring back what was deleted since.
    @Test func deletedScoresStayDeletedAfterARenameThatFailed() throws {
        let (store, study) = try failing(), plan = ExamPlanModel(study: study)
        let kept = try add(plan, "Kept", "2026-12-30", [124]), gone = try add(plan, "Gone", "2026-12-20", [120])
        store.settingsToFail = [ExamScores.key]
        plan.rename(kept, "Renamed")
        #expect(plan.exam(kept)?.name == "Renamed" && plan.scores.result(kept)?.exam.name == "Kept")
        store.settingsToFail = []
        #expect(plan.delete(gone))
        for scores in [plan.scores, ExamPlanModel(study: study).scores] {
            #expect(scores.scores.results.map(\.id) == [kept] && scores.result(kept)?.exam.name == "Renamed")
        }
    }

    @Test func movingAndRenamingKeepThemAndDeletingTakesThemAlong() throws {
        let plan = try plan(), id = try add(plan, "Trial", "2026-12-30", [124, 125, 126, 127]), other = try add(plan, "Other", "2026-12-20", [120])
        plan.change(id, "Moved", day("2027-01-05"))
        #expect(plan.canEnterScores(try #require(plan.exam(id))), "scores already entered stay open")
        let saved = try #require(try self.plan().scores.result(id)?.exam)
        #expect(saved.name == "Moved" && saved.day == day("2027-01-05"))
        #expect(plan.delete(id))
        let reopened = try self.plan()
        #expect(reopened.scores.scores.results.map(\.id) == [other])
    }

    /// A new plan that couldn't be saved must not cost her what she started, nor a read that failed once her exams.
    @Test func aNewPlanThatFailsTakesNothingAlong() throws {
        let (store, study) = try failing(), first = ExamPlanModel(study: study), id = try add(first, "Trial", "2026-12-30")
        #expect(first.scores.keep(draft("12"), for: id))
        MistakeEditor(first.mistakes, examID: id, exam: first.exam(id)).draft.note = "New"
        let saved = try #require(try store.setting(ExamPlanModel.key))
        func isKept() -> Bool {
            let plan = ExamPlanModel(study: study)
            return plan.scores.draft(id) == draft("12") && plan.mistakes.draft(for: id)?.note == "New"
        }
        try store.saveSetting(ExamPlanModel.key, Data("damaged".utf8))
        let damaged = ExamPlanModel(study: study)
        store.settingsToFail = [ExamPlanModel.key]
        damaged.startNewPlan()
        #expect(damaged.isUnreadable && damaged.saveFailed && damaged.scores.draft(id) == draft("12") && isKept())
        store.settingsToFail = []

        try store.saveSetting(ExamPlanModel.key, saved)
        store.failsToReadSettings = true
        let unread = ExamPlanModel(study: study)
        unread.startNewPlan()
        #expect(unread.isUnreadable && unread.saveFailed, "nobody can tell if it is damaged")
        store.failsToReadSettings = false
        unread.startNewPlan()
        #expect(!unread.isUnreadable && unread.exams.map(\.name) == ["Trial"] && isKept())
    }

    /// The plan is replaced, and the scores still say which exam they are from.
    @Test func theyOutlastAPlanThatCannotBeRead() throws {
        let id = try add(plan(), "Trial", "2026-12-30", [124])
        try study().store.saveSetting(ExamPlanModel.key, Data("damaged".utf8))
        let plan = try plan()
        plan.startNewPlan()
        #expect(plan.exams.isEmpty && plan.scoredExam(id)?.name == "Trial")
        #expect(try #require(ScoreEditor(plan, examID: id)).delete() && plan.scoredExam(id) == nil)
    }

    @Test(arguments: [#"{"version":2,"results":[]}"#, "damaged"]) func whatCannotBeReadIsLeftAlone(_ text: String) throws {
        let data = Data(text.utf8), store = try study().store, id = try add(plan(), "Trial", "2026-12-20")
        try store.saveSetting(ExamScores.key, data)
        let plan = try plan()
        #expect(plan.scores.isUnreadable && plan.examToScore == nil && !plan.canEnterScores(plan.exams[0]))
        let isSaved = plan.scores.save(ExamResult(exam: LoggedExam(id: id, name: "Trial", day: day("2026-12-20")), sections: [.cars: 120]))
        #expect(!isSaved && plan.delete(id))
        #expect(try store.setting(ExamScores.key) == data, "not even by deleting the exam")
        #expect(plan.scores.startOver() && !plan.scores.isUnreadable)
        #expect(try store.setting(ExamScores.key) == nil)
    }

    // MARK: Backups

    private func restore(_ source: StudyModel, into target: StudyModel) async throws {
        let file = folder.appending(path: UUID().uuidString)
        try #require(source.store as? SQLiteStudyStore).writeBackup(to: file)
        let model = BackupModel(study: target, folder: folder.appending(path: "work"))
        await model.open(.success(file))
        try #require(model.pending != nil)
        model.restore()
        #expect(target.generation == 1 && model.notice == nil)
    }

    @Test func aBackupBringsThemAndAnOlderOneClearsThem() async throws {
        let old = try study("old"), source = try study("source"), id = try add(ExamPlanModel(study: source), "Trial", "2026-12-30", [124, 125, 126, 127])
        #expect(try old.store.setting(ExamScores.key) == nil)
        let first = try study("first"), stale = ExamPlanModel(study: first)
        try add(stale, "Here before", "2026-12-20", [120])
        try await restore(source, into: first)
        #expect(!stale.scores.delete(id) && !stale.scores.keep(ScoreDraft(), for: id), "the screens of before can't write")
        #expect(numbers(ExamPlanModel(study: first), id) == [124, 125, 126, 127] && ExamPlanModel(study: first).scores.scores.results.count == 1)
        let second = try study("second")
        try add(ExamPlanModel(study: second), "Here before", "2026-12-20", [120])
        try await restore(old, into: second)
        #expect(ExamPlanModel(study: second).scores.scores.results.isEmpty)
    }

    @Test func erasingRemovesThemAndTheirDrafts() throws {
        let study = try study(), plan = ExamPlanModel(study: study), id = try add(plan, "Trial", "2026-12-30", [124])
        try #require(ScoreEditor(plan, examID: id)).draft[.cars] = "12"
        study.eraseEverything()
        #expect(try study.store.setting(ExamScores.key) == nil && study.store.setting(ExamScoresModel.draftsKey) == nil)
        #expect(ExamPlanModel(study: study).scores.scores.results.isEmpty && EraseWarning.text.contains("scores"))
    }

    // MARK: What they must not reach

    private func practice(_ models: ScreenModels, _ answers: [Bool]) throws {
        models.practice.start("enzymes", .freestyle)
        for isRight in answers {
            let content = try #require(models.practice.question).content
            models.practice.answer(isRight ? content.keyID : content.options.first { $0.id != content.keyID }!.id)
            models.practice.next()
        }
        models.practice.finish()
        models.practice.closeReport()
    }

    @Test func nothingElseChangesWithThem() async throws {
        func look(_ name: String, _ scores: [Int]) async throws -> ([String], [TodayStep]) {
            let models = ScreenModels(study: try study(name), account: Harness().app())
            try practice(models, [true, false, false, false, false])
            try add(models.exams, "Trial", "2026-12-28", scores)
            models.exams.add("Next", on: day("2027-01-09"))
            models.exams.refresh()
            await models.week.update()
            let labels = (models.strengths.strengths?.standings ?? []).map { "\($0.id) \($0.strength)" }
            let week = (models.week.plan?.days ?? []).flatMap(\.items).map { "\($0.activity)" }
            let goals = models.exams.exams.flatMap(\.goals).map(\.title)
            #expect(!labels.isEmpty && !week.isEmpty && !goals.isEmpty)
            func step() -> TodayStep { TodayStep.next(lessons: models.lessons, sessions: models.practice, plan: models.plan, examLog: models.examLog) }
            // The exam to log comes first, and hides what is suggested after it. Its ID differs each time.
            guard case .logExam(let exam) = step() else { Issue.record("\(step())"); return ([], []) }
            models.examLog.dismiss(exam)
            var steps = [step()]
            clock.advance(days: 1)
            models.practice.refresh()
            models.exams.refresh()
            steps.append(step())
            clock.advance(days: -1)
            return (labels + week + goals + [exam.name, "\(models.plan.offer?.count ?? -1)"], steps)
        }
        let (without, with) = (try await look("without", []), try await look("with", [118, 132, 118, 118]))
        #expect(without.0 == with.0)
        #expect(without.1 == with.1 && Set(with.1.map { "\($0)" }).count == 2, "\(with.1)")
    }

    @Test func noFileAndNoRequestHoldsThem() async throws {
        let study = try study(), models = ScreenModels(study: study, account: Harness().app()), plan = models.exams
        try practice(models, [true, false, false, false, false])
        let id = try add(plan, "Zzexam", "2026-12-28", [131, 131, 131, 131]), editor = try #require(ScoreEditor(plan, examID: id))
        (editor.draft[right: .sociology], editor.draft[total: .sociology]) = ("737", "797")
        #expect(editor.save())
        let result = try #require(plan.scores.result(id)), report = ExamReport(exam: result.exam, printed: .init(name: "Zzprinted", day: result.exam.day), imported: result.exam.day, counts: [.area(1): .init(right: 747, total: 787)])
        #expect(plan.reports.save(report, result, with: plan.scores))
        let marks = ["Zzexam", "zzexam", "131", "524", "737", "797", "exam.scores", "Zzprinted", "747", "787", "exam.reports"]

        let share = ProgressShare(study: study, sessions: models.practice, plan: models.plan, exams: plan, folder: folder)
        await share.prepare()
        let files = try #require(share.files), shared = try String(contentsOf: files.summary, encoding: .utf8) + String(contentsOf: files.data, encoding: .utf8)
        // A random ID can hold any digits, so only whole numbers and words count.
        func holds(_ text: String, _ mark: String) -> Bool { text.split { !$0.isLetter && !$0.isNumber && $0 != "." && $0 != "-" }.contains { $0 == mark } }
        for mark in marks { #expect(!holds(shared, mark), "\(mark) in a shared file") }
        #expect(ProgressShare.excluded.contains { $0.contains("practice exam scores") })

        let chats = FakeTutor(), gapTutor = GapTutor()
        let topic = TopicChat(topicID: "enzymes", topic: "Enzymes", study: study, service: chats), lesson = TutorModel(study: study, service: chats)
        topic.draft = "How am I doing on practice exams?"
        topic.send()
        await topic.task?.value
        lesson.draft = "How am I doing on practice exams?"
        lesson.send()
        await lesson.task?.value
        clock.advance(minutes: 5)
        let gaps = GapModel(study: study, practice: models.practice, strengths: models.strengths, guided: models.guided, service: gapTutor)
        await gaps.load()
        #expect(gaps.sharing.agree())
        #expect(gaps.start(try #require(gaps.material("enzymes")), .tutor))
        let session = try #require(gaps.session)
        session.opened()
        await session.task?.value
        let prompts = chats.prompts + gapTutor.prompts
        let counts = [chats.prompts.count, gapTutor.prompts.count]
        #expect(counts == [2, 1], "\(counts), \(session.place.step), \(String(describing: session.trouble))")
        for prompt in prompts {
            let text = prompt.instructions + " " + prompt.turns.map(\.text).joined(separator: " ")
            for mark in marks { #expect(!holds(text, mark), "\(mark) in a request") }
        }
    }

    // MARK: Today's offer

    @Test func todayOffersItFromTheEveningUntilItIsDoneOrClosed() throws {
        let study = try study(), plan = ExamPlanModel(study: study)
        let first = try add(plan, "First", "2026-12-20"), id = try add(plan, "Trial", "2026-12-30"), prompt = ExamScorePrompt(study: study, exams: plan)
        #expect(prompt.exam == nil, "15:00, and never an older exam instead")
        clock.advance(minutes: 119)
        prompt.refresh()
        #expect(prompt.exam == nil)
        clock.advance(minutes: 1)
        prompt.refresh()
        #expect(prompt.exam?.id == id)
        prompt.dismiss(try #require(prompt.exam))
        #expect(prompt.exam == nil && ExamScorePrompt(study: study, exams: plan).exam == nil)
        plan.move(id, to: day("2026-12-29"))
        #expect(prompt.exam?.id == id, "a moved exam asks again")
        #expect(plan.scores.save(ExamResult(exam: LoggedExam(id: id, name: "Trial", day: day("2026-12-29")), sections: [.cars: 125])))
        #expect(prompt.exam == nil && plan.scores.result(first) == nil)
    }

    /// Today can stay open all day, and past midnight.
    @Test func anOpenTodayKeepsTheOfferUpToDate() async throws {
        let study = try study(), account = Harness().app(), models = ScreenModels(study: study, account: account)
        models.tour.finish()
        let id = try add(models.exams, "Trial", "2026-12-30")
        try add(models.exams, "Next", "2026-12-31")
        let window = try window(CGSize(width: 820, height: 1180), RootView(study: study, account: account, navigation: Navigation(), models: models))
        defer { window.isHidden = true }
        #expect(models.scorePrompt.exam == nil)
        clock.advance(minutes: 120)
        NotificationCenter.default.post(name: UIApplication.significantTimeChangeNotification, object: nil)
        #expect(models.scorePrompt.exam?.id == id)
        clock.advance(minutes: 7 * 60)
        NotificationCenter.default.post(name: UIApplication.significantTimeChangeNotification, object: nil)
        #expect(models.exams.today == day("2026-12-31") && models.scorePrompt.exam == nil, "midnight isn't the evening of the next exam")
    }

    @Test func theOfferComesAtFiveWithoutAnythingElseHappening() async throws {
        let study = try study(), plan = ExamPlanModel(study: study), id = try add(plan, "Trial", "2026-12-30"), prompt = ExamScorePrompt(study: study, exams: plan)
        let watching = Task { await prompt.watch(every: .milliseconds(20)) }
        defer { watching.cancel() }
        try await Task.sleep(for: .milliseconds(100))
        #expect(prompt.exam == nil)
        clock.advance(minutes: 120)
        for _ in 0..<500 where prompt.exam == nil { try await Task.sleep(for: .milliseconds(20)) }
        #expect(prompt.exam?.id == id)
    }

    @Test func theOfferIsThereTheNextMorningAndEndsAfterTwoWeeks() throws {
        let study = try study(), plan = ExamPlanModel(study: study)
        try add(plan, "Trial", "2026-12-29")
        let prompt = ExamScorePrompt(study: study, exams: plan)
        #expect(prompt.exam != nil)
        clock.advance(days: 13)
        plan.refresh()
        #expect(prompt.exam != nil)
        clock.advance(days: 1)
        plan.refresh()
        #expect(prompt.exam == nil)
    }

    // MARK: Wording

    @Test func theWordsAreNumbersAndNothingElse() throws {
        let plan = try plan()
        try add(plan, "Exam 1", "2026-12-01", [124, 126, 127, 128])
        #expect(plan.scores.scores.change(.chemPhys) == nil && plan.scores.scores.lowestText == "On Exam 1, your lowest section was Chem/Phys, at 124.")
        #expect(plan.scores.scores.spoken(.cars) == "CARS. Exam 1, Dec 1: 126.")
        try add(plan, "Exam 2", "2026-12-15", [126, 125, 127])
        let scores = plan.scores.scores
        #expect([ExamSection.chemPhys, .cars, .bioBiochem, .psychSoc].map(scores.change) == ["2 higher than Exam 1", "1 lower than Exam 1", "Same as Exam 1", nil])
        #expect(scores.lowestText == "On Exam 2, your lowest section was CARS, at 125. This compares only the 3 sections you entered.")
        try add(plan, "Exam 3", "2026-12-20", [125, 125, 125, 125])
        #expect(plan.scores.scores.lowestText == "On Exam 3, all four sections were the same, at 125.")
    }

    @Test func topicsToWorkOnAreThoseOfTheSection() throws {
        let models = ScreenModels(study: try study(), account: Harness().app())
        try practice(models, [true, false, false, false, false])
        #expect(models.strengths.toWorkOn(in: .bioBiochem).contains("enzymes") && models.strengths.toWorkOn(in: .psychSoc).isEmpty && models.strengths.toWorkOn(in: .cars).isEmpty)
    }

    // MARK: Screens

    private func update(_ window: UIWindow) { for _ in 0..<5 { window.layoutIfNeeded(); RunLoop.main.run(until: .now + 0.05) } }
    private func window(_ size: CGSize, _ view: some View) throws -> UIWindow {
        let window = UIWindow(windowScene: try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first))
        window.frame = CGRect(origin: .zero, size: size)
        window.rootViewController = UIHostingController(rootView: view)
        window.makeKeyAndVisible()
        update(window)
        return window
    }
    private func views<View: UIView>(_ type: View.Type, in view: UIView) -> [View] { ((view as? View).map { [$0] } ?? []) + view.subviews.flatMap { views(type, in: $0) } }

    private struct Control { let (label, frame, isButton): (String, CGRect, Bool) }
    /// Everything VoiceOver can reach, with its frame in the window. SwiftUI only builds this tree while something asks for it.
    private func controls(in window: UIWindow) -> [Control] {
        typealias Switch = @convention(c) (Bool) -> Void
        if let library = dlopen("/usr/lib/libAccessibility.dylib", RTLD_NOW), let symbol = dlsym(library, "_AXSSetAutomationEnabled") { unsafeBitCast(symbol, to: Switch.self)(true) }
        update(window)
        var (found, seen): ([Control], Set<ObjectIdentifier>) = ([], [])
        func visit(_ object: NSObject, _ depth: Int) {
            guard depth < 80, seen.insert(ObjectIdentifier(object)).inserted else { return }
            if object.isAccessibilityElement || object is UITextField {
                // Late in a long run, a text field's accessibility frame can be empty, though the field itself isn't.
                let frame = (object as? UITextField).map { $0.convert($0.bounds, to: window) } ?? window.convert(object.accessibilityFrame, from: nil)
                found.append(Control(label: object.accessibilityLabel ?? "", frame: frame, isButton: object.accessibilityTraits.contains(.button)))
            }
            let count = object.accessibilityElementCount()
            if count != NSNotFound, count > 0 { for index in 0..<count { (object.accessibilityElement(at: index) as? NSObject).map { visit($0, depth + 1) } } }
            for child in object.accessibilityElements ?? [] { (child as? NSObject).map { visit($0, depth + 1) } }
            if let view = object as? UIView { view.subviews.forEach { visit($0, depth + 1) } }
        }
        visit(window, 0)
        return found
    }
    private func expectInside(_ controls: [Control], _ width: CGFloat) {
        for control in controls {
            #expect(control.frame.minX >= -0.5 && control.frame.maxX <= width + 0.5 && control.frame.width > 20 && control.frame.height > 10, "\(control.label) \(control.frame)")
        }
    }

    /// Each control by itself, since what is cut off doesn't make the page wider.
    @Test(arguments: [CGFloat(375), 820, 1180], [DynamicTypeSize.large, .accessibility5]) func everyControlOnTheCardIsInside(_ width: CGFloat, _ type: DynamicTypeSize) throws {
        let models = ScreenModels(study: try study(), account: Harness().app()), plan = models.exams
        try practice(models, [true, false, false, false, false])
        try add(plan, "A practice exam with quite a long name", "2026-12-10", [124, 126, 120, 128])
        try add(plan, "Second exam", "2026-12-15", [125, 126, 121, 128])
        try add(plan, "Without scores", "2026-12-20")
        let card = PracticeExamsCard(plan: plan, strengths: models.strengths, sessions: models.practice, timed: models.timed).environment(Navigation())
        let window = try window(CGSize(width: width, height: 6000), card.frame(maxHeight: .infinity, alignment: .top).dynamicTypeSize(type))
        defer { window.isHidden = true }
        let shown = controls(in: window), buttons = shown.filter(\.isButton)
        for label in ["Bio/Biochem topic", "Change scores for A practice exam", "Change scores for Second exam", "Add scores from Without scores", "All practice exams"] {
            #expect(buttons.contains { $0.label.contains(label) && $0.frame.height >= 44 }, "\(label) in \(buttons.map(\.label))")
        }
        for section in ExamSection.allCases { #expect(shown.contains { $0.label.hasPrefix(section.title + ".") }) }
        expectInside(shown, width)
    }

    @Test(arguments: [CGFloat(375), 700], [DynamicTypeSize.large, .accessibility5]) func everyFieldOfTheSheetIsInside(_ width: CGFloat, _ type: DynamicTypeSize) throws {
        let plan = try plan(), id = try add(plan, "Trial", "2026-12-30", [124])
        var draft = try #require(plan.scores.result(id).map(ScoreDraft.init))
        (draft[.cars], draft[right: .organicChemistry], draft[total: .organicChemistry]) = ("999", "100", "100")
        #expect(plan.scores.keep(draft, for: id))
        let window = try window(CGSize(width: width, height: 6000), ScoreSheet(plan: plan, examID: id).environment(Navigation()).dynamicTypeSize(type))
        defer { window.isHidden = true }
        let fields = ExamSection.allCases.map { "\($0.title) score" } + ReportSubject.allCases.flatMap { ["\($0.title), number right", "\($0.title), number of questions"] }
        // A slow computer can need longer to lay out the first sheet.
        var shown = controls(in: window)
        for _ in 0..<40 where views(UITextField.self, in: window).count < fields.count { shown = controls(in: window) }
        let found = views(UITextField.self, in: window), seen = "\(found.map { "\($0.accessibilityLabel ?? "no name") \($0.convert($0.bounds, to: window))" })"
        #expect(found.count == fields.count && found.allSatisfy { $0.bounds.width >= 60 && $0.bounds.height >= 20 }, "\(seen)")
        // Late in a long run on GitHub, the fields had no names, though everything else had. A plain field that surely has one tells whether that is iOS or the sheet.
        let named = Set(fields).isSubset(of: shown.map(\.label))
        if !named {
            let plain = try self.window(CGSize(width: width, height: 400), Form { TextField("", text: .constant("")).accessibilityLabel("Plain field") })
            defer { plain.isHidden = true }
            let isNaming = controls(in: plain).contains { $0.label == "Plain field" }
            print("Fields without their names. A plain field has \(isNaming ? "its name" : "none either"). \(seen)")
            #expect(!isNaming, "\(seen)")
        }
        for label in ["Cancel", "Save", "Delete these scores", "A section score is from 118 to 132."] { #expect(shown.contains { $0.label == label }, "\(label)") }
        expectInside(shown.filter { !$0.label.contains("scroll bar") }, width)
    }

    /// None, one and several exams, at every width.
    // MARK: Imported reports

    private func imported(_ plan: ExamPlanModel, _ change: (inout ReportFixture) -> Void = { _ in }) throws {
        var fixture = ReportFixture()
        change(&fixture)
        #expect(ReportImport(plan, try ReportPDF.read(fixture.data())).save())
    }

    @Test(arguments: [CGFloat(375), 820, 1180], [DynamicTypeSize.large, .accessibility5]) func everyControlOfTheReportsIsInside(_ width: CGFloat, _ type: DynamicTypeSize) throws {
        let models = ScreenModels(study: try study(), account: Harness().app()), plan = models.exams
        try imported(plan) { ($0.name, $0.taken, $0.ago) = ("Trial 2", "11/22/26", 41); $0.areas[0].1 = 12; $0.areas[1].1 = 13 }
        try imported(plan)
        let card = PracticeExamsCard(plan: plan, strengths: models.strengths, sessions: models.practice, timed: models.timed).environment(Navigation())
        let window = try window(CGSize(width: width, height: 9000), card.frame(maxHeight: .infinity, alignment: .top).dynamicTypeSize(type))
        defer { window.isHidden = true }
        let shown = controls(in: window)
        for label in ["Import a report", "Everything in the report on Trial 3"] { #expect(shown.contains { $0.label == label && $0.isButton && $0.frame.height >= 44 }, "\(label)") }
        #expect(shown.contains { $0.label == "Foundational concept 1, Proteins, genes and metabolism. 17 of 30 right, 57%. Was 12 of 30 (40%) on Trial 2, Nov 22." })
        #expect(shown.contains { $0.label == "Foundational concept 10, Inequality. 3 of 4 right, 75%." }, "too few to compare")
        #expect(!shown.contains { $0.label == "Everything in the report on Trial 2" }, "only the newest is open")
        expectInside(shown, width)
    }

    @Test(arguments: [CGFloat(375), 700], [DynamicTypeSize.large, .accessibility5]) func everyFieldOfAReportIsNamedAndInside(_ width: CGFloat, _ type: DynamicTypeSize) throws {
        let model = ReportImport(try plan(), try ReportPDF.read(ReportFixture().data()))
        let window = try window(CGSize(width: width, height: 20_000), ReportReviewSheet(model: model).environment(Navigation()).dynamicTypeSize(type))
        defer { window.isHidden = true }
        // A name, 4 scores, the total, 4 sections, 10 areas, 7 subjects, 7 skills, 5 levels and 4 kinds with two fields each, and 6 numbers.
        let count = 6 + 37 * 2 + 6
        var shown = controls(in: window)
        for _ in 0..<40 where views(UITextField.self, in: window).count < count { shown = controls(in: window) }
        let found = views(UITextField.self, in: window)
        #expect(found.count == count && found.allSatisfy { $0.bounds.width >= 60 && $0.bounds.height >= 20 }, "\(found.count)")
        let names = ["Name of the exam", "Psych/Soc score", "Total score", "5. Chemistry of living systems, number right", "Psychology and sociology, number of questions", "Changed from wrong to right"]
        if !Set(names).isSubset(of: shown.map(\.label)) {
            // As in `everyFieldOfTheSheetIsInside`.
            let plain = try self.window(CGSize(width: width, height: 400), Form { TextField("", text: .constant("")).accessibilityLabel("Plain field") })
            defer { plain.isHidden = true }
            #expect(!controls(in: plain).contains { $0.label == "Plain field" }, "\(Set(names).subtracting(shown.map(\.label)))")
        }
        for label in ["Cancel", "Save", "Worked out from the total and the other three. It isn’t in the file.", "The file shows these numbers right only in pictures, so they couldn’t be read. A row without one isn’t saved."] { #expect(shown.contains { $0.label.contains(label) }, "\(label)") }
        expectInside(shown.filter { !$0.label.contains("scroll bar") }, width)
    }

    @Test(arguments: [CGSize(width: 820, height: 1180), CGSize(width: 1180, height: 820), CGSize(width: 375, height: 800)], [DynamicTypeSize.large, .accessibility5])
    func progressFits(_ size: CGSize, _ type: DynamicTypeSize) throws {
        let study = try study(), account = Harness().app(), models = ScreenModels(study: study, account: account), navigation = Navigation()
        models.tour.finish()
        navigation.destination = .progress
        let window = try window(size, RootView(study: study, account: account, navigation: navigation, models: models).dynamicTypeSize(type))
        defer { window.isHidden = true }
        var heights: [CGFloat] = []
        for count in 0..<3 {
            if count > 0 { try add(models.exams, "Practice exam \(count)", "2026-12-\(10 + count)", [124 + count, 126, 127, 128]) }
            update(window)
            let page = try #require(views(UIScrollView.self, in: window).first { $0.bounds.width > size.width * 0.9 })
            #expect(page.contentSize.width <= size.width + 1)
            heights.append(page.contentSize.height)
        }
        #expect(heights[1] > heights[0] + 200 && heights[2] > heights[1])
    }

    @Test(arguments: [DynamicTypeSize.large, .accessibility5]) func theSheetHasOneFieldForEachSection(_ type: DynamicTypeSize) throws {
        let plan = try plan(), id = try add(plan, "Trial", "2026-12-30")
        let window = try window(CGSize(width: 700, height: 2600), ScoreSheet(plan: plan, examID: id).environment(Navigation()).dynamicTypeSize(type))
        defer { window.isHidden = true }
        let fields = views(UITextField.self, in: window)
        #expect(fields.count == 4 && fields.allSatisfy { $0.bounds.height >= 20 && $0.bounds.width >= 60 })
    }

    @Test func commandReturnSavesOnlyWhatIsComplete() async throws {
        let plan = try plan(), id = try add(plan, "Trial", "2026-12-30"), save = "\(EventModifiers.command.rawValue) \r"
        final class Time { var now = 100.0 }
        let time = Time(), keys = Keys { time.now }
        func open() throws -> UIWindow { try window(CGSize(width: 700, height: 1000), ScoreSheet(plan: plan, examID: id).environment(\.keys, keys)) }
        func settle(until isDone: () -> Bool) async throws { for _ in 0..<60 where !isDone() { try await Task.sleep(for: .milliseconds(50)) } }
        _ = plan.scores.keep({ var draft = ScoreDraft(); draft[.cars] = "12"; return draft }(), for: id)
        var shown = try open()
        try await settle { !keys.items.isEmpty }
        #expect(!keys.items.contains { $0.id == save })
        shown.isHidden = true
        shown.rootViewController = nil
        _ = plan.scores.keep({ var draft = ScoreDraft(); draft[.cars] = "126"; return draft }(), for: id)
        shown = try open()
        defer { shown.isHidden = true }
        try await settle { keys.items.contains { $0.id == save } }
        time.now += 2
        keys.press(save)
        #expect(numbers(plan, id) == [nil, 126, nil, nil])
    }
}
