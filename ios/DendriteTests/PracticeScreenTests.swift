import DendriteCore
import DendriteStoreSQLite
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

    private func show(_ starter: StarterBank) throws -> PracticeModel { try showAll(starter).practice }

    private func showAll(_ starter: StarterBank, factCards: CardLibrary? = nil) throws -> ScreenModels {
        let study = try StudyModel(store: InMemoryStudyStore(), deck: StudyModel.bundledDeck(), starter: starter, factCards: factCards, now: { [clock] in clock.now })
        let account = Harness().app()
        let models = ScreenModels(study: study, account: account)
        models.practice = PracticeModel(study: study, uptime: { [clock] in clock.uptime })
        models.finishTours()
        window.rootViewController = UIHostingController(
            rootView: Host(phase: phase, root: RootView(study: study, account: account, navigation: navigation, models: models)))
        window.makeKeyAndVisible()
        update()
        return models
    }

    /// Lets SwiftUI apply changes and run its `onChange` actions.
    private func update() {
        for _ in 0..<5 {
            window.layoutIfNeeded()
            RunLoop.main.run(until: .now + 0.05)
        }
    }

    /// The height of Today's list of ways to work on a topic. Each row makes it taller.
    private func topicHeight(_ starter: StarterBank) throws -> CGFloat {
        let study = try StudyModel(store: InMemoryStudyStore(), deck: StudyModel.bundledDeck(), starter: starter, now: { [clock] in clock.now })
        let models = ScreenModels(study: study, account: Harness().app())
        return size(TodayView(
            study: study, guided: models.guided, lessons: models.lessons, exams: models.exams, sessions: models.practice, plan: models.plan, review: models.review,
            session: models.session, catalog: models.catalog, examLog: models.examLog, week: models.week, gaps: models.gaps, openWork: models.openWork).oneTopic)
    }

    @Test func todayOffersSessionsOnlyWhenThereAreQuestions() throws {
        let (without, with) = (try topicHeight(StarterBank(files: [])), try topicHeight(.demo()))
        // Two rows and a title without sessions. One more row is at least 46 points.
        #expect(without > 100 && with >= without + 46)
    }

    // MARK: The daily review

    /// Everything offered today is answered.
    private func showReviewed() throws -> ScreenModels {
        let models = try showAll(StarterBank(files: []), factCards: #require(CardLibrary.bundled(nil)))
        finishReview(models)
        return models
    }
    private func finishReview(_ models: ScreenModels) {
        for _ in 0..<200 where models.daily.session.card != nil { passCard(models.review) }
        #expect(models.plan.offer?.count == 0)
    }
    private func passCard(_ session: RecallSession) {
        guard let fact = session.card?.fact else { session.answerAndMoveOn(); return }
        if fact.typedItem == nil { session.reveal(); session.rate(.matched) } else { session.text = "banana"; session.check(); session.claim(); session.next() }
    }

    /// Each way back to the cards counts again, with nothing else happening that would.
    @Test(arguments: [Destination.recall, .progress, .today]) func openingATabBringsTheReviewUpToDate(_ tab: Destination) throws {
        let models = try showReviewed()
        navigation.destination = .tutor
        update()
        clock.advance(days: 1)
        update()
        #expect(models.plan.offer?.due.isEmpty == true)
        navigation.destination = tab
        update()
        #expect(models.plan.offer?.due.isEmpty == false)
    }

    @Test func openingTheReviewShowsACard() throws {
        let models = try showReviewed()
        clock.advance(days: 1)
        navigation.openReview()
        update()
        #expect(models.review.card != nil && models.review.isOpen && models.plan.offer?.due.isEmpty == false)
        navigation.back()
        update()
        #expect(!models.review.isOpen && models.review.isPaused)
    }

    @Test func returningAndMidnightBringTheReviewUpToDate() throws {
        let models = try showReviewed()
        phase.value = .inactive
        update()
        clock.advance(days: 1)
        #expect(models.plan.offer?.due.isEmpty == true)
        phase.value = .active
        update()
        #expect(try #require(models.plan.offer).due.count > 0 && models.plan.offer?.introduced == 0)
        finishReview(models)
        clock.advance(days: 3)
        NotificationCenter.default.post(name: UIApplication.significantTimeChangeNotification, object: nil)
        update()
        #expect(models.plan.offer?.due.isEmpty == false)
    }

    /// Coming up grows by a row for tomorrow's cards.
    @Test func comingUpIncludesCards() throws {
        func height(_ answered: Int) throws -> CGFloat {
            let study = try StudyModel(store: InMemoryStudyStore(), deck: StudyModel.bundledDeck(), factCards: #require(CardLibrary.bundled(nil)), now: { [clock] in clock.now })
            let models = ScreenModels(study: study, account: Harness().app())
            for _ in 0..<answered { passCard(models.daily.session) }
            #expect(study.schedule?.pending.count == answered)
            return size(ProgressScreen(study: study, plan: models.plan, sessions: models.practice, strengths: models.strengths, gaps: models.gaps, guided: models.guided, exams: models.exams, timed: models.timed).upcoming)
        }
        #expect(try height(1) >= height(0) + 40)
    }

    private func size(_ view: some View) -> CGFloat {
        UIHostingController(rootView: view.fixedSize(horizontal: false, vertical: true).environment(navigation)).sizeThatFits(in: CGSize(width: 600, height: 10_000)).height
    }

    /// The buttons are tested on the model. This checks that the card draws its main one, for every kind of card in every state.
    @Test(arguments: RecallExercise.allCases) func theCardDrawsItsButtons(_ exercise: RecallExercise) throws {
        let study = try StudyModel(
            store: InMemoryStudyStore(), deck: StudyModel.bundledDeck(), groups: StudyModel.bundledGroups(), factCards: #require(CardLibrary.bundled(nil)),
            equations: StudyModel.bundledEquations(nil), pathways: StudyModel.bundledPathways(nil), now: { [clock] in clock.now })
        let topic = switch exercise {
        case .code: AminoAcidDeck.topicID
        case .facts: "enzymes"
        case .solve, .equation: "circuits"
        case .order, .enzyme, .control: "glucose_pathways"
        case .name, .draw, .find: FunctionalGroupDeck.topicID
        }
        let session = topicSession(study, exercise, topicID: topic)
        func expectButton(_ state: String) throws {
            let card = try #require(session.card)
            let filled = try ScrollViewReader { scroll in
                CardView(study: study, model: session, card: card, scroll: scroll, room: CGSize(width: 1000, height: 1000), isCramped: false, isTyping: .constant(false))
            }.frame(width: 700).filledPixels(navigation)
            #expect(filled > 1_500, "\(exercise), \(state): \(filled)")
        }
        if exercise == .facts { while session.card?.isTyped == false { session.reveal(); session.rate(.matched) } }
        session.text = session.card?.isTyped == true ? "thiol" : ""
        if exercise == .code { session.text = "G" }
        if exercise == .order { session.moveStep(session.steps[0].id, to: 1) }
        try expectButton("open")
        session.reveal()
        try expectButton("answered")
    }

    /// The app's own alert sits under the sheet and closes it, with what was typed.
    @Test func aFailedMistakeSaveLeavesTheExamSheetOpen() throws {
        let models = try showAll(StarterBank(files: []))
        models.exams.add("Trial", on: clock.now.localDay)
        navigation.sheet = .exams
        update()
        let sheet = try #require(window.rootViewController?.presentedViewController)
        // The exam is unknown to the store and not given, so it refuses.
        let editor = MistakeEditor(models.exams.mistakes, examID: "unknown", exam: nil)
        (editor.draft.section, editor.draft.reason) = (.cars, .misread)
        #expect(!editor.save() && editor.problem == .save)
        update()
        #expect(window.rootViewController?.presentedViewController === sheet && sheet.presentedViewController == nil && navigation.sheet == .exams)
    }

    @Test func theRestoreButtonStaysInViewBelowTheList() throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let study = try StudyModel(store: SQLiteStudyStore(path: folder.appending(path: "a").path(percentEncoded: false)), deck: StudyModel.bundledDeck())
        let file = folder.appending(path: "b")
        try #require(study.store as? SQLiteStudyStore).writeBackup(to: file)
        let backup = try StudyBackup(reading: file, in: folder)
        let model = BackupModel(study: study, folder: folder.appending(path: "work"))
        window.rootViewController = UIHostingController(rootView: RestoreSheet(pending: .init(backup: backup, current: backup.summary), model: model))
        window.makeKeyAndVisible()
        update()
        func lists(_ view: UIView) -> [UICollectionView] { (view as? UICollectionView).map { [$0] } ?? view.subviews.flatMap(lists) }
        let list = try #require(lists(window).first)
        // The list ends above a bar tall enough for the button.
        #expect(list.adjustedContentInset.bottom >= window.safeAreaInsets.bottom + 44)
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

    @Test func askingTheTutorPausesTheSessionAndReturnsToTheQuestion() throws {
        let model = try show(.demo())
        navigation.openPractice()
        update()
        model.start("enzymes", .thirty)
        let question = try #require(model.question)
        model.answer(question.content.keyID)
        clock.advance(minutes: 1)
        update()
        navigation.sheet = .question(try #require(model.answered(question.id)))
        update()
        #expect(window.rootViewController?.presentedViewController != nil)
        clock.advance(minutes: 5)
        #expect(model.millisecondsLeft == 29 * 60_000)
        navigation.sheet = nil
        update()
        clock.advance(minutes: 1)
        #expect(model.millisecondsLeft == 28 * 60_000)
        #expect(navigation.screen == .practice && model.screen == .question && model.current?.questionID == question.id && model.current?.optionID != nil)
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

private extension View {
    /// How many points are filled with the main buttons' color.
    @MainActor func filledPixels(_ navigation: Navigation) throws -> Int {
        let renderer = ImageRenderer(content: environment(navigation).background(.white))
        renderer.scale = 1
        let image = try #require(renderer.cgImage), (width, height) = (image.width, image.height)
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let context = try #require(CGContext(
            data: &bytes, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        var (red, green, blue): (CGFloat, CGFloat, CGFloat) = (0, 0, 0)
        UIColor(Color.evergreen).getRed(&red, green: &green, blue: &blue, alpha: nil)
        let color = [red, green, blue].map { Int(($0 * 255).rounded()) }
        return stride(from: 0, to: bytes.count, by: 4).count { start in (0..<3).allSatisfy { abs(Int(bytes[start + $0]) - color[$0]) <= 6 } }
    }
}
