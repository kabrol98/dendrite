import DendriteCore
import DendriteStoreSQLite
import Foundation
import SQLite3
import SwiftUI
import Testing
import UIKit
@testable import Dendrite

/// Timed sections on the passages that ship with the app and five made-up sums for each topic.
@MainActor final class TimedSectionTests {
    private static let starter: StarterBank = {
        var starter = try! StarterBank.fullDemo()
        starter.addShippedPassages()
        return starter
    }()

    private let clock = StudyClock()
    private let started: ContinuousClock.Instant
    /// Changing it is a restart.
    private var boot = "first"
    private let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)

    init() throws {
        started = clock.uptime
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    deinit { try? FileManager.default.removeItem(at: folder) }

    private func path(_ name: String) -> String { folder.appending(path: name + ".sqlite").path(percentEncoded: false) }

    private func study(_ name: String = "live", store: (any StudyStore)? = nil) throws -> StudyModel {
        try StudyModel(store: store ?? SQLiteStudyStore(path: path(name)), deck: StudyModel.bundledDeck(), starter: Self.starter, now: { [clock] in clock.now })
    }

    private func model(_ study: StudyModel) -> TimedSectionModel {
        TimedSectionModel(practice: PracticeModel(study: study)) { [unowned self] in
            ClockReading(boot: boot, uptime: (clock.uptime - started) / .seconds(1), wall: clock.now.millisecondsSince1970)
        }
    }

    /// Opening the same name again is a relaunch.
    private func launch(_ name: String = "live") throws -> TimedSectionModel { model(try study(name)) }

    private func begin(_ model: TimedSectionModel, _ section: ExamSection = .bioBiochem, _ length: SectionLength = .full) {
        model.appeared()
        model.choose(section)
        model.length = length
        model.start()
    }

    private func answer(_ model: TimedSectionModel, right: Bool = true) throws {
        let content = try #require(model.item).content
        model.pick(right ? content.keyID : try #require(content.options.first { $0.id != content.keyID }).id)
    }

    private func edit(_ name: String, _ sql: String) throws {
        var database: OpaquePointer?
        defer { sqlite3_close(database) }
        try #require(sqlite3_open(path(name), &database) == SQLITE_OK && sqlite3_exec(database, sql, nil, nil, nil) == SQLITE_OK)
    }

    /// How many sections the passages that ship can make.
    private func most(_ section: ExamSection, _ length: SectionLength) throws -> Int {
        var starter = try StarterBank.demo()
        starter.addShippedPassages()
        return starter.passages.count { $0.section == section.rawValue } / length.passages
    }

    // MARK: On screen

    /// The whole app, so this also covers the section taking the place of the tabs, and its results opening after it.
    @Test(arguments: [(CGSize(width: 1210, height: 834), DynamicTypeSize.large), (CGSize(width: 834, height: 1210), .accessibility5)])
    func theSectionTakesTheScreenAndItsResultsFollow(_ size: CGSize, _ type: DynamicTypeSize) async throws {
        let study = try study(), account = AppModel.standard(), models = ScreenModels(study: study, account: account), navigation = Navigation()
        study.setExamDay(clock.now.localDay.adding(days: 80))
        let window = UIWindow(windowScene: try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first))
        window.frame = CGRect(origin: .zero, size: size)
        window.rootViewController = UIHostingController(rootView: RootView(study: study, account: account, navigation: navigation, models: models).environment(\.horizontalSizeClass, .regular).dynamicTypeSize(type))
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        func settle() async throws { for _ in 0..<10 { window.layoutIfNeeded(); try await Task.sleep(for: .milliseconds(50)) } }
        models.timed.appeared()
        models.timed.start()
        try await settle()
        #expect(models.timed.screen == .running && navigation.screen == nil)
        models.timed.end()
        try await settle()
        #expect(navigation.screen == .timed)
        navigation.back()
        #expect(navigation.screen == nil && navigation.destination == .today)
    }

    /// The whole app, with keys of its own.
    private func show(_ models: ScreenModels, _ study: StudyModel, _ account: AppModel, _ keys: Keys, _ navigation: Navigation = Navigation()) throws -> UIWindow {
        models.finishTours()
        let window = UIWindow(windowScene: try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first))
        window.rootViewController = UIHostingController(rootView: RootView(study: study, account: account, navigation: navigation, models: models).environment(\.keys, keys))
        window.makeKeyAndVisible()
        return window
    }
    private func settle(_ window: UIWindow, seconds: Double = 1) async throws {
        for _ in 0..<Int(seconds * 20) { window.layoutIfNeeded(); try await Task.sleep(for: .milliseconds(50)) }
    }
    private func showsPages(_ keys: Keys) -> Bool { keys.items.contains { $0.title == "All shortcuts" } }

    /// Nothing opens the app before its answers can be read: no page, no key and no request. Return used to.
    @Test(arguments: [true, false]) func allOfItWaitsForTheAnswers(passagesComeFirst: Bool) async throws {
        let store = FailingStore(), before = model(try study(store: store))
        begin(before)
        try answer(before)
        let left = before.unanswered.count
        (store.failsToReadPassages, store.failsToReadBank) = (true, true)
        let study = try study(store: store), account = Harness().app(), models = ScreenModels(study: study, account: account), keys = Keys()
        let window = try show(models, study, account, keys)
        defer { window.isHidden = true }
        try await settle(window, seconds: 5)
        keys.press("0 \r")
        try await settle(window)
        let isClosed = account.isInTimedSection() && !showsPages(keys) && !study.saveFailed
        #expect(isClosed)
        if passagesComeFirst { store.failsToReadPassages = false } else { store.failsToReadBank = false }
        try await settle(window, seconds: 2)
        let isStillClosed = account.isInTimedSection() && !showsPages(keys), isRunning = models.timed.screen == .running
        #expect(isStillClosed && isRunning == passagesComeFirst)
        (store.failsToReadPassages, store.failsToReadBank) = (false, false)
        try await wait(for: "the section") { models.timed.screen == .running && !models.practice.isUnreadable }
        let isBack = account.isInTimedSection() && models.timed.unanswered.count == left
        #expect(isBack)
    }

    /// Without a section too.
    @Test func allOfItWaitsForTheQuestionBank() async throws {
        let store = FailingStore()
        _ = try study(store: store)
        store.failsToReadBank = true
        let study = try study(store: store), account = Harness().app(), models = ScreenModels(study: study, account: account), keys = Keys()
        let window = try show(models, study, account, keys)
        defer { window.isHidden = true }
        try await settle(window)
        let isClosed = account.isInTimedSection() && !showsPages(keys)
        #expect(isClosed)
        store.failsToReadBank = false
        try await settle(window, seconds: 2)
        let isOpen = !account.isInTimedSection() && showsPages(keys) && models.practice.hasQuestions
        #expect(isOpen)
    }

    /// Here the section itself can be read, but not its answers. Everything is still there afterwards.
    @Test func aDamagedDatabaseLosesNothingMeanwhile() async throws {
        let before = try launch()
        begin(before)
        try answer(before)
        let left = before.unanswered.count, study = try study()
        try edit("live", "ALTER TABLE passage_uses RENAME TO away")
        let account = Harness().app(), models = ScreenModels(study: study, account: account), keys = Keys()
        let window = try show(models, study, account, keys)
        defer { window.isHidden = true }
        try await settle(window, seconds: 4)
        let isClosed = account.isInTimedSection() && !showsPages(keys)
        #expect(isClosed)
        try edit("live", "ALTER TABLE away RENAME TO passage_uses")
        try await wait(for: "the section") { models.timed.screen == .running }
        let isBack = account.isInTimedSection() && models.timed.unanswered.count == left
        #expect(isBack)
    }

    /// The same when reading fails later, and it passes by itself.
    @Test func pagesComeBackWhenTheAnswersCanBeReadAgain() async throws {
        let store = FailingStore(), study = try study(store: store), account = Harness().app(), models = ScreenModels(study: study, account: account), keys = Keys(), navigation = Navigation()
        let window = try show(models, study, account, keys, navigation)
        defer { window.isHidden = true }
        try await settle(window)
        let isOpenAtFirst = showsPages(keys) && !account.isInTimedSection()
        #expect(isOpenAtFirst)
        let search = try #require(keys.items.first { $0.title == "Search topics" }).id, moves = navigation.moves
        store.failsToReadPassages = true
        let asksToWait = account.isInTimedSection()
        #expect(asksToWait)
        try await settle(window)
        let isCovered = !showsPages(keys)
        #expect(isCovered)
        keys.press(search)
        let hasNotMoved = navigation.moves == moves && navigation.screen == nil && navigation.destination == .today
        #expect(hasNotMoved)
        store.failsToReadPassages = false
        try await settle(window, seconds: 2)
        let isOpenAgain = showsPages(keys) && !account.isInTimedSection()
        #expect(isOpenAgain)
    }
}
