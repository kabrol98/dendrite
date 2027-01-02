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

    // MARK: Your week

    /// The first unused question of each topic, which a check-up takes.
    private func firsts(_ s: Screens) -> [String] { Dictionary(grouping: s.practice.bank.unused, by: \.topicID).values.map { $0[0].id } }
}
