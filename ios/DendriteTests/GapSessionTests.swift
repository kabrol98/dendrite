import DendriteCore
import DendriteStoreSQLite
import Foundation
import SwiftUI
import Testing
import UIKit
@testable import Dendrite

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
        all.models.finishTours()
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

    // MARK: In Your week

    private func week(_ study: StudyModel, _ models: ScreenModels, _ gaps: GapModel) -> WeekModel {
        WeekModel(study: study, exams: models.exams, sessions: models.practice, recall: models.plan, guided: models.guided, session: models.session, gaps: gaps)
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

    private enum Box: CaseIterable { case guess, instead, answer, side }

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
