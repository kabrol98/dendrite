import DendriteCore
import DendriteStoreSQLite
import Foundation
import SwiftUI
import Testing
import UIKit
@testable import Dendrite

/// A card's answer left on screen overnight was seen on the new day too. The whole app on one screen, with the cards that ship.
@MainActor final class CardsOvernightTests {
    private let clock = StudyClock()
    private let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    private let navigation = Navigation()
    private var window: UIWindow?

    init() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    isolated deinit {
        window?.isHidden = true
        try? FileManager.default.removeItem(at: folder)
    }

    private func launch() throws -> ScreenModels {
        let syllabus = CardLibrary.bundledSyllabus()
        let study = try StudyModel(
            store: SQLiteStudyStore(path: folder.appending(path: "study.sqlite").path(percentEncoded: false)), deck: StudyModel.bundledDeck(), groups: StudyModel.bundledGroups(), starter: .demo(),
            factCards: CardLibrary.bundled(syllabus), equations: StudyModel.bundledEquations(syllabus), pathways: StudyModel.bundledPathways(syllabus), now: { [clock] in clock.now })
        return ScreenModels(study: study, account: Harness().app())
    }
    private func show(_ models: ScreenModels) throws {
        models.finishTours()
        let window = UIWindow(windowScene: try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first))
        window.rootViewController = UIHostingController(rootView: RootView(study: models.practice.study, account: Harness().app(), navigation: navigation, models: models))
        window.makeKeyAndVisible()
        self.window = window
        settle()
    }
    private func settle() { for _ in 0..<5 { window?.layoutIfNeeded(); RunLoop.main.run(until: .now + 0.05) } }
    /// Also what coming back to the app does, when no day has passed.
    private func refresh(days: Int) {
        if days > 0 { clock.advance(days: days) }
        NotificationCenter.default.post(name: UIApplication.significantTimeChangeNotification, object: nil)
        settle()
    }
    /// Which of these wait until tomorrow.
    private func held(_ models: ScreenModels, _ ids: [String]) -> [String] { ids.filter { models.practice.study.schedule?.isHeld($0, at: clock.now) == true } }
    private func due(_ models: ScreenModels, _ id: String) -> String? { models.practice.study.schedule?.pending.first { $0.cardID == id }?.dueDay.description }

    private func open(_ models: ScreenModels, _ ids: [String]) throws -> RecallSession {
        let cards = try ids.map { try #require(models.practice.study.cards.card($0)) }, session = models.session
        session.start(topicID: cards[0].topicID, cards: cards)
        navigation.openSession(cards[0].topicID)
        settle()
        return session
    }

    /// In the daily review the card waits, its due date stays, and the rest of the review goes on without it.
    @Test func anAnswerInTheReviewIsSeenTheNextDayToo() throws {
        let models = try launch(), study = models.practice.study
        let ids = try #require(study.factCards).cards.filter { $0.isCore && $0.typedItem != nil }.prefix(4).map(\.id)
        for id in ids { try study.store.append(FactReview(id: id, cardID: id, response: .typed("x", isRight: true), moment: clock.now)) }
        clock.advance(days: 1)
        let again = try launch(), review = again.review
        try show(again)
        review.startReview()
        navigation.openReview()
        settle()
        let first = try #require(review.card).id
        refresh(days: 1)
        let unanswered = held(again, ids)
        #expect(ids.contains(first) && unanswered.isEmpty, "only the question was shown")
        review.reveal()
        settle()
        // Coming back the same day changes nothing, so the retry still comes.
        refresh(days: 0)
        let sameDay = held(again, ids), before = due(again, first)
        #expect(sameDay.isEmpty)
        refresh(days: 1)
        let overnight = held(again, ids), after = due(again, first), isStillOpen = review.card?.id == first
        #expect(overnight == [first] && before == after && before != nil && isStillOpen)
        var shown: [String] = []
        review.next()
        while let card = review.card, shown.count < 80 { shown.append(card.id); review.reveal(); if review.isRevealed { review.rate(.matched) } else { review.next() } }
        let others = ids.filter { $0 != first }, missing = others.filter { !shown.contains($0) }, isRepeated = shown.contains(first)
        #expect(missing.isEmpty && !isRepeated)
        let unmoved = due(again, first)
        clock.advance(days: 1)
        again.plan.refresh()
        let isDue = again.plan.offer?.due.contains(first)
        #expect(unmoved == before && isDue == true)
    }

    /// Left for another page, it isn't on screen. Back on it the next day, it is.
    @Test func anAnswerIsSeenAgainWhenSheReturnsToIt() throws {
        let models = try launch()
        try show(models)
        models.review.startReview()
        for _ in 0..<40 where models.review.result == nil { models.review.reveal(); if models.review.isRevealed { models.review.rate(.matched) } }
        let id = try #require(models.review.card).id
        refresh(days: 1)
        let away = held(models, [id])
        navigation.openReview()
        settle()
        let isOpen = models.review.card?.id == id && models.review.result != nil, back = held(models, [id])
        #expect(away.isEmpty && isOpen && back == [id])
    }

    /// The worked steps also give away the equation's other card. The next card isn't held.
    @Test func aDrillAndAStructureInTopicPracticeAreSeenTheNextDayToo() throws {
        let models = try launch()
        try show(models)
        for ids in [["eq.ohm.solve", "eq.ohm.recall", "eq.resistivity.solve"], ["path.glycolysis.order", "path.glycolysis.hexokinase.enzyme"]] {
            let session = try open(models, ids)
            session.reveal()
            let isDone = session.result != nil, before = due(models, ids[0])
            refresh(days: 1)
            let overnight = held(models, ids), after = due(models, ids[0])
            #expect(isDone && overnight == (ids.count == 3 ? Array(ids.prefix(2)) : [ids[0]]) && before == after)
            session.next()
            let next = session.card?.id
            #expect(next == ids[1])
            session.stop(); session.close()
        }
        let study = models.practice.study
        let code = try #require(study.cards.all.first { $0.exercise == .code }).id, session = try open(models, [code])
        session.answer()
        let before = due(models, code)
        refresh(days: 1)
        let overnight = held(models, [code]), after = due(models, code)
        #expect(overnight == [code] && before == after)
    }

    /// An example shown and not rated yet. Her rating the next day is kept, and moves nothing.
    @Test func aDrawingLeftWithItsExampleIsSeenTheNextDayToo() throws {
        let models = try launch(), study = models.practice.study, ids = study.cards.all.filter { $0.exercise == .draw }.prefix(2).map(\.id)
        study.recordDrawing(ids[0], topicID: AminoAcidDeck.topicID, grade: .matched)
        clock.advance(days: 1)
        try show(models)
        let session = try open(models, ids), before = due(models, ids[0])
        session.reveal()
        refresh(days: 0)
        let sameDay = held(models, ids)
        refresh(days: 1)
        let overnight = held(models, ids)
        #expect(sameDay.isEmpty && overnight == [ids[0]])
        session.rate(.matched)
        let after = due(models, ids[0]), extra = session.extra, next = session.card?.id, rated = study.drawingGrades.count
        #expect(before == after && before != nil && extra == 1 && next == ids[1] && rated == 1)
    }

    /// The end of a session names the codes she missed.
    @Test func theCodesListedAtTheEndAreSeenTheNextDayToo() throws {
        let models = try launch(), ids = models.practice.study.cards.all.filter { $0.exercise == .code }.prefix(3).map(\.id)
        try show(models)
        let session = try open(models, ids)
        session.answerAndMoveOn(false); session.answerAndMoveOn(); session.answerAndMoveOn(false)
        settle()
        refresh(days: 0)
        let isOver = session.isOver, sameDay = held(models, ids)
        refresh(days: 1)
        let overnight = held(models, ids)
        #expect(isOver && sameDay.isEmpty && overnight == [ids[0], ids[2]])
    }
}
