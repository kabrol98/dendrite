import DendriteCore
import DendriteStoreSQLite
import Foundation
import SQLite3
import Testing
@testable import Dendrite

/// Sessions on one topic and today's review, with the cards that ship.
@MainActor final class RecallSessionTests {
    let clock = StudyClock()
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    private let groupsTopic = FunctionalGroupDeck.topicID

    init() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: folder) }

    /// Opening the same name again is a relaunch.
    private func study(_ name: String = "study", facts: Bool = true) throws -> StudyModel {
        try StudyModel(
            store: SQLiteStudyStore(path: folder.appending(path: name + ".sqlite").path(percentEncoded: false)), deck: StudyModel.bundledDeck(),
            groups: StudyModel.bundledGroups(), factCards: facts ? CardLibrary.bundled(nil) : nil, now: { [clock] in clock.now })
    }
    private func models(_ study: StudyModel) -> ScreenModels { ScreenModels(study: study, account: Harness().app()) }
    /// Opens a session at one molecule.
    private func molecule(_ study: StudyModel, _ id: String) throws -> RecallSession {
        let session = topicSession(study, .find, topicID: groupsTopic)
        for _ in 0..<20 where session.card?.id != id { session.reveal(); session.next() }
        #expect(session.card?.id == id)
        return session
    }

    // MARK: Cards she has just gone over

    /// By topic recall, a retry, a lesson's list and a half-typed card of the daily review.
    @Test func aCardJustGoneOverNeverRaisesTheScore() throws {
        let study = try study(), models = models(study), session = models.session
        session.start(topicID: groupsTopic, .name, length: 5)
        for index in 0..<5 { session.answerAndMoveOn(index > 1) }
        let missed = session.missed
        #expect(session.right == 3 && models.practice.goOver(missed.map(\.id)))
        session.retryMissed()
        #expect(session.reason?.contains("doesn’t count") == true)
        while !session.isOver { session.answerAndMoveOn() }
        #expect(session.right == 3)
        session.close()

        session.start(topicID: groupsTopic, cards: missed)
        session.answerAndMoveOn()
        session.answerAndMoveOn(false)
        // A right answer is extra practice. A wrong one counts.
        #expect(session.isOver && session.done == 2 && session.right == 0 && session.extra == 1 && session.scored == 1 && session.firstMisses == [missed[1]])
        // And it stays that way after a relaunch.
        let again = ScreenModels(study: try self.study(), account: Harness().app()).session
        #expect(again.extra == 1 && again.scored == 1)
    }

    @Test func aHalfTypedCardGoneOverElsewhereDoesNotCount() throws {
        let study = try study(), models = models(study), review = models.review
        review.startReview()
        for _ in 0..<40 where review.card?.fact?.typedItem == nil { review.answerAnything() }
        let card = try #require(review.card), answer = try #require(card.fact?.typedItem?.acceptedAnswers.first), (right, scored) = (review.right, review.scored)
        review.text = "half"
        #expect(models.practice.goOver([card.id]))
        review.refresh()
        #expect(review.card == card && review.text == "half")
        review.text = answer
        review.check()
        #expect(review.result?.isRight == true && review.right == right && review.scored == scored && review.extra == 1)
        // "I was right" can't make up for it either.
        review.next()
    }

    @Test func aMissClaimedAfterGoingOverItDoesNotCount() throws {
        let study = try study(), models = models(study), session = models.session
        let card = try #require(study.cards.all.first { $0.fact?.typedItem != nil && $0.isCore })
        #expect(models.practice.goOver([card.id]))
        session.start(topicID: card.topicID, cards: [card])
        session.text = "surely not this"
        session.check()
        #expect(session.scored == 1)
        session.claim()
        #expect(session.result == .claimed && session.right == 0 && session.scored == 0 && session.extra == 1)
    }

    /// The milestone, the goal and the cards a goal is made from.
    @Test func aCardJustGoneOverEarnsNothingElsewhere() throws {
        let study = try study(), models = models(study), since = clock.now.millisecondsSince1970
        models.session.start(topicID: AminoAcidDeck.topicID, .code, length: 2)
        let ids = models.session.round.cards
        models.session.answerAndMoveOn(false)
        models.session.answerAndMoveOn()
        #expect(study.milestone(.code).known == 1)
        func right() -> Set<String> {
            study.goalState(.init(since: since, items: ids, needed: 2, place: GoalPlace.aminoAcids(.code).rawValue), before: clock.now.localDay.adding(days: 30))?.right ?? []
        }
        #expect(right() == [ids[1]])
        clock.advance(days: 1)
        #expect(models.practice.goOver(ids))
        models.session.start(topicID: AminoAcidDeck.topicID, cards: ids.compactMap(study.cards.card))
        models.session.answerAndMoveOn()
        models.session.answerAndMoveOn()
        #expect(study.milestone(.code) == .init(known: 1, total: study.milestone(.code).total, retained: 0) && right() == [ids[1]])
        // The day after, it counts.
        clock.advance(days: 1)
        models.session.start(topicID: AminoAcidDeck.topicID, cards: ids.compactMap(study.cards.card))
        models.session.answerAndMoveOn()
        #expect(study.milestone(.code).known == 2 && right() == Set(ids))
    }

    // MARK: A session on one topic

    @Test func aSessionEndsWithItsScoreAndItsMisses() throws {
        let study = try study(), session = topicSession(study, .name, topicID: groupsTopic, length: 5)
        #expect(session.total == 5 && session.position == "1 of 5" && session.progressText == "0 of 5 done" && session.title == "Functional groups")
        for index in 0..<5 { session.answerAndMoveOn(index != 1) }
        #expect(session.isOver && !session.isPaused && session.right == 4 && session.done == 5 && session.firstMisses.count == 1)
        let missed = session.missed
        session.retryMissed()
        #expect(session.card == missed.first && session.position == "Trying again")
        session.answerAndMoveOn()
        #expect(session.isOver && session.right == 4 && session.firstMisses == missed && session.retryCount == 0, "a retry leaves the score")
        session.close()
        #expect(!session.isOver && !session.hasAnswers)
    }

    /// "Partly" is still a miss for the score, the retries and the daily review. Only the summary tells them apart.
    @Test func theSummaryCountsPartlyByItself() throws {
        let study = try study(), session = topicSession(study, .draw, topicID: groupsTopic, length: 5)
        for grade in [SelfGrade.matched, .partial, .missed, .partial, .missed] { session.reveal(); session.rate(grade) }
        #expect(session.isOver && session.right == 1 && session.scored == 5 && session.firstMisses.count == 4 && session.partialMisses == 2)
        #expect(session.missesText == "The 2 you missed and the 2 you marked “Partly” will come back in your daily review." && session.retryTitle == "Retry 4 cards")
        #expect(models(try self.study()).session.partialMisses == 2, "after a relaunch")
        session.retryMissed()
        while !session.isOver { session.answerAndMoveOn() }
        #expect(session.partialMisses == 2 && session.right == 1, "a retry changes neither")

        session.start(topicID: groupsTopic, .draw, length: 1)
        session.reveal(); session.rate(.partial)
        #expect(session.missesText == "The one you marked “Partly” will come back in your daily review." && session.retryTitle == "Retry 1 card")
        session.start(topicID: groupsTopic, .draw, length: 1)
        session.reveal(); session.rate(.missed)
        #expect(session.missesText == "The one you missed will come back in your daily review." && session.retryTitle == "Retry 1 missed")
        session.start(topicID: groupsTopic, .draw, length: 1)
        session.reveal(); session.rate(.matched)
        #expect(session.missesText == nil)
    }

    /// Its cards also come up in the daily review, without opening the topic.
    @Test func functionalGroupsAreNotNewOnceOneIsAnswered() throws {
        let study = try study(), catalog = TopicCatalog(study: study, practice: PracticeModel(study: study)), groups = try #require(catalog.topic(groupsTopic))
        #expect(catalog.isNew(groups))
        topicSession(study, .name, topicID: groupsTopic, length: 1).answerAndMoveOn(false)
        #expect(!catalog.isNew(groups) && catalog.recents.isEmpty)
    }

    @Test func aSessionContinuesAfterARelaunchButNotTheNextDay() throws {
        var session = topicSession(try study(), nil, topicID: groupsTopic, length: 10)
        session.answerAndMoveOn()
        if session.card?.isTyped == true { session.text = "half a na" }
        let (card, text) = (session.card, session.text)
        session = models(try study()).session
        #expect(session.card == card && session.text == text && session.isPaused && session.progressText == "1 of 10 done")
        session.refresh()
        #expect(session.card == card)
        clock.advance(days: 1)
        let study = try study()
        session = models(study).session
        #expect(session.card == nil && !session.isPaused)
        #expect(study.schedule?.pending.count == 1, "the answer stays")
    }

    @Test func midnightDoesNotEndASessionOnScreen() throws {
        let session = topicSession(try study(), .name, topicID: groupsTopic, length: 5)
        session.isOpen = true
        session.answerAndMoveOn()
        let card = session.card
        clock.advance(days: 1)
        session.refresh()
        #expect(session.card == card && session.done == 1)
    }

    @Test func stoppingWithoutAnAnswerLeavesNothing() throws {
        let session = topicSession(try study(), .name, topicID: groupsTopic, length: 5)
        session.stop()
        #expect(!session.isOver && session.card == nil)
        session.start(topicID: groupsTopic, .name, length: 5)
        session.answerAndMoveOn(false)
        session.stop()
        #expect(session.isOver && session.done == 1 && session.retryCount == 1)
    }

    /// The end screen promises that what was missed comes back.
    @Test func aMissOnACardOutsideTheReviewsAddsIt() throws {
        let study = try study(), library = try #require(study.factCards)
        let extra = try #require(library.cards.first { !$0.isCore && !$0.wasCore && $0.typedItem != nil })
        let topic = try #require(extra.topicID as String?)
        let card = try #require(study.cards.card(extra.id))
        #expect(study.schedule?.isScheduled(card) == false)
        let session = topicSession(study, .facts, topicID: topic)
        for _ in 0..<60 where session.card != card { session.reveal(); if session.isRevealed { session.rate(.matched) } else { session.next() } }
        session.text = "banana"
        session.check()
        #expect(session.result?.isRight == false && study.schedule?.isScheduled(card) == true)
        session.claim()
        #expect(study.schedule?.isScheduled(card) == false, "“I was right” takes it out again")
        session.actions.first { $0.title == "Undo “I was right”" }?.run()
        #expect(study.schedule?.isScheduled(card) == true)
        clock.advance(days: 1)
        #expect(models(study).plan.offer?.due.contains(card.id) == true)
    }

    /// A typed fact outside the reviews, and a topic session that has reached it.
    private func extraFact(_ study: StudyModel, _ models: ScreenModels) throws -> (RecallCard, RecallSession) {
        let fact = try #require(study.factCards?.cards.first { !$0.isCore && !$0.wasCore && $0.typedItem != nil })
        let card = try #require(study.cards.card(fact.id)), session = models.session
        session.start(topicID: fact.topicID, .facts, length: 100)
        for _ in 0..<100 where session.card != card { session.mark(.known) }
        #expect(session.card == card && study.schedule?.isScheduled(card) == false)
        return (card, session)
    }
    private func miss(_ session: RecallSession) { session.text = "banana"; session.check(); #expect(session.result?.isRight == false) }

    @Test func aRelaunchShowsTheAnswerInsteadOfTakingAnother() throws {
        let study = try study(), (card, session) = try extraFact(study, models(study))
        miss(session)
        let result = session.result, again = try self.study(), next = models(again).session
        #expect(next.card == card && next.result == result && next.isPaused && next.actions.map(\.title) == ["Next", "I was right"])
        next.text = "apple"
        next.check()
        next.reveal()
        #expect(try again.store.facts().reviews.count == 1)
        // It still knows which answer this was, and that it added the card.
        next.text = "banana"
        next.claim()
        #expect(again.schedule?.isScheduled(card) == false)
        #expect(try again.store.facts().reviews.map(\.response) == [.claimed("banana")])
        next.next()
        #expect(next.card != card && next.result == nil)
    }

    @Test func aRelaunchKeepsTheAnswerToAMolecule() throws {
        let session = topicSession(try study(), .find, topicID: groupsTopic)
        session.answer()
        let study = try study(), next = models(study).session
        #expect(next.result == session.result && next.result != nil)
        next.check()
        #expect(study.history.entries.count == 1)
    }

    /// Saved before answers were kept with the session.
    @Test func aSessionSavedEarlierStillOpens() throws {
        let study = try study(), session = topicSession(study, .name, topicID: groupsTopic, length: 5)
        let data = try #require(try study.store.setting("recall.topic"))
        let keys = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any]).keys
        #expect(Set(keys).isDisjoint(with: ["result", "note", "reviewID", "wasAdded"]))
        #expect(models(try self.study()).session.card == session.card)
    }

    @Test func iWasRightChangesTheAnswerOnScreenAndNoLaterOne() throws {
        let study = try study(), (card, session) = try extraFact(study, models(study))
        miss(session)
        // The same card, missed again in the other session.
        let later = FactReview(id: "later", cardID: card.id, response: .typed("pear", isRight: false), moment: clock.now)
        #expect(study.writeFacts({ try study.store.append(later) }, then: { $0.reviews.append(later) }))
        session.claim()
        #expect(session.result == .claimed)
        #expect(try study.store.facts().reviews.map(\.response) == [.claimed("banana"), .typed("pear", isRight: false)])
        #expect(study.schedule?.isScheduled(card) == true, "the later miss still comes back")
        session.next()
        session.undo()
        #expect(try study.store.facts().reviews.map(\.response) == [.typed("banana", isRight: false), .typed("pear", isRight: false)])
        #expect(try study.store.facts() == study.schedule?.record)
    }

    @Test func aMissThatCannotJoinTheReviewsIsNotSaved() throws {
        let study = try study(), (card, session) = try extraFact(study, models(study))
        func run(_ sql: String) {
            var database: OpaquePointer?
            #expect(sqlite3_open(folder.appending(path: "study.sqlite").path(percentEncoded: false), &database) == SQLITE_OK)
            #expect(sqlite3_exec(database, sql, nil, nil, nil) == SQLITE_OK)
            sqlite3_close(database)
        }
        run("CREATE TRIGGER full BEFORE INSERT ON fact_marks BEGIN SELECT RAISE(ABORT, 'full'); END")
        session.text = "banana"
        session.check()
        #expect(study.saveFailed && session.result == nil && !session.hasAnswers)
        #expect(try study.store.facts().reviews.isEmpty)
        run("DROP TRIGGER full")
        miss(session)
        #expect(try study.store.facts().reviews.count == 1 && study.schedule?.isScheduled(card) == true)
    }

    @Test func undoingIWasRightFromBrowseReturnsTheCardToTheReviews() throws {
        let study = try study(), models = models(study), (card, session) = try extraFact(study, models)
        miss(session)
        session.claim()
        #expect(study.schedule?.isScheduled(card) == false)
        let fact = try #require(card.fact)
        try #require(models.plan.listActions(fact).first { $0.title == "Undo “I was right”" }).run()
        #expect(study.schedule?.isScheduled(card) == true && study.schedule?.waitingForRetry(at: study.now()) == [card])
        #expect(try study.store.facts() == study.schedule?.record)
    }

    @Test func aMissSkippedAfterwardsIsNeitherRetriedNorPromised() throws {
        let study = try study(), (_, session) = try extraFact(study, models(study))
        miss(session)
        session.mark(.known)
        #expect(session.firstMisses.isEmpty && session.retryCount == 0 && session.done == 1 && session.right == 0)
        session.undo()
        #expect(session.firstMisses.count == 1 && session.retryCount == 1)
    }

    @Test func aRightAnswerToASecondaryGroupAddsItToTheReviews() throws {
        let study = try study(), group = try #require(study.groups?.groups.first { !$0.isCore })
        study.record(group.item.grade(.answer(group.name), reading: group.name), topicID: groupsTopic)
        clock.advance(days: 1)
        #expect(models(study).plan.offer?.due == [group.card.id])
    }

    // MARK: Groups and molecules

    @Test func aPartialOrUnknownGroupNameAsksAgainAndRecordsNothing() throws {
        let study = try study(), session = topicSession(study, .name, topicID: groupsTopic)
        for text in ["zzzz", "  "] {
            session.text = text
            session.check()
            #expect(session.result == nil && study.history.entries.isEmpty)
        }
        #expect(session.hint == nil || session.hint?.contains("didn’t count") == true)
        session.answer(false)
        #expect(session.result == .wrong(typed: session.text, named: nil) && study.history.entries.count == 1)
    }

    @Test func aMoleculeIsRightOnlyWithEveryGroupAndNoOther() throws {
        let study = try study(), deck = try #require(study.groups)
        let molecule = try #require(deck.molecules.first { $0.parts.count > 1 })
        let session = try self.molecule(study, molecule.card.id)
        let names = molecule.parts.compactMap { deck.group($0.groupID)?.name }
        session.text = names[0]
        session.submitEntry()
        #expect(session.entries == [names[0]] && session.text.isEmpty)
        session.submitEntry()
        guard case .molecule(let answer) = session.result else { Issue.record("no result"); return }
        #expect(!answer.isRight && answer.parts.map(\.isFound) == molecule.parts.indices.map { $0 == 0 } && answer.verdict.hasPrefix("Not quite. You found 1 of \(names.count)."))
        #expect(answer.firstShown == molecule.parts[1].groupID)

        let again = try self.molecule(try self.study("again"), molecule.card.id)
        again.answer()
        guard case .molecule(let right) = again.result else { Issue.record("no result"); return }
        #expect(right.isRight && right.parts.allSatisfy(\.isFound))
    }

    /// A name close to one of the groups always asks again, even beside a full answer.
    @Test func anUnclearNameBesideAFullAnswerAsksAgain() throws {
        let study = try study(), deck = try #require(study.groups)
        let molecule = try #require(deck.molecules.first { !$0.askAgainNames.isEmpty }), session = try self.molecule(study, molecule.card.id)
        let before = study.history.entries.count
        for name in molecule.parts.compactMap({ deck.group($0.groupID)?.name }) + [molecule.askAgainNames[0]] { session.text = name; session.submitEntry() }
        session.check()
        #expect(session.result == nil && session.hint?.contains("didn’t count") == true && !session.unclear.isEmpty && study.history.entries.count == before)
        session.removeEntry(try #require(session.unclear.first))
        #expect(session.hint == nil)
        session.check()
        #expect(session.result?.isRight == true && study.history.entries.count == before + 1)
    }

    @Test func aShownMoleculeCountsAsAMiss() throws {
        let study = try study(), session = topicSession(study, .find, topicID: groupsTopic)
        session.reveal()
        #expect(session.result?.isRight == false && session.firstMisses.count == 1 && study.schedule?.waitingForRetry(at: study.now()).count == 1)
    }

    @Test func stoppingTheReviewOffersOnlyItsOwnMisses() throws {
        let study = try study(), models = models(study)
        models.session.start(topicID: groupsTopic, .name, length: 5)
        models.session.answerAndMoveOn(false)
        for _ in 0..<2 { models.session.answerAndMoveOn() }
        models.session.stop()
        let review = models.daily.session
        review.reveal()
        if review.isRevealed { review.rate(.missed) } else { review.next() }
        let missed = review.missed
        review.stop()
        #expect(models.plan.retries.count == 2 && review.retryCount == 1)
        review.retryMissed()
        #expect(review.card == missed.first)
    }

    // MARK: One source for the counts

    @Test func everyScreenCountsTheSameCards() throws {
        let study = try study(), models = models(study), review = models.daily.session
        models.exams.add("Trial", on: clock.now.localDay.adding(days: 40))
        for _ in 0..<12 where review.card != nil {
            if review.card?.fact == nil { review.answerAndMoveOn() } else { review.reveal(); if review.isRevealed { review.rate(.matched) } else { review.next() } }
        }
        clock.advance(days: 1)
        models.review.refresh()
        let schedule = try #require(study.schedule), offer = try #require(models.plan.offer)
        #expect(offer.due.count >= 5 && Set(offer.due.compactMap { study.cards.card($0)?.topicID }).count > 1)
        let coming = study.upcomingReviews(expected: models.plan.reviewDays)
        #expect(coming.first?.daysAway == 0 && coming.first?.count == offer.due.count)
        #expect(coming.map(\.count).reduce(0, +) == schedule.pending.count)
        #expect(models.plan.today(isStarted: false).line.hasPrefix("\(offer.due.count) due"))
        #expect(models.review.total == offer.count && models.plan.scoredRows[0].count == schedule.results.core.correct)
        #expect(models.plan.scoredRows[0].total == study.cards.all.count(where: \.isCore))
    }

    @Test func aTopicSessionTakesItsCardsOffTheReview() throws {
        let study = try study(), models = models(study)
        models.session.start(topicID: groupsTopic, .name, length: 5)
        try repeatWhile({ models.session.card != nil }) { models.session.answerAndMoveOn() }
        models.session.close()
        clock.advance(days: 1)
        models.plan.refresh()
        #expect(models.plan.offer?.due.count == 5)
        models.session.start(topicID: groupsTopic, .name, length: 5)
        let due = models.plan.offer?.due ?? []
        #expect(Set(models.session.round.cards) == Set(due), "due cards come first")
        try repeatWhile({ models.session.card != nil }) { models.session.answerAndMoveOn() }
        #expect(models.plan.offer?.due.isEmpty == true && study.schedule?.pending.allSatisfy { $0.intervalDays == 3 } == true)
    }

    // MARK: Data from version 0.1.3

    /// Rows as the apps before this one wrote them. Version 0.1.3 had no tables for facts or exam mistakes, and later builds did.
    /// Joining the queues must move nothing, whether the file is opened or restored as a backup.
    @Test(arguments: [false, true], [false, true]) func earlierDataKeepsItsDatesAndRecords(hasFacts: Bool, isRestored: Bool) async throws {
        let store = try SQLiteStudyStore(path: folder.appending(path: "old.sqlite").path(percentEncoded: false)), deck = try StudyModel.bundledDeck()
        let facts = try #require(CardLibrary.bundled(nil)).cards.filter { $0.isCore && $0.typedItem != nil }.prefix(hasFacts ? 12 : 0)
        try store.saveCurriculum(Curriculum(
            topics: StudyModel.startingCurriculum.topics.filter { $0.id != groupsTopic } + [Topic(id: "user.1", aliases: ["Cell cycle"])],
            edges: StudyModel.startingCurriculum.edges + [TopicEdge(from: "user.1", predicate: "uses", to: "translation")]))
        try store.saveCards(deck.cards)
        func at(_ day: Int, _ minute: Int) -> StudyMoment { StudyMoment(clock.date - Double(day) * 86_400 + Double(minute) * 60, in: clock.zone) }
        for day in [9, 8, 5, 1] {
            for (index, question) in deck.questions[.structure]!.prefix(8).enumerated() where (index + day) % 3 > 0 {
                let attempt = question.item.grade(index == 4 ? .reveal : .answer(index == day % 8 ? "glycine" : question.item.acceptedAnswers[0]))
                try store.append([StudyObservation(id: "t\(day).\(index)", topicID: AminoAcidDeck.topicID, source: .practice, occurred: at(day, index), body: .attempt(attempt))])
            }
            for (index, acid) in deck.aminoAcids.prefix(6).enumerated() where (index + day) % 2 == 0 {
                try store.append([StudyObservation(
                    id: "d\(day).\(index)", topicID: AminoAcidDeck.topicID, source: .practice, occurred: at(day, 20 + index),
                    body: .drawingSelfGrade(itemID: acid.drawingItemID, grade: SelfGrade.allCases[(index + day) % 3]))])
            }
            for (index, card) in facts.enumerated() where (index + day) % 4 > 0 {
                try store.append(FactReview(id: "f\(day).\(index)", cardID: card.id, response: .typed("x", isRight: index % 5 > 0), moment: at(day, 40 + index)))
            }
        }
        if hasFacts { try store.setMark(.known, facts[11].id, clock.now) }
        for (key, value) in ["draw.round": #"["aa.asp.draw"]"#, "draw.extra": #"["aa.asn.draw"]"#, "ink.draw.aa.asp": #""AQID""#] { try store.saveSetting(key, Data(value.utf8)) }

        let before = try (store.snapshot(), store.facts())
        // Each queue on its own, as they were.
        let (typed, drawn) = (before.0.observations.filter { $0.id.hasPrefix("t") }, before.0.observations.filter { $0.id.hasPrefix("d") })
        let old = [CardSchedule(cards: RecallCards(aminoAcids: deck), history: StudyHistory(typed)), CardSchedule(cards: RecallCards(aminoAcids: deck), history: StudyHistory(drawn)),
                   CardSchedule(cards: RecallCards(library: CardLibrary.bundled(nil)), record: before.1)].flatMap(\.pending)
        let path = folder.appending(path: "old.sqlite")
        if !hasFacts {
            var database: OpaquePointer?
            let sql = """
            DROP TABLE fact_reviews; DROP TABLE fact_marks; DROP TABLE mistake_entries; DROP TABLE mistake_exams;
            DROP TABLE passage_sessions; DROP TABLE passage_uses; DROP TABLE passage_flags; DROP TABLE passage_marks;
            DELETE FROM grdb_migrations WHERE substr(identifier, 1, 3) NOT IN ('v1-', 'v2-', 'v3-', 'v4-');
            """
            #expect(sqlite3_open(path.path(percentEncoded: false), &database) == SQLITE_OK && sqlite3_exec(database, sql, nil, nil, nil) == SQLITE_OK)
            sqlite3_close(database)
        }
        let study = try study(isRestored ? "new" : "old")
        if isRestored {
            topicSession(study, .name, topicID: groupsTopic).answer()
            let restore = BackupModel(study: study, folder: folder.appending(path: "work"))
            let copy = folder.appending(path: "copy")
            try store.writeBackup(to: copy)
            await restore.open(.success(copy))
            restore.restore()
            #expect(restore.notice == nil && study.generation > 0)
        }
        let new = Dictionary(uniqueKeysWithValues: try #require(study.schedule).pending.map { ($0.cardID, $0) })
        #expect(old.count == new.count && old.count > (hasFacts ? 20 : 12))
        for review in old { #expect(new[review.cardID]?.dueDay == review.dueDay && new[review.cardID]?.intervalDays == review.intervalDays, "\(review.cardID)") }
        let after = try (study.store.snapshot(), study.store.facts())
        #expect(after.0.observations == before.0.observations && after.1.reviews == before.1.reviews && after.1.marks == before.1.marks)
        #expect(Set(after.0.curriculum.topics.map(\.id)).subtracting(before.0.curriculum.topics.map(\.id)) == [groupsTopic] && after.0.curriculum.edges == before.0.curriculum.edges)
        #expect(models(study).plan.offer?.due.isEmpty == false && !study.saveFailed)
        #expect(study.load("ink.draw.aa.asp") == Data([1, 2, 3]))
    }
}

/// What the topic pages show and send.
@MainActor struct TopicPageTests {
    let clock = StudyClock()
    let service = FakeTutor()

    private func study() throws -> StudyModel {
        try StudyModel(
            store: InMemoryStudyStore(), deck: StudyModel.bundledDeck(), groups: StudyModel.bundledGroups(), starter: .bundled(), factCards: CardLibrary.bundled(nil),
            now: { [clock] in clock.now })
    }

    // MARK: The tutor

    /// Exactly what the line under the text field lists, and nothing from the study history.
    @Test func aTopicChatSendsOnlyWhatItSays() async throws {
        let study = try study()
        study.logLesson("SECRET lesson")
        study.update { $0.rename("Ivy"); $0.style = .coach; $0.examDay = "2027-03-20" }
        topicSession(study, .code).answer(false)
        let chat = TopicChat(topicID: "enzymes", topic: "How enzymes work", study: study, service: service)
        chat.draft = "What is Km?"
        chat.send()
        await chat.task?.value
        chat.screenshot = Data([9])
        chat.draft = "And this?"
        chat.send()
        await chat.task?.value
        let prompt = try #require(service.prompts.last)
        #expect(prompt.turns == [.init(isStudent: true, text: "What is Km?"), .init(isStudent: false, text: "Ribosomes read mRNA."), .init(isStudent: true, text: "And this?")])
        #expect(prompt.jpeg == Data([9]))
        // The same words for another student with the same tutor, whatever they have done.
        let other = try self.study()
        other.update { $0.rename("Ivy"); $0.style = .coach }
        #expect(prompt.instructions == TopicChat(topicID: "enzymes", topic: "How enzymes work", study: other, service: service).instructions)
        #expect(["How enzymes work", "Ivy", study.preferences.style.modifier].allSatisfy { prompt.instructions.contains($0) })
        #expect(!chat.usesHistory && chat.disclosure == "Sending shares the topic’s name, this conversation, your tutor’s name and style, and any screenshot you attach with OpenAI. It uses your ChatGPT plan.")
    }

    @Test func everyTopicHasItsOwnSavedChat() async throws {
        let study = try study()
        let enzymes = TopicChat(topicID: "enzymes", topic: "Enzymes", study: study, service: service)
        enzymes.draft = "Hello"
        enzymes.send()
        await enzymes.task?.value
        #expect(TopicChat(topicID: "enzymes", topic: "Enzymes", study: study, service: service).messages.count == 2)
        #expect(TopicChat(topicID: "optics", topic: "Optics", study: study, service: service).messages.isEmpty)
        enzymes.clear()
        #expect(enzymes.messages.isEmpty && TopicChat(topicID: "enzymes", topic: "Enzymes", study: study, service: service).messages.isEmpty)
    }

    @Test func aReplyAfterClearingIsDropped() async throws {
        let study = try study(), chat = TopicChat(topicID: "enzymes", topic: "Enzymes", study: study, service: service)
        service.whileReplying = { chat.clear() }
        chat.draft = "Hello"
        chat.send()
        await chat.task?.value
        #expect(chat.messages.isEmpty && chat.draft.isEmpty && !chat.isReplying)
        #expect(try study.store.messages(in: "topic.enzymes").isEmpty)
    }

    /// A screenshot can take a while to load, as from iCloud. One she no longer wants must not come back, or be sent.
    @Test func aScreenshotStillLoadingIsDroppedOnceItIsNotWanted() async throws {
        let study = try study(), chat = TopicChat(topicID: "enzymes", topic: "Enzymes", study: study, service: service)
        let lesson = TutorModel(study: study, service: service), (old, new) = (Data([1]), Data([2]))
        #expect(await chat.attach { old } && chat.screenshot == old)
        #expect(await chat.attach { chat.clear(); return new } && chat.screenshot == nil, "cleared")
        #expect(await lesson.attach { lesson.startAgain(); return new } && lesson.screenshot == nil, "started again")
        chat.screenshot = old
        #expect(await chat.attach { chat.screenshot = nil; return new } && chat.screenshot == nil, "removed")
        #expect(await chat.attach { _ = await chat.attach { new }; return old } && chat.screenshot == new, "replaced")
        chat.screenshot = nil
        #expect(await !chat.attach { nil }, "not readable")
        // A reply to a question without one leaves an image that is still loading alone.
        let isRead = await chat.attach { chat.draft = "Hello"; chat.send(); await chat.task?.value; return new }
        #expect(isRead && chat.screenshot == new && service.prompts.last?.jpeg == nil)
        #expect(await chat.attach { study.eraseEverything(); return old } && chat.screenshot == new, "erased")
    }

    @Test func theOlderLessonsStayOnTheirTopic() {
        #expect(TopicLessons.on("enzymes").isEmpty)
        for lesson in Lesson.allCases { #expect(TopicLessons.on(lesson.topicID).contains(lesson)) }
    }

    // MARK: Finding a topic

    @Test func searchFindsTopicsByWhatIsInThem() throws {
        let catalog = try catalog(study())
        for (text, topic) in [("ester", groupsID), ("aspirin", groupsID), ("lysine", AminoAcidDeck.topicID), ("Functional", groupsID)] {
            #expect(catalog.search(text).contains { $0.id == topic }, "\(text)")
        }
        #expect(catalog.search("aspirin").first { $0.id == groupsID }?.reason == "Includes aspirin")
        #expect(catalog.search("functional groups").first?.id == groupsID && catalog.search("functional groups").first?.reason == nil)
        #expect(!catalog.search("Krebs").isEmpty && catalog.search("zzzz").isEmpty && catalog.search("  ").isEmpty)
        #expect(catalog.topics.count == 140 && Subject.allCases.map { catalog.topics(in: $0).count }.reduce(0, +) == 140)
    }
    private var groupsID: String { FunctionalGroupDeck.topicID }
    private func catalog(_ study: StudyModel) -> TopicCatalog { TopicCatalog(study: study, practice: PracticeModel(study: study)) }

    @Test func searchNamesTheFirstNarrowerTopicThatMatches() throws {
        let study = try study(), catalog = catalog(study), syllabus = try #require(study.factCards?.syllabus)
        var reasons = 0
        for text in ["a", "ion", "cell", "DNA"] {
            for found in catalog.search(text) where found.topic.name.localizedCaseInsensitiveContains(text) == false && ![groupsID, AminoAcidDeck.topicID].contains(found.id) {
                let narrower = syllabus.topics.first { $0.parentID != nil && syllabus.broadTopic(of: $0.id)?.id == found.id && $0.name.localizedCaseInsensitiveContains(text) }
                #expect(found.reason == narrower.map { "Includes \($0.name.lowercasedFirst)" }, "\(text): \(found.topic.name)")
                reasons += found.reason == nil ? 0 : 1
            }
        }
        #expect(reasons > 10)
    }

    @Test func tutorListsCountTheQuestionsThereAreNow() throws {
        let study = try study(), practice = PracticeModel(study: study), catalog = TopicCatalog(study: study, practice: practice)
        let (topic, count) = try #require(practice.bank.counts.first { $0.value > 1 })
        #expect(catalog.tutorDetail(topic).hasPrefix(TopicCatalog.items(count, "question")))
        let question = try #require(practice.bank.questions.first { $0.topicID == topic })
        practice.hide(question.id)
        #expect(catalog.tutorDetail(topic).hasPrefix(TopicCatalog.items(count - 1, "question")))
        practice.bank.questions.filter { $0.topicID == topic }.map(\.id).forEach(practice.hide)
        #expect(!catalog.tutorDetail(topic).contains("question"))
    }

    @Test func recentTopicsAreRememberedLatestFirst() throws {
        let study = try study(), catalog = catalog(study), groups = try #require(catalog.topic(groupsID))
        #expect(catalog.suggested(2).map(\.id) == [groupsID, AminoAcidDeck.topicID] && catalog.isNew(groups))
        ["enzymes", groupsID, "enzymes", "unknown"].forEach(catalog.opened)
        #expect(self.catalog(study).recent(5).map(\.id) == ["enzymes", groupsID])
        #expect(!catalog.isNew(groups) && catalog.suggested(3, except: "enzymes").first?.id == groupsID)
    }

    // MARK: Getting around

    @Test func backReturnsToWhereItWasOpened() {
        let navigation = Navigation()
        navigation.destination = .recall
        navigation.recallSearch = "ester"
        navigation.openTopic(groupsID)
        navigation.openSession(groupsID)
        #expect(navigation.screen == .session)
        navigation.back()
        #expect(navigation.screen == .topic(groupsID))
        navigation.back()
        #expect(navigation.screen == nil && navigation.recallSearch == "ester" && navigation.destination == .recall)
        // From Today, the session ends on its topic's page, and then Today.
        navigation.destination = .today
        navigation.openSession("enzymes")
        navigation.back()
        #expect(navigation.screen == .topic("enzymes"))
        navigation.back()
        #expect(navigation.destination == .today && navigation.screen == nil)
        navigation.openTopic("enzymes")
        navigation.askTutor(about: "enzymes")
        navigation.back()
        #expect(navigation.destination == .tutor && navigation.screen == nil && navigation.backTitle == "Tutor")
    }

    // MARK: Drawings

    @Test func bondsAndLabelsAreDrawnForTheirKindAndSize() {
        #expect([1, 2, 3].map { MoleculeCanvas.lines(order: $0).count } == [1, 2, 3])
        #expect(MoleculeCanvas.lines(order: 3).reduce(0, +) == 0 && MoleculeCanvas.lines(order: 2).reduce(0, +) == 0, "centered")
        #expect(abs(MoleculeCanvas.textSize(bond: 46) - 18.4) < 0.01 && MoleculeCanvas.textSize(bond: 24) == MoleculeCanvas.minimumText)
    }

    /// Every drawing fits the card at the iPad's narrowest, with labels that don't run into each other.
    @Test func theLargestMoleculeKeepsReadableLabels() throws {
        let deck = try StudyModel.bundledGroups()
        for molecule in deck.molecules {
            let xs = molecule.structure.atoms.map(\.x), width = xs.max()! - xs.min()! + 1.9
            #expect(MoleculeCanvas.textSize(bond: min(46, 620 / width)) >= 12, "\(molecule.name)")
        }
    }
}

@MainActor private extension RecallSession {
    /// Gets past any card.
    func answerAnything() {
        reveal()
        if isRevealed { rate(.matched) } else { next() }
    }
}
