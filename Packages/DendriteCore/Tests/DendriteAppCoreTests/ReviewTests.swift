import DendriteCore
import DendriteStoreSQLite
import Foundation
import SQLite3
import Testing
@testable import DendriteAppCore

/// Today's review on real database files, with made-up fact cards and no others, so that every count is known. The MCAT and exam dates are made up too.
@MainActor final class ReviewTests {
    let clock = StudyClock()
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    var path: String { folder.appending(path: "study.sqlite").path(percentEncoded: false) }

    init() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: folder) }

    /// Core typed cards t1..., core rated cards r1..., and typed cards x1... outside the core. Every typed answer is "zymogen".
    private static func file(_ category: String = "1A", typed: Int = 0, rated: Int = 0, extra: Int = 0, demoted: Set<String> = [], answer: String = "Zymogen") throws -> Data {
        func cards(_ prefix: String, _ count: Int) -> [[String: Any]] {
            (0..<count).map { n in
                var card: [String: Any] = [
                    "id": "\(category).\(prefix)\(n + 1)", "topic": category == "1A" ? "enzymes" : "glycolysis", "kind": prefix == "r" ? "reveal" : "typed",
                    "prompt": "Made-up prompt \(category) \(prefix)\(n + 1)?", "answer": answer, "explanation": "Made up.", "sources": ["s"], "core": prefix != "x",
                ]
                if demoted.contains("\(prefix)\(n + 1)") { (card["core"], card["was_core"]) = (false, true) }
                if prefix != "r" { card["accepted_answers"] = [answer] }
                return card
            }
        }
        return try JSONSerialization.data(withJSONObject: [
            "schema_version": 1, "category": category, "sources": [["id": "s", "title": "Made-up page", "url": "https://openstax.org/made-up"]],
            "cards": cards("t", typed) + cards("r", rated) + cards("x", extra), "drawings_needed": [],
        ] as [String: Any])
    }

    private static func library(typed: Int = 0, rated: Int = 0, extra: Int = 0, demoted: Set<String> = []) throws -> CardLibrary {
        try CardLibrary(syllabus: #require(CardLibrary.bundledSyllabus()), cardFiles: [file(typed: typed, rated: rated, extra: extra, demoted: demoted)])
    }

    private func study(_ library: CardLibrary?, at name: String = "study", deck: AminoAcidDeck? = nil) throws -> StudyModel {
        let path = folder.appending(path: name + ".sqlite").path(percentEncoded: false)
        let study = try StudyModel(store: SQLiteStudyStore(path: path), deck: deck ?? .empty(), factCards: library, now: { [clock] in clock.now })
        study.update { $0.examDay = "2027-06-30" }
        return study
    }

    private func facts(_ study: StudyModel) -> Review { Review(study, ExamPlanModel(study: study)) }

    private func edit(_ path: String, _ sql: String) throws {
        var database: OpaquePointer?
        defer { sqlite3_close(database) }
        try #require(sqlite3_open(path, &database) == SQLITE_OK)
        try #require(sqlite3_exec(database, sql, nil, nil, nil) == SQLITE_OK)
    }

    /// Answers the card on screen and moves on.
    private func pass(_ model: Review, right: Bool = true) throws {
        if try #require(model.card).typedItem != nil {
            model.text = right ? "zymogen" : "banana"
            model.check()
            #expect(model.result?.isRight == right)
            model.next()
        } else {
            model.reveal()
            model.rate(right ? .matched : .missed)
        }
    }

    // MARK: Loading

    @Test func theShippedCardsLoadWithoutTheirNotes() throws {
        var loaded: CardLibrary?
        let time = ContinuousClock().measure { loaded = CardLibrary.bundled(nil) }
        let library = try #require(loaded)
        print("\(library.cards.count) shipped cards: load \(time)")
let written = library.syllabus.categories.map(\.id).filter { CurriculumResources.url(forResource: $0, withExtension: "json") != nil }
        #expect(written.count >= 2 && Set(library.cards.map(\.categoryID)) == Set(written), "every file that ships loads")
        #expect(CurriculumResources.url(forResource: "review", withExtension: "md") == nil && CurriculumResources.url(forResource: "README", withExtension: "md") == nil)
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
        #expect(!model.hasCards && model.card == nil && model.offer?.count == 0 && !study.saveFailed)
        model.check(); model.reveal(); model.mark(.known); model.askForMore(); model.refresh()
        #expect(try study.store.facts().reviews.count == 1 && study.upcomingReviews(expected: model.reviewDays).isEmpty)
    }

    /// About three times today's deck, in every category, with a long history. The times are printed. The limits are wide
    /// enough not to fail on a busy machine.
    @Test func aLargeDeckAndHistoryOpenQuickly() throws {
        let syllabus = try #require(CardLibrary.bundledSyllabus())
        let files = try syllabus.categories.map { category -> Data in
            let topics = syllabus.topics.filter { $0.categoryID == category.id }
            let cards: [[String: Any]] = (0..<30).map { n in
                let text = "Made-up fact \(n) about \(topics[n % topics.count].name)"
                var card: [String: Any] = [
                    "id": "\(category.id.lowercased()).made_up_\(n)", "topic": topics[n % topics.count].id, "kind": n % 2 == 0 ? "typed" : "reveal", "prompt": text + "?",
                    "answer": "Zymogen \(n)", "explanation": String(repeating: text + ". ", count: 4), "sources": ["s"], "core": n % 3 == 0,
                ]
                if n % 2 == 0 { card["accepted_answers"] = ["Zymogen \(n)", "zymogens \(n)", "proenzyme \(n)"] }
                return card
            }
            return try JSONSerialization.data(withJSONObject: [
                "schema_version": 1, "category": category.id, "sources": [["id": "s", "title": "Made-up page", "url": "https://openstax.org/made-up"]],
                "cards": cards, "drawings_needed": [],
            ] as [String: Any])
        }
        let clock = ContinuousClock()
        var library: CardLibrary?, model: Review?, first: Review?
        let load = clock.measure { library = CardLibrary.load(syllabus, files) }
        let broken = clock.measure { #expect(CardLibrary.load(syllabus, [Data()] + files)?.cards.count == 930) }
        let deck = try #require(library)
        #expect(deck.cards.count == 930 && Set(deck.cards.map(\.categoryID)).count == 31)

        let new = try study(deck)
        let open = try clock.measure { first = facts(try study(deck)); #expect(first?.card != nil && first?.line.isEmpty == false) }
        for n in 0..<6_000 {
            let card = deck.cards[n % deck.cards.count], at = StudyMoment(self.clock.date - Double((6_000 - n) * 1_200), in: self.clock.zone)
            try new.store.append(FactReview(id: "\(n)", cardID: card.id, response: card.typedItem == nil ? .rated(.matched) : .typed("zymogen", isRight: n % 5 > 0), moment: at))
        }
        let reopen = try clock.measure { model = facts(try study(deck)); #expect(model?.line.isEmpty == false) }
        let used = try #require(model)
        try repeatWhile({ used.card?.typedItem == nil }) { used.reveal(); used.rate(.matched) }
        used.text = "banana"
        let answer = clock.measure { used.check() }
        #expect(used.result?.isRight == false)
        print("930 cards: load \(load), one file broken \(broken), first open \(open), open with 6,000 answers \(reopen), first inexact answer \(answer)")
        for (time, limit) in [(load, 1.0), (broken, 5), (open, 2), (reopen, 3), (answer, 3)] { #expect(time < .seconds(limit)) }
    }

    // MARK: Practicing

    @Test func typedAnswersAreGradedAndTyposForgiven() throws {
        let study = try study(Self.library(typed: 5)), model = facts(study)
        #expect(model.status == "5 new" && model.reason == StudyModel.newCardReason)
        model.text = "zymogin"
        model.check()
        #expect(model.result == .right(spelling: "Zymogen") && model.status == "4 new")
        model.check()
        model.next()
        model.text = "enzyme"
        model.check()
        #expect(model.result?.isRight == false)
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
        #expect(model.status == "3 due" && model.nextDue == "The next review is due today.")
    }

    // MARK: The daily limit

    @Test func theLimitFollowsTheCalendarAndMidnight() throws {
        let study = try study(Self.library(typed: 40)), exams = ExamPlanModel(study: study), model = Review(study, exams)
        #expect(model.status == "10 new")
        for _ in 0..<10 { try pass(model) }
        #expect(model.card == nil && model.status == "Nothing due" && model.moreCount == 10 && model.pauseReason == nil)
        #expect(model.newSummary == "No more new cards today, and 30 for later.")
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
            #expect((study.upcomingReviews(expected: model.reviewDays).first { $0.daysAway == 0 }?.count ?? 0) == offer.due.count)
            #expect(model.newSummary?.hasPrefix("\(offer.new.count) new") ?? offer.new.isEmpty)
            var shown = 0
            try repeatWhile({ model.card != nil }) { try pass(model); shown += 1 }
            #expect(shown == offer.count && model.offer?.count == 0 && model.status == "Nothing due", "day \(day)")
        }
    }

    /// At midnight the chosen retries become due like any others.
    @Test func retriesChosenBeforeMidnightDoNotRepeatAfterIt() throws {
        for (isAnswering, right) in [(false, true), (true, true), (false, false), (true, false)] {
            let model = facts(try study(Self.library(typed: 3), at: "midnight \(isAnswering) \(right)"))
            for _ in 0..<3 { try pass(model, right: false) }
            #expect(model.card == nil && model.waitingForRetry == 3)
            press(model, "Retry")
            #expect(model.card?.id == "1A.t1")
            if isAnswering { model.text = "zymogen" }
            clock.advance(days: 1)
            model.refresh()
            #expect(model.card?.id == "1A.t1")
            var shown: [String] = []
            while let card = model.card, shown.count < 10 { shown.append(card.id); try pass(model, right: right) }
            #expect(shown == ["1A.t1", "1A.t2", "1A.t3"], "answering: \(isAnswering), right: \(right)")
        }
    }

    // MARK: Buttons

    private func press(_ model: Review, _ title: String) { model.press(title) }

    /// The screen draws exactly these buttons, so this covers what each one does.
    @Test func everyButtonDoesWhatItSays() throws {
        let study = try study(Self.library(typed: 3, rated: 4)), model = facts(study)
        func last() throws -> FactReview? { try study.store.facts().reviews.last }
        #expect(model.actions.map(\.title) == ["Check answer", "Show answer"] && model.actions[0].isEnabled == false)
        model.text = "zymogen"
        press(model, "Check answer")
        #expect(try last()?.response == .typed("zymogen", isRight: true))
        #expect(model.actions.map(\.title) == ["Next"] && model.actions[0].isDefault)
        press(model, "Next")
        press(model, "Show answer")
        #expect(try last()?.response == .shown)
        #expect(model.actions.map(\.title) == ["Next"], "a shown answer cannot be claimed")
        press(model, "Next")
        model.text = "banana"
        press(model, "Check answer")
        #expect(model.actions.map(\.title) == ["Next", "I was right"])
        press(model, "Next")
        for (title, grade) in [("Got it", SelfGrade.matched), ("Partly", .partial), ("Missed it", .missed)] {
            try repeatWhile({ model.card?.typedItem != nil }) { try pass(model) }
            let id = try #require(model.card?.id)
            #expect(model.actions.map(\.title) == ["Show answer"])
            press(model, "Show answer")
            #expect(model.actions.map(\.title) == ["Got it", "Partly", "Missed it"])
            press(model, title)
            #expect(try last()?.cardID == id && last()?.response == .rated(grade), "\(title)")
        }
        try repeatWhile({ model.card?.typedItem != nil }) { try pass(model) }
        let open = try #require(model.card)
        press(model, "I know this already")
        #expect(try study.store.facts().marks[.known]?.keys.first == open.id && model.undoAction?.label == "Undo skipping the card")
        press(model, "Undo")
        press(model, "Looks wrong")
        #expect(try study.store.facts().marks[.flagged]?.keys.first == open.id && model.undoAction?.label == "Undo hiding the card")
        press(model, "Undo")
        #expect(try study.store.facts().marks.isEmpty && model.card == open)
    }

    @Test func theListButtonsDoWhatTheySay() throws {
        let study = try study(Self.library(typed: 1, extra: 1)), model = facts(study), library = try #require(study.factCards)
        let (core, extra) = (library.cards[0], library.cards[1])
        func press(_ card: FactCard, _ title: String, then titles: [String]) throws {
            try #require(model.listActions(card).first { $0.title == title }).run()
            #expect(model.listActions(card).map(\.title) == titles, "\(title)")
        }
        try press(extra, "Add to my reviews", then: ["Remove from my reviews", "Looks wrong"])
        #expect(model.status == "2 new" && model.card == extra)
        try press(extra, "Remove from my reviews", then: ["Add to my reviews", "Looks wrong"])
        #expect(model.status == "1 new" && model.card == core)
        try press(core, "I know this already", then: ["Bring back", "Looks wrong"])
        #expect(model.status == "Nothing due" && model.card == nil)
        try press(core, "Bring back", then: ["I know this already", "Looks wrong"])
        try press(core, "Looks wrong", then: ["Bring back"])
        #expect(model.schedule?.has(.flagged, core.id) == true && model.card == nil)
        try press(core, "Bring back", then: ["I know this already", "Looks wrong"])
        #expect(model.card == core)
    }

    @Test func progressKeepsRatingsApartFromTypedAnswers() throws {
        let model = facts(try study(Self.library(typed: 4, rated: 4)))
        typealias Row = RecallPlan.ResultRow
        for right in [true, true, false, true] { try pass(model, right: right) }
        try repeatWhile({ model.card?.typedItem != nil }) { try pass(model) }
        for title in ["Got it", "Got it", "Partly", "Missed it"] {
            try repeatWhile({ model.card?.typedItem != nil }) { try pass(model) }
            press(model, "Show answer")
            press(model, title)
        }
        #expect(model.scoredRows == [Row(title: "Core cards started", count: 8, total: 8), Row(title: "Answered right, without help", count: 4, total: 4)])
        #expect(model.ratingRows == [Row(title: "Got it", count: 2, total: 4), Row(title: "Partly", count: 1, total: 4), Row(title: "Missed it", count: 1, total: 4)])
    }

    // MARK: "I was right"

    @Test func aClaimedAnswerCountsAsHerOwnRatingAndCanBeUndone() throws {
        let study = try study(Self.library(typed: 3)), model = facts(study)
        model.claim()
        model.text = "my wording"
        press(model, "Check answer")
        let missed = model.schedule?.record
        #expect(model.status == "1 due, 2 new")
        press(model, "I was right")
        #expect(model.result == .claimed && model.status == "2 new" && model.scoredRows[1].total == 0 && model.ratingRows[0].count == 1)
        #expect(try study.store.facts().reviews.map(\.response) == [.claimed("my wording")])
        // On the card.
        press(model, "Undo “I was right”")
        #expect(model.result?.isRight == false && model.schedule?.record == missed)
        #expect(try study.store.facts() == missed)
        // From the notice on the next card.
        press(model, "I was right")
        press(model, "Next")
        #expect(model.notice?.mark == nil && model.undoAction?.label == "Undo “I was right”" && model.card?.id == "1A.t2")
        press(model, "Undo")
        #expect(model.notice == nil && model.schedule?.record == missed && model.card?.id == "1A.t2")
        // After a relaunch, from the list of cards.
        try study.store.setClaimed(true, #require(missed?.reviews[0].id))
        let again = facts(try self.study(Self.library(typed: 3))), card = try #require(again.schedule?.card("1A.t1")?.fact)
        #expect(again.status == "2 new" && again.schedule?.claim(on: card.id) != nil)
        try #require(again.listActions(card).first { $0.title == "Undo “I was right”" }).run()
        #expect(again.schedule?.record == missed && !again.listActions(card).contains { $0.title.contains("right") })
        #expect(try study.store.facts() == missed)
    }

    @Test func aClaimedAnswerComesBackLikeAnyRightOne() throws {
        let study = try study(Self.library(typed: 1)), model = facts(study)
        model.text = "my wording"; model.check(); model.claim(); model.next()
        #expect(model.card == nil && model.waitingForRetry == 0)
        clock.advance(days: 1)
        model.refresh()
        #expect(model.status == "1 due" && model.reason == "You said you had this right yesterday, so it’s due for a check.")
        #expect(study.upcomingReviews(expected: model.reviewDays).first?.reasons == ["You said you had 1 card right yesterday. The next check is 1 day later."])
    }

    /// A missed card comes back in the same review after a few others. That try doesn't change the score.
    @Test func claimingALaterTryKeepsTheFirstTryScore() throws {
        let model = facts(try study(Self.library(typed: 8))), session = model.session, first = try #require(model.card)
        try pass(model, right: false)
        var others = 0
        while model.card != first, others < 8 { try pass(model); others += 1 }
        #expect(model.card == first && others < 7)
        let score = (session.right, session.done)
        model.text = "my wording"; model.check()
        press(model, "I was right")
        #expect(model.result == .claimed && (session.right, session.done) == score && session.firstMisses.map(\.id) == [first.id])
        press(model, "Next")
        press(model, "Undo")
        #expect((session.right, session.done) == score && session.missed.map(\.id) == [first.id])
    }

    // MARK: What the plan promises

    @Test func theNotesPromiseOnlyWhatSheIsLikelyToReach() throws {
        let study = try study(Self.library(typed: 100)), exams = ExamPlanModel(study: study), model = Review(study, exams)
        func plan(_ days: Int?) { study.update { $0.examDay = days.map { clock.now.localDay.adding(days: $0).description } ?? "" } }
        plan(120)
        #expect(model.newSummary == "10 new cards today, and 90 for later.")
        #expect(model.planNote == "As a first guess, at about 30 min a day, you’ll likely meet every core card by two weeks before your MCAT.")
        #expect(model.moreNote == model.planNote + " Each one you add now comes back for review tomorrow.")
        // Two days that can take new cards: 25 each.
        plan(16)
        #expect(model.newSummary == "25 new cards today, and about 25 more by two weeks before your MCAT.", "not the 75 left")
        #expect(model.planNote == "As a first guess, at about 30 min a day, you’d meet about 50 of 100 core cards by two weeks before your MCAT. The most useful come first: some from every exam section.")
        study.logLesson("Naming enzymes")
        #expect(model.planNote.hasSuffix("some from every exam section."), "no core card is on that topic")
        study.logLesson("Enzymes")
        #expect(model.planNote.hasSuffix("The most useful come first: lessons you’ve logged, then some from every exam section."))
        plan(14)
        #expect(model.newSummary == "No new cards today. 100 won’t come up before the MCAT unless you ask for more.")
        #expect(model.moreNote.hasPrefix("You’ve met 0 of 100 core cards. The rest won’t come up before the MCAT unless you ask") && model.line == model.pauseReason)
        for days in [-1, nil] as [Int?] {
            plan(days)
            #expect(model.newSummary == "10 new cards today, and 90 for later.")
            #expect(model.moreNote.hasPrefix("Set your MCAT date") && model.planNote == "Set your MCAT date to see how many core cards fit before it.")
        }
        for days in [16, 14, -1, nil] as [Int?] { plan(days); #expect(!model.moreNote.contains("every core card")) }
    }

    /// Misses on one topic bring its new cards forward from the next day, and the note says so.
    @Test func aTopicThatNeedsWorkComesFirstFromTheNextDay() throws {
        // One new card in four is on enzymes, unless they need work.
        let files = try [Self.file(typed: 100), Self.file("1D", typed: 300)]
        let study = try study(CardLibrary(syllabus: #require(CardLibrary.bundledSyllabus()), cardFiles: files)), model = facts(study)
        study.update { $0.examDay = clock.now.localDay.adding(days: 30).description }
        func isEnzyme(_ id: String) -> Bool { id.hasPrefix("1A") }
        var missed: Set<String> = []
        let planned = try #require(model.plan.offer?.new)
        // Each is missed once. Missing every retry too would keep new cards waiting all day.
        try repeatWhile({ missed.count < 5 }, limit: 50) {
            let card = try #require(model.card)
            try pass(model, right: !isEnzyme(card.id) || !missed.insert(card.id).inserted)
        }
        let left = try #require(model.plan.offer?.new)
        #expect(left == Array(planned.filter { study.schedule?.isSeen($0) == false }.prefix(left.count)), "answers never change today's order")
        #expect(!model.planNote.contains("need work"))
        clock.advance(days: 1)
        model.refresh()
        #expect(model.planNote.hasSuffix("The most useful come first: topics that need work, mixed with some from every exam section. This number may rise as those topics improve."))
        let new = try #require(model.plan.offer?.new)
        // Now every second one is. Her last new card was on enzymes, so the other topic goes first.
        #expect(planned.prefix(12).count(where: isEnzyme) == 3)
        #expect(new.count > 3 && new.enumerated().allSatisfy { ($0 % 2 == 1) == isEnzyme($1) }, "\(new)")
        #expect(facts(study).plan.offer?.new == new, "a relaunch gives the same order")
    }

    private func twoCategories(at name: String = "study") throws -> StudyModel {
        let files = try [Self.file(typed: 200), Self.file("1D", typed: 200)]
        return try study(CardLibrary(syllabus: #require(CardLibrary.bundledSyllabus()), cardFiles: files), at: name)
    }
    /// An exam mistake on one topic, as its editor saves it.
    private func logMistake(_ study: StudyModel, _ topic: String, changing old: ExamMistake? = nil) throws {
        let plan = ExamPlanModel(study: study)
        if plan.exams.isEmpty { plan.add("Trial", on: clock.now.localDay) }
        let exam = try #require(plan.exams.first)
        var draft = MistakeDraft()
        (draft.section, draft.topicID, draft.reason) = (.bioBiochem, topic, .didNotKnow)
        #expect(plan.mistakes.save(draft, to: exam.id, on: exam, changing: old))
    }
    /// Which category the first new cards are from. Topics that need work come first and every other time.
    private func firstNew(_ study: StudyModel) throws -> [String] { try #require(facts(study).plan.offer?.new).prefix(6).map { String($0.prefix(2)) } }

    /// The list for the day is kept, so an older record that changes counts from the next day, also after a relaunch.
    @Test func changingAnOlderRecordNeverMovesTodaysCards() throws {
        let first = try twoCategories()
        try logMistake(first, "glycolysis")
        clock.advance(days: 2)
        let study = try twoCategories(), exams = ExamPlanModel(study: study), model = Review(study, exams), planned = try #require(model.plan.offer?.new)
        #expect(planned.prefix(6).map { String($0.prefix(2)) } == ["1D", "1A", "1D", "1A", "1D", "1A"])

        let old = try #require(exams.mistakes.log.mistakes.first), exam = try #require(exams.exams.first)
        var draft = MistakeDraft()
        (draft.section, draft.topicID, draft.reason) = (.bioBiochem, "enzymes", .didNotKnow)
        #expect(exams.mistakes.save(draft, to: exam.id, on: exam, changing: old))
        model.refresh()
        #expect(model.plan.offer?.new == planned)
        // A lesson works the order out again, but not the list.
        study.logLesson("Basket weaving")
        model.refresh()
        #expect(model.plan.offer?.new == planned)
        #expect(try facts(twoCategories()).plan.offer?.new == planned, "after a relaunch")

        clock.advance(days: 1)
        #expect(try firstNew(twoCategories()) == ["1A", "1D", "1A", "1D", "1A", "1D"])
    }

    /// A log that can't be read for a moment must not cost weak topics the whole day.
    @Test func theDaysListWaitsUntilTheMistakesCanBeRead() throws {
        try logMistake(twoCategories(), "glycolysis")
        clock.advance(days: 2)
        try edit(path, "ALTER TABLE mistake_entries RENAME TO gone")
        let study = try twoCategories(), exams = ExamPlanModel(study: study), model = Review(study, exams)
        func first() throws -> [String] { try #require(model.plan.offer?.new).prefix(4).map { String($0.prefix(2)) } }
        #expect(exams.mistakes.isUnreadable)
        #expect(try first() == ["1A", "1D", "1A", "1D"] && study.store.setting("recall.weakTopics") == nil)
        try edit(path, "ALTER TABLE gone RENAME TO mistake_entries")
        exams.refresh()
        model.refresh()
        #expect(!exams.mistakes.isUnreadable)
        #expect(try first() == ["1D", "1A", "1D", "1A"] && study.store.setting("recall.weakTopics") != nil)
    }

    // MARK: Cards an update changed

    /// Opens the same data with cards whose answer changed.
    private func updated(_ answer: String = "Proenzyme") throws -> StudyModel {
        try study(CardLibrary(syllabus: #require(CardLibrary.bundledSyllabus()), cardFiles: [Self.file(typed: 8, answer: answer)]))
    }

    @Test(arguments: [false, true]) func aVerdictGoesWhenItsCardChanged(isSavedEarlier: Bool) throws {
        let model = facts(try updated("Zymogen")), card = try #require(model.card)
        model.text = "banana"
        model.check()
        let same = try updated("Zymogen")
        #expect(facts(same).result == model.result && facts(same).card == card, "an unchanged card keeps its verdict")
        if isSavedEarlier { try forgetWording(same) }

        let study = try updated(), before = try same.store.facts(), next = facts(study)
        #expect(next.result == nil && next.text.isEmpty && next.card != nil && next.card?.id != card.id)
        #expect(next.session.done == 1 && next.session.right == 0 && next.session.missed.map(\.id) == [card.id])
        #expect(try study.store.facts() == before && study.schedule?.pending.map(\.cardID) == [card.id], "the answer and its review stay")
        #expect(facts(try updated()).card == next.card, "it happens once")
    }

    @Test func aHalfTypedAnswerGoesWhenItsCardChanged() throws {
        let model = facts(try updated("Zymogen")), card = try #require(model.card)
        model.text = "zymo"
        let same = try updated("Zymogen")
        #expect(facts(same).text == "zymo")
        let next = facts(try updated())
        #expect(next.card?.id == card.id && next.text.isEmpty && next.result == nil && next.session.done == 0)
        next.text = "proenzyme"
        next.check()
        #expect(next.result?.isRight == true)
    }

    /// Nothing says the card changed, so typing from before this was saved is kept.
    @Test func aHalfTypedAnswerSavedEarlierStays() throws {
        let model = facts(try updated("Zymogen"))
        model.text = "zymo"
        let same = try updated("Zymogen")
        try forgetWording(same)
        #expect(facts(try updated()).text == "zymo")
    }

    /// As sessions were saved before they kept the wording.
    private func forgetWording(_ study: StudyModel) throws {
        let data = try #require(try study.store.setting("recall.review"))
        var saved = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(saved.removeValue(forKey: "wording") != nil)
        try study.store.saveSetting("recall.review", JSONSerialization.data(withJSONObject: saved))
    }

    /// The list belongs to the data it was worked out from.
    @Test func aBackupBringsItsOwnTopicsThatNeedWork() async throws {
        let source = try twoCategories(at: "source"), targets = try ["one", "two"].map(twoCategories)
        try logMistake(source, "glycolysis")
        for target in targets { try logMistake(target, "enzymes") }
        clock.advance(days: 2)
        let work = folder.appending(path: "work")
        func copy(_ study: StudyModel, _ name: String) async throws -> URL {
            let backup = BackupModel(study: study, folder: work), saved = folder.appending(path: name)
            await backup.prepare()
            try FileManager.default.copyItem(at: try #require(backup.document).url, to: saved)
            return saved
        }
        // One made before its review was opened today, so without a list for today, and one made after.
        let before = try await copy(source, "before")
        #expect(try firstNew(source).first == "1D")
        let after = try await copy(source, "after")
        for (saved, target) in zip([before, after], targets) {
            let stale = facts(target)
            #expect(stale.plan.offer?.new.first?.hasPrefix("1A") == true)
            let restore = BackupModel(study: target, folder: work)
            await restore.open(.success(saved))
            restore.restore()
            #expect(restore.notice == nil)
            stale.refresh()
            _ = stale.plan.offer
            #expect(try firstNew(target) == ["1D", "1A", "1D", "1A", "1D", "1A"], "a screen from before the restore leaves nothing behind")
        }
    }

    /// Four days of about five minutes, not the 30 that the app starts out assuming.
    @Test func thePromiseFollowsWhatSheHasBeenDoing() throws {
        let study = try study(Self.library(typed: 400, rated: 400)), model = facts(study)
        study.update { $0.examDay = clock.now.localDay.adding(days: 60).description }
        #expect(model.planNote.hasPrefix("As a first guess, at about 30 min a day, you’d meet about") && model.forecast?.basis == .assumed)
        let first = try #require(model.forecast?.met)
        for _ in 0..<4 {
            for _ in 0..<8 { try pass(model) }
            clock.advance(days: 1)
            model.refresh()
        }
        let later = try #require(model.forecast)
        #expect(later.basis == .recent && later.minutesPerDay <= 6 && later.met < first / 2, "\(later)")
        #expect(model.planNote.hasPrefix("At your recent pace of about \(later.minutesPerDay) min a day, you’d meet about"))
        clock.advance(days: 20)
        model.refresh()
        #expect(model.planNote.hasPrefix("If you pick this up again at about \(model.forecast?.minutesPerDay ?? 0) min a day, you’d meet about"))
        var pace = try #require(model.forecast?.minutesPerDay)
        // Three full days back. Her pace never falls, and the estimate never drops below what she has met.
        for _ in 0..<3 {
            try repeatWhile({ model.card != nil }) { try pass(model) }
            clock.advance(days: 1)
            model.refresh()
            let met = try #require(model.schedule?.results.core.correct), text = try #require(model.planNote.firstMatch(of: /about (\d+) of/)?.1)
            #expect(try #require(Int(text)) >= met && model.forecast!.minutesPerDay >= pace, "\(model.planNote)")
            pace = model.forecast!.minutesPerDay
        }
        #expect(model.forecast?.basis == .recent)
    }

    /// 200 reviews fall due at once after a break. She sees about 30 minutes of them.
    @Test func aBacklogIsSpreadOverSeveralDays() throws {
        let earlier = try self.study(Self.library(typed: 240))
        for n in 1...200 { try earlier.store.append(FactReview(id: "\(n)", cardID: "1A.t\(n)", response: .typed("Zymogen", isRight: true), moment: clock.now)) }
        clock.advance(days: 9)
        let study = try study(Self.library(typed: 240))
        let before = try study.store.facts(), model = facts(study)
        #expect(model.status == "90 due" && model.line == "90 due · about 30 min" && model.moreCount == 10)
        #expect(model.note == "No new cards today, so you can catch up on reviews. 110 more are spread over the next 2 days, the most useful first.")
        let days = study.upcomingReviews(expected: model.reviewDays)
        #expect(days.map(\.daysAway) == [0, 1, 2] && days.map(\.count) == [90, 90, 20])
        for _ in 0..<90 { try pass(model) }
        #expect(model.card == nil && model.status == "Nothing due" && model.nextDue == "The next review is due tomorrow.")
        #expect(model.moreNote == "110 more are spread over the next 2 days, the most useful first. There’s no need to do them now.")
        press(model, "Review 10 more")
        #expect(model.status == "10 due" && facts(study).status == "10 due", "it survives a relaunch")
        for _ in 0..<10 { try pass(model) }
        #expect(model.card == nil && model.offer?.waiting.count == 100)
        #expect(try Array(study.store.facts().reviews.prefix(200)) == before.reviews, "nothing already saved changes")
    }

    @Test func cardsFromLoggedLessonsComeFirst() throws {
        let syllabus = try #require(CardLibrary.bundledSyllabus())
        let library = try CardLibrary(syllabus: syllabus, cardFiles: [Self.file("1A", typed: 5), Self.file("1D", typed: 5)])
        let study = try study(library), model = facts(study)
        #expect(model.card?.id == "1A.t1" && model.offer?.new.prefix(4).map { $0.prefix(2) } == ["1A", "1D", "1A", "1D"])
        study.logLesson("Glycolysis")
        model.refresh()
        #expect(model.card?.id == "1D.t1" && model.offer?.new.prefix(6).map { $0.prefix(2) } == ["1D", "1D", "1D", "1D", "1D", "1A"])
        study.removeLesson(try #require(study.lessons.first))
        model.refresh()
        #expect(model.card?.id == "1A.t1")
    }

    @Test func aRoughTimeShowsBeforeSheStarts() throws {
        let study = try study(Self.library(typed: 12, rated: 12, extra: 1)), model = facts(study)
        #expect(model.line == "10 new cards · about 7 min" && model.note == nil)
        try pass(model)
        #expect(model.plan.today(isStarted: true).line == "9 left · about 6 min")
        for _ in 0..<9 { try pass(model) }
        #expect(model.plan.today(isStarted: true) == .init(title: "No review left today", line: "The next review is due tomorrow.", more: "Learn 10 more today"))
        clock.advance(days: 1)
        model.refresh()
        model.set(.added, "1A.x1", true)
        // 10 typed reviews, 3 new typed ones and 8 new rated ones.
        #expect(model.line == "10 due and 11 new, from all your topics · about 13 min")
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
        #expect(model.card?.id == "1A.x2" && model.status == "1 new")
        try pass(model)
        clock.advance(days: 1)
        #expect(facts(try self.study(Self.library(typed: 1, extra: 2))).status == "2 due")
        model.refresh()
        model.set(.added, "1A.x2", false)
        #expect(model.status == "1 due")
    }

    @Test func aStartedCardThatLeavesTheCoreStaysInTheReviews() throws {
        let model = facts(try study(Self.library(typed: 3)))
        try pass(model)
        clock.advance(days: 1)
        let updated = facts(try study(Self.library(typed: 3, demoted: ["t1", "t2"])))
        #expect(updated.status == "1 due, 1 new")
        #expect(updated.scoredRows.first.map { [$0.count, $0.total] } == [0, 1], "only t3 is a core card now")
        func titles(_ id: String) throws -> [String] { updated.listActions(try #require(updated.schedule?.card(id)?.fact)).map(\.title) }
        #expect(try titles("1A.t1") == ["I know this already", "Looks wrong"] && titles("1A.t2") == ["Add to my reviews", "Looks wrong"])
        updated.set(.known, "1A.t1", true)
        #expect(updated.status == "1 new")
        #expect(try titles("1A.t1") == ["Bring back", "Looks wrong"])
        updated.set(.known, "1A.t1", false)
        #expect(updated.status == "1 due, 1 new")
    }

    // MARK: Backup, erasing and failures

    @Test func aBackupCarriesAnswersMarksAndExtraCards() async throws {
        let library = try Self.library(typed: 30, extra: 1)
        let old = try study(library), model = facts(old)
        for _ in 0..<9 { try pass(model) }
        model.text = "my wording"; model.check(); model.claim(); model.next()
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
        #expect(restore.pending?.backup.summary.answers == 9 && restore.pending?.backup.summary.ratings == 1 && restore.pending?.current.answers == 1)
        restore.restore()
        // A screen from before the restore cannot write into the new data.
        stale.text = "zymogen"; stale.check(); stale.mark(.flagged); stale.askForMore()
        #expect(try new.store.facts() == old.store.facts() && !new.saveFailed)
        let restored = facts(new)
        #expect(restored.status == model.status && restored.card == model.card && restored.schedule?.record.marks.count == 3)
        #expect(restored.schedule?.claim(on: "1A.t10") != nil)
    }

    /// A file from the version with the question bank: version 4, made by taking version 5 away.
    @Test func aBackupFromBeforeFactCardsRestores() async throws {
        let library = try Self.library(typed: 5)
        do {
            let old = try study(nil, at: "old", deck: StudyModel.bundledDeck())
            old.logLesson("Cell cycle")
            topicSession(old, .code).answer()
        }
        let file = folder.appending(path: "old.sqlite")
        try edit(file.path(percentEncoded: false), "DROP TABLE fact_reviews; DROP TABLE fact_marks; DELETE FROM grdb_migrations WHERE identifier = 'v5-fact-cards';")
        let study = try study(library, deck: StudyModel.bundledDeck())
        study.recordDrawing("aa.asp.draw", topicID: AminoAcidDeck.topicID, grade: .matched)
        let restore = BackupModel(study: study, folder: folder.appending(path: "work"))
        await restore.open(.success(file))
        restore.restore()
        #expect(restore.notice == nil && study.lessons.count == 1 && study.milestone(.code).known == 1)
        #expect(study.drawingGrades.isEmpty && facts(study).status == "9 new" && !study.saveFailed)
    }

    @Test func backupsCountFactRecordsThatCannotBeRead() throws {
        let study = try study(Self.library(typed: 2)), backup = BackupModel(study: study, folder: folder)
        try pass(facts(study))
        backup.countUnreadable()
        #expect(backup.unreadable == 0)
        try edit(path, "UPDATE fact_reviews SET kind = 'sung'")
        backup.countUnreadable()
        #expect(backup.unreadable == 1)
    }

    @Test func erasingClearsAnswersAndMarks() throws {
        let study = try study(Self.library(typed: 5)), model = facts(study)
        try pass(model)
        model.mark(.known)
        study.eraseEverything()
        try pass(facts(study))
        #expect(try study.store.facts().reviews.count == 1 && study.store.facts().marks.isEmpty)
    }

    @Test func answersThatCannotBeReadSaySoAndComeBackOnRefresh() throws {
        _ = try self.study(Self.library(typed: 2))
        try edit(path, "ALTER TABLE fact_reviews RENAME TO hidden")
        let study = try study(Self.library(typed: 2))
        let model = facts(study)
        #expect(!model.hasCards && model.isUnreadable && !study.saveFailed)
        model.refresh()
        #expect(model.isUnreadable)
        try edit(path, "ALTER TABLE hidden RENAME TO fact_reviews")
        model.refresh()
        #expect(model.hasCards && !model.isUnreadable && model.card != nil)
        try pass(model)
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
        #expect(model.result == .right(spelling: nil))
    }
}
