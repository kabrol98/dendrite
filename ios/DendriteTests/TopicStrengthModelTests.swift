import DendriteCore
import DendriteStoreSQLite
import Foundation
import SwiftUI
import Testing
import UIKit
@testable import Dendrite

/// Topic labels on real database files, with made-up sums. "enzymes" has eight questions and "transcription" two.
@MainActor final class TopicStrengthModelTests {
    let clock = StudyClock()
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)

    init() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: folder) }

    /// The screens' models on one file. Opening the same name again is a relaunch.
    private func launch(_ name: String = "live", cards: Bool = false, library: CardLibrary? = nil) throws -> (study: StudyModel, models: ScreenModels) {
        let path = folder.appending(path: name + ".sqlite").path(percentEncoded: false)
        let study = try StudyModel(
            store: SQLiteStudyStore(path: path), deck: StudyModel.bundledDeck(), starter: .demo(), factCards: library ?? (cards ? CardLibrary.bundled(nil) : nil),
            now: { [clock] in clock.now })
        return (study, ScreenModels(study: study, account: Harness().app()))
    }

    /// One whole session. `answers` says whether each is right.
    private func session(_ models: ScreenModels, _ topic: String, _ answers: [Bool]) throws {
        models.practice.start(topic, .freestyle)
        for isRight in answers {
            let content = try #require(models.practice.question).content
            models.practice.answer(isRight ? content.keyID : content.options.first { $0.id != content.keyID }!.id)
            models.practice.next()
        }
        #expect(models.practice.finish())
        models.practice.closeReport()
    }

    private func row(_ models: ScreenModels, _ id: String = "enzymes") throws -> TopicStrengthModel.Row {
        let overview = try #require(models.strengths.overview)
        return try #require((overview.labeled.values.flatMap { $0 } + overview.unlabeled.flatMap(\.rows)).first { $0.id == id })
    }

    // MARK: On screen

    /// Progress draws both cards, and a topic to work on makes the notebook's taller.
    @Test func progressShowsTheTopics() async throws {
        let models = try launch(cards: true).models
        await models.gaps.notebook.update()
        func height(_ view: some View) -> CGFloat {
            UIHostingController(rootView: view.fixedSize(horizontal: false, vertical: true).environment(Navigation())).sizeThatFits(in: CGSize(width: 700, height: 10_000)).height
        }
        let empty = height(NotebookCard(ways: models.ways))
        #expect(height(TopicStrengthCard(model: models.strengths)) > 200)
        try session(models, "enzymes", [false, false, false, false, false])
        #expect(height(NotebookCard(ways: models.ways)) > empty + 46 && height(TopicStrengthCard(model: models.strengths)) > 200)
    }

    @Test func theFullListSaysWhyPracticeIsOff() throws {
        let models = try launch().models
        models.practice.start("transcription", .five)
        let row = try row(models)
        func height(_ open: String?) -> CGFloat {
            let view = TopicStrengthRow(model: models.strengths, row: row, openSession: open, isFull: true).environment(Navigation())
            return UIHostingController(rootView: view).sizeThatFits(in: CGSize(width: 700, height: 10_000)).height
        }
        #expect(row.standing.strength == .notEnough && row.practice == .blocked && height("Transcription") > height(nil) + 10)
    }
}
