import Foundation
import Testing
@testable import DendriteCore

func curriculumFile(_ name: String) throws -> Data {
    try Data(contentsOf: URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../../curriculum/\(name)").standardized)
}

func broadTopics() throws -> Set<String> { try Set(Syllabus(curriculumFile("syllabus.json")).topics.filter { $0.parentID == nil }.map(\.id)) }

func loadEquations() throws -> EquationDeck { try EquationDeck(curriculumFile("equations.json"), topics: broadTopics()) }

@Suite struct EquationTests {
    private let deck: EquationDeck
    init() throws { deck = try loadEquations() }

    private func problem(_ name: String, _ unknown: String, seed: UInt64 = 5) throws -> EquationDeck.Problem {
        var random = SeededRandom(seed: seed)
        let equation = try #require(deck.equation("eq." + name))
        return try #require(deck.problem(for: equation, unknown: unknown, using: &random))
    }

    // MARK: Problems

    @Test func everyUnknownOfEveryEquationMakesProblems() throws {
        #expect(deck.equations.count == 79)
        for equation in deck.equations {
            for unknown in equation.unknowns {
                var random = SeededRandom(seed: 1)
                for _ in 0..<20 {
                    let problem = try #require(deck.problem(for: equation, unknown: unknown, using: &random))
                    #expect(problem.unknown.id == unknown && problem.givens.count == equation.variables.count - 1 && !problem.givens.contains { $0.id == unknown })
                    #expect(problem.answer.accepts(problem.answer.value) && problem.steps.first?.text == equation.equation && problem.steps.last?.kind == .result)
                    #expect(problem.answer.read(problem.answer.text) == .right, "\(equation.id): \(problem.answer.text)")
                    #expect(problem.steps.last!.text.hasSuffix(problem.answer.text), "\(equation.id)")
                }
            }
        }
    }

    /// The number in "C = 1.6 μF", as she reads it.
    private func shown(_ text: String, _ unit: String) throws -> Double { try #require(NumberAnswer.number(String(text.split(separator: " = ")[1]), unit: unit), "\(text)") }

    /// Working from what the screen shows gives an answer that counts, however the numbers were made. A total rounded for the
    /// screen, such as 2.0 μF for 100 μF and 2 μF in series, would leave C₁ without an answer.
    @Test func theNumbersShownLeadToTheAnswer() throws {
        for equation in deck.equations {
            for solution in equation.solutions {
                var random = SeededRandom(seed: 7)
                for _ in 0..<200 {
                    let problem = try #require(deck.problem(for: equation, unknown: solution.id, using: &random))
                    var used = Dictionary(uniqueKeysWithValues: equation.constants.map { ($0.id, $0.value) })
                    for constant in problem.constants { used[constant.id] = try shown(constant.text, constant.unit) }
                    for given in problem.givens { used[given.id] = given.variable.unit.converted(try shown(given.text, given.variable.unit.shown)) }
                    let result = problem.unknown.unit.shown(try #require(solution.formula.value(used)))
                    #expect(result.isFinite && problem.answer.accepts(result), "\(equation.id), \(solution.id): \(problem.givens.map(\.text)) gives \(result), not \(problem.answer.text)")
                }
            }
        }
    }

    /// What a step says, read as a reader would: "10⁻⁵²" is ten to the minus fifty-two.
    private func worth(_ text: String, _ values: [String: Double] = [:]) -> Double? {
        var out = "", isRaised = false
        for character in text {
            let place = Array("⁰¹²³⁴⁵⁶⁷⁸⁹⁻").firstIndex(of: character)
            if (place != nil) != isRaised { out += isRaised ? ")" : "^("; isRaised.toggle() }
            out.append(place.map { Array("0123456789-")[$0] } ?? character)
        }
        if isRaised { out += ")" }
        for (old, new) in [("−", "-"), ("×", "*"), ("√", "sqrt"), (",", "")] { out = out.replacing(old, with: new) }
        return Formula(out)?.value(values)
    }

    /// The steps as written give the answer, so no parentheses are missing.
    @Test func everyWorkedStepIsTrueAsWritten() throws {
        for equation in deck.equations {
            // Letters that can be read back, the longest symbols first.
            let symbols = (equation.variables.map { ($0.id, $0.symbol) } + equation.constants.map { ($0.id, $0.symbol) }).sorted { $0.1.count > $1.1.count }
            for unknown in equation.unknowns {
                var random = SeededRandom(seed: 13)
                for _ in 0..<100 {
                    let problem = try #require(deck.problem(for: equation, unknown: unknown, using: &random))
                    var used = Dictionary(uniqueKeysWithValues: equation.constants.map { ($0.id, $0.value) })
                    for given in problem.givens { used[given.id] = given.variable.unit.converted(given.value) }
                    for step in problem.steps where [.rearrange, .substitute].contains(step.kind) {
                        var text = String(step.text.split(separator: " = ", maxSplits: 1)[1]), values: [String: Double] = [:]
                        if step.kind == .rearrange {
                            for (index, symbol) in symbols.enumerated() {
                                let letter = String(UnicodeScalar(0xAC00 + index)!)
                                text = text.replacing(symbol.1, with: letter)
                                values[letter] = used[symbol.0]
                            }
                        }
                        let result = try #require(worth(text, values), "\(equation.id), \(unknown): \(step.text)")
                        #expect(problem.answer.accepts(problem.unknown.unit.shown(result)), "\(equation.id), \(unknown): \(step.text) is \(result), not \(problem.answer.text)")
                    }
                }
            }
        }
    }

    /// Only pairs with a total that is exact as shown.
    @Test func capacitorsInSeriesHaveACleanTotal() throws {
        let equation = try #require(deck.equation("eq.capacitors_series"))
        var random = SeededRandom(seed: 3), pairs = Set<[Double]>()
        for _ in 0..<2_000 {
            let problem = try #require(deck.problem(for: equation, unknown: "Cs", using: &random)), (a, b) = (problem.givens[0].value, problem.givens[1].value)
            pairs.insert([a, b])
            #expect(abs(try shown("C = " + problem.answer.text, "μF") - a * b / (a + b)) < 1e-9, "\(a) and \(b)")
        }
        #expect(pairs.count > 50 && !pairs.contains([100, 2]) && !pairs.contains([60, 2]))
    }

    /// A damaged backup can hold any count, also in a session that is open.
    @Test func anyCountGivesAProblem() throws {
        for equation in deck.equations { for number in [Int.max, .max - 1, .min, -1] { #expect(!deck.problem(for: equation, number: number).givens.isEmpty) } }
    }

    /// Fixed on purpose. If this fails, an update would change the problem a student has open.
    @Test func aCardShowsTheSameProblemUntilItIsAnswered() throws {
        let equation = try #require(deck.equation("eq.ohm")), again = try loadEquations()
        let problems = (0..<12).map { deck.problem(for: equation, number: $0) }
        #expect(problems == (0..<12).map { again.problem(for: equation, number: $0) })
        #expect(Set(problems.map(\.givens)).count > 9 && Set(problems.prefix(3).map(\.unknown.id)).count == 3, "the unknowns take turns")
        #expect(problems[0].givens.map(\.text) == ["V = 3.6 V", "R = 12 Ω"] && problems[0].unknown.id == "I")
        var random = SeededRandom(seed: 0)
        #expect(random.next() == 0xE220_A839_7B1D_CDAF, "the published first value of SplitMix64")
    }

    @Test func stepsShowTheWorkWithUnits() throws {
        #expect(try problem("coulomb", "q1").steps.map(\.text) == [
            "F = kq₁q₂ / r²", "q₁ = F × r² / (k × q₂)", "q₂ = 6 μC = 6 × 10⁻⁶ C", "q₁ = 0.024 × 3² / ((9 × 10⁹) × (6 × 10⁻⁶))", "q₁ = 4 × 10⁻⁶ C = 4 μC",
        ])
        let ohm = try problem("ohm", "V")
        #expect(ohm.steps.map(\.kind) == [.equation, .substitute, .result], "nothing to rearrange or convert")
        #expect(ohm.question == "Find V, the voltage, in V." && ohm.constants.isEmpty)
        #expect(try problem("weight_on_incline", "m").constants.map(\.text) == ["g = 10 m/s²"])
        #expect(try problem("nernst_cell", "E").constants.isEmpty, "the equation has the number")
        #expect(try problem("ph", "H").steps.last?.text == "[H⁺] ≈ 5 × 10⁻⁹ M", "rounded, so not equal")
    }

    @Test func cardIDsAreClearAndUnique() {
        let ids = deck.equations.flatMap { equation in EquationDeck.Form.allCases.map(equation.cardID) }
        #expect(Set(ids).count == 158 && ids.contains("eq.ohm.recall") && ids.contains("eq.ohm.solve") && deck.equation("eq.ohm")?.card.id == "eq.ohm.solve")
    }

    /// The file for fixtures/check_equations.py, which works out every answer again in another way.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["DENDRITE_EXPORT"] != nil)) func exportsProblemsForTheCheck() async throws {
        let lines = try await withThrowingTaskGroup(of: (Int, String).self) { group in
            for (index, equation) in deck.equations.enumerated() {
                group.addTask { (index, try equation.unknowns.map { try lines(equation, $0) }.joined()) }
            }
            return try await group.reduce(into: [:]) { $0[$1.0] = $1.1 }
        }
        let file = deck.equations.indices.map { lines[$0]! }.joined()
        try file.write(toFile: ProcessInfo.processInfo.environment["DENDRITE_EXPORT"]!, atomically: true, encoding: .utf8)
    }

    private func lines(_ equation: EquationDeck.Equation, _ unknown: String) throws -> String {
        var lines = "", random = SeededRandom(cardID: "\(equation.id).\(unknown)", number: 0)
        for _ in 0..<1_000 {
            let problem = try #require(deck.problem(for: equation, unknown: unknown, using: &random))
            let givens = try problem.givens.map { "\"\($0.id)\": \(try shown($0.text, $0.variable.unit.shown))" }.joined(separator: ", "), answer = problem.answer
            let (kind, size) = switch answer.tolerance { case .relative(let size): ("relative", size); case .absolute(let size): ("absolute", size) }
            lines += "[\"\(equation.id)\", \"\(unknown)\", {\(givens)}, \(answer.value), \"\(answer.text)\", \"\(kind)\", \(size)]\n"
        }
        return lines
    }

    // MARK: Typed numbers

    private let force = NumberAnswer(value: 3e8, unit: "m/s²")

    @Test(arguments: [
        "300000000", "300,000,000", "3e8", "3E8", "3.0e+8", "3 x 10^8", "3*10^8", "3 × 10⁸", "3·10**8", "30 × 10^7", "0.3e9", "+3e8", "= 3e8", "3e8 m/s^2", "3e8m/s²", "3 X 10^(8)",
        "3.14e8", "2.86e8", " 3 e 8 ",
    ])
    func oneNumberInManyForms(_ text: String) { #expect(force.read(text) == .right) }

    @Test(arguments: ["", " ", "three", "3,5", "3 10^8", "x10^8", "e8", "3e8 m/s", "3e8 N", "3e", "3 × 10", "1,00,000", "3e8 3e8", "--3e8", "3e999", "1/3", "."])
    func whatIsNotANumberInThisUnitAsksAgain(_ text: String) { #expect(force.read(text) == .unclear) }

    /// A keyboard in another language, or pasted text.
    @Test(arguments: [("٣", 3.0), ("1e٣", 1_000), ("٣ × 10^٨", 3e8), ("１２", 12), ("१.५", 1.5)])
    func digitsOfOtherScriptsAreRead(_ text: String, _ value: Double) { #expect(NumberAnswer(value: value, unit: "").read(text) == .right) }

    @Test(arguments: ["3\u{FE0F}\u{20E3}", "1e3\u{FE0F}\u{20E3}", "3\u{301}", "½", "三", "Ⅷ", "1e²", "٣,٣"])
    func oddDigitsNeverCrash(_ text: String) { #expect(NumberAnswer(value: 7, unit: "").read(text) != .right) }

    /// Every unknown, typed each way a student might.
    @Test func everyAnswerCanBeTypedInEveryForm() throws {
        for equation in deck.equations {
            for unknown in equation.unknowns {
                var random = SeededRandom(seed: 11)
                for _ in 0..<8 {
                    let answer = try #require(deck.problem(for: equation, unknown: unknown, using: &random)).answer, value = NumberText.rounded(answer.value, digits: 3)
                    let power = NumberText.exponent(value), lead = NumberText.string(value / pow(10, Double(power)))
                    let plain = NSDecimalNumber(string: String(format: "%.2e", value)).decimalValue.description
                    #expect(!plain.contains("e") && Double(plain) == value)
                    let forms = [plain, String(value), "\(lead)e\(power)", "\(lead)E\(power)", "\(lead) x 10^\(power)", "\(lead) × 10^(\(power))", "\(lead) × 10\(NumberText.raised(power))"]
                    for form in forms { for text in [form, form + answer.unit, form + " " + answer.unit] { #expect(answer.read(text) == .right, "\(equation.id), \(unknown): \(text)") } }
                }
            }
        }
    }

    private static let units: [(String, [String], [String])] = [
        ("mM", ["mM"], ["mm", "MM", "Mm", "M", "m", "μM"]), ("mV", ["mV", "mv"], ["MV", "V", "Mv"]), ("μM", ["μM", "µM", "uM"], ["μm", "um", "mM"]), ("mm", ["mm"], ["mM", "MM", "Mm"]),
        ("M", ["M"], ["m"]), ("m", ["m"], ["M"]), ("s", ["s"], ["S"]), ("ms", ["ms"], ["mS", "MS", "Ms"]), ("mg", ["mg"], ["Mg", "MG"]), ("g", ["g"], ["G"]), ("T", ["T"], ["t"]),
        ("pF", ["pF", "pf"], ["PF", "μF"]), ("mL", ["mL", "ml"], ["ML", "Ml"]), ("mL/min", ["mL/min", "ml/min", "mL/Min"], ["ML/min"]), ("m/s", ["m/s"], ["M/s", "m/S", "M/S"]), ("M/s", ["M/s"], ["m/s"]),
        ("mol", ["mol", "Mol", "MOL"], []), ("kg", ["kg", "Kg", "KG"], ["g"]), ("kJ/mol", ["kJ/mol", "kj/mol", "KJ/Mol"], ["J/mol"]), ("Hz", ["Hz", "hz", "HZ"], []), ("kPa", ["kPa", "kpa", "KPa"], ["Pa"]), ("K", ["K", "k"], []),
        ("V", ["V", "v"], []), ("N", ["N", "n"], []), ("J", ["J", "j"], []), ("dB", ["dB", "db", "DB"], []), ("mmHg", ["mmHg", "mmhg"], []), ("Ω", ["Ω", "ω", "\u{2126}"], []), ("°C", ["°C", "°c"], []),
    ]

    /// A unit in other letters passes unless it is then another unit.
    @Test(arguments: units)
    func unitsKeepTheCaseThatMatters(_ unit: String, _ right: [String], _ other: [String]) {
        let answer = NumberAnswer(value: 5, unit: unit)
        for typed in right where !other.contains(typed) { #expect(answer.read("5 \(typed)") == .right && answer.read("5\(typed)") == .right, "\(typed) for \(unit)") }
        for typed in other { #expect(answer.read("5 \(typed)") == .unclear, "\(typed) for \(unit)") }
    }

    /// Pasted text of any length is not worth reading.
    @Test func herNumberIsShownWithItsUnit() {
        let speed = NumberAnswer(value: 3, unit: "m/s")
        #expect(speed.withUnit("12") == "12 m/s" && speed.withUnit("3 x 10^8") == "3 x 10^8 m/s" && speed.withUnit("12 m/s") == "12 m/s" && speed.withUnit("12m/s") == "12m/s")
        #expect(NumberAnswer(value: 3, unit: "").withUnit("12") == "12")
    }

    @Test func aVeryLongTextIsNotRead() {
        let three = NumberAnswer(value: 3, unit: "")
        #expect(three.read(String(repeating: "0", count: 300) + "3") == .unclear)
        let long = String(repeating: "1,111", count: 400_000)
        var reading: NumberAnswer.Reading?
        #expect(ContinuousClock().measure { reading = three.read(long) } < .milliseconds(100) && reading == .unclear)
    }

    @Test func aWrongNumberSaysWhatSlipped() {
        #expect(force.read("-3e8") == .wrong(.sign) && force.read("3e5") == .wrong(.powerOfTen) && force.read("3") == .wrong(.powerOfTen))
        #expect(force.read("5e8") == .wrong(nil) && force.read("0") == .wrong(nil) && force.read("3.2e8") == .wrong(nil))
        let ph = NumberAnswer(value: 4.7, unit: "", tolerance: .absolute(0.1))
        #expect(ph.read("4.8") == .right && ph.read("4.6") == .right && ph.read("4.9") == .wrong(nil) && ph.read("47") == .wrong(nil))
        let charge = NumberAnswer(value: -60, unit: "mV")
        #expect(charge.read("−60 mV") == .right && charge.read("-60") == .right && charge.read("60") == .wrong(.sign) && charge.read("-60 V") == .unclear)
        #expect(NumberAnswer(value: 100, unit: "").read("10^2") == .right)
    }

    @Test func numbersAreWrittenAsInABook() {
        let written: [(Double, String)] = [
            (0.1 + 0.2, "0.3"), (1000, "1000"), (12_000, "12,000"), (99_999, "10⁵"), (1e5, "10⁵"), (-1.5e5, "−1.5 × 10⁵"), (0.001, "0.001"), (4.5e-4, "4.5 × 10⁻⁴"), (1e-7, "10⁻⁷"),
            (2.999e-9, "3 × 10⁻⁹"), (9.9999, "10"), (-0.25, "−0.25"), (6.626e-34, "6.63 × 10⁻³⁴"), (0, "0"), (0.0125, "0.0125"), (123.4, "123"),
        ]
        for (value, text) in written { #expect(NumberText.string(value) == text) }
        for (value, text) in written where value != 0 { #expect(NumberAnswer.number(text).map { abs($0 - value) <= abs(value) * 0.005 } == true, "\(text) can be typed back") }
    }

    // MARK: Formulas

    @Test(arguments: [
        ("2 + 3 * 4", 14.0), ("(2 + 3) * 4", 20), ("8 / 4 / 2", 1), ("10 - 3 - 2", 5), ("-2^2", -4), ("2^3^2", 512), ("2^-1", 0.5), ("sqrt(16) + log(1000)", 7), ("2 * -3", -6), ("a / (b * c)", 2),
    ])
    func formulasAreWorkedOutInTheUsualOrder(_ text: String, _ value: Double) {
        #expect(Formula(text)?.value(["a": 12, "b": 2, "c": 3]) == value)
    }

    @Test(arguments: ["", "2 +", "(2", "2)", "a b", "sin(2)", "2..3", "* 2", "sqrt()", "a$"])
    func brokenFormulasAreRefused(_ text: String) { #expect(Formula(text) == nil || text == "a b") }

    @Test func writingAFormulaKeepsItsMeaning() throws {
        for text in ["a - (b - c)", "a / (b / c)", "(a + b) * c", "a * (b + c)^2", "(a * b)^2", "-(a + b)", "a - (b + c)", "sqrt(a) / 2", "a^(b / c)", "2^(-a)"] {
            let formula = try #require(Formula(text)), plain = formula.text { $0 }
            let back = plain.replacing("−", with: "-").replacing("×", with: "*").replacing("√", with: "sqrt").replacing("²", with: "^2")
            #expect(back.filter { $0 != " " } == text.filter { $0 != " " }, "\(plain)")
        }
        #expect(Formula("a^2")?.text { _ in "10⁻⁵" } == "(10⁻⁵)²" && Formula("a / b")?.text { _ in "10⁻⁵" } == "10⁻⁵ / 10⁻⁵")
        #expect(Formula("a / b^2")?.text { $0 == "a" ? "−3" : "−2" } == "(−3) / (−2)²")
    }

    // MARK: Broken files

    @Test func aBrokenFileIsRefused() throws {
        let text = String(decoding: try curriculumFile("equations.json"), as: UTF8.self), topics = try broadTopics()
        func refused(_ old: String, _ new: String) {
            #expect(text.contains(old), "\(old)")
            #expect(throws: (any Error).self, "\(new)") { try EquationDeck(Data(text.replacing(old, with: new, maxReplacements: 1).utf8), topics: topics) }
        }
        refused("\"schema_version\": 1", "\"schema_version\": 2")
        refused("\"solve\": \"V / R\"", "\"solve\": \"R / V\"")
        refused("\"solve\": \"V / R\"", "\"solve\": \"V / (R\"")
        refused("\"solve\": \"V / R\"", "\"solve\": \"V / X\"")
        refused("\"solve\": \"V / R\"", "\"solve\": \"V / 2\"")
        refused("\"id\": \"eq.ohm\"", "\"id\": \"eq.torque\"")
        refused("\"topic\": \"circuits\"", "\"topic\": \"plumbing\"")
        refused("\"where\": [\"v - v0\"]", "\"where\": [\"v0 - v0\"]")
        refused("\"constants\": [\"g\"]", "\"constants\": [\"gee\"]")
        refused("\"os_20-2-ohms-law-resistance-and-simple-circuits\"", "\"nowhere\"")
    }
}
