import DendriteCore
import DendriteStoreSQLite
import Foundation
import SQLite3
import SwiftUI
import Testing
import UIKit
@testable import Dendrite

extension ScreenModels {
    /// For tests of the pages behind the tours: the first one, and the one of an update.
    func finishTours() { tour.finish(); whatsNew.markSeen() }
}

/// When the tour shows, and that it never changes a setting by itself. Real database files, each test in its own folder.
@MainActor final class TourTests {
    let clock = StudyClock()
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)

    init() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: folder) }

    private func path(_ name: String) -> String { folder.appending(path: name).path(percentEncoded: false) }

    /// Every model the screens use, on the same file, as after a relaunch.
    private func launch(_ name: String = "study") throws -> ScreenModels {
        let study = try StudyModel(store: SQLiteStudyStore(path: path(name)), deck: StudyModel.bundledDeck(), starter: .demo(), now: { [clock] in clock.now })
        return models(study)
    }
    /// What the app makes again after a restore or an erase.
    private func models(_ study: StudyModel) -> ScreenModels { ScreenModels(study: study, account: Harness().app()) }

    private func export(_ study: StudyModel) async throws -> URL {
        let model = BackupModel(study: study, folder: folder.appending(path: "work"))
        await model.prepare()
        let saved = folder.appending(path: UUID().uuidString)
        try FileManager.default.copyItem(at: #require(model.document).url, to: saved)
        return saved
    }

    private func restore(_ file: URL, into study: StudyModel) async throws {
        let model = BackupModel(study: study, folder: folder.appending(path: "work"))
        await model.open(.success(file))
        try #require(model.pending != nil, "\(model.notice ?? "")")
        model.restore()
    }

    private func settings(_ study: StudyModel) throws -> [Data?] { try ["preferences", ExamPlanModel.key].map { try study.store.setting($0) } }

    private func walkToTheEnd(_ tour: TourModel) {
        for _ in 1..<tour.tour.steps.count { tour.next() }
        #expect(tour.isLast)
    }

    @Test func doneLeadsToTodayFromAnyPageSheLookedAt() throws {
        let models = try launch(), navigation = Navigation()
        let view = TourView(tour: models.tour, study: models.practice.study, account: Harness().app(), exams: models.exams, sessions: models.practice, topicWith: { _ in nil }, backup: models.backup)
        walkToTheEnd(models.tour)
        view.open(.topic("circuits", .solve), navigation)
        models.tour.comeBack()
        #expect(navigation.destination == .recall)
        view.finish(navigation)
        #expect(navigation.destination == .today && navigation.screen == nil && models.tour.stage == .closed)
    }

    /// The app's own window, which makes the screens again after a restore.
    private struct Host: View {
        let study: StudyModel
        let navigation: Navigation
        let models: (Int) -> ScreenModels
        var body: some View { RootView(study: study, account: Harness().app(), navigation: navigation, models: models(study.generation)).id(study.generation) }
    }
    private func show(_ view: some View) throws -> UIWindow {
        let window = UIWindow(windowScene: try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first))
        window.rootViewController = UIHostingController(rootView: view)
        window.makeKeyAndVisible()
        return window
    }
    private func settle(_ window: UIWindow, until isDone: () -> Bool = { false }) {
        for _ in 0..<40 where !isDone() { window.layoutIfNeeded(); RunLoop.main.run(until: .now + 0.05) }
    }

    @Test func aGoalMakesWayEvenForTheScreenThatIsAlreadyOpen() throws {
        let models = try launch(), navigation = Navigation()
        models.tour.finish()
        navigation.openReview()
        let window = try show(RootView(study: models.practice.study, account: Harness().app(), navigation: navigation, models: models))
        defer { window.isHidden = true }
        settle(window) { false }
        models.tour.replay()
        settle(window) { false }
        #expect(models.tour.isShowing && navigation.screen == .review)
        navigation.openReview()
        settle(window) { models.tour.isAside }
        #expect(models.tour.isAside && navigation.screen == .review)
    }

    @Test func studySessionsOpenedTwiceAreOneStepFromToday() throws {
        let models = try launch(), navigation = Navigation(), study = models.practice.study
        let view = TourView(tour: models.tour, study: study, account: Harness().app(), exams: models.exams, sessions: models.practice, topicWith: { _ in nil }, backup: models.backup)
        for _ in 0..<2 {
            view.open(.practice, navigation)
            #expect(navigation.screen == .practice && models.tour.isAside)
            models.tour.comeBack()
        }
        navigation.back()
        #expect(navigation.screen == nil && navigation.destination == .today)
    }

    @Test func aRestoreFromTheFirstStepStartsTheScreensAgainOnTheRestoredTour() async throws {
        let old = try launch("old")
        old.practice.study.logLesson("Cell cycle")
        let file = try await export(old.practice.study)
        let first = try launch(), study = first.practice.study
        var made = [0: first]
        let window = try show(Host(study: study, navigation: Navigation()) { generation in
            if made[generation] == nil { made[generation] = self.models(study) }
            return made[generation]!
        })
        defer { window.isHidden = true }
        settle(window) { false }
        #expect(first.tour.isShowing && first.tour.opening == .new)
        await first.backup.open(.success(file))
        // The tour's own question, over its first step.
        settle(window) { window.rootViewController?.presentedViewController != nil }
        #expect(first.backup.pending != nil && window.rootViewController?.presentedViewController != nil)
        first.backup.restore()
        // The sheet closes with an animation, which needs the main thread to itself.
        for _ in 0..<100 where made[1] == nil || window.rootViewController?.presentedViewController != nil { try await Task.sleep(for: .milliseconds(50)) }
        let after = try #require(made[1]?.tour)
        #expect(window.rootViewController?.presentedViewController == nil)
        #expect(after.isShowing && after.number == 1 && after.opening == .restored)
        #expect(study.lessons.count == 1)
    }

    /// Return moves on from every other step, but never confirms a date.
    @Test func returnDoesNotConfirmTheDate() async throws {
        let models = try launch(), keys = Keys()
        let window = try show(RootView(study: models.practice.study, account: Harness().app(), navigation: Navigation(), models: models).environment(\.keys, keys))
        defer { window.isHidden = true }
        func takesReturn() -> Bool { keys.items.contains { $0.key == .return } }
        for number in 1...models.tour.tour.steps.count {
            // The list of keys follows the page a moment later.
            for _ in 0..<40 {
                window.layoutIfNeeded()
                try await Task.sleep(for: .milliseconds(50))
                if keys.items.contains(where: { $0.title == "Back" }) == (number > 1), takesReturn() == (number != 2) { break }
            }
            #expect(takesReturn() == (number != 2), "step \(number)")
            models.tour.next()
        }
        #expect(models.practice.study.asksForExamDay)
    }

    /// In the app the system's menu button kept its old width when the text size changed, and broke its words. That doesn't happen in a
    /// test's window, so this checks what prevents it: the new size gets a new button.
    @Test func theTeachingStyleGetsANewButtonWhenTheTextSizeChanges() throws {
        let models = try launch()
        while models.tour.step.content != .tutor { models.tour.next() }
        let window = try show(RootView(study: models.practice.study, account: Harness().app(), navigation: Navigation(), models: models))
        defer { window.isHidden = true }
        func button() throws -> UIButton {
            for _ in 0..<12 { window.layoutIfNeeded(); RunLoop.main.run(until: .now + 0.05) }
            func all(_ view: UIView) -> [UIView] { [view] + view.subviews.flatMap(all) }
            return try #require(all(window).lazy.compactMap { $0 as? UIButton }.first { $0.showsMenuAsPrimaryAction })
        }
        let before = try button(), width = before.bounds.width
        #expect(try button() === before, "the same one until then")
        window.traitOverrides.preferredContentSizeCategory = .accessibilityExtraExtraExtraLarge
        let after = try button()
        #expect(after !== before && after.bounds.width > width)
    }

    /// Portrait, landscape and a narrow window, at the normal and the largest text size.
    @Test(arguments: [CGSize(width: 834, height: 1210), CGSize(width: 1210, height: 834), CGSize(width: 375, height: 800)], [DynamicTypeSize.large, .accessibility5])
    func everyStepFits(_ size: CGSize, _ type: DynamicTypeSize) throws {
        let models = try launch(), study = models.practice.study, navigation = Navigation()
        let window = UIWindow(windowScene: try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first))
        defer { window.isHidden = true }
        window.frame = CGRect(origin: .zero, size: size)
        window.rootViewController = UIHostingController(rootView: RootView(study: study, account: Harness().app(), navigation: navigation, models: models).dynamicTypeSize(type))
        window.makeKeyAndVisible()
        func update() { for _ in 0..<5 { window.layoutIfNeeded(); RunLoop.main.run(until: .now + 0.05) } }
        func scrolls(_ view: UIView) -> [UIScrollView] { ((view as? UIScrollView).map { [$0] } ?? []) + view.subviews.flatMap(scrolls) }
        for number in 1...models.tour.tour.steps.count {
            update()
            let page = try #require(scrolls(window).first { $0.bounds.width > size.width * 0.9 }, "step \(number)")
            #expect(page.contentSize.width <= size.width + 1, "step \(number) is too wide")
            #expect(page.bounds.height - page.adjustedContentInset.top - page.adjustedContentInset.bottom > size.height * 0.3, "step \(number) leaves too little room")
            if !models.tour.isLast { models.tour.next() }
        }
        // Going somewhere makes way for it.
        navigation.destination = .recall
        update()
        #expect(models.tour.isAside && !models.tour.isShowing)
    }

    private func run(_ file: URL, _ sql: String) throws {
        var database: OpaquePointer?
        defer { sqlite3_close(database) }
        try #require(sqlite3_open(file.path(percentEncoded: false), &database) == SQLITE_OK)
        try #require(sqlite3_exec(database, sql, nil, nil, nil) == SQLITE_OK, "\(String(cString: sqlite3_errmsg(database)))")
    }
}
