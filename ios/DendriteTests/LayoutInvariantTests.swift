import DendriteCore
import Foundation
import SwiftUI
import Testing
import UIKit
@testable import Dendrite

/// Deterministic SwiftUI layout and TapGuard / double-tap invariants.
/// Uses zero wall-clock millisecond assertions.
@MainActor @Suite(.serialized) final class LayoutInvariantTests {
    private let clock = StudyClock()
    private let window: UIWindow
    private static let starter: StarterBank = {
        var bank = try! StarterBank.demo()
        bank.addShippedPassages()
        return bank
    }()
    private static let facts = CardLibrary.bundled(starter.syllabus)
    private static let deck = try! StudyModel.bundledDeck()
    private static let groups = try? StudyModel.bundledGroups()
    private static let equations = try? StudyModel.bundledEquations(starter.syllabus)
    private static let pathways = try? StudyModel.bundledPathways(starter.syllabus)

    init() throws {
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        window = UIWindow(windowScene: scene)
    }

    isolated deinit {
        window.isHidden = true
        window.rootViewController = nil
    }

    private func makeStudy(seeded scenario: DemoSeed.Scenario) throws -> StudyModel {
        let study = try StudyModel(
            store: InMemoryStudyStore(),
            deck: Self.deck,
            groups: Self.groups,
            starter: Self.starter,
            factCards: Self.facts,
            equations: Self.equations,
            pathways: Self.pathways,
            now: { [clock] in clock.now }
        )
        try DemoSeed.apply(scenario, to: study)
        return study
    }

    private func flushLayout(_ controller: UIViewController) {
        for _ in 0..<4 {
            window.layoutIfNeeded()
            controller.view.setNeedsLayout()
            controller.view.layoutIfNeeded()
            RunLoop.main.run(mode: .default, before: .now.addingTimeInterval(0.01))
        }
    }

    private func allViews(under root: UIView) -> [UIView] {
        var result: [UIView] = [root]
        var index = 0
        while index < result.count {
            result.append(contentsOf: result[index].subviews)
            index += 1
        }
        return result
    }

    private func assertGeometryInvariants(
        in controller: UIViewController,
        viewport: CGSize,
        label: String
    ) throws {
        let rootView = try #require(controller.view)
        #expect(rootView.bounds.width.isFinite && rootView.bounds.height.isFinite, "\(label): root bounds not finite")
        #expect(rootView.bounds.width > 0 && rootView.bounds.height > 0, "\(label): root bounds collapsed")

        let views = allViews(under: rootView)
        #expect(views.count > 1, "\(label): expected rendered subviews")

        for view in views {
            let frame = view.frame
            let bounds = view.bounds
            #expect(
                frame.origin.x.isFinite && frame.origin.y.isFinite && frame.size.width.isFinite && frame.size.height.isFinite,
                "\(label): non-finite frame \(frame) on \(type(of: view))"
            )
            #expect(
                bounds.origin.x.isFinite && bounds.origin.y.isFinite && bounds.size.width.isFinite && bounds.size.height.isFinite,
                "\(label): non-finite bounds \(bounds) on \(type(of: view))"
            )
            #expect(frame.size.width >= 0 && frame.size.height >= 0, "\(label): negative frame \(frame) on \(type(of: view))")
        }

        let scrollViews = views.compactMap { $0 as? UIScrollView }
        #expect(!scrollViews.isEmpty, "\(label): expected at least one ScrollView from Page")
        for scroll in scrollViews {
            #expect(
                scroll.contentSize.width.isFinite && scroll.contentSize.height.isFinite,
                "\(label): non-finite scroll contentSize \(scroll.contentSize)"
            )
            #expect(scroll.contentSize.width > 0, "\(label): scroll contentWidth collapsed to zero")
            #expect(scroll.contentSize.height > 100, "\(label): scroll contentHeight collapsed (\(scroll.contentSize.height))")
            #expect(
                scroll.contentSize.width <= viewport.width + 2,
                "\(label): scroll contentWidth \(scroll.contentSize.width) exceeded viewport width \(viewport.width)"
            )
        }
    }

    // MARK: - Layout invariants across iPad Portrait, Landscape, and Accessibility XXL

    struct ViewportCase: CustomTestStringConvertible {
        let name: String
        let size: CGSize
        let category: ContentSizeCategory
        let uiCategory: UIContentSizeCategory

        var testDescription: String { name }

        static let all: [ViewportCase] = [
            ViewportCase(name: "Portrait-820x1180", size: CGSize(width: 820, height: 1180), category: .large, uiCategory: .large),
            ViewportCase(name: "Landscape-1180x820", size: CGSize(width: 1180, height: 820), category: .large, uiCategory: .large),
            ViewportCase(
                name: "Portrait-AX-XXL", size: CGSize(width: 820, height: 1180),
                category: .accessibilityExtraExtraExtraLarge, uiCategory: .accessibilityExtraExtraExtraLarge),
            ViewportCase(
                name: "Landscape-AX-XXL", size: CGSize(width: 1180, height: 820),
                category: .accessibilityExtraExtraExtraLarge, uiCategory: .accessibilityExtraExtraExtraLarge),
        ]
    }

    @Test(arguments: ViewportCase.all)
    func keyScreensRenderCleanlyAcrossViewportsAndAccessibilityXXL(_ viewport: ViewportCase) async throws {
        let scenarios: [DemoSeed.Scenario] = [.weakTopic, .openWork, .examTomorrow]
        for scenario in scenarios {
            let study = try makeStudy(seeded: scenario)
            let account = Harness().app()
            let models = ScreenModels(study: study, account: account)
            await models.guided.load()
            let navigation = Navigation()

            window.frame = CGRect(origin: .zero, size: viewport.size)
            let host = RootView(study: study, account: account, navigation: navigation, models: models)
                .environment(\.sizeCategory, viewport.category)
            let controller = UIHostingController(rootView: host)
            controller.traitOverrides.preferredContentSizeCategory = viewport.uiCategory
            controller.view.frame = window.bounds
            window.rootViewController = controller
            window.makeKeyAndVisible()

            for tab in Destination.allCases {
                navigation.destination = tab
                flushLayout(controller)
                try assertGeometryInvariants(
                    in: controller,
                    viewport: viewport.size,
                    label: "\(scenario.rawValue)/\(tab.rawValue)/\(viewport.name)"
                )
            }
        }
    }

    @Test(arguments: ViewportCase.all)
    func individualKeyScreensHaveNonCollapsedFittingSizes(_ viewport: ViewportCase) async throws {
        let study = try makeStudy(seeded: .v013History)
        let account = Harness().app()
        let models = ScreenModels(study: study, account: account)
        await models.guided.load()
        let navigation = Navigation()

        func checkScreen(_ name: String, @ViewBuilder content: () -> some View) {
            let wrapped = content()
                .environment(navigation)
                .environment(models.network)
                .environment(models.whatsNew)
                .environment(\.sizeCategory, viewport.category)
            let controller = UIHostingController(rootView: wrapped)
            controller.traitOverrides.preferredContentSizeCategory = viewport.uiCategory
            let fitted = controller.sizeThatFits(in: viewport.size)
            #expect(fitted.width.isFinite && fitted.height.isFinite, "\(name) (\(viewport.name)): non-finite size \(fitted)")
            #expect(fitted.width > 0 && fitted.height > 200, "\(name) (\(viewport.name)): collapsed size \(fitted)")
        }

        checkScreen("Today") {
            TodayView(
                study: study, guided: models.guided, lessons: models.lessons, exams: models.exams,
                sessions: models.practice, plan: models.plan, review: models.review, session: models.session,
                catalog: models.catalog, examLog: models.examLog, week: models.week, gaps: models.gaps,
                openWork: models.openWork, passages: models.passages, scorePrompt: models.scorePrompt
            )
        }
        checkScreen("Recall") {
            RecallHome(
                study: study, plan: models.plan, review: models.review,
                session: models.session, catalog: models.catalog
            )
        }
        checkScreen("Tutor") {
            TutorHome(
                catalog: models.catalog, guided: models.guided, lessons: models.lessons, gaps: models.gaps,
                outlook: TutorOutlook(
                    study: study, exams: models.exams, practice: models.practice, plan: models.plan,
                    openWork: models.openWork, week: models.week, guided: models.guided, gaps: models.gaps
                ),
                account: account
            )
        }
        checkScreen("Progress") {
            ProgressScreen(
                study: study, plan: models.plan, sessions: models.practice, strengths: models.strengths,
                gaps: models.gaps, guided: models.guided, exams: models.exams, timed: models.timed
            )
        }
    }

    // MARK: - TapGuard & double-tap protection invariants

    @Observable final class GuardFlowState {
        var step = "question-1"
    }

    private struct TapTargetButton: UIViewRepresentable {
        func makeUIView(context: Context) -> UIButton { UIButton(type: .system) }
        func updateUIView(_ uiView: UIButton, context: Context) {}
    }

    private struct GuardedInteractiveHost: View {
        let state: GuardFlowState
        var body: some View {
            TapTargetButton()
                .frame(width: 240, height: 60)
                .ignoresTapsAtFirst(state.step)
        }
    }

    @Test func tapGuardBlocksImmediatelyOnAppearAndRearmsSynchronouslyOnStateTransition() async throws {
        let state = GuardFlowState()
        window.frame = CGRect(origin: .zero, size: CGSize(width: 820, height: 1180))
        let controller = UIHostingController(rootView: GuardedInteractiveHost(state: state))
        controller.view.frame = window.bounds
        window.rootViewController = controller
        window.makeKeyAndVisible()
        controller.view.layoutIfNeeded()

        func hitAcceptsTap() -> Bool {
            controller.view.layoutIfNeeded()
            let center = CGPoint(x: controller.view.bounds.midX, y: controller.view.bounds.midY)
            return controller.view.hitTest(center, with: nil) is UIButton
        }

        // Invariant 1: immediately on initial mount (zero sleep), taps are blocked.
        #expect(!hitAcceptsTap(), "TapGuard must block hit-testing immediately on appear")

        // Invariant 2: once TapGuard settles (eventual condition, no millisecond assertion), taps are accepted.
        try await wait(for: "TapGuard unlocks after initial settle") { hitAcceptsTap() }

        // Invariant 3: transitioning to a new step/screen immediately re-arms TapGuard before the next frame settles.
        state.step = "question-2"
        await Task.yield()
        await Task.yield()
        #expect(!hitAcceptsTap(), "TapGuard must re-block hit-testing immediately after state transition")

        // Invariant 4: TapGuard unlocks again after settling on the new step.
        try await wait(for: "TapGuard unlocks on new step") { hitAcceptsTap() }
    }

    @Test func rootViewSheetPresentationUsesGuardAndCleanlyToggles() throws {
        let study = try makeStudy(seeded: .weakTopic)
        let account = Harness().app()
        let models = ScreenModels(study: study, account: account)
        let navigation = Navigation()

        window.frame = CGRect(origin: .zero, size: CGSize(width: 820, height: 1180))
        let controller = UIHostingController(
            rootView: RootView(study: study, account: account, navigation: navigation, models: models))
        controller.view.frame = window.bounds
        window.rootViewController = controller
        window.makeKeyAndVisible()
        flushLayout(controller)

        navigation.sheet = .profile
        flushLayout(controller)
        #expect(controller.presentedViewController != nil)

        navigation.sheet = nil
        flushLayout(controller)
        #expect(navigation.sheet == nil)
    }

    @Test func doubleTapIdempotencyAcrossInteractiveFlows() async throws {
        // 1. PracticeModel: double-tapping check/answer/finish never double-records or skips.
        let practiceStudy = try makeStudy(seeded: .empty)
        let practice = PracticeModel(study: practiceStudy, uptime: { [clock] in clock.uptime })
        practice.start("enzymes", .fifteen)
        let firstQuestion = try #require(practice.question)
        practice.pick(firstQuestion.content.keyID)
        practice.check()
        practice.check()
        practice.answer(firstQuestion.content.keyID)
        let answeredUses = practice.bank.record.uses.filter { $0.questionID == firstQuestion.id && $0.optionID != nil }
        #expect(answeredUses.count == 1)
        #expect(practice.question?.id == firstQuestion.id, "Double check must not advance to next question")
        practice.next()
        let secondQuestion = try #require(practice.question)
        #expect(secondQuestion.id != firstQuestion.id)
        practice.next()
        #expect(practice.question?.id == secondQuestion.id, "Unanswered next must be ignored")
        #expect(practice.finish())
        #expect(!practice.finish(), "Second finish tap must be a no-op")

        // 2. GuidedLessonModel: double-tapping check never records duplicate attempts; unsettled next is ignored.
        let lessonStudy = try makeStudy(seeded: .empty)
        let shelf = GuidedLessonShelf(study: lessonStudy)
        await shelf.load()
        let lesson = try #require(shelf.lessons.first(where: { $0.questions.count >= 2 }))
        let guided = try #require(shelf.model(lesson.id))
        let startPosition = guided.position
        guided.next()
        #expect(guided.position == startPosition, "Unsettled next tap must not advance")
        let keyID = guided.question.item.keyID
        guided.pick(keyID)
        guided.check()
        guided.check()
        #expect(lessonStudy.history.entries.count == 1)
        guided.next()
        #expect(guided.position != startPosition)

        // 3. PassageModel: double-tapping start, check, or finish is idempotent.
        let passageStudy = try makeStudy(seeded: .empty)
        let passagePractice = PracticeModel(study: passageStudy, uptime: { [clock] in clock.uptime })
        let passages = PassageModel(practice: passagePractice)
        passages.start()
        let openPassage = try #require(passages.openPassage)
        let sessionCountAfterStart = passages.record.sessions.count
        passages.start()
        #expect(passages.record.sessions.count == sessionCountAfterStart)
        let pQuestion = try #require(passages.question)
        passages.pick(pQuestion.content.keyID)
        passages.check()
        passages.check()
        #expect(passages.answered.count == 1 && passages.openPassage?.id == openPassage.id)
        passages.finish()
        passages.finish()
        #expect(passages.screen == .results)

        // 4. RecallSession & StudyModel.logLesson double-tap idempotency.
        let recallStudy = try makeStudy(seeded: .empty)
        #expect(recallStudy.logLesson("Transcription"))
        #expect(recallStudy.logLesson("Transcription"))
        #expect(recallStudy.lessons.count == 1, "Duplicate same-day lesson tap must deduplicate")

        let session = topicSession(recallStudy, .code)
        let cardID = try #require(session.card?.id)
        session.answer(true)
        let countAfterFirstCheck = recallStudy.history.entries.count
        session.check()
        #expect(recallStudy.history.entries.count == countAfterFirstCheck, "Second check tap on answered card must be ignored")
        #expect(session.card?.id == cardID)
    }
}
