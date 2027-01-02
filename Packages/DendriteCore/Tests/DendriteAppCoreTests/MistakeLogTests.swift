import DendriteCore
import DendriteStoreSQLite
import Foundation
import SQLite3
import Testing
@testable import DendriteAppCore

/// Made-up exams. The clock starts on Wednesday, December 30, 2026, at 15:00.
@MainActor final class MistakeLogTests {
    let clock = StudyClock()
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)

    init() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: folder) }

    private func study(_ name: String = "live") throws -> StudyModel {
        let path = folder.appending(path: name + ".sqlite").path(percentEncoded: false)
        return try StudyModel(store: SQLiteStudyStore(path: path), deck: StudyModel.bundledDeck(), now: { [clock] in clock.now })
    }
    private func day(_ text: String) -> LocalDay { LocalDay(text)! }

    private func draft(_ section: ExamSection = .bioBiochem, _ topic: String? = "enzymes", _ reason: MistakeReason = .misread, note: String = "") -> MistakeDraft {
        var draft = MistakeDraft()
        (draft.section, draft.topicID, draft.reason, draft.note) = (section, topic, reason, note)
        return draft
    }

    /// A plan with one exam on the given day and one mistake logged for it.
    private func logged(_ study: StudyModel, on day: String = "2026-12-29") throws -> (plan: ExamPlanModel, exam: PracticeExam) {
        let plan = ExamPlanModel(study: study)
        plan.add("Trial", on: self.day(day))
        let exam = try #require(plan.exams.first)
        #expect(plan.mistakes.save(draft(note: "Units"), to: exam.id, on: exam))
        return (plan, exam)
    }

    // MARK: Logging

    @Test func aMistakeIsLoggedChangedAndDeletedAndARelaunchShowsTheSame() throws {
        let (plan, exam) = try logged(study())
        clock.advance(minutes: 1)
        #expect(plan.mistakes.save(draft(.cars, nil, .ranOutOfTime, note: " Two\nlines "), to: exam.id, on: exam))
        var entries = plan.mistakes.entries(exam.id)
        #expect(entries.map(plan.mistakes.title) == ["CARS", plan.mistakes.topicName("enzymes")] && entries[0].note == "Two lines")
        #expect(entries[0].logged == clock.now && plan.mistakes.countText(exam.id) == "2 mistakes logged")

        let old = entries[1]
        clock.advance(days: 1)
        #expect(plan.mistakes.save(draft(.chemPhys, "enzyme_kinetics", .reasoningSlip, note: "New"), to: exam.id, on: exam, changing: old))
        let reopened = ExamPlanModel(study: try study()).mistakes
        #expect(reopened.log == plan.mistakes.log)
        entries = reopened.entries(exam.id)
        #expect(entries.count == 2 && entries[1].id == old.id && entries[1].logged == old.logged && entries[1].reason == .reasoningSlip)
        #expect(entries[1].note == "New")

        #expect(reopened.delete(entries[0]) && reopened.countText(exam.id) == "1 mistake logged")
        #expect(ExamPlanModel(study: try study()).mistakes.count(exam.id) == 1)
    }

    @Test func aDraftNeedsASectionAReasonAndATopicExceptInCARS() throws {
        #expect(!MistakeDraft().isReady && !draft(.psychSoc, nil).isReady)
        var draft = draft()
        #expect(draft.isReady && draft.hasContent)
        draft.reason = nil
        #expect(!draft.isReady)
        draft.reason = .didNotKnow
        draft.section = .chemPhys
        #expect(draft.topicID == "enzymes", "sections share topics")
        draft.section = .cars
        #expect(draft.topicID == nil && draft.isReady)
        draft = MistakeDraft()
        draft.section = .cars
        #expect(!draft.hasContent, "a carried over section is nothing to lose")
        let plan = try logged(study()).plan
        #expect(!plan.mistakes.save(MistakeDraft(), to: plan.exams[0].id, on: plan.exams[0]) && plan.mistakes.log.mistakes.count == 1)
    }

    // MARK: Topics

    @Test func everyTopicCanBeFoundInItsSections() throws {
        let mistakes = ExamPlanModel(study: try study()).mistakes
        let syllabus = try StarterBank(files: []).syllabus
        let offered = ExamSection.allCases.flatMap { mistakes.groups(in: $0, examID: "none").flatMap(\.topics) }
        #expect(Set(offered) == Set(syllabus.topics) && mistakes.groups(in: .cars, examID: "none").isEmpty)
        // Amino acids belong to Bio/Biochem and are also listed under a Chem/Phys category.
        for section in [ExamSection.bioBiochem, .chemPhys] {
            #expect(mistakes.groups(in: section, examID: "none").contains { $0.topics.contains { $0.id == "amino_acids" } })
        }
        for topic in syllabus.topics {
            #expect(mistakes.search(topic.name, in: .psychSoc).contains { $0.topics.contains(topic) }, "\(topic.name)")
        }
    }

    @Test func searchTakesWordsInAnyOrderAndPutsTheSectionFirst() throws {
        let mistakes = ExamPlanModel(study: try study()).mistakes
        #expect(mistakes.search("ACIDS  amino", in: .bioBiochem).first?.topics.contains { $0.id == "amino_acids" } == true)
        let elsewhere = mistakes.search("enzymes", in: .psychSoc)
        #expect(elsewhere.map(\.name) == ["Other sections"] && elsewhere[0].topics.contains { $0.id == "enzymes" })
        #expect(mistakes.search("enzymes", in: .bioBiochem).first?.name == "Bio/Biochem")
        // Everyday names work too, in the section or outside it.
        #expect(mistakes.search("krebs", in: .bioBiochem).first?.topics.map(\.id) == ["citric_acid_cycle", "citric_acid_cycle_control"])
        #expect(mistakes.search("krebs", in: .psychSoc).map(\.name) == ["Other sections"])
        #expect(mistakes.search("zzz", in: .bioBiochem).isEmpty && mistakes.search("  ", in: .bioBiochem).isEmpty)
    }

    @Test func topicsAlreadyLoggedForTheExamComeFirst() throws {
        let (plan, exam) = try logged(study())
        let group = try #require(plan.mistakes.groups(in: .bioBiochem, examID: exam.id).first)
        #expect(group.id == "logged" && group.topics.map(\.id) == ["enzymes"])
        #expect(plan.mistakes.groups(in: .psychSoc, examID: exam.id).first?.id != "logged")
        #expect(plan.mistakes.groups(in: .bioBiochem, examID: "other").first?.id != "logged")
    }

    // MARK: The exam's day

    @Test func loggingOpensOnTheExamsOwnDayAtMidnight() throws {
        let plan = ExamPlanModel(study: try study())
        plan.add("Trial", on: day("2026-12-31"))
        // 23:59 in New York, then midnight.
        clock.date = try Date("2026-12-31T04:59:00Z", strategy: .iso8601)
        plan.refresh()
        #expect(!plan.canLogMistakes(plan.exams[0]))
        clock.advance(minutes: 1)
        plan.refresh()
        #expect(plan.canLogMistakes(plan.exams[0]))
        #expect(plan.mistakes.save(draft(), to: plan.exams[0].id, on: plan.exams[0]))
        #expect(plan.mistakes.log.mistakes[0].logged.localDay == day("2026-12-31"))
        clock.advance(days: 1)
        plan.refresh()
        #expect(plan.past.count == 1 && plan.canLogMistakes(plan.past[0]) && plan.mistakes.count(plan.past[0].id) == 1)
    }

    // MARK: Moving and deleting exams

    @Test func deletingAnExamKeepsItsLogWithItsLatestNameAndDay() throws {
        let (plan, exam) = try logged(study())
        plan.rename(exam.id, "Trial A")
        plan.move(exam.id, to: day("2026-12-28"))
        #expect(plan.removedExams.isEmpty)
        plan.delete(exam.id)
        let removed = [ExamPlanModel.RemovedExam(id: exam.id, name: "Trial A", day: day("2026-12-28"))]
        #expect(plan.removedExams == removed && plan.mistakes.count(exam.id) == 1)

        let reopened = ExamPlanModel(study: try study())
        #expect(reopened.exams.isEmpty && reopened.removedExams == removed)
        let entry = try #require(reopened.mistakes.entries(exam.id).first)
        #expect(reopened.mistakes.save(draft(note: "Changed"), to: exam.id, on: nil, changing: entry))
        #expect(reopened.removedExams == removed && reopened.mistakes.entries(exam.id)[0].note == "Changed")
        #expect(reopened.mistakes.deleteLog(of: exam.id) && reopened.removedExams.isEmpty)
        #expect(ExamPlanModel(study: try study()).mistakes.log == MistakeLog())
    }

    @Test func movingAnExamToALaterDayKeepsItsLog() throws {
        let (plan, exam) = try logged(study())
        plan.move(exam.id, to: day("2027-01-30"))
        #expect(!plan.canLogMistakes(plan.exams[0]) && plan.mistakes.count(exam.id) == 1 && plan.removedExams.isEmpty)
        let reopened = ExamPlanModel(study: try study())
        #expect(reopened.mistakes.count(exam.id) == 1 && reopened.mistakes.log.loggedTopics[0].examDay == day("2026-12-30"), "the miss stays in the past")
    }

    @Test func aPlanThatCannotBeReadLeavesTheLogInReach() throws {
        let study = try study()
        let id = try logged(study).exam.id
        try study.store.saveSetting(ExamPlanModel.key, Data("not json".utf8))
        let plan = ExamPlanModel(study: try self.study())
        #expect(plan.isUnreadable && plan.removedExams.map(\.id) == [id] && !plan.canDeleteMistakes, "nothing was removed, so no delete is offered")
        plan.startNewPlan()
        #expect(!plan.isUnreadable && plan.removedExams.map(\.name) == ["Trial"] && plan.canDeleteMistakes)
    }

    // MARK: Storage

    @Test func aBackupCarriesTheLogAndAnOlderOneClearsIt() async throws {
        let (source, target, older) = (try study("source"), try study("target"), try study("older"))
        let saved = try logged(source)
        let replaced = try logged(target)
        func restore(_ from: StudyModel) async throws {
            let file = folder.appending(path: UUID().uuidString)
            try #require(from.store as? SQLiteStudyStore).writeBackup(to: file)
            let model = BackupModel(study: target, folder: folder.appending(path: "work"))
            await model.open(.success(file))
            model.restore()
            #expect(target.generation > 0 && model.notice == nil)
        }
        try await restore(source)
        #expect(!replaced.plan.mistakes.save(draft(), to: replaced.exam.id, on: replaced.exam), "a screen from before cannot write")
        #expect(ExamPlanModel(study: target).mistakes.log == saved.plan.mistakes.log)
        #expect(ExamPlanModel(study: try study("target")).mistakes.count(saved.exam.id) == 1)
        try await restore(older)
        #expect(ExamPlanModel(study: target).mistakes.log == MistakeLog())
    }

    @Test func erasingClearsTheLogAndALateSaveCannotBringItBack() throws {
        let study = try study()
        let (plan, exam) = try logged(study)
        study.eraseEverything()
        #expect(!plan.mistakes.save(draft(), to: exam.id, on: exam) && !plan.mistakes.deleteLog(of: exam.id))
        #expect(try study.store.mistakeLog() == MistakeLog() && ExamPlanModel(study: study).removedExams.isEmpty)
    }

    // MARK: Failures

    private var path: String { folder.appending(path: "live.sqlite").path(percentEncoded: false) }

    private func edit(_ sql: String) throws {
        var database: OpaquePointer?
        defer { sqlite3_close(database) }
        try #require(sqlite3_open(path, &database) == SQLITE_OK)
        try #require(sqlite3_exec(database, sql, nil, nil, nil) == SQLITE_OK)
    }

    @Test func aFailedSaveOrDeleteKeepsWhatWasTypedAndSaysSoInTheSheet() throws {
        let study = try study()
        let (plan, exam) = try logged(study)
        let before = plan.mistakes.log
        let new = MistakeEditor(plan.mistakes, examID: exam.id, exam: exam)
        let change = MistakeEditor(plan.mistakes, examID: exam.id, exam: exam, changing: before.mistakes[0])
        let typed = draft(note: "Long thought")
        (new.draft, change.draft) = (typed, typed)
        try Lock(path).hold {
            #expect(!new.save() && new.problem == .save && new.draft == typed && new.savedCount == 0)
            #expect(!change.save() && change.problem == .save && change.draft == typed)
            #expect(!change.delete() && change.problem == .delete)
            #expect(!plan.mistakes.deleteLog(of: exam.id))
            new.draft.note = "Longer thought"
            #expect(!new.isKept)
        }
        // The app's own alert would close the sheets.
        #expect(!study.saveFailed && plan.mistakes.log == before)
        #expect(!new.save() && new.savedCount == 1 && plan.mistakes.entries(exam.id)[0].note == "Longer thought" && new.last != nil)
        #expect(new.draft.section == .bioBiochem && !new.hasUnsaved, "ready for the next one")
        #expect(change.save() && plan.mistakes.log.mistakes[0].note == "Long thought")
    }

    @Test func aLogThatCannotBeReadSaysSoAndIsLeftAlone() throws {
        let study = try study()
        let exam = try logged(study).exam
        try edit("ALTER TABLE mistake_entries RENAME TO hidden")
        let plan = ExamPlanModel(study: study)
        #expect(plan.mistakes.isUnreadable && !plan.canDeleteMistakes && !study.saveFailed)
        #expect(!plan.mistakes.save(draft(), to: exam.id, on: exam) && !plan.mistakes.deleteLog(of: exam.id))
        try edit("ALTER TABLE hidden RENAME TO mistake_entries")
        plan.refresh()
        #expect(!plan.mistakes.isUnreadable && plan.canDeleteMistakes && plan.mistakes.count(exam.id) == 1)
    }

    // MARK: Drafts

    @Test func anUnfinishedEntrySurvivesAClosedAppAndStaysWithItsOwnEntry() throws {
        let (plan, exam) = try logged(study())
        plan.add("Other", on: day("2026-12-28"))
        let other = try #require(plan.exams.first { $0.name == "Other" }), old = plan.mistakes.entries(exam.id)[0]
        func editor(_ plan: ExamPlanModel, _ exam: PracticeExam, _ old: ExamMistake? = nil) -> MistakeEditor {
            MistakeEditor(plan.mistakes, examID: exam.id, exam: exam, changing: old)
        }
        let first = editor(plan, exam)
        first.draft.section = .cars
        #expect(plan.mistakes.draft(for: exam.id) == nil, "a section alone is nothing to lose")
        first.draft.note = "New one"
        editor(plan, exam, old).draft.note = "Units again"
        editor(plan, other).draft.reason = .ranOutOfTime

        var reopened = ExamPlanModel(study: try study())
        let (new, change, elsewhere) = (editor(reopened, exam), editor(reopened, exam, old), editor(reopened, other))
        #expect(new.draft.section == .cars && new.draft.note == "New one" && new.hasUnsaved)
        #expect(change.draft == draft(note: "Units again") && change.hasUnsaved && reopened.mistakes.entries(exam.id) == [old])
        #expect(elsewhere.draft.reason == .ranOutOfTime && elsewhere.draft.note.isEmpty)

        new.draft.reason = .misread
        #expect(!new.save() && new.savedCount == 1)
        change.discard()
        change.draft.note = "A late correction from the keyboard"
        elsewhere.draft.reason = nil
        reopened = ExamPlanModel(study: try study())
        #expect(!editor(reopened, exam).hasUnsaved && !editor(reopened, exam, old).hasUnsaved && !editor(reopened, other).hasUnsaved)
        #expect(try study().store.setting(MistakeLogModel.draftsKey) == nil && reopened.mistakes.count(exam.id) == 2)
    }

    @Test func draftsGoWithTheirEntryLogOrExam() throws {
        let study = try study()
        let (plan, exam) = try logged(study)
        func start() {
            MistakeEditor(plan.mistakes, examID: exam.id, exam: exam).draft.note = "New"
            for entry in plan.mistakes.entries(exam.id) { MistakeEditor(plan.mistakes, examID: exam.id, exam: exam, changing: entry).draft.note = "Changed" }
        }
        start()
        #expect(plan.mistakes.delete(plan.mistakes.entries(exam.id)[0]) && plan.mistakes.draft(for: exam.id)?.note == "New")
        #expect(plan.mistakes.save(draft(), to: exam.id, on: exam))
        start()
        plan.delete(exam.id)
        #expect(plan.mistakes.draft(for: exam.id) == nil && plan.mistakes.draft(for: exam.id, changing: plan.mistakes.entries(exam.id)[0]) != nil)
        #expect(plan.mistakes.deleteLog(of: exam.id))
        #expect(try study.store.setting(MistakeLogModel.draftsKey) == nil)
    }

    @Test func aMistakeThatCannotBeReadIsCountedBesideBackups() throws {
        let study = try study(), backup = BackupModel(study: study, folder: folder.appending(path: "work"))
        _ = try logged(study)
        backup.countUnreadable()
        #expect(backup.unreadable == 0)
        try edit("UPDATE mistake_entries SET reason = 'newer'")
        backup.countUnreadable()
        #expect(backup.unreadable == 1)
    }

    @Test func aBackupCarriesDraftsAndADamagedOneIsIgnored() async throws {
        let (source, target) = (try study("source"), try study("target"))
        let (plan, exam) = try logged(source)
        MistakeEditor(plan.mistakes, examID: exam.id, exam: exam).draft = draft(note: "Half")
        let file = folder.appending(path: "backup")
        try #require(source.store as? SQLiteStudyStore).writeBackup(to: file)
        let model = BackupModel(study: target, folder: folder.appending(path: "work"))
        await model.open(.success(file))
        model.restore()
        #expect(ExamPlanModel(study: target).mistakes.draft(for: exam.id) == draft(note: "Half"))

        try target.store.saveSetting(MistakeLogModel.draftsKey, Data(#"{"new.\#(exam.id)":{"section":"XX","reason":"misread","note":"Kept"}}"#.utf8))
        let partly = try #require(ExamPlanModel(study: target).mistakes.draft(for: exam.id))
        #expect(partly.section == nil && partly.reason == .misread && partly.note == "Kept")
        try target.store.saveSetting(MistakeLogModel.draftsKey, Data("not json".utf8))
        let damaged = ExamPlanModel(study: target).mistakes
        #expect(damaged.draft(for: exam.id) == nil && damaged.count(exam.id) == 1 && !target.saveFailed)
    }

    @Test func draftsThatCannotBeReadYetAreNotWrittenOver() throws {
        let study = try study()
        let (plan, exam) = try logged(study)
        MistakeEditor(plan.mistakes, examID: exam.id, exam: exam).draft.note = "Precious"
        try edit("ALTER TABLE settings RENAME TO hidden")
        let mistakes = MistakeLogModel(study: study)
        #expect(mistakes.isUnreadable)
        try edit("ALTER TABLE hidden RENAME TO settings")
        #expect(!mistakes.keep(draft(note: "x"), for: "other") && !mistakes.save(draft(), to: exam.id, on: exam))
        mistakes.refresh()
        #expect(!mistakes.isUnreadable && mistakes.draft(for: exam.id)?.note == "Precious")
        #expect(mistakes.keep(draft(note: "x"), for: "other"))
        #expect(MistakeLogModel(study: study).draft(for: exam.id)?.note == "Precious")
    }

    @Test func aDamagedDraftNeitherHidesNorLosesTheOthers() throws {
        let study = try study()
        let (plan, exam) = try logged(study)
        try study.store.saveSetting(MistakeLogModel.draftsKey, Data(#"{"m8":3,"m9":{"section":"XX","note":"Newer"},"new.\#(exam.id)":{"note":"Good"}}"#.utf8))
        let mistakes = MistakeLogModel(study: study)
        #expect(mistakes.draft(for: exam.id)?.note == "Good")
        #expect(mistakes.keep(draft(note: "Changed"), for: exam.id, changing: plan.mistakes.entries(exam.id)[0]))
        let saved = try #require(try study.store.setting(MistakeLogModel.draftsKey).map { String(decoding: $0, as: UTF8.self) })
        #expect(saved.contains(#""m8":3"#) && saved.contains(#""XX""#) && saved.contains("Good") && saved.contains("Changed"))
    }

    @Test func aSavedQuestionNeverComesBackAsUnfinished() throws {
        let study = try study()
        let (plan, exam) = try logged(study)
        let editor = MistakeEditor(plan.mistakes, examID: exam.id, exam: exam)
        editor.draft = draft(note: "Once")
        try edit("CREATE TRIGGER fail BEFORE DELETE ON settings BEGIN SELECT RAISE(ABORT, 'boom'); END")
        #expect(!editor.save() && editor.problem == .save && editor.draft.note == "Once" && plan.mistakes.count(exam.id) == 1)
        #expect(MistakeLogModel(study: study).count(exam.id) == 1)
        try edit("DROP TRIGGER fail")
        #expect(!editor.save() && editor.savedCount == 1)
        let reopened = MistakeLogModel(study: study)
        #expect(reopened.count(exam.id) == 2 && reopened.draft(for: exam.id) == nil)
    }

    @Test func startingANewPlanClearsNewQuestionsButKeepsChangesToLoggedOnes() throws {
        let study = try study()
        let (plan, exam) = try logged(study)
        let entry = plan.mistakes.entries(exam.id)[0]
        MistakeEditor(plan.mistakes, examID: exam.id, exam: exam).draft.note = "New"
        MistakeEditor(plan.mistakes, examID: exam.id, exam: exam, changing: entry).draft.note = "Changed"
        let saved = try study.store.setting(ExamPlanModel.key)
        try study.store.saveSetting(ExamPlanModel.key, Data("not json".utf8))
        let damaged = ExamPlanModel(study: study)
        #expect(damaged.isUnreadable && damaged.mistakes.hasNewDraft, "the exams may still come back")
        try study.store.saveSetting(ExamPlanModel.key, saved)
        #expect(ExamPlanModel(study: study).mistakes.draft(for: exam.id)?.note == "New")
        try study.store.saveSetting(ExamPlanModel.key, Data("not json".utf8))
        damaged.startNewPlan()
        for mistakes in [damaged.mistakes, MistakeLogModel(study: study)] {
            #expect(!mistakes.hasNewDraft && mistakes.draft(for: exam.id, changing: entry)?.note == "Changed")
        }
    }

    // MARK: Notes

    @Test func aLongNoteIsNeverCut() throws {
        let (plan, exam) = try logged(study())
        let editor = MistakeEditor(plan.mistakes, examID: exam.id, exam: exam)
        editor.draft = draft(note: String(repeating: "a", count: 899))
        #expect(editor.noteCount == nil)
        editor.draft.note = String(repeating: "a", count: 997) + "END"
        #expect(editor.noteCount == "\(1000.formatted()) of \(1000.formatted()) characters" && editor.canSave)
        editor.draft.note = "x" + editor.draft.note
        #expect(!editor.canSave && !editor.save() && editor.draft.note.hasSuffix("END") && editor.noteCount?.contains("Shorten it") == true)
        #expect(!plan.mistakes.save(editor.draft, to: exam.id, on: exam) && plan.mistakes.count(exam.id) == 1)
        #expect(plan.mistakes.draft(for: exam.id)?.note.count == 1001, "still kept as a draft")
        editor.draft.note.removeFirst()
        #expect(!editor.save() && plan.mistakes.entries(exam.id)[0].note.count == 1000 && plan.mistakes.entries(exam.id)[0].note.hasSuffix("END"))
    }

    // MARK: Failed saves of the plan

    @Test func aFailedExamChangeIsShownInTheSheetAndKeepsWhatWasEntered() throws {
        let study = try study()
        let (plan, exam) = try logged(study)
        plan.addGoal("Read", to: exam.id)
        let (before, mcat) = (plan.plan, plan.mcatDay)
        let editor = ExamEditor(plan, id: exam.id)
        #expect(editor.isSaved)
        func expectReport(_ change: () -> Bool) {
            #expect(!change() && plan.saveFailed && !study.saveFailed && plan.plan == before)
            plan.saveFailed = false
        }
        try Lock(path).hold {
            expectReport { plan.add("Other", on: day("2027-01-09")) }
            expectReport { editor.name = "Trial A"; return editor.isSaved }
            expectReport { editor.day = day("2026-12-28"); return editor.isSaved }
            expectReport { plan.addGoal("Rest", to: exam.id) }
            expectReport { plan.renameGoal(before.exams[0].goals.last!.id, in: exam.id, "Read more") }
            expectReport { plan.delete(exam.id) }
            expectReport { plan.moveMCAT(to: day("2027-06-01")); return plan.mcatDay != mcat }
        }
        #expect(editor.name == "Trial A" && editor.day == day("2026-12-28"))
        editor.save()
        #expect(editor.isSaved && !plan.saveFailed)
        let saved = try #require(ExamPlanModel(study: try self.study()).exam(exam.id))
        #expect(saved.name == "Trial A" && saved.day == day("2026-12-28"))
        editor.name = "  "
        #expect(editor.isSaved && plan.exam(exam.id)?.name == "Trial A", "a blank name keeps the old one")
        editor.name = String(repeating: "a", count: 60)
        #expect(editor.name.count == ExamPlanModel.maximumName && editor.isSaved)
    }

    @Test func aRefreshThatCannotSaveStaysQuietAndTriesAgain() throws {
        let study = try study()
        let plan = ExamPlanModel(study: study)
        plan.add("Trial", on: day("2027-01-20"))
        #expect(!plan.exams[0].hasSuggestions)
        clock.advance(days: 10)
        try Lock(path).hold { plan.refresh() }
        #expect(!plan.saveFailed && !study.saveFailed && !plan.exams[0].hasSuggestions)
        plan.refresh()
        #expect(plan.exams[0].hasSuggestions)
    }
}
