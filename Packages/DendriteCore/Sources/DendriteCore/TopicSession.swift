/// Recall on one topic, whatever is due. Answers go into the same reviews.
extension CardSchedule {
    /// The kinds of practice a topic has. More than one means it can be mixed.
    public func exercises(topicID: String) -> [RecallExercise] {
        let found = Set(topicCards(topicID).map(\.exercise))
        return RecallExercise.allCases.filter(found.contains)
    }

    /// Every card on a topic that the student has not skipped or hidden. `nil` is every exercise.
    public func topicCards(_ topicID: String, _ exercise: RecallExercise? = nil) -> [RecallCard] {
        cards.cards(topicID: topicID).filter { (exercise == nil || $0.exercise == exercise) && !has(.known, $0.id) && !has(.flagged, $0.id) }
    }

    /// How many cards to offer in one session, the last being all of them, or two lengths of a mix.
    public func sessionLengths(topicID: String, _ exercise: RecallExercise?) -> [Int] {
        let count = topicCards(topicID, exercise).count
        if exercise == nil, exercises(topicID: topicID).count > 1 { return count > 20 ? [10, 20] : count > 10 ? [10, count] : [count] }
        let short = exercise == .find || count <= 10 ? 5 : 10
        return count > short ? [short, count] : [count]
    }

    /// Due cards first, then those never seen with the core ones first, then those seen longest ago. A mix takes turns between
    /// its exercises.
    public func session(topicID: String, _ exercise: RecallExercise?, length: Int, at now: StudyMoment, order: CardOrder? = nil) -> [RecallCard] {
        let order = order ?? cards.order, topic = topicCards(topicID, exercise)
        let offered = Dictionary(queue.pending.filter { $0.isOffered(at: now) && !isHeld($0.cardID, at: now) }.map { ($0.cardID, $0) }) { first, _ in first }
        let due = inOrder(topic.compactMap { offered[$0.id] }, at: now, order).compactMap(card)
        let last = Dictionary(answers.enumerated().map { ($1.cardID, $0) }) { $1 }
        let seen = topic.filter { isSeen($0.id) && offered[$0.id] == nil }.sorted { last[$0.id]! < last[$1.id]! }
        let new = order.sorted(topic.filter { !isSeen($0.id) })
        let chosen = [due, new, seen].flatMap(Self.takingTurns).prefix(max(0, length))
        return Self.apart(Array(chosen))
    }

    private static func takingTurns(_ cards: [RecallCard]) -> [RecallCard] {
        var (used, turns): ([RecallExercise: Int], [(turn: Int, index: Int)]) = ([:], [])
        for (index, card) in cards.enumerated() {
            turns.append((used[card.exercise, default: 0], index))
            used[card.exercise, default: 0] += 1
        }
        return turns.sorted { $0 < $1 }.map { cards[$0.index] }
    }

    /// Keeps the order, except that a card never follows one that gives it away, as far as that is possible.
    public static func apart(_ cards: [RecallCard]) -> [RecallCard] {
        func clash(_ a: RecallCard?, _ b: RecallCard?) -> Bool { a.flatMap { a in b.map { !a.subjects.isDisjoint(with: $0.subjects) } } ?? false }
        var (left, result) = (cards, [RecallCard]())
        /// The steps in order name the enzymes, so with nothing else left to go between, they come last.
        func mustWait(_ card: RecallCard) -> Bool { card.exercise == .order && left.count > 1 && left.allSatisfy { $0 == card || card.givesAway($0) } }
        while let next = left.firstIndex(where: { !clash(result.last, $0) && !mustWait($0) }) { result.append(left.remove(at: next)) }
        for card in left {
            let places = result.indices.reversed().filter { !clash(result[$0], card) && !clash($0 > 0 ? result[$0 - 1] : nil, card) }
            result.insert(card, at: places.first ?? result.endIndex)
        }
        return result
    }
}
