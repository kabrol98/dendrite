import Foundation

/// Writes numbers the way the app shows them: "0.25", "12,000" and "3 × 10⁸".
public enum NumberText {
    /// At most `digits` significant digits, without zeros that say nothing.
    public static func string(_ value: Double, digits: Int = 3) -> String {
        let value = rounded(value, digits: digits), size = abs(value)
        guard value != 0, value.isFinite else { return "0" }
        let sign = value < 0 ? "−" : ""
        guard size < 1e-3 || size >= 1e5 else {
            return sign + plain(size, decimals: max(0, digits - 1 - exponent(size)))
        }
        let power = exponent(size), lead = plain(rounded(size / pow(10, Double(power)), digits: digits), decimals: digits - 1)
        return sign + (lead == "1" ? "" : lead + " × ") + "10" + raised(power)
    }

    /// The power of ten of the first digit.
    static func exponent(_ value: Double) -> Int {
        // The text is exact, while a logarithm can land just under a whole number.
        Int(String(format: "%.14e", value).split(separator: "e")[1])!
    }

    /// The same number that `string` shows, so a problem is worked out from what the student sees.
    static func rounded(_ value: Double, digits: Int) -> Double {
        value.isFinite ? Double(String(format: "%.\(max(0, digits - 1))e", value))! : value
    }

    static func raised(_ number: Int) -> String {
        String(String(number).map { $0 == "-" ? "⁻" : Array("⁰¹²³⁴⁵⁶⁷⁸⁹")[$0.wholeNumberValue!] })
    }

    private static func plain(_ size: Double, decimals: Int) -> String {
        let text = String(format: "%.\(decimals)f", size).split(separator: ".")
        var whole = String(text[0]), part = text.count > 1 ? String(text[1]) : ""
        while part.last == "0" { part.removeLast() }
        if whole.count > 4 { whole.insert(",", at: whole.index(whole.endIndex, offsetBy: -3)) }
        return part.isEmpty ? whole : whole + "." + part
    }
}

/// A number with what still counts as right. The student types it, so it takes "3e8", "3 x 10^8" and "3 × 10⁸".
public struct NumberAnswer: Hashable, Sendable {
    public enum Tolerance: Hashable, Sendable {
        /// A share of the value: 0.05 is 5%.
        case relative(Double)
        /// In the answer's own unit.
        case absolute(Double)
    }

    public enum Slip: Hashable, Sendable {
        case sign
        /// The right digits with the wrong power of ten, often from a unit that was not converted.
        case powerOfTen
    }

    public enum Reading: Hashable, Sendable {
        case right
        case wrong(Slip?)
        /// Not a number, or in another unit than the one shown. Ask again and record nothing.
        case unclear
    }

    public let value: Double
    /// Empty for a plain number. It is shown beside the field, so it need not be typed.
    public let unit: String
    public let tolerance: Tolerance
    /// How many significant digits `text` has at most.
    let digits: Int

    public init(value: Double, unit: String, tolerance: Tolerance = .relative(0.05), digits: Int = 3) {
        (self.value, self.unit, self.tolerance, self.digits) = (value, unit, tolerance, digits)
    }

    /// "4 × 10⁻³ m"
    public var text: String { NumberText.string(value, digits: digits) + (unit.isEmpty ? "" : " " + unit) }

    /// What she typed, with the unit it was read in: "12" is "12 m/s". One she typed herself isn't added again.
    public func withUnit(_ typed: String) -> String { unit.isEmpty || Self.number(typed) == nil ? typed : typed + " " + unit }

    public func read(_ text: String) -> Reading {
        guard let typed = Self.number(text, unit: unit) else { return .unclear }
        if accepts(typed) { return .right }
        if accepts(-typed) { return .wrong(.sign) }
        // A pH that is off by ten is not a slip in the power of ten.
        if case .relative = tolerance, typed != 0, (-15...15).contains(where: { $0 != 0 && accepts(typed * pow(10, Double($0))) }) { return .wrong(.powerOfTen) }
        return .wrong(nil)
    }

    func accepts(_ typed: Double) -> Bool {
        let allowed = switch tolerance { case .relative(let share): abs(value) * share; case .absolute(let size): size }
        // A little more, so that a value right at the limit does not depend on how it is stored.
        return abs(typed - value) <= allowed * (1 + 1e-9)
    }

    /// Longer than any number that could be meant, even one typed out with all its zeros.
    private static let longest = 120

    /// The number in typed text, with or without this unit after it. `nil` for anything else, and for "3,5", which could
    /// be 3.5 or 35.
    static func number(_ text: String, unit: String = "") -> Double? {
        // Bytes, since counting the characters of a long text takes time.
        guard text.utf8.count <= longest * 4, text.count <= longest else { return nil }
        var rest = plain(text)
        let unit = plain(unit)
        for prefix in ["=", "≈", "~"] where rest.hasPrefix(prefix) { rest.removeFirst() }
        if !unit.isEmpty, isSameUnit(String(rest.suffix(unit.count)), as: unit) { rest.removeLast(unit.count) }
        let pattern = /([+-]?)([0-9]{1,3}(?:,[0-9]{3})+(?:\.[0-9]*)?|[0-9]+\.?[0-9]*|\.[0-9]+)?(?:(?:([x*×·⋅∙])?(10)\^([+-]?[0-9]{1,3}|\([+-]?[0-9]{1,3}\)))|e([+-]?[0-9]{1,3}))?/
        guard !rest.isEmpty, let match = rest.lowercased().wholeMatch(of: pattern) else { return nil }
        let (lead, power) = (match.2, match.5 ?? match.6)
        // "10^5" needs no number in front, but "x10^5", "3 10^5" and "e5" are unfinished.
        let isComplete = lead == nil ? match.4 != nil && match.3 == nil : match.4 == nil || match.3 != nil
        guard isComplete, lead != nil || power != nil else { return nil }
        // Put together as text, so "3e8" is the same number however it was written.
        let digits = lead.map { $0.replacing(",", with: "") } ?? "1", exponent = power.map { $0.filter { $0 != "(" && $0 != ")" } } ?? "0"
        guard let value = Double("\(match.1)\(digits)e\(exponent)"), value.isFinite else { return nil }
        return value
    }

    /// Without spaces, with "^" before a raised number, and with the digits of every script as 0 to 9.
    private static func plain(_ text: String) -> String {
        var out = "", wasRaised = false
        for character in text where !character.isWhitespace {
            if let place = Array("⁰¹²³⁴⁵⁶⁷⁸⁹⁻⁺").firstIndex(of: character) {
                if !wasRaised, out.last != "^" { out.append("^") }
                out.append(Array("0123456789-+")[place])
                wasRaised = true
            } else {
                let scalars = character.unicodeScalars, digit = scalars.count == 1 && scalars.first!.properties.generalCategory == .decimalNumber ? character.wholeNumberValue : nil
                out.append(digit.map { Character(String($0)) } ?? ["−": "-", "–": "-", "—": "-", "µ": "μ"][character] ?? character)
                wasRaised = false
            }
        }
        return out.replacing("**", with: "^")
    }

    // MARK: Units

    /// "ml" and "KG" can only mean mL and kg. But "mm" is not mM, and "MV" is not mV.
    private static func isSameUnit(_ typed: String, as unit: String) -> Bool {
        if typed == unit { return true }
        let (a, b) = (parts(typed), parts(unit))
        return a.count == b.count && zip(a, b).allSatisfy { typed, unit in
            // "u" is how μ is often typed.
            let typed = unit.first == "μ" && typed.first == "u" ? "μ" + typed.dropFirst() : typed
            guard typed != unit else { return true }
            guard typed.lowercased() == unit.lowercased(), !realUnits.contains(typed) else { return false }
            // "Mv" may be mega. "Mol" and "Min" can't.
            return typed.first == unit.first || typed.first?.lowercased() != "m" || !realUnits.contains { $0.first == typed.first && $0.lowercased() == typed.lowercased() }
        }
    }

    /// "mL/min" is "mL", "/" and "min".
    private static func parts(_ unit: String) -> [String] {
        unit.reduce(into: []) { parts, character in
            if character.isLetter, parts.last?.last?.isLetter == true { parts[parts.count - 1].append(character) } else { parts.append(String(character)) }
        }
    }

    /// Units as they are written. A text in other letters that is one of these means that one.
    private static let realUnits = Set(["", "T", "G", "M", "k", "d", "c", "m", "μ", "n", "p", "f", "P"].flatMap { prefix in
        ["m", "M", "g", "G", "s", "S", "A", "K", "mol", "N", "J", "W", "V", "C", "F", "T", "t", "L", "Pa", "Hz", "D", "d", "B", "h", "H", "eV", "Ω"].map { prefix + $0 }
    })
}
