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

    // MARK: From start to results

    @Test(arguments: [ExamSection.bioBiochem, .chemPhys, .psychSoc], SectionLength.allCases) func aSectionFromStartToResults(_ section: ExamSection, _ length: SectionLength) throws {
        let model = try launch()
        model.appeared()
        #expect(try model.left(section, .full) == most(section, .full) && model.left(section, .half) == most(section, .half))
        begin(model, section, length)
        #expect(model.screen == .running && model.items.count == length.questions && model.remaining == length.minutes * 60_000)
        #expect(Set(model.items.compactMap(\.passage?.id)).count == length.passages && model.items.map(\.number) == Array(1...length.questions))
        #expect(model.items.allSatisfy { $0.passage == nil || $0.passage?.section == section.rawValue })

        let practice = model.practice
        for index in model.items.indices {
            clock.advance(minutes: 1)
            if index % 3 != 2 { try answer(model, right: index % 3 == 0) }
            #expect(practice.dueCount == 0 && practice.bank.reviews(at: clock.now).isEmpty, "nothing counts yet")
            model.neighbor(1).map(model.go)
            if length == .half, index == 29 { break }
        }
        #expect(model.unanswered.count == length.questions / 3)
        model.end()
        let count = length.questions, right = (count + 2) / 3, wrong = (count + 1) / 3
        #expect(model.screen == .results && model.score == Tally(correct: right, total: count) && !model.ranOutOfTime)
        for parts in [model.byKind, model.byPassage, model.byTopic] {
            #expect(parts.reduce(0) { $0 + $1.score.total } == count && parts.reduce(0) { $0 + $1.score.correct } == right)
            #expect(parts.reduce(0) { $0 + $1.milliseconds } == count * 60_000, "the times add up to the time used")
        }
        #expect(model.byPassage.count == length.passages + 1 && model.byKind.count == 2 && model.session?.activeMilliseconds == count * 60_000)
        // Only answers count, each of them once. What had no answer does not come back.
        #expect(practice.bank.reviews(at: clock.now).count { !$0.isCheck } == wrong && model.comingBack?.count == wrong)
        clock.advance(days: 1)
        practice.refresh()
        #expect(practice.dueCount == wrong)
        model.closeResults()
        #expect(try model.screen == .choosing && model.left(section, length) == most(section, length) - 1 && model.past.count == 1)
        model.open(model.past[0].session)
        #expect(model.screen == .results && model.score.correct == right)
    }

    @Test func answersCountOnceAndOnlyAtTheEnd() throws {
        let model = try launch()
        begin(model)
        try answer(model, right: false)
        try answer(model)
        try answer(model, right: false)
        let item = try #require(model.item)
        #expect(model.practice.bank.reviews(at: clock.now).isEmpty)
        model.end()
        #expect(model.practice.bank.record.uses.count { $0.questionID == item.id } == 1 && model.practice.bank.reviews(at: clock.now).map(\.question.id) == [item.id])
    }

    /// Progress asks which sections are left while results, and an answer in them, are still open out of sight.
    @Test func askingWhatIsLeftShowsNothingAndChangesNothing() throws {
        let model = try launch()
        begin(model)
        try answer(model, right: false)
        let item = try #require(model.item)
        model.end()
        model.review(item)
        clock.advance(days: 2)
        model.practice.refresh()
        try #require(model.practice.dueCount == 1)
        #expect(model.sectionsLeft() == [.bioBiochem, .chemPhys, .psychSoc])
        model.practice.refresh()
        #expect(model.practice.dueCount == 1 && model.reviewed?.id == item.id)
    }

    @Test func movingFlaggingAndChangingAnswers() throws {
        let model = try launch()
        begin(model)
        let first = try #require(model.item)
        #expect(model.neighbor(-1) == nil)
        try answer(model, right: false)
        model.toggleFlag()
        model.go(to: model.items[40])
        model.toggleFlag()
        model.toggleFlag()
        #expect(model.item?.number == 41 && model.flagged.map(\.id) == [first.id] && model.unanswered.count == 58)
        model.go(to: first)
        try answer(model)
        #expect(model.use(first)?.optionID == first.content.keyID && model.unanswered.count == 58)
        model.go(to: model.items[58])
        #expect(model.neighbor(1) == nil)
        model.end()
        #expect(model.score == Tally(correct: 1, total: 59) && model.flagged.map(\.id) == [first.id])
    }

    // MARK: The clock

    @Test func theClockGoesOnWhileTheAppIsClosed() throws {
        var model = try launch()
        begin(model)
        let items = model.items.map(\.id), passage = try #require(model.item?.passage)
        clock.advance(minutes: 10)
        try answer(model)
        model.go(to: model.items[1])
        model.toggleFlag()
        model.scrolled(passage, to: 0.4)
        model.toggleClock()
        clock.advance(minutes: 20)
        model = try launch()
        #expect(model.screen == .running && model.items.map(\.id) == items && model.item?.id == items[1] && model.remaining == 65 * 60_000)
        #expect(model.flagged.map(\.id) == [items[1]] && model.unanswered.count == 58 && model.hidesClock && model.scroll(in: passage) == 0.4)
        model.end()
        #expect(model.milliseconds(model.items[0]) == 10 * 60_000 && model.milliseconds(model.items[1]) == 20 * 60_000)
        #expect(try launch().screen == .choosing)
    }

    @Test func timeThatRunsOutWhileClosedEndsTheSectionThen() throws {
        var model = try launch()
        begin(model)
        try answer(model)
        model.go(to: model.items[1])
        try answer(model, right: false)
        let start = clock.date
        clock.advance(days: 2)
        model = try launch()
        // As its page appears. A tap that gets there first does the same.
        model.pick("a")
        #expect(model.screen == .results && model.ranOutOfTime && model.score == Tally(correct: 1, total: 59))
        #expect(model.session?.ended?.instant == start.addingTimeInterval(95 * 60) && model.session?.activeMilliseconds == 95 * 60_000)
        #expect(model.practice.dueCount == 1, "the miss is from two days ago")
        #expect(model.use(model.items[1])?.optionID != nil && model.unanswered.count == 57)
    }

    @Test func timeRunningOutOnScreenEndsItAndKeepsTheAnswers() throws {
        let model = try launch()
        begin(model, .psychSoc, .half)
        try answer(model)
        clock.advance(minutes: 42)
        model.tick()
        #expect(!model.isWarning)
        clock.advance(minutes: 1)
        model.toggleClock()
        model.tick()
        #expect(model.isWarning && model.minutesLeft == 5 && model.screen == .running, "also with the clock hidden")
        clock.advance(minutes: 1)
        #expect(model.isWarning && model.minutesLeft == 4, "it keeps time while it shows")
        model.closeWarning()
        model.tick()
        #expect(!model.isWarning, "only once")
        let again = try launch()
        again.tick()
        #expect(!again.isWarning && again.remaining == 4 * 60_000, "nor after a relaunch")
        clock.advance(minutes: 4)
        model.tick()
        #expect(model.screen == .results && model.ranOutOfTime && model.score == Tally(correct: 1, total: 30))
    }

    @Test func changingTheIPadsClockOrZoneChangesNothing() throws {
        var model = try launch()
        begin(model)
        clock.advance(minutes: 5)
        try answer(model)
        for days in [-40, 90] {
            clock.date += Double(days * 86_400)
            clock.zone = TimeZone(identifier: days < 0 ? "Asia/Tokyo" : "Pacific/Honolulu")!
            #expect(model.remaining == 90 * 60_000)
            model = try launch()
            model.tick()
            #expect(model.screen == .running && model.remaining == 90 * 60_000 && model.unanswered.count == 58)
        }
        clock.advance(minutes: 5)
        model.end()
        #expect(model.session?.activeMilliseconds == 10 * 60_000 && model.score.correct == 1)
    }

    @Test func afterARestartTheDateTellsTheTime() throws {
        var model = try launch()
        begin(model)
        clock.advance(minutes: 5)
        try answer(model)
        boot = "second"
        clock.date += 10 * 60
        model = try launch()
        #expect(model.remaining == 80 * 60_000)
        // Set back during a restart, no time is added and none is lost.
        model.pause()
        boot = "third"
        clock.date -= 86_400
        model = try launch()
        model.tick()
        #expect(model.screen == .running && model.remaining == 80 * 60_000)
        // The clock goes on from there, even though the date won't catch up for a day.
        clock.advance(minutes: 1)
        #expect(model.remaining == 79 * 60_000)
        model = try launch()
        #expect(model.remaining == 79 * 60_000, "and after another relaunch")
        clock.advance(minutes: 79)
        model.tick()
        #expect(model.screen == .results && model.ranOutOfTime && model.byPassage.reduce(0) { $0 + $1.milliseconds } == 95 * 60_000)
    }

    @Test func itsOwnTimerEndsIt() async throws {
        let store = try SQLiteStudyStore(path: path("live")), study = try study(store: store)
        begin(model(study))
        try edit("live", "UPDATE settings SET value = CAST(replace(CAST(value AS TEXT), '\"elapsed\":0', '\"elapsed\":5699900') AS BLOB) WHERE key = 'timed.place'")
        let start = ContinuousClock.now
        let real = TimedSectionModel(practice: PracticeModel(study: study)) { ClockReading(boot: "first", uptime: (ContinuousClock.now - start) / .seconds(1), wall: 0) }
        #expect(real.screen == .running && real.remaining <= 100)
        try await wait(for: "the end of the section") { real.screen == .results }
        #expect(real.ranOutOfTime)
    }

    // MARK: Damage, backups and erasing

    @Test func aLostClockGoesByWhenTheSectionStarted() throws {
        let first = try launch()
        begin(first)
        try answer(first)
        clock.advance(minutes: 30)
        for sql in ["DELETE FROM settings WHERE key = 'timed.place'", "UPDATE settings SET value = CAST(replace(CAST(value AS TEXT), '\"elapsed\":', '\"elapsed\":-9') AS BLOB) WHERE key = 'timed.place'"] {
            try edit("live", sql)
            let model = try launch()
            #expect(model.screen == .running && model.remaining == 65 * 60_000 && model.item?.number == 2)
            model.pause()
        }
    }

    @Test func aBackupFromTheMiddleGoesOnWhereItWas() async throws {
        let old = try launch("old")
        begin(old)
        try answer(old, right: false)
        old.go(to: old.items[7])
        old.toggleFlag()
        clock.advance(minutes: 10)
        old.pause()
        let file = folder.appending(path: "file.dendritebackup")
        try (old.practice.study.store as! SQLiteStudyStore).writeBackup(to: file)

        // On another iPad, which was in a section of its own.
        boot = "other iPad"
        clock.advance(minutes: 15)
        let new = try launch("new"), study = new.practice.study
        begin(new, .chemPhys)
        let backup = BackupModel(study: study, folder: folder.appending(path: "work"))
        await backup.open(.success(file))
        backup.restore()
        #expect(study.generation == 1 && backup.notice == nil && backup.unreadable == 0)
        new.pick("a")
        new.end()
        #expect(new.screen == .running, "a screen from before the restore writes nothing")
        let restored = model(study)
        #expect(restored.screen == .running && restored.items.map(\.id) == old.items.map(\.id) && restored.item?.number == 8 && restored.remaining == 70 * 60_000)
        #expect(restored.flagged.map(\.number) == [8] && restored.unanswered.count == 58)
        restored.end()
        #expect(restored.score == Tally(correct: 0, total: 59) && restored.practice.bank.reviews(at: clock.now).count == 1)
    }

    @Test func aBackupFromBeforeTimedSectionsStillRestores() async throws {
        let old = PassageModel(practice: PracticeModel(study: try study("old")))
        old.start()
        old.finish()
        try edit("old", "DROP TABLE passage_marks; DELETE FROM grdb_migrations WHERE identifier = 'v10-timed-sections'")
        let file = folder.appending(path: "file.dendritebackup")
        try (old.practice.study.store as! SQLiteStudyStore).writeBackup(to: file)
        let new = try launch("new"), study = new.practice.study
        begin(new)
        let backup = BackupModel(study: study, folder: folder.appending(path: "work"))
        await backup.open(.success(file))
        backup.restore()
        let restored = model(study)
        #expect(backup.notice == nil && restored.screen == .choosing && restored.past.isEmpty)
        #expect(try study.store.passages().marks.isEmpty && study.store.passages().sessions.count == 1)
        begin(restored)
        #expect(restored.screen == .running)
    }

    @Test func erasingClearsTimedSections() throws {
        let model = try launch(), study = model.practice.study
        begin(model)
        try answer(model)
        study.eraseEverything()
        #expect(try study.store.passages() == PassageRecord() && study.store.setting("timed.place") == nil)
        let new = self.model(study)
        new.appeared()
        #expect(try new.screen == .choosing && new.left(.bioBiochem, .full) == most(.bioBiochem, .full))
    }

    @Test func aFailedSaveChangesNothing() throws {
        let store = FailingStore(), model = model(try study(store: store))
        begin(model)
        store.failsToAppend = true
        try answer(model)
        model.toggleFlag()
        model.go(to: model.items[3])
        #expect(model.item?.number == 1 && model.unanswered.count == 59 && model.flagged.isEmpty && model.practice.study.saveFailed)
        clock.advance(minutes: 96)
        model.tick()
        #expect(model.screen == .running && model.remaining == 0)
        store.failsToAppend = false
        model.tick()
        #expect(model.screen == .results && model.ranOutOfTime, "it ends once there is room to save that")
    }

    /// Nothing may go out while it isn't known whether a section is open, and the lock goes once it is.
    @Test func theLockFollowsTheSavedSectionWhenReadingFails() async throws {
        let store = FailingStore(), model = model(try study(store: store)), practice = model.practice
        model.appeared()
        store.failsToReadPassages = true
        model.start()
        #expect(model.screen == .running && practice.isInTimedSection)
        store.failsToReadPassages = false
        let isHeld = practice.isInTimedSection
        #expect(isHeld)
        try await wait(for: "its questions to be held") { !practice.bank.record.heldQuestionIDs.isEmpty }
        try answer(model, right: false)
        store.failsToReadPassages = true
        model.end()
        #expect(model.screen == .results && practice.isInTimedSection, "not known")
        store.failsToReadPassages = false
        try await wait(for: "the lock to go") { !practice.isInTimedSection }
        try await wait(for: "the miss to count") { practice.bank.reviews(at: clock.now).count == 1 && practice.bank.record.heldQuestionIDs.isEmpty }
    }

    @Test func aSectionThatCouldNotBeReadAtLaunchOpensLater() async throws {
        let store = FailingStore()
        begin(model(try study(store: store)))
        store.failsToReadPassages = true
        let model = model(try study(store: store))
        #expect(model.screen == .choosing && !model.isOffered && model.practice.isInTimedSection)
        store.failsToReadPassages = false
        try await wait(for: "the section to open") { model.screen == .running }
        #expect(model.items.count == 59 && model.isOffered)
        model.end()
        #expect(model.screen == .results && !model.practice.isInTimedSection)
    }

    /// What was read at launch is empty then, so all of it is read again.
    @Test func aMissStillCountsWhenNothingCouldBeReadAtLaunch() async throws {
        let store = FailingStore()
        begin(model(try study(store: store)))
        store.failsToReadPassages = true
        let model = model(try study(store: store)), practice = model.practice, passages = PassageModel(practice: practice)
        let isHeldBack = practice.isUnreadable && !passages.hasPassages && !practice.study.saveFailed
        #expect(isHeldBack, "nothing was being saved")
        store.failsToReadPassages = false
        try await wait(for: "the answers") { model.screen == .running && !practice.isUnreadable }
        passages.reload()
        let isBack = passages.hasPassages && practice.hasQuestions
        #expect(isBack)
        try answer(model, right: false)
        model.end()
        let missCounts = model.comingBack?.count == 1 && practice.bank.reviews(at: clock.now).count == 1
        #expect(missCounts)
    }

    @Test func aDamagedSectionHoldsItsQuestionsButLocksNothing() throws {
        let first = try launch()
        begin(first)
        let ids = Set(first.items.map(\.id))
        try answer(first, right: false)
        try edit("live", "UPDATE passage_sessions SET active_ms = -1")
        let model = try launch(), bank = model.practice.bank
        model.appeared()
        #expect(try model.screen == .choosing && !model.practice.isInTimedSection && model.left(.bioBiochem, .full) == most(.bioBiochem, .full) - 1)
        #expect(bank.record.heldQuestionIDs == ids && bank.reviews(at: clock.now).isEmpty && ids.isDisjoint(with: bank.unused.map(\.id)))
    }

    @Test func aSectionWhoseQuestionsCannotBeReadCanStillEnd() throws {
        begin(try launch())
        try edit("live", "UPDATE passage_uses SET option_id = 'e'")
        let model = try launch()
        #expect(model.screen == .running && model.item == nil && model.items.isEmpty)
        model.end()
        #expect(model.screen == .results)
        model.closeResults()
        #expect(try model.left(.bioBiochem, .full) == most(.bioBiochem, .full) - 1, "its questions stay used")
    }

    // MARK: Running out of questions, and everything else meanwhile

    @Test func itOffersTheHalfLengthAndThenSaysNoneAreLeft() throws {
        let model = try launch()
        let full = try most(.chemPhys, .full) - 1
        for _ in 0..<full { begin(model, .chemPhys); model.end(); model.closeResults() }
        begin(model, .chemPhys, .half)
        model.end()
        model.closeResults()
        #expect(model.left(.chemPhys, .full) == 0 && model.left(.chemPhys, .half) == 1 && model.section == .chemPhys && model.length == .half)
        model.length = .full
        model.start()
        #expect(model.screen == .choosing)
        model.length = .half
        model.start()
        model.end()
        model.closeResults()
        model.start()
        #expect(try model.screen == .choosing && model.left(.chemPhys, .half) == 0 && model.left(.bioBiochem, .full) == most(.bioBiochem, .full))
        let used = try model.practice.study.store.passages().uses.map(\.questionID)
        #expect(used.count == full * 59 + 2 * 30 && Set(used).count == used.count, "no question twice")
    }

    /// A section can't be paused, so picking another one must not turn 48 minutes into 95.
    @Test func pickingASectionKeepsTheLength() throws {
        let model = try launch()
        model.appeared()
        model.length = .half
        model.choose(.chemPhys)
        #expect(model.section == .chemPhys && model.length == .half)
        for _ in try 0..<most(.bioBiochem, .full) { begin(model, .bioBiochem); model.end(); model.closeResults() }
        model.choose(.chemPhys)
        #expect(model.left(.chemPhys, .full) > 0)
        model.length = .full
        model.choose(.bioBiochem)
        #expect(model.left(.bioBiochem, .full) == 0 && model.length != .full, "none of that length is left")
        model.choose(.chemPhys)
        #expect(model.length == .half)
    }

    @Test func itsQuestionsComeUpNowhereElse() throws {
        let model = try launch(), practice = model.practice
        let before = PassageModel(practice: practice).unusedCount(.init(section: "BB"))
        begin(model)
        let single = try #require(model.items.first { $0.passage == nil }), passages = Set(model.items.compactMap(\.passage?.id))
        #expect(practice.bank.standings(at: clock.now)[single.topicID]?.unused == 4)
        let other = PassageModel(practice: practice)
        #expect(other.unusedCount(.init(section: "BB")) == before - 10 && other.offer(.init(section: "BB")).map { !passages.contains($0.passage.id) } == true)
        #expect(other.openPassage == nil)
    }

    @Test func whatHadNoAnswerIsNotOfferedAsNew() throws {
        let model = try launch()
        begin(model)
        let single = try #require(model.items.first { $0.passage == nil })
        model.end()
        func unused(_ practice: PracticeModel) -> Int? { practice.bank.standings(at: clock.now)[single.topicID]?.unused }
        #expect(unused(model.practice) == 4 && model.practice.bank.reviews(at: clock.now).isEmpty)
        let practice = try launch().practice
        #expect(unused(practice) == 4)
        practice.start(single.topicID, .thirty)
        for _ in 0..<4 {
            #expect(practice.question?.id != single.id)
            practice.answer(try #require(practice.question).content.keyID)
            practice.next()
        }
        #expect(practice.question == nil)
    }

    // MARK: Results

    /// As `whatHadNoAnswerIsNotOfferedAsNew` shows.
    @Test func theResultsSayThatWhatHadNoAnswerDoesNotComeBack() {
        #expect(TimedSectionView.noAnswer(1) == "1 question had no answer. It counts as not right and doesn’t come back.")
        #expect(TimedSectionView.noAnswer(3) == "3 questions had no answer. They count as not right and don’t come back.")
    }

    @Test func pastResultsPromiseOnlyWhatStillComesBack() throws {
        let model = try launch(), practice = model.practice
        begin(model)
        try answer(model, right: false)
        let missed = try #require(model.item)
        model.end()
        #expect(model.comingBack?.count == 1 && model.comesBack(missed) && model.comingBack?.now == 0)
        model.closeResults()
        clock.advance(days: 1)
        practice.refresh()
        practice.startReview()
        practice.answer(missed.content.keyID)
        practice.finish()
        model.open(try #require(model.past.first).session)
        #expect(model.comingBack == nil && model.score.correct == 0 && !model.comesBack(missed))
    }

    @Test func reasonsAndHidingInTheReview() throws {
        var model = try launch()
        begin(model)
        try answer(model)
        for index in 1...2 { model.go(to: model.items[index]); try answer(model, right: false) }
        let single = try #require(model.items.first { $0.passage == nil })
        model.go(to: single)
        try answer(model, right: false)
        model.end()
        model.setReason(.misread, model.items[0])
        #expect(model.reason(model.items[0]) == nil, "not for a right answer")
        model.setReason(.misread, model.items[1])
        model.setReason(.ranOutOfTime, model.items[10])
        model.setReason(.didNotKnow, single)
        model.setReason(.didNotKnow, single)
        model = try launch()
        model.appeared()
        model.open(try #require(model.past.first).session)
        #expect(model.reason(model.items[1]) == .misread && model.reason(model.items[10]) == .ranOutOfTime && model.reason(single) == nil)
        #expect(try model.practice.study.store.mistakeLog().mistakes.isEmpty, "no practice exam is made up")

        let missed = model.items[1]
        for item in [missed, single] {
            model.review(item)
            model.hide(item)
            #expect(model.reviewed == nil && model.score == Tally(correct: 1, total: 58) && model.practice.bank.hidden.map(\.id) == [item.id])
            #expect(model.practice.bank.reviews(at: clock.now).count == 2)
            model.undoHide()
            #expect(model.score.total == 59 && model.notice == nil && model.practice.bank.reviews(at: clock.now).count == 3)
        }
        #expect(model.reason(missed) == .misread)
    }

    @Test func thePastListIsWorkedOutOnceAndFollowsHiding() throws {
        let model = try launch()
        for isRight in [true, false] {
            begin(model)
            try answer(model, right: isRight)
            model.end()
            model.closeResults()
        }
        #expect(model.past.map(\.score) == [Tally(correct: 0, total: 59), Tally(correct: 1, total: 59)])
        model.open(model.past[1].session)
        model.hide(model.items[0])
        #expect(model.past[1].score == Tally(correct: 0, total: 58) && model.score == model.past[1].score)
        model.undoHide()
        #expect(model.past[1].score == Tally(correct: 1, total: 59))
        #expect(try launch().past.isEmpty, "not before the page opens")
    }

    @Test func voiceOverSaysWhatTheClockShows() {
        #expect([5_699_001, 299_001, 1_000, 1].map(ClockText.spoken) == ["1 hour, 35 minutes", "5 minutes", "1 second", "1 second"])
        #expect(ClockText.spoken(5_697_000) == "1 hour, 34 minutes, 57 seconds" && ClockText.clock(5_697_000) == "1:34:57")
    }

    @Test func timesReadWell() {
        #expect([95 * 60_000, 3_599_001, 61_000, 999, 0].map(ClockText.clock) == ["1:35:00", "1:00:00", "1:01", "0:01", "0:00"])
        #expect([5_900, 60_000, 95_000, 640_000, 5_700_000].map(ClockText.words) == ["5 sec", "1 min", "1 min 35 sec", "10 min", "95 min"])
        #expect(!TimedSectionView.noScore.isEmpty)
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
        models.tour.finish()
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

    /// One failed read hides passages for a moment, not until the next launch.
    @Test func passagesComeBackAfterOneFailedRead() async throws {
        let store = FailingStore(), practice = PracticeModel(study: try study(store: store))
        store.passageReadsToFail = 1
        let passages = PassageModel(practice: practice), isHidden = !passages.hasPassages
        #expect(isHidden)
        try await wait(for: "the passages") { passages.hasPassages }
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
