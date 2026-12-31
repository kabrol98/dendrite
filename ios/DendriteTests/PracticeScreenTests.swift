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
        try #require(Self.describesViews)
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

    /// SwiftUI describes its views only once something like VoiceOver or a UI test asks, so ask as those do.
    private static let describesViews: Bool = {
        guard let library = dlopen("/usr/lib/libAccessibility.dylib", RTLD_NOW), let set = dlsym(library, "_AXSSetAutomationEnabled")
        else { return false }
        unsafeBitCast(set, to: (@convention(c) (Int32) -> Void).self)(1)
        return true
    }()

    private func labels(_ element: NSObject? = nil) -> [String] {
        let element = element ?? window
        let described = element.accessibilityElements ?? []
        let children = (described.isEmpty ? (element as? UIView)?.subviews ?? [] : described).compactMap { $0 as? NSObject }
        return [element.accessibilityLabel].compactMap { $0 } + children.flatMap(labels)
    }

    /// What Today shows. Waits for a row that is always there, so an empty screen cannot pass.
    private func today(_ starter: StarterBank) throws -> [String] {
        _ = try show(starter)
        // A busy machine can take several seconds to start describing views.
        let deadline = Date.now.addingTimeInterval(60)
        while !labels().contains(where: { $0.contains("Amino acid recall") }), .now < deadline { update() }
        let labels = labels()
        try #require(labels.contains { $0.contains("Amino acid recall") })
        return labels
    }

    @Test func todayOffersSessionsOnlyWhenThereAreQuestions() throws {
        #expect(try today(.demo()).contains { $0.contains("Study session") })
        #expect(try !today(StarterBank(files: [])).contains { $0.contains("Study session") })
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
