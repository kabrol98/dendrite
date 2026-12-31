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
        words = Set(texts.flatMap(Self.words(in:)) + Self.lookalikes)
        byLength = Dictionary(grouping: words, by: \.count)
    }

    public func read(_ text: String, for item: TypedItem) -> Reading { reader(for: item)(text) }

    /// Reads many answers to one card without preparing its answers again.
    package func reader(for item: TypedItem) -> (String) -> Reading {
        let accepted = item.acceptedAnswers.map { answer in
            let text = Self.normalized(answer)
            return Accepted(answer: answer, text: text, parts: Self.parts(text), letters: text.filter { $0 != " " })
        }
        return { read(Self.normalized($0), accepted) }
    }

    private struct Accepted { let answer, text: String, parts: [String], letters: String }

    private func read(_ typed: String, _ accepted: [Accepted]) -> Reading {
        if accepted.contains(where: { $0.text == typed }) { return .right(spelling: nil) }
        let parts = Self.parts(typed)
        guard !parts.isEmpty else { return .wrong }
        // Only spaces and hyphens differ.
        if accepted.contains(where: { $0.parts == parts }) { return .right(spelling: nil) }
        if typed.allSatisfy({ $0.isLetter || $0 == " " }), accepted.contains(where: { $0.letters == typed.filter { $0 != " " } }) {
            return .right(spelling: nil)
        }
        let readings = accepted.compactMap { candidate in
            misspelling(parts, of: candidate.parts).map { (answer: candidate.answer, $0.edits, $0.isUnclear) }
        }
        guard let best = readings.min(by: { ($0.2 ? 1 : 0, $0.1) < ($1.2 ? 1 : 0, $1.1) }) else { return .wrong }
        // With no slip at all, only a plural differs.
        return best.2 ? .unclear : .right(spelling: best.1 == 0 ? nil : best.answer)
    }

    /// `nil` when the text is too far off, or is itself another term.
    private func misspelling(_ typed: [String], of answer: [String]) -> (edits: Int, isUnclear: Bool)? {
        guard typed.count == answer.count else { return nil }
        var total = 0, isUnclear = false
        // A plural is the same term, whether or not the cards use it.
        for (word, target) in zip(typed, answer) where word != target && !Self.isPlural(word, target) {
            let allowed = Self.allowance(word, target)
            guard allowed > 0, abs(word.count - target.count) <= allowed else { return nil }
            let distance = edits(word, target)
            guard distance <= allowed else { return nil }
            total += distance
            guard !words.contains(word), !endsInAnotherWord(word, target), !Self.addsOrDropsPrefix(word, target) else { return nil }
            for opposite in Self.opposites(of: target) {
                let away = edits(word, opposite.word)
                guard away >= distance, !Self.isPlural(word, opposite.word) else { return nil }
                isUnclear = isUnclear || (opposite.asksWhenEven && away == distance)
            }
            isUnclear = isUnclear || hasRival(word, target, distance)
        }
        // Two slips in all, as in one long amino acid name.
        return total <= 2 ? (total, isUnclear) : nil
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
    ]
    private static let opposingPrefixes: [[String]] = [["di", "tri"], ["de", "re"], ["ex", "in"], ["ex", "im"]]
    /// An enzyme and its sugar, bonds between carbons, ions, and nucleosides and nucleotides.
    private static let opposingEndings: [[String]] = [["ase", "ose"], ["ane", "ene", "yne"], ["ate", "ite", "ide"], ["oside", "otide"]]

    /// The word with each opposing part exchanged. `asksWhenEven` is for parts whose loss leaves real doubt: "hyptonic".
    private static func opposites(of word: String) -> [(word: String, asksWhenEven: Bool)] {
        var found: [(String, Bool)] = []
        func exchange(_ groups: [[String]], _ asks: Bool, _ range: (String) -> Range<String.Index>?) {
            for group in groups {
                for part in group {
                    guard let place = range(part) else { continue }
                    found += group.filter { $0 != part }.map { (word.replacingCharacters(in: place, with: $0), asks) }
                }
            }
        }
        exchange(opposing, true) { word.range(of: $0) }
        exchange(opposingPrefixes, false) { word.range(of: $0, options: .anchored) }
        let stem = word.hasSuffix("s") ? word.dropLast() : word[...]
        exchange(opposingEndings, false) { stem.range(of: $0, options: [.anchored, .backwards]) }
        return found
    }

    /// "Unsaturated" and "saturated". A lost first "a" is more often a slip, so words like "asymmetric" are in `lookalikes`.
    private static func addsOrDropsPrefix(_ word: String, _ target: String) -> Bool {
        ["un", "in", "im", "ir", "an", "de", "co"].contains { word == $0 + target || target == $0 + word } || (!target.hasPrefix("a") && word == "a" + target)
    }

    /// Whether another term is at least as close to what was typed.
    private func hasRival(_ word: String, _ target: String, _ distance: Int) -> Bool {
        (word.count - distance...word.count + distance).contains { length in
            (byLength[length] ?? []).contains {
                $0 != target && !Self.isPlural($0, target) && $0.count > 4 && edits(word, $0) <= distance
            }
        }
    }

    /// As in the amino acid deck: one mistake, or two in a long word. Short words and anything with a digit or sign have none.
    private static func allowance(_ word: String, _ target: String) -> Int {
        guard word.allSatisfy(\.isLetter), target.allSatisfy(\.isLetter), min(word.count, target.count) > 4 else { return 0 }
        return min(word.count, target.count) >= 10 ? 2 : 1
    }

    private static let units = ["kj", "kcal", "kg", "residue", "round"].map(Array.init)

    /// One way to write each answer: "+ 1" is "+1", "5.7kJ / mol" is "5.7 kj/mol", "ΔG < 0" is "δg<0" and "B-3" is "b3".
    static func normalized(_ text: String) -> String {
        let plain = Array(
            String(text.lowercased().map { "−–‐‑".contains($0) ? "-" : $0 == "’" ? "'" : $0 == "∆" ? "δ" : $0 })
                .split(whereSeparator: \.isWhitespace).joined(separator: " "))
        var out: [Character] = []
        /// "B", "GLUT" or "Fe", but not a longer word: "glucose 6-phosphate" keeps its space.
        func endsInShortWord() -> Bool {
            let letters = out.reversed().prefix(while: \.isLetter).count
            return (1...4).contains(letters) && (letters == out.count || !out[out.count - letters - 1].isNumber)
        }
        for (index, character) in plain.enumerated() {
            let next = index + 1 < plain.count ? plain[index + 1] : nil
            if character == " ", let next, let last = out.last {
                if "<>=/".contains(last) || "<>=/".contains(next) { continue }
                if "+-".contains(last), next.isNumber, out.count == 1 || out[out.count - 2] == " " { continue }
                if last.isNumber, "+-".contains(next), index + 2 == plain.count { continue }
            }
            if character == " " || character == "-", next?.isNumber == true, endsInShortWord() { continue }
            if character.isLetter, out.last?.isNumber == true, units.contains(where: { plain[index...].starts(with: $0) }) { out.append(" ") }
            out.append(character)
        }
        var result = String(out)
        for ending in ["/mole", " per mole", " per mol"] where result.hasSuffix(ending) { result = result.dropLast(ending.count) + "/mol" }
        return result
    }

    /// Splits at spaces, and at hyphens inside a term. The minus in "-30.5" or "h-" belongs to the answer.
    static func parts(_ normalized: String) -> [String] {
        let characters = Array(normalized)
        func isTerm(_ index: Int) -> Bool { characters.indices.contains(index) && (characters[index].isLetter || characters[index].isNumber) }
        let spaced = characters.indices.map { characters[$0] == "-" && isTerm($0 - 1) && isTerm($0 + 1) ? " " : characters[$0] }
        return String(spaced).split(separator: " ").map(String.init)
    }

    private static func words(in text: String) -> [String] {
        normalized(text).split { !$0.isLetter }.map(String.init).filter { $0.count > 4 }
    }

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
        absorb adsorb abduct adduct glucogenic glycogenic
        """.split(separator: " ").map(String.init)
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
