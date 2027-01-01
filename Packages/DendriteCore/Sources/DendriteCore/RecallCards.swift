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
    /// Work out a number.
    case solve
    /// See what an equation is for, recall it.
    case equation
    /// Put a pathway's steps in order.
    case order
    /// See a step of a pathway, type its enzyme.
    case enzyme
    /// See a step of a pathway, recall what controls it.
    case control
}

/// One card of any kind: a fact, a question about an amino acid or a functional group, or a drill on an equation or a pathway.
public struct RecallCard: Identifiable, Sendable {
    /// Boxed, since a day's cards are looked up thousands of times.
    public indirect enum Kind: Sendable {
        case fact(FactCard)
        case aminoAcid(AminoAcidDeck.Question)
        case sideChain(AminoAcidDeck.AminoAcid)
        case group(FunctionalGroupDeck.Group)
        case groupDrawing(FunctionalGroupDeck.Group)
        case molecule(FunctionalGroupDeck.Molecule)
        /// `EquationDeck.problem(for:number:)` makes the problem, from `CardSchedule.timesAnswered`.
        case equation(EquationDeck.Equation, EquationDeck.Form)
        /// `PathwayDeck.ordering(for:number:)` picks the steps, likewise.
        case pathwayOrder(PathwayDeck.Pathway)
        case pathwayStep(PathwayDeck.Question)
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
    /// What it is about: an amino acid, groups, an equation, or steps of a pathway. Two cards about the same one give each
    /// other away.
    let subjects: Set<String>

    public var fact: FactCard? { if case .fact(let card) = kind { card } else { nil } }
    /// An amino acid or functional group card. Its answers are in the study history, and it can't be skipped or hidden.
    public var isStructure: Bool {
        switch kind {
        case .aminoAcid, .sideChain, .group, .groupDrawing, .molecule: true
        case .fact, .equation, .pathwayOrder, .pathwayStep: false
        }
    }
    /// An equation or pathway card. Its answers are stored like a fact's, and it can be skipped or hidden like one.
    public var isDrill: Bool { fact == nil && !isStructure }
    /// Graded. The student rates the others.
    public var isTyped: Bool {
        switch kind {
        case .fact(let card): card.typedItem != nil
        case .aminoAcid, .group, .molecule: true
        case .equation(_, let form): form == .solve
        case .pathwayOrder: true
        case .pathwayStep(let question): question.form == .enzyme
        case .sideChain, .groupDrawing: false
        }
    }
    /// Its answer names the enzymes of its steps, so none of their cards should come right after it.
    func givesAway(_ other: RecallCard) -> Bool { exercise == .order && other.exercise == .enzyme && !subjects.isDisjoint(with: other.subjects) }

    /// A rough time, not measured.
    func seconds(isNew: Bool) -> Int {
        let usual = switch exercise {
        case .solve: 90
        case .order: 60
        case .find, .equation, .control: 40
        case .name, .code, .draw, .facts, .enzyme: isTyped ? 20 : 40
        }
        return usual + (isNew ? 20 : 0)
    }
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
    public let equations: EquationDeck?
    public let pathways: PathwayDeck?
    public let all: [RecallCard]
    /// The order to learn cards in before any lesson is logged.
    public let order: CardOrder
    private let byID: [String: RecallCard]
    /// Cards that are not facts.
    private let others: [String: [RecallCard]]

    public init(library: CardLibrary? = nil, aminoAcids: AminoAcidDeck? = nil, groups: FunctionalGroupDeck? = nil, equations: EquationDeck? = nil, pathways: PathwayDeck? = nil) {
        (self.library, self.aminoAcids, self.groups, self.equations, self.pathways) = (library, aminoAcids, groups, equations, pathways)
        let facts = (library?.cards ?? []).map {
            RecallCard(id: $0.id, topicID: $0.topicID, kind: .fact($0), exercise: .facts, isCore: $0.isCore, prerequisites: [], subjects: [])
        }
        let structures = Self.alternating(aminoAcids.map(Self.cards) ?? [], groups.map(Self.cards) ?? [])
        let drills = (equations.map(Self.cards) ?? []) + (pathways.map(Self.cards) ?? [])
        all = facts + structures + drills
        order = CardOrder(all, library: library)
        byID = Dictionary(all.map { ($0.id, $0) }) { first, _ in first }
        others = Dictionary(grouping: structures + drills, by: \.topicID)
    }

    public func card(_ id: String) -> RecallCard? { byID[id] }

    /// Other cards whose answer this one shows with its own: the other form of an equation, and the enzyme of a step with its controls.
    public func givenAway(by id: String) -> [String] {
        switch card(id)?.kind {
        case .equation(let equation, let form): EquationDeck.Form.allCases.filter { $0 != form }.map(equation.cardID)
        case .pathwayStep(let question) where question.form == .control: ["\(question.step.id).\(PathwayDeck.Form.enzyme.rawValue)"].filter { card($0) != nil }
        default: []
        }
    }

    /// Cards on a topic and the narrower ones under it.
    public func cards(topicID: String) -> [RecallCard] {
        (others[topicID] ?? []) + (library?.cards(topicID: topicID) ?? []).compactMap { byID[$0.id] }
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

    /// Not core, so they join the daily review once answered. The two forms of an equation give each other away.
    private static func cards(_ deck: EquationDeck) -> [RecallCard] {
        EquationDeck.Form.allCases.flatMap { form in
            deck.equations.map {
                RecallCard(
                    id: $0.cardID(form), topicID: $0.topicID, kind: .equation($0, form), exercise: form == .solve ? .solve : .equation, isCore: false,
                    prerequisites: [], subjects: [$0.id])
            }
        }
    }

    private static func cards(_ deck: PathwayDeck) -> [RecallCard] {
        deck.pathways.flatMap { pathway in
            let order = RecallCard(
                id: pathway.orderCardID, topicID: pathway.topicID, kind: .pathwayOrder(pathway), exercise: .order, isCore: false, prerequisites: [], subjects: Set([pathway.id] + pathway.steps.map(\.id)))
            return [order] + deck.questions.filter { $0.pathwayID == pathway.id }.map {
                RecallCard(
                    id: $0.id, topicID: pathway.topicID, kind: .pathwayStep($0), exercise: $0.form == .enzyme ? .enzyme : .control, isCore: false,
                    prerequisites: [], subjects: [$0.step.id])
            }
        }
    }

    private static func alternating(_ a: [RecallCard], _ b: [RecallCard]) -> [RecallCard] {
        (0..<max(a.count, b.count)).flatMap { index in [a, b].compactMap { $0.indices.contains(index) ? $0[index] : nil } }
    }
}

/// The order to learn cards in: lessons she has logged, then by importance, spread so that every category, and so every exam
/// section, is equally far along whenever she stops. Cards outside the core come last. It also knows which topics need work.
/// `CardSchedule` gives those their turns among the new cards. docs/learning.md has this in words.
public struct CardOrder: Hashable, Sendable {
    private let ranks: [String: Int]
    /// Core cards on topics that need work, with the place of their topic, the most pressing first.
    private let weakPlaces: [String: Int]
    /// Which new fact is from a topic that needs work: every second, or every third when such topics are in many categories.
    let weakEvery: Int
    /// From this many categories on, every third.
    static let manyCategories = 4

    /// - Parameters:
    ///   - watched: topics, from `Syllabus.topics(forLesson:title:)`.
    ///   - weak: broad topics that need work, the most pressing first, from `TopicStrengths.needingCards`.
    public init(_ cards: RecallCards, watched: Set<String> = [], weak: [String] = []) {
        self.init(cards.all, library: cards.library, watched: watched, weak: weak)
    }

    init(_ cards: [RecallCard], library: CardLibrary?, watched: Set<String> = [], weak: [String] = [], weakEvery: Int? = nil) {
        let core = cards.filter(\.isCore), facts = core.compactMap(\.fact), structures = core.filter(\.isStructure)
        let broad = library.map { TopicStrengths.LessonTopics($0.syllabus).broad } ?? [:]
        let sizes = Dictionary(grouping: facts) { broad[$0.topicID] ?? $0.topicID }.mapValues(\.count)
        func importance(_ topicID: String) -> Int { sizes[broad[topicID] ?? topicID] ?? 0 }
        let spread = Self.spread(facts.filter { watched.contains($0.topicID) }, importance) + Self.spread(facts.filter { !watched.contains($0.topicID) }, importance)
        let ordered = Self.thirds(
            spread.map(\.id), structures.filter { watched.contains($0.topicID) }.map(\.id) + structures.filter { !watched.contains($0.topicID) }.map(\.id))
        ranks = Dictionary((ordered + cards.filter { !$0.isCore }.map(\.id)).enumerated().map { ($1, $0) }) { first, _ in first }

        let places = Dictionary(weak.enumerated().map { ($1, $0) }) { first, _ in first }
        weakPlaces = Dictionary(core.compactMap { card in places[broad[card.topicID] ?? card.topicID].map { (card.id, $0) } }) { first, _ in first }
        let categories = Set((library?.syllabus.topics ?? []).filter { places[$0.id] != nil }.map(\.categoryID))
        self.weakEvery = weakEvery ?? (categories.count >= Self.manyCategories ? 3 : 2)
    }

    /// Whether a core card is on a topic that needs work.
    func isWeak(_ cardID: String) -> Bool { weakPlaces[cardID] != nil }

    func rank(_ cardID: String) -> Int { ranks[cardID] ?? .max }
    /// Without regard to which topics need work.
    public func sorted(_ cards: [RecallCard]) -> [RecallCard] {
        // Each rank is looked up once, since this runs after every answer.
        cards.enumerated().map { (rank: rank($1.id), index: $0) }.sorted { $0 < $1 }.map { cards[$0.index] }
    }

    /// Gives topics that need work their turns.
    ///
    /// - Parameters:
    ///   - cards: those that can come now, all facts or all structures, in this order.
    ///   - earlier: cards of the same kind met before today, in the order she met them. Turns go on from there, so a day with
    ///     room for one card doesn't always start with the same side.
    ///   - today: those met today. Only how many were on each side counts, so the order she takes them in changes nothing.
    func takingTurns(_ cards: [String], earlier: [String], today: [String]) -> [String] {
        guard cards.contains(where: isWeak) else { return cards }
        // Weak topics take turns, whatever their size. Those with the fewest cards met so far go first.
        var rounds = Dictionary(grouping: (earlier + today).compactMap { weakPlaces[$0] }) { $0 }.mapValues(\.count)
        let weak = cards.filter(isWeak).enumerated().map { index, id in
            let place = weakPlaces[id]!
            defer { rounds[place, default: 0] += 1 }
            return (round: rounds[place, default: 0], place: place, index: index, id: id)
        }.sorted { ($0.round, $0.place, $0.index) < ($1.round, $1.place, $1.index) }.map(\.id)
        // Without any before, a weak one comes first.
        let sinceWeak = earlier.isEmpty ? weakEvery - 1 : earlier.suffix(weakEvery - 1).reversed().prefix { !isWeak($0) }.count
        var (left, others, joined) = (weak[...], cards.filter { !isWeak($0) }[...], [String]())
        var (weakCount, count) = (today.count(where: isWeak), today.count)
        while !left.isEmpty || !others.isEmpty {
            count += 1
            let isTurn = weakCount < (sinceWeak + count) / weakEvery
            if let next = left.first, isTurn || others.isEmpty {
                joined.append(next)
                left.removeFirst()
                weakCount += 1
            } else {
                joined.append(others.removeFirst())
            }
        }
        return joined
    }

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
