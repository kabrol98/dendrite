import CryptoKit
import DendriteCore
import Foundation

/// A missed equation or pathway card in words, as `DrillViews` shows it, for working on a gap.
public struct DrillText {
    public let prompt, answer, explanation: String
    /// Her typed answer as she saw it. `nil` if it doesn't fit this drill, or is right for it, so it was given to another one.
    private let read: (String) -> String?

    public func chosen(_ typed: String) -> String? { read(typed) }

    /// `number` is how many answers the card had when it came up. A problem and an order follow from it, so without it there is none.
    public init?(_ card: RecallCard, number: Int?, in cards: RecallCards) {
        func lines(_ parts: [String?]) -> String { parts.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n") }
        func listed(_ title: String, _ items: [String]) -> String? { items.isEmpty ? nil : "\(title): \(items.joined(separator: ", "))" }
        switch card.kind {
        case .equation(let equation, .recall):
            prompt = lines(["What is this equation?", equation.name, equation.use])
            answer = equation.equation
            explanation = lines(equation.variables.map { "\($0.symbol): \($0.meaning)" + ($0.unit.used.isEmpty ? "" : ", in \($0.unit.used)") } + equation.constants.map { "\($0.text), \($0.meaning)" })
            read = { _ in nil }
        case .equation(let equation, .solve):
            guard let number, let problem = cards.equations?.problem(for: equation, number: number) else { return nil }
            prompt = lines([problem.setup] + problem.givens.map { "\($0.text), \($0.variable.meaning)" } + problem.constants.map { "\($0.text), \($0.meaning)" } + [problem.question])
            answer = "\(problem.unknown.symbol) = \(problem.answer.text)"
            explanation = lines([equation.name] + problem.steps.map { "\($0.kind.title): \($0.text)" })
            read = { typed in if case .wrong = problem.answer.read(typed) { problem.answer.withUnit(typed) } else { nil } }
        case .pathwayOrder(let pathway):
            guard let number, let ordering = cards.pathways?.ordering(for: pathway, number: number) else { return nil }
            func numbered(_ steps: [String]) -> String { lines(steps.enumerated().map { "\($0 + 1). \($1)" }) }
            prompt = lines(
                ["Put these steps in order (\(pathway.name)).", ordering.before.map { "Before these: \($0.event)" }] + ordering.shuffled.map { "• \($0.event)" } + [ordering.after.map { "After these: \($0.event)" }])
            answer = numbered(ordering.solution.map(\.event))
            explanation = lines([numbered(ordering.solution.map { [$0.event, $0.reaction].compactMap { $0 }.joined(separator: ": ") })] + ordering.swaps.map { "Steps \($0) and \($0 + 1) can come in either order." })
            read = { typed in
                let steps = typed.components(separatedBy: ", ").compactMap { name in ordering.solution.first { $0.shortID == name } }, grade = ordering.grade(steps.map(\.id))
                return grade.isComplete && !grade.isRight ? numbered(steps.map(\.event)) : nil
            }
        case .pathwayStep(let question):
            guard let pathway = cards.pathways?.pathway(question.pathwayID)?.name else { return nil }
            let step = question.step, enzyme = step.enzyme?.name.capitalizedFirst, asked = "\(question.asked) (\(pathway))"
            if question.form == .enzyme {
                guard let enzyme else { return nil }
                prompt = lines([asked, step.reaction, step.event, listed("Uses", step.uses), listed("Also makes", step.makes)])
                answer = enzyme
                explanation = "\(enzyme): \(step.reaction ?? step.event)"
            } else {
                let controls = lines([listed("Speeds it up", step.activators), listed("Slows it down", step.inhibitors)])
                prompt = lines([asked, enzyme, step.reaction, step.event])
                answer = controls
                explanation = lines([[enzyme, step.reaction ?? step.event].compactMap { $0 }.joined(separator: ": "), controls])
            }
            read = { typed in if case .wrong = cards.pathways?.read(typed, for: question) { typed } else { nil } }
        case .fact, .aminoAcid, .sideChain, .group, .groupDrawing, .molecule: return nil
        }
    }

    /// Tells whether an update changed any of it. Kept instead of the text, which would be long.
    public var fingerprint: String { SHA256.hash(data: Data([prompt, answer, explanation].joined(separator: "\n\n").utf8)).map { String(format: "%02x", $0) }.joined() }
}

/// Which problem or order a missed card had. The saved answer doesn't say, and counting the answers before it can be wrong: the same
/// card can wait in two sessions. One entry for each card, from its latest miss.
public struct MissedDrill: Codable, Equatable {
    public let reviewID: String
    public let number: Int
    public let fingerprint: String

    public static let key = "drills.missed"
}
