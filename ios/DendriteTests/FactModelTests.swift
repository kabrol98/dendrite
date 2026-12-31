import DendriteCore
import DendriteStoreSQLite
import Foundation
import SQLite3
import Testing
@testable import Dendrite

/// Fact cards on real database files, with made-up cards. The MCAT and exam dates are made up too.
@MainActor final class FactModelTests {
    let clock = StudyClock()
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    var path: String { folder.appending(path: "study.sqlite").path(percentEncoded: false) }

    init() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: folder) }

    /// Core typed cards t1..., core rated cards r1..., and typed cards x1... outside the core. Every typed answer is "zymogen".
    private static func file(_ category: String = "1A", typed: Int = 0, rated: Int = 0, extra: Int = 0) throws -> Data {
        func cards(_ prefix: String, _ count: Int) -> [[String: Any]] {
            (0..<count).map { n in
                var card: [String: Any] = [
                    "id": "\(category).\(prefix)\(n + 1)", "topic": category == "1A" ? "enzymes" : "glycolysis", "kind": prefix == "r" ? "reveal" : "typed",
                    "prompt": "Made-up prompt \(category) \(prefix)\(n + 1)?", "answer": "Zymogen", "explanation": "Made up.", "sources": ["s"], "core": prefix != "x",
                ]
                if prefix != "r" { card["accepted_answers"] = ["Zymogen"] }
                return card
            }
        }
        return try JSONSerialization.data(withJSONObject: [
            "schema_version": 1, "category": category, "sources": [["id": "s", "title": "Made-up page", "url": "https://openstax.org/made-up"]],
            "cards": cards("t", typed) + cards("r", rated) + cards("x", extra), "drawings_needed": [],
        ] as [String: Any])
    }

    private static func library(typed: Int = 0, rated: Int = 0, extra: Int = 0) throws -> CardLibrary {
        try CardLibrary(syllabus: #require(CardLibrary.bundledSyllabus()), cardFiles: [file(typed: typed, rated: rated, extra: extra)])
    }

    private func study(_ library: CardLibrary?, at name: String = "study") throws -> StudyModel {
        let path = folder.appending(path: name + ".sqlite").path(percentEncoded: false)
        let study = try StudyModel(store: SQLiteStudyStore(path: path), deck: StudyModel.bundledDeck(), factCards: library, now: { [clock] in clock.now })
        study.update { $0.examDay = "2027-06-30" }
        return study
    }

    private func facts(_ study: StudyModel) -> FactModel { FactModel(study: study, exams: ExamPlanModel(study: study)) }

    private func edit(_ path: String, _ sql: String) throws {
        var database: OpaquePointer?
        defer { sqlite3_close(database) }
        try #require(sqlite3_open(path, &database) == SQLITE_OK)
        try #require(sqlite3_exec(database, sql, nil, nil, nil) == SQLITE_OK)
    }

    /// Answers the card on screen and moves on.
    private func pass(_ model: FactModel, right: Bool = true) throws {
        if try #require(model.card).typedItem != nil {
            model.text = right ? "zymogen" : "banana"
            model.check()
            #expect(model.result == .typed(isRight: right, spelling: nil))
            model.next()
        } else {
            model.reveal()
            model.rate(right ? .matched : .missed)
        }
    }

    // MARK: Loading

    @Test func theShippedCardsLoadWithoutTheirNotes() throws {
        let library = try #require(CardLibrary.bundled(nil))
        #expect(library.cards.count >= 286 && library.cards.count { $0.isCore } >= 102)
        #expect(Bundle.main.url(forResource: "review", withExtension: "md") == nil && Bundle.main.url(forResource: "README", withExtension: "md") == nil)
    }

    @Test func aBrokenFileIsLeftOutAndNeverBlocksTheLaunch() throws {
        let syllabus = try #require(CardLibrary.bundledSyllabus()), good = try Self.file(typed: 2), other = try Self.file("1D", rated: 1)
        for broken in [Data(), Data("{".utf8), Data(String(decoding: try Self.file("1D", typed: 1), as: UTF8.self).replacing("https", with: "ftp").utf8), good] {
            #expect(CardLibrary.load(syllabus, [good, broken])?.cards.map(\.id) == ["1A.t1", "1A.t2"])
            #expect(CardLibrary.load(syllabus, [Data("[]".utf8)]) == nil)
        }
        #expect(CardLibrary.load(syllabus, [Data("{".utf8), good, other])?.cards.count == 3)

        let old = facts(try study(Self.library(typed: 2)))
        try pass(old)
        // The next version's files are all broken: the app opens, hides the cards and keeps the answers.
        let study = try study(nil), model = facts(study)
        #expect(!model.hasCards && model.card == nil && model.offer == nil && !study.saveFailed)
        model.check(); model.reveal(); model.mark(.known); model.askForMore(); model.refresh()
        #expect(try study.store.facts().reviews.count == 1 && study.upcomingReviews(with: model.schedule).isEmpty)
    }

    /// Slow enough limits not to fail on a busy machine. The time is printed.
    @Test func aFullDeckOpensQuickly() throws {
        let syllabus = try #require(CardLibrary.bundledSyllabus()), url = try #require(Bundle.main.url(forResource: "1D", withExtension: "json"))
        let real = try Data(contentsOf: url)
        let time = ContinuousClock().measure { for _ in 0..<9 { _ = CardLibrary.load(syllabus, [real]) } }
        print("Loaded 1,728 cards in \(time)")
        #expect(time < .seconds(2))
    }

    // MARK: Practicing

    @Test func typedAnswersAreGradedAndTyposForgiven() throws {
        let study = try study(Self.library(typed: 5)), model = facts(study)
        #expect(model.status == "5 new" && model.reason == StudyModel.newCardReason)
        model.text = "zymogin"
        model.check()
        #expect(model.result == .typed(isRight: true, spelling: "Zymogen") && model.status == "4 new")
        model.check()
        model.next()
        model.text = "enzyme"
        model.check()
        #expect(model.result == .typed(isRight: false, spelling: nil))
        model.next()
        model.reveal()
        #expect(model.result == .shown)
        model.next()
        #expect(try study.store.facts().reviews.map(\.response) == [.typed("zymogin", isRight: true), .typed("enzyme", isRight: false), .shown])
        #expect(model.schedule?.results.typed == Tally(correct: 1, total: 3) && model.status == "2 due, 2 new")
    }

    @Test func ratingsScheduleACardAndStayOutOfTypedResults() throws {
        let study = try study(Self.library(rated: 3)), model = facts(study)
        model.rate(.matched)
        #expect(try study.store.facts().reviews.isEmpty, "nothing counts before the answer is shown")
        model.reveal()
        #expect(model.isRevealed && model.result == nil)
        #expect(try study.store.facts().reviews.isEmpty)
        for grade in [SelfGrade.matched, .partial, .missed] { model.reveal(); model.rate(grade) }
        #expect(model.schedule?.results.typed == Tally() && model.schedule?.results.rated == [.matched: 1, .partial: 1, .missed: 1])
        #expect(model.card == nil && model.waitingForRetry == 1 && model.status == "1 due")
        model.retryMissed()
        #expect(model.card?.id == "1A.r3" && model.reason?.contains("marked this “Missed it” earlier today") == true)
        model.reveal(); model.rate(.missed)
        #expect(model.card == nil && model.waitingForRetry == 1, "each is shown once")
        clock.advance(days: 1)
        model.refresh()
        #expect(model.status == "3 due" && model.nextDueDay == clock.now.localDay)
    }

    /// Everything the app did before stays as it was.
    @Test func theAminoAcidDeckAndDrawingsDoNotChange() throws {
        let study = try study(Self.library(typed: 3, rated: 3)), model = facts(study)
        let recall = RecallModel(.structure, study: study), drawing = DrawingModel(study: study)
        recall.text = "lysine"; recall.check(); recall.advance()
        drawing.reveal(); drawing.rate(.missed)
        let (queue, drawings, card) = (study.queue.pending, study.drawingQueue.pending, recall.question)
        let (milestone, grades, goals) = (study.milestone(.structure), study.drawingGrades, study.suggestedGoals().map(\.title))
        let snapshot = try study.store.snapshot()
        for right in [true, false, true, false, true, true] { try pass(model, right: right) }
        recall.refresh(); drawing.refresh()
        #expect(study.queue.pending == queue && study.drawingQueue.pending == drawings && recall.question == card)
        #expect(study.milestone(.structure) == milestone && study.drawingGrades == grades && study.suggestedGoals().map(\.title) == goals)
        #expect(try study.store.snapshot() == snapshot && study.readyCount(.structure) == 20 && study.newCardCount == 59)
    }

    // MARK: The daily limit

    @Test func theLimitFollowsTheCalendarAndMidnight() throws {
        let study = try study(Self.library(typed: 40)), exams = ExamPlanModel(study: study), model = FactModel(study: study, exams: exams)
        #expect(model.status == "10 new")
        for _ in 0..<10 { try pass(model) }
        #expect(model.card == nil && model.status == "Nothing due" && model.moreCount == 10 && model.pauseReason == nil)
        #expect(model.newSummary == "No more new fact cards today, and 30 for later.")
        model.askForMore()
        #expect(model.status == "10 new" && model.card?.id == "1A.t11")
        #expect(facts(study).status == "10 new", "the extra cards survive a relaunch")

        // 3 pm. Nine hours and a minute later it is the next day, which gets an exam.
        clock.advance(minutes: 9 * 60 + 1)
        exams.add("Made-up exam", on: clock.now.localDay)
        #expect(model.status == "10 new", "counts move on when the screen does")
        model.refresh()
        #expect(model.status == "10 due" && model.pauseReason?.contains("practice exam") == true && model.card?.id == "1A.t1")
        clock.advance(days: 1)
        model.refresh()
        #expect(model.status == "10 due" && model.pauseReason?.contains("yesterday") == true)
        clock.advance(days: 1)
        model.refresh()
        #expect(model.status == "10 due, 10 new" && model.pauseReason == nil)
        study.update { $0.examDay = clock.now.localDay.adding(days: 14).description }
        #expect(model.status == "10 due" && model.pauseReason?.contains("two weeks") == true)
        for _ in 0..<10 { try pass(model) }
        #expect(model.card == nil && model.moreCount == 10)
        model.askForMore()
        #expect(model.status == "10 new")
    }

    @Test func workInProgressIsKeptOvernight() throws {
        let model = facts(try study(Self.library(typed: 30)))
        for _ in 0..<3 { try pass(model) }
        let open = model.card
        model.text = "zymo"
        clock.advance(days: 1)
        model.refresh()
        #expect(model.card == open && model.text == "zymo" && model.status == "3 due, 10 new")
        model.text = ""
        model.refresh()
        #expect(model.card?.id == "1A.t1", "an untouched new card gives way to due ones")
    }

    @Test func everyCountAgreesWithWhatIsOffered() throws {
        let study = try study(Self.library(typed: 8, rated: 8, extra: 2)), model = facts(study)
        for right in [true, false, true, true, false, true, true] { try pass(model, right: right) }
        for day in 0..<4 {
            if day > 0 { clock.advance(days: 1); model.refresh() }
            let offer = try #require(model.offer)
            #expect((study.upcomingReviews(with: model.schedule).first { $0.daysAway == 0 }?.count ?? 0) == offer.due.count)
            #expect(model.newSummary?.hasPrefix("\(offer.new.count) new") ?? offer.new.isEmpty)
            var shown = 0
            while model.card != nil { try pass(model); shown += 1 }
            #expect(shown == offer.count && model.offer?.count == 0 && model.status == "Nothing due", "day \(day)")
        }
    }

    // MARK: Skipping, hiding and adding

    @Test(arguments: [FactMark.known, .flagged]) func aMarkCanBeUndoneAndSurvivesARelaunch(_ mark: FactMark) throws {
        let study = try study(Self.library(typed: 12)), model = facts(study)
        try pass(model)
        let first = try #require(model.card)
        model.mark(mark)
        #expect(model.card?.id == "1A.t3" && model.notice?.mark == mark && model.status == "9 new", "another new card takes the place")
        model.undo()
        #expect(model.card == first && model.notice == nil && model.schedule?.record.marks.isEmpty == true && model.status == "9 new")

        // After answering, Undo keeps the answer and does not ask again.
        model.text = "zymogen"; model.check()
        model.mark(mark)
        #expect(model.schedule?.results.typed.total == (mark == .flagged ? 1 : 2))
        model.undo()
        #expect(model.schedule?.results.typed.total == 2 && model.card?.id == "1A.t3" && model.status == "8 new")

        model.mark(mark)
        let relaunched = facts(try self.study(Self.library(typed: 12)))
        #expect(relaunched.schedule?.cards(marked: mark).map(\.id) == ["1A.t3"] && relaunched.card?.id == "1A.t4" && relaunched.notice == nil)
        relaunched.set(mark, "1A.t3", false)
        relaunched.listsClosed()
        #expect(relaunched.card?.id == "1A.t3")
        #expect(facts(try self.study(Self.library(typed: 12))).schedule?.record.marks.isEmpty == true)
    }

    @Test func aSkippedRetryCanBeUndone() throws {
        let model = facts(try study(Self.library(rated: 2)))
        try pass(model, right: false)
        try pass(model, right: false)
        model.retryMissed()
        model.mark(.known)
        #expect(model.card?.id == "1A.r2" && model.waitingForRetry == 1)
        model.undo()
        #expect(model.card?.id == "1A.r1" && model.waitingForRetry == 2)
    }

    @Test func aCardOutsideTheCoreIsScheduledOnlyOnceAdded() throws {
        let study = try study(Self.library(typed: 1, extra: 2)), model = facts(study)
        try pass(model)
        #expect(model.card == nil && model.moreCount == 0)
        model.set(.added, "1A.x2", true)
        model.listsClosed()
        #expect(model.card?.id == "1A.x2" && model.status == "1 new")
        try pass(model)
        clock.advance(days: 1)
        #expect(facts(try self.study(Self.library(typed: 1, extra: 2))).status == "2 due")
        model.refresh()
        model.set(.added, "1A.x2", false)
        model.listsClosed()
        #expect(model.status == "1 due")
    }

    // MARK: Backup, erasing and failures

    @Test func aBackupCarriesAnswersMarksAndExtraCards() async throws {
        let library = try Self.library(typed: 30, extra: 1)
        let old = try study(library), model = facts(old)
        for _ in 0..<10 { try pass(model) }
        model.set(.added, "1A.x1", true)
        model.askForMore()
        model.mark(.known)
        model.mark(.flagged)
        let work = folder.appending(path: "work"), backup = BackupModel(study: old, folder: work)
        await backup.prepare()
        let saved = folder.appending(path: "saved")
        try FileManager.default.copyItem(at: try #require(backup.document).url, to: saved)

        let new = try study(library, at: "new"), stale = facts(new)
        try pass(stale)
        let restore = BackupModel(study: new, folder: work)
        await restore.open(.success(saved))
        #expect(restore.pending?.backup.summary.answers == 10 && restore.pending?.current.answers == 1)
        restore.restore()
        // A screen from before the restore cannot write into the new data.
        stale.text = "zymogen"; stale.check(); stale.mark(.flagged); stale.askForMore()
        #expect(try new.store.facts() == old.store.facts() && !new.saveFailed)
        let restored = facts(new)
        #expect(restored.status == model.status && restored.card == model.card && restored.schedule?.record.marks.count == 3)
    }

    /// A file from the version with the question bank: version 4, made by taking version 5 away.
    @Test func aBackupFromBeforeFactCardsRestores() async throws {
        let library = try Self.library(typed: 5)
        do {
            let old = try study(nil, at: "old")
            old.logLesson("Cell cycle")
            let recall = RecallModel(.code, study: old)
            recall.text = "aspartate"; recall.check()
        }
        let file = folder.appending(path: "old.sqlite")
        try edit(file.path(percentEncoded: false), "DROP TABLE fact_reviews; DROP TABLE fact_marks; DELETE FROM grdb_migrations WHERE identifier = 'v5-fact-cards';")
        let study = try study(library)
        try pass(facts(study))
        let restore = BackupModel(study: study, folder: folder.appending(path: "work"))
        await restore.open(.success(file))
        restore.restore()
        #expect(restore.notice == nil && study.lessons.count == 1 && study.milestone(.code).known == 1)
        let fresh = facts(study)
        #expect(fresh.status == "5 new")
        try pass(fresh)
        #expect(!study.saveFailed)
    }

    @Test func erasingClearsAnswersAndMarks() throws {
        let study = try study(Self.library(typed: 5)), model = facts(study)
        try pass(model)
        model.mark(.known)
        study.eraseEverything()
        try pass(facts(study))
        #expect(try study.store.facts().reviews.count == 1 && study.store.facts().marks.isEmpty)
    }

    @Test func aFailedSaveChangesNothingOnScreen() throws {
        let study = try study(Self.library(typed: 2, rated: 1)), model = facts(study), card = model.card
        try Lock(path).hold {
            model.text = "zymogen"
            model.check()
            model.reveal()
            model.mark(.known)
        }
        #expect(study.saveFailed && model.card == card && model.result == nil && model.notice == nil && model.text == "zymogen")
        #expect(model.schedule?.record == FactRecord())
        model.check()
        #expect(model.result == .typed(isRight: true, spelling: nil))
    }
}
