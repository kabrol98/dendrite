import Foundation

/// A rearranged equation from `equations.json`, such as "(v - v0) / t". It can be worked out and written out, so the steps
/// shown to the student are always the ones that were calculated.
indirect enum Formula: Hashable, Sendable {
    case number(Double)
    case symbol(String)
    case negative(Formula)
    case operation(Character, Formula, Formula)
    case function(String, Formula)

    static let functions: [String: @Sendable (Double) -> Double] = ["sqrt": { $0.squareRoot() }, "log": { log10($0) }]

    /// `nil` if the text is not a formula.
    init?(_ text: String) {
        var parser = Parser(text: Array(text.filter { $0 != " " }))
        guard let formula = parser.sum(), parser.isAtEnd else { return nil }
        self = formula
    }

    var symbols: Set<String> {
        switch self {
        case .number: []
        case .symbol(let id): [id]
        case .negative(let a), .function(_, let a): a.symbols
        case .operation(_, let a, let b): a.symbols.union(b.symbols)
        }
    }

    /// `nil` for a symbol without a value. The result can be infinite or not a number.
    func value(_ values: [String: Double]) -> Double? {
        switch self {
        case .number(let value): return value
        case .symbol(let id): return values[id]
        case .negative(let a): return a.value(values).map { -$0 }
        case .function(let name, let a): return a.value(values).flatMap { Self.functions[name]?($0) }
        case .operation(let sign, let a, let b):
            guard let a = a.value(values), let b = b.value(values) else { return nil }
            switch sign {
            case "+": return a + b
            case "-": return a - b
            case "*": return a * b
            case "/": return a / b
            default: return pow(a, b)
            }
        }
    }

    /// With each symbol as `write` gives it: its letter, or its number.
    func text(_ write: (String) -> String) -> String {
        switch self {
        case .number(let value): return NumberText.string(value)
        case .symbol(let id): return write(id)
        case .negative(let a): return "−" + a.text(write, above: 3)
        case .function("sqrt", let a): return "√(" + a.text(write) + ")"
        case .function(let name, let a): return name + "(" + a.text(write) + ")"
        case .operation("^", let base, let power):
            let base = base.text(write, above: 5)
            if case .number(let value) = power, value == value.rounded(), (0...9).contains(value) { return base + NumberText.raised(Int(value)) }
            return base + "^(" + power.text(write) + ")"
        case .operation(let sign, let a, let b):
            let strength = self.strength
            // The right side of a minus or a division needs its own parentheses.
            let right = b.text(write, above: sign == "-" || sign == "/" ? strength + 1 : strength)
            return a.text(write, above: strength) + [" + ", " − ", " × ", " / "][Array("+-*/").firstIndex(of: sign)!] + right
        }
    }

    private var strength: Int {
        switch self {
        case .operation("+", _, _), .operation("-", _, _): 1
        case .negative, .operation("*", _, _), .operation("/", _, _): 3
        case .operation: 4
        case .number, .symbol, .function: 6
        }
    }

    private func text(_ write: (String) -> String, above strength: Int) -> String {
        let text = text(write)
        // "−2", "3 × 10⁸" or "P₁ − P₂" is one value, but reads as an operation. And 10⁻⁵ squared would read as 10⁻⁵².
        let isRaised = text.last.map { "⁰¹²³⁴⁵⁶⁷⁸⁹".contains($0) } ?? false
        let isCompound = switch self {
        case .number, .symbol: strength > 1 && (text.hasPrefix("−") || [" − ", " × ", " / "].contains(where: text.contains) || (strength > 4 && (text.contains(" ") || isRaised)))
        default: false
        }
        return self.strength < strength || isCompound ? "(" + text + ")" : text
    }

    private struct Parser {
        let text: [Character]
        var place = 0
        var isAtEnd: Bool { place == text.count }

        mutating func take(_ characters: String) -> Character? {
            guard place < text.count, characters.contains(text[place]) else { return nil }
            place += 1
            return text[place - 1]
        }

        mutating func sum() -> Formula? {
            guard var left = product() else { return nil }
            while let sign = take("+-") {
                guard let right = product() else { return nil }
                left = .operation(sign, left, right)
            }
            return left
        }

        mutating func product() -> Formula? {
            guard var left = signed() else { return nil }
            while let sign = take("*/") {
                guard let right = signed() else { return nil }
                left = .operation(sign, left, right)
            }
            return left
        }

        mutating func signed() -> Formula? {
            if take("-") != nil { return signed().map(Formula.negative) }
            guard let base = single() else { return nil }
            guard take("^") != nil else { return base }
            return signed().map { .operation("^", base, $0) }
        }

        mutating func single() -> Formula? {
            if take("(") != nil {
                guard let inner = sum(), take(")") != nil else { return nil }
                return inner
            }
            let start = place
            while place < text.count, text[place].isLetter || text[place].isNumber || "._".contains(text[place]) { place += 1 }
            let word = String(text[start..<place])
            guard let first = word.first else { return nil }
            if first.isNumber { return Double(word).map(Formula.number) }
            guard take("(") != nil else { return .symbol(word) }
            guard Formula.functions[word] != nil, let inner = sum(), take(")") != nil else { return nil }
            return .function(word, inner)
        }
    }
}
