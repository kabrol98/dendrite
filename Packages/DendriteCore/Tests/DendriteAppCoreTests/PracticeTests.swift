import DendriteCore
import DendriteStoreSQLite
import Foundation
import SQLite3
import Testing
@testable import DendriteAppCore

/// Study sessions on real database files, with made-up sums. "enzymes" has eight questions and "transcription" two.
@MainActor final class PracticeTests {
    let clock = StudyClock()
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    var path: String { folder.appending(path: "study.sqlite").path(percentEncoded: false) }

    init() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: folder) }

    /// Opens the same file again, as a relaunch does.
    private func study(_ starter: StarterBank? = try? .demo()) throws -> StudyModel {
        try StudyModel(store: SQLiteStudyStore(path: path), deck: StudyModel.bundledDeck(), starter: starter, now: { [clock] in clock.now })
    }

    private func practice(_ study: StudyModel) -> PracticeModel { PracticeModel(study: study, uptime: { [clock] in clock.uptime }) }

    /// Runs SQL on the file, as another version of the app or a damaged disk might leave it.
    private func edit(_ sql: String) throws {
        var database: OpaquePointer?
        defer { sqlite3_close(database) }
        try #require(sqlite3_open(path, &database) == SQLITE_OK)
        try #require(sqlite3_exec(database, sql, nil, nil, nil) == SQLITE_OK)
    }

    private func launch() throws -> PracticeModel {
        let model = practice(try study())
        model.appeared()
        return model
    }

    private func answer(_ model: PracticeModel, right: Bool = true, hint: Bool = false) throws {
        let content = try #require(model.question).content
        if hint { model.showHint() }
        model.answer(right ? content.keyID : content.options.first { $0.id != content.keyID }!.id)
    }

    private func standing(_ model: PracticeModel, _ topic: String) -> QuestionBank.Standing? {
        model.groups.flatMap(\.topics).first { $0.id == topic }?.standing
    }

    // MARK: Empty and shipped banks

    @Test func anEmptyBankWorksAndShowsNoWayIn() throws {
        let study = try study(StarterBank(files: []))
        let model = practice(study)
        #expect(!model.hasQuestions && model.groups.isEmpty && model.screen == .choosing && model.lastReported == nil)
        model.start("enzymes", .five)
        #expect(model.session == nil && !study.saveFailed)
        #expect(try launch().hasQuestions)
        #expect(!practice(try self.study(StarterBank(files: []))).hasQuestions, "demo questions do not outlive a demo")
    }

    @Test func theBundledFilesLoadAndUnreadableOnesKeepTheBank() throws {
        let bundled = try StarterBank.bundled()
        #expect(bundled.syllabus.topics.contains { $0.id == "enzymes" })
        #expect(bundled.questions.allSatisfy { !$0.content.prompt.contains("Demo") })
        #expect(try StarterBank.fullDemo().questions.count == 700)
        _ = try launch()
        #expect(practice(try study(nil)).bank.questions.count == 13)
    }

    // MARK: Relaunching

    @Test func anInterruptedSessionContinuesWhereItStopped() throws {
        var model = try launch()
        model.start("enzymes", .fifteen)
        try answer(model)
        model.next()
        model.showHint()
        let id = model.current?.questionID
        clock.advance(minutes: 2)
        model.pause()
        clock.advance(minutes: 60)

        model = try launch()
        #expect(model.screen == .question && model.current?.questionID == id && model.current?.wasHinted == true && model.number == 2)
        #expect(model.millisecondsLeft == 13 * 60_000, "time away is not counted")
        #expect(model.summary == "Resume How enzymes work")
        try answer(model)

        // Stopped on the feedback: the answer cannot be changed.
        model = try launch()
        #expect(model.screen == .question && model.current?.optionID != nil)
        try answer(model, right: false)
        model.next()
        #expect(model.number == 3)
        clock.advance(days: 1)
        model = try launch()
        #expect(model.number == 3 && model.isNew)
        model.finish()
        #expect(model.report?.items.map(\.result) == [.right, .helped] && model.report?.new == Tally(correct: 1, total: 2))

        model = try launch()
        #expect(model.screen == .choosing && model.lastReported != nil)
        model.showLastReport()
        #expect(model.report?.items.count == 2)
    }

    // MARK: Time

    @Test func aTimedSessionEndsAfterTheQuestionOnScreen() throws {
        let model = try launch()
        model.start("enzymes", .five)
        clock.advance(minutes: 3)
        try answer(model)
        model.next()
        model.disappeared()
        clock.advance(minutes: 30)
        model.appeared()
        #expect(model.millisecondsLeft == 120_000)
        clock.advance(minutes: 10)
        #expect(model.millisecondsLeft == 0 && model.screen == .question)
        try answer(model)
        #expect(model.screen == .question, "the feedback stays until she moves on")
        model.next()
        #expect(model.screen == .report && model.report?.items.count == 2)
        #expect(model.report?.nextStep == .moreNewQuestions(6))
        model.closeReport()
        #expect(model.screen == .choosing && model.session == nil)
    }

    @Test func changingTheClockOrOpeningASheetUsesNoTime() throws {
        let model = try launch()
        model.start("enzymes", .five)
        clock.date += 3_600
        #expect(model.millisecondsLeft == 300_000)
        clock.date -= 7_200
        clock.advance(minutes: 1)
        #expect(model.millisecondsLeft == 240_000)
        model.isCovered = true
        clock.advance(minutes: 30)
        model.refresh()
        clock.advance(minutes: 30)
        #expect(model.millisecondsLeft == 240_000, "midnight under the sheet does not start it again")
        model.isCovered = false
        clock.advance(minutes: 1)
        #expect(model.millisecondsLeft == 180_000)
        model.disappeared()
        model.isCovered = true
        model.isCovered = false
        clock.advance(minutes: 30)
        #expect(model.millisecondsLeft == 180_000, "closing a sheet over another screen does not start it")
    }

    @Test func freestyleRunsUntilStoppedOrTheTopicRunsOut() throws {
        let model = try launch()
        model.start("enzymes", .freestyle)
        #expect(model.millisecondsLeft == nil)
        for _ in 0..<7 {
            clock.advance(minutes: 20)
            try answer(model)
            model.next()
        }
        #expect(model.screen == .question && model.number == 8)
        try answer(model)
        model.next()
        #expect(model.screen == .outOfQuestions(reviews: 0))
        model.finish()
        #expect(model.report?.new == Tally(correct: 8, total: 8) && model.report?.nextStep == .anotherTopic)
    }

    // MARK: Review

    @Test func missesReturnTheNextDayAndAreNotFreshEvidence() throws {
        var model = try launch()
        model.start("transcription", .freestyle)
        try answer(model, right: false)
        let missed = model.current?.questionID
        model.next()
        try answer(model)
        model.next()
        #expect(model.screen == .outOfQuestions(reviews: 0), "not on the same day")
        model.finish()
        #expect(model.report?.nextStep == .revisit(subtopic: "Odd sums", comingBack: 1, from: clock.now.localDay.adding(days: 1)))
        model.closeReport()
        #expect(standing(model, "transcription") == .init(waiting: 1))
        model.start("transcription", .five)
        #expect(model.screen == .choosing)

        // 3 PM in New York. Nine hours later is the next day, and the screen notices when the app returns.
        clock.advance(minutes: 9 * 60 - 1)
        model.refresh()
        #expect(standing(model, "transcription") == .init(waiting: 1))
        clock.advance(minutes: 1)
        model.refresh()
        #expect(standing(model, "transcription") == .init(due: 1))
        model = try launch()
        model.start("transcription", .five)
        #expect(model.current?.questionID == missed && !model.isNew && model.session?.isReviewOnly == true)
        try answer(model)
        model.next()
        #expect(model.screen == .outOfQuestions(reviews: 0))
        model.finish()
        #expect(model.report?.new.total == 0 && model.report?.review == Tally(correct: 1, total: 1))
        clock.advance(days: 40)
        model.closeReport()
        #expect(standing(model, "transcription") == .init(due: 1), "the miss is settled, and the one right the first time is due for its check")
    }

    @Test func reviewIsOfferedWhenNewQuestionsRunOutMidSession() throws {
        var model = try launch()
        model.start("enzymes", .freestyle)
        for _ in 0..<3 { try answer(model, right: false); model.next() }
        model.finish()
        clock.advance(days: 1)
        model = try launch()
        model.start("enzymes", .freestyle)
        var kinds: [Bool] = []
        while model.screen == .question { kinds.append(model.isNew); try answer(model); model.next() }
        #expect(kinds == [false, false, true, true, true, false, true, true])

        // Three more misses, then a session where only they are left.
        model.finish()
        model = try launch()
        model.start("protein_structure", .freestyle)
        try answer(model, right: false)
        model.finish()
        clock.advance(days: 1)
        model = try launch()
        // Hiding the review and bringing it back later leaves the new questions to run out first.
        let review = try #require(model.bank.questions.first { $0.topicID == "protein_structure" }).id
        model.hide(review)
        model.start("protein_structure", .freestyle)
        try answer(model)
        model.next()
        model.bringBack(review)
        try answer(model)
        model.next()
        #expect(model.screen == .outOfQuestions(reviews: 1))
        #expect(try launch().screen == .question, "a relaunch returns to the last answer")
        model.acceptReview()
        #expect(model.current?.questionID == review && !model.isNew)
    }

    // MARK: Looks wrong

    @Test func aHiddenQuestionLeavesEveryResultUntilBroughtBack() throws {
        var model = try launch()
        model.start("enzymes", .freestyle)
        try answer(model, right: false)
        let wrong = try #require(model.current?.questionID)
        model.next()
        try answer(model)
        model.next()
        let unanswered = try #require(model.current?.questionID)
        model.hide(unanswered)
        #expect(model.current?.questionID != unanswered && model.number == 3 && model.notice != nil)
        model.finish()
        model.hide(wrong)
        #expect(model.report?.didNot.isEmpty == true && model.report?.new == Tally(correct: 1, total: 1))
        #expect(model.report?.nextStep == .moreNewQuestions(5) && Set(model.bank.hidden.map(\.id)) == [wrong, unanswered])

        model = try launch()
        #expect(model.bank.hidden.count == 2 && standing(model, "enzymes") == .init(unused: 5))
        model.bringBack(wrong)
        model.bringBack(unanswered)
        model = try launch()
        #expect(model.bank.hidden.isEmpty && standing(model, "enzymes") == .init(unused: 6, waiting: 1))
        model.showLastReport()
        #expect(model.report?.new == Tally(correct: 1, total: 2))
    }

    @Test func hidingEverythingKeepsTheWayBack() throws {
        let model = try launch()
        model.start("transcription", .five)
        model.hide(try #require(model.current?.questionID))
        model.hide(try #require(model.current?.questionID))
        #expect(model.screen == .outOfQuestions(reviews: 0))
        model.finish()
        #expect(model.screen == .choosing && model.notice?.text.contains("no report") == true && model.lastReported == nil)
        model.bank.questions.map(\.id).forEach(model.hide)
        #expect(model.hasQuestions && model.groups.isEmpty && model.bank.hidden.count == 13)
    }

    @Test func undoReturnsToTheHiddenQuestion() throws {
        let model = try launch()
        model.start("enzymes", .freestyle)
        let first = model.current
        model.showHint()
        model.hide(first!.questionID)
        let second = model.current
        #expect(model.notice?.hidden == first?.questionID && second?.questionID != first?.questionID)
        model.undoHide()
        #expect(model.current?.questionID == first?.questionID && model.current?.wasHinted == true && model.number == 1)
        #expect(model.notice == nil && model.bank.hidden.isEmpty)
        try answer(model)
        model.next()
        #expect(model.current == second && model.number == 2, "the one passed over is next")

        // Once the next question is in use, Undo only brings the hidden one back. It is asked again later in the session.
        model.hide(second!.questionID)
        model.showHint()
        let third = model.current
        model.undoHide()
        #expect(model.current == third && model.bank.hidden.isEmpty)
        try answer(model)
        #expect(model.notice == nil)
        model.next()
        #expect(model.current?.questionID == second?.questionID)

        // From the report.
        try answer(model)
        model.finish()
        let report = model.report
        model.hide(first!.questionID)
        #expect(model.report?.items.count == 2)
        model.undoHide()
        #expect(model.report == report && model.screen == .report && model.notice == nil)
    }

    @Test func aRelaunchAfterUndoReturnsToTheSameQuestion() throws {
        var model = try launch()
        model.start("enzymes", .five)
        let first = try #require(model.current?.questionID)
        model.hide(first)
        let second = try #require(model.current?.questionID)
        model.undoHide()
        model = try launch()
        #expect(model.current?.questionID == first && model.number == 1, "even before the hint")
        model.showHint()
        // The time runs out before she answers.
        clock.advance(minutes: 6)
        model.pause()
        model = try launch()
        #expect(model.current?.questionID == first && model.current?.wasHinted == true && model.millisecondsLeft == 0)
        try answer(model)
        model = try launch()
        #expect(model.current?.questionID == first && model.current?.optionID != nil)
        model.next()
        #expect(model.report?.items.map(\.question.id) == [first] && model.report?.items.map(\.result) == [.helped])
        #expect(model.report?.onlyHinted.isEmpty == true && model.report?.left == .init(unused: 7, waiting: 1))

        // A place from a finished session is not used, and moving on clears it.
        model.closeReport()
        model.start("enzymes", .five)
        #expect(try launch().current?.questionID == second)
        try answer(model)
        model.hide(second)
        let third = model.current?.questionID
        model.undoHide()
        #expect(try launch().current?.questionID == second)
        model.next()
        #expect(model.current?.questionID == third)
        #expect(try launch().current?.questionID == third)
    }

    @Test func theReportLabelsAnswersInsteadOfJoiningThemToASentence() throws {
        let model = try launch()
        model.start("enzymes", .five)
        try answer(model)
        model.next()
        try answer(model, hint: true)
        model.next()
        try answer(model, right: false)
        model.finish()
        #expect(model.report?.items.map(SessionReport.answerText) == ["Your answer: 11", "Your answer, after a hint: 12", "Your answer: 10\nCorrect answer: 13"])
    }

    @Test func erasingIsDoneEvenIfSettingUpAgainFails() throws {
        let study = try study()
        #expect(study.logLesson("Cell cycle"))
        try edit("CREATE TRIGGER full BEFORE INSERT ON settings BEGIN SELECT RAISE(ABORT, 'full'); END")
        study.eraseEverything()
        #expect(study.generation == 1 && !study.saveFailed, "it must not say that nothing changed")
        #expect(study.history.entries.isEmpty && study.curriculum == StudyModel.startingCurriculum && study.preferences == Preferences())
        try edit("DROP TRIGGER full")
        let again = try self.study()
        #expect(again.history.entries.isEmpty && again.curriculum == StudyModel.startingCurriculum && again.logLesson("Translation"))
    }

    @Test func anEraseThatFailsChangesNothing() throws {
        let study = try study()
        #expect(study.logLesson("Cell cycle"))
        let before = study.history.entries.count
        try edit("CREATE TRIGGER stuck BEFORE DELETE ON topics BEGIN SELECT RAISE(ABORT, 'stuck'); END")
        study.eraseEverything()
        #expect(study.generation == 0 && study.saveFailed && study.history.entries.count == before)
    }

    @Test func backupsSayWhenRecordsOnThisIPadCannotBeRead() throws {
        let model = try launch()
        model.start("enzymes", .five)
        try answer(model)
        let study = try study(), backup = BackupModel(study: study, folder: folder)
        backup.countUnreadable()
        #expect(backup.unreadable == 0 && BackupModel.unreadableNote(0, "on this iPad") == nil)
        try edit("UPDATE bank_uses SET option_id = 'e'")
        backup.countUnreadable()
        #expect(backup.unreadable == 1 && !study.saveFailed)
        #expect(BackupModel.unreadableNote(1, "on this iPad") == "This version of Dendrite can’t read 1 study record on this iPad. It’s kept, but not shown. Everything else works as usual.")
        #expect(BackupModel.unreadableNote(2, "in the backup")?.contains("2 study records in the backup. They’re kept") == true)

        // Going on with the open session leaves that row as it was.
        let resumed = try launch()
        while resumed.screen == .question { try answer(resumed); resumed.next() }
        #expect(resumed.bank.record.uses.count == 7)
        #expect(try study.store.bank().unreadable == 1)
    }

    @Test func hidingTheOnlyAnswerIsNotCalledAnsweringNothing() throws {
        let model = try launch()
        model.start("enzymes", .five)
        try answer(model)
        let answered = try #require(model.current?.questionID)
        clock.advance(minutes: 5)
        model.hide(answered)
        #expect(model.screen == .choosing && model.notice?.text == "Every question you answered is hidden or no longer in the app, so there’s no report.")
        model.undoHide()
        #expect(model.screen == .choosing && model.lastReported != nil && model.notice == nil)
    }

    @Test func anOpenedHintWithoutAnAnswerIsMentioned() throws {
        let model = try launch()
        model.start("enzymes", .five)
        model.showHint()
        model.finish()
        #expect(model.notice?.text == "You didn’t answer any questions, so there’s no report. You opened a hint without answering, so that question comes back on a later day.")
        model.start("enzymes", .five)
        try answer(model)
        model.next()
        model.showHint()
        let hinted = try #require(model.current)
        model.finish()
        #expect(model.report?.items.count == 1 && model.report?.onlyHinted == [hinted])
        #expect(standing(model, "enzymes") == .init(unused: 5, waiting: 2))
    }

    // MARK: Backup, erasing and failures

    /// A stored question that this version's rules refuse.
    @Test func anUnreadableRowNeverLocksTheApp() async throws {
        let model = try launch()
        model.start("enzymes", .five)
        try answer(model)
        let id = try #require(model.current?.questionID)
        model.finish()
        do { try study().logLesson("Cell cycle") }
        try edit("UPDATE bank_questions SET hint = ' ' WHERE id = '\(id)'")
        for starter in [nil, try StarterBank(files: [])] {
            let study = try study(starter)
            #expect(study.lessons.count == 1 && !study.saveFailed)
            #expect(practice(study).bank.record.unreadable == 1 && practice(study).bank.question(id) == nil)
        }
        let old = try study(nil), backup = BackupModel(study: old, folder: folder.appending(path: "work"))
        await backup.prepare()
        let document = try #require(backup.document)
        old.eraseEverything()
        await backup.open(.success(document.url))
        #expect(backup.pending?.backup.summary.answers == 1 && backup.pending?.backup.summary.unreadable == 1)
        backup.restore()
        #expect(old.lessons.count == 1 && practice(old).bank.record.uses.count == 1)
        // The app ships it again, so the row is repaired and the answer counts.
        let repaired = practice(try study())
        #expect(repaired.bank.record.unreadable == 0 && standing(repaired, "enzymes") == .init(unused: 7))
    }

    @Test func aBankThatCannotBeUpdatedDoesNotStopTheLaunch() throws {
        do { try study(StarterBank(files: [])).logLesson("Cell cycle") }
        try edit("CREATE TRIGGER full BEFORE INSERT ON bank_questions BEGIN SELECT RAISE(ABORT, 'full'); END")
        #expect(try study().lessons.count == 1)
    }

    /// The flag could be saved, and then the next question not.
    @Test func hidingIsSavedWithTheNextQuestionOrNotAtAll() throws {
        let study = try study()
        let model = practice(study)
        model.start("enzymes", .five)
        let before = try #require(model.current)
        try edit("CREATE TRIGGER full BEFORE INSERT ON bank_uses BEGIN SELECT RAISE(ABORT, 'full'); END")
        model.hide(before.questionID)
        #expect(study.saveFailed && model.current == before && model.question != nil && model.notice == nil)
        #expect(try study.store.bank().flags.isEmpty)
        try edit("DROP TRIGGER full")
        model.hide(before.questionID)
        #expect(model.current != before && model.question != nil && model.bank.hidden.map(\.id) == [before.questionID])
    }

    @Test func aBackupCarriesTheOpenSessionAndFlags() async throws {
        let old = try study()
        let model = practice(old)
        model.start("enzymes", .fifteen)
        model.hide(try #require(model.current?.questionID))
        try answer(model, right: false)
        let work = folder.appending(path: "work"), saved = folder.appending(path: "saved")
        let backup = BackupModel(study: old, folder: work)
        await backup.prepare()
        try FileManager.default.copyItem(at: try #require(backup.document).url, to: saved)

        let new = try StudyModel(
            store: SQLiteStudyStore(path: folder.appending(path: "new.sqlite").path(percentEncoded: false)), deck: StudyModel.bundledDeck(),
            starter: .demo(), now: { [clock] in clock.now })
        let stale = practice(new)
        stale.start("transcription", .five)
        let restore = BackupModel(study: new, folder: work)
        await restore.open(.success(saved))
        #expect(restore.pending?.backup.summary.answers == 1)
        restore.restore()
        // A screen from before the restore cannot write into the new data.
        stale.showHint()
        stale.disappeared()
        #expect(try new.store.bank() == old.store.bank())
        let restored = practice(new)
        #expect(restored.screen == .question && restored.current == model.current && restored.bank.hidden.count == 1)
    }

    /// A file from before the question bank: version 3, made by taking versions 4 and 5 away.
    @Test func aBackupFromBeforeTheBankRestoresAndGetsTheQuestions() async throws {
        let file = folder.appending(path: "old backup")
        do {
            let old = try StudyModel(store: SQLiteStudyStore(path: file.path(percentEncoded: false)), deck: StudyModel.bundledDeck(), now: { [clock] in clock.now })
            old.logLesson("Cell cycle")
            var database: OpaquePointer?
            defer { sqlite3_close(database) }
            try #require(sqlite3_open(file.path(percentEncoded: false), &database) == SQLITE_OK)
            try #require(sqlite3_exec(database, """
                DROP TABLE fact_reviews; DROP TABLE fact_marks; DROP TABLE bank_uses; DROP TABLE bank_flags; DROP TABLE bank_sessions; DROP TABLE bank_questions;
                DELETE FROM grdb_migrations WHERE identifier IN ('v4-question-bank', 'v5-fact-cards');
                """, nil, nil, nil) == SQLITE_OK)
        }
        let study = try study()
        let model = practice(study)
        model.start("enzymes", .five)
        try answer(model)
        let restore = BackupModel(study: study, folder: folder.appending(path: "work"))
        await restore.open(.success(file))
        restore.restore()
        #expect(restore.notice == nil && study.lessons.count == 1)
        let fresh = practice(study)
        #expect(fresh.screen == .choosing && standing(fresh, "enzymes") == .init(unused: 8))
        fresh.start("enzymes", .five)
        #expect(fresh.screen == .question && !study.saveFailed)
    }

    @Test func erasingClearsAnswersAndKeepsTheShippedQuestions() throws {
        let study = try study()
        let model = practice(study)
        model.appeared()
        model.start("enzymes", .five)
        model.hide(try #require(model.current?.questionID))
        try answer(model)
        study.eraseEverything()
        clock.advance(minutes: 1)
        model.disappeared()
        let bank = try study.store.bank()
        #expect(bank.questions.count == 13 && bank.sessions.isEmpty && bank.uses.isEmpty && bank.flags.isEmpty)
    }

    @Test func aFailedSaveChangesNothingOnScreen() throws {
        let study = try study()
        let model = practice(study)
        try Lock(path).hold { model.start("enzymes", .five) }
        #expect(study.saveFailed && model.screen == .choosing && model.session == nil)
        model.start("enzymes", .five)
        let before = model.current
        try Lock(path).hold {
            model.showHint()
            model.answer("a")
            model.hide(before!.questionID)
            model.finish()
        }
        #expect(model.current == before && model.screen == .question && model.bank.hidden.isEmpty)
        try answer(model)
        #expect(model.current?.optionID != nil)
    }
}
