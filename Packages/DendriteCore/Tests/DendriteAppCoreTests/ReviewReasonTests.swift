import DendriteCore
import Foundation
import Testing
@testable import DendriteAppCore

/// The words that say why a card is showing.
@MainActor struct ReviewReasonTests {
    let clock = StudyClock()
    let store = InMemoryStudyStore()

    private func study() throws -> StudyModel {
        try StudyModel(store: store, deck: StudyModel.bundledDeck(), now: { [clock] in clock.now })
    }
    /// Answers the card at the front right on its due day, `times` times.
    private func pass(_ study: StudyModel, _ card: AminoAcidDeck.Question, response: AttemptResponse = .answered(optionID: "x", isCorrect: true, assistance: .none)) {
        study.record(Attempt(itemID: card.item.id, cardID: card.id, skill: card.item.skill, format: "typed", response: response), topicID: card.card.topicID)
    }

    @Test func aNewCardThenAMissThenItsCheck() throws {
        let study = try study()
        let recall = topicSession(study, .name)
        let first = try #require(recall.card)
        #expect(recall.reason == "This card is new.")
        recall.answer(false)
        #expect(recall.reason == "This card is new.", "answering does not rewrite the reason")
        #expect(study.reason(first.id) == "You missed this earlier today, so here’s another try.")
        #expect(study.upcoming.map(\.reasons) == [["You missed 1 earlier today. It comes back after a few other cards."]])

        for _ in 0..<3 { recall.next(); recall.answer() }
        recall.stop()
        recall.retryMissed()
        #expect(recall.card == first && recall.reason == "You missed this earlier today, so here’s another try.")
        recall.answer()
        clock.advance(days: 1)
        #expect(study.reason(first.id) == "You missed this yesterday, so it’s back for a check.")
        clock.advance(days: 2)
        #expect(study.reason(first.id) == "You missed this 3 days ago, so it’s back for a check.")
    }

    @Test(arguments: [
        (AttemptResponse.revealed, "You looked at the answer yesterday, so it’s back for a check."),
        (.skipped, "You skipped this yesterday, so it’s back for a check."),
        (.answered(optionID: "x", isCorrect: true, assistance: .hint), "You needed help with this yesterday, so it’s back for a check."),
    ])
    func aMissThatWasNotAWrongAnswerIsNamedForWhatItWas(_ response: AttemptResponse, _ sentence: String) throws {
        let study = try study()
        let card = study.deck.questions[.code]![0]
        pass(study, card, response: response)
        clock.advance(days: 1)
        #expect(study.reason(card.id) == sentence)
    }

    @Test func aRoutineReviewCountsFromTheAnswerThatStartedTheWait() throws {
        let study = try study()
        let card = study.deck.questions[.code]![0]
        pass(study, card)
        #expect(study.reason(card.id) == "Extra practice. This isn’t due until tomorrow.")
        clock.advance(days: 1)
        #expect(study.reason(card.id) == "You got this right yesterday without help, so it’s due for a check.")
        pass(study, card)
        clock.advance(days: 1)
        #expect(study.reason(card.id) == "Extra practice. This isn’t due until January 3.")
        // Extra practice moves neither the due day nor the day the wait is counted from.
        pass(study, card)
        clock.advance(days: 2)
        #expect(study.reason(card.id) == "You got this right 3 days ago without help, so it’s due for a check.")
    }

    @Test func aClockMovedBackSaysSo() throws {
        let study = try study()
        let card = study.deck.questions[.code]![0]
        pass(study, card, response: .revealed)
        clock.advance(days: -40)
        #expect(study.reason(card.id) == "The iPad’s date has moved back since you answered this, so it’s ready now.")
        #expect(study.upcoming.map(\.reasons) == [["The iPad’s date has moved back since you answered 1, so it’s ready now."]])
        // The miss now carries a date still to come, so no day is claimed.
        pass(study, card)
        clock.advance(days: 1)
        #expect(study.reason(card.id) == "You looked at the answer earlier, so it’s back for a check.")
    }

    @Test func practicingEverythingEarlySaysItIsExtra() throws {
        let study = try study()
        let recall = topicSession(study, .code)
        while recall.card != nil { recall.answerAndMoveOn() }
        recall.start(topicID: AminoAcidDeck.topicID, .code, length: 40)
        recall.isOpen = true
        #expect(recall.reason == "Extra practice. This isn’t due until tomorrow.")
        // Left open overnight, the card has become due.
        clock.advance(days: 1)
        recall.refresh()
        #expect(recall.reason == "You got this right yesterday without help, so it’s due for a check.")
    }

    @Test func aReasonNeverNamesTheCard() throws {
        let study = try study()
        for exercise in [AminoAcidDeck.Exercise.structure, .code] {
            for (index, card) in study.deck.questions[exercise]!.enumerated() {
                pass(study, card, response: index.isMultiple(of: 2) ? .revealed : .answered(optionID: card.item.acceptedAnswers[0], isCorrect: true, assistance: .none))
            }
        }
        for _ in 0..<2 {
            let words = study.deck.questions.values.joined().map { study.reason($0.id) } + study.upcoming.flatMap(\.reasons)
            for aminoAcid in study.deck.aminoAcids {
                #expect(!words.contains { text in aminoAcid.names.contains { text.localizedCaseInsensitiveContains($0) } || text.contains(aminoAcid.code3) })
            }
            #expect(Set(words).count <= 4, "the same reason reads the same on every card")
            clock.advance(days: 1)
        }
    }

    @Test func upcomingReviewsAreGroupedByDayAndReason() throws {
        let study = try study()
        let cards = study.deck.questions[.code]!
        for card in cards.prefix(5) { pass(study, card) }
        pass(study, cards[5], response: .answered(optionID: "x", isCorrect: false, assistance: .none))
        for card in cards[6..<10] { pass(study, card) }
        // A right retry leaves only tomorrow's check.
        pass(study, cards[5])
        #expect(study.upcoming.map(\.title) == ["Tomorrow"])
        #expect(study.upcoming[0].reasons == [
            "You got 9 right earlier today without help. The next check is 1 day later.",
            "You missed 1 earlier today, so it will be back for a check.",
        ])
        clock.advance(days: 1)
        for card in cards.prefix(4) { pass(study, card) }
        #expect(study.upcoming.map(\.title) == ["Today", "January 3"] && study.upcoming.map(\.count) == [6, 4])
        #expect(study.upcoming[0].reasons.last == "You missed 1 yesterday, so it’s back for a check.")
    }
}
