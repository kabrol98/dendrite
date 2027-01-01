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

    /// The shipped bank and cards, all answered on three days. Debug builds are several times slower than the app.
    @Test func aFullRecordIsQuickToRead() throws {
        let (study, models) = try launch(cards: true)
        let questions = try StarterBank.bundled().questions, library = try #require(study.factCards)
        var bank = BankSnapshot(questions: questions), facts = FactRecord()
        for day in 0..<3 {
            clock.advance(days: 1)
            for (index, question) in questions.enumerated() {
                let session = PracticeSession(id: "\(day) \(index / 5)", topicID: question.topicID, length: .freestyle, started: clock.now, ended: clock.now)
                if index % 5 == 0 { bank.save(session, use: nil) }
                bank.uses.append(QuestionUse(sessionID: session.id, questionID: question.id, optionID: "a", used: clock.now))
            }
            for card in library.cards where card.typedItem != nil {
                facts.reviews.append(FactReview(id: "\(day) \(card.id)", cardID: card.id, response: .typed("x", isRight: false), moment: clock.now))
            }
        }
        let (full, schedule) = (QuestionBank(bank), FactSchedule(library: library, record: facts))
        let took = ContinuousClock().measure {
            let strengths = TopicStrengths(
                syllabus: library.syllabus, curriculum: study.curriculum, history: study.history, bank: full, facts: schedule, mistakes: models.exams.mistakes.log)
            #expect(strengths.sessionQuestions.total == questions.count)
        }
        print("TOPIC STRENGTHS TOOK \(took)")
        #expect(took < .seconds(2))
    }

    @Test func nothingIsClaimedBeforeAnyAnswers() throws {
        let overview = try #require(try launch().models.strengths.overview)
        #expect(overview.toWorkOn.isEmpty && overview.labeled.isEmpty && overview.covered == Tally(correct: 0, total: 139))
        #expect(overview.unlabeled.flatMap(\.rows).count == 139 && overview.sessionQuestions.total == 0)
        #expect(TopicStrengthCard.empty(overview).contains("after 5 answers"))
    }

    @Test func sessionAnswersCountInProgressAndSurviveARelaunch() throws {
        let models = try launch().models
        try session(models, "enzymes", [true, false, false, false, false])
        var row = try row(models)
        #expect(row.standing.strength == .needsWork && row.details == ["Of the questions you answered without help, 1 of 5 right."] && row.practice == .questions)
        row = try self.row(launch().models)
        #expect(row.standing.strength == .needsWork)
        let overview = try #require(try launch().models.strengths.overview)
        #expect(overview.toWorkOn.map(\.id) == ["enzymes"] && overview.sessionQuestions == Tally(correct: 1, total: 5) && overview.covered.correct == 1)
    }

    @Test func practiceOpensTheTopicAndAnOpenSessionBlocksOthers() throws {
        let models = try launch().models, navigation = Navigation()
        try session(models, "enzymes", [false, false, false, false, false])
        models.strengths.practice(try row(models), navigation)
        #expect(navigation.showsPractice && models.practice.suggestedTopicID == "enzymes" && models.practice.screen == .choosing)
        models.practice.disappeared()
        #expect(models.practice.suggestedTopicID == nil)

        models.practice.start("transcription", .five)
        #expect(try row(models).practice == .blocked && row(models, "transcription").practice == .resume)
        #expect(models.strengths.overview?.openSession == "Transcription")
        navigation.destination = .progress
        models.strengths.practice(try row(models), navigation)
        #expect(!navigation.showsPractice)
        models.strengths.practice(try row(models, "transcription"), navigation)
        #expect(navigation.showsPractice)
    }

    @Test func aTopicWithNothingLeftSaysWhenItComesBack() throws {
        let models = try launch().models
        try session(models, "transcription", [false, false])
        #expect(try row(models, "transcription").practice == .nothing("2 questions come back tomorrow"))
        clock.advance(days: 1)
        models.strengths.appeared()
        #expect(try row(models, "transcription").practice == .questions)
        try session(models, "transcription", [true, true])
        #expect(try row(models, "transcription").practice == .nothing("You’ve used every question here."))
        #expect(try row(models, "translation").practice == .nothing("No questions on this yet."))
    }

    @Test func answersWithAHintAreLeftOutOfTheCount() throws {
        let models = try launch().models
        models.practice.start("enzymes", .freestyle)
        for index in 0..<5 {
            if index >= 2 { models.practice.showHint() }
            models.practice.answer(try #require(models.practice.question).content.keyID)
            models.practice.next()
        }
        #expect(try row(models).details == ["Of the questions you answered without help, 2 of 2 right.", "3 more for a label"])
        #expect(models.strengths.overview?.sessionQuestions == Tally(correct: 2, total: 2))
    }

    @Test func rightOnOneDayWithNothingLeftIsNotWork() throws {
        let models = try launch().models
        try session(models, "enzymes", Array(repeating: true, count: 8))
        let row = try row(models), overview = try #require(models.strengths.overview)
        #expect(row.standing.strength == .rightSoFar && overview.toWorkOn.isEmpty && overview.waiting == 0)
        #expect(row.details == ["8 of 8 right. There are no more questions to check it on another day yet."])
    }

    @Test func aTopicWithEveryQuestionHiddenSaysSo() throws {
        let models = try launch().models
        let ids = models.practice.bank.questions.filter { $0.topicID == "transcription" }.map(\.id)
        models.practice.hide(ids[0])
        #expect(try row(models, "transcription").practice == .questions)
        models.practice.hide(ids[1])
        #expect(try row(models, "transcription").practice == .nothing("You’ve hidden every question here. You can bring them back in Study session, on Today."))
    }

    /// Four made-up typed cards on glycolysis, which has no questions here.
    @Test func cardsAreOfferedOnlyWhileRecallHasThem() throws {
        let cards = (1...4).map { ["id": "g\($0)", "topic": "glycolysis", "kind": "typed", "prompt": "Made-up prompt \($0)?", "answer": "Zymogen", "accepted_answers": ["Zymogen"], "explanation": "Made up.", "sources": ["s"], "core": true] as [String: Any] }
        let file = try JSONSerialization.data(withJSONObject: [
            "schema_version": 1, "category": "1D", "sources": [["id": "s", "title": "Made-up page", "url": "https://openstax.org/made-up"]], "cards": cards, "drawings_needed": [],
        ] as [String: Any])
        let models = try launch(library: CardLibrary(syllabus: #require(CardLibrary.bundledSyllabus()), cardFiles: [file])).models
        func answer(_ text: String) {
            models.facts.text = text
            models.facts.check()
            models.facts.next()
        }
        #expect(try row(models, "glucose_pathways").practice == .nothing("No questions on this yet. Its cards come up in Recall."))
        let missed = try #require(models.facts.card?.id)
        answer("banana")
        #expect(try row(models, "glucose_pathways").practice == .factCards)
        for _ in 1...3 { answer("zymogen") }
        #expect(models.facts.card?.id == missed, "the retry")
        answer("zymogen")
        #expect(models.facts.card == nil)
        let row = try row(models, "glucose_pathways")
        #expect(row.standing.missed.count == 1 && row.practice == .nothing("No questions on this yet. Its cards come up in Recall."))
        clock.advance(days: 1)
        models.strengths.appeared()
        #expect(try self.row(models, "glucose_pathways").practice == .factCards)
    }

    @Test func aMissedAminoAcidCardOpensItsExercise() throws {
        let (study, models) = try launch(), navigation = Navigation()
        let recall = RecallModel(.code, study: study)
        recall.text = "banana"
        recall.reveal()
        #expect(try row(models, "amino_acids").details == ["Of the cards, 0 of 1 right without help.", "4 more for a label"], "shown, not recalled")
        let question = try #require(study.deck.questions[.code]?.last)
        study.record(question.item.grade(.answer("banana")), topicID: AminoAcidDeck.topicID)
        let row = try row(models, "amino_acids")
        #expect(row.practice == .aminoAcids(.code))
        models.strengths.practice(row, navigation)
        #expect(navigation.destination == .recall && navigation.exercise == .code)
    }

    // MARK: Rewatching

    @Test func missesOnTwoDaysSuggestAVideoUntilItIsLogged() throws {
        let (study, models) = try launch()
        try session(models, "enzymes", [false, false, false])
        try session(models, "enzymes", [false, false])
        #expect(try row(models).rewatch == nil)
        clock.advance(days: 1)
        try session(models, "enzymes", [false])
        #expect(try row(models).rewatch == "You’ve missed this on 2 different days. Try rewatching your course’s video that covers “How enzymes work”.")

        models.strengths.logRewatch(try row(models))
        #expect(try row(models).rewatch == nil && models.strengths.notice != nil)
        #expect(study.lessons.map { study.title(of: $0.topicID) } == ["How enzymes work"])
        #expect(try row(launch().models).rewatch == nil, "after a relaunch too")
        models.strengths.undo()
        #expect(try row(models).rewatch != nil && study.lessons.isEmpty && models.strengths.notice == nil)

        // The student's own shorter name works too.
        #expect(study.logLesson("Enzymes") && study.lessons.count == 1)
        #expect(try row(models).rewatch == nil)
        study.removeLesson(study.lessons[0])

        // Two more days of misses after a logged lesson, which is then named.
        models.strengths.logRewatch(try row(models))
        for _ in 1...2 {
            clock.advance(days: 1)
            try session(models, "enzymes", [false])
        }
        #expect(try row(models).rewatch?.contains("You logged “How enzymes work” on December 31.") == true)
    }

    @Test func aRenamedTopicKeepsItsNameWhenLogged() throws {
        let (study, models) = try launch()
        try TopicMap(study: study).rename("transcription", to: "DNA to RNA")
        let count = study.curriculum.topics.count
        try session(models, "transcription", [false, false])
        clock.advance(days: 1)
        try session(models, "transcription", [false, false])
        models.strengths.logRewatch(try row(models, "transcription"))
        #expect(models.strengths.notice?.text == "Logged DNA to RNA in your study history.")
        #expect(study.lessons.map(\.topicID) == ["transcription"] && study.curriculum.topics.count == count)
        #expect(try row(models, "transcription").rewatch == nil)
    }

    /// A topic renamed to another one's name still answers to its old name.
    @Test func aRewatchCountsForTheTopicThatWasTapped() throws {
        let (study, models) = try launch()
        #expect(study.logLesson("How enzymes work"))
        let old = try #require(study.lessons.first?.topicID)
        try TopicMap(study: study).rename(old, to: "Glycolysis")
        for _ in 1...2 {
            clock.advance(days: 1)
            try session(models, "enzymes", [false, false])
        }
        #expect(try row(models).rewatch != nil && row(models, "glucose_pathways").standing.isCovered)
        models.strengths.logRewatch(try row(models))
        #expect(try row(models).rewatch == nil && study.lessons.count == 2 && study.lessons[0].topicID != old)
        #expect(models.strengths.notice?.text == "Logged How enzymes work in your study history.")
        models.strengths.undo()
        #expect(try row(models).rewatch != nil && study.lessons.map(\.topicID) == [old] && study.curriculum.topics.count { $0.id.hasPrefix("user.") } == 1)
    }

    @Test func aDismissedRewatchStaysAwayUntilANewMissOnALaterDay() async throws {
        let (study, models) = try launch()
        try session(models, "enzymes", [false, false])
        clock.advance(days: 1)
        try session(models, "enzymes", [false, false])
        models.strengths.dismissRewatch(try row(models))
        #expect(try row(models).rewatch == nil && study.lessons.isEmpty)
        models.strengths.undo()
        #expect(try row(models).rewatch != nil && models.strengths.notice == nil && row(launch().models).rewatch != nil)
        models.strengths.dismissRewatch(try row(models))
        #expect(try row(launch().models).rewatch == nil, "after a relaunch")

        let work = folder.appending(path: "work"), export = BackupModel(study: study, folder: work)
        await export.prepare()
        let saved = folder.appending(path: "saved")
        try FileManager.default.copyItem(at: #require(export.document).url, to: saved)
        let other = try launch("other").study, restore = BackupModel(study: other, folder: work)
        await restore.open(.success(saved))
        restore.restore()
        #expect(try row(ScreenModels(study: other, account: Harness().app())).rewatch == nil, "after a restore")

        clock.advance(days: 1)
        #expect(try row(models).rewatch == nil)
        try session(models, "enzymes", [false])
        #expect(try row(models).rewatch?.contains("3 different days") == true)
        // A day to come, saved while the clock was wrong, and settings that cannot be read are ignored.
        study.save("topics.rewatchDismissed", ["enzymes": clock.now.localDay.adding(days: 30).description])
        #expect(try row(launch().models).rewatch != nil)
        study.save("topics.rewatchDismissed", ["enzymes": "soon"])
        #expect(try row(launch().models).rewatch != nil)
        study.save("topics.rewatchDismissed", 7)
        #expect(try row(launch().models).rewatch != nil)
    }

    @Test func dismissingARewatchKeepsATopicThatCanBePracticed() throws {
        let models = try launch().models
        for _ in 1...2 {
            try session(models, "enzymes", [false, false])
            try session(models, "transcription", [false, false])
            clock.advance(days: 1)
        }
        models.strengths.appeared()
        for topic in ["enzymes", "transcription"] { models.strengths.dismissRewatch(try row(models, topic)) }
        #expect(models.strengths.overview?.toWorkOn.map(\.id).sorted() == ["enzymes", "transcription"])
        // Until its questions are gone for the day. It is then not counted as waiting either.
        try session(models, "transcription", [false, false])
        models.strengths.dismissRewatch(try row(models, "transcription"))
        let overview = try #require(models.strengths.overview)
        #expect(overview.toWorkOn.map(\.id) == ["enzymes"] && overview.waiting == 0)
    }

    // MARK: Practice exams and backups

    @Test func anExamMistakeWithNothingLeftSaysHowToClearIt() throws {
        let (study, models) = try launch()
        try session(models, "transcription", [true, true])
        models.exams.add("Trial", on: clock.now.localDay)
        let exam = try #require(models.exams.exams.first)
        func log(_ topic: String) {
            var draft = MistakeDraft()
            (draft.section, draft.topicID, draft.reason) = (.bioBiochem, topic, .didNotKnow)
            #expect(models.exams.mistakes.save(draft, to: exam.id, on: exam))
        }
        log("transcription")
        log("enzymes")
        #expect(try row(models).clearing == nil, "it has questions to practice")
        var row = try row(models, "transcription")
        #expect(row.clearing == "To clear the exam mistake, rewatch your course’s video that covers “Transcription” tomorrow or later." && !row.canLogRewatch)
        // Before its right answers come back for their check.
        clock.advance(days: 5)
        models.strengths.appeared()
        row = try self.row(models, "transcription")
        #expect(row.clearing == "To clear the exam mistake, rewatch your course’s video that covers “Transcription”, or log a lesson on it." && row.canLogRewatch)
        let overview = try #require(models.strengths.overview)
        #expect(overview.toWorkOn.contains { $0.id == "transcription" } && overview.waiting == 0)
        models.strengths.logRewatch(row)
        row = try self.row(models, "transcription")
        #expect(row.standing.examMistakes == 0 && row.clearing == nil && study.lessons.count == 1)
        #expect(models.strengths.overview?.toWorkOn.map(\.id) == ["enzymes"])
    }

    @Test func examMistakesAndABackupKeepTheSameLabels() async throws {
        let (study, models) = try launch()
        models.exams.add("Trial", on: LocalDay("2026-12-29")!)
        let exam = try #require(models.exams.exams.first)
        for reason in [MistakeReason.didNotKnow, .ranOutOfTime] {
            var draft = MistakeDraft()
            (draft.section, draft.topicID, draft.reason) = (.bioBiochem, "enzymes", reason)
            #expect(models.exams.mistakes.save(draft, to: exam.id, on: exam))
        }
        #expect(try row(models).details == ["No answers without help yet", "1 missed on a practice exam"])
        #expect(models.strengths.overview?.toWorkOn.map(\.id) == ["enzymes"])
        try session(models, "enzymes", [false, false, false, false, true])
        clock.advance(days: 1)
        try session(models, "enzymes", [false])
        let before = try row(models)
        #expect(before.standing.strength == .needsWork && before.rewatch != nil)

        let work = folder.appending(path: "work"), export = BackupModel(study: study, folder: work)
        await export.prepare()
        let saved = folder.appending(path: "saved")
        try FileManager.default.copyItem(at: #require(export.document).url, to: saved)
        let other = try launch("other").study, restore = BackupModel(study: other, folder: work)
        await restore.open(.success(saved))
        restore.restore()
        #expect(other.generation == 1)
        let after = try row(ScreenModels(study: other, account: Harness().app()))
        #expect(after.standing == before.standing && after.rewatch == before.rewatch)
    }

    // MARK: On screen

    /// Progress draws the card, and a topic to work on makes it taller.
    @Test func progressShowsTheTopics() throws {
        let models = try launch(cards: true).models
        func height(_ strengths: TopicStrengthModel?) -> CGFloat {
            let screen = VStack { if let strengths { TopicStrengthCard(model: strengths) } }.fixedSize(horizontal: false, vertical: true).environment(Navigation())
            return UIHostingController(rootView: screen).sizeThatFits(in: CGSize(width: 700, height: 10_000)).height
        }
        let empty = height(models.strengths)
        #expect(empty > 200)
        try session(models, "enzymes", [false, false, false, false, false])
        #expect(height(models.strengths) > empty + 46)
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
