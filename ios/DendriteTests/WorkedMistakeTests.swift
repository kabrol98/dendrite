import DendriteCore
import DendriteStoreSQLite
import Foundation
import SwiftUI
import Testing
import UIKit
@testable import Dendrite

extension StarterBank {
    /// Two sums that nobody could mistake for study material, on the first two ideas. Only in the tests, so they never ship.
    static func demoMistakes(_ ideas: [StudyIdea]) throws -> [WorkedMistake] {
        let sums: [[String: Any]] = [
            ["name": "add_first", "problem": "Demo: what is 2 + 3 × 4?", "wrong_step": 2,
             "steps": ["The sum has a plus and a times.", "Going from the left, 2 + 3 = 5.", "Then 5 × 4 = 20."],
             "why": "Multiplying comes before adding, so 3 × 4 has to be worked out first.", "fixed_steps": ["The sum has a plus and a times.", "Multiply first: 3 × 4 = 12.", "Then 2 + 12 = 14."],
             "question": ["prompt": "Demo: what is 1 + 5 × 2?", "options": ["12", "11", "10", "8"], "key": 1, "explanation": "5 × 2 = 10, and 1 + 10 = 11. This is a made-up question for testing the app."]],
            ["name": "carry", "problem": "Demo: what is 17 + 25?", "wrong_step": 3,
             "steps": ["Add the ones: 7 + 5 = 12.", "Write 2 and carry 1.", "Add the tens: 1 + 2 = 3.", "So the answer is 32."],
             "why": "The 1 that was carried is a ten too, so the tens are 1 + 2 + 1.", "fixed_steps": ["Add the ones: 7 + 5 = 12.", "Write 2 and carry 1.", "Add the tens: 1 + 2 + 1 = 4.", "So the answer is 42."],
             "question": ["prompt": "Demo: what is 38 + 14?", "options": ["42", "412", "52", "54"], "key": 2, "explanation": "8 + 4 = 12, and 3 + 1 + 1 = 5 tens. This is a made-up question for testing the app."]],
        ]
        let files = try zip(sums, ideas).map { sum, idea in
            var record = sum.filter { $0.key != "name" }
            (record["id"], record["topic"], record["idea"]) = ("wm.\(idea.topicID).\(sum["name"] as? String ?? "")", idea.topicID, idea.id)
            record["sources"] = [["url": "https://openstax.org/books/made-up/pages/1-sums", "claim": "Made up."]]
            return try JSONSerialization.data(withJSONObject: [record])
        }
        return try WorkedMistakes(syllabus: .bundled(), ideas: ideas, files: files).all
    }
}

/// "Fix Pip's mistake" with two made-up sums, on real database files.
@MainActor final class WorkedMistakeTests {
    private let clock = StudyClock()
    private let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    private typealias App = (study: StudyModel, models: ScreenModels, shelf: WorkedMistakeShelf, notebook: NotebookModel)
    private let odd = "wm.enzymes.add_first", even = "wm.enzymes.carry"

    init() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: folder) }

    private func starter(_ hasMistakes: Bool = true) throws -> StarterBank {
        var bank = try StarterBank.demo()
        if hasMistakes {
            let ideas = ["odd", "even"].map { ["id": $0, "name": "The \($0) idea", "mix_up": "Thinks \($0) sums are larger"] }
            bank.worked = try StarterBank.demoMistakes(StudyIdea.named(in: [MockProvider.json(["topics": ["enzymes": ideas]])]))
        }
        return bank
    }

    /// Opening the same name again is a relaunch.
    private func launch(_ name: String = "live", hasMistakes: Bool = true) async throws -> App {
        let study = try StudyModel(
            store: SQLiteStudyStore(path: folder.appending(path: name + ".sqlite").path(percentEncoded: false)), deck: StudyModel.bundledDeck(), starter: starter(hasMistakes), factCards: CardLibrary.bundled(nil), now: { [clock] in clock.now })
        let models = ScreenModels(study: study, account: Harness().app())
        models.gaps.ideas = try StudyIdeas.demo(study) { "Thinks \($0) sums are larger" }
        await models.gaps.notebook.update()
        return (study, models, models.gaps.worked, models.gaps.notebook)
    }

    private func open(_ app: App, _ id: String) throws -> WorkedMistakeExercise {
        app.shelf.open(id)
        return try #require(app.shelf.exercise)
    }

    /// From the worked answer to a checked answer of her own.
    @discardableResult
    private func finish(_ app: App, _ id: String, right: Bool = true) throws -> WorkedMistakeExercise {
        let exercise = try open(app, id), content = exercise.mistake.question.content
        exercise.pick(exercise.mistake.wrongStep)
        exercise.compare()
        exercise.askQuestion()
        exercise.run.pick(right ? content.keyID : content.options.first { $0.id != content.keyID }!.id)
        exercise.run.check()
        exercise.answered()
        app.notebook.refresh()
        exercise.finish()
        return exercise
    }

    private func addNote(_ app: App, _ idea: String = "odd") throws -> String {
        #expect(app.notebook.save(NoteDraft(sentence: "I add \(idea) sums wrong.", point: .init(topicID: "enzymes", subtopic: "The \(idea) idea", ideaID: "enzymes.\(idea)"))))
        return try #require(app.notebook.notebook.entries.last).id
    }
    private func note(_ app: App, _ id: String) throws -> NotebookNote { try #require(app.notebook.notes.all.first { $0.id == id }) }
    private func ways(_ app: App, _ id: String) throws -> [NotebookWays.Way] {
        let overview = try #require(app.models.strengths.overview), rows = overview.labeled.values.flatMap { $0 } + overview.unlabeled.flatMap(\.rows)
        return app.models.ways.ways(try note(app, id), Dictionary(rows.map { ($0.id, $0) }) { first, _ in first })
    }
    private func text(_ app: App, _ key: String) throws -> String { String(decoding: try app.study.store.setting(key) ?? Data(), as: UTF8.self) }

    // MARK: The steps

    @Test func itGoesFromTheWrongStepToTheRightVersionToAQuestion() async throws {
        let app = try await launch(), exercise = try open(app, odd)
        #expect(exercise.place.step == .find)
        exercise.compare()
        exercise.askQuestion()
        #expect(exercise.place.step == .find, "nothing is given away before she picks a step")
        exercise.pick(0)
        exercise.pick(9)
        #expect(exercise.place.picked == 0 && !exercise.isPickRight)
        exercise.pick(1)
        #expect(exercise.isPickRight)
        exercise.askQuestion()
        #expect(exercise.place.step == .find, "the right version can't be skipped")
        exercise.compare()
        exercise.pick(0)
        exercise.write("later")
        #expect(exercise.place.step == .compare && exercise.place.picked == 1 && exercise.place.words.isEmpty, "settled once she has seen it")
        exercise.askQuestion()
        exercise.finish()
        #expect(exercise.place.step == .question && !exercise.isOver, "the question is not optional for the end")
    }

    @Test func theVerdictIsAboutTheFirstWrongStep() {
        #expect(WorkedMistakePage.verdict(picked: 1, wrong: 1) == "Yes, step 2 is where it goes wrong" && WorkedMistakePage.detail(picked: 1, wrong: 1) == nil)
        #expect(WorkedMistakePage.verdict(picked: 0, wrong: 1) == "It first goes wrong in step 2" && WorkedMistakePage.detail(picked: 0, wrong: 1) == "Step 1 is fine.")
        #expect(WorkedMistakePage.detail(picked: 2, wrong: 1) == "You picked step 3, which follows from the earlier slip.")
    }

    /// The tap and the explanation leave nothing behind, and only the question's answer counts.
    @Test func onlyTheQuestionIsAnAnswer() async throws {
        let app = try await launch(), exercise = try open(app, odd), before = app.study.history.entries.count
        exercise.pick(0)
        exercise.write("kumquat")
        exercise.compare()
        exercise.askQuestion()
        #expect(app.models.practice.bank.record.uses.isEmpty && app.study.history.entries.count == before)
        exercise.run.pick("b")
        exercise.run.check()
        exercise.answered()
        let uses = app.models.practice.bank.record.uses
        #expect(uses.map(\.questionID) == [odd] && uses.map(\.optionID) == ["b"] && app.models.practice.bank.result(of: uses[0]) == .right && app.study.history.entries.count == before)
        #expect(app.models.gaps.standing("enzymes")?.answers == Tally(correct: 1, total: 1))
        #expect(try app.study.store.setting(WorkedMistakeShelf.key) == nil, "her words go with it")
    }

    // MARK: Picking it up again

    @Test func anUnfinishedOneContinuesAfterARelaunch() async throws {
        let app = try await launch(), exercise = try open(app, even)
        #expect(app.shelf.detail(exercise.mistake).hasPrefix("Find"))
        exercise.pick(3)
        exercise.write("carry")
        let again = try await launch(), offered = try #require(again.shelf.offer(on: "enzymes"))
        #expect(offered.id == even && again.shelf.detail(offered) == "Continue where you left off", "before one she hasn't started")
        let second = try open(again, even)
        #expect(second.place.picked == 3 && second.place.words == "carry" && second.place.step == .find)
        second.compare()
        #expect(try open(await launch(), even).place.step == .compare)
    }

    @Test func twoCanBeOpenAtOnce() async throws {
        let app = try await launch()
        try open(app, odd).pick(0)
        try open(app, even).pick(2)
        let again = try await launch()
        #expect(try open(again, odd).place.picked == 0 && open(again, even).place.picked == 2)
    }

    @Test func aPlaceThatNoLongerFitsStartsOver() async throws {
        let app = try await launch()
        for (picked, step) in [(Int?.some(40), "question"), (nil, "compare")] {
            try app.study.store.saveSetting(WorkedMistakeShelf.key, JSONEncoder().encode([WorkedMistakeShelf.Place(id: odd, step: #require(.init(rawValue: step)), picked: picked)]))
            let place = try open(await launch(), odd).place
            #expect(place.step == .find && place.picked == nil)
        }
    }

    /// She sees how it went when she looks elsewhere and comes back, but can't do it twice.
    @Test func eachIsDoneOnce() async throws {
        let app = try await launch(), exercise = try finish(app, odd)
        app.shelf.open(odd)
        #expect(app.shelf.exercise === exercise && exercise.isOver)
        #expect(app.shelf.offer(on: "enzymes")?.id == even && app.shelf.offer(onIdea: "enzymes.odd") == nil)
        let again = try await launch()
        again.shelf.open(odd)
        #expect(again.shelf.exercise == nil)
        try finish(again, even, right: false)
        #expect(again.shelf.offer(on: "enzymes") == nil)
    }

    // MARK: Where it is offered

    @Test func thereIsNoButtonWithoutAProblem() async throws {
        let app = try await launch(hasMistakes: false), id = try addNote(app)
        #expect(app.shelf.offer(on: "enzymes") == nil)
        #expect(try !ways(app, id).contains { $0.title.contains("Pip") })
        let with = try await launch("with"), other = try addNote(with, "other")
        #expect(with.shelf.offer(on: "transcription") == nil)
        #expect(try !ways(with, other).contains { $0.title.contains("Pip") }, "none on that idea")
        #expect(with.models.practice.groups.flatMap(\.topics).first { $0.id == "enzymes" }?.standing.unused == 8, "its question isn't among the new ones")
    }

    @Test func aMixUpSuggestsItFirst() async throws {
        let app = try await launch(), id = try addNote(app)
        clock.advance(days: 3)
        let ways = try ways(app, id)
        #expect(ways.prefix(2).map(\.title) == ["Fix Pip’s mistake", "Try a new question"])
        let navigation = Navigation()
        app.models.ways.follow(ways[0], navigation)
        #expect(navigation.screen == .workedMistake(odd))
        navigation.openNotebook(id)
        #expect(navigation.screen == .notebook(id) && navigation.destination == .progress)
    }

    @Test func aGuessOffersItToo() async throws {
        let app = try await launch(), model = app.models.practice
        model.start("enzymes", .freestyle)
        for _ in 0..<5 {
            let content = try #require(model.question).content
            model.answer(content.options.first { $0.id != content.keyID }!.id)
            model.next()
        }
        model.finish()
        let first = try #require(ways(app, "idea:enzymes.odd").first)
        #expect(first.title == "Fix Pip’s mistake")
    }

    // MARK: Her note

    @Test func readingTheRightVersionMovesANoteToWorkingOnIt() async throws {
        let app = try await launch(), id = try addNote(app), other = try addNote(app, "even")
        #expect(try note(app, id).state == .noticed)
        let exercise = try open(app, odd)
        exercise.pick(1)
        #expect(try note(app, id).state == .noticed, "she has only looked")
        exercise.compare()
        #expect(try note(app, id).state == .working && note(app, other).state == .noticed)
        #expect(try note(await launch(), id).state == .working)
        try finish(app, odd)
        #expect(try note(app, id).state == .working, "a right answer today is too soon to sort it out")
        #expect(app.notebook.notebook.entry(id)?.tries.isEmpty == true)
        #expect(try note(await launch(), id).state == .working)
    }

    @Test func workFromBeforeTheNoteSaysNothingAboutIt() async throws {
        let app = try await launch()
        try finish(app, odd)
        clock.advance(minutes: 5)
        #expect(try note(app, addNote(app)).state == .noticed)
    }

    @Test(arguments: [true, false]) func onceTheNoteIsDueTheQuestionDecides(_ isRight: Bool) async throws {
        let app = try await launch(), id = try addNote(app)
        clock.advance(days: 3)
        try finish(app, odd, right: isRight)
        let result = try note(app, id)
        #expect(result.state == (isRight ? .sortedOut : .working) && result.entry?.tries.map(\.result) == [isRight ? .right : .missed])
    }

    @Test func hidingTheQuestionTakesItsAnswerOut() async throws {
        let app = try await launch(), id = try addNote(app)
        clock.advance(days: 3)
        let exercise = try open(app, odd)
        exercise.pick(1)
        exercise.compare()
        exercise.askQuestion()
        exercise.hide()
        #expect(!exercise.isOver, "not before she answers")
        exercise.run.pick("b")
        exercise.run.check()
        exercise.answered()
        app.notebook.refresh()
        #expect(try note(app, id).state == .sortedOut)
        exercise.hide()
        app.notebook.refresh()
        #expect(try exercise.isOver && exercise.isHidden && note(app, id).state == .working && app.shelf.offer(onIdea: "enzymes.odd") == nil)
    }

    /// As the app loads them, with the real ideas. Without this no answer could sort out a note.
    @Test func itsQuestionHasItsIdeaInTheApp() throws {
        let urls = try #require(Bundle.main.urls(forResourcesWithExtension: "json", subdirectory: "ideas")), library = try #require(CardLibrary.bundled(nil))
        let ideas = try StudyIdea.named(in: urls.map { try Data(contentsOf: $0) }).filter { $0.topicID == "enzymes" }, worked = try StarterBank.demoMistakes(ideas)
        let loaded = GapModel.bundled(library, try StarterBank.bundled().questions, worked)
        #expect(worked.count == 2)
        for mistake in worked { #expect(loaded.lazy.compactMap { $0.idea(for: mistake.id) }.first?.id == mistake.ideaID) }
    }

    @Test func theAppHasTheShippedProblemsAndNoSamples() throws {
        let bank = try #require(StarterBank.standard())
        #expect(bank.worked.count >= 10 && Set(bank.worked.map(\.id)).isDisjoint(with: [odd, even]) && bank.allQuestions.count == bank.questions.count + bank.worked.count)
    }

    // MARK: The name

    @Test func theNameFollowsTheTutorsRules() async throws {
        let app = try await launch()
        #expect(app.study.preferences.studentName == "Pip" && Preferences.suggestedStudentNames == ["Pip", "Fern", "Basil", "Juniper"])
        app.study.update { $0.renameStudent("  Juniper\nthe very long name ") }
        #expect(app.study.preferences.studentName == "Juniper the very" && app.study.preferences.tutorName == "Sage")
        app.study.update { $0.renameStudent("Fern") }
        #expect(app.shelf.title == "Fix Fern’s mistake")
        #expect(try await launch().shelf.name == "Fern")
        app.study.update { $0.renameStudent(" ") }
        #expect(app.study.preferences.studentName == "Pip")
    }

    @Test func settingsFromBeforeKeepEverythingElse() throws {
        let old = try JSONDecoder().decode(Preferences.self, from: Data(#"{"tutorName":"Ivy","style":"coach","examDay":"2027-05-01"}"#.utf8))
        #expect(old.tutorName == "Ivy" && old.style == .coach && old.studentName == "Pip")
    }

    @Test func aBackupKeepsTheNameThePlaceAndTheAnswer() async throws {
        let app = try await launch()
        app.study.update { $0.renameStudent("Basil") }
        try finish(app, odd)
        try open(app, even).pick(2)
        let store = try #require(app.study.store as? SQLiteStudyStore), file = folder.appending(path: "backup")
        try store.writeBackup(to: file)
        let other = try await launch("other")
        try other.study.restore(StudyBackup(reading: file, in: folder))
        let after = try await launch("other")
        #expect(after.study.preferences.studentName == "Basil" && after.models.practice.bank.record.uses.map(\.questionID) == [odd])
        #expect(try open(after, even).place.picked == 2 && after.shelf.offer(onIdea: "enzymes.odd") == nil)
    }

    /// Not in what the tutor gets, nor in a shared progress file.
    @Test func neitherTheNameNorHerWordsAreSent() async throws {
        let app = try await launch()
        app.study.update { $0.renameStudent("Zebulon") }
        _ = try addNote(app)
        let exercise = try open(app, odd)
        exercise.pick(1)
        exercise.write("kumquat")
        exercise.compare()
        #expect(try text(app, WorkedMistakeShelf.key).contains("kumquat") && text(app, "preferences").contains("Zebulon"))
        let chat = app.models.chat(on: "enzymes")
        let share = try #require(ShareRecords(study: app.study, sessions: app.models.practice, plan: app.models.plan, exams: app.models.exams))
        let shared = String(decoding: try JSONEncoder().encode(SharedProgress(share)), as: UTF8.self)
        for text in [chat.instructions, String(describing: app.models.gaps.sharing.memory(on: "Enzymes") as Any), shared] { #expect(!text.contains("Zebulon") && !text.contains("kumquat")) }
    }

    // MARK: On screen

    /// The real root view at the largest text, in both directions. The fields and buttons need names.
    @Test(arguments: [CGSize(width: 820, height: 1180), CGSize(width: 1180, height: 820)], [DynamicTypeSize.large, .accessibility5])
    func everyStepFits(_ size: CGSize, _ type: DynamicTypeSize) async throws {
        let app = try await launch(), navigation = Navigation(), window = UIWindow(windowScene: try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first))
        defer { window.isHidden = true }
        app.models.finishTours()
        window.rootViewController = UIHostingController(rootView: RootView(study: app.study, account: Harness().app(), navigation: navigation, models: app.models).dynamicTypeSize(type))
        window.frame = CGRect(origin: .zero, size: size)
        window.makeKeyAndVisible()
        func update() { for _ in 0..<5 { window.layoutIfNeeded(); RunLoop.main.run(until: .now + 0.05) } }
        func widest(_ view: UIView) -> CGFloat { max((view as? UIScrollView)?.contentSize.width ?? 0, view.subviews.map(widest).max() ?? 0) }
        navigation.open(try #require(app.shelf.offer(on: "enzymes")))
        update()
        let exercise = try #require(app.shelf.exercise, "its page opened it")
        #expect(widest(window) <= size.width)
        exercise.pick(1)
        update()
        #expect(widest(window) <= size.width)
        exercise.compare()
        update()
        #expect(widest(window) <= size.width)
        exercise.askQuestion()
        update()
        exercise.run.pick("b")
        exercise.run.check()
        update()
        #expect(try app.study.store.setting(WorkedMistakeShelf.key) == nil, "the page takes in the answer")
        exercise.finish()
        update()
        #expect(widest(window) <= size.width && exercise.isOver)
    }

    @Test func whatsNewTellsOfIt() {
        #expect(WhatsNew.released.last?.id == "worked-mistakes" && WhatsNew.workedMistakes.forNew.count == 1)
    }
}

// A failed check prints what it read. Without these that is the whole app with every card, which takes half a minute each.
extension StudyModel: @retroactive CustomTestReflectable { public nonisolated var customTestMirror: Mirror { Mirror(self, children: []) } }
extension ScreenModels: @retroactive CustomTestReflectable { public nonisolated var customTestMirror: Mirror { Mirror(self, children: []) } }
extension NotebookModel: @retroactive CustomTestReflectable { public nonisolated var customTestMirror: Mirror { Mirror(self, children: []) } }
extension WorkedMistakeShelf: @retroactive CustomTestReflectable { public nonisolated var customTestMirror: Mirror { Mirror(self, children: []) } }
extension WorkedMistakeExercise: @retroactive CustomTestReflectable { public nonisolated var customTestMirror: Mirror { Mirror(self, children: []) } }
