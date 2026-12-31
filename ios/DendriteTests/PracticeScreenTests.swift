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

    /// The height of Today's list of things to practice. Each row makes it taller.
    private func practiceHeight(_ starter: StarterBank, factCards: CardLibrary? = nil) throws -> CGFloat {
        let study = try StudyModel(store: InMemoryStudyStore(), deck: StudyModel.bundledDeck(), starter: starter, factCards: factCards, now: { [clock] in clock.now })
        let models = ScreenModels(study: study, account: Harness().app())
        let today = TodayView(
            study: study, tutor: models.tutor, operons: models.operons, drawing: models.drawing, exams: models.exams, sessions: models.practice,
            facts: models.facts, examLog: models.examLog)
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

    // MARK: Fact cards

    private func showFacts() throws -> FactModel {
        let models = try showAll(StarterBank(files: []), factCards: #require(CardLibrary.bundled(nil)))
        while let card = models.facts.card {
            if card.typedItem == nil { models.facts.reveal(); models.facts.rate(.matched) } else { models.facts.text = "banana"; models.facts.check(); models.facts.claim(); models.facts.next() }
        }
        #expect(models.facts.offer?.count == 0)
        return models.facts
    }

    /// Each way back to the cards counts again, with nothing else happening that would.
    @Test func openingRecallBringsTheFactCardsUpToDate() throws {
        let model = try showFacts()
        clock.advance(days: 1)
        update()
        #expect(model.offer?.due.isEmpty == true)
        navigation.practiceFacts()
        update()
        #expect(model.offer?.due.isEmpty == false && model.card != nil)
    }

    @Test func openingProgressBringsTheFactCardsUpToDate() throws {
        let model = try showFacts()
        clock.advance(days: 1)
        navigation.destination = .progress
        update()
        #expect(model.offer?.due.isEmpty == false)
    }

    @Test func returningAndMidnightBringTheFactCardsUpToDate() throws {
        let model = try showFacts()
        phase.value = .inactive
        update()
        clock.advance(days: 1)
        #expect(model.offer?.due.isEmpty == true)
        phase.value = .active
        update()
        let due = try #require(model.offer?.due.count)
        #expect(due > 0 && model.offer?.introduced == 0)
        while let card = model.card, model.offer?.due.contains(card.id) == true {
            if card.typedItem == nil { model.reveal(); model.rate(.matched) } else { model.text = "banana"; model.check(); model.claim(); model.next() }
        }
        #expect(model.offer?.due.isEmpty == true)
        clock.advance(days: 3)
        NotificationCenter.default.post(name: UIApplication.significantTimeChangeNotification, object: nil)
        update()
        #expect(model.offer?.due.isEmpty == false)
    }

    /// Coming up grows by a row for tomorrow's cards, and by the line about new ones.
    @Test func comingUpIncludesFactCards() throws {
        func height(_ answered: Int) throws -> CGFloat {
            let study = try StudyModel(store: InMemoryStudyStore(), deck: StudyModel.bundledDeck(), factCards: #require(CardLibrary.bundled(nil)), now: { [clock] in clock.now })
            let models = ScreenModels(study: study, account: Harness().app()), facts = models.facts
            for _ in 0..<answered { if facts.card?.typedItem == nil { facts.reveal(); facts.rate(.matched) } else { facts.text = "banana"; facts.check(); facts.claim(); facts.next() } }
            #expect(facts.schedule?.pending.count == answered)
            return size(ProgressScreen(study: study, facts: facts, sessions: models.practice, strengths: models.strengths).upcoming)
        }
        #expect(try height(1) >= height(0) + 40)
    }

    private func size(_ view: some View) -> CGFloat {
        UIHostingController(rootView: view.fixedSize(horizontal: false, vertical: true).environment(navigation)).sizeThatFits(in: CGSize(width: 600, height: 10_000)).height
    }

    /// The buttons are tested on the model. This checks that the card draws its main one in every state.
    @Test func theCardDrawsItsButtons() throws {
        let study = try StudyModel(store: InMemoryStudyStore(), deck: StudyModel.bundledDeck(), factCards: #require(CardLibrary.bundled(nil)), now: { [clock] in clock.now })
        let model = FactModel(study: study, exams: ExamPlanModel(study: study))
        func expectButton(_ state: String) throws {
            let filled = try filledPixels(FactExercise(model: model).frame(width: 700))
            #expect(filled > 1_500, "\(state): \(filled)")
        }
        while model.card?.typedItem != nil { model.reveal(); model.next() }
        try expectButton("open")
        model.reveal()
        try expectButton("rating")
        model.rate(.missed)
        while let card = model.card, card.typedItem == nil { model.reveal(); model.rate(.missed) }
        model.text = "banana"
        try expectButton("typing")
        model.check()
        try expectButton("answered")
        model.next()
    }

    /// How many points are filled with the main buttons' color.
    private func filledPixels(_ view: some View) throws -> Int {
        let renderer = ImageRenderer(content: view.environment(navigation).background(.white))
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
        #expect(navigation.showsPractice && model.screen == .question && model.current?.questionID == question.id && model.current?.optionID != nil)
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
