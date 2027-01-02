import DendriteCore
import DendriteStoreSQLite
import Foundation
import SwiftUI
import Testing
import UIKit
@testable import Dendrite

/// The tutor's notebook, on real database files with made-up sums. "enzymes" has eight questions in two subtopics.
@MainActor final class NotebookTests {
    let clock = StudyClock()
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    private let tutor = GapTutor()
    private let guess = "You counted the ten as the first step, so your sum came out one off."

    init() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: folder) }

    private typealias App = (study: StudyModel, models: ScreenModels, gaps: GapModel, notebook: NotebookModel)

    /// Opening the same name again is a relaunch.
    private func launch(_ name: String = "live", cards: Bool = false) async throws -> App {
        let study = try StudyModel(
            store: SQLiteStudyStore(path: folder.appending(path: name + ".sqlite").path(percentEncoded: false)), deck: StudyModel.bundledDeck(), starter: .demo(),
            factCards: cards ? CardLibrary.bundled(nil) : nil, now: { [clock] in clock.now })
        let models = ScreenModels(study: study, account: Harness().app())
        let gaps = GapModel(study: study, practice: models.practice, strengths: models.strengths, guided: models.guided, service: tutor)
        await gaps.notebook.update()
        return (study, models, gaps, gaps.notebook)
    }

    private func ways(_ app: App) -> NotebookWays { NotebookWays(gaps: app.gaps, week: week(app), passages: app.models.passages, timed: app.models.timed) }

    private func week(_ app: App) -> WeekModel {
        WeekModel(study: app.study, exams: app.models.exams, sessions: app.models.practice, recall: app.models.plan, guided: app.models.guided, session: app.models.session, gaps: app.gaps)
    }

    private func practice(_ app: App, _ answers: [Bool]) throws {
        let model = app.models.practice
        model.start("enzymes", .freestyle)
        for isRight in answers {
            let content = try #require(model.question).content
            model.answer(isRight ? content.keyID : content.options.first { $0.id != content.keyID }!.id)
            model.next()
        }
        #expect(model.finish())
        model.closeReport()
    }

    /// At the tutor's guess, on a topic with three questions left.
    private func atGuess(_ app: App) async throws -> GapSession {
        try practice(app, [true, false, false, false, false])
        clock.advance(minutes: 5)
        #expect(app.gaps.sharing.agree())
        #expect(app.gaps.start(try #require(app.gaps.material("enzymes")), .tutor))
        let session = try #require(app.gaps.session)
        session.opened()
        await session.task?.value
        session.answer("I guessed")
        await session.task?.value
        #expect(session.place.guess != nil)
        return session
    }

    private func answer(_ app: App, right: Bool) throws {
        let run = try #require(app.notebook.comeback).run, content = try #require(run.question).content
        run.pick(right ? content.keyID : content.options.first { $0.id != content.keyID }!.id)
        run.check()
        app.notebook.refresh()
    }

    @discardableResult
    private func write(_ app: App, _ sentence: String = "I mix up the sums.", subtopic: String? = nil) throws -> MixUpNotebook.Entry {
        #expect(app.notebook.save(NoteDraft(sentence: sentence, point: .init(topicID: "enzymes", subtopic: subtopic))))
        return try #require(app.notebook.notebook.entries.last)
    }

    // MARK: Where notes come from

    @Test func aYesIsNotedAndAGuessAloneIsNot() async throws {
        let app = try await launch(), session = try await atGuess(app)
        #expect(app.notebook.notebook.entries.isEmpty)
        session.confirmGuess()
        await session.task?.value
        let entry = try #require(app.notebook.notebook.entries.first), item = session.first
        #expect(entry.sentence == guess && entry.author == .tutor && entry.itemID == item.id && entry.answer == item.chosen && entry.point.topicID == "enzymes")
        #expect(entry.point.subtopic == app.models.practice.bank.question(item.id)?.content.subtopic && entry.point.subtopic != nil)
        #expect(NotebookModel.origin(entry) == "You said yes to this on December 30." && app.notebook.state(entry) == "Open. A new question can check it from January 2.")
        #expect(app.notebook.confirmed(in: session.place.id) == entry)
        let again = try await launch()
        #expect(again.notebook.notebook == app.notebook.notebook, "a relaunch has the same")
    }

    @Test func notQuiteNotesNothingUnlessSheWritesIt() async throws {
        let app = try await launch(), session = try await atGuess(app)
        session.rejectGuess()
        session.draft = "I thought ten was even"
        session.send()
        await session.task?.value
        #expect(session.place.step == .fix && app.notebook.notebook.entries.isEmpty)
        let draft = app.notebook.draft(after: session)
        #expect(draft.sentence == "I thought ten was even" && draft.itemID == session.first.id)
        #expect(app.notebook.save(draft))
        let entry = try #require(app.notebook.notebook.entries.first)
        #expect(entry.author == .student && entry.answer == session.first.chosen && NotebookModel.origin(entry) == "You wrote this on December 30.")
    }

    @Test func aYesSheStopsAndTakesBackIsForgotten() async throws {
        let app = try await launch(), session = try await atGuess(app)
        tutor.script = [.hang]
        session.confirmGuess()
        #expect(app.notebook.notebook.entries.count == 1)
        session.cancel()
        session.rejectGuess()
        #expect(app.notebook.notebook.entries.isEmpty && session.place.isGuessWrong)
    }

    @Test func whatSheChangedStaysWhenSheTakesHerYesBack() async throws {
        let app = try await launch(), session = try await atGuess(app)
        tutor.script = [.hang]
        session.confirmGuess()
        session.cancel()
        var draft = app.notebook.draft(changing: try #require(app.notebook.notebook.entries.first))
        draft.sentence = "I count the ten twice."
        #expect(app.notebook.save(draft))
        session.rejectGuess()
        #expect(app.notebook.notebook.entries.map(\.sentence) == ["I count the ten twice."] && session.place.isGuessWrong)
    }

    @Test func aDeletedNoteStaysDeletedThroughTheNextSession() async throws {
        let app = try await launch(), session = try await atGuess(app)
        session.confirmGuess()
        await session.task?.value
        app.notebook.delete(app.notebook.notebook.entries[0])
        #expect(app.notebook.confirmed(in: session.place.id) == nil)
        app.notebook.confirmed(guess, on: session.first, topicID: "enzymes", in: "gaps.next")
        #expect(app.notebook.notebook.entries.isEmpty)
        #expect(try await launch().notebook.notebook.entries.isEmpty)
    }

    @Test(arguments: [
        ("It sounds like you counted the ten.", "You counted the ten."), ("Maybe you mixed up Km and Vmax.", "You mixed up Km and Vmax."), ("It seems that you swapped them?", "You swapped them."),
        ("Did you mix up Km and Vmax?", "Did you mix up Km and Vmax?"), ("Maybe the units got lost.", "Maybe the units got lost."),
    ]) func aConfirmedGuessIsNoGuessAnyMore(_ guess: String, _ sentence: String) { #expect(NotebookModel.sentence(guess) == sentence) }

    // MARK: Coming back

    @Test func aRightAnswerSortsItOut() async throws {
        var app = try await launch()
        let entry = try write(app, subtopic: "Even sums")
        #expect(!app.notebook.chooseToday())
        clock.advance(days: 3)
        app = try await launch()
        #expect(app.notebook.chooseToday() && app.notebook.today?.isDone == false)
        app.notebook.start(entry.id)
        let comeback = try #require(app.notebook.comeback)
        #expect(comeback.isSamePoint && comeback.run.question?.content.subtopic == "Even sums")
        try answer(app, right: true)
        #expect(app.notebook.outcome(comeback)?.result == .right && app.notebook.today?.isDone == true)
        let sorted = try #require(app.notebook.notebook.entry(entry.id))
        #expect(sorted.state == .sortedOut && app.notebook.state(sorted) == "Sorted out on January 2: you got this right in a new question.")
        // An ordinary answer, kept and counted like any other.
        #expect(app.models.practice.bank.record.uses.count == 1 && app.models.practice.bank.standing("enzymes", at: clock.now).unused == 7)
        app.notebook.reopen(sorted)
        #expect(app.notebook.notebook.entry(entry.id)?.state == .open)
    }

    @Test func aMissKeepsItOpenAndOnlyOneIsSuggestedADay() async throws {
        var app = try await launch()
        let first = try write(app, subtopic: "Even sums")
        clock.advance(minutes: 1)
        try write(app, "I add one too many.", subtopic: "Odd sums")
        clock.advance(days: 3)
        app = try await launch()
        #expect(app.notebook.chooseToday() && app.notebook.today?.entry.id == first.id)
        app.notebook.start(first.id)
        try answer(app, right: false)
        #expect(app.notebook.chooseToday() && app.notebook.today?.isDone == true && app.notebook.today?.entry.id == first.id)
        #expect(app.notebook.state(try #require(app.notebook.notebook.entry(first.id))) == "Open. A new question can check it from January 9.")
        app.notebook.start(first.id)
        #expect(app.notebook.comeback == nil, "once a day")
        clock.advance(days: 1)
        #expect(app.notebook.chooseToday() && app.notebook.today?.entry.id != first.id)
        app.notebook.notToday()
        #expect(!app.notebook.chooseToday())
        clock.advance(days: 1)
        #expect(app.notebook.chooseToday())
    }

    /// The app keeps running all week, so the old question is still there.
    @Test func aMissedNoteBringsANewQuestionWhenItReturns() async throws {
        let app = try await launch(), entry = try write(app, subtopic: "Even sums")
        clock.advance(days: 3)
        #expect(app.notebook.chooseToday())
        app.notebook.open(entry.id)
        let first = try #require(app.notebook.comeback?.run.question?.id)
        try answer(app, right: false)
        app.notebook.open(entry.id)
        #expect(app.notebook.comeback?.run.question?.id == first && app.notebook.comeback?.run.answer != nil, "her answer stays that day")
        clock.advance(days: 7)
        #expect(app.notebook.chooseToday() && app.notebook.today?.isDone == false)
        app.notebook.open(entry.id)
        let run = try #require(app.notebook.comeback).run
        #expect(run.answer == nil && run.question != nil && run.question?.id != first)
    }

    @Test func aNoteSortedOutInPracticeIsNotChosenToday() async throws {
        let app = try await launch(), entry = try write(app, subtopic: "Even sums")
        clock.advance(days: 3)
        try practice(app, [true, true, true, true, true])
        #expect(!app.notebook.chooseToday() && app.notebook.notebook.entry(entry.id)?.state == .sortedOut)
    }

    @Test func aQuestionOnTheTopicOnlyIsPractice() async throws {
        let app = try await launch(), entry = try write(app)
        clock.advance(days: 3)
        #expect(app.notebook.chooseToday())
        app.notebook.start(entry.id)
        let comeback = try #require(app.notebook.comeback)
        #expect(!comeback.isSamePoint)
        try answer(app, right: true)
        #expect(app.notebook.outcome(comeback)?.result == .practice && app.notebook.notebook.entry(entry.id)?.state == .open)
    }

    @Test func aQuestionThatLooksWrongIsReplacedAndCountsForNothing() async throws {
        let app = try await launch(), entry = try write(app, subtopic: "Even sums")
        clock.advance(days: 3)
        #expect(app.notebook.chooseToday())
        app.notebook.start(entry.id)
        let first = try #require(app.notebook.comeback?.run.question?.id)
        try answer(app, right: true)
        app.notebook.hideQuestion()
        #expect(app.notebook.notebook.entry(entry.id)?.state == .open && app.notebook.notebook.entry(entry.id)?.tries.isEmpty == true)
        #expect(app.notebook.comeback?.run.question != nil && app.notebook.comeback?.run.question?.id != first)
    }

    @Test func noQuestionStartsBesideAnOpenSession() async throws {
        let app = try await launch(), entry = try write(app)
        clock.advance(days: 3)
        #expect(app.notebook.chooseToday())
        app.models.practice.start("transcription", .five)
        app.notebook.start(entry.id)
        #expect(app.notebook.comeback == nil && app.gaps.blocking != nil)
    }

    // MARK: Your week and the Tutor page

    @Test func yourWeekHoldsOneMinuteForIt() async throws {
        var app = try await launch(cards: true)
        let entry = try write(app, subtopic: "Even sums")
        var week = week(app)
        await week.update()
        #expect(week.plan != nil && week.note == nil)
        clock.advance(days: 3)
        app = try await launch(cards: true)
        week = self.week(app)
        await week.update()
        let day = try #require(week.plan?.days.first)
        #expect(day.note == 60 && day.seconds <= CardSchedule.dailySeconds && week.note?.entry.id == entry.id)
        #expect(app.notebook.reason(entry) == "You noted a mix-up in how enzymes work on December 30. See if it’s clear now.")
        #expect(!app.notebook.reason(entry).contains(entry.sentence))
        app.notebook.start(entry.id)
        try answer(app, right: true)
        #expect(week.note?.isDone == true)
        // The same plan after a relaunch.
        let again = try await launch(cards: true), same = self.week(again)
        await same.update()
        #expect(same.note?.isDone == true && same.plan == week.plan)
    }

    private func outlook(_ app: App, _ week: WeekModel) -> TutorOutlook {
        TutorOutlook(study: app.study, exams: app.models.exams, practice: app.models.practice, plan: app.models.plan, openWork: app.models.openWork, week: week, guided: app.models.guided, gaps: app.gaps)
    }

    @Test func theTutorPageSaysWhereSheIsAndOpensOneThing() async throws {
        var app = try await launch(cards: true)
        #expect(outlook(app, week(app)).lastWorkedOn == nil)
        try practice(app, [true, true])
        let entry = try write(app, subtopic: "Odd sums")
        #expect(app.models.exams.add("Trial one", on: LocalDay("2027-01-09")!))
        #expect(outlook(app, week(app)).lastWorkedOn == "You last worked on how enzymes work today.")
        clock.advance(days: 3)
        app = try await launch(cards: true)
        let week = week(app)
        await week.update()
        var outlook = outlook(app, week)
        let navigation = Navigation()
        #expect(outlook.ahead == "Your next practice exam, Trial one, is in 7 days, on January 9." && outlook.lastWorkedOn == "You last worked on how enzymes work on December 30.")
        // Her note comes back on Today, not here.
        #expect(week.note?.entry.id == entry.id)
        outlook.follow(try #require(outlook.pick), navigation)
        #expect(navigation.screen != .comeback(entry.id) && navigation.screen != nil)
        // Unfinished work goes first.
        app.models.practice.start("transcription", .five)
        app.models.openWork.opened(.practice)
        outlook = self.outlook(app, week)
        let pick = try #require(outlook.pick)
        #expect(outlook.text(pick) == "You could pick up your session on transcription where you left off.")
        outlook.follow(pick, navigation)
        #expect(navigation.screen == .practice)
    }

    // MARK: Keeping it

    @Test func damagedAndNewerNotebooksAreNeverOverwritten() async throws {
        _ = try write(try await launch())
        let store = try await launch().study.store, saved = try store.setting(NotebookModel.key), good = try #require(saved)
        for bad in [Data("{}".utf8), Data("no".utf8), Data(String(decoding: good, as: UTF8.self).replacing("\"version\":1", with: "\"version\":2").utf8)] {
            try store.saveSetting(NotebookModel.key, bad)
            let app = try await launch()
            #expect(app.notebook.isUnreadable && !app.notebook.save(NoteDraft(sentence: "New", point: .init(topicID: "enzymes"))) && !app.notebook.chooseToday())
            #expect(try store.setting(NotebookModel.key) == bad)
            app.notebook.startOver()
            #expect(!app.notebook.isUnreadable && app.notebook.save(NoteDraft(sentence: "New", point: .init(topicID: "enzymes"))))
            let kept = try (1...9).map { try store.setting(NotebookModel.keptKey($0)) }
            #expect(kept.contains(bad))
        }
    }

    @Test func itIsErasedWithEverythingElse() async throws {
        let app = try await launch()
        try write(app)
        app.study.eraseEverything()
        #expect(try app.study.store.setting(NotebookModel.key) == nil)
        #expect(!app.notebook.save(NoteDraft(sentence: "Late", point: .init(topicID: "enzymes"))), "a page still open can't save it again")
        #expect(try await launch().notebook.notebook.entries.isEmpty)
    }

    @Test func aBackupHasItAndAnOlderOneHasNone() async throws {
        func export(_ app: App) async throws -> URL {
            let model = BackupModel(study: app.study, folder: folder.appending(path: UUID().uuidString))
            await model.prepare()
            let saved = folder.appending(path: UUID().uuidString)
            let document = try #require(model.document)
            try FileManager.default.copyItem(at: document.url, to: saved)
            return saved
        }
        func restore(_ file: URL, _ app: App) async throws {
            let model = BackupModel(study: app.study, folder: folder.appending(path: UUID().uuidString))
            await model.open(.success(file))
            model.restore()
            #expect(model.pending == nil && model.notice == nil)
        }
        let before = try await export(try await launch())
        let app = try await launch()
        let entry = try write(app)
        let with = try await export(app)
        try await restore(with, try await launch("other"))
        #expect(try await launch("other").notebook.notebook.entries == [entry])
        try await restore(before, app)
        let after = try await launch()
        #expect(after.notebook.notebook.entries.isEmpty && !after.notebook.isUnreadable)
        try write(after)
    }

    @Test func aSharedFileHasNoNote() async throws {
        let app = try await launch(cards: true)
        try practice(app, [true])
        try write(app, "zzmarker")
        let share = ProgressShare(study: app.study, sessions: app.models.practice, plan: app.models.plan, exams: app.models.exams, folder: folder)
        await share.load()
        await share.prepare()
        let files = try #require(share.files)
        for file in [files.summary, files.data] { #expect(try !String(contentsOf: file, encoding: .utf8).contains("zzmarker")) }
    }

    @Test func aWithdrawnQuestionLeavesTheNote() async throws {
        let app = try await launch(), session = try await atGuess(app)
        session.confirmGuess()
        await session.task?.value
        let entry = try #require(app.notebook.notebook.entries.first), itemID = try #require(entry.itemID)
        try app.study.store.saveStarterQuestions(StarterBank.demo().questions.filter { $0.id != itemID })
        let practice = PracticeModel(study: app.study), gaps = GapModel(study: app.study, practice: practice, strengths: app.models.strengths, guided: app.models.guided, service: tutor)
        await gaps.notebook.update()
        #expect(gaps.notebook.notebook.entries == [entry] && practice.bank.question(itemID) == nil)
    }

    @Test func travelMovesNoNote() async throws {
        let app = try await launch(), entry = try write(app)
        clock.advance(days: 2)
        clock.zone = TimeZone(identifier: "Asia/Tokyo")!
        #expect(!app.notebook.chooseToday() && app.notebook.notebook.entry(entry.id)?.daysAway(at: clock.now) == 1)
        clock.advance(days: 1)
        #expect(app.notebook.chooseToday() && NotebookModel.origin(entry) == "You wrote this on December 30.")
    }

    // MARK: On screen

    private struct Seen { let (label, frame, isButton): (String, CGRect, Bool) }

    /// What VoiceOver reaches on a page at this width and text size.
    private func read(_ view: some View, _ width: CGFloat, _ type: DynamicTypeSize, _ navigation: Navigation = Navigation()) throws -> [Seen] {
        typealias Switch = @convention(c) (Bool) -> Void
        if let library = dlopen("/usr/lib/libAccessibility.dylib", RTLD_NOW), let symbol = dlsym(library, "_AXSSetAutomationEnabled") { unsafeBitCast(symbol, to: Switch.self)(true) }
        let window = UIWindow(windowScene: try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first))
        defer { window.isHidden = true }
        window.frame = CGRect(x: 0, y: 0, width: width, height: 6000)
        window.rootViewController = UIHostingController(rootView: view.environment(navigation).environment(Connectivity()).dynamicTypeSize(type))
        window.makeKeyAndVisible()
        for _ in 0..<6 { window.layoutIfNeeded(); RunLoop.main.run(until: .now + 0.05) }
        var (found, seen): ([Seen], Set<ObjectIdentifier>) = ([], [])
        func visit(_ object: NSObject, _ depth: Int) {
            guard depth < 80, seen.insert(ObjectIdentifier(object)).inserted else { return }
            if object.isAccessibilityElement { found.append(Seen(label: object.accessibilityLabel ?? "", frame: window.convert(object.accessibilityFrame, from: nil), isButton: object.accessibilityTraits.contains(.button))) }
            let count = object.accessibilityElementCount()
            if count != NSNotFound, count > 0 { for index in 0..<count { (object.accessibilityElement(at: index) as? NSObject).map { visit($0, depth + 1) } } }
            for child in object.accessibilityElements ?? [] { (child as? NSObject).map { visit($0, depth + 1) } }
            if let view = object as? UIView { view.subviews.forEach { visit($0, depth + 1) } }
        }
        visit(window, 0)
        return found
    }

    private func expect(_ seen: [Seen], buttons: [String], inside width: CGFloat) {
        for name in buttons { #expect(seen.contains { $0.isButton && $0.label.hasPrefix(name) && $0.frame.height >= 44 }, "\(name) in \(seen.filter(\.isButton).map(\.label))") }
        for control in seen { #expect(control.frame.minX >= -0.5 && control.frame.maxX <= width + 0.5, "\(control.label) \(control.frame)") }
    }

    @Test(arguments: [CGFloat(375), 744, 1133], [DynamicTypeSize.large, .accessibility5]) func everyPageFitsAndNamesItsButtons(_ width: CGFloat, _ type: DynamicTypeSize) async throws {
        let app = try await launch(cards: true)
        let open = try write(app, "You took competitive inhibition for noncompetitive inhibition.", subtopic: "Even sums")
        let page = try read(NotebookPage(ways: ways(app)), width, type, { let navigation = Navigation(); navigation.openNotebook(open.id); return navigation }())
        expect(page, buttons: ["Add a note", "Edit the note: You took", "Delete the note: You took"], inside: width)
        #expect(page.contains { $0.label.contains("You wrote this on December 30.") && $0.label.contains("Open. A new question can check it from January 2.") })
        clock.advance(days: 3)
        let week = week(app)
        await week.update()
        let home = TutorHome(catalog: app.models.catalog, guided: app.models.guided, lessons: app.models.lessons, gaps: app.gaps, outlook: outlook(app, week), account: Harness().app())
        expect(try read(home, width, type), buttons: ["Biology", "Chemistry"], inside: width)
        expect(try read(WeekCard(week: week, gaps: app.gaps), width, type), buttons: ["One question to look back", "Skip one question to look back", "Open Sage’s notebook"], inside: width)
        #expect(try read(ComebackPage(gaps: app.gaps, entryID: open.id), width, type).contains { $0.label.hasPrefix("You noted a mix-up in how enzymes work") })
        try answer(app, right: true)
        #expect(app.notebook.notebook.entry(open.id)?.state == .sortedOut)
        expect(try read(NotebookPage(ways: ways(app)), width, type, { let navigation = Navigation(); navigation.openNotebook(open.id); return navigation }()), buttons: ["Open again: You took"], inside: width)
        // The buttons of a navigation bar have the system's own size.
        let sheet = try read(NoteSheet(notebook: app.notebook, catalog: app.models.catalog, draft: app.notebook.draft(changing: open)), width, type)
        expect(sheet, buttons: ["How enzymes work"], inside: width)
        #expect(["Cancel", "Save"].allSatisfy { name in sheet.contains { $0.isButton && $0.label == name } })
    }
}
