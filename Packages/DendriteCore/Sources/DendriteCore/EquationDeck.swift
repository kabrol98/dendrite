import Foundation

/// The equations to know, and problems made from them. The file has the equations and the numbers that suit mental math. The
/// app picks the numbers, works out the answer and writes the solution. No problem is stored: the same card and number of
/// past answers always give the same one.
public struct EquationDeck: Sendable {
    public enum Form: String, CaseIterable, Hashable, Sendable {
        /// Given the name and the use, recall the equation. Self-rated, like a fact card without a typed answer.
        case recall
        /// Work out one unknown. Typed.
        case solve
    }

    /// What a number looks like in the problem, and what the equation uses. 5 cm is used as 0.05 m.
    public struct Unit: Hashable, Sendable {
        /// Empty for a plain number.
        public let shown: String
        public let used: String
        let factor: Double

        func converted(_ value: Double) -> Double {
            // Dividing by 1,000 is exact where multiplying by 0.001 is not.
            factor < 1 ? value / (1 / factor).rounded() : value * factor
        }
        func shown(_ value: Double) -> Double { factor < 1 ? value * (1 / factor).rounded() : value / factor }
    }

    public struct Variable: Identifiable, Hashable, Sendable {
        public let id: String
        /// As in the equation: "v₀".
        public let symbol: String
        public let meaning: String
        public let unit: Unit
        /// The shown value is never outside these.
        public let range: ClosedRange<Double>
        /// Empty for the one that follows from the others.
        let values: [Double]
        let isWhole: Bool
    }

    /// Rounded for mental math. A problem says which value to use.
    public struct Constant: Identifiable, Hashable, Sendable {
        public let id: String
        public let symbol: String
        public let meaning: String
        public let value: Double
        public let unit: String
        /// The equation already has the number, such as 0.69 for ln 2, so a problem doesn't list it.
        var isInEquation: Bool { symbol == NumberText.string(value) }

        /// "g = 10 m/s²"
        public var text: String { "\(symbol) = \(NumberText.string(value))" + (unit.isEmpty ? "" : " \(unit)") }
    }

    public struct Equation: Identifiable, Hashable, Sendable {
        public let id: String
        public let topicID: String
        public let name: String
        /// The answer to the recall form.
        public let equation: String
        /// What it is for, without giving it away. The recall form shows it with the name.
        public let use: String
        /// When it holds.
        public let applies: String
        public let mistake: String
        public let variables: [Variable]
        public let constants: [Constant]
        /// What she can be asked for, by variable ID.
        public var unknowns: [String] { solutions.map(\.id) }
        public let sources: [FactCard.Source]

        let setup: String
        let subject: String
        let derived: String
        let digits: Int
        let isRounded: Bool
        let conditions: [Formula]
        let solutions: [Solution]

        public func cardID(_ form: Form) -> String { "\(id).\(form.rawValue)" }
        /// For the typed form only. A rating must never look like a scored answer.
        public var card: ReviewCard { ReviewCard(id: cardID(.solve), topicID: topicID, direction: .forward, skill: "equation") }

        fileprivate func variable(_ id: String) -> Variable { variables.first { $0.id == id }! }
    }

    struct Solution: Hashable, Sendable {
        let id: String
        let formula: Formula
        let tolerance: NumberAnswer.Tolerance
        let digits: Int
        let tip: String?
    }

    /// One thing the student is told.
    public struct Given: Identifiable, Hashable, Sendable {
        public let variable: Variable
        /// As shown. It is exactly the number the answer is worked out from.
        public let value: Double
        public var id: String { variable.id }
        /// "v₀ = 5 m/s"
        public var text: String { "\(variable.symbol) = \(NumberText.string(value))" + (variable.unit.shown.isEmpty ? "" : " \(variable.unit.shown)") }
    }

    public struct Step: Hashable, Sendable {
        public enum Kind: Hashable, Sendable { case equation, rearrange, convert, substitute, result }
        public let kind: Kind
        public let text: String
    }

    public struct Problem: Hashable, Sendable {
        public let equationID: String
        public let cardID: String
        /// One or two sentences before the numbers.
        public let setup: String
        public let givens: [Given]
        public let constants: [Constant]
        public let unknown: Variable
        public let answer: NumberAnswer
        /// Shown after the answer.
        public let steps: [Step]
        /// A shortcut for the arithmetic. It can give the method away, so show it after the answer.
        public let tip: String?

        /// "Find v, the final velocity, in m/s."
        public var question: String {
            "Find \(unknown.symbol), the \(unknown.meaning)" + (unknown.unit.shown.isEmpty ? "." : ", in \(unknown.unit.shown).")
        }
    }

    public let equations: [Equation]
    private let byID: [String: Equation]

    public init(_ data: Data, topics: Set<String>) throws {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let file = try decoder.decode(DeckFile.self, from: data)
        guard file.schemaVersion == 1 else { throw DeckError.unsupportedVersion }
        let constants = Dictionary(file.constants.map { ($0.id, $0) }) { first, _ in first }
        let sources = try Dictionary(file.sources.map { ($0.id, try $0.checked()) }) { first, _ in first }
        equations = try file.equations.map { try $0.checked(constants: constants, sources: sources, topics: topics) }
        byID = Dictionary(equations.map { ($0.id, $0) }) { first, _ in first }
        guard byID.count == equations.count, constants.count == file.constants.count, sources.count == file.sources.count else {
            throw DeckError.invalid("repeated ID")
        }
        // An equation that can't make a problem would leave its card without one.
        for equation in equations {
            var random = SeededRandom(seed: 0)
            guard let values = equation.numbers(&random) else { throw DeckError.invalid(equation.id) }
            for solution in equation.solutions {
                // Each rearrangement must give back the number it was made from.
                let problem = equation.problem(solution, values)
                guard let problem, equation.isRounded || problem.answer.accepts(values[solution.id]!) else { throw DeckError.invalid(equation.id) }
            }
        }
    }

    public func equation(_ id: String) -> Equation? { byID[id] }

    /// The problem on an equation's card after `number` answers to it, from `CardSchedule.timesAnswered`. Each answer brings
    /// other numbers, and the unknowns take turns. Until then it stays the same, also after a relaunch.
    public func problem(for equation: Equation, number: Int) -> Problem {
        var random = SeededRandom(cardID: equation.cardID(.solve), number: number)
        var start = SeededRandom(cardID: equation.id, number: 0)
        let unknowns = equation.unknowns, first = start.index(below: unknowns.count)
        return problem(for: equation, unknown: unknowns[(first + max(0, number) % unknowns.count) % unknowns.count], using: &random)!
    }

    /// `nil` if the equation can't ask for this variable.
    public func problem(for equation: Equation, unknown: String, using random: inout some RandomNumberGenerator) -> Problem? {
        guard let solution = equation.solutions.first(where: { $0.id == unknown }) else { return nil }
        // Loading has made sure that there are numbers.
        for _ in 0..<100 {
            if let values = equation.numbers(&random), let problem = equation.problem(solution, values) { return problem }
        }
        return nil
    }
}

extension EquationDeck.Equation {
    /// Shown values that fit together and are easy to work with. They are drawn until they do.
    fileprivate func numbers(_ random: inout some RandomNumberGenerator) -> [String: Double]? {
        let free = variables.filter { $0.id != derived }, last = variable(derived)
        let formula = solutions.first { $0.id == derived }!.formula
        for _ in 0..<20_000 {
            var shown = Dictionary(uniqueKeysWithValues: free.map { ($0.id, $0.values[random.index(below: $0.values.count)]) })
            guard let exact = formula.value(used(shown)).map(last.unit.shown), exact.isFinite, exact != 0 else { continue }
            let value = NumberText.rounded(exact, digits: digits)
            guard isRounded || abs(value - exact) <= abs(exact) * 1e-9, last.range.contains(value), !last.isWhole || value == value.rounded() else { continue }
            shown[derived] = value
            let all = used(shown)
            if conditions.allSatisfy({ ($0.value(all) ?? 0) > 1e-12 }) { return shown }
        }
        return nil
    }

    /// The values the equation uses, with its constants.
    private func used(_ shown: [String: Double]) -> [String: Double] {
        var values = Dictionary(uniqueKeysWithValues: constants.map { ($0.id, $0.value) })
        for (id, value) in shown { values[id] = variable(id).unit.converted(value) }
        return values
    }

    /// `nil` if the answer is zero or can't be worked out.
    fileprivate func problem(_ solution: EquationDeck.Solution, _ shown: [String: Double]) -> EquationDeck.Problem? {
        let unknown = variable(solution.id), used = used(shown.filter { $0.key != solution.id })
        guard let result = solution.formula.value(used), result.isFinite, result != 0 else { return nil }
        let value = unknown.unit.shown(result)
        // Rounding a given can push an answer a little past its own list.
        guard (unknown.range.lowerBound - abs(unknown.range.lowerBound) * 0.02...unknown.range.upperBound + abs(unknown.range.upperBound) * 0.02).contains(value) else { return nil }
        let givens = variables.filter { $0.id != solution.id }.map { EquationDeck.Given(variable: $0, value: shown[$0.id]!) }
        let needed = solution.formula.symbols
        return EquationDeck.Problem(
            equationID: id, cardID: cardID(.solve), setup: setup, givens: givens, constants: constants.filter { needed.contains($0.id) && !$0.isInEquation }, unknown: unknown,
            answer: NumberAnswer(value: value, unit: unknown.unit.shown, tolerance: solution.tolerance, digits: solution.digits),
            steps: steps(solution, unknown, givens, used, result: result, value: value), tip: solution.tip)
    }

    private func steps(
        _ solution: EquationDeck.Solution, _ unknown: EquationDeck.Variable, _ givens: [EquationDeck.Given], _ used: [String: Double], result: Double, value: Double
    ) -> [EquationDeck.Step] {
        func number(_ value: Double, _ unit: String, digits: Int = 3) -> String { NumberText.string(value, digits: digits) + (unit.isEmpty ? "" : " " + unit) }
        let symbols = Dictionary(uniqueKeysWithValues: variables.map { ($0.id, $0.symbol) } + constants.map { ($0.id, $0.symbol) })
        var steps = [EquationDeck.Step(kind: .equation, text: equation)]
        if solution.id != subject { steps.append(.init(kind: .rearrange, text: "\(unknown.symbol) = \(solution.formula.text { symbols[$0]! })")) }
        for given in givens where given.variable.unit.factor != 1 {
            steps.append(.init(kind: .convert, text: "\(given.text) = \(number(used[given.id]!, given.variable.unit.used))"))
        }
        steps.append(.init(kind: .substitute, text: "\(unknown.symbol) = \(solution.formula.text { NumberText.string(used[$0]!) })"))
        // A rounded number is not equal to the one it stands for.
        func sign(_ value: Double) -> String { abs(NumberText.rounded(value, digits: solution.digits) - value) <= abs(value) * 1e-9 ? "=" : "≈" }
        var last = "\(unknown.symbol) \(sign(result)) \(number(result, unknown.unit.used, digits: solution.digits))"
        if unknown.unit.factor != 1 { last += " = \(number(value, unknown.unit.shown, digits: solution.digits))" }
        steps.append(.init(kind: .result, text: last))
        return steps
    }
}

private struct DeckFile: Decodable {
    struct Constant: Decodable {
        let id, symbol, unit, meaning: String
        let value: Double
    }
    struct Variable: Decodable {
        let id, symbol, meaning, unit: String
        let values: [Double]?
        let min, max: Double
        let factor: Double?
        let baseUnit: String?
        let whole: Bool?

        func checked() -> EquationDeck.Variable? {
            guard min <= max, (values ?? []).allSatisfy({ $0 != 0 && (min...max).contains($0) && NumberText.rounded($0, digits: 3) == $0 }) else { return nil }
            guard (factor == nil) == (baseUnit == nil), factor ?? 1 > 0 else { return nil }
            return EquationDeck.Variable(
                id: id, symbol: symbol, meaning: meaning, unit: .init(shown: unit, used: baseUnit ?? unit, factor: factor ?? 1), range: min...max,
                values: values ?? [], isWhole: whole ?? false)
        }
    }
    struct Unknown: Decodable {
        let id, solve: String
        let relative, absolute: Double?
        let digits: Int?
        let tip: String?
    }
    struct Equation: Decodable {
        let id, topic, name, equation, use, applies, mistake, setup, subject, derived: String
        let variables: [Variable]
        let constants, sources: [String]
        let digits: Int
        let round: Bool?
        let `where`: [String]?
        let unknowns: [Unknown]

        func checked(constants known: [String: Constant], sources cited: [String: FactCard.Source], topics: Set<String>) throws -> EquationDeck.Equation {
            let error = DeckError.invalid(id)
            guard ![id, name, equation, use, applies, mistake, setup].contains(where: { $0.allSatisfy(\.isWhitespace) }) else { throw error }
            guard topics.contains(topic) else { throw CardLibraryError.unknownTopic(topic) }
            let variables = self.variables.compactMap { $0.checked() }, constants = self.constants.compactMap { known[$0] }
            let sources = self.sources.compactMap { cited[$0] }
            guard variables.count == self.variables.count, constants.count == self.constants.count, !sources.isEmpty, sources.count == self.sources.count else { throw error }
            let ids = Set(variables.map(\.id)), names = ids.union(constants.map(\.id))
            guard names.count == variables.count + constants.count, names.contains(subject), variables.filter(\.values.isEmpty).map(\.id) == [derived], (1...3).contains(digits) else {
                throw error
            }
            let conditions = (self.where ?? []).compactMap(Formula.init)
            guard conditions.count == (self.where ?? []).count, conditions.allSatisfy({ $0.symbols.isSubset(of: names) }) else { throw error }
            let solutions = try unknowns.map { unknown in
                // It must use all the other variables, or the problem would show a number that does nothing.
                guard ids.contains(unknown.id), let formula = Formula(unknown.solve), formula.symbols.isSubset(of: names),
                      formula.symbols.intersection(ids) == ids.subtracting([unknown.id]), unknown.relative == nil || unknown.absolute == nil
                else { throw error }
                return EquationDeck.Solution(
                    id: unknown.id, formula: formula, tolerance: unknown.absolute.map { .absolute($0) } ?? .relative(unknown.relative ?? 0.05), digits: unknown.digits ?? 3, tip: unknown.tip)
            }
            guard Set(solutions.map(\.id)).count == solutions.count, solutions.contains(where: { $0.id == derived }) else { throw error }
            return EquationDeck.Equation(
                id: id, topicID: topic, name: name, equation: equation, use: use, applies: applies, mistake: mistake, variables: variables,
                constants: constants.map { .init(id: $0.id, symbol: $0.symbol, meaning: $0.meaning, value: $0.value, unit: $0.unit) }, sources: sources,
                setup: setup, subject: subject, derived: derived, digits: digits, isRounded: round ?? false, conditions: conditions, solutions: solutions)
        }
    }
    let schemaVersion: Int
    let constants: [Constant]
    let sources: [DeckSource]
    let equations: [Equation]
}

/// A page the facts were checked against.
struct DeckSource: Decodable {
    let id, title, url: String

    func checked() throws -> FactCard.Source {
        guard !title.allSatisfy(\.isWhitespace), let url = URL(string: url), url.scheme == "https", url.host() != nil else { throw CardLibraryError.badSource(id) }
        return FactCard.Source(title: title, url: url)
    }
}
