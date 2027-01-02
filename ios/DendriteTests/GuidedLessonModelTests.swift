import DendriteCore
import DendriteStoreSQLite
import Foundation
import SQLite3
import Testing
import UIKit
@testable import Dendrite

/// The guided lessons that ship, answered as on their screen.
@MainActor final class GuidedLessonModelTests {
    let clock = StudyClock()
    let service = FakeTutor()
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    private static let library = CardLibrary.bundled(nil)!
    private static let lessons = GuidedLessonShelf.bundled(library)

    init() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: folder) }

    /// Opening the same name again is a relaunch.
    private func study(_ name: String = "study") throws -> StudyModel {
        try StudyModel(
            store: SQLiteStudyStore(path: folder.appending(path: name + ".sqlite").path(percentEncoded: false)), deck: StudyModel.bundledDeck(),
            groups: StudyModel.bundledGroups(), starter: .bundled(), factCards: Self.library, now: { [clock] in clock.now })
    }
    private func models(_ study: StudyModel) async -> ScreenModels {
        let models = ScreenModels(study: study, account: Harness().app())
        await models.guided.load()
        return models
    }
    private func lesson(_ models: ScreenModels, _ topicID: String = "enzymes") throws -> GuidedLessonModel {
        try #require(models.guided.model("lesson." + topicID))
    }
    private func attempts(_ study: StudyModel) -> [DendriteCore.Attempt] {
        study.history.entries.compactMap { if case .attempt(let attempt) = $0.observation.body { attempt } else { nil } }
    }
    private func share(_ models: ScreenModels, _ topicID: String = "enzymes") throws -> Tally {
        let overview = try #require(models.strengths.overview)
        return try #require((overview.labeled.values.flatMap { $0 } + overview.unlabeled.flatMap(\.rows)).first { $0.id == topicID }).standing.answers
    }

    private func run(_ sql: String) throws {
        var database: OpaquePointer?
        defer { sqlite3_close(database) }
        try #require(sqlite3_open(folder.appending(path: "study.sqlite").path(percentEncoded: false), &database) == SQLITE_OK)
        try #require(sqlite3_exec(database, sql, nil, nil, nil) == SQLITE_OK)
    }

    @Test func everyPictureIsInTheApp() {
        let pictures = Self.lessons.flatMap(\.steps).compactMap(\.picture)
        #expect(pictures.count == 40 && pictures.contains(where: \.afterAnswer))
        for picture in pictures { #expect(UIImage(named: picture.name) != nil, "\(picture.name)") }
    }

    private func backup(_ study: StudyModel) async throws -> URL {
        let model = BackupModel(study: study, folder: folder.appending(path: "work"))
        await model.prepare()
        let saved = folder.appending(path: UUID().uuidString)
        try FileManager.default.copyItem(at: #require(model.document).url, to: saved)
        model.finishSaving(saved: true)
        return saved
    }
    private func restore(_ file: URL, into study: StudyModel) async {
        let model = BackupModel(study: study, folder: folder.appending(path: "work"))
        await model.open(.success(file))
        model.restore()
    }
}

private extension GuidedLessonModel {
    /// A choice that hasn't been tried yet, then Check.
    func answer(_ isRight: Bool) {
        let key = question.item.keyID
        pick(isRight ? key : question.options.map(\.id).first { $0 != key && !wasWrong($0) }!)
        check()
    }
    func finishSteps() { for _ in lesson.steps where step != nil { answer(true); next() } }
    func finish(right: Bool = true) {
        finishSteps()
        for _ in lesson.transfer where !isOver { if !right { answer(false) }; answer(true); next() }
        #expect(isOver, "\(position), \(String(describing: reply)), picked \(String(describing: picked))")
    }
}
