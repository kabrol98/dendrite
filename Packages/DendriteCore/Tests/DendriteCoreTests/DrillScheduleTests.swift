import Foundation
import Testing
@testable import DendriteCore

/// Equations and pathways in the daily review.
@Suite struct DrillScheduleTests {
    private let plain: RecallCards, cards: RecallCards, equations: EquationDeck, pathways: PathwayDeck
    private var record = FactRecord()

    init() throws {
        (plain, equations, pathways) = (try loadCards(), try loadEquations(), try loadPathways())
        cards = RecallCards(library: plain.library, aminoAcids: plain.aminoAcids, groups: plain.groups, equations: equations, pathways: pathways)
    }

    private var schedule: CardSchedule { CardSchedule(cards: cards, record: record) }
    private func offer(_ at: StudyMoment) -> CardSchedule.Offer { schedule.offer(at: at, mcat: nil, practiceExams: []) }

    private mutating func answer(_ id: String, _ isRight: Bool, _ at: StudyMoment) {
        let response: FactReview.Response = cards.card(id)!.isTyped ? .typed("a", isRight: isRight) : .rated(isRight ? .matched : .missed)
        record.reviews.append(FactReview(id: "\(record.reviews.count)", cardID: id, response: response, moment: at))
    }

    @Test func everyDrillHasACard() {
        let drills = cards.all.filter(\.isDrill), counts = Dictionary(grouping: drills, by: \.exercise).mapValues(\.count)
        #expect(counts == [.solve: 79, .equation: 79, .order: 15, .enzyme: 55, .control: 21])
        #expect(Set(cards.all.map(\.id)).count == cards.all.count && drills.allSatisfy { !$0.isCore && !$0.isStructure && $0.fact == nil })
        #expect(cards.cards(topicID: "citric_acid_cycle").contains { $0.id == "path.citric_acid_cycle.fumarase.enzyme" })
        #expect(schedule.exercises(topicID: "citric_acid_cycle") == [.facts, .order, .enzyme, .control])
    }

    /// Adding the decks leaves a student's day as it was.
    @Test func nothingChangesUntilOneIsAnswered() {
        let before = CardSchedule(cards: plain)
        #expect(offer(noon(1)) == before.offer(at: noon(1), mcat: nil, practiceExams: []))
        #expect(schedule.results == before.results && schedule.scheduled == before.scheduled)
        #expect(plain.all.allSatisfy { cards.order.rank($0.id) == plain.order.rank($0.id) })
    }

    @Test(arguments: ["eq.ohm.solve", "eq.ohm.recall", "path.glycolysis.order", "path.glycolysis.hexokinase.enzyme", "path.glycolysis.hexokinase.control"])
    mutating func aMissComesBack(_ id: String) {
        answer(id, false, noon(1))
        #expect(offer(noon(1, 1)).due == [id] && offer(noon(2)).due == [id])
        #expect(offer(noon(1, 1)).introduced == 0, "the plan's new cards stay")
        answer(id, true, noon(2))
        #expect(offer(noon(2, 1)).due.isEmpty && offer(noon(4)).due.isEmpty && offer(noon(5)).due == [id])
        // A fact with the same answers comes back on the same day.
        let fact = cards.all.first { $0.fact?.isCore == true && $0.isTyped == cards.card(id)!.isTyped }!.id
        answer(fact, false, noon(1)); answer(fact, true, noon(2))
        #expect(Set(schedule.pending.map(\.dueDay)) == [noon(5).localDay] && schedule.pending.count == 2)
    }

    @Test mutating func theDayKeepsItsLimit() {
        for equation in equations.equations { answer(equation.cardID(.solve), true, noon(1)) }
        let offer = offer(noon(2))
        #expect(offer.due.count == 20 && offer.waiting.count == 59 && offer.seconds == 1_800 && offer.new.isEmpty)
    }

    @Test mutating func oneCanBeSkippedOrHidden() {
        let ids = ["eq.ohm.solve", "path.glycolysis.order"]
        for id in ids { answer(id, false, noon(1)) }
        record.marks = [.known: [ids[0]: noon(1)], .flagged: [ids[1]: noon(1)]]
        #expect(offer(noon(2)).due.isEmpty && schedule.cards(marked: .known).map(\.id) == [ids[0]])
        #expect(!schedule.topicCards("glucose_pathways").contains { $0.id == ids[1] })
    }

    /// The next problem comes from the stored answers, so a relaunch shows the same one and an answer brings another.
    @Test mutating func theNextQuestionFollowsFromTheAnswers() throws {
        let equation = try #require(equations.equation("eq.ohm")), id = equation.cardID(.solve)
        #expect(schedule.timesAnswered(id) == 0)
        let first = equations.problem(for: equation, number: schedule.timesAnswered(id))
        answer("eq.ohm.recall", true, noon(1))
        #expect(equations.problem(for: equation, number: schedule.timesAnswered(id)) == first)
        answer(id, true, noon(1))
        #expect(schedule.timesAnswered(id) == 1 && equations.problem(for: equation, number: 1) != first)
    }

    /// The steps in order name their enzymes.
    private func givesAway(_ a: RecallCard?, _ b: RecallCard?) -> Bool {
        guard case .pathwayOrder(let pathway) = a?.kind, case .pathwayStep(let question) = b?.kind else { return false }
        return question.form == .enzyme && question.pathwayID == pathway.id
    }

    @Test mutating func anEnzymeNeverFollowsItsPathwayInOrder() throws {
        let order = try #require(cards.card("path.glycolysis.order")), enzymes = cards.all.filter { givesAway(order, $0) }
        #expect(enzymes.count > 2)
        // In the review: both due, with nothing else, or after another topic.
        let others = try ["path.beta_oxidation.order", "eq.ohm.solve"].map { try #require(cards.card($0)) }
        for due in [[order] + enzymes, [others[1], order] + enzymes, [order] + enzymes + others] {
            var (left, last, shown) = (due, nil as RecallCard?, [RecallCard]())
            while let next = CardSchedule.next(among: left, after: last) { left.removeAll { $0 == next }; shown.append(next); last = next }
            #expect(shown.count == due.count && !zip(shown, shown.dropFirst()).contains { givesAway($0, $1) }, "\(shown.map(\.id))")
        }
        // In the real review, a new card goes between when only its enzymes are due.
        for enzyme in enzymes { answer(enzyme.id, true, noon(1)) }
        answer(order.id, true, noon(3))
        let now = noon(3, 1)
        #expect(givesAway(order, schedule.next(in: offer(now), at: now)) == false)
        // In a topic's session, of any length and kind.
        for topic in Set(pathways.pathways.map(\.topicID)) {
            for length in 1...60 {
                let session = CardSchedule(cards: cards).session(topicID: topic, nil, length: length, at: noon(1))
                #expect(!zip(session, session.dropFirst()).contains { givesAway($0, $1) }, "\(topic), \(length)")
            }
        }
    }

    @Test mutating func ratingsStayApartFromTypedAnswers() {
        answer("eq.ohm.recall", true, noon(1)); answer("eq.ohm.solve", true, noon(1))
        #expect(schedule.results.typed == Tally(correct: 1, total: 1) && schedule.results.rated == [.matched: 1] && schedule.results.core.correct == 0)
        #expect(schedule.typedDue(at: noon(2)).isEmpty, "practice exam goals count core cards only")
    }
}
