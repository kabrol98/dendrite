import Foundation
import Testing
@testable import DendriteCore

private let correct = FactReview.Response.typed("yes", isRight: true)

/// Amino acids, functional groups and facts in one review.
@Suite struct CardScheduleJoinTests {
    private let cards: RecallCards, groups: FunctionalGroupDeck, aminoAcids: AminoAcidDeck
    private var history: [StudyObservation] = []
    private var record = FactRecord()

    init() throws {
        cards = try loadCards()
        (groups, aminoAcids) = (try #require(cards.groups), try #require(cards.aminoAcids))
    }

    private var schedule: CardSchedule { CardSchedule(cards: cards, record: record, history: StudyHistory(history)) }

    /// Saved in the store the app uses for this kind of card.
    private mutating func answer(_ id: String, _ isRight: Bool, _ at: StudyMoment) {
        let card = cards.card(id)!, number = "\(history.count + record.reviews.count)"
        if card.fact != nil {
            record.reviews.append(FactReview(id: number, cardID: id, response: card.isTyped ? .typed("a", isRight: isRight) : .rated(isRight ? .matched : .missed), moment: at))
        } else if card.isTyped {
            history.append(attempt(number, topic: card.topicID, card: id, isRight ? right : wrong, at))
        } else {
            history.append(StudyObservation(id: number, topicID: card.topicID, source: .practice, occurred: at, body: .drawingSelfGrade(itemID: id, grade: isRight ? .matched : .missed)))
        }
    }

    private func ids(_ count: Int, _ matches: (RecallCard) -> Bool) -> [String] { Array(cards.all.filter(matches).map(\.id).prefix(count)) }

    private func offer(_ at: StudyMoment, extra: ExtraCards? = nil) -> CardSchedule.Offer { schedule.offer(at: at, mcat: nil, practiceExams: [], extra: extra) }

    // MARK: Joining

    /// The three queues the app had before, against the one it has now.
    @Test mutating func joiningMovesNoReview() {
        let facts = ids(40) { $0.fact?.isCore == true }, typed = aminoAcids.cards.map(\.id), drawn = aminoAcids.aminoAcids.map(\.drawingItemID)
        var random: UInt64 = 7
        func roll(_ count: Int) -> Int {
            random = random &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int(random >> 33) % count
        }
        for day in 1...28 {
            // Some days the clock was wrong: an evening's answers carry an earlier time.
            let day = day % 9 == 0 ? day - 2 : day
            for minute in 0..<20 {
                let id = [facts, typed, drawn][roll(3)]
                answer(id[roll(id.count)], roll(5) > 0, noon(day, minute))
            }
        }
        let past = StudyHistory(history)
        let before = [
            ReviewQueue(history: past), ReviewQueue(reviews: past.selfRatings.map(\.review)), ReviewQueue(reviews: record.reviews.map(\.review)),
        ].flatMap(\.pending)
        let after = Dictionary(uniqueKeysWithValues: schedule.pending.map { ($0.cardID, $0) })
        #expect(before.count == after.count && before.count > 90)
        for old in before {
            let new = after[old.cardID]
            #expect(new?.dueDay == old.dueDay && new?.intervalDays == old.intervalDays && new?.followsMiss == old.followsMiss, "\(old.cardID)")
            #expect((new?.cardsUntilRetry == nil) == (old.cardsUntilRetry == nil) && new?.reasonObservationID == old.reasonObservationID)
            for now in [noon(28, 30), noon(31)] { #expect(new?.daysUntilDue(at: now) == old.daysUntilDue(at: now)) }
        }
    }

    @Test mutating func everythingDueIsInOneListAndOneBudget() {
        let acids = ids(20) { $0.topicID == "amino_acids" && $0.exercise == .name }, facts = ids(100) { $0.fact?.isCore == true && $0.isTyped }
        for id in acids + facts { answer(id, true, noon(1)) }
        let offer = offer(noon(2))
        #expect(offer.due.count == 90 && offer.waiting.count == 30 && offer.seconds == 1_800)
        #expect(Set(offer.due + offer.waiting) == Set(acids + facts))
    }

    /// One answer at a time against all of them again, with structures, marks, hidden cards and a clock that was wrong.
    @Test mutating func addingAnAnswerGivesTheSameScheduleAsStartingOver() {
        let facts = ids(25) { $0.fact?.isCore == true } + ids(5) { $0.fact?.isCore == false }, others = ids(12) { $0.isStructure }
        record.marks = [.added: [facts[25]: noon(1)], .flagged: [facts[3]: noon(1)], .known: [facts[4]: noon(1)]]
        var (random, live): (UInt64, CardSchedule) = (3, schedule)
        func roll(_ count: Int) -> Int {
            random = random &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int(random >> 33) % count
        }
        for step in 0..<240 {
            // Every ninth day carries an earlier time, so some answers belong before those to structures.
            let day = 1 + step / 12, now = noon(day % 9 == 0 ? day - 3 : day, step % 12)
            if roll(6) == 0 {
                answer(others[roll(others.count)], roll(5) > 0, now)
                live = schedule
                continue
            }
            let id = facts[roll(facts.count)], isTyped = cards.card(id)!.isTyped
            let response: FactReview.Response = switch roll(8) {
            case 0: isTyped ? .shown : .rated(.partial)
            case 1, 2: isTyped ? .typed("a", isRight: false) : .rated(.missed)
            case 3: isTyped ? .claimed("a") : .rated(.matched)
            default: isTyped ? .typed("a", isRight: true) : .rated(.matched)
            }
            let review = FactReview(id: "f\(step)", cardID: id, response: response, moment: now)
            record.reviews.append(review)
            live.append(review)
            let new = schedule
            #expect(live.answers == new.answers && live.record == new.record && live.pending == new.pending, "\(step)")
            #expect(live.queue.pending == ReviewQueue(reviews: new.answers.map(\.review)).pending && live.scheduled == new.scheduled, "\(step)")
            #expect(live.recentOutcomes(300) == new.recentOutcomes(300) && live.results == new.results, "\(step)")
            let (a, b) = (live.offer(at: now, mcat: nil, practiceExams: []), new.offer(at: now, mcat: nil, practiceExams: []))
            #expect(a == b && live.next(in: a, at: now) == new.next(in: b, at: now), "\(step)")
        }
        let mcat = noon(22).localDay.adding(days: 58)
        #expect(live.forecast(at: noon(22), mcat: mcat, practiceExams: []) == schedule.forecast(at: noon(22), mcat: mcat, practiceExams: []))
    }

    // MARK: New cards

    @Test func aThirdOfNewCardsAreStructures() {
        let offer = offer(noon(1)), structures = offer.new.filter { cards.card($0)!.isStructure }
        #expect(offer.new.count == 10 && structures.count == 3)
        #expect(Set(structures.map { cards.card($0)!.topicID }) == ["amino_acids", "functional_groups"] && structures.allSatisfy { cards.card($0)!.exercise == .name })
        #expect(offer.later + offer.new.count == cards.all.count(where: \.isCore) && offer.available < offer.later)
    }

    @Test mutating func structuresMetTodayCountTowardsTheThird() {
        for group in groups.groups.prefix(3) { answer(group.card.id, true, noon(1)) }
        let offer = offer(noon(1, 9))
        #expect(offer.introduced == 3 && offer.new.count == 7 && !offer.new.contains { cards.card($0)!.isStructure })
    }

    @Test func withoutFactsStructuresFillTheDay() {
        let schedule = CardSchedule(cards: RecallCards(aminoAcids: aminoAcids, groups: groups))
        #expect(schedule.offer(at: noon(1), mcat: nil, practiceExams: []).new.count == 10)
    }

    @Test mutating func aDrawingWaitsForItsNameAndAMoleculeForAllItsGroups() throws {
        let molecule = try #require(groups.molecules.first { $0.parts.count > 1 && cards.card($0.card.id)!.isCore })
        let names = molecule.parts.map { groups.group($0.groupID)!.card.id }, drawing = groups.group(molecule.parts[0].groupID)!.drawingItemID
        let all = ExtraCards(day: noon(1).localDay.description, total: 5_000)
        func isOffered(_ id: String) -> Bool { offer(noon(1, 30), extra: all).new.contains(id) }
        #expect(!isOffered(drawing) && !isOffered(molecule.card.id) && isOffered(names[0]))
        answer(names[0], false, noon(1))
        #expect(!isOffered(drawing), "a miss is not enough")
        answer(names[0], true, noon(1, 1))
        #expect(isOffered(drawing) && !isOffered(molecule.card.id))
        for name in names.dropFirst() { answer(name, true, noon(1, 2)) }
        #expect(isOffered(molecule.card.id))
    }

    @Test mutating func anotherGroupJoinsOnceItIsMet() throws {
        let group = try #require(groups.groups.first { !$0.isCore }), drawing = group.drawingItemID
        #expect(!schedule.isScheduled(cards.card(group.card.id)!))
        answer(drawing, true, noon(1))
        #expect(schedule.isScheduled(cards.card(group.card.id)!) && offer(noon(2)).due == [drawing])
        #expect(schedule.results.core.correct == 0)
    }

    // MARK: Order

    @Test mutating func topicsAreMixedAndAGroupNeverFollowsItself() {
        var (last, topics, now): (RecallCard?, Int, Int) = (nil, 0, 0)
        for group in groups.groups.prefix(8) { answer(group.card.id, true, noon(1)); answer(group.drawingItemID, true, noon(1)) }
        for id in ids(8, { $0.fact?.isCore == true }) { answer(id, true, noon(1)) }
        while let card = schedule.next(in: offer(noon(2, now)), at: noon(2, now)), now < 200 {
            if let last { #expect(card.subjects.isDisjoint(with: last.subjects) || card.subjects.isEmpty, "\(last.id), \(card.id)") }
            topics += last.map { $0.topicID != card.topicID } ?? true ? 1 : 0
            answer(card.id, true, noon(2, now))
            (last, now) = (card, now + 1)
        }
        #expect(now == 24 + 10 && topics >= 24)
    }

    // MARK: A session on one topic

    @Test mutating func aTopicSessionTakesDueThenNewThenTheOldest() throws {
        let names = groups.groups.map(\.card.id)
        for (day, name) in [(1, names[0]), (3, names[1]), (2, names[2])] { answer(name, true, noon(day)) }
        // Due on day 4: the second, answered on day 3, and the others too.
        let session = schedule.session(topicID: "functional_groups", .name, length: 10, at: noon(4)).map(\.id)
        #expect(session == [names[0], names[2], names[1]] + names[3..<10])
        for name in names { answer(name, true, noon(4)) }
        let later = schedule.session(topicID: "functional_groups", .name, length: 5, at: noon(4, 9)).map(\.id)
        #expect(later == Array(names.prefix(5)), "answered longest ago")
    }

    @Test func aMixHasEveryExercise() {
        for (topic, kinds) in [("functional_groups", [RecallExercise.name, .draw, .find]), ("amino_acids", [.name, .code, .draw, .facts])] {
            #expect(schedule.exercises(topicID: topic) == kinds && schedule.sessionLengths(topicID: topic, nil) == [10, 20])
            let session = schedule.session(topicID: topic, nil, length: 10, at: noon(1))
            #expect(session.count == 10 && Set(session.map(\.exercise)) == Set(kinds) && Set(session).count == 10)
            for (card, next) in zip(session, session.dropFirst()) { #expect(card.subjects.isDisjoint(with: next.subjects) || card.subjects.isEmpty) }
        }
        #expect(schedule.sessionLengths(topicID: "functional_groups", .name) == [10, 35] && schedule.sessionLengths(topicID: "functional_groups", .find) == [5, 15])
    }

    @Test mutating func aMissInATopicSessionComesBackAndARightAnswerMovesNothing() {
        let name = groups.groups[0].card.id
        answer(name, true, noon(1)); answer(name, true, noon(2))
        let due = schedule.pending.map(\.dueDay)
        answer(name, true, noon(3))
        #expect(schedule.pending.map(\.dueDay) == due, "not due until day 5")
        #expect(offer(noon(3, 1)).spent == 0, "extra practice takes nothing from the day")
        answer(name, false, noon(4))
        #expect(offer(noon(4, 1)).due == [name] && offer(noon(5)).due == [name])
        answer(name, true, noon(5))
        #expect(offer(noon(5, 1)).spent == 20 && schedule.pending.map(\.dueDay) == [noon(8).localDay], "a due card counts wherever it is answered")
    }
}
