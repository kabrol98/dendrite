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
        order = CardOrder(all, library: library, watched: [])
        byID = Dictionary(all.map { ($0.id, $0) }) { first, _ in first }
        others = Dictionary(grouping: structures + drills, by: \.topicID)
    }

    public func card(_ id: String) -> RecallCard? { byID[id] }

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

/// Which cards come first: core cards of the lessons she has watched, then the other core cards, then the rest. Core facts
/// are spread so that every category, and so every exam section, is equally far along whenever she stops. Every third card
/// is a structure.
public struct CardOrder: Hashable, Sendable {
    private let ranks: [String: Int]

    /// - Parameter watched: topics, from `Syllabus.topics(forLesson:title:)`.
    public init(_ cards: RecallCards, watched: Set<String>) { self.init(cards.all, library: cards.library, watched: watched) }

    fileprivate init(_ cards: [RecallCard], library: CardLibrary?, watched: Set<String>) {
        let core = cards.filter(\.isCore), facts = core.compactMap(\.fact), structures = core.filter(\.isStructure)
        let spread = Self.spread(facts.filter { watched.contains($0.topicID) }) + Self.spread(facts.filter { !watched.contains($0.topicID) })
        let ordered = Self.thirds(
            spread.map(\.id), structures.filter { watched.contains($0.topicID) }.map(\.id) + structures.filter { !watched.contains($0.topicID) }.map(\.id))
        ranks = Dictionary((ordered + cards.filter { !$0.isCore }.map(\.id)).enumerated().map { ($1, $0) }) { first, _ in first }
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

    /// Within a category, the first card of each topic, then the second of each. Then each category's cards at even steps.
    private static func spread(_ cards: [FactCard]) -> [FactCard] {
        var (categories, used): ([String: [(card: FactCard, turn: Int)]], [String: Int]) = ([:], [:])
        for card in cards {
            categories[card.categoryID, default: []].append((card, used[card.topicID, default: 0]))
            used[card.topicID, default: 0] += 1
        }
        let steps = categories.sorted { $0.key < $1.key }.flatMap { _, cards in
            // Sorting with the index keeps file order within a turn.
            cards.enumerated().sorted { ($0.element.turn, $0.offset) < ($1.element.turn, $1.offset) }.enumerated()
                .map { (card: $1.element.card, step: (Double($0) + 0.5) / Double(cards.count)) }
        }
        return steps.enumerated().sorted { ($0.element.step, $0.offset) < ($1.element.step, $1.offset) }.map(\.element.card)
    }
}
