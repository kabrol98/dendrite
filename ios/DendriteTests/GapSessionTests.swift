import DendriteCore
import DendriteStoreSQLite
import Foundation
import SwiftUI
import Testing
import UIKit
@testable import Dendrite

/// Replies with a script, one entry per request, and with the demo's good reply once it is used up.
@MainActor private final class GapTutor: TutorService {
    enum Reply { case text(String), fields([String: Any]), failure(any Error), hang }
    var script: [Reply] = []
    private(set) var prompts: [ChatPrompt] = []
    var names: [String] { prompts.map { $0.format?.name ?? "" } }

    func reply(to chat: ChatPrompt, onText: @escaping @MainActor (String) -> Void) async throws {
        prompts.append(chat)
        let name = try #require(chat.format?.name)
        switch script.isEmpty ? .fields(MockProvider.goodGapReply(name)!) : script.removeFirst() {
        case .text(let text): onText(text)
        case .fields(let fields): onText(String(decoding: MockProvider.json(fields), as: UTF8.self))
        case .failure(let error): throw error
        case .hang: try await Task.sleep(for: .seconds(600))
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

    @Test func todayOffersTheWeakestTopicWithItsOwnNumbers() async throws {
        let (_, models, gaps) = try await launch()
        #expect(gaps.suggestion == nil)
        try practice(models, "enzymes", [true, true, false, false, false])
        try log("enzymes", .reasoningSlip)
        let again = try await launch()
        let offer = try #require(again.gaps.suggestion)
        #expect(offer.kind == .work && offer.id == "enzymes" && offer.evidence == "2 of 5 questions right, without help." && offer.start == "Work on it" && offer.time == "About 15 min")
        #expect(offer.exam == "1 missed on a practice exam: reasoning slip.")
    }

    @Test func notTodayHidesItOnTodayOnlyAndUntilTomorrow() async throws {
        let (_, _, gaps) = try await weak()
        gaps.notToday(try #require(gaps.suggestion))
        #expect(gaps.suggestion == nil && gaps.offer(on: "enzymes")?.kind == .work && gaps.notice?.contains("hidden until tomorrow") == true)
        let again = try await launch().gaps
        #expect(again.suggestion == nil)
        clock.advance(days: 1)
        let tomorrow = try await launch().gaps
        #expect(tomorrow.suggestion?.id == "enzymes")
    }

    @Test func aTopicMissedOnAnExamWithTooFewAnswersIsChecked() async throws {
        let first = try await launch()
        try practice(first.models, "enzymes", [true, false])
        try log("enzymes", .didNotKnow)
        let (_, _, gaps) = try await launch()
        let offer = try #require(gaps.suggestion)
        #expect(offer.kind == .check && offer.start == "Answer 3 questions" && offer.evidence == "1 of 2 questions right without help. Dendrite needs 5 answers to say more.")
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
        for body in bodies {
            #expect(body.contains("\"store\":false") && body.contains("\"strict\":true") && body.contains("How enzymes work") && body.contains("Ivy") && !body.contains("input_image"))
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

    @Test func nothingIsSentBeforeShareAndStartOrWithoutTheTutor() async throws {
        let (_, _, gaps) = try await weak(lessons: true)
        _ = (gaps.suggestion, gaps.offer(on: "enzymes"), gaps.firstRequest(try #require(gaps.material("enzymes"))))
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
        guard case .message(let text, canRetry: false) = session.trouble else { Issue.record("\(String(describing: session.trouble))"); return }
        #expect(!text.isEmpty && harness.requests("/responses").count == 3)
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
        #expect(GapWording.change(standing, rightBefore: session.place.rightBefore, answeredBefore: session.place.answeredBefore, startedToday: session.startedToday, answered: 3)
            == "3 of 8 questions right. Before today it was 1 of 5. It stays at Needs work until 60% are right.")
        // The right ones come back in a week although they were right the first time.
        #expect(session.comingBack == .init(now: 0, tomorrow: 5, later: 0, cards: 0, inAWeek: 2))
        #expect(gaps.suggestion == nil && gaps.offer(on: "enzymes") == nil, "once a day")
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
        #expect(session.comingBack.tomorrow == 7 && GapWording.change(standing, rightBefore: 1, answeredBefore: 8, startedToday: true, answered: 0).hasSuffix("nothing has changed yet: 1 of 8 questions right."))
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
        let prompt = GapPrompt(try #require(gaps.material("enzymes")), .init())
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
        let prompt = GapPrompt(try #require(gaps.material("enzymes")), .init())
        func reply(_ text: String) throws -> String { try prompt.reply(String(decoding: MockProvider.json(["reply": text]), as: UTF8.self)) }
        #expect(try reply("That is right. Does that help?") == "That is right.")
        #expect(try reply("That is right. Is it? Does 2.5 help?") == "That is right.")
        #expect(throws: GapFault.self) { try reply("Does that help?") }
        #expect(throws: GapFault.self) { try reply("You’ve mastered this topic.") }
        #expect(throws: GapFault.self) { try reply("You have really mastered this.") }
        #expect(throws: GapFault.self) { try reply("Your score is high.") }
        #expect(try reply("You are right that the row grows.") == "You are right that the row grows.")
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
        let open = try #require(after.open)
        #expect(open.place == session.place && open.draft == "half an answer" && other.study.discussed == study.discussed)
        open.nextIdea(); open.nextIdea()
        try answer(open, [true, true, true])
        #expect(open.place.step == .end && after.standing("enzymes")?.questions == Tally(correct: 4, total: 8))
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
            #expect(height(GapTodayCard(gaps: gaps, guided: models.guided), type) > 80)
        }
        let session = try await start(gaps)
        let page = GapSessionPage(study: study, gaps: gaps, guided: models.guided, account: account, session: session)
        #expect(height(page) > 300 && height(GapTodayCard(gaps: gaps, guided: models.guided)) > 60)
        await toQuestions(session)
        #expect(height(page, .accessibility5) > 300)
        try answer(session, [true, false, true])
        #expect(height(page) > 300)
    }
}
