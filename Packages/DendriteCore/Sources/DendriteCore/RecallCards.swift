/// A kind of recall practice. The raw values are saved with an unfinished session, so never change one.
public enum RecallExercise: String, CaseIterable, Codable, Hashable, Sendable {
    /// See a structure, type its name.
    case name
    /// A one-letter code to a name, and back.
    case code
    /// See a name, draw the structure.
    case draw
    /// See a molecule, name its groups.
    case find
    case facts
}

/// One card of any kind: a fact, or a question about an amino acid or a functional group.
public struct RecallCard: Identifiable, Sendable {
    /// Boxed, since a day's cards are looked up thousands of times.
    public indirect enum Kind: Sendable {
        case fact(FactCard)
        case aminoAcid(AminoAcidDeck.Question)
        case sideChain(AminoAcidDeck.AminoAcid)
        case group(FunctionalGroupDeck.Group)
        case groupDrawing(FunctionalGroupDeck.Group)
        case molecule(FunctionalGroupDeck.Molecule)
    }

    /// The ID its answers are stored under.
    public let id: String
    public let topicID: String
    public let kind: Kind
    public let exercise: RecallExercise
    /// Comes up on its own.
    public let isCore: Bool
    /// Cards to get right once before the daily review offers this one.
    let prerequisites: [String]
    /// The amino acid or groups it is about. Two cards about the same one give each other away.
    let subjects: Set<String>

    public var fact: FactCard? { if case .fact(let card) = kind { card } else { nil } }
    /// An amino acid or functional group card. Its answers are in the study history, and it can't be skipped or hidden.
    public var isStructure: Bool { fact == nil }
    /// Graded. The student rates the others.
    public var isTyped: Bool {
        switch kind {
        case .fact(let card): card.typedItem != nil
        case .aminoAcid, .group, .molecule: true
        case .sideChain, .groupDrawing: false
        }
    }
    /// A rough time, not measured.
    func seconds(isNew: Bool) -> Int { (isTyped && exercise != .find ? 20 : 40) + (isNew ? 20 : 0) }
}

extension RecallCard: Hashable {
    /// The cards ship with the app, so the ID says it all.
    public static func == (a: RecallCard, b: RecallCard) -> Bool { a.id == b.id }
    public func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

/// Every card the student can recall.
public struct RecallCards: Sendable {
    /// `nil` when no fact file could be read.
    public let library: CardLibrary?
    public let aminoAcids: AminoAcidDeck?
    public let groups: FunctionalGroupDeck?
    public let all: [RecallCard]
    /// The order to learn cards in before any lesson is logged.
    public let order: CardOrder
    private let byID: [String: RecallCard]
    private let structures: [String: [RecallCard]]

    public init(library: CardLibrary? = nil, aminoAcids: AminoAcidDeck? = nil, groups: FunctionalGroupDeck? = nil) {
        (self.library, self.aminoAcids, self.groups) = (library, aminoAcids, groups)
        let facts = (library?.cards ?? []).map {
            RecallCard(id: $0.id, topicID: $0.topicID, kind: .fact($0), exercise: .facts, isCore: $0.isCore, prerequisites: [], subjects: [])
        }
        let structures = Self.alternating(aminoAcids.map(Self.cards) ?? [], groups.map(Self.cards) ?? [])
        all = facts + structures
        order = CardOrder(all, library: library)
        byID = Dictionary(all.map { ($0.id, $0) }) { first, _ in first }
        self.structures = Dictionary(grouping: structures, by: \.topicID)
    }

    public func card(_ id: String) -> RecallCard? { byID[id] }

    /// Cards on a topic and the narrower ones under it.
    public func cards(topicID: String) -> [RecallCard] {
        (structures[topicID] ?? []) + (library?.cards(topicID: topicID) ?? []).compactMap { byID[$0.id] }
    }

    /// A name first, then the same structure's other cards a few places later.
    private static func staggered(_ cards: [(place: Int, card: RecallCard)]) -> [RecallCard] {
        cards.enumerated().sorted { ($0.element.place, $0.offset) < ($1.element.place, $1.offset) }.map(\.element.card)
    }

    private static func cards(_ deck: AminoAcidDeck) -> [RecallCard] {
        let places = Dictionary(uniqueKeysWithValues: deck.aminoAcids.enumerated().map { ($1.id, $0) })
        func name(_ id: String) -> String { id + ".structure_to_name" }
        let questions = [AminoAcidDeck.Exercise.structure, .code].flatMap { exercise in
            (deck.questions[exercise] ?? []).map { question in
                let wait = exercise == .structure ? 0 : question.asksForCode ? 9 : 6
                return (places[question.aminoAcidID]! + wait, RecallCard(
                    id: question.id, topicID: AminoAcidDeck.topicID, kind: .aminoAcid(question), exercise: exercise == .structure ? .name : .code,
                    isCore: true, prerequisites: [], subjects: [question.aminoAcidID]))
            }
        }
        let drawings = deck.aminoAcids.map { acid in
            (places[acid.id]! + 3, RecallCard(
                id: acid.drawingItemID, topicID: AminoAcidDeck.topicID, kind: .sideChain(acid), exercise: .draw, isCore: true,
                prerequisites: [name(acid.id)], subjects: [acid.id]))
        }
        return staggered(questions + drawings)
    }

    private static func cards(_ deck: FunctionalGroupDeck) -> [RecallCard] {
        let places = Dictionary(uniqueKeysWithValues: deck.groups.enumerated().map { ($1.id, $0) })
        let cardIDs = Dictionary(uniqueKeysWithValues: deck.groups.map { ($0.id, $0.card.id) })
        let core = Set(deck.groups.filter(\.isCore).map(\.id))
        func card(_ id: String, _ kind: RecallCard.Kind, _ exercise: RecallExercise, _ groups: [String], after: [String]) -> RecallCard {
            RecallCard(
                id: id, topicID: FunctionalGroupDeck.topicID, kind: kind, exercise: exercise, isCore: core.isSuperset(of: groups),
                prerequisites: after, subjects: Set(groups))
        }
        let groups = deck.groups.flatMap { group in
            let place = places[group.id]!
            return [
                (place, card(group.card.id, .group(group), .name, [group.id], after: [])),
                (place + 3, card(group.drawingItemID, .groupDrawing(group), .draw, [group.id], after: [group.card.id])),
            ]
        }
        let molecules = deck.molecules.map { molecule in
            let parts = molecule.parts.map(\.groupID)
            return (parts.map { places[$0]! }.max()! + 2, card(molecule.card.id, .molecule(molecule), .find, parts, after: parts.map { cardIDs[$0]! }))
        }
        return staggered(groups + molecules)
    }

    private static func alternating(_ a: [RecallCard], _ b: [RecallCard]) -> [RecallCard] {
        (0..<max(a.count, b.count)).flatMap { index in [a, b].compactMap { $0.indices.contains(index) ? $0[index] : nil } }
    }
}

/// Which new cards come first. Topics that need work supply every other card. The rest starts with the lessons she has
/// logged, then goes by importance, spread so that every category, and so every exam section, is equally far along whenever
/// she stops. Every third card is a structure. Cards outside the core come last. docs/learning.md has this in words.
public struct CardOrder: Hashable, Sendable {
    private let ranks: [String: Int]
    /// Core cards on the topics that need work.
    private let weakCards: Set<String>

    /// - Parameters:
    ///   - watched: topics, from `Syllabus.topics(forLesson:title:)`.
    ///   - weak: broad topics that need work, the most pressing first, from `TopicStrengths.needingCards`.
    ///   - met: cards answered on an earlier day. Turns start again with the others each day, so cards already met leave no gaps.
    public init(_ cards: RecallCards, watched: Set<String> = [], weak: [String] = [], met: Set<String> = []) {
        self.init(cards.all, library: cards.library, watched: watched, weak: weak, met: met)
    }

    fileprivate init(_ cards: [RecallCard], library: CardLibrary?, watched: Set<String> = [], weak: [String] = [], met: Set<String> = []) {
        let core = cards.filter(\.isCore), facts = core.compactMap(\.fact)
        let broad = library.map { TopicStrengths.LessonTopics($0.syllabus).broad } ?? [:]
        let places = Dictionary(weak.enumerated().map { ($1, $0) }) { first, _ in first }
        func weakPlace(_ topicID: String) -> Int? { places[broad[topicID] ?? topicID] }
        func importance(_ topicID: String) -> Int { sizes[broad[topicID] ?? topicID] ?? 0 }
        let sizes = Dictionary(grouping: facts) { broad[$0.topicID] ?? $0.topicID }.mapValues(\.count)

        // Weak topics take turns, whatever their size. Those with the fewest cards met so far go first.
        var rounds: [Int: Int] = [:]
        let weakFacts = Self.spread(facts.filter { weakPlace($0.topicID) != nil }, importance).enumerated().map { index, card in
            let place = weakPlace(card.topicID)!
            defer { rounds[place, default: 0] += 1 }
            return (round: rounds[place, default: 0], place: place, index: index, id: card.id)
        }.sorted { ($0.round, $0.place, $0.index) < ($1.round, $1.place, $1.index) }.map(\.id)
        let others = facts.filter { weakPlace($0.topicID) == nil }
        let otherFacts = (Self.spread(others.filter { watched.contains($0.topicID) }, importance)
            + Self.spread(others.filter { !watched.contains($0.topicID) }, importance)).map(\.id)

        let structures = core.filter(\.isStructure), otherStructures = structures.filter { weakPlace($0.topicID) == nil }
        let weakStructures = structures.filter { weakPlace($0.topicID) != nil }.map(\.id)
        let sortedStructures = (otherStructures.filter { watched.contains($0.topicID) } + otherStructures.filter { !watched.contains($0.topicID) }).map(\.id)
        func joined(_ isIncluded: (String) -> Bool) -> [String] {
            Self.thirds(
                Self.alternating(weakFacts.filter(isIncluded), otherFacts.filter(isIncluded)),
                Self.alternating(weakStructures.filter(isIncluded), sortedStructures.filter(isIncluded)))
        }
        let ordered = joined(met.contains) + joined { !met.contains($0) } + cards.filter { !$0.isCore }.map(\.id)
        ranks = Dictionary(ordered.enumerated().map { ($1, $0) }) { first, _ in first }
        weakCards = Set(weakFacts + weakStructures)
    }

    /// Whether a core card is on a topic that needs work.
    public func isWeak(_ cardID: String) -> Bool { weakCards.contains(cardID) }

    /// One of each in turn, then what is left of the longer list.
    private static func alternating(_ a: [String], _ b: [String]) -> [String] {
        (0..<max(a.count, b.count)).flatMap { index in [a, b].compactMap { $0.indices.contains(index) ? $0[index] : nil } }
    }

    func rank(_ cardID: String) -> Int { ranks[cardID] ?? .max }
    public func sorted(_ cards: [RecallCard]) -> [RecallCard] { cards.sorted { rank($0.id) < rank($1.id) } }

    /// Joins two lists so that at most a third of the result is structures, as long as there are facts. What was given before
    /// counts too.
    static func thirds(_ facts: [String], _ structures: [String], givenFacts: Int = 0, givenStructures: Int = 0) -> [String] {
        var (facts, structures, joined) = (facts[...], structures[...], [String]())
        var (factCount, structureCount) = (givenFacts, givenStructures)
        while !facts.isEmpty || !structures.isEmpty {
            let hasRoom = (structureCount + 1) * 3 <= factCount + structureCount + 1
            if let next = facts.first, structures.isEmpty || !hasRoom {
                joined.append(next)
                facts.removeFirst()
                factCount += 1
            } else {
                joined.append(structures.removeFirst())
                structureCount += 1
            }
        }
        return joined
    }

    /// Within a category, the first card of each topic, then the second of each, the more important topics first each time.
    /// Then each category's cards at even steps. A broad topic's importance is how many core facts it has: the curriculum's own
    /// judgment of how much there is to know, not an exam statistic.
    private static func spread(_ cards: [FactCard], _ importance: (String) -> Int) -> [FactCard] {
        var (categories, used): ([String: [(card: FactCard, turn: Int)]], [String: Int]) = ([:], [:])
        for card in cards {
            categories[card.categoryID, default: []].append((card, used[card.topicID, default: 0]))
            used[card.topicID, default: 0] += 1
        }
        let steps = categories.sorted { $0.key < $1.key }.flatMap { _, cards in
            // Sorting with the index keeps file order between topics that are equally important.
            cards.enumerated().map { (turn: $1.turn, size: -importance($1.card.topicID), offset: $0, element: $1) }
                .sorted { ($0.turn, $0.size, $0.offset) < ($1.turn, $1.size, $1.offset) }.enumerated()
                .map { (card: $1.element.card, step: (Double($0) + 0.5) / Double(cards.count)) }
        }
        return steps.enumerated().sorted { ($0.element.step, $0.offset) < ($1.element.step, $1.offset) }.map(\.element.card)
    }
}
