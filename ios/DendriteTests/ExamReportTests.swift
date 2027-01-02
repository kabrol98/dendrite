import DendriteCore
import DendriteStoreSQLite
import Foundation
import SwiftUI
import Testing
import UIKit
@testable import Dendrite

/// Made-up reports. The clock starts on Wednesday, December 30, 2026, at 15:00, and the drawn report is of December 6.
@MainActor final class ExamReportTests {
    private let clock = StudyClock()
    private let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)

    init() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: folder) }

    private func study(_ name: String = "live") throws -> StudyModel {
        try StudyModel(store: SQLiteStudyStore(path: folder.appending(path: name + ".sqlite").path(percentEncoded: false)), deck: StudyModel.bundledDeck(), starter: .demo(), now: { [clock] in clock.now })
    }
    private func plan(_ name: String = "live") throws -> ExamPlanModel { ExamPlanModel(study: try study(name)) }
    private func day(_ text: String) -> LocalDay { LocalDay(text)! }
    private func file(_ data: Data, _ name: String = "report.pdf") throws -> URL {
        let url = folder.appending(path: name)
        try data.write(to: url)
        return url
    }
    private func reading(_ change: (inout ReportFixture) -> Void = { _ in }) throws -> ReportReading {
        var fixture = ReportFixture()
        change(&fixture)
        return try ReportFile.read(file(fixture.data()))
    }
    @discardableResult
    private func add(_ plan: ExamPlanModel, _ name: String, _ on: String, cars: Int? = nil) throws -> String {
        plan.add(name, on: day(on))
        let id = try #require(plan.plan.exams.last).id
        if let cars {
            let editor = try #require(ScoreEditor(plan, examID: id))
            editor.draft[.cars] = "\(cars)"
            #expect(editor.save())
        }
        return id
    }

    // MARK: Saving

    @Test func aReportIsReadHereCheckedAndSavedWithItsScores() throws {
        let plan = try plan(), model = ReportImport(plan, try reading())
        #expect(model.canSave && model.candidates.isEmpty && model.previous == nil && !model.hasEdits && model.isWorkedOut(.psychSoc))
        #expect(plan.reports.reports.reports.isEmpty && plan.scores.scores.results.isEmpty, "nothing before Save")
        model.draft[.right(.area(2))] = "9"
        #expect(model.isUncertain(.row(.area(2)), model.draft.check), "it no longer adds up")
        model.draft[.right(.area(2))] = "8"
        #expect(model.save())
        let reopened = try self.plan(), report = try #require(reopened.reports.reports.reports.first), result = try #require(reopened.scores.result(report.id))
        #expect(report.exam.name == "Trial 3" && report.exam.day == day("2026-12-06") && report.total == 496 && report.workedOut == .psychSoc && report.counts[.area(5)] == .init(right: 13, total: 34))
        #expect(result.total == 496 && result.sections[.psychSoc] == 124 && result.subjects[.physics] == .init(right: 6, total: 16) && result.subjects[.psychology] == nil)
        #expect(report.counts[.psychSoc] == .init(right: 29, total: 61) && report.counts[.subject(.physics)] == nil && report.counts[.passage(.discrete)] == nil)
        #expect(reopened.plan.exams.isEmpty && reopened.exam(report.id) == nil, "it isn't put in her plan")
        #expect(try Set(FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false)).filter { $0.hasSuffix("pdf") }) == ["report.pdf"], "no copy is kept")
    }

    @Test func importingItAgainReplacesItAndNeverDoublesIt() throws {
        let plan = try plan()
        #expect(try ReportImport(plan, reading()).save())
        let again = ReportImport(plan, try reading { $0.seed = 9 })
        #expect(again.previous != nil && again.replaceNote?.contains("imported this report before") == true && again.candidates.isEmpty && again.canSave)
        again.draft[.right(.area(1))] = "16"
        #expect(again.save(isConfirmed: true))
        #expect(plan.reports.reports.reports.count == 1 && plan.scores.scores.results.count == 1 && plan.reports.reports.reports[0].counts[.area(1)]?.right == 16)
    }

    @Test func itAsksWhenItCouldBeAnExamThatIsThere() throws {
        let plan = try plan(), sameDay = try add(plan, "Saturday test", "2026-12-06", cars: 119), sameName = try add(plan, "trial 3", "2026-12-13")
        try add(plan, "Trial 3", "2027-01-09")
        try add(plan, "Trial 4", "2026-12-20")
        let model = ReportImport(plan, try reading())
        #expect(Set(model.candidates.map(\.id)) == [sameDay, sameName] && model.needsChoice && !model.canSave && !model.save(), "one that is still ahead can't be it")
        model.choice = .exam(sameDay)
        #expect(model.canSave && model.replaceNote?.contains("already entered scores") == true)
        model.draft[.score(.chemPhys)] = ""
        #expect(model.save() && plan.scores.result(sameDay)?.sections == [.cars: 125, .bioBiochem: 126, .psychSoc: 124])
        #expect(try plan.reports.report(sameDay)?.exam.name == "Saturday test" && ReportImport(plan, reading()).previous?.id == sameDay, "known again under its new name")
        let own = ReportImport(try self.plan("other"), try reading())
        try add(own.plan, "Other", "2026-12-06")
        #expect(own.needsChoice)
        own.choice = .own
        #expect(own.save() && own.plan.reports.reports.reports.first?.exam.name == "Trial 3")
    }

    @Test func whatIsMissingStaysEmptyAndTheDayIsNeeded() throws {
        let plan = try plan(), model = ReportImport(plan, try reading { $0.taken = "12/6/2"; $0.total = nil })
        #expect(model.draft.day == nil && model.dayProblem?.contains("wasn’t found") == true && !model.canSave && model.draft[.score(.psychSoc)].isEmpty && model.draft[.total].isEmpty)
        model.draft.day = day("2026-12-31")
        #expect(model.dayProblem?.contains("still ahead") == true && !model.canSave)
        model.draft.day = day("2026-12-06")
        #expect(model.save() && plan.scores.scores.results[0].total == nil)
        let again = ReportImport(plan, try reading { $0.taken = "12/6/2" })
        again.draft.day = day("2026-12-06")
        #expect(again.previous != nil, "also without the day in the file")
    }

    @Test func itCanBeTypedIn() throws {
        let plan = try plan(), model = ReportImport(plan)
        #expect(!model.canSave && !model.hasEdits)
        (model.draft.name, model.draft.day) = (" Paper test ", day("2026-12-05"))
        #expect(!model.canSave, "nothing in it")
        model.draft[.right(.area(3))] = "4"
        #expect(!model.canSave && model.draft.problem(.area(3)) != nil)
        model.draft[.questions(.area(3))] = "3"
        #expect(model.draft.problem(.area(3))?.contains("more than") == true)
        model.draft[.questions(.area(3))] = "12"
        model.draft[.gained] = "3"
        #expect(!model.canSave)
        model.draft[.gained] = ""
        #expect(model.save() && plan.reports.reports.reports.first?.exam.name == "Paper test" && plan.scores.scores.results.isEmpty)
    }

    @Test func aFileThatCannotBeReadSaysWhy() throws {
        func failure(_ data: Data) throws -> ReportFile.Failure? { let url = try file(data, "other.pdf"); do { _ = try ReportFile.read(url); return nil } catch { return error } }
        var locked = ReportFixture()
        locked.password = "secret"
        #expect(try failure(locked.data()) == .pdf(.locked) && failure(Data("no".utf8)) == .pdf(.notAPDF) && failure(Data()) == .unavailable)
        #expect(try failure(ReportFixture.pdf([{ $0.fill(CGRect(x: 9, y: 9, width: 99, height: 99)) }])) == .pdf(.noText))
        for reason in [ReportFile.Failure.unavailable, .pdf(.locked), .pdf(.noText), .pdf(.otherKind), .pdf(.notAPDF), .pdf(.tooLarge)] { #expect(ReportFile.message(for: reason).contains("type the numbers in")) }
    }

    // MARK: Asking before it is saved

    @Test func numbersThatDoNotAddUpAreAskedAboutOnSave() throws {
        let plan = try plan(), model = ReportImport(plan, try reading { $0.areas[4].1 = 12; $0.passageRight["CARS"] = 30 })
        #expect(model.canSave && !model.save() && model.asks && plan.reports.reports.reports.isEmpty && plan.scores.scores.results.isEmpty)
        #expect(model.questions == ["The foundational concepts add up to 83 of 177, but the three science sections have 84 of 177.", "CARS is 31 of 53 as a section, but its passages add up to 30 of 53."] && model.questionTitle == "Some numbers don’t add up")
        // Check again, and nothing is left to ask about.
        model.asks = false
        model.draft[.right(.area(5))] = "13"
        #expect(model.questions.count == 1 && model.isUncertain(.row(.section(.cars)), model.draft.check))
        #expect(model.save(isConfirmed: true) && plan.reports.reports.reports.count == 1)

        let scores = ReportImport(try self.plan("other"), try reading { $0.total = 520 })
        #expect(!scores.save() && scores.questions == ["The total and the other three would leave 148 for Psych/Soc, which isn’t a possible score."])
        scores.draft[.total] = "496"
        #expect(scores.save(), "it asks only while there is something")

        // Two changes that even out in every sum still don't fit the passages.
        let even = ReportImport(try self.plan("even"), try reading())
        (even.draft[.right(.section(.chemPhys))], even.draft[.right(.section(.bioBiochem))]) = ("21", "35")
        #expect(even.draft.check.problems.isEmpty && !even.save() && even.questions.count == 2)
    }

    @Test func scoresSheTypedAndDidNotSaveAreKeptOrAskedAbout() throws {
        func typed(_ name: String, _ change: (inout ScoreDraft) -> Void) throws -> (plan: ExamPlanModel, id: String, model: ReportImport) {
            let id = try add(self.plan(name), "Trial 3", "2026-12-06")
            try change(&#require(ScoreEditor(self.plan(name), examID: id)).draft)
            // After a relaunch.
            let plan = try self.plan(name), model = ReportImport(plan, try reading())
            model.choice = .exam(id)
            return (plan, id, model)
        }
        // The file has no row for psychology, and the same number for CARS.
        let kept = try typed("kept") { $0[.cars] = "125"; $0[right: .psychology] = "11"; $0[total: .psychology] = "30"; $0[right: .sociology] = "9" }
        #expect(kept.model.questions.isEmpty && kept.model.replaceNote?.contains("stays as you typed it") == true && kept.model.save())
        for plan in [kept.plan, try self.plan("kept")] {
            let draft = try #require(plan.scores.draft(kept.id))
            #expect(draft[right: .psychology] == "11" && draft[total: .psychology] == "30" && draft[right: .sociology] == "9" && draft[.chemPhys] == "121")
            #expect(plan.scores.result(kept.id)?.subjects[.psychology] == nil, "not saved for her")
        }
        // Different numbers are asked about, and everything the file has is its own afterwards.
        let other = try typed("other") { $0[.cars] = "123"; $0[right: .physics] = "7" }
        #expect(!other.model.save() && other.model.asks && other.plan.scores.draft(other.id)?[.cars] == "123" && other.plan.reports.reports.reports.isEmpty)
        #expect(other.model.questionTitle == "Replace what you typed?" && other.model.questions == ["You typed 123 for CARS and didn’t save it. The report has 125.", "You typed 7 of – for Physics and didn’t save it. The report has 6 of 16."])
        #expect(other.model.save(isConfirmed: true) && other.plan.scores.result(other.id)?.sections[.cars] == 125)
        #expect(try other.plan.scores.draft(other.id) == nil && self.plan("other").scores.draft(other.id) == nil)
    }

    @Test func aScoreChangedByHandAgreesWithTheReportsTotal() throws {
        let plan = try plan()
        #expect(try ReportImport(plan, reading()).save())
        let report = plan.reports.reports.reports[0], editor = try #require(ScoreEditor(plan, examID: report.id))
        #expect(report.workedOut == .psychSoc && report.total(with: plan.scores.result(report.id)).note == nil)
        editor.draft[right: .physics] = "7"
        #expect(editor.save() && plan.reports.report(report.id)?.workedOut == .psychSoc, "a subject says nothing about that")
        let second = try #require(ScoreEditor(plan, examID: report.id))
        second.draft[.chemPhys] = "123"
        #expect(second.save())
        for plan in [plan, try self.plan()] {
            let report = try #require(plan.reports.report(report.id)), total = report.total(with: plan.scores.result(report.id))
            #expect(report.workedOut == nil && total.score == 498 && total.note == "The section scores add up to this. The total on the report is 496.")
        }
        // On the page before saving too.
        let model = ReportImport(try self.plan("other"), try reading())
        model.draft[.score(.chemPhys)] = "123"
        #expect(!model.isWorkedOut(.psychSoc) && model.questions.count == 1)
    }

    // MARK: Following the exam

    @Test func itFollowsItsExamAndGoesWithIt() throws {
        let plan = try plan(), id = try add(plan, "Saturday test", "2026-12-06"), model = ReportImport(plan, try reading())
        model.choice = .exam(id)
        #expect(model.save() && plan.deleteWarning(id).contains("score report you imported"))
        plan.change(id, "Renamed", day("2026-12-07"))
        #expect(plan.reports.report(id)?.exam == LoggedExam(id: id, name: "Renamed", day: day("2026-12-07")))
        #expect(plan.delete(id))
        let reopened = try self.plan()
        #expect(reopened.reports.reports.reports.isEmpty && reopened.scores.scores.results.isEmpty)
        #expect(!reopened.deleteWarning(id).contains("score report"))
    }

    @Test func deletingScoresTakesTheReportAndDeletingAReportLeavesTheScores() throws {
        let plan = try plan()
        #expect(try ReportImport(plan, reading()).save())
        let id = plan.reports.reports.reports[0].id
        #expect(plan.reports.delete(id) && plan.scores.result(id) != nil)
        let again = ReportImport(plan, try reading())
        #expect(again.needsChoice, "its scores are still there")
        again.choice = .exam(id)
        #expect(again.save())
        let editor = try #require(ScoreEditor(plan, examID: id))
        #expect(editor.hasReport && editor.delete())
        let reopened = try self.plan()
        #expect(reopened.reports.reports.reports.isEmpty && reopened.scores.scores.results.isEmpty)
    }

    @Test func aFailedSaveChangesNeither() throws {
        let store = FailingStore(), study = try StudyModel(store: store, deck: StudyModel.bundledDeck(), starter: .demo(), now: { [clock] in clock.now })
        let plan = ExamPlanModel(study: study), model = ReportImport(plan, try reading())
        store.failsToSaveSettings = true
        #expect(!model.save() && model.saveFailed && plan.reports.reports.reports.isEmpty && plan.scores.scores.results.isEmpty)
        store.failsToSaveSettings = false
        #expect(model.save() && plan.reports.reports.reports.count == 1)
    }

    // MARK: Damaged, newer, backed up

    @Test(arguments: [#"{"version":2,"reports":[]}"#, "damaged"]) func whatCannotBeReadIsNeverOverwritten(_ text: String) throws {
        let study = try study(), data = Data(text.utf8)
        try study.store.saveSetting(ExamReports.key, data)
        let plan = ExamPlanModel(study: study), id = try add(plan, "Trial", "2026-12-06", cars: 120)
        #expect(try plan.reports.isUnreadable && plan.deleteWarning(id).contains("reports can’t be read") && !ReportImport(plan, reading()).save())
        plan.change(id, "Renamed", day("2026-12-07"))
        #expect(plan.delete(id))
        #expect(try study.store.setting(ExamReports.key) == data)
        #expect(plan.reports.startOver() && !plan.reports.isUnreadable)
        #expect(try study.store.setting(ExamReports.key) == nil && study.store.setting(ExamReportsModel.keptKey(1)) == data, "set aside")
        #expect(try ReportImport(plan, reading()).save())
    }

    private func restore(_ source: StudyModel, into target: StudyModel) async throws {
        let backup = BackupModel(study: source, folder: folder.appending(path: "out"))
        await backup.prepare()
        let url = try #require(backup.document?.url), incoming = BackupModel(study: target, folder: folder.appending(path: "in"))
        await incoming.open(.success(url))
        try #require(incoming.pending != nil)
        incoming.restore()
    }

    @Test func aBackupBringsThemAndAnOlderOneClearsThem() async throws {
        let first = try study(), old = try study("old"), target = try study("target"), plan = ExamPlanModel(study: first)
        #expect(try ReportImport(plan, reading()).save())
        try await restore(first, into: target)
        #expect(ExamPlanModel(study: target).reports.reports == plan.reports.reports)
        try await restore(old, into: target)
        #expect(ExamPlanModel(study: target).reports.reports.reports.isEmpty && target.load(ExamReports.key) as [String: String]? == nil)
        first.eraseEverything()
        #expect(ExamPlanModel(study: first).reports.reports.reports.isEmpty && !plan.reports.delete("any"))
    }

    // MARK: Nothing sent or shared, nothing changed

    @Test func neitherTheFilesSheSharesNorTheLogHoldAnyOfIt() async throws {
        let study = try study(), harness = Harness(), models = ScreenModels(study: study, account: harness.app())
        func files() async throws -> [String] {
            let share = ProgressShare(study: study, sessions: models.practice, plan: models.plan, exams: models.exams, folder: folder.appending(path: "share"))
            await share.prepare()
            let files = try #require(share.files)
            return [try String(contentsOf: files.summary, encoding: .utf8), try String(contentsOf: files.data, encoding: .utf8)]
        }
        let before = try await files(), labels = models.strengths.strengths?.standings, goals = models.exams.plan, due = models.plan.offer
        #expect(try ReportImport(models.exams, reading { $0.name = "Zebra 77" }).save())
        let after = try await files()
        #expect(before == after && ProgressShare.excluded.contains { $0.contains("imported score reports") })
        #expect(models.strengths.strengths?.standings == labels && models.exams.plan == goals && models.plan.offer == due)
        #expect(harness.provider.requests.isEmpty && !harness.log.text.contains("Zebra"))
    }

    @Test func aMoveIsOnlyNumbers() {
        var reports = ExamReports()
        for (id, day, right) in [("a", "2026-12-06", 4), ("b", "2026-12-20", 7)] {
            reports.save(.init(exam: .init(id: id, name: "Trial \(id)", day: self.day(day)), printed: .init(name: nil, day: nil), imported: self.day(day), counts: [.area(4): .init(right: right, total: 20)]))
        }
        #expect(reports.moveText(4, on: "b") == "Was 4 of 20 (20%) on Trial a, Dec 6" && reports.moveText(4, on: "a") == nil)
    }
}
