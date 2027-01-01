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
        topicSession(old, .code).answer()
        let tutor = TutorModel(study: old, service: service)
        tutor.draft = "What reads mRNA?"
        tutor.send()
        await tutor.task?.value
        tutor.draft = "unfinished"
        old.save(tutor.inkKey, Data([1, 2, 3]))
        topicSession(old, .draw).answerAndMoveOn()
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
        #expect(new.milestone(.code).known == 1 && new.drawingGrades.count == 1 && new.schedule?.pending == old.schedule?.pending)
        let restored = TutorModel(study: new, service: service)
        #expect(restored.messages == tutor.messages && restored.draft == "unfinished" && restored.inkKey == tutor.inkKey)
        #expect(new.load(restored.inkKey) == Data([1, 2, 3]))
        #expect(try study("new").lessons == old.lessons, "a relaunch shows the same")
    }

    /// 0.1.3 had no functional groups, so a lesson logged under that name is the student's own topic.
    @Test func aTopicAddedByAnUpdateNeverTakesANameTheStudentUsed() async throws {
        let old = try study("old")
        // As 0.1.3 left it.
        try old.store.saveCurriculum(Curriculum(topics: old.curriculum.topics.filter { $0.id != FunctionalGroupDeck.topicID }, edges: old.curriculum.edges))
        let before = try old.store.snapshot().curriculum
        #expect(before.topics.count == old.curriculum.topics.count - 1)
        let mine = Topic(id: "user.mine", aliases: ["functional groups"])
        try old.store.saveCurriculum(Curriculum(topics: before.topics + [mine], edges: before.edges))

        for updated in [try study("old"), try study("old")] {
            #expect(updated.topic(named: "Functional groups") == mine && updated.title(of: FunctionalGroupDeck.topicID) == "Functional groups (lesson)")
            let names = updated.curriculum.topics.flatMap(\.aliases).map { $0.lowercased() }
            #expect(Set(names).count == names.count)
        }
    }

    @Test func aRestoreSaysTheSignInIsNotIncludedUnlessAlreadyConnected() {
        #expect(BackupModel.restoredMessage(isConnected: false).contains("connect ChatGPT in Profile"))
        #expect(!BackupModel.restoredMessage(isConnected: true).contains("ChatGPT"))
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
        let (tutor, session) = (TutorModel(study: study, service: service), topicSession(study, .name))
        if fails { service.failure = Failure(.stream, .interrupted) }
        service.whileReplying = { model.restore() }
        tutor.draft = "Why does it matter?"
        tutor.send()
        await tutor.task?.value
        #expect(study.generation == 1 && tutor.messages.isEmpty)
        tutor.draft = "typed late"
        let text = session.card
        session.reveal()
        #expect(session.result == nil && session.card == text)
        let store = try #require(study.store as? SQLiteStudyStore)
        #expect(try store.messages(in: tutor.progress.conversationID).isEmpty)
        #expect(try store.setting("draft.\(tutor.progress.conversationID)") == nil && store.snapshot().observations.isEmpty)
    }
}

/// A second connection that keeps the database locked.
struct Lock {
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
