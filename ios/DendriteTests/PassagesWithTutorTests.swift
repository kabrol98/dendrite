import DendriteCore
import DendriteStoreSQLite
import Foundation
import SwiftUI
import Testing
import UIKit
@testable import Dendrite

/// Answers like the demo, and keeps what was sent. `during` runs while a request is on its way.
@MainActor private final class Listener: TutorService {
    var signInID: String? = "made-up"
    private(set) var prompts: [ChatPrompt] = []
    var during: () throws -> Void = {}
    func reply(to chat: ChatPrompt, willSend: @escaping @MainActor () throws -> Void, onText: @escaping @MainActor (String) -> Void) async throws {
        try willSend()
        prompts.append(chat)
        try during()
        onText(String(decoding: MockProvider.json(MockProvider.goodGapReply(try #require(chat.format?.name))!), as: UTF8.self))
    }
}

/// What passages and timed sections must keep from a tutor session, Your week and a check-up, and the other way round, on the passages that ship and five sums for each topic.
@MainActor final class PassagesWithTutorTests {
    private static let starter: StarterBank = {
        var starter = try! StarterBank.fullDemo()
        starter.addShippedPassages()
        return starter
    }()
    private let clock = StudyClock()
    private let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    private let tutor = Listener()

    init() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: folder) }

    private struct Screens: CustomTestStringConvertible {
        /// Otherwise a failure prints everything it holds.
        nonisolated var testDescription: String { "screens" }
        let study: StudyModel, models: ScreenModels, gaps: GapModel; @MainActor var practice: PracticeModel { models.practice }
    }

    /// Opening the same name again is a relaunch.
    private func launch(_ name: String = "live") throws -> Screens {
        screens(try StudyModel(
            store: SQLiteStudyStore(path: folder.appending(path: name + ".sqlite").path(percentEncoded: false)), deck: StudyModel.bundledDeck(), starter: Self.starter, now: { [clock] in clock.now }))
    }
    private func screens(_ study: StudyModel) -> Screens {
        let models = ScreenModels(study: study, account: Harness().app())
        return Screens(study: study, models: models, gaps: GapModel(study: study, practice: models.practice, strengths: models.strengths, guided: models.guided, service: tutor))
    }

    /// The topic with most questions in passages, and those questions.
    private func onPassages() throws -> (topic: String, questions: [Passage.Question]) {
        let all = Dictionary(grouping: Self.starter.passages.flatMap(\.questions), by: \.topicID)
        let most = try #require(all.max { ($0.value.count, $0.key) < ($1.value.count, $1.key) })
        try #require(most.value.count >= 6)
        return (most.key, most.value)
    }
    private func wrong(_ content: SessionQuestion) -> String { content.options.first { $0.id != content.keyID }!.id }

    /// A finished passage session with these questions answered wrong.
    private func miss(_ s: Screens, _ questions: some Collection<Passage.Question>) throws {
        var session = PassageSession(id: UUID().uuidString, kind: .practice, section: "BB", started: clock.now)
        try s.study.store.startPassages(session, reserving: session.reserve([], questionIDs: questions.map(\.id)))
        for question in questions {
            try s.study.store.savePassages(session, use: QuestionUse(sessionID: session.id, questionID: question.id, optionID: wrong(question.content), used: clock.now), hiding: nil)
        }
        session.ended = clock.now
        try s.study.store.savePassages(session, use: nil, hiding: nil)
        s.practice.reload()
    }

    private func answer(_ s: Screens, _ topic: String, _ answers: [Bool]) throws {
        s.practice.start(topic, .freestyle)
        for isRight in answers {
            let content = try #require(s.practice.question).content
            s.practice.answer(isRight ? content.keyID : wrong(content))
            s.practice.next()
        }
        s.practice.finish()
        s.practice.closeReport()
        clock.advance(minutes: 5)
    }

    /// Opens a timed section on these single questions.
    private func section(_ s: Screens, _ ids: [String]) throws -> PassageSession {
        let session = PassageSession(id: UUID().uuidString, kind: .timed, section: "BB", limitMilliseconds: 60_000, started: clock.now)
        try s.study.store.startPassages(session, reserving: session.reserve([], questionIDs: ids))
        s.practice.reload()
        return session
    }
    private func end(_ s: Screens, _ session: PassageSession) throws {
        var session = session
        session.ended = clock.now
        try s.study.store.savePassages(session, use: nil, hiding: nil)
        s.practice.reload()
    }

    // MARK: What a tutor session goes over

    @Test func aTopicMissedOnlyOnPassagesIsNotOffered() throws {
        let s = try launch(), (topic, questions) = try onPassages()
        try miss(s, questions.prefix(5))
        #expect(s.gaps.standing(topic)?.strength == .needsWork && s.gaps.standing(topic)?.questions == Tally(correct: 0, total: 5), "they still count for the label")
        #expect(s.gaps.offer(on: topic) == nil && s.gaps.toPlan.isEmpty && s.gaps.material(topic) == nil)
        clock.advance(days: 1)
        #expect(s.gaps.offer(on: topic) == nil, "nor once they are due")
    }

    @Test func passageQuestionsAreLeftOutAndTheCountsSaySo() async throws {
        let s = try launch(), (topic, questions) = try onPassages()
        try miss(s, questions.prefix(4))
        try answer(s, topic, [true, false, false])
        let offer = try #require(s.gaps.offer(on: topic)), material = try #require(s.gaps.material(topic))
        #expect(material.missed.count == 2 && material.count == "2 questions" && material.missed.allSatisfy { Passage.id(ofQuestion: $0.id) == nil })
        #expect(offer.evidence == "1 of 7 questions right, without help. 4 missed on science passages come back in study sessions instead, with the passage.")
        #expect(offer.newQuestions == 2 && s.gaps.newCount(topic) == 2)
        #expect(s.gaps.sharing.agree())
        #expect(s.gaps.start(material, .tutor))
        let session = try #require(s.gaps.session)
        session.opened()
        await session.task?.value
        let sent = GapSharedSheet.exact(try #require(tutor.prompts.first))
        #expect(tutor.prompts.count == 1 && questions.allSatisfy { !sent.contains($0.content.prompt) })
        session.goOverAlone()
        while session.place.step == .review { session.nextItem() }
        #expect(session.run?.ids.count == 2 && session.run?.ids.allSatisfy { Passage.id(ofQuestion: $0) == nil } == true)
        #expect(session.comingBack.tomorrow == 2)
    }

    /// Her questions would look gone, and the session would end.
    @Test func aTutorSessionStaysWhileTheAnswersCannotBeRead() async throws {
        let store = FailingStore(), study = try StudyModel(store: store, deck: StudyModel.bundledDeck(), starter: Self.starter, now: { [clock] in clock.now })
        let s = screens(study), topic = "enzymes"
        try answer(s, topic, [false, false])
        let hasStarted = s.gaps.start(try #require(s.gaps.material(topic)), .alone)
        #expect(hasStarted)
        let session = try #require(s.gaps.session)
        while session.place.step == .review { session.nextItem() }
        let hasQuestions = session.place.step == .questions && session.place.questions?.isEmpty == false
        #expect(hasQuestions)
        store.failsToReadPassages = true
        let later = screens(study), open = try #require(later.gaps.session)
        open.opened()
        open.sideDraft = "half a thought"
        // As the Finish key does, and the end of a lesson.
        open.finish()
        later.gaps.finished(open)
        open.hideQuestion()
        let isKept = open.place.questions == session.place.questions && open.place.step == .questions && open.isCovered
        let isSaved = try store.setting(GapSession.key) != nil && store.setting(GapSession.sideDraftKey) != nil && later.gaps.open != nil
        #expect(isKept && isSaved)
        store.failsToReadPassages = false
        try await wait(for: "the answers") { !later.practice.isUnreadable }
        open.opened()
        let isKeptAndShown = open.place.questions == session.place.questions && open.run?.question != nil
        #expect(isKeptAndShown)
    }

    /// A sheet stays open over the locked page, so midnight counts for it too.
    @Test(arguments: [false, true]) func aQuestionLeftOpenWhileLockedIsSeenTheNextDay(cannotSave: Bool) async throws {
        let store = FailingStore(), study = try StudyModel(store: store, deck: StudyModel.bundledDeck(), starter: Self.starter, now: { [clock] in clock.now })
        let s = screens(study), navigation = Navigation()
        s.practice.start("enzymes", .freestyle)
        let id = try #require(s.practice.question).id
        s.practice.answer(wrong(try #require(s.practice.question).content))
        let answered = try #require(s.practice.answered(id))
        s.practice.finish()
        s.practice.closeReport()
        let window = try show(s, navigation)
        defer { window.isHidden = true }
        navigation.sheet = .question(answered)
        settle(window)
        store.failsToReadPassages = true
        let isLocked = s.practice.isInTimedSection
        #expect(isLocked)
        settle(window)
        store.failsToSaveSettings = cannotSave
        passMidnight(window)
        let isSeen = wasSeenToday(s, id)
        #expect(isSeen == !cannotSave)
        (store.failsToReadPassages, store.failsToSaveSettings) = (false, false)
        try await wait(for: "the lock to go") { !s.practice.isInTimedSection }
        try await wait(for: "the explanation to count as seen") { window.layoutIfNeeded(); return wasSeenToday(s, id) }
        let isOpen = navigation.sheet != nil
        #expect(isOpen)
    }

    // MARK: New questions

    @Test func newQuestionsAreNeverFromATimedSection() throws {
        let s = try launch(), topic = "enzymes", ids = s.practice.bank.questions.filter { $0.topicID == topic }.map(\.id)
        let open = try section(s, [ids[0], ids[1]])
        #expect(Set(s.gaps.newQuestions(on: topic, after: [], count: 5)) == Set(ids[2...]) && s.gaps.newCount(topic) == 3)
        try end(s, open)
        #expect(Set(s.gaps.newQuestions(on: topic, after: [], count: 5)) == Set(ids[2...]), "she may have read them")
        #expect(Set(try launch().gaps.newQuestions(on: topic, after: [], count: 5)) == Set(ids[2...]))
    }

    /// Hidden before its passage was answered, and brought back.
    @Test func newQuestionsAreNeverFromAPassage() throws {
        let s = try launch(), (topic, questions) = try onPassages()
        try s.study.store.setFlag(questions[0].id, clock.now)
        s.practice.reload()
        s.practice.bringBack(questions[0].id)
        #expect(s.gaps.newQuestions(on: topic, after: [], count: 9).count == 5)
    }

    @Test func aSectionLeavesTheNewQuestionsOfAnOpenTutorSession() throws {
        let s = try launch()
        try answer(s, "enzymes", [false, false, false, false])
        let missed = try #require(s.practice.bank.reviews(at: clock.now).first).question, last = try #require(s.practice.bank.unused.first { $0.topicID == "enzymes" })
        // Four answers are too few for an offer, so this makes the material itself.
        let item = try #require(MissedItems(study: s.study, bank: s.practice.bank, lessons: [], ideas: []).item(.question(missed.id)))
        #expect(s.gaps.start(GapMaterial(topicID: "enzymes", topic: "Enzymes", missed: [item], examReasons: [], lesson: nil), .alone))
        s.gaps.session?.startQuestions()
        #expect(s.gaps.session?.run?.ids == [last.id])
        // With only 15 others left, a section would almost surely need it.
        let rest = s.practice.bank.unused.filter { $0.id != last.id && $0.id.hasPrefix("10") == false && "123".contains($0.id.first!) }.dropFirst(15)
        let used = PracticeSession(id: "used", topicID: PracticeSession.allTopics, length: .freestyle, started: clock.now, ended: clock.now)
        for question in rest { try s.study.store.saveSession(used, use: QuestionUse(sessionID: used.id, questionID: question.id, optionID: question.content.keyID, used: clock.now), hiding: nil) }
        s.practice.reload()
        let timed = TimedSectionModel(practice: s.practice)
        timed.appeared()
        timed.choose(.bioBiochem)
        #expect(timed.left(.bioBiochem, .full) == 1)
        timed.start()
        #expect(timed.screen == .running && timed.items.count == 59 && !timed.items.contains { $0.id == last.id })
        timed.end()
        s.gaps.session?.opened()
        #expect(s.gaps.session?.run?.question?.id == last.id, "it goes on with the same one")
    }

    // MARK: While a section is open

    @Test func anOpenTutorSessionWaitsForTheSectionAndThenContinues() async throws {
        let s = try launch(), topic = "enzymes"
        try answer(s, topic, [false, false, false, false, false])
        let material = try #require(s.gaps.material(topic))
        #expect(s.gaps.sharing.agree())
        #expect(s.gaps.start(material, .tutor))
        let session = try #require(s.gaps.session), held = try #require(s.practice.bank.unused.first { $0.topicID == "protein_structure" })
        session.opened()
        await session.task?.value
        #expect(tutor.prompts.count == 1 && session.place.opening != nil)
        // A section opens before her answer goes out.
        session.answer("I guessed")
        let open = try section(s, [held.id])
        await session.task?.value
        #expect(tutor.prompts.count == 1 && session.pendingText == "I guessed" && !session.isWaiting && session.trouble == nil)
        session.tryAgain()
        session.opened()
        await session.task?.value
        #expect(tutor.prompts.count == 1 && !s.gaps.start(material, .tutor) && s.gaps.session === session, "nor can another one start")
        try end(s, open)
        session.opened()
        await session.task?.value
        #expect(tutor.prompts.count == 2 && session.place.guess != nil && session.place.said == "I guessed")
        session.opened()
        await session.task?.value
        #expect(tutor.prompts.count == 2, "only once")
    }

    /// The app's own check right before sending, which the request can reach after a slow sign-in.
    @Test func whatTheAppHoldsBackIsSentAfterwards() async throws {
        let s = try launch(), held = try #require(s.practice.bank.unused.first { $0.topicID == "protein_structure" })
        try answer(s, "enzymes", [false, false, false, false, false])
        #expect(s.gaps.sharing.agree())
        #expect(s.gaps.start(try #require(s.gaps.material("enzymes")), .tutor))
        let session = try #require(s.gaps.session)
        var open: PassageSession?
        tutor.during = { [self] in open = try section(s, [held.id]); throw Failure(.app, .busy) }
        session.opened()
        await session.task?.value
        #expect(session.isStuck && session.trouble == nil)
        tutor.during = {}
        try end(s, try #require(open))
        session.opened()
        await session.task?.value
        #expect(session.place.opening != nil && tutor.prompts.count == 2)
    }

    // MARK: Seeing an answer again

    /// A section with one answer wrong, left closed for some days.
    private func missedInASection(_ s: Screens) throws -> (timed: TimedSectionModel, missed: TimedSectionModel.Item) {
        let timed = TimedSectionModel(practice: s.practice)
        timed.appeared()
        timed.choose(.bioBiochem)
        timed.start()
        let missed = try #require(timed.item)
        timed.pick(wrong(missed.content))
        timed.end()
        timed.review(missed)
        #expect(s.study.discussed == Discussions(), "answered today, so nothing more to note")
        timed.closeResults()
        clock.advance(days: 3)
        s.practice.refresh()
        return (timed, missed)
    }

    @Test func reviewingASectionHoldsTheQuestionBackUntilTomorrow() throws {
        let s = try launch(), (timed, missed) = try missedInASection(s), before = s.gaps.standing(missed.topicID)?.questions
        #expect(s.practice.dueCount == 1)
        // A study session is asking it while she looks it up.
        s.practice.startReview()
        #expect(s.practice.question?.id == missed.id)
        timed.appeared()
        timed.open(try #require(timed.past.first).session)
        #expect(timed.comingBack?.now == 1)
        timed.review(missed)
        #expect(timed.comesBack(missed) && timed.comingBack?.now == 0 && timed.comingBack?.from == clock.now.localDay.adding(days: 1))
        s.practice.answer(missed.content.keyID)
        s.practice.finish()
        #expect(s.practice.report?.items.map(\.result) == [.seen] && s.practice.report?.review == Tally(correct: 0, total: 1))
        for screens in [s, try launch()] {
            let bank = screens.practice.bank
            #expect(bank.reviews(at: clock.now).map(\.daysAway) == [1] && bank.answeredRight { _ in true }.isEmpty && screens.gaps.standing(missed.topicID)?.questions == before)
            #expect(screens.study.goalRecord().bank?.reviews(at: clock.now).map(\.daysAway) == [1])
        }
        s.practice.closeReport()
        clock.advance(days: 1)
        s.practice.startReview()
        s.practice.answer(missed.content.keyID)
        s.practice.finish()
        #expect(s.practice.bank.reviews(at: clock.now).isEmpty && s.gaps.standing(missed.topicID)?.questions.correct == (before?.correct ?? 0) + 1, "the next day it counts")
    }

    @Test func aPassageReadAgainHoldsItsQuestionsBack() throws {
        let s = try launch(), passages = s.models.passages
        passages.start()
        let first = try #require(passages.question)
        passages.pick(wrong(first.content))
        passages.check()
        #expect(s.study.discussed == Discussions())
        clock.advance(days: 1)
        s.practice.refresh()
        #expect(s.practice.dueCount == 1)
        // The passage is still open at the explanation.
        let later = try launch()
        later.models.passages.appeared()
        #expect(later.practice.dueCount == 0 && later.study.discussed.last(first.id)?.localDay == clock.now.localDay)
        later.models.passages.finish()
        #expect(later.models.passages.comingBack?.count == 1 && later.models.passages.comingBack?.from == clock.now.localDay.adding(days: 1))
        clock.advance(days: 1)
        later.practice.refresh()
        #expect(later.practice.dueCount == 1)
    }

    /// An ordinary session's report shows them too.
    @Test func anOldReportHoldsItsQuestionsBack() throws {
        let s = try launch()
        try answer(s, "enzymes", [false, true])
        s.practice.showLastReport()
        #expect(s.study.discussed == Discussions(), "answered today, so nothing more to note")
        s.practice.closeReport()
        clock.advance(days: 1)
        s.practice.refresh()
        #expect(s.practice.dueCount == 1)
        s.practice.showLastReport()
        #expect(s.practice.dueCount == 0 && s.practice.report?.items.map(\.result) == [.wrong, .right], "the report itself stays the same")
        clock.advance(days: 1)
        s.practice.closeReport()
        #expect(s.practice.dueCount == 1)
        // One left open overnight.
        s.practice.showLastReport()
        clock.advance(days: 1)
        s.practice.disappeared()
        s.practice.appeared()
        #expect(s.practice.dueCount == 0)
    }

    /// The whole app on one screen.
    private func show(_ s: Screens, _ navigation: Navigation) throws -> UIWindow {
        s.models.finishTours()
        let window = UIWindow(windowScene: try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first))
        window.rootViewController = UIHostingController(rootView: RootView(study: s.study, account: Harness().app(), navigation: navigation, models: s.models))
        window.makeKeyAndVisible()
        settle(window)
        return window
    }
    private func settle(_ window: UIWindow) { for _ in 0..<5 { window.layoutIfNeeded(); RunLoop.main.run(until: .now + 0.05) } }
    private func passMidnight(_ window: UIWindow) {
        clock.advance(days: 1)
        NotificationCenter.default.post(name: UIApplication.significantTimeChangeNotification, object: nil)
        settle(window)
    }
    private func wasSeenToday(_ s: Screens, _ id: String) -> Bool { s.study.discussed.last(id).map { clock.now.days(since: $0) == 0 } ?? false }

    @Test func openingASectionDoesNotCountAPassageThatIsNotOnScreen() throws {
        let s = try launch(), passages = s.models.passages, navigation = Navigation()
        passages.start()
        passages.pick(wrong(try #require(passages.question).content))
        passages.check()
        clock.advance(days: 1)
        let window = try show(s, navigation)
        defer { window.isHidden = true }
        s.models.timed.appeared()
        s.models.timed.start()
        settle(window)
        #expect(s.models.timed.screen == .running && passages.record.sessions.count == 2, "the passages know what the section used")
        s.models.timed.end()
        settle(window)
        s.practice.refresh()
        #expect(s.study.discussed == Discussions() && s.practice.dueCount == 1)
    }

    /// Each of these gives an answer away again the next morning.
    @Test func whatStaysOpenOvernightIsSeenTheNextDayToo() throws {
        let s = try launch(), navigation = Navigation(), window = try show(s, navigation)
        defer { window.isHidden = true }
        // A passage's explanation.
        let passages = s.models.passages
        navigation.openPassages()
        passages.start()
        let first = try #require(passages.question)
        passages.pick(wrong(first.content))
        passages.check()
        settle(window)
        passMidnight(window)
        #expect(wasSeenToday(s, first.id) && s.practice.bank.reviews(at: clock.now).map(\.daysAway) == [1])
        // Left for another screen, it isn't there any more.
        navigation.destination = .progress
        settle(window)
        passMidnight(window)
        #expect(!wasSeenToday(s, first.id))

        // A study session's.
        navigation.openPractice()
        settle(window)
        s.practice.start("enzymes", .freestyle)
        let second = try #require(s.practice.question)
        s.practice.answer(wrong(second.content))
        settle(window)
        passMidnight(window)
        #expect(wasSeenToday(s, second.id))
        // Its report, a day after it ended.
        s.practice.finish()
        settle(window)
        #expect(s.practice.screen == .report)
        passMidnight(window)
        #expect(wasSeenToday(s, second.id))
        s.practice.closeReport()

        // A question in a section's review.
        navigation.openTimed()
        s.models.timed.appeared()
        s.models.timed.start()
        let third = try #require(s.models.timed.item)
        s.models.timed.pick(wrong(third.content))
        s.models.timed.end()
        s.models.timed.review(third)
        settle(window)
        passMidnight(window)
        #expect(wasSeenToday(s, third.id) && s.models.timed.comingBack?.now == 0)
    }

    @Test func whatSheGoesOverOvernightIsSeenTheNextDayToo() throws {
        let s = try launch(), navigation = Navigation(), window = try show(s, navigation)
        defer { window.isHidden = true }
        try answer(s, "enzymes", [false, false, false, false, false])
        #expect(s.models.gaps.start(try #require(s.gaps.material("enzymes")), .alone))
        let item = try #require(s.models.gaps.session?.item)
        navigation.destination = .tutor
        navigation.openGapStart("enzymes")
        navigation.startGap()
        settle(window)
        #expect(navigation.screen == .gap && wasSeenToday(s, item.id))
        passMidnight(window)
        #expect(wasSeenToday(s, item.id))
    }

    /// "See exactly what's sent" holds the right answers.
    @Test func whatIsSentLeftOpenOvernightIsSeenTheNextDayToo() throws {
        let s = try launch(), gaps = s.models.gaps, navigation = Navigation(), window = try show(s, navigation)
        defer { window.isHidden = true }
        try answer(s, "enzymes", [false, false, false, false, false])
        navigation.openGapStart("enzymes")
        settle(window)
        let material = try #require(gaps.material("enzymes")), ids = material.missed.map(\.id), isShown = gaps.shown(material) != nil
        func state() -> (seen: Int, due: Int) { (ids.count { wasSeenToday(s, $0) }, s.practice.dueCount) }
        passMidnight(window)
        let open = state()
        #expect(isShown && ids.count == 5 && open == (5, 0))
        // Closed, it isn't on screen any more.
        gaps.closedShown()
        passMidnight(window)
        let closed = state()
        #expect(closed == (0, 5))
    }

    /// A few new questions to see whether there is a gap. Each keeps its explanation on screen until she goes on.
    @Test func aCheckedNewQuestionLeftOpenIsSeenTheNextDayToo() throws {
        let s = try launch(), gaps = s.models.gaps, navigation = Navigation(), window = try show(s, navigation)
        defer { window.isHidden = true }
        // The demo has five sums for each topic, so two are still new.
        try answer(s, "enzymes", [false, false, false])
        navigation.open(GapModel.Offer(kind: .check, standing: try #require(gaps.standing("enzymes")), newQuestions: 2))
        settle(window)
        let run = try #require(gaps.checking), ids = run.ids
        func seen(_ id: String) -> Bool { passMidnight(window); return wasSeenToday(s, id) }
        func check() { if let content = run.question?.content { run.pick(wrong(content)); run.check(); settle(window) } }
        let unanswered = seen(ids[0])
        #expect(ids.count == 2 && !unanswered, "nothing was shown yet")
        check()
        let checked = seen(ids[0])
        #expect(checked)
        _ = run.next()
        settle(window)
        let gone = seen(ids[0])
        #expect(!gone)
        check()
        let last = seen(ids[1])
        #expect(last)
        // Her results don't show it.
        _ = run.next()
        settle(window)
        let over = seen(ids[1])
        #expect(!over)
    }

    @Test func aCheckedQuestionInWorkOnAGapIsSeenTheNextDayToo() throws {
        let s = try launch(), gaps = s.models.gaps, navigation = Navigation(), window = try show(s, navigation)
        defer { window.isHidden = true }
        try answer(s, "enzymes", [false, false, false])
        let material = try #require(gaps.material("enzymes")), isStarted = gaps.start(material, .alone)
        let session = try #require(gaps.session)
        func open() { navigation.openGapStart("enzymes"); navigation.startGap(); settle(window) }
        open()
        for _ in material.missed { session.nextItem() }
        let run = try #require(session.run), question = try #require(run.question)
        func seen(midnight: Bool = true) -> Bool { if midnight { passMidnight(window) } else { settle(window) }; return wasSeenToday(s, question.id) }
        let unanswered = seen()
        #expect(isStarted && !unanswered)
        run.pick(wrong(question.content))
        run.check()
        settle(window)
        let checked = seen(), isDue = s.practice.bank.reviews(at: clock.now).contains { $0.question.id == question.id && $0.isDue }
        #expect(checked && !isDue)
        // Away from the page over midnight, and back to it the next day.
        navigation.destination = .progress
        settle(window)
        let away = seen()
        open()
        let back = seen(midnight: false)
        #expect(!away && back)
        // At the end its explanation opens over the page.
        session.nextQuestion()
        if let next = run.question, run.answer == nil { run.pick(wrong(next.content)); run.check() }
        session.nextQuestion()
        let isOver = session.place.step == .end, missed = try #require(run.wrong.first { $0.content.id == question.id }), closed = seen()
        navigation.sheet = .question(missed)
        let opened = seen(midnight: false), overnight = seen()
        #expect(isOver && !closed && opened && overnight)
    }

    /// Missed after midnight in New York, which is still the day before in Los Angeles. What she reads there the next morning is a new day's.
    @Test func travelDoesNotHideThatADayPassed() throws {
        let s = try launch()
        clock.date = try Date("2026-12-31T05:30:00Z", strategy: .iso8601)
        try answer(s, "enzymes", [false, false, false, false, false])
        let missed = try #require(s.practice.bank.reviews(at: clock.now).first).question, session = s.gaps
        #expect(session.start(try #require(s.gaps.material("enzymes")), .alone))
        session.session?.opened()
        let item = try #require(session.session?.item.id)
        clock.zone = try #require(TimeZone(identifier: "America/Los_Angeles"))
        #expect(s.practice.bank.reviews(at: clock.now).allSatisfy { !$0.isDue }, "the same evening")
        clock.date = try Date("2026-12-31T18:00:00Z", strategy: .iso8601)
        session.session?.opened()
        s.practice.showedAnswers([missed.id])
        #expect(wasSeenToday(s, item) && wasSeenToday(s, missed.id))
        #expect(s.practice.bank.reviews(at: clock.now).first { $0.question.id == missed.id }?.daysAway == 1)
    }

    // MARK: Your week

    /// The first unused question of each topic, which a check-up takes.
    private func firsts(_ s: Screens) -> [String] { Dictionary(grouping: s.practice.bank.unused, by: \.topicID).values.map { $0[0].id } }

    @Test func aCheckUpAndATimedSectionNeverShareAQuestion() async throws {
        let s = try launch(), navigation = Navigation(), pool = { [clock] in
            _ = clock
            return Set(ExamSection.allCases.filter(\.hasTopics).flatMap { SectionPool($0, passages: [], record: try! s.study.store.passages(), bank: s.practice.bank, syllabus: Self.starter.syllabus).questions.map(\.id) })
        }
        let all = pool()
        // A section had everything the check-up would take.
        let taken = firsts(s), open = try section(s, taken)
        await s.models.week.startCheckUp(navigation)
        #expect(s.practice.session == nil && navigation.screen == .timed, "not while it is open")
        try end(s, open)
        await s.models.week.startCheckUp(navigation)
        let asked = Set(s.practice.bank.uses(in: try #require(s.practice.session?.id)).map(\.questionID))
        #expect(s.practice.session?.isCheckUp == true && asked.count == 10 && asked.isDisjoint(with: taken) && asked.allSatisfy { Passage.id(ofQuestion: $0) == nil })
        // None of them was answered, and a section leaves them all.
        #expect(all.isSuperset(of: asked) && pool() == all.subtracting(taken).subtracting(asked))
        s.practice.finish()
        #expect(pool().isDisjoint(with: asked))
    }

    @Test func missedPassageQuestionsAreInTheWeekWithTheirTimeAndOpenWithTheirPassage() async throws {
        let s = try launch(), week = s.models.week, navigation = Navigation()
        let passage = try #require(Self.starter.passages.first { Set($0.questions.map(\.topicID)).count == 1 } ?? Self.starter.passages.first)
        try miss(s, passage.questions.prefix(3))
        clock.advance(days: 1)
        s.practice.refresh()
        await week.update()
        let day = try #require(week.plan?.days.first)
        #expect(day.questions == 3 && day.passages == 1 && week.dueQuestions == 3)
        let today = week.today(day)
        #expect(today.due + today.dueIfTime == 3 && today.passages == 1 && WeekModel.due(3, passages: 1) == "3 questions, 1 passage to read again · about 6 min" && WeekModel.due(1, passages: 0) == "1 question · about 1 min")
        #expect(week.plan?.items.contains { if case .gap = $0.activity { true } else { false } } == false, "nothing to go over without the passage")
        week.startReview(navigation)
        #expect(navigation.screen == .practice && s.practice.passage?.id == passage.id)
    }

    @Test func nothingStartsWhileASectionIsOpen() async throws {
        let s = try launch(), week = s.models.week, navigation = Navigation()
        try answer(s, "enzymes", [false, false, false, false, false])
        clock.advance(days: 1)
        s.practice.refresh()
        func step() -> TodayStep { .next(lessons: [], sessions: s.practice, plan: s.models.plan, examLog: s.models.examLog) }
        #expect(step() == .reviewDue(5))
        let open = try section(s, [try #require(s.practice.bank.unused.first).id])
        #expect(step() == .timedSection && week.isInTimedSection)
        await week.update()
        #expect(try week.plan == nil && s.study.store.setting(WeekModel.key) == nil, "its questions are held, so a plan would leave them out")
        for activity in [WeekActivity.practice("enzymes"), .lesson("enzymes"), .recall("enzymes", nil), .gap("enzymes"), .checkUp] {
            navigation.openWeek()
            week.open(WeekItem(activity: activity, topic: "", why: "", goal: nil, seconds: 300, target: 1, end: nil), navigation)
            #expect(navigation.screen == .timed, "\(activity)")
        }
        week.startReview(navigation)
        #expect(s.practice.session == nil && s.gaps.open == nil)
        try end(s, open)
        #expect(step() == .reviewDue(5))
        await week.update()
        #expect(week.plan?.days[0].questions == 5)
    }

    /// Five misses, then a right answer after she saw it that day: every screen counts the misses only.
    @Test func everyScreenUsesTheSameRules() async throws {
        let s = try launch(), (topic, questions) = try onPassages()
        try miss(s, questions.prefix(5))
        clock.advance(days: 1)
        s.practice.refresh()
        s.practice.startReview()
        let seen = try #require(s.practice.question)
        s.practice.showedAnswers([seen.id])
        s.practice.answer(seen.content.keyID)
        s.practice.finish()
        s.practice.closeReport()
        clock.advance(days: 1)
        s.practice.refresh()
        await s.models.week.update()
        #expect(s.gaps.standing(topic)?.questions == Tally(correct: 0, total: 5))
        #expect(s.models.week.plan?.items.first { $0.activity.topicID == topic }?.why == "You missed 5 of your last 5 questions on this.")
        let share = s.models.share()
        await share.load()
        let shared = try #require(share.progress?.topics.first { $0.id == topic })
        #expect(shared.questionsRight == 0 && shared.questionsAnswered == 5 && share.progress?.questionsDue == 5)
        #expect(s.study.goalRecord().bank?.reviews(at: clock.now).count(where: \.isDue) == 5 && s.models.week.plan?.days[0].questions == 5)
        // What was in a section is new for none of them.
        try end(s, section(s, s.practice.bank.unused.filter { $0.topicID == topic }.map(\.id)))
        #expect(s.study.goalRecord().bank?.standing(topic, at: clock.now).unused == 0 && s.gaps.newCount(topic) == 0 && s.practice.groups.flatMap(\.topics).first { $0.id == topic }?.standing.unused == 0)
    }

    // MARK: Backups and erasing

    @Test func aBackupKeepsWhatSheSawAndBothOpenSessions() async throws {
        let old = try launch("old"), (timed, missed) = try missedInASection(old)
        let topic = try #require(Self.starter.syllabus.topics.map(\.id).first { id in id != missed.topicID && old.practice.bank.unused.count { $0.topicID == id } == 5 } )
        try answer(old, topic, [false, false, false, false, false])
        timed.appeared()
        timed.open(try #require(timed.past.first).session)
        timed.review(missed)
        #expect(old.gaps.start(try #require(old.gaps.material(topic)), .alone))
        let held = try #require(old.practice.bank.unused.first { $0.topicID != topic })
        _ = try section(old, [held.id])
        let file = folder.appending(path: "file.dendritebackup")
        try (old.study.store as! SQLiteStudyStore).writeBackup(to: file)

        let study = try launch("new").study, backup = BackupModel(study: study, folder: folder.appending(path: "work"))
        await backup.open(.success(file))
        backup.restore()
        let new = screens(study)
        // As the app does at launch: a session from a backup waits for the lessons.
        await new.gaps.load()
        #expect(backup.notice == nil && study.discussed == old.study.discussed && new.practice.isInTimedSection && new.gaps.open != nil)
        #expect(new.practice.bank.reviews(at: clock.now).first { $0.question.id == missed.id }?.daysAway == 1)
        #expect(!new.gaps.newQuestions(on: held.topicID, after: [], count: 9).contains(held.id))
        study.eraseEverything()
        let empty = screens(study)
        #expect(study.discussed == Discussions() && !empty.practice.isInTimedSection && empty.gaps.open == nil)
    }

    @Test func sharedLabelsLeaveOutTheSameAnswersAsProgress() async throws {
        let s = try launch(), (timed, missed) = try missedInASection(s)
        s.practice.startReview()
        timed.appeared()
        timed.open(try #require(timed.past.first).session)
        timed.review(missed)
        s.practice.answer(missed.content.keyID)
        s.practice.finish()
        let share = s.models.share()
        await share.load()
        let topic = try #require(share.progress?.topics.first { $0.id == missed.topicID })
        #expect(topic.questionsRight == 0 && topic.questionsAnswered == 1 && share.progress?.questionsDue == 0)
        #expect(s.practice.report?.items.map(\.result) == [.seen] && share.progress?.answers.map(\.result.rawValue) == ["wrong", "rightAfterSeeingIt"])
    }
}
