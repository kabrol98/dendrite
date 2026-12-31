import DendriteCore
import Foundation
import SwiftUI
import Testing
import UIKit
@testable import Dendrite

/// The real root view in a window, to check what it shows and what it does to a study session.
@MainActor final class PracticeScreenTests {
    @Observable final class Phase { var value = ScenePhase.active }
    private struct Host: View {
        let phase: Phase
        let root: RootView
        var body: some View { root.environment(\.scenePhase, phase.value) }
    }

    private let clock = StudyClock()
    private let phase = Phase()
    private let navigation = Navigation()
    private let window: UIWindow

    init() throws {
        window = UIWindow(windowScene: try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first))
    }

    isolated deinit { window.isHidden = true }

    private func show(_ starter: StarterBank) throws -> PracticeModel {
        let study = try StudyModel(store: InMemoryStudyStore(), deck: StudyModel.bundledDeck(), starter: starter, now: { [clock] in clock.now })
        let account = Harness().app()
        let models = ScreenModels(study: study, account: account)
        models.practice = PracticeModel(study: study, uptime: { [clock] in clock.uptime })
        window.rootViewController = UIHostingController(
            rootView: Host(phase: phase, root: RootView(study: study, account: account, navigation: navigation, models: models)))
        window.makeKeyAndVisible()
        update()
        return models.practice
    }

    /// Lets SwiftUI apply changes and run its `onChange` actions.
    private func update() {
        for _ in 0..<5 {
            window.layoutIfNeeded()
            RunLoop.main.run(until: .now + 0.05)
        }
    }

    /// The height of Today's list of things to practice. Each row makes it taller.
    private func practiceHeight(_ starter: StarterBank, factCards: CardLibrary? = nil) throws -> CGFloat {
        let study = try StudyModel(store: InMemoryStudyStore(), deck: StudyModel.bundledDeck(), starter: starter, factCards: factCards, now: { [clock] in clock.now })
        let models = ScreenModels(study: study, account: Harness().app())
        let today = TodayView(
            study: study, tutor: models.tutor, operons: models.operons, drawing: models.drawing, exams: models.exams, sessions: models.practice,
            facts: models.facts)
        let card = today.practice.fixedSize(horizontal: false, vertical: true).environment(navigation)
        return UIHostingController(rootView: card).sizeThatFits(in: CGSize(width: 600, height: 10_000)).height
    }

    @Test func todayOffersSessionsOnlyWhenThereAreQuestions() throws {
        let (without, with) = (try practiceHeight(StarterBank(files: [])), try practiceHeight(.demo()))
        // Three rows and a title without sessions. One more row is at least 46 points.
        #expect(without > 150 && with >= without + 46)
    }

    @Test func todayOffersFactCardsOnlyWhenTheyLoaded() throws {
        let empty = try StarterBank(files: [])
        let (without, with) = (try practiceHeight(empty), try practiceHeight(empty, factCards: #require(CardLibrary.bundled(nil))))
        #expect(without > 150 && with >= without + 46)
    }

    @Test func aSheetAndTheBackgroundPauseTheSession() throws {
        let model = try show(.demo())
        navigation.openPractice()
        update()
        model.start("enzymes", .thirty)
        clock.advance(minutes: 1)
        #expect(model.millisecondsLeft == 29 * 60_000)

        navigation.sheet = .profile
        update()
        clock.advance(minutes: 5)
        #expect(model.millisecondsLeft == 29 * 60_000)
        navigation.sheet = nil
        update()
        clock.advance(minutes: 1)
        #expect(model.millisecondsLeft == 28 * 60_000)

        phase.value = .inactive
        update()
        clock.advance(minutes: 5)
        #expect(model.millisecondsLeft == 28 * 60_000)
        phase.value = .active
        update()
        clock.advance(minutes: 1)
        #expect(model.millisecondsLeft == 27 * 60_000)
    }

    @Test func returningAndMidnightUpdateTheDay() throws {
        let model = try show(.demo())
        clock.advance(days: 1)
        phase.value = .inactive
        update()
        #expect(model.now != clock.now)
        phase.value = .active
        update()
        #expect(model.now == clock.now)
        clock.advance(days: 1)
        NotificationCenter.default.post(name: UIApplication.significantTimeChangeNotification, object: nil)
        update()
        #expect(model.now == clock.now)
    }
}
