import Foundation

/// Reads typed answers to fact cards. Small spelling mistakes are fine, as in the amino acid deck, unless the text is
/// another term the student could have meant.
///
/// Words are compared one by one, so "malate dehydrogenase" is never a misspelled "lactate dehydrogenase". Numbers,
/// signs and words of up to four letters must be exact: "phosphofructokinase-2", "complex III" and "−1" are other answers.
/// So is a word with an opposite part, such as "hyper" for "hypo", whether or not any card uses it.
public struct TypedAnswers: Sendable {
    public enum Reading: Hashable, Sendable {
        /// `spelling` is the accepted answer the text stands for, when a small mistake was overlooked.
        case right(spelling: String?)
        case wrong
        /// As close to another term as to the answer, so ask again instead of recording a mistake.
        case unclear
    }

    /// Every word the cards, topics and amino acids use, and `lookalikes`. A word on this list is never a typo of another.
    private let words: Set<String>
    /// The same words by length, to compare only those of similar length.
    private let byLength: [Int: [String]]

    public init(library: CardLibrary, deck: AminoAcidDeck) {
        var texts = library.cards.flatMap { [$0.prompt, $0.answer, $0.explanation] + ($0.typedItem?.acceptedAnswers ?? []) }
        texts += library.syllabus.topics.map(\.name) + deck.aminoAcids.flatMap(\.names)
        self.init(terms: texts)
    }

    /// For a deck that brings its own terms.
    init(terms texts: [String]) {
        words = Set(texts.flatMap(Self.words(in:)) + Self.lookalikes)
        byLength = Dictionary(grouping: words, by: \.count)
    }

    public func read(_ text: String, for item: TypedItem) -> Reading { reader(for: item)(Typed(text)) }

    /// Reads many answers to one card without preparing its answers again.
    package func reader(for item: TypedItem) -> (Typed) -> Reading {
        let accepted = item.acceptedAnswers.map { Accepted(answer: $0, form: Form(Self.normalized($0))) }
        return { read($0, accepted) }
    }

    /// Text ready to compare, with what is left when an article or an abbreviation in parentheses is set aside.
    package struct Typed: Sendable {
        fileprivate let whole: Form, withoutArticle: Form?, term: Form?, abbreviation: Form?

        package init(_ text: String) {
            let text = normalized(text)
            whole = Form(text)
            withoutArticle = TypedAnswers.withoutArticle(text).map(Form.init)
            // "myoglobin (mb)"
            if text.hasSuffix(")"), let open = text.lastIndex(of: "("), open > text.startIndex {
                let before = text[..<open].trimmingCharacters(in: .whitespaces)
                term = Form(TypedAnswers.withoutArticle(before) ?? before)
                abbreviation = Form(String(text[text.index(after: open)...].dropLast()))
            } else {
                (term, abbreviation) = (nil, nil)
            }
        }
    }

    fileprivate struct Form: Sendable {
        let text: String, parts: [String], letters: String, isWords: Bool, value: String?
        init(_ text: String) {
            value = TypedAnswers.value(text)
            (self.text, parts) = (text, TypedAnswers.parts(text))
            letters = text.filter { $0 != " " }
            isWords = letters.allSatisfy(\.isLetter)
        }
    }

    private struct Accepted { let answer: String, form: Form }

    private func read(_ typed: Typed, _ accepted: [Accepted]) -> Reading {
        let whole = read(typed.whole, accepted)
        if case .right = whole { return whole }
        if let rest = typed.withoutArticle {
            let reading = read(rest, accepted)
            if reading != .wrong { return reading }
        }
        // Both must be answers to this card, and the abbreviation exactly.
        if let term = typed.term, let abbreviation = typed.abbreviation, read(abbreviation, accepted) == .right(spelling: nil) {
            let reading = read(term, accepted)
            if reading != .wrong { return reading }
        }
        return whole
    }

    private func read(_ typed: Form, _ accepted: [Accepted]) -> Reading {
        if accepted.contains(where: { $0.form.text == typed.text }) { return .right(spelling: nil) }
        guard !typed.parts.isEmpty else { return .wrong }
        if let value = typed.value, accepted.contains(where: { $0.form.value == value }) { return .right(spelling: nil) }
        // Only spaces and hyphens differ.
        if accepted.contains(where: { $0.form.parts == typed.parts }) { return .right(spelling: nil) }
        if typed.isWords, accepted.contains(where: { $0.form.letters == typed.letters }) { return .right(spelling: nil) }
        let readings = accepted.compactMap { candidate in
            misspelling(typed.parts, of: candidate.form.parts).map { (answer: candidate.answer, $0.edits, $0.isUnclear) }
        }
        guard let best = readings.min(by: { ($0.2 ? 1 : 0, $0.1) < ($1.2 ? 1 : 0, $1.1) }) else { return .wrong }
        // With no slip at all, only a plural differs.
        return best.2 ? .unclear : .right(spelling: best.1 == 0 ? nil : best.answer)
    }

    /// Names that start with the letter A, not the article.
    private static let namesWithA: Set<String> = [
        "a site", "a band", "a antigen", "a chain", "a wave", "a tubule", "a form", "a fiber", "a delta", "a dna", "a kinase",
    ]

    private static func withoutArticle(_ text: String) -> String? {
        guard !namesWithA.contains(text), let article = ["in the ", "the ", "an ", "a "].first(where: text.hasPrefix) else { return nil }
        return String(text.dropFirst(article.count))
    }

    /// `nil` when the text is too far off, or is itself another term.
    private func misspelling(_ typed: [String], of answer: [String]) -> (edits: Int, isUnclear: Bool)? {
        guard typed.count == answer.count else { return nil }
        var total = 0, isUnclear = false
        // A plural is the same term, whether or not the cards use it.
        for (word, target) in zip(typed, answer) where word != target {
            // Quick to check, and true of almost every pair: two slips change at most four bytes.
            guard abs(word.utf8.count - target.utf8.count) <= 4 else { return nil }
            if Self.isPlural(word, target) { continue }
            let allowed = Self.allowance(word, target)
            guard allowed > 0, abs(word.count - target.count) <= allowed else { return nil }
            let distance = edits(word, target)
            guard distance <= allowed else { return nil }
            total += distance
            guard !isKnown(word), !endsInAnotherWord(word, target), !Self.addsOrDropsPrefix(word, target) else { return nil }
            switch Self.anotherForm(word, target, distance) {
            case .different: return nil
            case .unsure: isUnclear = true
            case .same: break
            }
            for opposite in opposites(of: target) {
                let away = edits(word, opposite.word)
                guard away >= distance, !Self.isPlural(word, opposite.word) else { return nil }
                isUnclear = isUnclear || (opposite.asksWhenEven && away == distance)
            }
            isUnclear = isUnclear || Self.isEveryday(word) || hasRival(word, target, distance)
        }
        // Two slips in all, as in one long amino acid name.
        return total <= 2 ? (total, isUnclear) : nil
    }

    /// A real term, in the singular or the plural.
    private func isKnown(_ word: String) -> Bool {
        words.contains(word) || words.contains(word + "s") || (word.last == "s" && words.contains(String(word.dropLast())))
    }

    /// A word a phone may put in place of a slip, or a term with another meaning that nobody would mix up with the answer.
    private static func isEveryday(_ word: String) -> Bool {
        everyday.contains(word) || (word.last == "s" && everyday.contains(String(word.dropLast())))
    }

    private static func isPlural(_ a: String, _ b: String) -> Bool {
        min(a.count, b.count) > 2 && a.allSatisfy(\.isLetter) && b.allSatisfy(\.isLetter) && (a == b + "s" || a + "s" == b)
    }

    /// Whether both end in different known words after the same start, as "phosphocreatinine" and "phosphocreatine" do.
    private func endsInAnotherWord(_ word: String, _ target: String) -> Bool {
        let shared = zip(word, target).prefix { $0 == $1 }.count
        return (0..<shared).contains { cut in
            let (a, b) = (String(word.dropFirst(cut + 1)), String(target.dropFirst(cut + 1)))
            // "intrcellular" ends in "cellular" only because a letter is missing.
            return words.contains(a) && words.contains(b) && !a.hasSuffix(b) && !b.hasSuffix(a)
        }
    }

    /// Word parts that turn a term into its opposite or into a different kind of thing.
    private static let opposing: [[String]] = [
        ["hypo", "hyper"], ["inter", "intra", "extra"], ["macro", "micro"], ["oxy", "deoxy"], ["endo", "exo"], ["blast", "clast"],
        ["philic", "phobic"], ["philia", "phobia"], ["phile", "phobe"], ["tropic", "trophic"], ["anabol", "catabol"], ["apo", "holo"],
        // Chemical groups and bonds between carbons.
        ["anoic", "enoic", "ynoic"], ["anoate", "enoate"], ["anoyl", "enoyl"], ["amide", "amine", "imide", "imine"], ["amido", "amino", "imido", "imino"],
        ["methyl", "ethyl"], ["hydroxy", "hydro", "peroxy"], ["carboxy", "carbonyl"], ["gluco", "glyco"], ["conduct", "induct"], ["hemi", "hemo", "homo"],
    ]
    private static let opposingPrefixes: [[String]] = [
        ["de", "re"], ["ex", "in"], ["ex", "im"], ["pico", "nano", "micro", "milli", "centi", "deci", "kilo", "mega", "giga"],
        [
            "one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve", "thirteen", "fourteen", "fifteen", "sixteen",
            "seventeen", "eighteen", "nineteen", "twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety", "hundred", "thousand",
        ],
    ]
    /// How many of a group: "phosphodiester" and "hexadecanoic". They count at the start of a word, or before another word.
    private static let amounts = ["mono", "di", "bi", "tri", "tetra", "penta", "hexa", "hepta", "octa", "nona", "deca", ""]
    /// An enzyme and its sugar, bonds between carbons, ions, and nucleosides and nucleotides.
    private static let opposingEndings: [[String]] = [
        ["ase", "ose"], ["ane", "ene", "yne"], ["ate", "ite", "ide"], ["ine", "ide"], ["oside", "otide"], ["anol", "anal", "anone"], ["yl", "ylene"],
    ]

    /// The word with each opposing part exchanged. `asksWhenEven` is for parts whose loss leaves real doubt: "hyptonic".
    private func opposites(of word: String) -> [(word: String, asksWhenEven: Bool)] {
        var found: [(String, Bool)] = []
        func exchange(_ groups: [[String]], _ asks: Bool, _ range: (String) -> Range<String.Index>?) {
            for group in groups {
                for part in group {
                    guard let place = range(part) else { continue }
                    found += group.filter { $0 != part }.map { (word.replacingCharacters(in: place, with: $0), asks) }
                }
            }
        }
        exchange(Self.opposing, true) { word.range(of: $0) }
        exchange(Self.opposingPrefixes, false) { word.range(of: $0, options: .anchored) }
        exchange([Self.amounts], false) { amount in
            guard !amount.isEmpty, let place = word.range(of: amount) else { return nil }
            return place.lowerBound == word.startIndex || words.contains(String(word[place.upperBound...])) ? place : nil
        }
        let stem = word.hasSuffix("s") ? word.dropLast() : word[...]
        exchange(Self.opposingEndings, false) { stem.range(of: $0, options: [.anchored, .backwards]) }
        return found
    }

    /// "Unsaturated" and "saturated".
    private static func addsOrDropsPrefix(_ word: String, _ target: String) -> Bool {
        ["un", "in", "im", "ir", "an", "de", "co", "re", "non", "pre", "dis", "mis", "sub", "dia"].contains { word == $0 + target || target == $0 + word } || word == "a" + target
    }

    private enum Change { case same, unsure, different }

    /// Endings that make another term: an enzyme, a salt, a sugar, an alcohol, a process or a field.
    private static let endings = ["ase", "ate", "ine", "in", "an", "ose", "ol", "one", "ide", "ite", "ane", "ene", "esis", "etics", "ic"]

    /// Whether the text differs from the answer in a way that makes other terms: a first "a" or its ending.
    private static func anotherForm(_ word: String, _ target: String, _ distance: Int) -> Change {
        /// The longest ending, in the singular.
        func ending(_ word: String) -> String? {
            endings.filter { word.hasSuffix($0) || word.hasSuffix($0 + "s") }.max { $0.count < $1.count }
        }
        let (typed, own) = (ending(word), ending(target))
        if let typed, typed != own {
            // An enzyme is not its salt: "pyruvase". Another letter could still be a slip, as in "glycin" or "carnitane", so ask.
            if own != nil { return distance > 1 || Set([typed, own]) == ["ase", "ate"] ? .different : .unsure }
            // The answer has only gained an ending: "hypothalamic".
            if typed != "in", typed != "an" { return .different }
        }
        // "mylase" for "amylase" is likely a slip, but "diabatic" is not "adiabatic".
        return target == "a" + word ? .unsure : .same
    }

    /// Whether another term is at least as close to what was typed.
    private func hasRival(_ word: String, _ target: String, _ distance: Int) -> Bool {
        (word.count - distance...word.count + distance).contains { length in
            (byLength[length] ?? []).contains {
                $0 != target && !Self.isPlural($0, target) && $0.count > 4 && edits(word, $0) <= distance
            }
        }
    }

    /// Letters that each stand for something: a base sequence, a formula or an abbreviation. One letter off is something else.
    private static func isCode(_ word: String) -> Bool {
        word.allSatisfy { "acgtu".contains($0) } || !word.contains { "aeiouyαβγδω".contains($0) }
            || ["nadph", "gapdh", "hmgcoa", "rcooh", "hcooh", "rconh", "rnapii"].contains(word)
    }

    /// As in the amino acid deck: one mistake, or two in a long word. Short words and anything with a digit or sign have none.
    private static func allowance(_ word: String, _ target: String) -> Int {
        guard word.allSatisfy(\.isLetter), target.allSatisfy(\.isLetter), min(word.count, target.count) > 4, !isCode(word), !isCode(target) else { return 0 }
        return min(word.count, target.count) >= 10 ? 2 : 1
    }

    /// One way to write each answer: "+ 1" is "+1", "5.7kJ / mol" is "5.7 kj/mol", "ΔG < 0" is "δg<0" and "B-3" is "b3".
    static func normalized(_ text: String) -> String {
        var folded = String(text.lowercased().map { sameCharacter[$0] ?? $0 }).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        while folded.last == "." { folded.removeLast() }
        let plain = Array(notation(folded))
        var out: [Character] = []
        /// "B", "GLUT" or "Fe", but not a longer word: "glucose 6-phosphate" keeps its space.
        func endsInShortWord() -> Bool {
            let letters = out.reversed().prefix(while: \.isLetter).count
            return (1...4).contains(letters) && (letters == out.count || !out[out.count - letters - 1].isNumber)
        }
        for (index, character) in plain.enumerated() {
            let next = index + 1 < plain.count ? plain[index + 1] : nil
            if character == " ", let next, let last = out.last {
                if "<>=/≥≤".contains(last) || "<>=/≥≤".contains(next) { continue }
                if "+-".contains(last), next.isNumber, out.count == 1 || out[out.count - 2] == " " { continue }
                if last.isNumber, "+-".contains(next), index + 2 == plain.count { continue }
            }
            if character == " " || character == "-", next?.isNumber == true, endsInShortWord() {
                // "x-4" is times −4, not "x4".
                if character == " " || out != ["x"] { continue }
            }
            out.append(character)
        }
        var result = String(out)
        for ending in ["/mole", " per mole", " per mol"] where result.hasSuffix(ending) { result = result.dropLast(ending.count) + "/mol" }
        guard result.contains(where: isDigit) else { return result }
        // A number and what follows it, so this holds for every unit: "15cm" is "15 cm".
        return result.replacing(#"(?<![^\s=<>≥≤~(])([+-]?(?:\d[\d.,]*|\.\d+)(?:×10)?(?:\^-?\d+)?)(?=[\p{L}°%])"#, with: "$1 ")
    }

    /// The number in normalized text without what doesn't change it: "about", a zero at either end and a spelled-out unit.
    /// `nil` for text that isn't a number. Compare two of these only for equality.
    private static func value(_ text: String) -> String? {
        let number = text.replacing(#"^(?:about|around|approximately|approx\.?|roughly|~|≈) ?(?=[+-]?\.?\d)"#, with: "")
        guard number.range(of: #"^[+-]?\.?\d"#, options: .regularExpression) != nil else { return nil }
        var value = number.replacing(#"(?<![\w.,])\.(?=\d)"#, with: "0.")
            .replacing(#"(?<![\d.])(\d[\d,]*)\.0+(?![\d.])"#, with: "$1")
            .replacing(#"(?<![\d.])(\d[\d,]*\.\d*[1-9])0+(?![\d.])"#, with: "$1")
        // Most units are already symbols.
        guard value.range(of: #"\p{L}{3}| uf| m s"#, options: .regularExpression) != nil else { return value }
        for (pattern, symbol) in units { value = value.replacing(pattern, with: symbol) }
        return value
    }

    /// Only units whose symbol means nothing else once capitals are gone: "cm" is also centimorgans, "m" molar, "n" normal and "d" days.
    private static let units: [(pattern: String, symbol: String)] = [
        ("kilojoules?", "kj"), ("joules?", "j"), ("kilocalories?", "kcal"), ("millivolts?", "mv"), ("electron[ -]?volts?", "ev"), ("volts?", "v"),
        ("millilit(?:er|re)s?", "ml"), ("lit(?:er|re)s?", "l"), ("kilograms?", "kg"), ("grams?", "g"), ("ohms?", "ω"), ("microfarads?", "μf"), ("uf", "μf"),
        ("atmospheres?", "atm"), ("per ?cent", "%"), ("degrees?", "°"),
    ].map { (#"(?<=\d )"# + $0.0 + #"(?!\p{L})"#, $0.1) } + [
        (#"(?<=\d )(?:meters?|metres?|m)(?: per |/)(?:seconds?|sec|s)$"#, "m/s"), (#"(?<=\d )m s(?:\^-1|-1|1)$"#, "m/s"),
        (#"(?<=\d )(?:newtons?|n)(?: per |/)(?:coulombs?|c)$"#, "n/c"),
        (#"(?<= l| ml)(?:(?: per |/)(?:minutes?|min)|[ ·]min(?:\^-1|-1|1))$"#, "/min"),
        (#"(?<=\d )(?:moles?|mol)(?:(?: per |/)(?:liters?|litres?|l)|[ ·]l(?:\^-1|-1|1))$"#, "mol/l"), (#"(?<= kj| kcal)(?: per |/)moles?$"#, "/mol"), (#"(?<= kj| kcal)[ ·]mol(?:\^-1|-1|1)$"#, "/mol"),
    ]

    private static let sameCharacter: [Character: Character] = [
        "−": "-", "–": "-", "—": "-", "‐": "-", "‑": "-", "’": "'", "′": "'", "∆": "δ", "µ": "μ",
    ]
    private static let superscripts: [Character: Character] = Dictionary(uniqueKeysWithValues: zip("⁰¹²³⁴⁵⁶⁷⁸⁹⁺⁻ⁿ", "0123456789+-n"))
    private static let subscripts: [Character: Character] = Dictionary(uniqueKeysWithValues: zip("₀₁₂₃₄₅₆₇₈₉₊₋ₐ", "0123456789+-a"))
    private static func isDigit(_ character: Character) -> Bool { ("0"..."9").contains(character) }

    /// One notation for the same value or formula. An exponent keeps its "^", so "10^-7" is never "10-7", nor "2⁴" "24".
    /// A charge and a subscript lose their mark: "Ca²⁺" is "ca2+" and "H₂O" is "h2o".
    private static func notation(_ text: String) -> String {
        var text = plainScripts(text)
        if text.contains("d") || text.contains("δ") {
            text = text.replacing(#"(?<!\p{L})(?:delta|δ)[ -]?(?=[a-z](?!\p{L}))"#, with: "δ")
                .replacing(#"(?<![\p{L}\d])d(?=[gh](?![\p{L}\d]))"#, with: "δ")
        }
        guard text.contains(where: { isDigit($0) || $0 == "^" }) else { return text }
        for (pattern, plain) in [
            (#"\s*(?:\^|\*\*)\s*"#, "^"),
            (#"\^[({]([+-]?\w+[+-]?)[)}]"#, "^$1"),
            // A mass number, as in "²³⁴Th".
            (#"(?<![\w)\]'])\^"#, ""),
            // A charge, as in "Ca^2+" and "CN^-".
            (#"([a-z)\]]\d*)\^(\d*[+-])(?!\w)"#, "$1$2"),
            (#"\^([+-])(?!\w)"#, "$1"),
            (#"(?<=\d)\s*[x×*·⋅∙]\s*(?=\.?\d)"#, "×"),
            (#"(?<![\w.,^])(\d[\d,]*(?:\.\d+)?|\.\d+)e([+-]?\d+)"#, "$1×10^$2"),
            (#"(?<=\d\^)\+(?=\d)"#, ""),
            (#"(?<![\w.,×^])1×10\^"#, "10^"),
            (#"^(about |= ?)?(?:minus|negative) (?=\.?\d)"#, "$1-"),
            (#"^(about |= ?)?(?:plus|positive) (?=\.?\d)"#, "$1+"),
        ] { text = text.replacing(pattern, with: plain) }
        return text
    }

    /// "x²" is "x^2" and "H₂" is "h2". `notation` then tells powers, charges and mass numbers apart.
    private static func plainScripts(_ text: String) -> String {
        guard text.contains(where: { superscripts[$0] != nil || subscripts[$0] != nil }) else { return text }
        var out = "", last: Character = " "
        for character in text {
            if let raised = superscripts[character] {
                out += superscripts[last] == nil ? "^" : ""
                out.append(raised)
            } else if let lowered = subscripts[character] {
                // Two numbers, as in "²³⁴₉₀Th".
                out += out.last.map(isDigit) == true && subscripts[last] == nil ? "_" : ""
                out.append(lowered)
            } else {
                out.append(character)
            }
            last = character
        }
        return out
    }

    /// Splits at spaces, and at hyphens inside a term. The minus in "-30.5" or "h-" belongs to the answer.
    static func parts(_ normalized: String) -> [String] {
        let characters = Array(normalized)
        func isTerm(_ index: Int) -> Bool { characters.indices.contains(index) && (characters[index].isLetter || characters[index].isNumber) }
        let spaced = characters.indices.map { characters[$0] == "-" && isTerm($0 - 1) && isTerm($0 + 1) ? " " : characters[$0] }
        return String(spaced).split(separator: " ").map(String.init)
    }

    package static func words(in text: String) -> [String] {
        text.lowercased().split { !$0.isLetter }.map(String.init).filter { $0.count > 4 }
    }

    /// Everyday words one or two letters from an answer. Not misspellings, so ask again.
    package static let everyday: Set<String> = Set("""
        abject abort acquiescence aerial agonal aired allege altruist amove amplicative anent annal annual anton apace application \
        applicative argent aristae arriage article assistance baboo backyard bagger banishment barge barger belie bellow bender berth \
        biases biographic biographical birch bites blandness blips bloody bloom bloop bobble bodier border bowling braid brail brainy \
        braze brian bridged bridget bridle broiling bruin bruit bubble bugger burnishment cable calor capita capitol caption captivation \
        cardo cardon carest cargo carlo carnal carob carousal carriage carson cartier carton casing cassation caution cello censer \
        centralized chaped charnel chinks chore chucking chunky chunter clause claw clays clement clerically clipped clips cloture \
        cobble cogon colate colorization compact complimentary conclave condemnation conditioner confiscation confiscatory conformist \
        confutation congressional conjuration consecration conservatoire conservator consternation controller convolute cordon \
        corrugation cosmically courter coward crane cranes crape crave crazy creative crept croup crusta cubeb cumber currier decree \
        deferential deformational deformative delia della demotion depravation deprecation derive deter determinist dilection dinner \
        disgracement displayed distracting diverting dividend doable docker docket dorty doublet douter draft ducks earned earning \
        editing elative elections elector electorial electrician emption enforcement envelopment eradiation erectus estate exciting \
        excommunication explicative fable factionalism factive factory falsie fandom farce fasten fatherland feaster federation fender \
        filate finity fixture flange flaps flies flipper fontal footy foray forby forceps forge forky format formative formlessness \
        foster fought fractionalism frolic froward fruity furnishment gable gainer gamba gammy gander gemma generalist generic gentes \
        gibing ginger girth glaad glade gloss gobble grader grain grand grande grate grater grave greaser greeter grift grout gules \
        gutturally hadden haired hairs haplessness harmlessness hatter headlessness hearty heedlessness hence henley henny henri hinter \
        hobble hornlessness howard hullock humane hunks iconic identify imager imago implication implicative imprecision impressionist \
        incense incrimination indiction inferential infirmation influencer infuriation instigative institutionalist instructive \
        intensify interferer intern intersession interstation invent invented inverter invested investor issue jester jeter jigger \
        jobble joist justificative kevin lament lance largess largo larker latest lation lawyer leapt leash legion lenten libration \
        lifter lipped literal livery loaming lobed locum locust looming looping looting lumber lutation lyndon malar malice malik mamma \
        manal manga manila manna manta mantic martial masher masker massive masted mastery matins matte matted matting mayer medicated \
        meeter melter melvin menacement mender meteor meteors metier metro meyer midden minter minuet mirrory mirth misorder \
        misplacement misplay mitigation mitre mohel moralization morganic motatory motel motherland mothery mounter mouther mullion \
        multure muster mutter mylar mystification nation natter naught neath nester nicety nidal nifty nightward nobility nonattention \
        norah norman norward notation notelessness notes nougat odium oligarch onion operationist orignal orion orographic ought ouster \
        outed outre outride outsize paint paints pament partible pastern patents patio patrix patten pelta penetration penten percept \
        perishment personating pester petals peter petre petrification phrase piercent player podium pointy poker polishment ponds \
        popularization portor poser poster potation powder preceptor preceptual precess presentational priding prima primp print prints \
        prior proceeding profanation profess programmer programmers projectional prompter protean protecting proteic prower prowess \
        pubes pubescence publication publishment punitively putation pyramidale quadrupeds quadruplet quadruplex quantify quinoa rabid \
        racist radium ranid ransom rapacity raped ratel realization reapplication reformational reformative refutation regents \
        relationism relationist remittance remotion renascence render repay replay republication reputation resourced respective rester \
        restrictive retribution revelation revered reverence reverie reversi reverso ridden ridding ridge ridges ridging rifty ringer \
        rogation rotator rotor rulers saltator salutatory sapid sapor savour savoy scenter sculpturally seduction selflessness semen \
        sender sensoria sequencer serialization serment sewen shapy shoal shook shree sighty singey sinkage sinker skate slayer sleek \
        slinger slipped smatter smelt smock smother snape snock solation solitarily somers sought southerland spacer spacy speaks \
        specialization speculation speedy spewed spice spied spock spoliation stagy stater stationery steed steven stinger stoker strass \
        stratus stretchy striplet sturdy sublimed substantial substantiate substantival substantive succession sugary sunder supertonic \
        surfaced swage swale swinger tabla tabled tablet tactic tasted tasty tatter teart tender terebral terror testification thank \
        theocentric thereat therm thirsty thread threw throe thrombi timed tinner transducer transformer transfused transitive \
        translucid transmissive transnational transportation tress trifle trink triolet tripe tripel triplication triply trippet trogger \
        tuber tubers tumescence tunes twicer twigger twitter udder ultraviolent umber uncompleted undoer union upyard vague valor valued \
        valuer vanishment vapid varietal vehicle veiling vender venerability veneration versicle violability violent vison vocalization \
        volta volumed vortex votation vulture wabble wager warden watery wavey waxed waxen wealden willock winner winter wobbly womble \
        wordlessness wrest yearning yester yodel
        """.split(separator: " ").map(String.init))

    /// Real terms a small slip away from others on the exam, for when no card happens to use them.
    package static let lookalikes: [String] = """
        abduction adduction absorption adsorption adenine adenosine afferent efferent aerobic anaerobic aldose aldolase \
        aldosterone alkane alkene alkyne allele amide amine imine amylase amylose amylopectin anabolic catabolic \
        anode cathode aortic atrial androgen antigen antibody arginine arginase axon exon intron basal basic \
        capsid capsule carbonyl carboxyl chromatid chromatin citrate nitrate titrate codon anticodon collagen collagenase \
        competitive noncompetitive uncompetitive creatine creatinine cysteine cystine cytosine cytidine cytosol cytokine \
        depolarization repolarization hyperpolarization diastole systole disaccharide monosaccharide polysaccharide \
        elastin elastase endergonic exergonic endocrine exocrine endocytosis exocytosis endothermic exothermic \
        enthalpy entropy epimer enantiomer isomer enzyme eukaryotic prokaryotic ferritin ferredoxin fructose fructan \
        fumarate furanose pyranose galactose galactase gastrin secretin glucagon glycogen glucan glycan glucose \
        glutamate glutamine glycerol glyceride glyceral glycine glycerin gyrase helicase hepatic heparin hexokinase hexose \
        homologous heterologous hydrate hydride hydroxide hydrolase hydrolyase hydrolysis hydrophilic hydrophobic hypertonic hypotonic \
        hypothalamus thalamus insulin inulin integrin intermembrane intramembrane intermolecular intramolecular isocitrate \
        isoleucine leucine keratin carotene kinase kinesin dynein lactase lactose lactate lactam lactone lectin leptin \
        lipase lipoprotein ligase ligand lyase lysine lysin lysosome ribosome malate malonate maleate maltase maltose mannose mannitol \
        meiosis mitosis melanin melatonin methyl methylene ethyl ethylene mucosa myelin myosin myoglobin hemoglobin nucleotide \
        nucleoside nucleosome nucleus nucleolus osmosis oxidase oxidation reduction oxidant reductant oxytocin palmitate \
        pepsin pepsinogen peptidase phosphatase phosphorylase phosphorylation dephosphorylation phosphate phosphite \
        plasmid plasmin plastid polar primary tertiary quaternary quinary prolactin proline purine pyrimidine pyridine \
        pyruvate reductase renin rennin retinal retinol ribose ribulose saturated unsaturated serine serotonin sucrase sucrose \
        sulfate sulfite sulfide symport antiport uniport synapse synapsis synthase synthetase telomere centromere centrosome \
        testosterone threonine thiamine thymine thymidine thyroxine tyrosine trypsin tropomyosin troponin \
        ubiquinol ubiquinone ubiquitin urease uridine uracil ureter urethra valine vasopressin zymogen \
        activation inactivation deactivation bipolar dipolar nonpolar acyclic cyclic aldohexose aldoheptose aldopentose azide imide imino \
        glutaric glycolaldehyde glyceryl glucoside glycoside hydrogenase maleic citric nitric cytoplast isoelectric isoelectronic \
        intramembranous lepton proton photon neutron ketose ketone aldehyde ferric ferrous anion cation dehydration hydration rehydration \
        phosphonic phosphorus demulsify oxidize reduce reduced positive negative \
        glutarate ketoglutamate phosphocreatinine thiazine symmetric asymmetric sexual asexual biotic abiotic cellular acellular \
        absorb adsorb abduct adduct glucogenic glycogenic \
        demulsification emulsification transamidation transamination methanol ethanol propanal propanol hyperkalemia hypercalcemia \
        repression regression conductance inductance isotonic isotopic translocation translation \
        acceleration deceleration androsterone allylic allelic amidation annular participatory arteriosus abstraction \
        dicarbonate bisphosphonate caval carbonation dicarboxylic cardia cholestanol nondominant recompression compensation \
        connectivity observation cycling phytochrome derivation hydroxybenzene distinction dysfunction distension misplaced \
        ductus anergy endoscope diequatorial erythropoiesis formyl formulation fluorite colic junctional difunctional gastric \
        genera mineralization denitrification denervation genus habitation hypertonia hypophysis intervention isotropic \
        emigration immigration lineage paternal maternal motile motility neurosis neuroses nucleotidase dinucleotide \
        polygynous representation preservation quadrupole quinine radian preference upregulation downregulation germinal \
        transactional virion tunic ubiquitous rectum pion ketal acetal hcooh rconh ether ester diether thioether million \
        billion trillion thirteen thirty fourteen forty fifteen fifty fifth sixteen sixty sixth seventeen seventy seventh \
        eighteen eighty eighth nineteen ninety ninth centimeter centiliter millimeter milliliter micrometer nanometer \
        decimeter deciliter kilometer fibrin fibril fibroin propanone butanol butanal butanone pentanol pentanal hexanol \
        hexanal ethanal methanal acetyl alkyl allyl phenyl phenol transfection transduction transversion transposition \
        conjugation conjunction respiration inspiration expiration refraction reflection diffraction retraction convection \
        conduction connection convention homolysis hemolysis heterolysis hemostasis homeostasis glucogenesis glycogenesis \
        spermatogenesis spermiogenesis ileum ilium metatarsal metacarpal extinction introversion extroversion extraversion \
        introjection projection oppression aggression progression primacy recency mortality morality morbidity acculturation \
        enculturation conformation confirmation molarity molality normality steric stearic linoleic linolenic arachidonic \
        arachidic primase primate prophage prophase epistasis epistaxis hemizygous homozygous matrilineal patrilineal \
        matriarchy patriarchy matrilocal patrilocal isotope isotone hypokalemia hypocalcemia hypernatremia hyponatremia \
        hypercapnia hypocapnia inhibin inhibit aspartate aspartame nitrile nitrite nitride dextran dextrin \
        plural pleural polyp motional oxide hydra glycal foliate unity \
        isotype isotypic isotropy fluorene cetyl allopathic allopathy holosteric lamination axion benzine carbinyl hydrogel \
        hydroquinoline disubstitution digester diploe epitome glycose glycolide glucosidic glycosuria glycosuric gyrate hemodynamic \
        hydrocyanide hyperbolic hypersonic myoelectric kinematic kinetic ligate megalocyte mesocardium mesothermal nucleate osteoclasis \
        palpitate pancreatin stricture synoptic synopsis synopses triamine thiophosphate hyponymous homonymous keratogenic hepatogenic \
        virial biliary cholesteryl contracture atopic hydrophobia hydrophobe electrolyte conductility inductive cytogenesis citrin \
        venous vesicae fibrous fibrillation filtration titration interjection eternal euploid aneuploid haploid diploid triploid \
        tetraploid polyploid myoglobinuria hemoglobinuria butyl propyl pentyl hexyl heptyl octyl benzyl sulfonate sulfinate phosphonate \
        phosphine phosphatide glycinate glutathione gluconate glucuronate galacturonate denitrifying iodic halic chlor cistern amnion \
        reification mineralized hydroiodic propionyl butyryl decanoic dodecanoic \
        carbolate ketene coacervation euchromosome karyoplasmic neurin monovular phasmid polysomous theocentrism autokinesis hypokinesis \
        subluxation oxidate lactid phagocytolysis plasmocyte hydrocyclic atonal azonal imbibition nevus nutation angulation cella tania \
        amnia transportable tonal rotal sonification salinification reduplication triplicative codium glucine glutose astroblast \
        hemicircular kinematically croton enantiomeride dioxime cyclane anomia quinoyl medullate chorda subligation sublevation \
        diabatic sphinganine keratan racemase racemate glocalization epigenesis inductivity nociception hypothalamic niacinamidase peptidoglycanase cohost
        """.split(separator: " ").map(String.init)
}

private extension String {
    func replacing(_ pattern: String, with template: String) -> String {
        replacingOccurrences(of: pattern, with: template, options: .regularExpression)
    }
}

/// Letters to add, remove, change or swap with a neighbor to turn one word into the other.
func edits(_ a: String, _ b: String) -> Int {
    let (a, b) = (Array(a), Array(b))
    guard !a.isEmpty, !b.isEmpty else { return max(a.count, b.count) }
    var rows = [Array(0...b.count)]
    for i in 1...a.count {
        var row = [i]
        for j in 1...b.count {
            var best = min(rows[i - 1][j] + 1, row[j - 1] + 1, rows[i - 1][j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
            if i > 1, j > 1, a[i - 1] == b[j - 2], a[i - 2] == b[j - 1] { best = min(best, rows[i - 2][j - 2] + 1) }
            row.append(best)
        }
        rows.append(row)
    }
    return rows[a.count][b.count]
}
