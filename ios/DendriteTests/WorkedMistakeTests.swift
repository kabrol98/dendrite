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

    private func starter(_ hasMistakes: Bool = true, _ shipped: [WorkedMistake] = []) throws -> StarterBank {
        var bank = try StarterBank.demo()
        if !shipped.isEmpty { bank.worked = shipped } else if hasMistakes {
            let ideas = ["odd", "even"].map { ["id": $0, "name": "The \($0) idea", "mix_up": "Thinks \($0) sums are larger"] }
            bank.worked = try StarterBank.demoMistakes(StudyIdea.named(in: [MockProvider.json(["topics": ["enzymes": ideas]])]))
        }
        return bank
    }

    /// Opening the same name again is a relaunch.
    private func launch(_ name: String = "live", hasMistakes: Bool = true, shipped: [WorkedMistake] = [], store: (any StudyStore)? = nil) async throws -> App {
        let study = try StudyModel(
            store: store ?? SQLiteStudyStore(path: folder.appending(path: name + ".sqlite").path(percentEncoded: false)), deck: StudyModel.bundledDeck(), starter: starter(hasMistakes, shipped), factCards: CardLibrary.bundled(nil), now: { [clock] in clock.now })
        let models = ScreenModels(study: study, account: Harness().app())
        models.gaps.ideas = try StudyIdeas.demo(study) { "Thinks \($0) sums are larger" }
        await models.gaps.notebook.update()
        return (study, models, models.gaps.worked, models.gaps.notebook)
    }

    private func open(_ app: App, _ id: String, for noteID: String? = nil) throws -> WorkedMistakeExercise {
        app.shelf.open(id, for: noteID)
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

    /// Up to the new question, with something said on the way.
    private func ask(_ app: App, _ id: String, saying words: String = "kumquat", for noteID: String? = nil) throws -> WorkedMistakeExercise {
        let exercise = try open(app, id, for: noteID)
        exercise.pick(exercise.mistake.wrongStep)
        exercise.write(words)
        exercise.compare()
        exercise.askQuestion()
        return exercise
    }
    private func place(_ id: String, _ words: String = "kumquat", _ step: WorkedMistakeShelf.Place.Step = .question) -> WorkedMistakeShelf.Place {
        WorkedMistakeShelf.Place(id: id, compared: clock.now, step: step, picked: 1, words: words)
    }
    private func save(_ app: App, _ places: [WorkedMistakeShelf.Place]) throws { try app.study.store.saveSetting(WorkedMistakeShelf.key, JSONEncoder().encode(places)) }
    /// Into an app of its own, which then starts again.
    private func restore(_ app: App, into name: String) async throws -> App {
        let file = folder.appending(path: "backup-" + name)
        try #require(app.study.store as? SQLiteStudyStore).writeBackup(to: file)
        try await launch(name).study.restore(StudyBackup(reading: file, in: folder))
        return try await launch(name)
    }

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

    // MARK: Her words go with the answer

    @Test func theAnswerAndThePlaceAreSavedTogether() async throws {
        let store = FailingStore(), app = try await launch(store: store), exercise = try ask(app, odd)
        store.settingsToFail = [WorkedMistakeShelf.key]
        exercise.run.pick("b")
        exercise.run.check()
        #expect(exercise.run.answer == nil && app.models.practice.bank.record.uses.isEmpty, "not without removing her words")
        #expect(try store.bank().uses.isEmpty && text(app, WorkedMistakeShelf.key).contains("kumquat") && exercise.place.words == "kumquat")
        store.settingsToFail = []
        exercise.run.pick("b")
        exercise.run.check()
        // At once, before any page looks.
        #expect(try store.bank().uses.map(\.optionID) == ["b"] && store.setting(WorkedMistakeShelf.key) == nil)
        #expect(exercise.place.words.isEmpty, "nor in memory")
    }

    @Test func wordsLeftBehindAnAnswerAreRemovedAtLaunch() async throws {
        let app = try await launch()
        try finish(app, odd)
        try save(app, [place(odd), place(even, "carry", .compare)])
        let again = try await launch(), saved = try text(again, WorkedMistakeShelf.key)
        #expect(!saved.contains("kumquat") && saved.contains("carry"))
    }

    // MARK: What can't be read

    @Test func oneUnreadablePlaceCostsNoOther() async throws {
        let app = try await launch(), good = String(decoding: try JSONEncoder().encode(place(even, "carry", .compare)), as: UTF8.self)
        try app.study.store.saveSetting(WorkedMistakeShelf.key, Data("[{\"id\":\"\(odd)\",\"step\":\"draw\",\"words\":\"newer\"},\(good),7]".utf8))
        let again = try await launch()
        #expect(try open(again, even).place.words == "carry")
        try ask(again, even).finish()
        #expect(try text(again, WorkedMistakeShelf.key).contains("newer"), "kept as it is")
        try finish(again, even)
        let left = try #require(JSONSerialization.jsonObject(with: Data(text(again, WorkedMistakeShelf.key).utf8)) as? [Any])
        #expect(left.count == 2 && (left[0] as? [String: String])?["step"] == "draw" && left[1] as? Int == 7)
        try finish(again, odd)
        #expect(try !text(again, WorkedMistakeShelf.key).contains("newer"), "gone with its own answer")
    }

    @Test func aDamagedListIsKeptApart() async throws {
        let app = try await launch()
        try app.study.store.saveSetting(WorkedMistakeShelf.key, Data("{broken".utf8))
        let again = try await launch()
        #expect(try text(again, WorkedMistakeShelf.key) == "{broken", "only looking changes nothing")
        try open(again, odd).pick(0)
        #expect(try text(again, NotebookModel.keptKey(1, WorkedMistakeShelf.key)) == "{broken")
        #expect(try open(await launch(), odd).place.picked == 0)
    }

    @Test func nothingIsSavedOverAListThatCouldNotBeLoaded() async throws {
        let store = FailingStore(), app = try await launch(store: store)
        try save(app, [place(even, "carry", .compare)])
        store.failsToReadSettings = true
        let shelf = WorkedMistakeShelf(study: app.study, practice: app.models.practice)
        shelf.open(odd)
        try #require(shelf.exercise).pick(0)
        #expect(app.study.saveFailed)
        store.failsToReadSettings = false
        #expect(try text(app, WorkedMistakeShelf.key).contains("carry"))
        shelf.exercise?.pick(1)
        let saved = try text(app, WorkedMistakeShelf.key)
        #expect(saved.contains("carry") && saved.contains(odd))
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
        #expect(navigation.screen == .workedMistake(odd, noteID: id))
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

    /// It can wait for days after the explanation, and the app can close meanwhile.
    @Test(arguments: [true, false]) func aQuestionSeenBeforeTheNoteWasDueDoesNotSortItOut(_ isSeen: Bool) async throws {
        let app = try await launch(), id = try addNote(app), exercise = try open(app, odd)
        exercise.pick(1)
        exercise.compare()
        if isSeen { exercise.askQuestion() }
        clock.advance(days: 3)
        let again = try await launch(), second = try open(again, odd)
        #expect(second.place.step == (isSeen ? .question : .compare))
        second.askQuestion()
        second.run.pick("b")
        second.run.check()
        again.notebook.refresh()
        #expect(try note(again, id).state == (isSeen ? .working : .sortedOut) && note(again, id).entry?.tries.isEmpty == isSeen)
        #expect(try note(await launch(), id).state == (isSeen ? .working : .sortedOut))
    }

    /// When it comes back in a review.
    @Test func aDoneProblemsQuestionInAReviewIsNotWorkOnANewerNote() async throws {
        let app = try await launch()
        try finish(app, odd)
        clock.advance(days: 8)
        let id = try addNote(app)
        clock.advance(minutes: 5)
        try app.study.store.saveSession(PracticeSession(id: "review", topicID: "enzymes", length: .freestyle, started: clock.now), use: QuestionUse(sessionID: "review", questionID: odd, used: clock.now))
        let again = try await launch()
        #expect(again.models.practice.bank.record.uses.count == 2)
        #expect(try note(again, id).state == .noticed)
    }

    @Test func theResultNamesTheNoteSheStartedFrom() async throws {
        let app = try await launch(), first = try addNote(app), second = try addNote(app)
        clock.advance(days: 3)
        let navigation = Navigation()
        app.models.ways.follow(try #require(ways(app, first).first), navigation)
        #expect(navigation.screen == .workedMistake(odd, noteID: first))
        _ = try ask(app, odd, for: first)
        let again = try await launch(), exercise = try open(again, odd)
        #expect(exercise.entry(in: again.notebook.notebook)?.id == first, "after a relaunch too")
        exercise.run.pick("b")
        exercise.run.check()
        again.notebook.refresh()
        #expect(exercise.entry(in: again.notebook.notebook)?.id == first)
        again.shelf.open(odd, for: second)
        #expect(exercise.entry(in: again.notebook.notebook)?.id == first, "it is over")
        again.notebook.delete(try #require(again.notebook.notebook.entry(first)))
        #expect(exercise.entry(in: again.notebook.notebook)?.id == second, "the other once that one is gone")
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

    @Test func aBackupFromBeforeThisStillWorks() async throws {
        let old = try await launch("old", hasMistakes: false), id = try addNote(old)
        #expect(try old.study.store.bank().questions.allSatisfy { !$0.isFromWorkedMistake })
        let after = try await restore(old, into: "new")
        #expect(after.study.preferences.studentName == "Pip" && after.shelf.offer(onIdea: "enzymes.odd")?.id == odd)
        #expect(try note(after, id).state == .noticed)
        try finish(after, odd)
        #expect(after.models.practice.bank.record.uses.map(\.questionID) == [odd])
    }

    @Test func aBackupThatNamesARemovedProblemKeepsTheOthers() async throws {
        let app = try await launch()
        try save(app, [place("wm.enzymes.gone"), place(even, "carry", .compare)])
        let after = try await restore(app, into: "new"), saved = try text(after, WorkedMistakeShelf.key)
        #expect(!saved.contains("kumquat") && saved.contains("carry"), "nobody could go on with it")
        after.shelf.open("wm.enzymes.gone")
        #expect(try after.shelf.exercise == nil && open(after, even).place.words == "carry")
    }

    /// From a version that saved the answer first and removed her words after it.
    @Test func aBackupInterruptedAtCompletionIsDone() async throws {
        let app = try await launch()
        try finish(app, odd)
        try save(app, [place(odd)])
        let after = try await restore(app, into: "new")
        #expect(try after.study.store.setting(WorkedMistakeShelf.key) == nil && after.shelf.offer(onIdea: "enzymes.odd") == nil)
        #expect(after.models.practice.bank.record.uses.map(\.questionID) == [odd])
    }

    /// Not in what the tutor gets, nor in a shared progress file.
    @Test func neitherTheNameNorHerPickNorHerWordsAreSent() async throws {
        let app = try await launch()
        _ = try addNote(app)
        func sent() throws -> [String] {
            let share = try #require(ShareRecords(study: app.study, sessions: app.models.practice, plan: app.models.plan, exams: app.models.exams)), encoder = JSONEncoder()
            encoder.outputFormatting = .sortedKeys
            return [app.models.chat(on: "enzymes").instructions, String(describing: app.models.gaps.sharing.memory(on: "Enzymes")), String(decoding: try encoder.encode(SharedProgress(share)), as: UTF8.self)]
        }
        let before = try sent(), exercise = try open(app, odd)
        app.study.update { $0.renameStudent("Zebulon") }
        exercise.pick(0)
        exercise.write("kumquat")
        #expect(try text(app, WorkedMistakeShelf.key).contains("kumquat") && text(app, "preferences").contains("Zebulon"))
        #expect(try sent() == before, "the step she picked isn't there either")
        exercise.compare()
        exercise.askQuestion()
        for text in try sent() { #expect(!text.contains("Zebulon") && !text.contains("kumquat")) }
        exercise.run.pick("b")
        exercise.run.check()
        for text in try sent() { #expect(!text.contains("Zebulon") && !text.contains("kumquat")) }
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

    private struct Control { let (label, frame, isButton): (String, CGRect, Bool) }

    /// What VoiceOver reaches on the page, which is given the height it needs.
    private func controls(_ app: App, _ id: String, _ width: CGFloat) throws -> [Control] {
        typealias Switch = @convention(c) (Bool) -> Void
        if let library = dlopen("/usr/lib/libAccessibility.dylib", RTLD_NOW), let symbol = dlsym(library, "_AXSSetAutomationEnabled") { unsafeBitCast(symbol, to: Switch.self)(true) }
        let window = UIWindow(windowScene: try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first))
        defer { window.isHidden = true }
        window.frame = CGRect(x: 0, y: 0, width: width, height: 12_000)
        window.rootViewController = UIHostingController(rootView: WorkedMistakePage(gaps: app.models.gaps, mistakeID: id).environment(Navigation()).environment(Connectivity()).dynamicTypeSize(.accessibility5))
        window.makeKeyAndVisible()
        for _ in 0..<6 { window.layoutIfNeeded(); RunLoop.main.run(until: .now + 0.05) }
        var (found, seen): ([Control], Set<ObjectIdentifier>) = ([], [])
        func visit(_ object: NSObject, _ depth: Int) {
            guard depth < 80, seen.insert(ObjectIdentifier(object)).inserted else { return }
            if object.isAccessibilityElement { found.append(Control(label: object.accessibilityLabel ?? "", frame: window.convert(object.accessibilityFrame, from: nil), isButton: object.accessibilityTraits.contains(.button))) }
            let count = object.accessibilityElementCount()
            if count != NSNotFound, count > 0 { for index in 0..<count { (object.accessibilityElement(at: index) as? NSObject).map { visit($0, depth + 1) } } }
            for child in object.accessibilityElements ?? [] { (child as? NSObject).map { visit($0, depth + 1) } }
            if let view = object as? UIView { view.subviews.forEach { visit($0, depth + 1) } }
        }
        visit(window, 0)
        return found
    }

    /// Each button is there by name, large enough, inside the page and clear of the others.
    private func expect(_ controls: [Control], _ names: [String], _ width: CGFloat) {
        let buttons = controls.filter(\.isButton)
        for name in names { #expect(buttons.contains { $0.label == name && $0.frame.height >= 44 && $0.frame.width >= 44 }, "\(name) in \(buttons.map(\.label))") }
        for control in controls { #expect(!control.label.isEmpty && control.frame.minX >= -0.5 && control.frame.maxX <= width + 0.5 && control.frame.maxY <= 12_000, "\(control.label) \(control.frame)") }
        for (index, one) in buttons.enumerated() { for other in buttons[(index + 1)...] { #expect(!one.frame.insetBy(dx: 1, dy: 1).intersects(other.frame), "\(one.label) \(one.frame) and \(other.label) \(other.frame)") } }
    }

    /// The longest chemistry problem in the app, at the largest text.
    @Test(arguments: [CGFloat(375), 744, 1180]) func theLongestChemistryProblemFits(_ width: CGFloat) async throws {
        func length(_ mistake: WorkedMistake) -> Int {
            ([mistake.problem, mistake.why, mistake.question.content.prompt] + mistake.steps + mistake.fixedSteps + mistake.question.content.options.map(\.text)).map(\.count).reduce(0, +)
        }
        let bank = try #require(StarterBank.standard()), chemistry = Set(bank.syllabus.topics.filter { $0.categoryID.hasPrefix("5") }.map(\.id))
        let mistake = try #require(bank.worked.filter { chemistry.contains($0.topicID) }.max { length($0) < length($1) }), content = mistake.question.content
        let app = try await launch(shipped: [mistake])
        #expect(app.notebook.save(NoteDraft(sentence: "I mix these up.", point: .init(topicID: mistake.topicID, subtopic: content.subtopic, ideaID: mistake.ideaID))))
        let steps = mistake.steps.enumerated().map { "Step \($0 + 1). \($1)" }
        var page = try controls(app, mistake.id, width)
        expect(page, steps, width)
        #expect(!page.contains { $0.label == "See what went wrong" })
        let exercise = try #require(app.shelf.exercise)
        exercise.pick(mistake.wrongStep)
        page = try controls(app, mistake.id, width)
        expect(page, steps + ["See what went wrong"], width)
        #expect(page.contains { $0.label == "Your explanation, optional" && $0.frame.height >= 44 })
        exercise.write("The change is the wrong way round.")
        exercise.compare()
        expect(try controls(app, mistake.id, width), ["Try a new question"], width)
        exercise.askQuestion()
        expect(try controls(app, mistake.id, width), content.options.map(\.text) + ["Check"], width)
        exercise.run.pick(content.keyID)
        exercise.run.check()
        expect(try controls(app, mistake.id, width), ["Looks wrong"], width)
        exercise.finish()
        expect(try controls(app, mistake.id, width), ["Done", "Open notebook"], width)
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
