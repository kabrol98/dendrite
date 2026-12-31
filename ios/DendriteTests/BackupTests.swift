import DendriteCore
import DendriteStoreSQLite
import Foundation
import SQLite3
import Testing
@testable import Dendrite

/// Real database files, each test in its own folder.
@MainActor final class BackupTests {
    let clock = StudyClock()
    let service = FakeTutor()
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    var work: URL { folder.appending(path: "work") }

    init() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: folder) }

    private func study(_ name: String) throws -> StudyModel {
        let path = folder.appending(path: name + ".sqlite").path(percentEncoded: false)
        return try StudyModel(store: SQLiteStudyStore(path: path), deck: StudyModel.bundledDeck(), now: { [clock] in clock.now })
    }

    /// Exports as the screen does and saves the file outside the app's private folder.
    private func export(_ study: StudyModel) async throws -> URL {
        let model = BackupModel(study: study, folder: work)
        await model.prepare()
        let document = try #require(model.document)
        #expect(document.url.lastPathComponent == "Dendrite 2026-12-30.dendritebackup")
        let saved = folder.appending(path: UUID().uuidString)
        try FileManager.default.copyItem(at: document.url, to: saved)
        model.finishSaving(saved: true)
        return saved
    }

    private func leftovers() throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: work.path(percentEncoded: false)) }

    @Test func aCleanInstallShowsTheRestoredData() async throws {
        let old = try study("old")
        old.logLesson("Cell cycle")
        old.update { $0.style = .coach; $0.rename("Ivy") }
        let recall = RecallModel(.code, study: old)
        recall.text = "aspartate"
        recall.check()
        let tutor = TutorModel(study: old, service: service)
        tutor.draft = "What reads mRNA?"
        tutor.send()
        await tutor.task?.value
        tutor.draft = "unfinished"
        old.save(tutor.inkKey, Data([1, 2, 3]))
        let drawing = DrawingModel(study: old)
        drawing.reveal()
        drawing.rate(.matched)
        let file = try await export(old)
        #expect(try leftovers().isEmpty, "the private copy goes once the file is saved")

        let new = try study("new")
        new.logLesson("Replaced")
        let model = BackupModel(study: new, folder: work)
        await model.open(.success(file))
        let pending = try #require(model.pending)
        let summary = pending.backup.summary
        #expect([summary.lessons, summary.answers, summary.drawings, summary.messages] == [1, 1, 1, 2] && summary.latestActivity == clock.now)
        #expect(pending.current.lessons == 1 && new.title(of: new.lessons[0].topicID) == "Replaced" && new.generation == 0)
        model.restore()
        #expect(new.generation == 1 && new.wasRestored && model.pending == nil && model.notice == nil)
        #expect(new.lessons == old.lessons && new.curriculum == old.curriculum && new.preferences == old.preferences)
        #expect(new.milestone(.code).known == 1 && new.drawingGrades.count == 1 && new.queue.pending == old.queue.pending)
        let restored = TutorModel(study: new, service: service)
        #expect(restored.messages == tutor.messages && restored.draft == "unfinished" && restored.inkKey == tutor.inkKey)
        #expect(new.load(restored.inkKey) == Data([1, 2, 3]) && DrawingModel(study: new).readyCount == 19)
        #expect(try study("new").lessons == old.lessons, "a relaunch shows the same")
    }

    @Test func aBackupFromBeforeTheOperonLessonRestores() async throws {
        let old = try study("old")
        let lesson = TutorModel(study: old, service: service)
        lesson.answer(GeneExpressionLesson.question, "no")
        #expect(try old.store.setting(Lesson.operons.rawValue) == nil)
        let file = try await export(old)

        let new = try study("new")
        TutorModel(.operons, study: new, service: service).answer(OperonLesson.steps[0], "negative_inducible")
        let model = BackupModel(study: new, folder: work)
        await model.open(.success(file))
        model.restore()
        #expect(new.generation == 1 && TutorModel(study: new, service: service).progress == lesson.progress)
        let operons = TutorModel(.operons, study: new, service: service)
        #expect(!operons.progress.hasStarted && new.history.entries.count == 1)
        operons.answer(OperonLesson.steps[0], "negative_inducible")
        #expect(operons.solvedCount == 1 && new.history.entries.count == 2 && !new.saveFailed)
    }

    /// Version 0.1.1 saved what was left of the round under another key and never scheduled a drawing.
    @Test func aBackupFromBeforeDrawingsWereScheduledRestores() async throws {
        let old = try study("old")
        let acids = old.deck.aminoAcids
        for (acid, grade) in zip(acids, [SelfGrade.matched, .partial, .missed]) { old.recordDrawing(acid, grade: grade) }
        old.save("draw.round", (acids[3...] + acids[1...2]).map(\.id))
        old.save("ink.draw.\(acids[3].id)", Data([1, 2, 3]))
        let file = try await export(old)

        let new = try study("new")
        let replaced = DrawingModel(study: new)
        replaced.reveal()
        replaced.rate(.missed)
        let model = BackupModel(study: new, folder: work)
        await model.open(.success(file))
        model.restore()
        let drawing = DrawingModel(study: new)
        #expect(new.drawingQueue.pending == old.drawingQueue.pending && new.drawingStanding == old.drawingStanding)
        // 17 never drawn, and the missed one again today.
        #expect(drawing.readyCount == 18 && drawing.extraCount == 0 && drawing.aminoAcid == acids[3])
        let ink = try #require(drawing.inkKey)
        #expect(new.load(ink) == Data([1, 2, 3]))
        clock.advance(days: 1)
        drawing.refresh()
        #expect(drawing.readyCount == 20)
    }

    @Test func cancellingChangesNothingAndLeavesNoFiles() async throws {
        let study = try study("live")
        study.logLesson("Cell cycle")
        let file = try await export(study)
        study.logLesson("Later")
        let model = BackupModel(study: study, folder: work)
        await model.open(.success(file))
        #expect(try !leftovers().isEmpty)
        model.pending = nil
        #expect(try leftovers().isEmpty && study.lessons.count == 2 && study.generation == 0)
        await model.prepare()
        model.finishSaving(saved: false)
        #expect(try leftovers().isEmpty && model.notice == nil)
    }

    @Test func aRefusedFileSaysWhyAndChangesNothing() async throws {
        let study = try study("live")
        study.logLesson("Cell cycle")
        let file = folder.appending(path: "SECRET name")
        try Data("SECRET text".utf8).write(to: file)
        let model = BackupModel(study: study, folder: work)
        await model.open(.success(file))
        let notice = try #require(model.notice)
        #expect(model.pending == nil && notice.contains("complete Dendrite backup") && !notice.contains("SECRET"))
        await model.open(.failure(CocoaError(.fileReadNoSuchFile)))
        #expect(model.notice?.contains("Nothing on this iPad changed") == true)
        #expect(BackupModel.message(for: BackupError.newerVersion).contains("Update"))
        #expect(study.lessons.count == 1 && study.generation == 0)
    }

    @Test func aFailedRestoreKeepsTheScreensAndTheData() async throws {
        let old = try study("old")
        old.logLesson("Cell cycle")
        let file = try await export(old)
        let study = try study("live")
        study.logLesson("Mine")
        let model = BackupModel(study: study, folder: work)
        await model.open(.success(file))
        // A second connection holding a lock makes the swap fail.
        let path = folder.appending(path: "live.sqlite").path(percentEncoded: false)
        try Lock(path).hold { model.restore() }
        #expect(model.notice?.contains("Nothing on this iPad changed") == true)
        #expect(study.generation == 0 && !study.wasRestored && study.title(of: study.lessons[0].topicID) == "Mine")
        #expect(study.logLesson("Still works") && study.lessons.count == 2)
    }

    @Test(arguments: [true, false]) func workInFlightCannotReachTheRestoredData(fails: Bool) async throws {
        let study = try study("live")
        let file = try await export(study)
        let model = BackupModel(study: study, folder: work)
        await model.open(.success(file))
        let (tutor, drawing) = (TutorModel(study: study, service: service), DrawingModel(study: study))
        if fails { service.failure = Failure(.stream, .interrupted) }
        service.whileReplying = { model.restore() }
        tutor.draft = "Why does it matter?"
        tutor.send()
        await tutor.task?.value
        #expect(study.generation == 1 && tutor.messages.isEmpty)
        tutor.draft = "typed late"
        drawing.practiceAll()
        let store = try #require(study.store as? SQLiteStudyStore)
        #expect(try store.messages(in: tutor.progress.conversationID).isEmpty)
        #expect(try store.setting("draft.\(tutor.progress.conversationID)") == nil && store.setting("draw.extra") == nil)
    }
}

/// A second connection that keeps the database locked.
private struct Lock {
    let path: String
    init(_ path: String) { self.path = path }
    func hold(_ work: () throws -> Void) throws {
        var database: OpaquePointer?
        defer { sqlite3_close(database) }
        try #require(sqlite3_open(path, &database) == SQLITE_OK)
        try #require(sqlite3_exec(database, "BEGIN EXCLUSIVE", nil, nil, nil) == SQLITE_OK)
        try work()
    }
}
