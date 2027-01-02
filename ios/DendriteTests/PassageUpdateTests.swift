import DendriteCore
import DendriteStoreSQLite
import Foundation
import Testing
@testable import Dendrite

/// What an update does to her record when it replaces passage questions. Made-up passages on "enzymes", where the key is always b.
@MainActor final class PassageUpdateTests {
    private let clock = StudyClock()
    private let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    private static let base = try! StarterBank.fullDemo()

    init() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: folder) }

    /// The questions that version has, by their numbers and in order.
    private func starter(_ passages: [(name: String, numbers: [Int])]) throws -> StarterBank {
        let files = try passages.map { name, numbers in
            let questions: [[String: Any]] = numbers.map { n in
                ["id": "bb.p.\(name).q\(n)", "topic": name == "mixed" && n > 5 ? "protein_structure" : "enzymes", "subtopic": "Adding", "needs_passage": true, "prompt": "In \(name), what is 10 + \(n)?",
                 "options": ["a": "\(n + 9)", "b": "\(n + 10)", "c": "\(n + 11)", "d": "\(n + 12)"], "key": "b", "hint": "Count up.", "explanation": "Made up.", "sources": ["s"]]
            }
            return try JSONSerialization.data(withJSONObject: [
                "schema_version": 1, "content_status": "source-checked", "id": "bb.p.\(name)", "section": "BB", "title": "Made-up \(name)", "data": "invented",
                "sources": [["id": "s", "title": "Made up", "url": "https://openstax.org/books/made-up/pages/1"]], "blocks": [["kind": "text", "text": "Made up for a test."]], "questions": questions,
            ] as [String: Any])
        }
        var starter = Self.base
        starter.passages = try Passages(syllabus: starter.syllabus, files: files).passages
        starter.released = Dictionary(uniqueKeysWithValues: passages.flatMap { name, _ in (1...5).map { ("bb.p.\(name).q\($0)", ReleasedQuestion(topic: "enzymes", key: "b")) } })
        return starter
    }

    /// Opening the same file again is a relaunch, here with other passages.
    private func launch(_ passages: [(name: String, numbers: [Int])], _ name: String = "live") throws -> ScreenModels {
        let store = try SQLiteStudyStore(path: folder.appending(path: name + ".sqlite").path(percentEncoded: false))
        return ScreenModels(study: try StudyModel(store: store, deck: StudyModel.bundledDeck(), starter: starter(passages), now: { [clock] in clock.now }), account: Harness().app())
    }

    private func numbers(_ ids: [String]) -> [Int] { ids.compactMap { Int($0.split(separator: "q").last ?? "") } }

    /// Answers the one on screen and goes on.
    private func answer(_ model: PassageModel, right: Bool = true) {
        model.pick(right ? "b" : "c")
        model.check()
        model.next()
    }
    private func shared(_ models: ScreenModels) throws -> SharedProgress {
        SharedProgress(try #require(ShareRecords(study: models.practice.study, sessions: models.practice, plan: models.plan, exams: models.exams)))
    }
    private func enzymes(_ models: ScreenModels) throws -> Tally { try #require(models.strengths.strengths?.standings.first { $0.id == "enzymes" }).questions }

    private let old = [("sums", [1, 2, 3, 4, 5])], new = [("sums", [6, 2, 7, 4, 5])]

    // MARK: Passages

    @Test func anOpenPassageGoesOnWithoutItsWithdrawnQuestions() throws {
        var models = try launch(old)
        models.passages.start()
        answer(models.passages, right: false)
        answer(models.passages)
        #expect(try numbers([#require(models.passages.question).id]) == [3])
        let before = try models.practice.study.store.passages()

        models = try launch(new)
        let model = models.passages
        #expect(try model.screen == .question && numbers(model.questions.map(\.id)) == [2, 4, 5] && numbers([#require(model.question).id]) == [4] && model.number == 2)
        answer(model, right: false)
        answer(model)
        #expect(model.screen == .results && model.score == Tally(correct: 2, total: 3) && model.withdrawn.count == 2 && model.comingBack?.count == 1)
        let record = try models.practice.study.store.passages()
        #expect(record.uses.count == 5 && record.uses.first { $0.questionID == "bb.p.sums.q1" } == before.uses.first { $0.questionID == "bb.p.sums.q1" }, "her answer stays as it was")
        #expect(try enzymes(models) == Tally(correct: 2, total: 3) && shared(models).answers.count == 3 && shared(models).features.passagesOpened == 1)
        clock.advance(days: 1)
        models.practice.refresh()
        #expect(numbers(models.practice.bank.reviews(at: clock.now).map(\.question.id)) == [4], "the miss on the withdrawn one isn't asked again")
    }

    @Test func aPassageWhoseAnswersAreAllWithdrawnSaysSo() throws {
        var models = try launch(old)
        models.passages.start()
        answer(models.passages)
        models = try launch([("sums", [6, 2, 3, 4, 5])])
        models.passages.finish()
        #expect(models.passages.screen == .choosing && models.passages.notice?.text.hasPrefix("Every question you answered is hidden or no longer in the app") == true)
        #expect(try models.practice.study.store.passages().uses.first?.optionID == "b")
    }

    @Test func aPassageWithNothingLeftDoesNotBlockAnother() throws {
        var models = try launch(old)
        models.passages.start()
        answer(models.passages)
        models = try launch([("sums", [6, 7, 8, 9])])
        #expect(models.passages.screen == .choosing && models.passages.openPassage == nil)
        models.passages.start()
        #expect(numbers(models.passages.questions.map(\.id)) == [6, 7, 8, 9])
        #expect(try launch([("sums", [6, 7, 8, 9])]).passages.screen == .question)
    }

    /// Unused passages first, then only the new questions of a used one, then repeats.
    @Test func newQuestionsInAUsedPassageAreAskedAlone() throws {
        let other = ("other", [1, 2, 3, 4])
        var models = try launch(old)
        models.passages.start()
        for _ in 1...5 { answer(models.passages) }
        let filter = PassageModel.Filter(section: "BB", topicID: "enzymes")
        #expect(models.passages.offer(filter)?.isRepeat == true && models.passages.addedCount(filter) == 0)

        models = try launch(new + [other])
        var model = models.passages
        #expect(model.unusedCount(filter) == 1 && model.addedCount(filter) == 2 && model.offer(filter)?.passage.id == "bb.p.other")
        model.start()
        for _ in 1...4 { answer(model) }
        model.closeResults()
        let offer = try #require(model.offer(filter))
        #expect(!offer.isRepeat && offer.passage.id == "bb.p.sums" && numbers(offer.added.map(\.id)) == [6, 7] && model.summary == "2 new questions in passages you’ve used")
        #expect(model.topics(in: "BB").map(\.added) == [2])
        model.start()
        answer(model)
        model = try launch(new + [other]).passages
        #expect(numbers(model.questions.map(\.id)) == [6, 7] && model.number == 2, "also after a relaunch")
        answer(model)
        #expect(model.screen == .results && model.score == Tally(correct: 2, total: 2) && model.withdrawn.isEmpty)
        model.closeResults()
        #expect(model.addedCount(.init()) == 0 && model.offer(.init())?.isRepeat == true)
    }

    @Test func aRepeatForOneTopicLeavesTheNewQuestionsOfAnother() throws {
        var models = try launch([("mixed", [1, 2, 3, 4, 5])])
        models.passages.start()
        for _ in 1...5 { answer(models.passages) }
        models = try launch([("mixed", [1, 6, 3, 7, 5])])
        let model = models.passages
        model.filter = .init(section: "BB", topicID: "enzymes")
        #expect(model.offer(model.filter)?.isRepeat == true)
        model.start()
        #expect(numbers(model.questions.map(\.id)) == [1, 3, 5])
        model.finish()
        model.filter = .init(section: "BB", topicID: "protein_structure")
        #expect(numbers(try #require(model.offer(model.filter)).added.map(\.id)) == [6, 7], "still new")
        model.start()
        for _ in 1...2 { answer(model) }
        model.closeResults()
        #expect(model.offer(model.filter)?.isRepeat == true)
        model.start()
        #expect(model.questions.count == 5, "once met, they are repeated with the rest")
    }

    // MARK: Hidden, due and backed up

    @Test func aHiddenQuestionThatIsWithdrawnStaysOutAndItsReplacementShows() throws {
        var models = try launch(old)
        models.passages.start()
        models.passages.hide("bb.p.sums.q1")
        models.passages.finish()
        models = try launch(new)
        let flags = try models.practice.study.store.passages().flags
        #expect(models.practice.bank.hidden.isEmpty && flags.keys.sorted() == ["bb.p.sums.q1"])
        models.passages.start()
        #expect(numbers(models.passages.questions.map(\.id)) == [6, 7])
        models.passages.finish()
        #expect(try numbers(launch(old).practice.bank.hidden.map(\.id)) == [1], "an older version still has it")
    }

    @Test(arguments: [false, true]) func aStudySessionGoesOnWithoutAWithdrawnMiss(_ hasAnother: Bool) throws {
        var models = try launch(old)
        models.passages.start()
        answer(models.passages, right: false)
        answer(models.passages, right: !hasAnother)
        models.passages.finish()
        clock.advance(days: 1)
        models.practice.refresh()
        models.practice.startReview()
        #expect(try numbers([#require(models.practice.question).id]) == [1])

        models = try launch(new)
        let practice = models.practice
        if hasAnother {
            #expect(try numbers([#require(practice.question).id]) == [2] && practice.passage?.id == "bb.p.sums" && practice.number == 1)
            practice.answer("b")
        } else {
            #expect(practice.question == nil && practice.dueCount == 0)
        }
        practice.finish()
        #expect(practice.session == nil || practice.report?.items.count == 1)
    }

    @Test func aReportSaysHowManyAnswersAreLeftOut() throws {
        var models = try launch(old)
        models.passages.start()
        for _ in 1...5 { answer(models.passages, right: false) }
        clock.advance(days: 1)
        models.practice.refresh()
        models.practice.startReview()
        for _ in 1...4 { models.practice.answer("b"); models.practice.next() }
        models.practice.hide("bb.p.sums.q2")
        #expect(models.practice.report?.withdrawn == 0, "a hidden one is still in the app")
        models = try launch(new)
        models.practice.finish()
        let report = try #require(models.practice.report)
        #expect(numbers(report.items.map(\.question.id)) == [4] && report.withdrawn == 2)
    }

    @Test func aBackupFromBeforeTheUpdateKeepsEverything() async throws {
        let before = try launch(old, "old")
        before.passages.start()
        answer(before.passages, right: false)
        answer(before.passages)
        let file = folder.appending(path: "file.dendritebackup"), saved = try before.practice.study.store.passages()
        try (before.practice.study.store as! SQLiteStudyStore).writeBackup(to: file)
        let study = try launch(new, "new").practice.study, backup = BackupModel(study: study, folder: folder.appending(path: "work"))
        await backup.open(.success(file))
        backup.restore()
        let restored = try study.store.passages()
        #expect(backup.notice == nil && backup.unreadable == 0 && restored == saved)
        let model = PassageModel(practice: PracticeModel(study: study))
        #expect(model.screen == .question && numbers(model.questions.map(\.id)) == [2, 4, 5] && model.practice.bank.reviews(at: clock.now).isEmpty)
    }

    // MARK: Goals

    @Test func aRightAnswerKeepsCountingForGoals() throws {
        var models = try launch(old)
        models.passages.start()
        for index in 1...5 { answer(models.passages, right: index > 2) }
        clock.advance(days: 1)
        models = try launch(old)
        let since = clock.now.millisecondsSince1970, day = clock.now.localDay.adding(days: 5)
        func goal(_ place: GoalPlace, _ items: [String], _ needed: Int) -> PrepGoal {
            PrepGoal(title: "Made up", check: .init(since: since, items: items, needed: needed, allowsHelp: false, place: place.rawValue))
        }
        let missed = goal(.missedQuestions, ["bb.p.sums.q1", "bb.p.sums.q2"], 2)
        clock.advance(minutes: 1)
        models.practice.startReview()
        models.practice.answer("b")
        #expect(try numbers([#require(models.practice.question).id]) == [1] && models.practice.study.progress(of: missed, before: day).done == 1)
        models = try launch(new)
        #expect(models.practice.study.progress(of: missed, before: day) == .init(done: 1, needed: 2), "and the other can still be answered")

        // For a topic, only questions that were new when the goal was made.
        let topic = goal(.topic("enzymes"), [], 3)
        #expect(models.practice.study.progress(of: topic, before: day).done == 0, "q1 was used before")
        models.passages.start()
        answer(models.passages)
        #expect(models.practice.study.progress(of: topic, before: day).done == 1)
        // The next release, which knows q6 as released, replaces it too.
        var later = try starter([("sums", [8, 2, 7, 4, 5])])
        later.released["bb.p.sums.q6"] = .init(topic: "enzymes", key: "b")
        let study = try StudyModel(store: models.practice.study.store, deck: StudyModel.bundledDeck(), starter: later, now: { [clock] in clock.now })
        #expect(study.progress(of: topic, before: day).done == 1)
    }

    // MARK: Timed sections

    private func begin(_ models: ScreenModels) {
        models.timed.appeared()
        models.timed.choose(.bioBiochem)
        models.timed.length = .half
        models.timed.start()
    }
    private let five = ["a", "b", "c", "d", "e"].map { ($0, [1, 2, 3, 4, 5]) }
    private let fiveNew = ["a", "b", "c", "d", "e"].map { ($0, [6, 2, 3, 4, 5]) }

    @Test func anOpenTimedSectionGoesOnAndEndsWithAnHonestCount() throws {
        var models = try launch(five)
        begin(models)
        #expect(models.timed.screen == .running && models.timed.items.count == 30)
        // On a question that will be gone, with a right answer and a flag.
        let gone = try #require(models.timed.items.first { $0.id.hasSuffix(".q1") })
        models.timed.go(to: gone)
        models.timed.pick("b")
        models.timed.toggleFlag()
        let kept = try #require(models.timed.items.first { $0.id.hasSuffix(".q2") })
        models.timed.go(to: kept)
        models.timed.pick("c")
        models.timed.go(to: gone)

        models = try launch(fiveNew)
        let timed = models.timed
        #expect(timed.screen == .running && timed.items.count == 25 && timed.items.map(\.number) == Array(1...25) && !timed.items.contains { $0.id.hasSuffix(".q6") || $0.id.hasSuffix(".q1") })
        #expect(timed.item != nil && timed.unanswered.count == 24 && timed.flagged.isEmpty && timed.neighbor(1) != nil)
        #expect(models.passages.addedCount(.init()) == 0, "nothing of its passages is offered meanwhile")
        timed.end()
        #expect(timed.screen == .results && timed.score == Tally(correct: 0, total: 25) && timed.withdrawn == 5 && timed.comingBack?.count == 1)
        let record = try models.practice.study.store.passages()
        #expect(record.uses.count == 30 && record.uses.first { $0.questionID == gone.id }?.optionID == "b" && record.marks.first { $0.questionID == gone.id }?.isFlagged == true)
        #expect(try enzymes(models).total == 1)
    }

    /// The time away was spent on the question that was open.
    @Test(arguments: [10, 200]) func theTimeAwayStaysWithAWithdrawnQuestion(_ minutes: Int) throws {
        let began = clock.uptime
        func section(_ models: ScreenModels) -> TimedSectionModel {
            TimedSectionModel(practice: models.practice) { [clock] in ClockReading(boot: "first", uptime: (clock.uptime - began) / .seconds(1), wall: clock.now.millisecondsSince1970) }
        }
        let before = section(try launch(five))
        before.appeared()
        before.choose(.bioBiochem)
        before.length = .half
        before.start()
        let gone = try #require(before.items.first { $0.id.hasSuffix(".q1") }), start = clock.date
        before.go(to: gone)
        clock.advance(minutes: 2)
        before.toggleFlag()
        clock.advance(minutes: minutes)
        let models = try launch(fiveNew), timed = section(models)
        // As its page appears.
        timed.tick()
        let isOver = minutes > 48
        #expect(timed.screen == (isOver ? .results : .running))
        if !isOver {
            clock.advance(minutes: 3)
            timed.end()
        } else {
            let ended = try #require(timed.session?.ended?.instant)
            #expect(abs(ended.timeIntervalSince(start) - 48 * 60) < 1 && timed.ranOutOfTime, "it ended when the time ran out")
        }
        let record = try models.practice.study.store.passages(), used = (isOver ? 48 : minutes + 5) * 60_000
        #expect(record.marks.first { $0.questionID == gone.id }?.milliseconds == (isOver ? 48 : minutes + 2) * 60_000)
        #expect(record.marks.reduce(0) { $0 + $1.milliseconds } == used && timed.session?.activeMilliseconds == used)
        #expect(timed.items.reduce(0) { $0 + timed.milliseconds($1) } == (isOver ? 0 : 3 * 60_000))
    }

    @Test func aFinishedTimedSectionLeavesThemOutOfItsResults() throws {
        var models = try launch(five)
        begin(models)
        for item in models.timed.items { models.timed.go(to: item); models.timed.pick(item.content.keyID) }
        models.timed.end()
        #expect(models.timed.score == Tally(correct: 30, total: 30) && models.timed.withdrawn == 0)
        models = try launch(fiveNew)
        models.timed.appeared()
        let past = try #require(models.timed.past.first), section = try #require(shared(models).timedSections.first)
        #expect(past.score == Tally(correct: 25, total: 25) && section.questionsRight == 25 && section.questions == 25)
        models.timed.open(past.session)
        #expect(models.timed.score == past.score && models.timed.withdrawn == 5)
        models.timed.closeResults()
        // She has read these passages, so no section takes them again, but she can practice what is new.
        #expect(models.timed.left(.bioBiochem, .half) == 0 && models.passages.addedCount(.init()) == 5)
        models.passages.start()
        #expect(numbers(models.passages.questions.map(\.id)) == [6])
    }

    /// Your week and the rest of Today read the same answers.
    @Test func yourWeekWorksAfterTheUpdate() async throws {
        var models = try launch(old)
        models.passages.start()
        for _ in 1...5 { answer(models.passages, right: false) }
        clock.advance(days: 1)
        models = try launch(new)
        await models.week.update()
        #expect(models.week.plan?.days.first?.questions == 3 && models.week.plan?.days.first?.passages == 1, "only what can still be asked")
    }

    /// Made before the update, on the same day.
    @Test func aPlanOfTheSameDayStopsCountingWithdrawnMisses() async throws {
        var models = try launch(five)
        for _ in 1...5 {
            models.passages.start()
            for _ in 1...5 { answer(models.passages, right: false) }
            models.passages.closeResults()
        }
        clock.advance(days: 1)
        models = try launch(five)
        await models.week.update()
        let day = try #require(models.week.plan?.days.first)
        #expect(day.questions == 25 && !models.week.questionsFit(day))
        models = try launch(["a", "b", "c", "d", "e"].map { ($0, [1, 6, 7, 8, 9]) })
        await models.week.update()
        #expect(models.week.plan?.days.first == day && models.week.dueQuestions == 5 && models.week.questionsFit(day))
        // Answering some leaves the rest of the day as it was.
        models = try launch(["a", "b", "c", "d", "e"].map { ($0, [1, 2, 3, 4, 6]) })
        #expect(!models.week.questionsFit(day), "20 questions and five passages are still too much")
        models.practice.startReview()
        for _ in 1...10 { models.practice.answer("b"); models.practice.next() }
        models.practice.finish()
        models.practice.closeReport()
        #expect(models.week.dueQuestions == 10 && !models.week.questionsFit(day))
    }
}
