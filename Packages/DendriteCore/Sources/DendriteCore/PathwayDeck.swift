import Foundation

/// Pathways in steps, and three drills made from them: put the steps in order, name a step's enzyme, and say what controls
/// a step. Like `EquationDeck`, it stores nothing: the same card and number of past answers always give the same drill.
public struct PathwayDeck: Sendable {
    public enum Form: String, CaseIterable, Hashable, Sendable {
        /// Put a few steps in order. Graded.
        case order
        /// Type the enzyme. Graded.
        case enzyme
        /// Recall what speeds a step up or slows it down. Self-rated.
        case control
    }

    public struct Enzyme: Hashable, Sendable {
        /// The name to show.
        public let name: String
        /// Every name that counts as right, `name` first.
        public let accepted: [String]
        /// True, but not the whole answer: one of two enzymes, or a name without the number that sets it apart.
        public let incomplete: [String]
        /// Two enzymes that work together, in either order.
        public var isPair: Bool { name.contains(" and ") }
    }

    public struct Step: Identifiable, Hashable, Sendable {
        public let id: String
        /// Where it comes in the pathway. Two steps with the same place can come in either order.
        public let place: Int
        /// What happens, without naming the product. The ordering drill shows only this.
        public let event: String
        /// Empty when the step is not a reaction to learn.
        public let substrates, products: [String]
        public let enzyme: Enzyme?
        /// `nil` when it is not a reaction, or when the sources don't settle it.
        public let isReversible: Bool?
        public let uses, makes: [String]
        public let location: String
        public let activators, inhibitors: [String]
        public let note: String?
        public let sources: [FactCard.Source]
        let asksForEnzyme: Bool

        public var hasControls: Bool { !activators.isEmpty || !inhibitors.isEmpty }
        /// "citrate → isocitrate", with an arrow both ways for a step that is easily reversed. `nil` if it is not a reaction.
        public var reaction: String? {
            substrates.isEmpty ? nil : "\(substrates.joined(separator: " + ")) \(isReversible == true ? "⇌" : "→") \(products.joined(separator: " + "))"
        }
    }

    public struct Pathway: Identifiable, Hashable, Sendable {
        public let id: String
        public let topicID: String
        public let name: String
        public let summary: String
        public let steps: [Step]

        public var orderCardID: String { "\(id).\(Form.order.rawValue)" }
    }

    /// A question on one step. Its card ID stays the same when other steps are added.
    public struct Question: Identifiable, Hashable, Sendable {
        public let id: String
        public let form: Form
        public let pathwayID: String
        public let step: Step
    }

    /// Steps that follow each other in the pathway, shown out of order.
    public struct Ordering: Hashable, Sendable {
        public let cardID: String
        public let pathwayID: String
        /// As shown at first.
        public let shuffled: [Step]
        /// One right order.
        public let solution: [Step]
        /// The steps before and after these, if the pathway has any. They show where the part belongs.
        public let before, after: Step?

        /// The step IDs in the student's order.
        public func grade(_ ids: [String]) -> OrderResult {
            let places = Dictionary(uniqueKeysWithValues: solution.map { ($0.id, $0.place) })
            let given = ids.compactMap { places[$0] }
            guard ids.count == solution.count, Set(ids).count == ids.count, given.count == ids.count else { return OrderResult(isComplete: false, misplaced: []) }
            // Steps with the same place can swap, so places are compared, not IDs.
            return OrderResult(isComplete: true, misplaced: zip(ids, zip(given, solution.map(\.place))).filter { $1.0 != $1.1 }.map(\.0))
        }
    }

    public struct OrderResult: Hashable, Sendable {
        /// Every step once. Otherwise record nothing.
        public let isComplete: Bool
        /// The steps that are not where they belong, in the student's order.
        public let misplaced: [String]
        public var isRight: Bool { isComplete && misplaced.isEmpty }
    }

    public enum EnzymeReading: Hashable, Sendable {
        /// `spelling` is the name meant, when a small mistake was overlooked.
        case right(spelling: String?)
        /// `named` is the other enzyme the text stands for, if the deck has it.
        case wrong(named: String?)
        /// True, but not the whole answer, as for a functional group. Ask for the rest and record nothing.
        case incomplete
        /// Too vague or too close to another term, such as "dehydrogenase" alone. Ask again and record nothing.
        case unclear
    }

    /// Most steps in one ordering. More would take longer than the other cards.
    public static let mostSteps = 6

    public let pathways: [Pathway]
    /// Each pathway's questions, in the order of its steps.
    public let questions: [Question]
    private let pathwaysByID: [String: Pathway]
    private let items: [String: TypedItem]
    /// Names that are true but not enough, by question.
    private let incomplete: [String: TypedItem]
    /// Every enzyme, by its shown name.
    private let enzymes: [TypedItem]
    /// The shown name for each accepted one, to find an exact name without reading every enzyme.
    private let shownNames: [String: String]
    private let answers: TypedAnswers
    private let vague: Set<String>

    public init(_ data: Data, topics: Set<String>) throws {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let file = try decoder.decode(PathwayFile.self, from: data)
        guard file.schemaVersion == 1 else { throw DeckError.unsupportedVersion }
        let sources = try Dictionary(file.sources.map { ($0.id, try $0.checked()) }) { first, _ in first }
        let pathways = try file.pathways.map { try $0.checked(sources: sources, topics: topics) }
        let steps = pathways.flatMap(\.steps)
        let questions = pathways.flatMap { pathway in
            [Form.enzyme, .control].flatMap { form in
                pathway.steps.filter { form == .enzyme ? $0.asksForEnzyme : $0.hasControls }.map {
                    Question(id: "\($0.id).\(form.rawValue)", form: form, pathwayID: pathway.id, step: $0)
                }
            }
        }
        guard sources.count == file.sources.count, Set(pathways.map(\.id)).count == pathways.count, Set(steps.map(\.id)).count == steps.count else {
            throw DeckError.invalid("repeated ID")
        }
        (self.pathways, self.questions) = (pathways, questions)
        pathwaysByID = Dictionary(uniqueKeysWithValues: pathways.map { ($0.id, $0) })
        func item(_ id: String, _ names: [String]) throws -> TypedItem {
            try TypedItem(id: id, cardID: id, skill: "enzyme", format: "typed", acceptedAnswers: names.map(Self.plain))
        }
        let asked = questions.filter { $0.form == .enzyme }
        items = try Dictionary(uniqueKeysWithValues: asked.map { ($0.id, try item($0.id, $0.step.enzyme!.accepted)) })
        incomplete = try Dictionary(uniqueKeysWithValues: asked.filter { !$0.step.enzyme!.incomplete.isEmpty }.map { ($0.id, try item($0.id, $0.step.enzyme!.incomplete)) })
        let named = Dictionary(steps.compactMap(\.enzyme).map { ($0.name, $0) }) { $0.accepted.count >= $1.accepted.count ? $0 : $1 }
        enzymes = try named.sorted { $0.key < $1.key }.map { try item($0.key, $0.value.accepted) }
        shownNames = Dictionary(enzymes.map { ($0.acceptedAnswers[0], $0.id) } + enzymes.flatMap { enzyme in enzyme.acceptedAnswers.map { ($0, enzyme.id) } }) { first, _ in first }
        let names = enzymes.flatMap(\.acceptedAnswers)
        answers = TypedAnswers(terms: names + steps.flatMap { $0.substrates + $0.products }.map(Self.plain) + Self.classes)
        // A last word that several enzymes share says too little, unless it is a whole name: "aldolase".
        vague = Set(Self.classes).subtracting(names)
    }

    public func pathway(_ id: String) -> Pathway? { pathwaysByID[id] }

    // MARK: Order

    /// The ordering on a pathway's card after `number` answers to it, from `CardSchedule.timesAnswered`. Until the next answer
    /// it stays the same, also after a relaunch.
    public func ordering(for pathway: Pathway, number: Int) -> Ordering {
        var random = SeededRandom(cardID: pathway.orderCardID, number: number)
        return ordering(for: pathway, using: &random)
    }

    public func ordering(for pathway: Pathway, using random: inout some RandomNumberGenerator) -> Ordering {
        let steps = pathway.steps, count = min(Self.mostSteps, steps.count)
        var start = random.index(below: steps.count - count + 1), end = start + count
        // A part can't start or end between two steps that can swap: the one left out would fit there as well.
        while start > 0, steps[start - 1].place == steps[start].place { start += 1 }
        while end < steps.count, steps[end - 1].place == steps[end].place { end -= 1 }
        let part = Array(steps[start..<end])
        var shuffled = part
        // Never already in order, which would be right without a move.
        repeat { shuffled = random.shuffled(part) } while zip(shuffled, part).allSatisfy { $0.place == $1.place }
        return Ordering(
            cardID: pathway.orderCardID, pathwayID: pathway.id, shuffled: shuffled, solution: part,
            before: start == 0 ? nil : steps[start - 1], after: end == steps.count ? nil : steps[end])
    }

    // MARK: Enzymes

    /// Small spelling mistakes are fine, but never another enzyme. `nil` if the question does not ask for one.
    public func read(_ text: String, for question: Question) -> EnzymeReading? {
        guard let item = items[question.id], let enzyme = question.step.enzyme else { return nil }
        let text = Self.plain(Self.withoutArticle(text)), own = enzyme.isPair ? Self.pair(text) : text
        guard !text.isEmpty, !vague.contains(text) else { return .unclear }
        switch answers.read(own, for: item) {
        case .right(let spelling):
            // The name as the deck writes it, with its Greek letters.
            return .right(spelling: spelling.flatMap { spelling in enzyme.accepted.first { Self.plain($0) == spelling } })
        case .unclear: return .unclear
        case .wrong:
            if let part = incomplete[question.id], case .right = answers.read(own, for: part) { return .incomplete }
            if let name = shownNames[text] { return .wrong(named: name) }
            let typed = TypedAnswers.Typed(text)
            return .wrong(named: enzymes.first { if case .right = answers.reader(for: $0)(typed) { $0.id != enzyme.name } else { false } }?.id)
        }
    }

    /// Kinds of enzyme. Alone, they don't name one.
    private static let classes = [
        "dehydrogenase", "kinase", "synthase", "synthetase", "isomerase", "mutase", "carboxylase", "carboxykinase", "lyase", "hydratase", "phosphatase",
        "transferase", "reductase", "phosphorylase", "ligase", "oxidase", "complex", "enzyme",
    ]

    private static func withoutArticle(_ text: String) -> String {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return ["the ", "a ", "an "].first(where: text.hasPrefix).map { String(text.dropFirst($0.count)) } ?? text
    }

    /// "Transaldolase, transketolase" and "transaldolase/transketolase" as "transaldolase and transketolase".
    private static func pair(_ text: String) -> String {
        text.split { !$0.isLetter }.filter { !["and", "then", "plus", "both", "with"].contains($0) }.joined(separator: " and ")
    }

    /// One way to write what a keyboard makes hard: "α" is "alpha", "coenzyme A" is "CoA" and "acetyl CoA" is "acetyl-CoA".
    static func plain(_ text: String) -> String {
        var text = text.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
        for (greek, name) in [("α", "alpha"), ("β", "beta"), ("δ", "delta")] { text = text.replacingOccurrences(of: greek, with: name) }
        // "a-ketoglutarate", as typed without the Greek letter.
        for (letter, name) in [("a", "alpha"), ("b", "beta")] { text = text.replacing("^\(letter)-(?=[a-z])", with: "\(name)-") }
        // Before a hyphen is added, so that "βketo" and "β keto" read alike.
        text = text.replacing(#"\b(alpha|beta)[ -]?(?=[a-z])"#, with: "$1-")
        for name in ["coenzyme a", "co-enzyme a", "co a"] { text = text.replacing("\\b\(name)\\b", with: "coa") }
        return text.replacing(#"(?<=\w) coa\b"#, with: "-coa")
    }
}

private extension String {
    func replacing(_ pattern: String, with template: String) -> String { replacingOccurrences(of: pattern, with: template, options: .regularExpression) }
}

private struct PathwayFile: Decodable {
    struct Enzyme: Decodable {
        let name: String
        let accepted: [String]
        let incomplete: [String]?
        let asked: Bool
    }
    struct Step: Decodable {
        let id, event, location: String
        let place: Int
        let substrates, products, uses, makes, activators, inhibitors, sources: [String]
        let enzyme: Enzyme?
        let reversible: Bool?
        let note: String?
    }
    struct Pathway: Decodable {
        let id, topic, name, summary: String
        let steps: [Step]

        func checked(sources known: [String: FactCard.Source], topics: Set<String>) throws -> PathwayDeck.Pathway {
            func isBlank(_ text: String) -> Bool { text.allSatisfy(\.isWhitespace) }
            guard ![id, name, summary].contains(where: isBlank) else { throw DeckError.invalid(id) }
            guard topics.contains(topic) else { throw CardLibraryError.unknownTopic(topic) }
            // Without three places there is nothing to put in order. They count up from 1 without a gap, and at most two steps can swap.
            let places = steps.map(\.place)
            guard Set(places).count >= 3, Dictionary(grouping: places, by: { $0 }).values.allSatisfy({ $0.count <= 2 }), places.first == 1, zip(places, places.dropFirst()).allSatisfy({ (0...1).contains($1 - $0) }) else { throw DeckError.invalid(id) }
            let steps = try steps.map { step in
                let error = DeckError.invalid(step.id), sources = step.sources.compactMap { known[$0] }
                let texts = [step.event, step.location] + step.substrates + step.products + step.uses + step.makes + step.activators + step.inhibitors
                guard step.id.hasPrefix(id + "."), !texts.contains(where: isBlank), step.note.map(isBlank) != true else { throw error }
                guard step.substrates.isEmpty == step.products.isEmpty, step.reversible == nil || !step.substrates.isEmpty else { throw error }
                guard !sources.isEmpty, sources.count == step.sources.count else { throw error }
                if let enzyme = step.enzyme {
                    // The reaction is the question.
                    guard enzyme.accepted.first == enzyme.name, !(enzyme.accepted + (enzyme.incomplete ?? [])).contains(where: isBlank),
                          Set(enzyme.accepted).isDisjoint(with: enzyme.incomplete ?? []), !enzyme.asked || !step.substrates.isEmpty else { throw error }
                }
                return PathwayDeck.Step(
                    id: step.id, place: step.place, event: step.event, substrates: step.substrates, products: step.products,
                    enzyme: step.enzyme.map { .init(name: $0.name, accepted: $0.accepted, incomplete: $0.incomplete ?? []) }, isReversible: step.reversible, uses: step.uses, makes: step.makes,
                    location: step.location, activators: step.activators, inhibitors: step.inhibitors, note: step.note, sources: sources, asksForEnzyme: step.enzyme?.asked ?? false)
            }
            return PathwayDeck.Pathway(id: id, topicID: topic, name: name, summary: summary, steps: steps)
        }
    }
    let schemaVersion: Int
    let sources: [DeckSource]
    let pathways: [Pathway]
}
