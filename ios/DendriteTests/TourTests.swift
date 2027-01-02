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

    // MARK: When it shows

    @Test func aNewInstallShowsItAndOffersARestoreFirst() throws {
        let models = try launch()
        #expect(models.tour.isShowing && models.tour.step.content == .welcome && models.tour.opening == .new)
    }

    @Test func anUpdateWithDataShowsItOnceAndChangesNoSetting() throws {
        let before = try launch()
        before.practice.study.logLesson("Cell cycle")
        before.practice.study.update { $0.rename("Ivy"); $0.style = .coach }
        before.exams.add("Trial", on: clock.now.localDay.adding(days: 30))
        let saved = try settings(before.practice.study)

        let models = try launch()
        #expect(models.tour.isShowing && models.tour.opening == .updated)
        walkToTheEnd(models.tour)
        models.tour.finish()
        #expect(try !models.tour.isShowing && settings(models.practice.study) == saved)
        #expect(try !launch().tour.isShowing)
    }

    /// The first tour of a new install stays one after a relaunch. Someone who had an earlier version is not new, studied or not.
    @Test func onlyANewInstallIsGreetedAsNew() throws {
        let first = try launch()
        _ = first.whatsNew
        #expect(first.tour.opening == .new && first.tour.welcome(nil).hasPrefix("Check a few settings"))
        let second = try launch()
        #expect(second.tour.opening == .new, "closed on the first step")

        try second.practice.study.store.saveSetting(WhatsNewModel.key, nil)
        let updated = try launch()
        _ = updated.whatsNew
        #expect(updated.tour.isShowing && updated.tour.opening == .updated && updated.tour.welcome(nil).hasPrefix("Check a few settings"), "no history to speak of")

        updated.practice.study.eraseEverything()
        let erased = models(updated.practice.study)
        #expect(erased.tour.opening == .new)
    }

    @Test func doneLeadsToTodayFromAnyPageSheLookedAt() throws {
        let models = try launch(), navigation = Navigation()
        let view = TourView(tour: models.tour, study: models.practice.study, account: Harness().app(), exams: models.exams, sessions: models.practice, backup: models.backup)
        walkToTheEnd(models.tour)
        view.open(.topic("circuits", .solve), navigation)
        models.tour.comeBack()
        #expect(navigation.destination == .recall)
        view.finish(navigation)
        #expect(navigation.destination == .today && navigation.screen == nil && models.tour.stage == .closed)
    }

    @Test func closingMidwayKeepsThePlaceAndTheSettings() throws {
        let first = try launch()
        first.tour.next()
        first.exams.moveMCAT(to: clock.now.localDay.adding(days: 90))
        first.tour.next()
        first.exams.add("Trial", on: clock.now.localDay.adding(days: 30))
        let second = try launch()
        #expect(second.tour.isShowing && second.tour.step == first.tour.step && second.tour.number == 3)
        #expect(second.exams.mcatDay == clock.now.localDay.adding(days: 90) && second.exams.exams.map(\.name) == ["Trial"])
        second.tour.back()
        #expect(try launch().tour.number == 2)
    }

    @Test(arguments: [0, 2]) func skippingIsForGood(after steps: Int) throws {
        let models = try launch()
        for _ in 0..<steps { models.tour.next() }
        models.tour.finish()
        for _ in 0..<2 { #expect(try !launch().tour.isShowing) }
        #expect(try launch().practice.study.asksForExamDay, "Today still asks for a date that was never confirmed")
    }

    @Test func replayingStartsAtTheBeginningAndResumesToo() throws {
        let models = try launch()
        walkToTheEnd(models.tour)
        models.tour.finish()
        models.tour.replay()
        #expect(models.tour.isShowing && models.tour.number == 1)
        models.tour.next()
        #expect(try launch().tour.number == 2)
        try launch().tour.finish()
        #expect(try !launch().tour.isShowing)
    }

    @Test func aPlaceThisVersionDoesNotKnowStartsAgain() throws {
        let study = try launch().practice.study
        study.save(TourModel.key, TourProgress(step: "from another version"))
        #expect(try launch().tour.number == 1 && launch().tour.isShowing)
    }

    /// Nothing but opening the app, a restore or a replay brings it up, so it can't land on a lesson or a session.
    @Test func itStepsAsideAndStaysThere() throws {
        let models = try launch()
        models.tour.stepAside()
        #expect(!models.tour.isShowing && models.tour.isAside)
        models.practice.start("enzymes", .five)
        models.practice.answer(try #require(models.practice.question).content.keyID)
        models.exams.refresh()
        #expect(!models.tour.isShowing && models.tour.isAside)
        models.tour.comeBack()
        #expect(models.tour.isShowing && models.tour.number == 1)
        models.tour.finish()
        models.tour.stepAside()
        models.tour.comeBack()
        #expect(!models.tour.isShowing && !models.tour.isAside)
    }

    // MARK: Restoring

    @Test func aRestoreShowsItAgainFromTheStart() async throws {
        let old = try launch("old")
        old.practice.study.logLesson("Cell cycle")
        old.practice.study.update { $0.rename("Ivy") }
        old.exams.moveMCAT(to: clock.now.localDay.adding(days: 50))
        old.exams.add("Trial", on: clock.now.localDay.adding(days: 30))
        old.tour.next()
        old.tour.finish()
        let file = try await export(old.practice.study), saved = try settings(old.practice.study)

        let new = try launch("new"), study = new.practice.study
        new.tour.next()
        new.tour.finish()
        for _ in 0..<2 {
            try await restore(file, into: study)
            // The screens of before can't write to the restored data.
            new.tour.next()
            let after = models(study)
            #expect(after.tour.isShowing && after.tour.number == 1 && after.tour.opening == .restored)
            #expect(try settings(study) == saved && !study.asksForExamDay)
            after.tour.finish()
            #expect(try !launch("new").tour.isShowing)
        }
    }

    /// 0.1.3 had no fact cards, exam mistakes or confirmed date. 0.2.0 had the first two.
    @Test(arguments: ["0.1.3", "0.2.0"]) func anOlderBackupShowsItAndKeepsItsSettings(_ version: String) async throws {
        let old = try launch("old")
        old.practice.study.logLesson("Cell cycle")
        old.exams.add("Trial", on: clock.now.localDay.adding(days: 30))
        let file = try await export(old.practice.study)
        let preferences = #"{"tutorName":"Ivy","style":"coach","examDay":"2027-05-01"}"#
        try run(file, "UPDATE settings SET value = CAST('\(preferences)' AS BLOB) WHERE key = 'preferences'; INSERT OR IGNORE INTO settings VALUES ('preferences', CAST('\(preferences)' AS BLOB)); DELETE FROM settings WHERE key = 'tour'")
        if version == "0.1.3" {
            try run(file, """
                DROP TABLE fact_reviews; DROP TABLE fact_marks; DROP TABLE mistake_entries; DROP TABLE mistake_exams;
                DELETE FROM grdb_migrations WHERE identifier IN ('v5-fact-cards', 'v6-exam-mistakes'); VACUUM
                """)
        }
        let plan = try #require(try old.practice.study.store.setting(ExamPlanModel.key))

        let new = try launch("new"), study = new.practice.study
        new.tour.finish()
        try await restore(file, into: study)
        let after = models(study)
        #expect(after.tour.isShowing && after.tour.opening == .restored)
        walkToTheEnd(after.tour)
        after.tour.finish()
        #expect(try settings(study) == [Data(preferences.utf8), plan])
        #expect(study.preferences.tutorName == "Ivy" && study.preferences.style == .coach && study.preferences.examDay == "2027-05-01" && study.asksForExamDay)
    }

    @Test func aFailedRestoreDoesNotBringItBack() async throws {
        let file = try await export(launch("old").practice.study)
        let models = try launch()
        models.tour.finish()
        let model = BackupModel(study: models.practice.study, folder: folder.appending(path: "work"))
        await model.open(.success(file))
        try Lock(path("study")).hold { model.restore() }
        #expect(models.practice.study.generation == 0)
        #expect(try !launch().tour.isShowing)
    }

    @Test func erasingDoesNotBringAFinishedTourBack() throws {
        let models = try launch(), study = models.practice.study
        models.tour.finish()
        study.eraseEverything()
        #expect(try !self.models(study).tour.isShowing && !launch().tour.isShowing)
        let other = try launch("other")
        other.tour.next()
        other.practice.study.eraseEverything()
        #expect(try launch("other").tour.number == 1 && launch("other").tour.isShowing)
    }

    @Test func theFirstStepSaysTheSignInIsNotRestoredUnlessConnected() async throws {
        let models = try launch()
        #expect(!models.tour.welcome(.signedOut(registered: false)).contains("backup"))
        try await restore(export(launch("old").practice.study), into: models.practice.study)
        let after = self.models(models.practice.study).tour
        #expect(after.number == 1 && after.welcome(.signedOut(registered: true)).contains("connect ChatGPT in Profile"))
        #expect(after.welcome(.signedIn(plan: true)).contains("comes from the backup") && !after.welcome(.signedIn(plan: true)).contains("ChatGPT"))
        // Connected, but not allowed to use the plan.
        let limited = after.welcome(.signedIn(plan: false))
        #expect(limited.contains("Allow plan use in Profile") && !limited.contains("sign-in") && !limited.contains("connect"))
    }

    // MARK: Opening things from it

    @Test func openingAFeatureFromTheLastStepFinishesItButKeepsTheWayBack() throws {
        let models = try launch()
        models.tour.next()
        models.tour.stepAside()
        #expect(try launch().tour.number == 2, "Only the last step finishes it")
        models.tour.comeBack()
        while !models.tour.isLast { models.tour.next() }
        models.tour.stepAside()
        #expect(try models.tour.isAside && !launch().tour.isShowing && !launch().tour.isAside)
        models.tour.comeBack()
        #expect(try models.tour.isShowing && models.tour.isLast && !launch().tour.isShowing)
        models.tour.replay()
        #expect(try models.tour.number == 1 && launch().tour.isShowing)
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
        let view = TourView(tour: models.tour, study: study, account: Harness().app(), exams: models.exams, sessions: models.practice, backup: models.backup)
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

    // MARK: The screens

    @Test func everyStepHasItsOwnNameAndPlainText() {
        let steps = Tour.features.steps, items = steps.flatMap(\.features)
        #expect(Set(steps.map(\.id)).count == steps.count && Set(items.map(\.id)).count == items.count && steps.count <= 8)
        for text in items.map(\.text) { #expect(text.count { ".?!".contains($0) } <= 2, "\(text)") }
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
