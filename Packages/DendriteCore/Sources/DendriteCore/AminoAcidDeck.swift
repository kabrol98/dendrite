import Foundation

/// The reviewed amino acid deck and its drawings. Answer keys come only from these files.
public struct AminoAcidDeck: Sendable {
    public static let topicID = "amino_acids"

    public enum Exercise: String, CaseIterable, Hashable, Sendable {
        case structure, code
        /// Self-rated, so it has no review cards. `SelfRating` schedules it.
        case drawing
    }

    public struct AminoAcid: Identifiable, Hashable, Sendable {
        public let id: String
        public let name: String
        public let aliases: [String]
        public let code1: String
        public let code3: String
        /// Describes the side chain without naming the amino acid.
        public let sideChain: String
        public let structure: MolecularStructure

        /// For example "Aspartic acid (aspartate)".
        public var displayName: String {
            aliases.isEmpty ? name : "\(name) (\(aliases.map { $0.lowercased() }.joined(separator: ", ")))"
        }
        public var names: [String] { [name] + aliases }
        public var drawingItemID: String { id + ".draw" }
    }

    /// One prompt with its answer key and the card it schedules.
    public struct Question: Identifiable, Hashable, Sendable {
        public enum Prompt: Hashable, Sendable {
            case structure, code(String), name(String)
        }
        public let item: TypedItem
        public let card: ReviewCard
        public let prompt: Prompt
        public let aminoAcidID: String
        public var id: String { card.id }
        public var asksForCode: Bool { if case .name = prompt { true } else { false } }
    }

    public struct Contrast: Hashable, Sendable {
        public let ids: Set<String>
        public let note: String
    }

    public let aminoAcids: [AminoAcid]
    /// In the order new cards are introduced.
    public let questions: [Exercise: [Question]]
    public let contrasts: [Contrast]
    public var cards: [ReviewCard] { Exercise.allCases.flatMap { questions[$0] ?? [] }.map(\.card) }

    public init(deck: Data, structures: Data) throws {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let file = try decoder.decode(DeckFile.self, from: deck)
        let drawings = try decoder.decode(StructureFile.self, from: structures)
        guard file.schemaVersion == 1, drawings.schemaVersion == 1 else { throw DeckError.unsupportedVersion }
        let structure = Dictionary(drawings.structures.map { ($0.id, $0) }) { first, _ in first }

        let loaded = try file.aminoAcids.map { record in
            guard let drawing = structure[record.id], drawing.isConsistent else { throw DeckError.missingStructure(record.id) }
            return AminoAcid(
                id: record.id, name: record.name, aliases: record.aliases, code1: record.code1,
                code3: record.code3, sideChain: record.sideChain,
                structure: MolecularStructure(atoms: drawing.atoms, bonds: drawing.bonds))
        }
        // The examples from the design come first. They include the pairs most often confused.
        let first = ["aa.asp", "aa.asn", "aa.lys", "aa.glu", "aa.gln"]
        aminoAcids = first.compactMap { id in loaded.first { $0.id == id } } + loaded.filter { !first.contains($0.id) }
        contrasts = file.contrasts.map { Contrast(ids: Set($0.aminoAcidIds), note: $0.note) }

        let byID = Dictionary(loaded.map { ($0.id, $0) }) { first, _ in first }
        let codeQuestions = try file.cards.map { card in
            guard byID[card.aminoAcidId] != nil else { throw DeckError.unknownAminoAcid(card.aminoAcidId) }
            let forward = card.direction == .code1ToName
            return try Self.question(
                id: card.id, aminoAcidID: card.aminoAcidId, direction: forward ? .forward : .reverse,
                exercise: .code, prompt: forward ? .code(card.prompt) : .name(card.prompt), answers: card.acceptedAnswers)
        }
        let order = Dictionary(uniqueKeysWithValues: aminoAcids.enumerated().map { ($1.id, $0) })
        questions = [
            .structure: try aminoAcids.map {
                try Self.question(
                    id: $0.id + ".structure_to_name", aminoAcidID: $0.id, direction: .forward,
                    exercise: .structure, prompt: .structure, answers: $0.names)
            },
            // All of one direction first, so a card does not give away its reverse.
            .code: codeQuestions.sorted {
                ($0.card.direction == .forward ? 0 : 1, order[$0.aminoAcidID]!)
                    < ($1.card.direction == .forward ? 0 : 1, order[$1.aminoAcidID]!)
            },
        ]
    }

    private static func question(
        id: String, aminoAcidID: String, direction: CardDirection, exercise: Exercise, prompt: Question.Prompt,
        answers: [String]
    ) throws -> Question {
        let skill = exercise == .structure ? "structure" : "one_letter_code"
        return Question(
            item: try TypedItem(id: id, cardID: id, skill: skill, format: "typed", acceptedAnswers: answers),
            card: ReviewCard(id: id, topicID: topicID, direction: direction, skill: skill),
            prompt: prompt, aminoAcidID: aminoAcidID)
    }

    public func aminoAcid(_ id: String) -> AminoAcid? { aminoAcids.first { $0.id == id } }

    /// What a typed answer names, right or wrong.
    public struct Recognition: Hashable, Sendable {
        public let aminoAcid: AminoAcid
        /// The accepted name or code that the text stands for.
        public let answer: String
        /// False when a small spelling mistake was overlooked.
        public let isExact: Bool
    }

    /// Reads a typed answer. Small spelling mistakes are fine, since the exam does not grade spelling. `nil` means
    /// the text is not an answer or could mean two amino acids, so ask again instead of recording a mistake.
    public func recognized(_ text: String, for question: Question) -> Recognition? {
        let typed = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        for acid in aminoAcids {
            for answer in question.asksForCode ? [acid.code1] : acid.names where answer.lowercased() == typed {
                return Recognition(aminoAcid: acid, answer: answer, isExact: true)
            }
        }
        guard !question.asksForCode, !Self.otherMolecules.contains(typed) else { return nil }

        // "acid" is left out of the comparison, so "glutamine acid" is not read as a typo of "glutamic acid".
        let suffix = " acid"
        let saysAcid = typed.hasSuffix(suffix)
        let word = saysAcid ? String(typed.dropLast(suffix.count)) : typed
        var closest: (acid: AminoAcid, answer: String, distance: Int)?
        var isTied = false
        for acid in aminoAcids {
            for answer in acid.names {
                let name = answer.lowercased()
                let isAcid = name.hasSuffix(suffix)
                if saysAcid, !isAcid { continue }
                let distance = edits(word, isAcid ? String(name.dropLast(suffix.count)) : name)
                if distance < closest?.distance ?? .max {
                    (closest, isTied) = ((acid, answer, distance), false)
                } else if distance == closest?.distance, acid.id != closest?.acid.id {
                    isTied = true
                }
            }
        }
        // Two mistakes in a short name can make another molecule, such as cytosine from tyrosine.
        guard let closest, !isTied, closest.distance <= (word.count >= 10 ? 2 : 1) else { return nil }
        return Recognition(aminoAcid: closest.acid, answer: closest.answer, isExact: false)
    }

    /// Real molecules whose names are a small typo away from an amino acid's.
    private static let otherMolecules: Set = ["cystine", "phenylamine"]

    /// The note comparing two amino acids, or any note about `id` if there is none for the pair.
    public func contrast(for id: String, confusedWith other: String? = nil) -> String? {
        let pair = other.flatMap { other in contrasts.first { $0.ids == [id, other] } }
        return (pair ?? contrasts.first { $0.ids.contains(id) })?.note
    }
}

public enum DeckError: Error, Equatable {
    case unsupportedVersion
    case missingStructure(String)
    case unknownAminoAcid(String)
    case unknownFunctionalGroup(String)
    /// An equation or pathway with this ID is incomplete or contradicts itself.
    case invalid(String)
}

/// A drawing at pH 7.4. One unit is one bond length and y points down.
public struct MolecularStructure: Hashable, Sendable {
    public struct Atom: Hashable, Sendable, Decodable {
        public let element: String
        public let x: Double
        public let y: Double
        public let charge: Int
        public let hydrogens: Int
        public let sideChain: Bool
    }
    public struct Bond: Hashable, Sendable, Decodable {
        /// Wedges and hashes are narrow at `from`.
        public enum Stereo: String, Hashable, Sendable, Decodable { case wedge, hash }
        public let from: Int
        public let to: Int
        public let order: Int
        public let stereo: Stereo?
        public let sideChain: Bool
    }
    public let atoms: [Atom]
    public let bonds: [Bond]

    /// A renderer that draws only single and double bonds would show the wrong molecule.
    public var hasTripleBond: Bool { bonds.contains { $0.order == 3 } }

    /// The same drawing with only these atoms highlighted, and the bonds within each set.
    func highlighting(_ sets: [Set<Int>]) -> MolecularStructure {
        MolecularStructure(
            atoms: atoms.enumerated().map { index, atom in
                Atom(element: atom.element, x: atom.x, y: atom.y, charge: atom.charge, hydrogens: atom.hydrogens,
                     sideChain: sets.contains { $0.contains(index) })
            },
            bonds: bonds.map { bond in
                Bond(from: bond.from, to: bond.to, order: bond.order, stereo: bond.stereo,
                     sideChain: sets.contains { $0.contains(bond.from) && $0.contains(bond.to) })
            })
    }
}

private struct DeckFile: Decodable {
    struct Record: Decodable {
        let id, name, code1, code3, sideChain: String
        let aliases: [String]
    }
    struct Card: Decodable {
        enum Direction: String, Decodable { case code1ToName = "code1_to_name", nameToCode1 = "name_to_code1" }
        let id, aminoAcidId, prompt: String
        let direction: Direction
        let acceptedAnswers: [String]
    }
    struct Contrast: Decodable {
        let aminoAcidIds: [String]
        let note: String
    }
    let schemaVersion: Int
    let aminoAcids: [Record]
    let cards: [Card]
    let contrasts: [Contrast]
}

/// Drawings made by a script in `curriculum/`.
struct StructureFile: Decodable {
    struct Drawing: Decodable {
        let id: String
        let atoms: [MolecularStructure.Atom]
        let bonds: [MolecularStructure.Bond]
        var isConsistent: Bool {
            !atoms.isEmpty && bonds.allSatisfy { atoms.indices.contains($0.from) && atoms.indices.contains($0.to) }
        }
    }
    let schemaVersion: Int
    let structures: [Drawing]
}
