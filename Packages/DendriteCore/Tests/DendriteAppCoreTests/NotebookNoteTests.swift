import DendriteCore
import DendriteStoreSQLite
import Foundation
import Testing
@testable import DendriteAppCore

/// The notes the app makes itself, on real database files with made-up sums. The rules are tested in the package.
@MainActor final class NotebookNoteTests {
    let clock = StudyClock()
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)

    init() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: folder) }

    private typealias App = (study: StudyModel, models: ScreenModels, notebook: NotebookModel)

    /// Opening the same name again is a relaunch.
    private func launch(_ name: String = "live", _ starter: StarterBank? = nil) async throws -> App {
        let study = try StudyModel(
            store: SQLiteStudyStore(path: folder.appending(path: name + ".sqlite").path(percentEncoded: false)), deck: StudyModel.bundledDeck(), starter: starter ?? .demo(), factCards: CardLibrary.bundled(nil), now: { [clock] in clock.now })
        let models = ScreenModels(study: study, account: Harness().app())
        models.gaps.ideas = try StudyIdeas.demo(study) { "Thinks \($0) sums are larger" }
        await models.gaps.notebook.update()
        return (study, models, models.gaps.notebook)
    }

    /// Question 1 first. Wrong on 2, 3, 4 and 5 misses each idea twice.
    private func practice(_ app: App, _ answers: [Bool] = [true, false, false, false, false]) throws {
        let model = app.models.practice
        model.start("enzymes", .freestyle)
        for isRight in answers {
            let content = try #require(model.question).content
            model.answer(isRight ? content.keyID : content.options.first { $0.id != content.keyID }!.id)
            model.next()
        }
        #expect(model.finish())
        model.closeReport()
        clock.advance(minutes: 5)
    }

    private func ids(_ app: App) -> [String] { app.notebook.notes.open.map(\.id) }
    private func note(_ app: App, _ id: String) throws -> NotebookNote { try #require(app.notebook.notes.open.first { $0.id == id }) }
    private func rows(_ app: App) throws -> [String: TopicStrengthModel.Row] {
        let overview = try #require(app.models.strengths.overview)
        return Dictionary((overview.labeled.values.flatMap { $0 } + overview.unlabeled.flatMap(\.rows)).map { ($0.id, $0) }) { first, _ in first }
    }
    private func ways(_ app: App, _ id: String) throws -> [NotebookWays.Way] { app.models.ways.ways(try note(app, id), try rows(app)) }

    private func forget(_ app: App, days: Int = 3) throws -> String {
        let card = try #require(app.study.schedule?.topicCards("enzymes", .facts).first { $0.fact?.typedItem != nil })
        for day in 0..<days {
            if day > 0 { clock.advance(days: 1) }
            app.models.session.start(topicID: "enzymes", cards: [card])
            app.models.session.reveal()
            app.models.session.next()
        }
        clock.advance(minutes: 5)
        return card.id
    }

    // MARK: What she says about a guess

    @Test func aGuessIsNotedOnceSheSaysYes() async throws {
        let app = try await launch()
        #expect(app.notebook.notes.isEmpty)
        try practice(app)
        #expect(Set(ids(app)) == ["topic:enzymes", "idea:enzymes.odd", "idea:enzymes.even"])
        let guess = try note(app, "idea:enzymes.odd")
        #expect(guess.state == .maybe && guess.sentence == "You may think odd sums are larger." && guess.section == .bioBiochem)
        #expect(app.notebook.notebook.entries.isEmpty, "a guess is never saved")
        let labels = app.models.strengths.strengths?.standings
        app.notebook.confirm(guess)
        let entry = try #require(app.notebook.notebook.entries.first)
        #expect(entry.sentence == "You think odd sums are larger." && entry.point.ideaID == "enzymes.odd" && entry.author == .tutor && !ids(app).contains(guess.id) && ids(app).contains(entry.id))
        #expect(app.models.strengths.strengths?.standings == labels, "labels and counts stay")
        #expect(try await ids(launch()).contains(entry.id))
    }

    @Test func notMeIsRememberedAndCanBeUndone() async throws {
        var app = try await launch()
        try practice(app)
        let guess = try note(app, "idea:enzymes.odd"), labels = app.models.strengths.strengths?.standings
        app.notebook.remove(guess)
        #expect(!ids(app).contains(guess.id) && app.notebook.removal != nil && app.models.strengths.strengths?.standings == labels)
        app.notebook.undoRemoval()
        #expect(ids(app).contains(guess.id) && app.notebook.removal == nil)
        app.notebook.remove(guess)
        clock.advance(days: 9)
        app = try await launch()
        #expect(!ids(app).contains(guess.id), "also after a relaunch")
    }

    /// Deleting her own note on an idea doesn't bring the guess back.
    @Test func aDeletedMixUpTakesItsGuessAlong() async throws {
        let app = try await launch()
        try practice(app)
        app.notebook.confirm(try note(app, "idea:enzymes.odd"))
        let entry = try #require(app.notebook.notebook.entries.first)
        app.notebook.delete(entry)
        #expect(Set(ids(app)) == ["topic:enzymes", "idea:enzymes.even"])
        app.notebook.undoRemoval()
        #expect(app.notebook.notebook.entries == [entry] && !ids(app).contains("idea:enzymes.odd"))
    }

    /// The app before this only kept the question whose note she deleted. The guess on its idea has that question and another.
    @Test func aNoteDeletedBeforeTheUpdateStaysAway() async throws {
        var app = try await launch()
        try practice(app)
        let guess = try note(app, "idea:enzymes.odd"), item = try #require(guess.noticed?.itemIDs.first)
        #expect(guess.noticed?.itemIDs.count == 2)
        var old = MixUpNotebook()
        old.confirm("n", "I mix these up.", on: .init(topicID: "enzymes", ideaID: "enzymes.odd"), itemID: item, answer: nil, in: "s", at: clock.now)
        old.delete("n")
        try app.study.store.saveSetting(NotebookModel.key, JSONEncoder().encode(old))
        app = try await launch()
        #expect(app.notebook.notebook.deletedItemIDs == [item] && !ids(app).contains(guess.id) && !app.notebook.guesses.contains { $0.id == guess.id })
        #expect(ids(app).contains("idea:enzymes.even"), "the other idea stays")
        app = try await launch()
        #expect(!ids(app).contains(guess.id))
    }

    @Test func aCorrectedClockBringsNothingBack() async throws {
        clock.advance(days: 20)
        var app = try await launch()
        try practice(app)
        for id in ids(app) { app.notebook.remove(try note(app, id)) }
        #expect(ids(app).isEmpty)
        clock.advance(days: -15)
        app = try await launch()
        app.notebook.refresh()
        #expect(ids(app).isEmpty)
        clock.advance(days: 1)
        app = try await launch()
        #expect(ids(app).isEmpty)
    }

    /// Yes in a session, Delete, Undo, and then "Not quite" in that session.
    @Test func undoneAYesCanStillBeTakenBack() async throws {
        let app = try await launch()
        try practice(app)
        let question = try #require(app.models.practice.bank.record.uses.last), item = MissedItem(id: question.questionID, isCard: false, prompt: "P", explanation: "E")
        app.notebook.confirmed("You add the wrong pair.", on: item, topicID: "enzymes", in: "s")
        let entry = try #require(app.notebook.confirmed(in: "s"))
        app.notebook.delete(entry)
        app.notebook.undoRemoval()
        #expect(app.notebook.confirmed(in: "s")?.id == entry.id)
        app.notebook.takeBack(in: "s")
        #expect(app.notebook.notebook.entries.isEmpty)
        // Taken back first, there is nothing to put back.
        app.notebook.confirmed("You add the wrong pair.", on: item, topicID: "enzymes", in: "s2")
        app.notebook.delete(try #require(app.notebook.confirmed(in: "s2")))
        app.notebook.takeBack(in: "s2")
        #expect(app.notebook.removal == nil)
    }

    @Test func herWordsReplaceTheApps() async throws {
        let app = try await launch()
        try practice(app)
        var draft = app.notebook.draft(changing: try note(app, "topic:enzymes"))
        draft.sentence = "I rush these."
        #expect(draft.point == nil && app.notebook.save(draft))
        #expect(try await note(launch(), "topic:enzymes").sentence == "I rush these.")
        draft = app.notebook.draft(changing: try note(app, "idea:enzymes.odd"))
        #expect(draft.sentence == "You think odd sums are larger.")
        draft.sentence = "I think odd ones are larger."
        #expect(app.notebook.save(draft) && !ids(app).contains("idea:enzymes.odd") && app.notebook.notebook.entries.map(\.author) == [.student])
    }

    // MARK: Ways

    @Test func aWeakTopicKeepsEveryWayItHad() async throws {
        let app = try await launch()
        try practice(app)
        let titles = try ways(app, "topic:enzymes").map(\.title)
        #expect(titles.first == "Take the lesson" && titles.contains("Work on it") && titles.contains("Practice questions"))
        let navigation = Navigation()
        func follow(_ title: String) throws { app.models.ways.follow(try #require(try ways(app, "topic:enzymes").first { $0.title == title }), navigation) }
        try follow("Work on it")
        #expect(navigation.screen == .gapStart("enzymes"))
        try follow("Practice questions")
        #expect(navigation.screen == .practice)
        // Another session holds the questions up, and the lesson still works.
        app.models.practice.start("transcription", .five)
        let blocked = try ways(app, "topic:enzymes")
        #expect(blocked.first { $0.title == "Practice questions" }?.isBlocked == true && blocked.first?.isBlocked == false)
    }

    @Test func aMixUpCanBeTriedOnceItIsDue() async throws {
        let app = try await launch()
        try practice(app)
        app.notebook.confirm(try note(app, "idea:enzymes.odd"))
        let id = try #require(app.notebook.notebook.entries.first?.id)
        #expect(try ways(app, id).first?.title == "Take the lesson", "too soon")
        clock.advance(days: 3)
        #expect(ids(app).first == id)
        #expect(try ways(app, id).first?.title == "Try a new question")
        // Without having been chosen for today.
        app.notebook.start(id)
        #expect(app.notebook.comeback?.entryID == id && app.notebook.comeback?.isSamePoint == true)
    }

    @Test func aForgottenCardIsRecalled() async throws {
        let app = try await launch(), card = try forget(app), id = "cards:enzymes", navigation = Navigation()
        #expect(app.notebook.prompts(try note(app, id)).count == 1)
        let way = try #require(try ways(app, id).first)
        #expect(way.title == "Recall that card")
        app.models.ways.follow(way, navigation)
        #expect(navigation.screen == .session && app.models.session.round.cards == [card])
    }

    /// "I know this already" takes a card out of the note, and the note away with the last one.
    @Test func aCardSheKnowsIsNotOffered() async throws {
        let app = try await launch(), card = try forget(app)
        #expect(ids(app).contains("cards:enzymes"))
        #expect(app.study.setMark(.known, card, true))
        #expect(!ids(app).contains("cards:enzymes"))
    }

    @Test func aTimedSectionIsOfferedOnlyIfOneIsLeft() async throws {
        let app = try await launch(), exam = LoggedExam(id: "e", name: "Made-up exam", day: clock.now.localDay)
        for id in ["a", "b"] { try app.study.store.saveMistake(ExamMistake(id: id, examID: exam.id, section: .cars, topicID: nil, reason: .ranOutOfTime, logged: clock.now), on: exam) }
        var few = try StarterBank.demo(), many = try StarterBank.fullDemo()
        few.addShippedPassages()
        many.passages = few.passages
        few.passages = Array(few.passages.prefix(1))
        for (starter, isLeft) in [(few, false), (many, true)] {
            let again = try await launch("live", starter), timed = again.models.timed
            #expect(timed.isOffered && timed.sectionsLeft().isEmpty != isLeft)
            #expect(try ways(again, "exam:ran_out_of_time").contains { $0.title == "Do a timed section" } == isLeft)
        }
    }

    @Test func aLowAreaAsksAQuestionOnEachOfItsTopics() async throws {
        let app = try await launch()
        let exam = LoggedExam(id: "e", name: "Made-up exam", day: clock.now.localDay)
        #expect(app.models.exams.reports.save(ExamReport(exam: exam, printed: .init(name: nil, day: nil), imported: exam.day, counts: [.area(1): .init(right: 3, total: 20), .area(6): .init(right: 18, total: 20)]), ExamResult(exam: exam), with: app.models.exams.scores))
        let way = try #require(try ways(app, "area:1").first), area = try note(app, "area:1"), navigation = Navigation()
        #expect(area.topicID == nil && area.section == .bioBiochem && app.notebook.why(area)[0].contains("3 of 20 right here on Made-up exam"))
        app.models.ways.follow(way, navigation)
        let session = try #require(app.models.practice.session), topics = app.models.practice.bank.uses(in: session.id).compactMap { app.models.practice.bank.question($0.questionID)?.topicID }
        #expect(navigation.screen == .practice && session.isCheckUp && !topics.isEmpty && Set(topics).count == topics.count)
    }

    // MARK: The list

    @Test func kindsTakeTurnsAndFiltersGoBySection() async throws {
        let app = try await launch()
        _ = try forget(app)
        try practice(app)
        #expect(ids(app).prefix(3).map { $0.prefix { $0 != ":" } } == ["topic", "idea", "cards"])
        let notes = app.notebook.notes
        #expect(notes.in(.bioBiochem).open.count == notes.open.count && notes.in(.chemPhys).isEmpty && notes.in(.exams).isEmpty)
        #expect(app.notebook.onMap(notes, .bioBiochem).count == notes.open.count && app.notebook.note(on: "enzymes")?.id == "topic:enzymes" && app.notebook.note(on: "circuits") == nil)
    }

    // MARK: Today

    @Test func oneSuggestionADay() async throws {
        var app = try await launch()
        try practice(app)
        #expect(app.notebook.chooseToday())
        let first = try #require(app.notebook.suggestion?.note)
        #expect(first.state == .maybe && app.notebook.suggestion?.isDone == false)
        app = try await launch()
        #expect(app.notebook.chooseToday() && app.notebook.suggestion?.note?.id == first.id, "the same all day")
        app.notebook.confirm(first)
        #expect(app.notebook.suggestion?.isDone == true)
        clock.advance(days: 1)
        #expect(app.notebook.chooseToday() && app.notebook.suggestion?.note?.id != first.id)
        app.notebook.remove(try #require(app.notebook.suggestion?.note))
        #expect(app.notebook.suggestion == nil && !app.notebook.chooseToday(), "nothing else that day")
        // A note of hers that is due goes first.
        clock.advance(days: 3)
        #expect(app.notebook.chooseToday() && app.notebook.today != nil && app.notebook.suggestion == nil)
    }

    /// Six, each recalled the day before, so that today's answers sort them out.
    @Test func recallingTodaysCardsIsEnough() async throws {
        let app = try await launch(), session = app.models.session
        let cards = Array(try #require(app.study.schedule).topicCards("enzymes", .facts).filter { $0.fact?.typedItem != nil }.prefix(6))
        try #require(cards.count == 6)
        func recall(_ cards: [RecallCard], isRight: Bool) {
            session.start(topicID: "enzymes", cards: cards)
            for card in cards {
                if isRight { session.text = card.fact!.typedItem!.acceptedAnswers[0]; session.check() } else { session.reveal() }
                session.next()
            }
        }
        for _ in 0..<3 { recall(cards, isRight: false); clock.advance(days: 1) }
        recall(cards, isRight: true)
        clock.advance(days: 1)
        #expect(app.notebook.chooseToday())
        let today = try #require(app.notebook.suggestion)
        try #require(today.note?.id == "cards:enzymes" && today.cards.count == 5)
        recall(today.cards.compactMap { app.study.schedule?.card($0) }, isRight: true)
        #expect(app.notebook.suggestion?.isDone == true && app.notebook.suggestion?.cards == today.cards)
        let again = try await launch()
        #expect(again.notebook.suggestion?.isDone == true)
    }

    /// Their answers are in the study history, apart from those of the other cards.
    @Test func recallingTodaysStructuresIsEnough() async throws {
        let app = try await launch(), topic = AminoAcidDeck.topicID, questions = try #require(app.study.deck.questions[.structure]).prefix(5)
        func recall(isRight: Bool) { for question in questions { app.study.record(question.item.grade(isRight ? .answer(question.item.acceptedAnswers[0]) : .reveal), topicID: topic) } }
        for _ in 0..<3 { recall(isRight: false); clock.advance(days: 1) }
        #expect(app.notebook.chooseToday())
        let today = try #require(app.notebook.suggestion)
        try #require(today.note?.id == "cards:\(topic)" && today.cards.count == 5 && !today.isDone)
        recall(isRight: true)
        #expect(app.notebook.suggestion?.isDone == true)
    }

    /// "Looks wrong" on a card of today's. Recall passes over it, so it isn't waited for.
    @Test func aCardShePutAwayIsNotWaitedFor() async throws {
        let app = try await launch(), session = app.models.session
        let cards = Array(try #require(app.study.schedule).topicCards("enzymes", .facts).filter { $0.fact?.typedItem != nil }.prefix(2))
        for _ in 0..<3 {
            session.start(topicID: "enzymes", cards: cards)
            for _ in cards { session.reveal(); session.next() }
            clock.advance(days: 1)
        }
        // A guess would go first.
        app.notebook.remove(try note(app, "idea:enzymes.other"))
        #expect(app.notebook.chooseToday())
        #expect(Set(try #require(app.notebook.suggestion).cards) == Set(cards.map(\.id)))
        #expect(app.study.setMark(.flagged, cards[0].id, true))
        #expect(app.notebook.suggestion?.isDone == false && app.notebook.suggestion?.cards == [cards[1].id])
        session.start(topicID: "enzymes", cards: [cards[1]])
        session.reveal()
        session.next()
        #expect(app.notebook.suggestion?.isDone == true)
        // With none left there is no note either, and it is still done.
        #expect(app.study.setMark(.flagged, cards[1].id, true))
        #expect(app.notebook.suggestion?.isDone == true && app.notebook.suggestion?.note == nil)
    }

    /// "Not today" on a note of hers holds for the whole day, also when the week is made again.
    @Test func notTodayIsForTheAppsOwnNotesToo() async throws {
        let app = try await launch()
        try practice(app)
        app.notebook.confirm(try note(app, "idea:enzymes.odd"))
        clock.advance(days: 3)
        #expect(app.notebook.chooseToday() && app.notebook.today != nil)
        app.notebook.notToday()
        #expect(!app.notebook.chooseToday() && app.notebook.suggestion == nil)
        let again = try await launch()
        #expect(!again.notebook.chooseToday())
        clock.advance(days: 1)
        #expect(app.notebook.chooseToday())
    }

    @Test func yourWeekShowsIt() async throws {
        var app = try await launch()
        try practice(app)
        clock.advance(days: 1)
        app = try await launch()
        await app.models.week.update()
        #expect(app.models.week.plan?.days.first?.note == 60 && app.models.week.note == nil && app.models.week.suggestion?.note?.state == .maybe)
        app.notebook.noSuggestionToday()
        #expect(!app.models.week.hasNote)
        #expect(!app.notebook.chooseToday() && app.notebook.suggestion == nil, "nor does it choose again that day")
    }

    // MARK: Keeping it

    private func export(_ app: App) async throws -> URL {
        let model = BackupModel(study: app.study, folder: folder.appending(path: UUID().uuidString)), saved = folder.appending(path: UUID().uuidString)
        await model.prepare()
        try FileManager.default.copyItem(at: #require(model.document).url, to: saved)
        return saved
    }
    private func restore(_ file: URL, _ app: App) async throws {
        let model = BackupModel(study: app.study, folder: folder.appending(path: UUID().uuidString))
        await model.open(.success(file))
        model.restore()
        #expect(model.pending == nil && model.notice == nil)
    }

    /// As the first notebook saved it, by hand: nothing here may be lost.
    @Test func theFirstNotebookOpensAndStaysReadable() async throws {
        let old = #"{"version":1,"entries":[{"id":"n","point":{"topicID":"enzymes","subtopic":"Even sums"},"sentence":"I mix up the sums.","author":"student","source":"student","made":{"at":1798650000000,"zone":"America/New_York","day":"2026-12-30"},"opened":{"at":1798650000000,"zone":"America/New_York","day":"2026-12-30"},"state":"open","tries":[]}],"deletedItemIDs":["q"]}"#
        var app = try await launch()
        try app.study.store.saveSetting(NotebookModel.key, Data(old.utf8))
        app = try await launch()
        #expect(!app.notebook.isUnreadable && ids(app) == ["n"] && app.notebook.notebook.deletedItemIDs == ["q"])
        try practice(app)
        app.notebook.remove(try note(app, "topic:enzymes"))
        // What she decided is apart, so the first notebook still reads its own setting: same version, and no key it doesn't know.
        let (notes, choices) = (try app.study.store.setting(NotebookModel.key), try app.study.store.setting(NotebookModel.choicesKey))
        #expect(notes == Data(old.utf8) && choices != nil)
    }

    @Test func aBackupCarriesWhatSheDecided() async throws {
        let app = try await launch()
        let before = try await export(app)
        try practice(app)
        app.notebook.confirm(try note(app, "idea:enzymes.odd"))
        app.notebook.remove(try note(app, "topic:enzymes"))
        let with = try await export(app), expected = ids(app)
        try await restore(with, try await launch("other"))
        #expect(try await ids(launch("other")) == expected && !expected.contains("topic:enzymes"))
        // One from before the notebook has neither setting.
        try await restore(before, app)
        let after = try await launch()
        #expect(after.notebook.notes.isEmpty && after.notebook.choices == NotebookChoices() && !after.notebook.isUnreadable)
    }

    @Test func damagedOrNewerChoicesAreNeverOverwritten() async throws {
        let app = try await launch(), store = app.study.store
        try practice(app)
        app.notebook.confirm(try note(app, "idea:enzymes.odd"))
        app.notebook.remove(try note(app, "topic:enzymes"))
        let good = try #require(try store.setting(NotebookModel.choicesKey)), notes = try store.setting(NotebookModel.key)
        for bad in [Data("no".utf8), Data(String(decoding: good, as: UTF8.self).replacing("\"version\":1", with: "\"version\":2").utf8)] {
            try store.saveSetting(NotebookModel.choicesKey, bad)
            let again = try await launch()
            #expect(again.notebook.isUnreadable && again.notebook.notes.open.isEmpty == false && !again.notebook.save(NoteDraft(sentence: "New", point: .init(topicID: "enzymes"))))
            #expect(try store.setting(NotebookModel.choicesKey) == bad)
            again.notebook.startOver()
            #expect(!again.notebook.isUnreadable && again.notebook.notebook.entries.count == 1, "her own notes could be read")
            let (left, reset) = (try store.setting(NotebookModel.key), try store.setting(NotebookModel.choicesKey))
            #expect(left == notes && reset == nil)
            let kept = try (1...9).map { try store.setting(NotebookModel.keptKey($0, NotebookModel.choicesKey)) }
            #expect(kept.contains(bad))
        }
    }

    @Test func aFailedSaveChangesNothing() async throws {
        let store = FailingStore(), study = try StudyModel(store: store, deck: StudyModel.bundledDeck(), starter: .demo(), factCards: CardLibrary.bundled(nil), now: { [clock] in clock.now })
        let models = ScreenModels(study: study, account: Harness().app())
        models.gaps.ideas = try StudyIdeas.demo(study)
        await models.gaps.notebook.update()
        let app: App = (study, models, models.gaps.notebook)
        try practice(app)
        let before = ids(app)
        store.failsToSaveSettings = true
        app.notebook.remove(try note(app, "topic:enzymes"))
        #expect(ids(app) == before && app.notebook.removal == nil && study.saveFailed)
    }

    @Test func aSharedFileHasNothingOfIt() async throws {
        let app = try await launch()
        try practice(app)
        app.notebook.confirm(try note(app, "idea:enzymes.odd"))
        var draft = app.notebook.draft(changing: try note(app, "topic:enzymes"))
        draft.sentence = "zzmarker"
        #expect(app.notebook.save(draft))
        let share = ProgressShare(study: app.study, sessions: app.models.practice, plan: app.models.plan, exams: app.models.exams, folder: folder)
        await share.load()
        await share.prepare()
        let files = try #require(share.files)
        for file in [files.summary, files.data] {
            let text = try String(contentsOf: file, encoding: .utf8)
            for mark in ["zzmarker", "sums are larger", "notebook", "You may think"] { #expect(!text.contains(mark), "\(mark)") }
        }
    }

    // MARK: Around the app

    @Test func itIsPartOfProgressAndHasHerTutorsName() async throws {
        let app = try await launch(), navigation = Navigation()
        #expect(app.notebook.title == "Sage’s notebook")
        app.study.update { $0.rename("Ivy") }
        navigation.notebookTitle = app.notebook.title
        navigation.openWeek()
        navigation.openNotebook("n")
        #expect(navigation.destination == .progress && navigation.screen == .notebook("n") && navigation.backTitle == "Your week")
        navigation.openComeback("n")
        #expect(navigation.backTitle == "Ivy’s notebook" && navigation.destination == .progress)
        navigation.openNotebook("n")
        #expect(navigation.screen == .notebook("n") && navigation.backTitle == "Your week", "never two of them")
        let feature = try #require(WhatsNew.tutorMemory.items.first)
        #expect(feature.title(app.notebook.title) == "Ivy’s notebook" && TutorSharingWords.rows(app.notebook.title)[0].title == "From Ivy’s notebook")
    }
}
