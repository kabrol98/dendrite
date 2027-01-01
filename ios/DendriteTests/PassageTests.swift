import DendriteCore
import DendriteStoreSQLite
import Foundation
import SQLite3
import SwiftUI
import Testing
import UIKit
@testable import Dendrite

/// Science passages on the ones that ship with the app, with the made-up question bank.
@MainActor final class PassageTests {
    private let clock = StudyClock()
    private let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)

    init() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: folder) }

    private func path(_ name: String) -> String { folder.appending(path: name + ".sqlite").path(percentEncoded: false) }

    /// Opening the same name again is a relaunch.
    private func study(_ name: String = "live") throws -> StudyModel {
        var starter = try StarterBank.demo()
        starter.addShippedPassages()
        return try StudyModel(store: SQLiteStudyStore(path: path(name)), deck: StudyModel.bundledDeck(), starter: starter, now: { [clock] in clock.now })
    }

    private func launch(_ name: String = "live") throws -> PassageModel { PassageModel(practice: PracticeModel(study: try study(name))) }

    private func answer(_ model: PassageModel, right: Bool = true) throws {
        let content = try #require(model.question).content
        model.pick(right ? content.keyID : try #require(content.options.first { $0.id != content.keyID }).id)
        model.check()
    }

    // MARK: Choosing

    /// How many passages ship.
    private static let shipped = 159

    @Test func everyPassageShips() throws {
        let clock = ContinuousClock()
        var starter = try StarterBank.demo()
        let time = clock.measure { starter.addShippedPassages() }
        print("Loaded passages in \(time)")
        #expect(starter.passages.count == Self.shipped && Dictionary(grouping: starter.passages, by: \.section).mapValues(\.count) == ["BB": 39, "CP": 60, "PS": 60])
        #expect(starter.questions.count == 13, "the question bank does not grow")
    }

    @Test func unusedPassagesComeFirst() throws {
        let model = try launch()
        var sections: [String] = []
        for _ in 0..<3 {
            model.start()
            sections.append(try #require(model.passage).section)
            model.finish()
        }
        #expect(Set(sections) == ["BB", "CP", "PS"], "any section means the one used least")
        #expect(model.unusedCount(.init()) == Self.shipped - 3)

        let topic = try #require(model.topics(in: "CP").first { $0.unused > 1 })
        model.filter = .init(section: "CP", topicID: topic.id)
        var seen: [String] = []
        while let offer = model.offer(model.filter), !offer.isRepeat {
            #expect(offer.passage.section == "CP" && offer.passage.questions.contains { $0.topicID == topic.id })
            model.start()
            seen.append(offer.passage.id)
            model.finish()
        }
        #expect(Set(seen).count == topic.unused && seen.count == topic.unused)
        let again = try #require(model.offer(model.filter))
        #expect(again.isRepeat && model.unusedCount(model.filter) == 0)
        model.start()
        #expect(model.screen == .question && model.passage == again.passage)
    }

    // MARK: Answering

    @Test func aPassageFromStartToResults() throws {
        let model = try launch()
        model.start()
        let all = model.questions, passage = try #require(model.passage)
        #expect(model.record.usedPassageIDs == [passage.id] && model.number == 1 && model.screen == .question)
        model.next()
        #expect(model.number == 1, "an unanswered question cannot be skipped")
        try answer(model)
        model.pick(all[0].content.options.first { $0.id != all[0].content.keyID }!.id)
        #expect(model.current?.optionID == all[0].content.keyID && model.picked == nil, "the first answer counts")
        model.next()
        model.showHint()
        try answer(model)
        model.next()
        try answer(model, right: false)
        for _ in 3..<all.count { model.next(); try answer(model) }
        #expect(model.isLast)
        model.next()
        #expect(model.screen == .results && model.score == Tally(correct: all.count - 2, total: all.count))
        #expect(model.comingBack?.count == 2 && model.comingBack?.from == clock.now.localDay.adding(days: 1))
        #expect(model.practice.bank.reviews(at: clock.now).map(\.question.id) == [all[1].id, all[2].id])
        model.closeResults()
        #expect(model.screen == .choosing && model.session == nil)
    }

    /// The passage's own results, Share and the study session agree: the miss stays.
    @Test func aRepeatOnTheSameDayDoesNotMakeUpForAMiss() throws {
        let practice = PracticeModel(study: try study()), passage = try #require(practice.study.starter?.passages.first { $0.questions.count > 1 })
        let first = PassageSession(id: "first", kind: .practice, section: passage.section, started: clock.now), missed = passage.questions[0]
        // Every other passage is used up too.
        for (index, other) in (practice.study.starter?.passages ?? []).filter({ $0.id != passage.id }).enumerated() {
            var session = PassageSession(id: "\(index)", kind: .practice, section: other.section, started: clock.now)
            session.ended = clock.now
            try practice.study.store.startPassages(session, reserving: session.reserve([other]))
        }
        var ended = first
        ended.ended = clock.now
        try practice.study.store.startPassages(ended, reserving: first.reserve([passage]))
        let wrong = try #require(missed.content.options.first { $0.id != missed.content.keyID }).id
        try practice.study.store.savePassages(ended, use: QuestionUse(sessionID: "first", questionID: missed.id, optionID: wrong, used: clock.now), hiding: nil)
        practice.reload()
        clock.advance(minutes: 10)
        let model = PassageModel(practice: practice), topic = missed.topicID
        model.filter = .init(section: passage.section, topicID: topic)
        while model.passage?.id != passage.id { model.finish(); model.closeResults(); model.start() }
        try answer(model)
        model.next()
        try answer(model)
        model.finish()
        let leavesOutTheMiss = model.score == Tally(correct: 1, total: 1) && model.uncounted == 1
        #expect(leavesOutTheMiss, "the one missed earlier today doesn't count")
        let use = try #require(model.use(missed.id))
        let staysDue = model.comingBack?.count == 1 && practice.bank.result(of: use) == .seen
        #expect(staysDue)
    }

    /// None of it counts, so there is no score, and the topics stay as they were. A slip changes nothing either.
    @Test func aWholeRepeatOnTheSameDayHasNoScore() throws {
        let study = try study(), models = ScreenModels(study: study, account: Harness().app()), practice = models.practice
        let passage = try #require(study.starter?.passages.first { $0.questions.count > 2 }), others = (study.starter?.passages ?? []).filter { $0.id != passage.id }
        for (index, other) in others.enumerated() {
            var session = PassageSession(id: "\(index)", kind: .practice, section: other.section, started: clock.now)
            session.ended = clock.now
            try study.store.startPassages(session, reserving: session.reserve([other]))
        }
        let model = PassageModel(practice: practice)
        func sit(slipsOnce: Bool) throws {
            clock.advance(minutes: 1)
            while model.passage?.id != passage.id { model.finish(); model.closeResults(); model.start() }
            for index in passage.questions.indices {
                try answer(model, right: !(slipsOnce && index == 0))
                model.next()
            }
        }
        try sit(slipsOnce: false)
        let count = passage.questions.count, first = model.score, before = models.strengths.strengths?.standings
        model.closeResults()
        try sit(slipsOnce: true)
        let hasNoScore = first == Tally(correct: count, total: count) && model.score == Tally() && model.uncounted == count && model.answered.count == count
        #expect(hasNoScore)
        let after = models.strengths.strengths?.standings, isUnchanged = before != nil && before?.map(\.questions) == after?.map(\.questions)
        #expect(isUnchanged)
    }

    @Test func finishingWithNothingAnsweredStillUsesThePassage() throws {
        let model = try launch()
        model.start()
        model.finish()
        #expect(model.screen == .choosing && model.notice?.text.contains("still counts as used") == true && model.unusedCount(.init()) == Self.shipped - 1)
        #expect(model.practice.dueCount == 0 && model.practice.bank.questions.count == 13)
    }

    @Test func aRelaunchReturnsToTheQuestionAndThePlaceInThePassage() throws {
        var model = try launch()
        model.start()
        let (passage, questions) = (model.passage, model.questions)
        try answer(model)
        model.next()
        model.scrolled(to: 0.37)
        model.savePlace()
        model = try launch()
        #expect(model.screen == .question && model.passage == passage && model.question == questions[1] && model.scroll == 0.37)
        #expect(model.summary.contains(try #require(passage).title))
        // An answered question stays on screen with its explanation until Next.
        try answer(model, right: false)
        model = try launch()
        #expect(model.question == questions[1] && model.current?.optionID != nil && model.scroll == 0.37)
        model.next()
        #expect(model.question == questions[2] && model.scroll == 0.37, "the passage stays where it was between questions")
        model.finish()
        #expect(try launch().screen == .choosing)
    }

    @Test func aFailedSaveChangesNothing() throws {
        let model = try launch()
        model.start()
        let question = model.question
        try edit("live", "CREATE TRIGGER full BEFORE UPDATE ON passage_uses BEGIN SELECT RAISE(ABORT, 'full'); END; CREATE TRIGGER full2 BEFORE INSERT ON passage_uses BEGIN SELECT RAISE(ABORT, 'full'); END;")
        try answer(model)
        #expect(model.current?.optionID == nil && model.question == question && model.practice.study.saveFailed)
    }

    // MARK: Looks wrong

    @Test func hidingMovesOnAndUndoReturns() throws {
        let model = try launch()
        model.start()
        let all = model.questions
        model.hide(all[0].id)
        #expect(model.question == all[1] && model.questions.count == all.count - 1 && model.practice.bank.hidden.map(\.id) == [all[0].id])
        model.undoHide()
        #expect(model.question == all[0] && model.practice.bank.hidden.isEmpty && model.notice == nil)
        for _ in 1..<all.count { try answer(model); model.next() }
        #expect(model.isLast)
        model.hide(try #require(all.last).id)
        #expect(model.screen == .results && model.score.total == all.count - 1)
        model.undoHide()
        #expect(model.screen == .question && model.question == all.last && model.session?.ended == nil, "hiding the last question by mistake does not lose it")
        try answer(model)
        model.next()
        model.hide(all[0].id)
        #expect(model.screen == .results && model.score.total == all.count - 1)
        // Brought back from the list in Study session.
        model.practice.bringBack(all[0].id)
        model.appeared()
        #expect(model.score.total == all.count)
    }

    // MARK: Elsewhere

    @Test func aMissReturnsInAStudySessionWithItsPassageAndNothingIsSent() throws {
        let model = try launch(), practice = model.practice
        model.start()
        let (passage, question) = (try #require(model.passage), try #require(model.question))
        try answer(model, right: false)
        model.finish()
        clock.advance(days: 1)
        practice.refresh()
        #expect(practice.dueCount == 1)
        practice.startReview()
        #expect(practice.question?.id == question.id && practice.passage == passage)
        let relaunched = PracticeModel(study: try study())
        #expect(relaunched.question?.id == question.id && relaunched.passage == passage)
        relaunched.answer(question.content.keyID)
        #expect(relaunched.answered(question.id) == nil, "no way to ask ChatGPT about a passage")
        relaunched.finish()
        #expect(relaunched.report?.review == Tally(correct: 1, total: 1) && relaunched.dueCount == 0)
        clock.advance(days: 30)
        relaunched.refresh()
        #expect(relaunched.dueCount == 0)
    }

    @Test func hidingAPassageQuestionThatIsOpenInASessionMovesTheSessionOn() throws {
        let model = try launch(), practice = model.practice
        model.start()
        try answer(model, right: false)
        let id = try #require(model.question).id
        model.finish()
        clock.advance(days: 1)
        practice.refresh()
        practice.startReview()
        model.hide(id)
        #expect(practice.screen != .question && practice.bank.hidden.map(\.id) == [id])
    }

    // MARK: Backups and erasing

    @Test func aQuestionAnUpdateAddsIsNotAskedInAnOpenPassage() throws {
        let old = try launch()
        old.start()
        try answer(old)
        let passage = try #require(old.passage), added = passage.questions[1].id
        // As if the version that started it didn't have this question.
        try edit("live", "DELETE FROM passage_uses WHERE question_id = '\(added)'")
        let model = try launch()
        #expect(model.passage?.id == passage.id && model.questions.count == passage.questions.count - 1 && !model.questions.contains { $0.id == added })
        for _ in model.questions.dropFirst() {
            model.next()
            #expect(model.question != nil && model.current != nil)
            try answer(model)
        }
        model.next()
        #expect(model.screen == .results && model.score.total == model.questions.count)
    }

    @Test func aPassageGoesOnWithoutASavedUseItCannotRead() throws {
        let model = try launch()
        model.start()
        try answer(model)
        let broken = try #require(model.passage).questions[1].id
        try edit("live", "UPDATE passage_uses SET option_id = 'e' WHERE question_id = '\(broken)'")
        let later = try launch()
        later.next()
        #expect(later.question?.id == later.passage?.questions[2].id && later.current != nil)
        // None of them can be read: no open passage, and another can be started.
        try edit("live", "UPDATE passage_uses SET option_id = 'e'")
        let none = try launch()
        #expect(none.screen == .choosing && none.openPassage == nil && none.offer(.init())?.isRepeat == false)
        none.start()
        #expect(none.question != nil && none.current != nil)
    }

    @Test func aPassageWaitingInATimedSectionIsNotRepeated() throws {
        let study = try study(), all = try #require(study.starter?.passages.filter { $0.section == "BB" })
        let timed = PassageSession(id: "t", kind: .timed, section: "BB", limitMilliseconds: 60_000, started: clock.now)
        try study.store.startPassages(timed, reserving: timed.reserve(Array(all.dropFirst())))
        let model = PassageModel(practice: PracticeModel(study: study))
        model.filter = .init(section: "BB")
        #expect(model.offer(model.filter) == .init(passage: all[0], isRepeat: false))
        model.start()
        model.finish()
        #expect(model.offer(model.filter) == .init(passage: all[0], isRepeat: true))
    }

    private func edit(_ name: String, _ sql: String) throws {
        var database: OpaquePointer?
        defer { sqlite3_close(database) }
        try #require(sqlite3_open(path(name), &database) == SQLITE_OK && sqlite3_exec(database, sql, nil, nil, nil) == SQLITE_OK)
    }

    @Test(arguments: [true, false]) func aBackupBringsPassagesBackAndAnOlderOneHasNone(_ isOlder: Bool) async throws {
        let old = try launch("old")
        old.start()
        try answer(old, right: false)
        old.scrolled(to: 0.5)
        old.savePlace()
        // As 0.3 left its file, before passages.
        if isOlder {
            try edit("old", "DROP TABLE passage_sessions; DROP TABLE passage_uses; DROP TABLE passage_flags; DROP TABLE passage_marks; DELETE FROM grdb_migrations WHERE identifier IN ('v9-passages', 'v10-timed-sections'); DELETE FROM settings WHERE key = 'passage.place';")
        }
        let file = folder.appending(path: "file.dendritebackup")
        try (old.practice.study.store as! SQLiteStudyStore).writeBackup(to: file)

        let new = try launch("new"), study = new.practice.study
        new.start()
        new.finish()
        let backup = BackupModel(study: study, folder: folder.appending(path: "work"))
        await backup.open(.success(file))
        backup.restore()
        #expect(study.generation == 1 && backup.notice == nil && backup.unreadable == 0)
        new.start()
        #expect(new.screen == .choosing, "a screen from before the restore writes nothing")
        let restored = PassageModel(practice: PracticeModel(study: study))
        if isOlder {
            #expect(try study.store.passages() == PassageRecord() && restored.screen == .choosing && restored.unusedCount(.init()) == Self.shipped)
            restored.start()
            #expect(restored.screen == .question)
        } else {
            #expect(restored.question == old.question && restored.current?.optionID != nil && restored.scroll == 0.5)
        }
    }

    @Test func erasingClearsPassages() throws {
        let model = try launch(), study = model.practice.study
        model.start()
        try answer(model)
        study.eraseEverything()
        #expect(try study.store.passages() == PassageRecord())
        #expect(PassageModel(practice: PracticeModel(study: study)).screen == .choosing)
    }

    // MARK: On screen

    private func show(_ view: some View, size: CGSize, type: DynamicTypeSize = .large) async throws -> UIWindow {
        let window = UIWindow(windowScene: try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first))
        window.frame = CGRect(origin: .zero, size: size)
        window.rootViewController = UIHostingController(rootView: view.environment(Navigation()).environment(\.horizontalSizeClass, .regular).dynamicTypeSize(type).foregroundStyle(Color.ink).background(Color.canvas))
        window.makeKeyAndVisible()
        try await update(window)
        return window
    }

    /// Waits without holding the main thread, which the sign-in tests need within their time limit.
    private func update(_ window: UIWindow) async throws {
        for _ in 0..<12 {
            window.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(50))
        }
    }

    /// The passage's pane, then the question's.
    private func panes(_ window: UIWindow) -> [(view: UIScrollView, frame: CGRect)] {
        func find(_ view: UIView) -> [UIScrollView] { ((view as? UIScrollView).map { [$0] } ?? []) + view.subviews.flatMap(find) }
        return find(window).filter { $0.bounds.height > 60 }.map { ($0, $0.convert($0.bounds, to: window)) }.sorted { ($0.frame.minY, $0.frame.minX) < ($1.frame.minY, $1.frame.minX) }
    }

    @Test(arguments: [
        (CGSize(width: 1210, height: 700), DynamicTypeSize.large, true), (CGSize(width: 834, height: 1050), .large, false),
        (CGSize(width: 1210, height: 700), .accessibility5, false), (CGSize(width: 834, height: 1050), .accessibility5, false),
    ]) func thePassageIsBesideTheQuestionOrAboveIt(_ size: CGSize, _ type: DynamicTypeSize, _ isSideBySide: Bool) async throws {
        let model = try launch()
        model.start()
        let window = try await show(PassageView(model: model), size: size, type: type)
        defer { window.isHidden = true }
        let panes = panes(window)
        try #require(panes.count == 2)
        let (passage, question) = (panes[0].frame, panes[1].frame)
        if isSideBySide {
            #expect(passage.maxX <= question.minX + 1 && abs(passage.minY - question.minY) < 2 && passage.height > 500)
        } else {
            #expect(passage.maxY <= question.minY + 1 && abs(passage.width - size.width) < 2 && passage.height > 150 && question.height > 150, "\(passage) \(question)")
        }
        #expect(panes.allSatisfy { $0.view.contentSize.width <= $0.frame.width + 1 }, "nothing is wider than its pane")
    }

    @Test func thePassageKeepsItsPlaceBetweenQuestionsWhenTurnedAndAfterARelaunch() async throws {
        var model = try launch()
        model.start()
        let wide = CGSize(width: 1210, height: 700)
        var window = try await show(PassageView(model: model), size: wide)
        let pane = try #require(panes(window).first?.view), hidden = pane.contentSize.height - pane.bounds.height
        try #require(hidden > 200)
        pane.contentOffset.y = hidden * 0.5
        try await update(window)
        #expect(abs(model.scroll - 0.5) < 0.03, "\(model.scroll)")
        try answer(model)
        model.next()
        try await update(window)
        #expect(abs(pane.contentOffset.y - hidden * 0.5) < 3 && model.number == 2)
        // Turned: another height, the same part of the passage.
        window.frame.size = CGSize(width: 834, height: 1050)
        try await update(window)
        let turned = try #require(panes(window).first?.view)
        #expect(abs(turned.contentOffset.y / (turned.contentSize.height - turned.bounds.height) - 0.5) < 0.05)
        model.savePlace()
        window.isHidden = true

        model = try launch()
        window = try await show(PassageView(model: model), size: wide)
        defer { window.isHidden = true }
        let reopened = try #require(panes(window).first?.view)
        #expect(model.number == 2 && abs(reopened.contentOffset.y / (reopened.contentSize.height - reopened.bounds.height) - 0.5) < 0.05, "\(reopened.contentOffset)")
    }

    @Test func showingOnlyOnePaneKeepsBothPlaces() async throws {
        let model = try launch()
        model.start()
        let window = try await show(PassageView(model: model), size: CGSize(width: 834, height: 1050), type: .accessibility5)
        defer { window.isHidden = true }
        func find<V: UIView>(_ type: V.Type, in view: UIView) -> [V] { ((view as? V).map { [$0] } ?? []) + view.subviews.flatMap { find(type, in: $0) } }
        let picker = try #require(find(UISegmentedControl.self, in: window).first), both = panes(window)
        try #require(both.count == 2)
        let (passage, question) = (both[0].view, both[1].view)
        passage.contentOffset.y = 700
        question.contentOffset.y = 200
        try await update(window)
        let scroll = model.scroll
        for choice in [1, 2, 1, 0] {
            picker.selectedSegmentIndex = choice
            picker.sendActions(for: .valueChanged)
            try await update(window)
            #expect(panes(window).count == (choice == 0 ? 2 : 1))
            #expect(abs(model.scroll - scroll) < 0.01, "\(choice): \(model.scroll) \(scroll)")
        }
        #expect(scroll > 0.1 && abs(passage.contentOffset.y - 700) < 4 && abs(question.contentOffset.y - 200) < 4, "\(passage.contentOffset) \(question.contentOffset)")
    }

    /// Processor seconds the main thread uses in the next half second.
    private func mainThreadTime() -> Double {
        func now() -> Double {
            var usage = timespec()
            clock_gettime(CLOCK_THREAD_CPUTIME_ID, &usage)
            return Double(usage.tv_sec) + Double(usage.tv_nsec) / 1e9
        }
        let before = now()
        RunLoop.main.run(until: .now + 0.5)
        return now() - before
    }

    /// Nothing may keep laying itself out: a screen left alone uses no processor time.
    @Test(arguments: [CGSize(width: 1210, height: 834), CGSize(width: 834, height: 1210)], [DynamicTypeSize.large, .accessibility5])
    func thePassageRestsWhenLeftAlone(_ size: CGSize, _ type: DynamicTypeSize) async throws {
        // One with a chart and one with a table. Kept short, because measuring holds the main thread.
        for id in ["bb.p.salt_response_gene", "ps.p.quarry_panels"] {
            var starter = try StarterBank.demo()
            starter.addShippedPassages()
            starter.passages = starter.passages.filter { $0.id == id }
            try #require(starter.passages.count == 1)
            let study = try StudyModel(store: InMemoryStudyStore(), deck: StudyModel.bundledDeck(), starter: starter, now: { [clock] in clock.now })
            let account = Harness().app(), navigation = Navigation(), models = ScreenModels(study: study, account: account)
            models.passages.start()
            navigation.openPassages()
            let window = try await show(RootView(study: study, account: account, navigation: navigation, models: models), size: size, type: type)
            defer { window.isHidden = true }
            try await Task.sleep(for: .milliseconds(400))
            let used = mainThreadTime()
            #expect(used < 0.05, "\(id) used \(used) s in half a second")
        }
    }

    @Test func aReturningQuestionShowsItsPassage() async throws {
        let model = try launch()
        model.start()
        try answer(model, right: false)
        model.finish()
        clock.advance(days: 1)
        model.practice.refresh()
        model.practice.startReview()
        let topUps = ScreenModels(study: model.practice.study, account: Harness().app()).topUps
        let window = try await show(PracticeView(model: model.practice, topUps: topUps, passages: model), size: CGSize(width: 1210, height: 700))
        defer { window.isHidden = true }
        let panes = panes(window)
        #expect(panes.count == 2 && panes[0].frame.maxX <= panes[1].frame.minX + 1)
    }

    /// Draws every chart and table into the folder named by PASSAGE_GALLERY, for a person to look at. Skipped otherwise.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["PASSAGE_GALLERY"] != nil)) func gallery() async throws {
        let output = URL(filePath: try #require(ProcessInfo.processInfo.environment["PASSAGE_GALLERY"]))
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        var starter = try StarterBank.demo()
        starter.addShippedPassages()
        for (name, width, type, style) in [("normal", 525.0, DynamicTypeSize.large, UIUserInterfaceStyle.light), ("largest-dark", 754, .accessibility5, .dark)] {
            for passage in starter.passages {
                for (index, block) in passage.blocks.enumerated() {
                    let view: AnyView, kind: String
                    switch block {
                    case .text: continue
                    case .chart(let chart): (view, kind) = (AnyView(PassageChart(chart: chart)), "chart")
                    case .table(let table): (view, kind) = (AnyView(PassageTable(table: table)), "table")
                    }
                    let window = try await show(ScrollView { view.padding(8) }, size: CGSize(width: width + 16, height: 1100), type: type)
                    window.overrideUserInterfaceStyle = style
                    window.layoutIfNeeded()
                    let scroll = try #require(panes(window).first?.view), height = min(scroll.contentSize.height + scroll.adjustedContentInset.top + 8, 1100)
                    let image = UIGraphicsImageRenderer(size: CGSize(width: width + 16, height: height)).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: true) }
                    try #require(image.pngData()).write(to: output.appending(path: "\(name)-\(kind)-\(passage.id)-\(index).png"))
                    #expect(scroll.contentSize.width <= width + 17, "\(passage.id)")
                    window.isHidden = true
                }
            }
        }
    }
}

/// Axes and descriptions, without drawing.
struct PassageChartTests {
    @Test func axesHaveRoundValues() {
        #expect(ChartScale([0, 95], isLog: false).ticks == [0, 20, 40, 60, 80, 100])
        #expect(ChartScale([1950, 2010], isLog: false).domain == 1940...2020 || ChartScale([1950, 2010], isLog: false).domain == 1950...2010)
        #expect(ChartScale([-30, 0], isLog: false).domain == -30...0)
        #expect(ChartScale([36.5, 38.2], isLog: false).domain.lowerBound > 30, "far from zero")
        #expect(ChartScale([0.1, 0.3], isLog: false).ticks.allSatisfy { ChartScale.text($0).count <= 4 })
        #expect(ChartScale([40, 50], isLog: false, startsAtZero: true).domain.lowerBound == 0)
        #expect(ChartScale([7, 7], isLog: false).domain.contains(7))
    }

    @Test func logAxesUsePowersOfTenOrTheValues() {
        let wide = ChartScale([1e4, 1e9], isLog: true)
        #expect(wide.ticks.count == 6 && wide.ticks.map(wide.label).first == "10⁴" && wide.ticks.map(wide.label).last == "10⁹")
        let small = ChartScale([0.01, 100], isLog: true)
        #expect([1e6, 2e6, 2.5e7, 1e9].map(ChartScale([1e4, 1e9], isLog: true).label) == ["10⁶", "2×10⁶", "2.5×10⁷", "10⁹"])
        #expect(small.ticks.map(small.label) == ["0.01", "0.1", "1", "10", "100"])
        #expect(ChartScale([2.5, 100], isLog: true).ticks == [2, 5, 10, 20, 50, 100])
        #expect(ChartScale([250, 500, 1000, 4000], isLog: true, labelsValues: true).ticks == [250, 500, 1000, 4000])
    }

    @Test func horizontalAxesAreLabeledAtFewValues() {
        #expect(ChartScale([1950, 1970, 1990, 2010], isLog: false, labelsValues: true).ticks == [1950, 1970, 1990, 2010])
        let fromZero = ChartScale([20, 45, 80], isLog: false, labelsValues: true)
        #expect(fromZero.ticks == [0, 20, 45, 80] && fromZero.domain == 0...80)
        let many = ChartScale((1...12).map(Double.init), isLog: false, labelsValues: true)
        #expect(many.ticks == [0, 2, 4, 6, 8, 10, 12] && many.domain == 0...12)
    }

    @Test func numbersReadWell() {
        #expect([1950, 10_000, -4.5, 0.05].map { ChartScale.text($0) } == ["1950", "10,000", "−4.5", "0.05"])
    }

    @Test @MainActor func voiceOverReadsEveryValue() throws {
        var starter = try StarterBank.demo()
        starter.addShippedPassages()
        for passage in starter.passages {
            for case .chart(let chart) in passage.blocks {
                #expect(chart.spokenSummary.contains(chart.label) && chart.spokenSummary.contains(chart.y.label))
                for series in chart.series { #expect(chart.values(series).components(separatedBy: "; ").count == series.points.count && chart.spoken(series).hasPrefix(series.name)) }
                let y = chart.yScale
                #expect(chart.series.flatMap(\.points).allSatisfy { y.domain.contains($0.y) } && (3...12).contains(y.ticks.count), "\(passage.id) \(y.ticks)")
                if let x = chart.xScale { #expect(chart.series.flatMap(\.points).allSatisfy { x.domain.contains($0.x!) } && (2...13).contains(x.ticks.count), "\(passage.id) \(x.ticks)") }
            }
        }
        let errors = try #require(starter.passages.first { $0.id == "bb.p.salt_response_gene" })
        guard case .chart(let chart)? = errors.blocks.first(where: { if case .chart = $0 { true } else { false } }) else { Issue.record("no chart"); return }
        #expect(chart.spokenSummary.contains("error bars") && chart.spoken(chart.series[0]).contains("plus or minus"))
    }

    @Test func columnsShareTheWidth() {
        #expect(TableColumns.widths(300, least: [50, 50], ideal: [100, 100]) == [150, 150])
        #expect(TableColumns.widths(200, least: [50, 50], ideal: [250, 50]) == [150, 50])
        #expect(TableColumns.widths(90, least: [50, 50], ideal: [100, 100]) == nil)
    }
}
