import DendriteCore
import DendriteStoreSQLite
import Foundation
import SwiftUI
import Testing
import UIKit
@testable import Dendrite

/// Replies with a script, one entry per request, and with the demo's good reply once it is used up.
@MainActor final class GapTutor: TutorService {
    enum Reply { case text(String), fields([String: Any]), failure(any Error), hang }
    var script: [Reply] = []
    var signInID: String?
    /// Runs while a request is on its way.
    var during: () -> Void = {}
    private(set) var prompts: [ChatPrompt] = []
    var names: [String] { prompts.map { $0.format?.name ?? "" } }

    func reply(to chat: ChatPrompt, willSend: @escaping @MainActor () throws -> Void, onText: @escaping @MainActor (String) -> Void) async throws {
        try willSend()
        prompts.append(chat)
        during()
        let name = try #require(chat.format?.name)
        switch script.isEmpty ? .fields(MockProvider.goodGapReply(name)!) : script.removeFirst() {
        case .text(let text): onText(text)
        case .fields(let fields): onText(String(decoding: MockProvider.json(fields), as: UTF8.self))
        case .failure(let error): throw error
        case .hang: try await Task.sleep(for: .seconds(20))
        }
    }
}

/// Work on one weak topic, on real database files with made-up sums. "enzymes" has eight questions and a lesson.
@MainActor final class GapSessionTests {
    let clock = StudyClock()
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    private let tutor = GapTutor()

    init() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: folder) }

    private func store(_ name: String) throws -> SQLiteStudyStore { try SQLiteStudyStore(path: folder.appending(path: name + ".sqlite").path(percentEncoded: false)) }

    /// Opening the same name again is a relaunch.
    private func launch(_ name: String = "live", lessons: Bool = false, cards: Bool = false) async throws -> (study: StudyModel, models: ScreenModels, gaps: GapModel) {
        let study = try StudyModel(
            store: store(name), deck: StudyModel.bundledDeck(), starter: .demo(), factCards: cards || lessons ? CardLibrary.bundled(nil) : nil, now: { [clock] in clock.now })
        let models = ScreenModels(study: study, account: Harness().app())
        if lessons { await models.guided.load() }
        return (study, models, GapModel(study: study, practice: models.practice, strengths: models.strengths, guided: models.guided, service: tutor))
    }

    /// Until the request has left: the session looks at its material first.
    private func sent(_ count: Int) async { while tutor.prompts.count < count { await Task.yield() } }

    /// Typed core cards on enzymes, or on a topic under it.
    private func enzymeCards(_ study: StudyModel) throws -> [FactCard] {
        let library = try #require(study.factCards), under = Set(library.syllabus.topics.filter { $0.parentID == "enzymes" }.map(\.id)).union(["enzymes"])
        return library.cards.filter { $0.typedItem != nil && $0.isCore && under.contains($0.topicID) }
    }

    private func practice(_ models: ScreenModels, _ topic: String, _ answers: [Bool]) throws {
        models.practice.start(topic, .freestyle)
        for isRight in answers {
            let content = try #require(models.practice.question).content
            models.practice.answer(isRight ? content.keyID : content.options.first { $0.id != content.keyID }!.id)
            models.practice.next()
        }
        #expect(models.practice.finish())
        models.practice.closeReport()
    }

    private func log(_ topic: String, _ reason: MistakeReason, note: String = "", on day: String = "2026-12-20", file: String = "live") throws {
        try store(file).saveMistake(
            ExamMistake(id: UUID().uuidString, examID: "exam", section: .bioBiochem, topicID: topic, reason: reason, note: note, logged: clock.now),
            on: LoggedExam(id: "exam", name: "Secret exam name", day: LocalDay(day)!))
    }

    /// Weak on enzymes, with four missed and three never asked.
    private func weak(lessons: Bool = false) async throws -> (study: StudyModel, models: ScreenModels, gaps: GapModel) {
        let all = try await launch(lessons: lessons)
        try practice(all.models, "enzymes", [true, false, false, false, false])
        clock.advance(minutes: 5)
        return all
    }

    private func start(_ gaps: GapModel, _ way: GapSession.Way = .tutor) async throws -> GapSession {
        if way == .tutor { #expect(gaps.sharing.agree()) }
        #expect(gaps.start(try #require(gaps.material("enzymes")), way))
        let session = try #require(gaps.session)
        session.opened()
        await session.task?.value
        return session
    }

    /// Through the tutor's two steps.
    private func toQuestions(_ session: GapSession) async {
        session.answer("I guessed")
        await session.task?.value
        session.confirmGuess()
        await session.task?.value
        while session.place.step == .fix { session.nextIdea() }
    }

    private func titles(_ session: GapSession, canReach: Bool = true) -> [String] { session.stepKeys(canReach: canReach).map(\.title) }

    @Test func keysAnswerAndGoOn() async throws {
        let all = try await weak(), session = try await start(all.gaps), replies = try #require(session.place.opening).quickReplies
        #expect(titles(session) == (1...replies.count).map { "Reply \($0)" } && titles(session, canReach: false).isEmpty)
        session.stepKeys(canReach: true)[1].run()
        #expect(titles(session) == ["Cancel"])
        await session.task?.value
        #expect(session.place.said == replies[1] && titles(session) == ["Yes, that’s it"])
        session.stepKeys(canReach: true)[0].run()
        await session.task?.value
        #expect(session.place.step == .fix && titles(session).isEmpty, "skipping an idea has no key")
        session.draft = "It speeds it up"
        session.send()
        await session.task?.value
        for _ in 0..<5 where session.place.step == .fix { session.nextIdea() }
        let run = try #require(session.run), content = try #require(run.question).content
        var went = false
        func key(_ key: KeyEquivalent) -> KeyAction? { run.questionKeys { went = true }.first { $0.key == key } }
        #expect(key(.return) == nil && key(.space) == nil)
        key("b")?.run()
        #expect(run.picked == content.options[1].id && key(.space) == nil)
        key(.return)?.run()
        #expect(run.answer?.optionID == content.options[1].id && key("1") == nil && !went)
        key(.space)?.run()
        #expect(went)
    }

    @Test func noKeyTriesAgainOrStartsAgain() async throws {
        tutor.script = [.text("not a reply"), .text("not a reply")]
        let all = try await weak(), session = try await start(all.gaps)
        #expect(session.isStuck && titles(session).isEmpty)
        let count = tutor.prompts.count
        all.gaps.turnOffSharing()
        session.tryAgain()
        await session.task?.value
        #expect(session.place.sharing != nil && titles(session).isEmpty && tutor.prompts.count == count)
    }

    /// The page before a start shares nothing by key either.
    @Test func theStartPageHasNoKeysOfItsOwn() async throws {
        let all = try await weak(), navigation = Navigation(), keys = Keys(), window = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first.map(UIWindow.init))
        all.models.tour.finish()
        navigation.openGapStart("enzymes")
        window.rootViewController = UIHostingController(rootView: RootView(study: all.study, account: Harness().app(), navigation: navigation, models: all.models).environment(\.keys, keys))
        window.makeKeyAndVisible()
        for _ in 0..<60 where !keys.items.contains(where: { $0.title == "Back" }) {
            window.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(50))
        }
        #expect(keys.items.contains { $0.title == "Back" } && keys.items.allSatisfy { $0.modifiers == .command })
        window.isHidden = true
    }

    private func answer(_ session: GapSession, _ answers: [Bool]) throws {
        for isRight in answers {
            let run = try #require(session.run), content = try #require(run.question).content
            run.pick(isRight ? content.keyID : content.options.first { $0.id != content.keyID }!.id)
            run.check()
            #expect(run.isRight == isRight)
            session.nextQuestion()
        }
    }

    // MARK: Choosing

    @Test func aWeakTopicIsOfferedWithItsOwnNumbers() async throws {
        let (_, models, gaps) = try await launch()
        #expect(gaps.toPlan.isEmpty && gaps.offer(on: "enzymes") == nil)
        try practice(models, "enzymes", [true, true, false, false, false])
        try log("enzymes", .reasoningSlip)
        let again = try await launch()
        let offer = try #require(again.gaps.offer(on: "enzymes"))
        #expect(again.gaps.toPlan == ["enzymes"] && offer.kind == .work && offer.evidence == "2 of 5 questions right, without help." && offer.start == "Work on it")
        #expect(offer.exam == "1 missed on a practice exam: reasoning slip.")
    }

    @Test func aTopicMissedOnAnExamWithTooFewAnswersIsChecked() async throws {
        let first = try await launch()
        try practice(first.models, "enzymes", [true, false])
        try log("enzymes", .didNotKnow)
        let (_, _, gaps) = try await launch()
        let offer = try #require(gaps.offer(on: "enzymes"))
        #expect(gaps.toPlan.isEmpty && offer.kind == .check && offer.start == "Answer 3 questions" && offer.evidence == "1 of 2 questions right without help. Dendrite needs 5 answers to say more.")
        let run = gaps.check("enzymes")
        #expect(run.ids.count == 3)
        for index in 0..<3 {
            let content = try #require(run.question).content
            run.pick(content.options.first { $0.id != content.keyID }!.id)
            run.check()
            #expect(run.next() == (index < 2))
        }
        #expect(gaps.offer(on: "enzymes")?.kind == .work && gaps.standing("enzymes")?.answers == Tally(correct: 1, total: 5))
    }

    // MARK: In Your week

    private func week(_ study: StudyModel, _ models: ScreenModels, _ gaps: GapModel) -> WeekModel {
        WeekModel(study: study, exams: models.exams, sessions: models.practice, recall: models.plan, guided: models.guided, session: models.session, gaps: gaps)
    }

    /// Planning, changing the plan and opening the start page ask the tutor nothing.
    @Test func planningSendsNothing() async throws {
        _ = try await weak()
        clock.advance(days: 2)
        let (study, models, gaps) = try await launch(), week = week(study, models, gaps), navigation = Navigation()
        await week.update()
        let item = try #require(week.plan?.days[0].items.first { $0.activity == .gap("enzymes") })
        #expect(item.why == "You missed 4 of your last 5 questions on this." && item.seconds == 900 && WeekModel.title(item).hasPrefix("Work on"))
        week.open(item, navigation)
        #expect(navigation.screen == .gapStart("enzymes") && gaps.open == nil)
        await week.swap(item)
        week.undo()
        week.skip(item)
        #expect(tutor.prompts.isEmpty && study.discussed == Discussions())
        #expect(week.notice?.text == "Skipped. It won’t be suggested again until tomorrow.")
        // Its other places keep it.
        #expect(gaps.offer(on: "enzymes")?.kind == .work && week.plan?.items.contains { $0.id == item.id } == false)
        let again = try await launch(), same = self.week(again.study, again.models, again.gaps)
        await same.update()
        #expect(same.plan == week.plan)
        clock.advance(days: 1)
        let next = try await launch(), tomorrow = self.week(next.study, next.models, next.gaps)
        await tomorrow.update()
        #expect(tomorrow.plan?.days[0].items.contains { $0.id == item.id } == true)
    }

    @Test func openWorkComesFirstAndIsDoneOnlyOnceItIsFinished() async throws {
        _ = try await weak()
        clock.advance(days: 2)
        let (study, models, gaps) = try await launch(), week = week(study, models, gaps), navigation = Navigation()
        await week.update()
        let day = try #require(week.plan?.days.first)
        #expect(day.questions == 4 && week.today(day).rows.first?.title == "Work on: How enzymes work")
        let session = try await start(gaps)
        // What she went over is not due any more today.
        #expect(week.dueQuestions == 0 && week.questionsFit(day))
        func first() throws -> WeekModel.Row {
            let day = try #require(week.plan?.days.first)
            return try #require(week.today(day).rows.first)
        }
        #expect(try first().title == "Continue: How enzymes work" && first().isOpen && first().item.why.contains("step 1 of 4") && first().detail == "About 15 min left")
        #expect(week.today(day).rows.count { $0.id == "gap:enzymes" } == 1 && week.today(day).extra.isEmpty)
        week.open(try first().item, navigation)
        #expect(navigation.screen == .gap && gaps.session === session)
        await toQuestions(session)
        try answer(session, [true, true])
        // Three questions would do for a study session, but not here.
        #expect(try !first().isDone && first().detail == "About 1 min left")
        try answer(session, [true])
        #expect(try first().isDone && first().title == "Work on: How enzymes work" && first().detail == "Done")
        #expect(week.rows([WeekItem(activity: .gap("transcription"), topic: "", why: "", goal: nil, seconds: 900, target: 1, end: nil)])[0].isDone == false)
        week.open(try first().item, navigation)
        #expect(navigation.screen == .tutorTopic("enzymes"))
    }

    /// Started after the plan was made, or without room in it. It stays first, and what then no longer fits is there if she has time.
    @Test func openWorkNeverMakesTodayLongerThanItsLimit() async throws {
        let (study, models, gaps) = try await launch(), week = week(study, models, gaps)
        try practice(models, "enzymes", [false, false, false, false, false])
        try practice(models, "protein_structure", [false, false])
        // So that something still asks for the made-up items.
        study.logLesson("Transcription")
        clock.advance(days: 1)
        models.practice.refresh()
        func day(_ review: Int, _ items: [(String, Int)], extra: (String, Int)? = nil) throws -> WeekDay {
            func item(_ item: (String, Int)) -> [String: Any] { ["activity": item.0, "topic": item.0, "why": "Made up.", "seconds": item.1, "target": 3] }
            var fields: [String: Any] = ["id": clock.now.localDay.description, "reviewSeconds": review, "questions": 2, "items": items.map(item)]
            fields["extra"] = extra.map(item)
            return try JSONDecoder().decode(WeekDay.self, from: JSONSerialization.data(withJSONObject: fields))
        }
        func ids(_ day: WeekDay) -> [[String]] { let today = week.today(day); return [today.rows.map(\.id), today.extra.map(\.id), ["\(today.due)", "\(today.dueIfTime)"]] }
        let gap = "gap:enzymes", lesson = ("lesson:transcription", 540), questions = ("practice:transcription", 300), cards = ("recall:transcription", 0), others = ("recall:enzymes", 0)
        let session = try await start(gaps)
        #expect(try ids(day(300, [lesson, questions])) == [[gap, questions.0], [lesson.0], ["2", "0"]], "the lesson has no room any more")
        #expect(try ids(day(480, [lesson, questions])) == [[gap, questions.0], [lesson.0], ["2", "0"]])
        #expect(try ids(day(600, [lesson, questions])) == [[gap], [lesson.0, questions.0], ["2", "0"]])
        #expect(try ids(day(300, [cards, others])) == [[gap, cards.0], [others.0], ["2", "0"]], "never more than two things")
        #expect(try ids(day(1_000, [cards])) == [[gap, cards.0], [], ["0", "2"]])
        #expect(try ids(day(1_790, [cards], extra: (gap, 900))) == [[gap, cards.0], [], ["0", "2"]])
        // Nothing asks for the first any more, so it takes no room from the second.
        #expect(try ids(day(300, [("practice:protein_structure", 300), questions])) == [[gap, questions.0], ["practice:protein_structure"], ["2", "0"]])
        // Planned with its time, so everything else fits as it was.
        #expect(try ids(day(300, [(gap, 900), questions])) == [[gap, questions.0], [], ["2", "0"]])
        #expect(try ids(day(600, [(gap, 500), questions])) == [[gap, questions.0], [], ["2", "0"]])
        // What is done of it doesn't bring anything back.
        await toQuestions(session)
        #expect(try ids(day(300, [lesson, questions])) == [[gap, questions.0], [lesson.0], ["2", "0"]])
        #expect(try week.today(day(300, [lesson, questions])).rows[0].detail != "About 15 min left")
    }

    /// On an exam day nothing is planned, but what she started is still there.
    @Test func openWorkCanGoOnOnARestDay() async throws {
        let (study, models, gaps) = try await weak(), week = week(study, models, gaps)
        #expect(models.exams.add("Trial", on: clock.now.localDay))
        _ = try await start(gaps, .alone)
        await week.update()
        let day = try #require(week.plan?.days.first), today = week.today(day)
        #expect(day.rest == .exam && today.rows.isEmpty && today.extra.map(\.isOpen) == [true])
    }

    /// Made before she started, by a plan for a full day.
    @Test func withoutRoomItIsUnderIfYouHaveTime() async throws {
        _ = try await weak()
        clock.advance(days: 2)
        let (study, models, gaps) = try await launch(), week = week(study, models, gaps), key = WeekModel.key
        await week.update()
        let data = try #require(try study.store.setting(key))
        var saved = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any]), plan = try #require(saved["plan"] as? [String: Any])
        var days = try #require(plan["days"] as? [[String: Any]]), items = try #require(days[0]["items"] as? [[String: Any]])
        let index = try #require(items.firstIndex { $0["activity"] as? String == "gap:enzymes" })
        days[0]["extra"] = items.remove(at: index)
        (days[0]["items"], days[0]["reviewSeconds"]) = ([[String: Any]](), 1_790)
        (plan["days"], saved["plan"]) = (days, plan)
        plan["days"] = days
        saved["plan"] = plan
        try study.store.saveSetting(key, JSONSerialization.data(withJSONObject: saved))

        let again = try await launch(), full = self.week(again.study, again.models, again.gaps), navigation = Navigation()
        await full.update()
        let today = full.today(try #require(full.plan?.days.first))
        #expect(today.rows.isEmpty && today.extra.map(\.title) == ["Work on: How enzymes work"] && today.dueIfTime == 4 && today.due == 0)
        full.open(today.extra[0].item, navigation)
        #expect(navigation.screen == .gapStart("enzymes"))
        full.skip(today.extra[0].item)
        #expect(full.plan?.days[0].extra == nil && full.notice?.canUndo == true)
        full.undo()
        #expect(full.plan?.days[0].extra?.id == "gap:enzymes")
        await full.swap(today.extra[0].item)
        #expect(full.plan?.days[0].extra?.id == "gap:enzymes" && full.notice?.canUndo == false, "there is no other topic")
    }

    // MARK: What is sent

    /// The bodies as they leave the app, for every request of a whole session.
    @Test func everyRequestHoldsOnlyWhatIsListed() async throws {
        let first = try await launch(lessons: true)
        try practice(first.models, "transcription", [false, false])
        try practice(first.models, "enzymes", [true, false, false, false, false])
        try log("enzymes", .reasoningSlip, note: "My private exam note")
        try log("transcription", .misread, note: "Another private note")
        first.study.logLesson("Cell cycle")
        first.study.update { $0.rename("Ivy") }

        clock.advance(minutes: 5)
        let (study, _, gaps) = try await launch(lessons: true)
        let material = try #require(gaps.material("enzymes")), shown = gaps.firstRequest(material)
        #expect(tutor.prompts.isEmpty)
        let session = try await start(gaps)
        #expect(tutor.prompts == [shown], "the page shows the request itself")
        #expect(GapSharedSheet.exact(shown).contains(shown.instructions))
        // The rest of a request is in `TutorSharingTests`.
        let memory = try #require(gaps.sharing.memory(on: material.topic)?.background)

        session.answer("I counted wrong")
        await session.task?.value
        session.rejectGuess()
        session.answer("I thought ten was eleven")
        await session.task?.value
        session.sideDraft = "Does this work for twenty?"
        session.askAside()
        await session.task?.value
        session.answer("Count on from ten")
        await session.task?.value
        #expect(tutor.names == ["gap_opening", "gap_guess", "gap_ideas", "gap_answer", "gap_reply"])

        let lesson = try #require(material.lesson)
        let bodies = try tutor.prompts.map { String(decoding: try Prompt.chat($0).body(model: "m"), as: UTF8.self) }
        #expect(tutor.prompts.allSatisfy { $0.instructions.contains(memory) })
        let withoutMemory = try tutor.prompts.map { String(decoding: try Prompt.chat(ChatPrompt(instructions: $0.instructions.replacing(memory, with: ""), turns: $0.turns, jpeg: nil, format: $0.format)).body(model: "m"), as: UTF8.self) }
        for body in withoutMemory {
            #expect(body.contains("\"store\":false") && body.contains("\"strict\":true") && body.contains("How enzymes work") && !body.contains("Ivy") && !body.contains("input_image"))
            // The notes: the missed questions with her answers, the exam reason, and the lesson.
            for item in material.missed { #expect(body.contains(item.prompt) && body.contains(item.explanation) && body.contains(item.chosen ?? "missing")) }
            #expect(body.contains(MistakeReason.reasoningSlip.title) && body.contains(lesson.title))
            for forbidden in [
                "Secret exam name", "private", "2026", "Dec", "transcription", "Transcription", "Cell cycle", "Cell Cycle", MistakeReason.misread.title, "Needs work", "Needs Work", "of 5 q", "1 of 5", "%", "exam_date", "target",
            ] { #expect(!body.contains(forbidden), "\(forbidden)") }
        }
        #expect(material.missed.count == 4 && !bodies[0].contains("protein_structure"))
        // Also not the one she got right, or the new ones.
        let others = study.starter!.questions.filter { question in question.topicID == "enzymes" && !material.missed.contains { $0.id == question.id } }
        #expect(others.count == 4 && others.allSatisfy { other in !bodies.contains { $0.contains(other.content.prompt) } })
        // This conversation goes along.
        #expect(bodies[4].contains("I thought ten was eleven") && bodies[4].contains("Does this work for twenty?") && bodies[4].contains("Count on from ten"))
        #expect(!bodies[0].contains("Count on from ten"))
    }

    /// Ideas for the demo's sums, by whether the number is odd, and one for every card.
    private func ideas(_ study: StudyModel) throws -> [StudyIdeas] {
        let library = try #require(study.factCards), questions = try #require(study.starter).questions
        let parents = Dictionary(uniqueKeysWithValues: library.syllabus.topics.map { ($0.id, $0) })
        func broad(_ id: String) -> String { parents[id]?.parentID.map(broad) ?? id }
        func isHere(_ id: String) -> Bool { parents[broad(id)]?.categoryID == "1A" }
        let tagged = questions.filter { isHere($0.topicID) }, cards = library.cards.filter { isHere($0.topicID) }
        let topics = Set(tagged.map(\.topicID) + cards.map { broad($0.topicID) })
        let file: [String: Any] = [
            "schema_version": 1, "category": "1A",
            "topics": Dictionary(uniqueKeysWithValues: topics.map { ($0, ["odd", "even", "other"].map { ["id": $0, "name": "The \($0) idea", "mix_up": "Made-up \($0) mix-up."] }) }),
            "questions": Dictionary(uniqueKeysWithValues: tagged.map { ($0.id, "\($0.topicID).\(Int($0.id.split(separator: "_").last!)!.isMultiple(of: 2) ? "even" : "odd")") }),
            "cards": Dictionary(uniqueKeysWithValues: cards.map { ($0.id, "\(broad($0.topicID)).other") }),
        ]
        return [try StudyIdeas(library: library, questions: questions, files: [MockProvider.json(file)])]
    }

    @Test func tagsNameTheMixUpAndChooseTheNewQuestions() async throws {
        let (study, models, gaps) = try await launch(cards: true)
        // 2, 3, 4 and 5 are wrong, so the even idea is missed twice and the odd one too. 6, 7 and 8 are new.
        try practice(models, "enzymes", [true, false, false, false, false])
        clock.advance(minutes: 5)
        gaps.ideas = try ideas(study)
        let material = try #require(gaps.material("enzymes")), wanted = try #require(material.missed.first?.idea)
        #expect(material.missed.allSatisfy { $0.idea != nil && $0.mixUp != nil } && gaps.firstRequest(material).instructions.contains("Made-up odd mix-up."))
        let new = gaps.newQuestions(on: "enzymes", after: material.missed, count: 3)
        #expect(new.count == 3 && gaps.ideas[0].idea(for: new[0])?.name == wanted)
        // Only one idea was missed, so its questions come first.
        let even = material.missed.filter { $0.idea == "The even idea" }
        let first = gaps.newQuestions(on: "enzymes", after: even, count: 3).compactMap { gaps.ideas[0].idea(for: $0)?.name }
        #expect(first == ["The even idea", "The even idea", "The odd idea"])
    }

    /// The questions, cards and tags that ship, for every topic: two misses on one idea and a later one on another.
    @Test func realTagsLeadFromTheMissesToTheIdeaAndItsNewQuestions() async throws {
        let bank = try StarterBank.bundled()
        let study = try StudyModel(store: store("real"), deck: StudyModel.bundledDeck(), starter: bank, factCards: CardLibrary.bundled(nil), now: { [clock] in clock.now })
        let models = ScreenModels(study: study, account: Harness().app())
        let gaps = GapModel(study: study, practice: models.practice, strengths: models.strengths, guided: models.guided, service: tutor)
        await gaps.load()
        #expect(gaps.ideas.count == bank.syllabus.categories.count)
        func idea(_ id: String) -> StudyIdea? { gaps.ideas.lazy.compactMap { $0.idea(for: id) }.first }
        func wrong(_ question: BankQuestion) -> String { question.content.options.first { $0.id != question.content.keyID }!.id }

        let topics = Dictionary(grouping: bank.questions, by: \.topicID)
        var expected: [String: (main: StudyIdea, other: StudyIdea)] = [:]
        for (topic, questions) in topics.sorted(by: { $0.key < $1.key }) {
            let groups = Dictionary(grouping: questions) { idea($0.id)?.id ?? "" }.sorted { ($0.value.count, $1.key) > ($1.value.count, $0.key) }
            #expect(groups.allSatisfy { !$0.key.isEmpty } && groups.count > 2, "\(topic)")
            let main = groups[0].value, other = groups[1].value, last = groups[2].value
            expected[topic] = (try #require(idea(main[0].id)), try #require(idea(other[0].id)))
            for question in [main[0], main[1], other[0]] { #expect(models.practice.save(wrong(question), to: question, in: "s.\(topic)")) }
            for question in last.prefix(1) + groups.dropFirst(3).prefix(1).flatMap({ $0.value.prefix(1) }) { #expect(models.practice.save(question.content.keyID, to: question, in: "s.\(topic)")) }
        }
        clock.advance(minutes: 5)
        for (topic, (main, other)) in expected {
            let material = try #require(gaps.material(topic), "\(topic)"), first = material.missed[0]
            #expect(material.missed.count == 3 && first.ideaID == main.id && first.mixUp == main.mixUp && first.chosen != nil, "\(topic)")
            #expect(gaps.firstRequest(material).instructions.contains(main.name))
            let new = gaps.newQuestions(on: topic, after: material.missed, count: 3), ideas = new.map { idea($0)?.id }
            #expect(Set(new).count == 3 && Set(new).isDisjoint(with: material.missed.map(\.id)), "\(topic)")
            // As many as there are on the same idea, then the other one missed.
            let left = topics[topic]!.count { idea($0.id)?.id == main.id } - 2
            #expect(ideas.prefix { $0 == main.id }.count == min(3, left), "\(topic)")
            if left < 3, topics[topic]!.count(where: { idea($0.id)?.id == other.id }) > 1 { #expect(ideas[left] == other.id, "\(topic)") }
        }
    }

    @Test func missedCardsGoAlongWithWhatWasTyped() async throws {
        let (study, models, gaps) = try await launch(cards: true)
        try practice(models, "enzymes", [true, false, false, false, false])
        let card = try #require(study.factCards.flatMap { library in
            library.cards.first { card in card.typedItem != nil && card.isCore && (card.topicID == "enzymes" || library.syllabus.topics.first { $0.id == card.topicID }?.parentID == "enzymes") }
        })
        try study.store.append(FactReview(id: "1", cardID: card.id, response: .typed("my typed answer", isRight: false), moment: clock.now))
        clock.advance(minutes: 5)
        let again = try await launch(cards: true).gaps, material = try #require(again.material("enzymes"))
        #expect(material.count == "4 questions and 1 card" && material.missed.last?.chosen == "my typed answer" && material.missed.last?.isCard == true)
        let body = String(decoding: try Prompt.chat(again.firstRequest(material)).body(model: "m"), as: UTF8.self)
        #expect(body.contains("my typed answer") && GapDisclosure.rows(material)[1].detail == "4 questions and 1 card, with the answers you gave")
        _ = gaps
    }

    @Test func nothingIsSentBeforeSheStartsOrWithoutTheTutor() async throws {
        let (_, _, gaps) = try await weak(lessons: true)
        _ = (gaps.toPlan, gaps.offer(on: "enzymes"), gaps.firstRequest(try #require(gaps.material("enzymes"))))
        let session = try await start(gaps, .alone)
        for _ in session.material.missed { session.nextItem() }
        try answer(session, [true, true, true])
        #expect(tutor.prompts.isEmpty && session.place.step == .end)
        #expect(gaps.material("enzymes")?.lesson != nil && gaps.material("transcription") == nil)
    }

    /// Through the app's own client to the fake provider, signed in.
    @Test func itRunsThroughTheRealClient() async throws {
        let harness = Harness()
        #expect(await harness.failure() == nil)
        let account = harness.app()
        await account.load()
        let (study, models, _) = try await weak()
        let gaps = GapModel(study: study, practice: models.practice, strengths: models.strengths, guided: models.guided, service: account)
        harness.provider.gapReplies = .once
        let session = try await start(gaps)
        let sent = harness.requests("/responses")
        #expect(session.place.opening != nil && sent.count == 2)
        #expect(sent.allSatisfy { $0.httpBody?.contains(Data("gap_opening".utf8)) == true })
        harness.provider.gapReplies = .limit
        session.answer("I guessed")
        await session.task?.value
        #expect(session.trouble == .message("You’ve reached your ChatGPT limit. Try later, or go over it on your own.") && harness.requests("/responses").count == 3)
    }

    // MARK: What may still be sent

    @Test func whatSheHidesIsNeverSentAgain() async throws {
        let (_, models, gaps) = try await weak()
        let session = try await start(gaps), hidden = session.material.missed[2], sent = tutor.prompts.count
        models.practice.hide(hidden.id)
        session.answer("I guessed")
        await session.task?.value
        // The conversation wasn't about it, so it goes on, without a question to her.
        #expect(tutor.prompts.count == sent + 1 && tutor.names.last == "gap_guess" && session.place.sharing == nil && session.place.guess != nil && !session.hasStartedOver)
        #expect(session.material.missed.count == 3 && !session.material.missed.contains(hidden) && !tutor.prompts.last!.instructions.contains(hidden.prompt))

        // The one it is about: it starts over by itself with the next one, and her words wait in the box.
        let first = session.first
        models.practice.hide(first.id)
        session.rejectGuess()
        session.draft = "My own long thought"
        session.send()
        await session.task?.value
        let last = try #require(tutor.prompts.last)
        #expect(tutor.prompts.count == sent + 2 && tutor.names.last == "gap_opening" && last.turns.count == 1 && !last.instructions.contains(first.prompt))
        #expect(session.hasStartedOver && session.place.opening != nil && session.place.guess == nil && session.draft == "My own long thought" && session.place.sharing == nil)
    }

    /// An idea names the note it rests on, and the notes are numbered.
    @Test func anIdeaKeepsItsNoteWhenAnotherIsHidden() async throws {
        let (_, models, gaps) = try await weak()
        let session = try await start(gaps)
        session.answer("I guessed")
        await session.task?.value
        var fields = MockProvider.goodGapReply("gap_ideas")!, ideas = fields["ideas"] as! [[String: Any]]
        ideas[0]["about"] = "missed_3"
        fields["ideas"] = ideas
        tutor.script = [.fields(fields)]
        session.confirmGuess()
        await session.task?.value
        let note = session.material.missed[2]
        #expect(session.checkedText.text == note.explanation)
        models.practice.hide(session.material.missed[1].id)
        session.answer("Count on from ten")
        await session.task?.value
        #expect(session.work.reply != nil && session.idea?.about == "missed_2" && session.checkedText.text == note.explanation && session.material.missed[1] == note)
        // Without its note, the idea goes too.
        models.practice.hide(note.id)
        session.sideDraft = "Why?"
        session.askAside()
        await session.task?.value
        #expect(session.hasStartedOver && session.place.step == .mixUp && session.place.opening != nil && session.sideDraft == "Why?")
    }

    /// The silent second try is a request of its own.
    @Test func theSecondTryIsCheckedToo() async throws {
        let (_, models, gaps) = try await weak()
        let session = try await start(gaps), sent = tutor.prompts.count, hidden = session.material.missed[1].id, text = session.material.missed[1].prompt
        tutor.script = [.text("nonsense")]
        tutor.during = { models.practice.hide(hidden) }
        session.answer("I guessed")
        await session.task?.value
        #expect(tutor.prompts.count == sent + 2 && session.place.guess != nil && tutor.prompts.last!.instructions.contains("could not be used"))
        #expect(tutor.prompts[sent].instructions.contains(text) && !tutor.prompts.last!.instructions.contains(text))
    }

    @Test func aHiddenCardIsLeftOutAndHerMissIsSentNotTheRetry() async throws {
        let (study, models, _) = try await launch(cards: true)
        try practice(models, "enzymes", [true, false, false, false, false])
        let card = try #require(enzymeCards(study).first)
        for (id, text, isRight) in [("1", "my wrong answer", false), ("2", "the right one", true)] {
            clock.advance(minutes: 5)
            try study.store.append(FactReview(id: id, cardID: card.id, response: .typed(text, isRight: isRight), moment: clock.now))
        }
        clock.advance(minutes: 5)
        let again = try await launch(cards: true), material = try #require(again.gaps.material("enzymes"))
        #expect(material.missed.last?.id == card.id && material.missed.last?.chosen == "my wrong answer")
        let session = try await start(again.gaps)
        try again.study.store.setMark(.flagged, card.id, clock.now)
        let after = try await launch(cards: true).gaps, open = try #require(after.open), sent = tutor.prompts.count
        open.opened()
        open.answer("I guessed")
        await open.task?.value
        #expect(tutor.prompts.count == sent + 1 && open.place.guess != nil && !open.material.missed.contains { $0.isCard } && !tutor.prompts.last!.instructions.contains("my wrong answer"))
        _ = session
    }

    @Test func changedNotesAreSentAsTheyAreNowAndNewMissesAreNotAdded() async throws {
        let (study, models, gaps) = try await weak()
        let session = try await start(gaps), sent = tutor.prompts.count, old = session.material
        let more = try #require(study.starter!.questions.first { question in question.topicID == "enzymes" && models.practice.bank.uses(in: "x").isEmpty && !old.missed.contains { $0.id == question.id } && !models.practice.bank.used { _ in true }.contains(question.id) })
        #expect(models.practice.save(more.content.options.first { $0.id != more.content.keyID }!.id, to: more, in: "x"))
        session.answer("I guessed")
        await session.task?.value
        #expect(tutor.prompts.count == sent + 1 && session.material == old, "a later miss isn't added")
        // An update that reworded an explanation.
        let first = old.missed[0], now = GapMaterial(topicID: old.topicID, topic: old.topic, missed: [MissedItem(id: first.id, isCard: false, prompt: first.prompt, options: first.options, chosen: first.chosen, answer: first.answer, explanation: "Old words")] + old.missed.dropFirst(), examReasons: [], lesson: nil)
        study.save(GapSession.key, GapSession.Place(id: session.place.id, material: now, rightBefore: 1, answeredBefore: 5, started: session.place.started, way: .tutor, step: .mixUp, opening: session.place.opening))
        let open = try #require(try await launch().gaps.open)
        _ = open
        let relaunched = try await launch().gaps, again = try #require(relaunched.open)
        again.opened()
        again.answer("I guessed")
        await again.task?.value
        #expect(tutor.prompts.count == sent + 2 && again.place.sharing == nil && again.place.guess != nil && again.material.missed[0] == first)
        #expect(tutor.prompts.last!.instructions.contains(first.explanation) && !tutor.prompts.last!.instructions.contains("Old words"))
    }

    private enum Box: CaseIterable { case guess, instead, answer, side }

    /// Her words come back unsent, in the box of the step that comes next. A side question waits for its own box.
    @Test(arguments: Box.allCases, [true, false]) private func whatSheSentIntoARestartIsBackInItsBox(_ box: Box, isOff: Bool) async throws {
        let (_, models, gaps) = try await weak(), open = try await start(gaps)
        if box != .guess { open.answer("I guessed"); await open.task?.value }
        if box == .instead { open.rejectGuess() }
        if box == .answer || box == .side { open.confirmGuess(); await open.task?.value }
        #expect(open.place.step == (box == .answer || box == .side ? .fix : .mixUp) && open.place.isGuessWrong == (box == .instead) && (open.place.guess == nil) == (box == .guess))
        let words = "My own long thought", half = "half an answer", count = tutor.prompts.count
        func sendIt() { if box == .side { (open.draft, open.sideDraft) = (half, words); open.askAside() } else { open.draft = words; open.send() } }
        let step = box == .side ? half : words, side = box == .side ? words : ""
        guard isOff else {
            // What it was about is gone, so the first request goes out again by itself, without them.
            models.practice.hide(open.first.id)
            sendIt()
            await open.task?.value
            #expect(tutor.prompts.count == count + 1 && tutor.prompts.last == gaps.firstRequest(open.material) && open.place.opening != nil && open.draft == step && open.sideDraft == side)
            return
        }
        // Turned off while it is on its way.
        tutor.script = [.hang]
        sendIt()
        await sent(count + 1)
        gaps.turnOffSharing()
        await open.task?.value
        #expect(tutor.prompts.count == count + 1 && open.place.sharing == .notAgreed && open.place.step == .mixUp && open.place.pending == nil && open.place.opening == nil)
        #expect(open.draft == step && open.sideDraft == side)

        // Kept over a relaunch too, and nothing goes out before she agrees, whatever is pressed.
        let relaunched = try await launch().gaps, again = try #require(relaunched.open)
        again.opened()
        await again.prepareToShare()
        again.send(); again.askAside(); again.tryAgain(); again.startAgain()
        await again.task?.value
        #expect(tutor.prompts.count == count + 1 && again.draft == step && again.sideDraft == side)

        // Then the first request goes as ever, without them.
        let expected = relaunched.firstRequest(again.material)
        #expect(relaunched.sharing.agree())
        again.startAgain()
        await again.task?.value
        #expect(tutor.prompts.count == count + 2 && tutor.prompts.last == expected && again.place.opening != nil)
        #expect(again.draft == step && again.sideDraft == side && again.canSend)
        again.send()
        await again.task?.value
        #expect(tutor.prompts.count == count + 3 && again.place.said == step && again.draft.isEmpty && again.sideDraft == side)
        again.confirmGuess()
        await again.task?.value
        #expect(again.place.step == .fix && again.sideDraft == side && again.work.asked.isEmpty)
    }

    @Test func withNothingLeftItGoesOnToNewQuestions() async throws {
        let (_, models, gaps) = try await weak()
        let session = try await start(gaps), sent = tutor.prompts.count
        for item in session.material.missed { models.practice.hide(item.id) }
        session.answer("I guessed")
        await session.task?.value
        #expect(tutor.prompts.count == sent && session.place.step == .questions && session.run?.note?.contains("nothing left to go over") == true)
    }

    @Test func questionsWrittenByChatGPTGroundNothing() async throws {
        let (_, models, _) = try await weak()
        let old = try #require(models.practice.bank.questions.first).content
        let new = SessionQuestion(id: "made.up", subtopic: old.subtopic, prompt: "A question ChatGPT wrote", options: old.options, keyID: old.keyID, hint: old.hint, explanation: "Its own explanation", sources: old.sources)
        #expect(try models.practice.add([new], topicID: "enzymes") == 1)
        let question = try #require(models.practice.bank.questions.first { $0.origin == .generated })
        #expect(models.practice.save(question.content.options.first { $0.id != question.content.keyID }!.id, to: question, in: "x"))
        clock.advance(minutes: 5)
        let gaps = try await launch().gaps, material = try #require(gaps.material("enzymes"))
        #expect(gaps.standing("enzymes")?.missed.count == 5 && material.missed.count == 4 && !gaps.firstRequest(material).instructions.contains("ChatGPT wrote"))
    }

    /// An ordinary session can pick up a missed question the day after, while the work on gaps is still open.
    @Test func aQuestionOpenElsewhereIsNotGivenAway() async throws {
        let (study, models, gaps) = try await weak()
        let session = try await start(gaps), sent = tutor.prompts.count
        clock.advance(days: 1)
        models.practice.startReview()
        let asked = try #require(models.practice.question).id
        #expect(session.material.missed.contains { $0.id == asked } && session.isGivingAway)
        session.opened()
        session.answer("I guessed")
        #expect(!session.isWaiting && tutor.prompts.count == sent && study.discussed.last(asked)?.localDay != clock.now.localDay)
        // Answering or ending that session opens the page again.
        models.practice.finish()
        #expect(!session.isGivingAway)
        session.opened()
        session.answer("I guessed")
        await session.task?.value
        #expect(tutor.prompts.count == sent + 1)
    }

    @Test func withoutAKnownAnswerTheTutorAsksWhatSheRemembers() async throws {
        let (_, _, gaps) = try await weak()
        let material = try #require(gaps.material("enzymes")), known = gaps.firstRequest(material).instructions
        #expect(known.contains("what led them to their answer"))
        let first = material.missed[0], unknown = MissedItem(id: first.id, isCard: false, prompt: first.prompt, options: first.options, sawAnswer: true, answer: first.answer, explanation: first.explanation)
        let prompt = GapPrompt(material: GapMaterial(topicID: "enzymes", topic: "T", missed: [unknown], examReasons: [], lesson: nil), style: .coach)
        for step in [GapPrompt.Step.opening, .guess] {
            let text = prompt.chat(step, []).instructions
            #expect(!text.contains("led them to their answer") && !text.contains("answer they chose") && text.contains("answer"))
        }
        #expect(prompt.chat(.opening, []).instructions.contains("what they remember"))
    }

    @Test func scoresMasteryAndHiddenQuestionsAreRefused() async throws {
        let (_, _, gaps) = try await weak()
        let prompt = GapPrompt(material: try #require(gaps.material("enzymes")), style: .studyPartner)
        func reply(_ text: String) throws -> String { try prompt.reply(String(decoding: MockProvider.json(["reply": text]), as: UTF8.self)) }
        func guess(_ text: String) throws -> String { try prompt.guess(String(decoding: MockProvider.json(["guess": text]), as: UTF8.self)) }
        for bad in [
            "You scored 90%.", "You scored 9 on that.", "That’s 8 out of 10.", "I’d give that 8 out of 10 for now.", "You got 4 out of 5.", "You’ve got 80% of it.", "You’re at 75% now.", "You earned 3 points.",
            "You know this perfectly.", "You fully understand this.", "You now completely understand inhibition.", "You understand this idea completely.", "You’ve got this down.", "That shows mastery.", "You mastered it.", "You’ve nailed it.",
            "Right. Why does it rise? Think about that first.", "Right. Now tell me why it rises.", "Good start. Can you explain the last step.",
        ] { #expect(throws: GapFault.self, "\(bad)") { try reply(bad) } }
        for good in [
            "About 3 out of 4 offspring show it.", "The chance is 3 out of 4.", "You have to slow down before the curve.", "Half the enzyme, 50%, is bound.", "You know that Vmax stays. Km is what rises.",
            "You need 90% of the sites filled.", "It doesn’t score anything.", "You understood the question, but the sign is wrong.",
        ] { #expect(try reply(good) == good) }
        // A guess may be a question, and is never cut inside it.
        #expect(try guess("Maybe you mixed up Km vs. Vmax?") == "Maybe you mixed up Km vs. Vmax?")
        #expect(throws: GapFault.self) { try guess("Was it Km? Or was it Vmax?") }
        #expect(try reply("Km rises. Is that like Km vs. Vmax?") == "Km rises." && reply("It is vitamin C. Does that help?") == "It is vitamin C.")
        #expect(throws: GapFault.self) { try reply("So is it Km vs. Vmax?") }
    }

    // MARK: After a limit, and what is read aloud

    @Test func afterALimitSheCanTryAgainButNothingIsSentByItself() async throws {
        let (_, _, gaps) = try await weak()
        let session = try await start(gaps), limit = Failure(.stream, .provider(ProviderError(status: 429, rawCode: "subscription_sharing_usage_limit_exceeded")))
        tutor.script = [.failure(limit)]
        session.answer("I guessed")
        await session.task?.value
        #expect(session.trouble == .message(GapSession.limitText) && session.troubleText.contains("ChatGPT limit") && session.isStuck && session.spoken?.text == session.troubleText)
        let sent = tutor.prompts.count
        // Coming back hours later, with the app still open.
        clock.advance(minutes: 300)
        session.opened()
        #expect(!session.isWaiting && session.isStuck && tutor.prompts.count == sent)
        session.tryAgain()
        await session.task?.value
        #expect(session.place.guess != nil && session.trouble == nil && tutor.prompts.count == sent + 1)
    }

    @Test func everyReplyIsReadAloud() async throws {
        let (_, _, gaps) = try await weak()
        let session = try await start(gaps)
        #expect(session.spoken?.text == session.place.opening?.question)
        session.answer("I guessed"); await session.task?.value
        #expect(session.spoken?.text == session.place.guess)
        session.confirmGuess(); await session.task?.value
        #expect(session.spoken?.text.contains(session.place.ideas[0].title) == true)
        for question in ["Why?", "Why?"] {
            let before = session.spoken
            session.sideDraft = question
            session.askAside(); await session.task?.value
            #expect(session.spoken != before && session.spoken?.text == session.work.asked.last?.reply, "the same words twice are read twice")
        }
        session.answer("Count on"); await session.task?.value
        #expect(session.spoken?.text == session.work.reply)
        tutor.script = [.failure(URLError(.timedOut))]
        session.sideDraft = "And?"
        session.askAside(); await session.task?.value
        #expect(session.spoken?.text == session.troubleText)
    }

    /// The button is off too, since going on would throw the answer away.
    @Test func aSideAnswerOnItsWayHoldsTheNextStep() async throws {
        let (_, _, gaps) = try await weak()
        let session = try await start(gaps)
        session.answer("I guessed"); await session.task?.value
        session.confirmGuess(); await session.task?.value
        session.answer("Count on"); await session.task?.value
        tutor.script = [.hang]
        session.sideDraft = "Why?"
        session.askAside()
        session.nextIdea()
        #expect(session.isWaiting && session.place.idea == 0 && session.pendingText == "Why?")
        session.cancel()
    }

    // MARK: Looks wrong

    @Test func aNewQuestionThatLooksWrongIsHiddenAndReplaced() async throws {
        let (_, models, gaps) = try await weak()
        let session = try await start(gaps)
        await toQuestions(session)
        let run = try #require(session.run), wrong = try #require(run.question)
        session.hideQuestion()
        #expect(run.question?.id == wrong.id, "only after Check")
        run.pick(wrong.content.keyID); run.check()
        session.hideQuestion()
        #expect(models.practice.bank.hidden.map(\.id) == [wrong.id] && !run.ids.contains(wrong.id) && run.question?.id != wrong.id && run.note?.hasPrefix("Hidden") == true && session.place.questions == run.ids)
        // Only three were new, so none takes its place.
        try answer(session, [true, true])
        #expect(session.place.step == .end && run.right.count == 2 && gaps.standing("enzymes")?.questions == Tally(correct: 3, total: 7))
        models.practice.bringBack(wrong.id)
        #expect(gaps.standing("enzymes")?.questions == Tally(correct: 4, total: 8))
    }

    /// The line under the label has to add up to the label.
    @Test func theEndCountsCardsToo() async throws {
        let (study, models, _) = try await launch(cards: true)
        try practice(models, "enzymes", [true, false, false, false, false])
        for (index, card) in try enzymeCards(study).prefix(3).enumerated() {
            try study.store.append(FactReview(id: "\(index)", cardID: card.id, response: .typed("x", isRight: index > 0), moment: clock.now))
        }
        clock.advance(minutes: 5)
        let gaps = try await launch(cards: true).gaps, session = try await start(gaps, .alone), standing = try #require(gaps.standing("enzymes"))
        #expect(standing.cards.total == 3 && session.place.rightBefore == 3 && session.place.answeredBefore == 8)
        #expect(GapWording.change(standing, rightBefore: session.place.rightBefore, answeredBefore: session.place.answeredBefore, answered: 1)
            == "3 of 8 questions and cards right. Before this it was 3 of 8. It stays at Needs work until 60% of the questions are right.")
    }

    /// Going over a card shows its answer, so neither the daily review nor a retry asks for it that day.
    @Test func aCardGoneOverWaitsInRecallToo() async throws {
        let (study, models, _) = try await launch(cards: true)
        try practice(models, "enzymes", [true, false, false, false, false])
        let card = try #require(enzymeCards(study).first)
        try study.store.append(FactReview(id: "1", cardID: card.id, response: .typed("x", isRight: false), moment: clock.now))
        clock.advance(minutes: 5)
        let again = try await launch(cards: true), plan = again.models.plan
        plan.refresh()
        #expect(plan.offer?.due == [card.id])
        again.models.review.retryMissed()
        #expect(again.models.review.card?.id == card.id)
        let session = try await start(again.gaps)
        #expect(session.material.missed.contains { $0.id == card.id })
        again.models.review.refresh()
        #expect(plan.offer?.due.contains(card.id) == false && plan.retries.isEmpty && again.models.review.card?.id != card.id)
        clock.advance(days: 1)
        plan.refresh()
        #expect(plan.offer?.due.contains(card.id) == true)
    }

    // MARK: The steps

    @Test func aWholeSessionIsGradedByTheAppAlone() async throws {
        let (study, models, gaps) = try await weak()
        let session = try await start(gaps)
        #expect(session.stepIndex == 0 && session.place.opening?.quickReplies.count == 3 && study.discussed.last(session.first.id) != nil)
        session.answer("I guessed")
        await session.task?.value
        #expect(session.place.guess?.hasPrefix("It sounds like") == true)
        session.confirmGuess()
        await session.task?.value
        #expect(session.position == "Working on your gaps · step 2 of 4, fix it" && session.place.ideas.count == 2 && session.checkedText.text == session.first.explanation)
        let question = session.idea?.question
        session.showAnotherWay()
        session.sideDraft = "Why?"
        session.askAside()
        #expect(session.isAsideAsking && session.idea?.question == question, "the open question stays")
        await session.task?.value
        #expect(session.work.asked.count == 1 && session.work.reply == nil && session.idea?.question == question && session.place.step == .fix)
        session.draft = " Count on "
        session.send()
        await session.task?.value
        #expect(session.work.answer == "Count on" && session.work.reply != nil && session.draft.isEmpty && !session.work.reply!.contains("?"))
        session.nextIdea()
        #expect(session.isLastIdea && session.work.reply == nil)
        session.nextIdea()

        let sent = tutor.prompts.count
        let old = Set(session.material.missed.map(\.id))
        #expect(session.place.step == .questions && session.run?.ids.count == 3 && old.isDisjoint(with: session.run!.ids))
        try answer(session, [true, false, true])
        #expect(session.place.step == .end && tutor.prompts.count == sent && gaps.open == nil && gaps.session === session)
        let standing = try #require(gaps.standing("enzymes"))
        #expect(standing.questions == Tally(correct: 3, total: 8) && standing.strength == .needsWork)
        #expect(GapWording.change(standing, rightBefore: session.place.rightBefore, answeredBefore: session.place.answeredBefore, answered: 3)
            == "3 of 8 questions right. Before this it was 1 of 5. It stays at Needs work until 60% are right.")
        // The right ones come back in a week although they were right the first time.
        #expect(session.comingBack == .init(now: 0, tomorrow: 5, later: 0, cards: 0, inAWeek: 2))
        #expect(gaps.toPlan.isEmpty && gaps.finishedToday == ["enzymes"] && gaps.offer(on: "enzymes") == nil, "once a day")
        #expect(models.practice.openName == nil && session.run?.wrong.count == 1)
    }

    @Test func whatWasGoneOverIsNotAskedAgainToday() async throws {
        let (_, models, gaps) = try await weak()
        clock.advance(days: 1)
        #expect(models.practice.bank.reviews(at: clock.now).count(where: \.isDue) == 4)
        _ = try await start(gaps)
        #expect(models.practice.bank.reviews(at: clock.now).filter(\.isDue).isEmpty)
        clock.advance(days: 1)
        #expect(models.practice.bank.reviews(at: clock.now).count(where: \.isDue) == 4)
    }

    @Test func anotherOpenSessionComesFirst() async throws {
        let (_, models, gaps) = try await weak()
        let material = try #require(gaps.material("enzymes"))
        models.practice.start("transcription", .five)
        #expect(gaps.blocking == "Transcription" && !gaps.start(material, .tutor) && gaps.open == nil && tutor.prompts.isEmpty)
    }

    @Test func theLessonLeadsToNewQuestions() async throws {
        let (_, _, gaps) = try await weak(lessons: true)
        let session = try await start(gaps, .lesson)
        #expect(session.place.step == .lesson && session.steps.count == 3)
        gaps.lessonFinished(on: "transcription")
        #expect(session.place.step == .lesson)
        gaps.lessonFinished(on: "enzymes")
        #expect(session.place.step == .questions && session.run?.ids.count == 3)
    }

    @Test func withoutNewQuestionsItSaysSoAndEnds() async throws {
        let (_, models, gaps) = try await launch()
        try practice(models, "enzymes", [true] + Array(repeating: false, count: 7))
        // Nothing is left today, and the missed ones come back tomorrow.
        #expect(gaps.offer(on: "enzymes") == nil)
        clock.advance(days: 1)
        models.strengths.appeared()
        #expect(gaps.offer(on: "enzymes")?.newQuestions == 0)
        let session = try await start(gaps, .alone)
        for _ in session.material.missed { session.nextItem() }
        #expect(session.place.step == .questions && session.run?.question == nil)
        session.finish()
        let standing = try #require(gaps.standing("enzymes"))
        #expect(session.comingBack.tomorrow == 7 && GapWording.change(standing, rightBefore: 1, answeredBefore: 8, answered: 0).hasSuffix("nothing has changed yet: 1 of 8 questions right."))
    }

    // MARK: Bad replies

    /// Each is refused twice, shown nowhere, and leaves the other way open.
    @Test func unusableRepliesAreNeverShown() async throws {
        let long = String(repeating: "word ", count: 60)
        let question = "What led you there?"
        let bad: [[String: Any]] = [
            ["question": question], ["question": question, "quick_replies": ["a", "b"]], ["question": question, "quick_replies": ["a", "A.", "b"]],
            ["question": "Tell me more.", "quick_replies": ["a", "b", "c"]], ["question": "One? Two?", "quick_replies": ["a", "b", "c"]],
            ["question": long + "?", "quick_replies": ["a", "b", "c"]], ["question": "**Why** that one?", "quick_replies": ["a", "b", "c"]],
            ["question": "Why, now that you’ve mastered it?", "quick_replies": ["a", "b", "c"]],
        ]
        let (_, _, gaps) = try await weak()
        let material = try #require(gaps.material("enzymes"))
        for reply in bad.map(GapTutor.Reply.fields) + [.text(""), .text("Sure!"), .text("{\"question\":")] {
            let before = tutor.prompts.count
            tutor.script = [reply, reply]
            #expect(gaps.sharing.agree())
            #expect(gaps.start(material, .tutor))
            let session = try #require(gaps.session)
            session.opened()
            await session.task?.value
            #expect(session.place.opening == nil && session.trouble == .noAnswer && session.isStuck && tutor.prompts.count == before + 2, "\(reply)")
            #expect(tutor.prompts.last!.instructions.contains("Your last reply could not be used") && !tutor.prompts[before].instructions.contains("could not be used"))
            session.tryAgain()
            await session.task?.value
            #expect(session.place.opening != nil && session.trouble == nil)
        }
    }

    @Test func theIdeasAreChecked() async throws {
        let (_, _, gaps) = try await weak()
        let prompt = GapPrompt(material: try #require(gaps.material("enzymes")), style: .studyPartner)
        func text(_ edit: (inout [String: Any]) -> Void, count: Int = 1) -> String {
            var idea = (MockProvider.goodGapReply("gap_ideas")!["ideas"] as! [[String: Any]])[0]
            edit(&idea)
            return String(decoding: MockProvider.json(["ideas": Array(repeating: idea, count: count)]), as: UTF8.self)
        }
        #expect(try prompt.ideas(text { _ in }, asked: []).count == 1)
        let repeated = (MockProvider.goodGapReply("gap_ideas")!["ideas"] as! [[String: Any]])[0]["question"] as! String
        #expect(throws: GapFault.self) { try prompt.ideas(text { _ in }, asked: [repeated.uppercased()]) }
        #expect(throws: GapFault.self) { try prompt.ideas(text({ _ in }, count: 2), asked: []) }
        #expect(throws: GapFault.self) { try prompt.ideas(text({ _ in }, count: 0), asked: []) }
        #expect(throws: GapFault.self) { try prompt.ideas(text { $0["about"] = "missed_9" }, asked: []) }
        #expect(throws: GapFault.self) { try prompt.ideas(text { $0["about"] = "lesson" }, asked: []) }
        #expect(throws: GapFault.self) { try prompt.ideas(text { $0["paragraphs"] = ["One."] }, asked: []) }
        #expect(throws: GapFault.self) { try prompt.ideas(text { $0["question"] = prompt.material.missed[1].prompt }, asked: []) }
        #expect(throws: GapFault.self) { try prompt.ideas(text { $0["another_way"] = "See https://example.com" }, asked: []) }
    }

    @Test func repliesEndWithoutAQuestion() async throws {
        let (_, _, gaps) = try await weak()
        let prompt = GapPrompt(material: try #require(gaps.material("enzymes")), style: .studyPartner)
        func reply(_ text: String) throws -> String { try prompt.reply(String(decoding: MockProvider.json(["reply": text]), as: UTF8.self)) }
        #expect(try reply("That is right. Does that help?") == "That is right.")
        #expect(try reply("That is right. Is it? Does 2.5 help?") == "That is right.")
        #expect(throws: GapFault.self) { try reply("Does that help?") }
        #expect(throws: GapFault.self) { try reply("You’ve mastered this topic.") }
        #expect(throws: GapFault.self) { try reply("You have really mastered this.") }
        #expect(throws: GapFault.self) { try reply("Your score is high.") }
        #expect(try reply("You are right that the row grows.") == "You are right that the row grows.")
    }

    /// Both real replies were refused because of "wait your turn".
    @Test func aStatementAboutTurnsIsNoQuestion() async throws {
        let (_, _, gaps) = try await weak()
        let prompt = GapPrompt(material: try #require(gaps.material("enzymes")), style: .studyPartner)
        func reply(_ text: String) throws -> String { try prompt.reply(String(decoding: MockProvider.json(["reply": text]), as: UTF8.self)) }
        for text in [
            "You’re right that you can learn to wait your turn even when nobody writes it in the lesson plan. In this example, cooperation is the hidden lesson because you pick it up through daily classroom routines. Biology is part of the planned curriculum.",
            "You’re right that you can learn to wait your turn even when nobody writes it in the lesson plan. The lesson you didn’t name is cooperation. It’s hidden because you pick it up through daily classroom routines.",
        ] { #expect(try reply(text) == text) }
        for text in [
            "Your turn.", "That is right. Your turn: name the next number.", "That is right. Now it’s your turn.", "That is right, and now it's your turn to count.", "That is right. Now your turn.",
            "That is right. Okay, your turn!", "That is right — your turn.", "That is right. Next, it is your turn.", "That is right. Tell me why.", "That is right. Now explain it in your own words.",
        ] { #expect(throws: GapFault.self, "\(text)") { try reply(text) } }
    }

    @Test func notKnowingWhetherTheStudentIsReadyIsNoClaim() async throws {
        let (_, _, gaps) = try await weak()
        let prompt = GapPrompt(material: try #require(gaps.material("enzymes")), style: .studyPartner)
        func reply(_ text: String) throws -> String { try prompt.reply(String(decoding: MockProvider.json(["reply": text]), as: UTF8.self)) }
        for text in [
            "Focus on setting up the coefficient ratio correctly. I can’t tell yet whether you’re ready for the exam. You identified why you treated the rates as equal. Now practice converting between formation and disappearance rates without help.",
            "I can’t tell yet whether you’re ready for the exam. Your next target is to use coefficient ratios consistently. Practice converting between formation and disappearance rates without treating them as equal.",
            "I can't know if you've mastered this.",
        ] { #expect(try reply(text) == text) }
        for text in [
            "You’re ready for the exam.", "I can’t tell yet whether you’re ready for the exam, but you’ve mastered this.", "I can't tell you more: you're ready for the exam.",
            "I can’t tell whether others are, but you’re ready for your test.", "I don't know if you're ready for the exam. You have mastered rates.",
        ] { #expect(throws: GapFault.self, "\(text)") { try reply(text) } }
    }

    @Test func sentencesAboutTheSubjectAreNeitherScoresNorRequests() async throws {
        let (_, _, gaps) = try await weak()
        let prompt = GapPrompt(material: try #require(gaps.material("enzymes")), style: .studyPartner)
        func reply(_ text: String) throws -> String { try prompt.reply(String(decoding: MockProvider.json(["reply": text]), as: UTF8.self)) }
        for text in [
            "You get 50% heterozygotes.", "Cross them and you get 50%, half of each.", "You got 25 percent recessive offspring in that cross.", "You get 3 out of 4 dominant offspring.", "You’ve reached 50% saturation at the Km.",
            "The results don't tell me which enzyme changed.", "The results don’t really tell me which enzyme changed.", "The data tell me that the enzyme changed.", "One graph can't tell me why.",
            "I can't predict your score.", "I can’t predict your MCAT score from this.", "I don't know your score.", "I can't tell you your percentile.", "I cannot predict what your score will be.",
        ] { #expect(throws: Never.self, "\(text)") { _ = try reply(text) } }
        for text in [
            "You got 50%.", "You got 50% right.", "You get 50% right.", "You’d get 90% on the exam.", "You'll get 90% on the exam.", "You got 4 of 5 right.", "You've got 50% so far.",
            "I can't predict your score, but you got 50%.", "I can't tell you more. Your score is high.", "I can’t predict your score, but you’ve mastered this.",
            "Tell me which enzyme changed.", "The results don't tell me. Now tell me why.", "So tell me why.", "In your own words, tell me why.", "Your notes can help, so tell me which enzyme changed.",
        ] { #expect(throws: GapFault.self, "\(text)") { _ = try reply(text) } }
    }

    /// Beside an open question a hint comes before a correction, and in a chat the answer comes before a hint.
    @Test func theInstructionsSayWhichRuleWins() async throws {
        let (study, _, gaps) = try await weak()
        let idea = GapIdea(about: "missed_1", title: "T", paragraphs: ["A", "B"], anotherWay: "C", question: "Why?")
        let aside = GapPrompt(material: try #require(gaps.material("enzymes")), style: .studyPartner).chat(.answer(idea: idea), []).instructions
        #expect(aside.contains("suggest a wrong one") && aside.contains("isn't right yet") && !aside.contains("Correct the conclusion"))
        let chat = TopicChat(topicID: "enzymes", topic: "Enzymes", study: study, service: tutor).instructions
        #expect(chat.contains("even if the student also says they don't know") && chat.contains("If they only say they don't know, give one hint."))
    }

    @Test func oneBadReplyIsAskedForAgainQuietly() async throws {
        let (_, _, gaps) = try await weak()
        tutor.script = [.text("nonsense")]
        let session = try await start(gaps)
        #expect(session.place.opening != nil && session.trouble == nil && tutor.prompts.count == 2)
    }

    @Test func aFailedRequestIsNotRepeatedByItself() async throws {
        let (_, _, gaps) = try await weak()
        tutor.script = [.failure(URLError(.timedOut))]
        let session = try await start(gaps)
        #expect(session.trouble == .noAnswer && tutor.prompts.count == 1)
        session.goOverAlone()
        #expect(session.place.way == .alone && session.place.step == .review && session.trouble == nil && !session.isStuck && session.steps.count == 3)
        for _ in session.material.missed { session.nextItem() }
        try answer(session, [true, true, true])
        #expect(session.place.step == .end && tutor.prompts.count == 1)
    }

    @Test func cancelGivesBackTheWords() async throws {
        let (_, _, gaps) = try await weak()
        let session = try await start(gaps)
        tutor.script = [.hang]
        session.draft = "I mixed them up"
        session.send()
        #expect(session.isWaiting && session.draft.isEmpty && session.pendingText == "I mixed them up")
        await sent(2)
        session.cancel()
        #expect(!session.isWaiting && session.draft == "I mixed them up" && !session.isStuck && session.trouble == nil && session.place.said == nil)
        await session.task?.value
        #expect(!session.isWaiting && session.place.guess == nil)
        session.send()
        await session.task?.value
        #expect(session.place.said == "I mixed them up" && session.place.guess != nil)
    }

    @Test func aFailedSideQuestionLeavesTheStepOpen() async throws {
        let (_, _, gaps) = try await weak()
        let session = try await start(gaps)
        session.answer("I guessed"); await session.task?.value
        session.confirmGuess(); await session.task?.value
        session.draft = "half an answer"
        tutor.script = [.text("x"), .text("x")]
        session.sideDraft = "Why ten?"
        session.askAside()
        await session.task?.value
        #expect(session.isAsideAsking && session.isStuck && session.draft == "half an answer")
        session.dropAside()
        #expect(!session.isStuck && session.sideDraft == "Why ten?" && session.canSend && session.place.step == .fix)
    }

    // MARK: Saved

    @Test func itContinuesInPlaceAfterARelaunch() async throws {
        let first = try await weak().gaps
        let session = try await start(first)
        session.answer("I guessed")
        await session.task?.value
        session.rejectGuess()
        session.draft = "half a thought"
        let second = try await launch().gaps
        var again = try #require(second.open)
        #expect(again.place == session.place && again.draft == "half a thought" && again.place.isGuessWrong)
        #expect(tutor.prompts.count == 2)

        let gaps = try await launch().gaps
        again = try #require(gaps.open)
        again.opened()
        again.isNotSure()
        await again.task?.value
        again.nextIdea(); again.nextIdea()
        let run = try #require(again.run), key = try #require(run.question).content.keyID
        run.pick(key); run.check()
        let ids = run.ids
        let last = try await launch()
        again = try #require(last.gaps.open)
        again.opened()
        #expect(again.run?.ids == ids && again.run?.index == 0 && again.run?.isRight == true)
        again.nextQuestion()
        #expect(try await launch().gaps.open?.run?.index == 1)
    }

    /// The app closed while a reply was on its way: her words are kept, and nothing is sent by itself.
    @Test func aRequestCutOffByClosingCanBeTriedAgain() async throws {
        let first = try await weak().gaps
        let session = try await start(first)
        tutor.script = [.hang]
        session.answer("I guessed")
        await sent(2)
        let gaps = try await launch().gaps
        let again = try #require(gaps.open), sent = tutor.prompts.count
        again.opened()
        #expect(again.isStuck && again.pendingText == "I guessed" && tutor.prompts.count == sent)
        session.stop()
        again.tryAgain()
        await again.task?.value
        #expect(again.place.guess != nil)
    }

    @Test func aQuestionUsedElsewhereIsReplaced() async throws {
        let (_, models, gaps) = try await weak()
        let session = try await start(gaps)
        await toQuestions(session)
        let hidden = session.run!.ids[0]
        models.practice.hide(hidden)
        session.opened()
        #expect(session.run?.ids.contains(hidden) == false && session.run?.ids.count == 2 && session.place.questions == session.run?.ids)
    }

    @Test func aBackupCarriesTheOpenSession() async throws {
        let (study, _, gaps) = try await weak()
        let session = try await start(gaps)
        session.answer("I guessed")
        await session.task?.value
        session.confirmGuess()
        await session.task?.value
        session.draft = "half an answer"
        let work = folder.appending(path: "work"), export = BackupModel(study: study, folder: work)
        await export.prepare()
        let saved = folder.appending(path: "saved")
        try FileManager.default.copyItem(at: #require(export.document).url, to: saved)

        let other = try await launch("other")
        let restore = BackupModel(study: other.study, folder: work)
        await restore.open(.success(saved))
        restore.restore()
        #expect(other.study.generation == 1 && other.gaps.open == nil)
        let models = ScreenModels(study: other.study, account: Harness().app())
        let after = GapModel(study: other.study, practice: models.practice, strengths: models.strengths, guided: models.guided, service: tutor)
        await after.load()
        let open = try #require(after.open), sent = tutor.prompts.count
        #expect(other.study.discussed == study.discussed && open.place.id == session.place.id)
        #expect(open.place.sharing == .restored && open.place.step == .mixUp && open.place.ideas.isEmpty && open.draft.isEmpty && open.material.missed == session.material.missed)
        #expect(!after.sharing.isOn, "what she agreed to on another iPad doesn't come with the backup")
        open.opened()
        open.answer("I guessed"); open.tryAgain(); open.startAgain()
        await open.prepareToShare()
        #expect(!open.isWaiting && tutor.prompts.count == sent)
        // Also not after a relaunch.
        let again = GapModel(study: other.study, practice: models.practice, strengths: models.strengths, guided: models.guided, service: tutor)
        #expect(again.open?.place.sharing == .restored)
        #expect(again.sharing.agree())
        again.open?.startAgain()
        await again.open?.task?.value
        #expect(tutor.prompts.count == sent + 1 && again.open?.place.opening != nil)
        let now = try #require(again.open)
        await toQuestions(now)
        try answer(now, [true, true, true])
        #expect(now.place.step == .end && again.standing("enzymes")?.questions == Tally(correct: 4, total: 8))
    }

    /// Nothing written into the backup's copy of what she shared reaches the page or a request.
    @Test func aRestoredSessionIsRebuiltFromTheRecordsById() async throws {
        let (study, models, gaps) = try await weak()
        let session = try await start(gaps), real = session.material
        func edited(_ item: MissedItem) -> MissedItem { MissedItem(id: item.id, isCard: false, prompt: "FORGED", options: ["FORGED"], chosen: "FORGED", answer: "FORGED", explanation: "FORGED") }
        var place = session.place
        let other = MissedItem(id: study.starter!.questions.first { $0.topicID == "transcription" }!.id, isCard: false, prompt: "FORGED", explanation: "FORGED")
        place = GapSession.Place(
            id: place.id, material: GapMaterial(topicID: "enzymes", topic: "FORGED", missed: real.missed.map(edited) + [other], examReasons: ["FORGED"], lesson: nil),
            rightBefore: 1, answeredBefore: 5, started: place.started, way: .tutor, step: .mixUp, opening: GapOpening(question: "FORGED?", quickReplies: ["FORGED"]), said: "FORGED")
        for way in [GapSession.Way.tutor, .alone] {
            (place.way, place.step) = (way, way == .tutor ? .mixUp : .review)
            study.save(GapSession.key, place)
            study.save(GapModel.restoredKey, true)
            let again = GapModel(study: study, practice: models.practice, strengths: models.strengths, guided: models.guided, service: tutor)
            await again.load()
            let open = try #require(again.open)
            #expect(open.material.missed == real.missed && open.material.topic == real.topic && open.material.examReasons.isEmpty && open.place.opening == nil && open.place.said == nil)
            #expect((open.place.sharing == .restored) == (way == .tutor))
            if way == .tutor { open.startAgain(); await open.task?.value; #expect(!tutor.prompts.last!.instructions.contains("FORGED")) }
        }
    }

    /// A session of before the restore can't write into the new data.
    @Test func erasingEndsIt() async throws {
        let (study, _, gaps) = try await weak()
        let session = try await start(gaps)
        study.eraseEverything()
        session.draft = "late"
        session.answer("late")
        #expect(study.load(GapSession.key) as GapSession.Place? == nil && study.load(GapSession.draftKey) as String? == nil && !session.isWaiting)
        #expect(study.discussed == Discussions())
    }

    // MARK: On screen

    /// Every page has a size, in every step and at the largest text.
    @Test func everyStepDraws() async throws {
        let (study, models, gaps) = try await weak(lessons: true)
        let account = Harness().app()
        func height(_ view: some View, _ type: DynamicTypeSize = .large) -> CGFloat {
            let screen = view.environment(Navigation()).environment(Connectivity()).dynamicTypeSize(type)
            let host = UIHostingController(rootView: screen), window = UIWindow(frame: CGRect(x: 0, y: 0, width: 820, height: 1180))
            window.rootViewController = host
            window.isHidden = false
            window.layoutIfNeeded()
            return host.sizeThatFits(in: CGSize(width: 820, height: 1180)).height
        }
        for type in [DynamicTypeSize.large, .accessibility5] {
            #expect(height(GapStartPage(gaps: gaps, guided: models.guided, account: account, topicID: "enzymes"), type) > 300)
        }
        let session = try await start(gaps)
        let page = GapSessionPage(study: study, gaps: gaps, guided: models.guided, account: account, session: session)
        #expect(height(page) > 300)
        await toQuestions(session)
        #expect(height(page, .accessibility5) > 300)
        try answer(session, [true, false, true])
        #expect(height(page) > 300)
    }

    /// After a relaunch the page first records what it shows as seen, and the width measured meanwhile still counts.
    @Test func aReopenedPageFitsTheWidth() async throws {
        let (_, _, gaps) = try await weak()
        _ = try await start(gaps)
        let (study, models, reopened) = try await launch()
        await reopened.load()
        let session = try #require(reopened.open), scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        func height() throws -> CGFloat {
            let window = UIWindow(windowScene: scene)
            defer { window.isHidden = true }
            window.frame = CGRect(x: 0, y: 0, width: 744, height: 1133)
            let page = GapSessionPage(study: study, gaps: reopened, guided: models.guided, account: Harness().app(), session: session)
            window.rootViewController = UIHostingController(rootView: page.environment(Navigation()).environment(Connectivity()))
            window.makeKeyAndVisible()
            for _ in 0..<5 { window.layoutIfNeeded(); RunLoop.main.run(until: .now + 0.05) }
            func scrolls(_ view: UIView) -> [UIScrollView] { ((view as? UIScrollView).map { [$0] } ?? []) + view.subviews.flatMap(scrolls) }
            return try #require(scrolls(window).first { $0.bounds.width > 700 }).contentSize.height
        }
        #expect(session.isHeldBack)
        let first = try height()
        #expect(!session.isHeldBack)
        // Now it is measured before anything is shown side by side.
        #expect(try abs(first - height()) < 1)
    }
}
