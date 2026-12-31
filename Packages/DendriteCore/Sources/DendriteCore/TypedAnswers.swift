import Foundation

/// Reads typed answers to fact cards. Small spelling mistakes are fine, as in the amino acid deck, unless the text is
/// another term the student could have meant.
///
/// Words are compared one by one, so "malate dehydrogenase" is never a misspelled "lactate dehydrogenase". Numbers,
/// signs and words of up to four letters must be exact: "phosphofructokinase-2", "complex III" and "−1" are other answers.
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

    public func read(_ text: String, for item: TypedItem) -> Reading {
        let typed = Self.normalized(text)
        let accepted = item.acceptedAnswers.map { (answer: $0, text: Self.normalized($0)) }
        if accepted.contains(where: { $0.text == typed }) { return .right(spelling: nil) }
        let parts = Self.parts(typed)
        guard !parts.isEmpty else { return .wrong }
        // Only spaces and hyphens differ.
        if accepted.contains(where: { Self.parts($0.text) == parts }) { return .right(spelling: nil) }
        if typed.allSatisfy({ $0.isLetter || $0 == " " }), accepted.contains(where: { $0.text.filter { $0 != " " } == typed.filter { $0 != " " } }) {
            return .right(spelling: nil)
        }
        let readings = accepted.compactMap { candidate in
            misspelling(parts, of: Self.parts(candidate.text)).map { (answer: candidate.answer, $0.edits, $0.isUnclear) }
        }
        guard let best = readings.min(by: { ($0.2 ? 1 : 0, $0.1) < ($1.2 ? 1 : 0, $1.1) }) else { return .wrong }
        return best.2 ? .unclear : .right(spelling: best.answer)
    }

    /// `nil` when the text is too far off, or is itself another term.
    private func misspelling(_ typed: [String], of answer: [String]) -> (edits: Int, isUnclear: Bool)? {
        guard typed.count == answer.count else { return nil }
        var total = 0, isUnclear = false
        for (word, target) in zip(typed, answer) where word != target {
            let allowed = Self.allowance(word, target)
            guard allowed > 0, abs(word.count - target.count) <= allowed else { return nil }
            let distance = edits(word, target)
            guard distance <= allowed else { return nil }
            total += distance
            // A plural is the same term, whether or not the cards use it.
            if word == target + "s" || word + "s" == target { continue }
            guard !words.contains(word) else { return nil }
            isUnclear = isUnclear || hasRival(word, target, distance)
        }
        // Two slips in all, as in one long amino acid name.
        return total <= 2 ? (total, isUnclear) : nil
    }

    /// Whether another term is at least as close to what was typed.
    private func hasRival(_ word: String, _ target: String, _ distance: Int) -> Bool {
        (word.count - distance...word.count + distance).contains { length in
            (byLength[length] ?? []).contains {
                $0 != target && $0 != target + "s" && $0 + "s" != target && $0.count > 4 && edits(word, $0) <= distance
            }
        }
    }

    /// As in the amino acid deck: one mistake, or two in a long word. Short words and anything with a digit or sign have none.
    private static func allowance(_ word: String, _ target: String) -> Int {
        guard word.allSatisfy(\.isLetter), target.allSatisfy(\.isLetter), min(word.count, target.count) > 4 else { return 0 }
        return min(word.count, target.count) >= 10 ? 2 : 1
    }

    static func normalized(_ text: String) -> String {
        String(text.lowercased().map { "−–‐‑".contains($0) ? "-" : $0 == "’" ? "'" : $0 }).split(whereSeparator: \.isWhitespace).joined(separator: " ")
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
        phosphonic phosphorus demulsify oxidize reduce reduced positive negative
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
