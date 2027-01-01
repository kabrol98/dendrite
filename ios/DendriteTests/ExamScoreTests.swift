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

    @Test func anUnfinishedEntryOutlastsTheAppAndGoesWhenDiscarded() throws {
        let plan = try plan(), id = try add(plan, "Trial", "2026-12-30")
        try #require(ScoreEditor(plan, examID: id)).draft[.chemPhys] = "12"
        let editor = try #require(ScoreEditor(self.plan(), examID: id))
        #expect(editor.draft[.chemPhys] == "12" && editor.hasUnsaved && !editor.canSave)
        editor.discard()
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

    // MARK: The exam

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
        func look(_ name: String, _ scores: [Int]) async throws -> [String] {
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
            return labels + week + goals + ["\(models.plan.offer?.count ?? -1)", "\(TodayStep.next(lessons: models.lessons, sessions: models.practice, plan: models.plan, examLog: models.examLog) == .reviewDue(0))"]
        }
        let (without, with) = (try await look("without", []), try await look("with", [118, 132, 118, 118]))
        #expect(without == with)
    }

    @Test func noFileAndNoRequestHoldsThem() async throws {
        let study = try study(), models = ScreenModels(study: study, account: Harness().app()), plan = models.exams
        try practice(models, [true, false, false, false, false])
        let id = try add(plan, "Zzexam", "2026-12-28", [131, 131, 131, 131]), editor = try #require(ScoreEditor(plan, examID: id))
        (editor.draft[right: .sociology], editor.draft[total: .sociology]) = ("737", "797")
        #expect(editor.save())
        let marks = ["Zzexam", "zzexam", "131", "524", "737", "797", "exam.scores"]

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

    /// None, one and several exams, at every width.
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
