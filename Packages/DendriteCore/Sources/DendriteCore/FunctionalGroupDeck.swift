import Foundation

/// The functional group deck and its drawings. Answer keys come only from these files.
///
/// Typed answers follow one rule in both exercises:
/// - Another name for the group is right, and so is a narrower name that is true of the drawing: "primary amine".
/// - A name that is true but not the full answer, such as "carbonyl" for a ketone, asks for another try.
/// - The name of another group, or another real term, is wrong.
/// - Anything else asks for another try.
/// In a molecule, its own names come first, so "enone" names both the alkene and the ketone of testosterone. Beside a full
/// answer, a partial name is accepted, and one this deck can't settle still asks for another try.
public struct FunctionalGroupDeck: Sendable {
    public static let topicID = "functional_groups"

    public enum Exercise: String, CaseIterable, Hashable, Sendable {
        case structure
        /// Self-rated, so it has no review cards. `SelfRating` schedules it.
        case drawing
        case molecule
    }

    public struct Group: Identifiable, Hashable, Sendable {
        public let id: String
        public let name: String
        /// One of the groups to learn first.
        public let isCore: Bool
        /// How to recognize the group, without naming it.
        public let recognize: String
        /// The group's atoms and bonds have `sideChain` set.
        public let structure: MolecularStructure
        /// The molecule in the drawing, such as "propan-1-ol".
        public let exampleName: String
        /// Right wherever the group occurs.
        public let names: [String]
        /// Narrower names that are right for this drawing only.
        public let specificNames: [String]
        /// True of the drawing, but not the full answer.
        public let partialNames: [String]
        /// Typed structure → name.
        public let item: TypedItem
        public let card: ReviewCard
        public var drawingItemID: String { id + ".draw" }
    }

    public struct Molecule: Identifiable, Hashable, Sendable {
        public struct Part: Hashable, Sendable {
            public let groupID: String
            /// Narrower names that are right in this molecule only. One listed under two groups names both.
            public let specificNames: [String]
            /// The atoms of each occurrence, as positions in `structure.atoms`.
            public let occurrences: [Set<Int>]
        }
        public let id: String
        public let name: String
        /// Nothing is highlighted.
        public let structure: MolecularStructure
        /// What a full answer names.
        public let parts: [Part]
        /// Groups that are there but not asked for. Naming one is never a mistake.
        public let alsoRight: [String]
        /// True names that are not asked for and name no group in the deck, such as "purine". Never a mistake.
        public let alsoRightNames: [String]
        /// True of this molecule, but not the full answer.
        public let partialNames: [String]
        /// Names close to one of its groups but not strictly true here, such as "phenyl" for a ring with two attachments.
        /// They always ask again, even beside a full answer.
        public let askAgainNames: [String]
        /// Why a likely wrong answer is wrong here, by group.
        public let notes: [String: String]
        public let item: TypedItem
        public let card: ReviewCard

        /// The drawing with every occurrence of one group highlighted.
        public func structure(highlighting groupID: String) -> MolecularStructure {
            structure.highlighting(parts.first { $0.groupID == groupID }?.occurrences ?? [])
        }
    }

    public struct Contrast: Identifiable, Hashable, Sendable {
        public let id: String
        public let groupIDs: Set<String>
        public let note: String
    }

    /// Core groups first, in the order new cards are introduced.
    public let groups: [Group]
    public let molecules: [Molecule]
    public let contrasts: [Contrast]
    public var cards: [ReviewCard] { groups.map(\.card) + molecules.map(\.card) }

    private let otherTerms: TypedItem?, fragments: TypedItem?
    private let answers: TypedAnswers
    /// Each group's names by kind, as items `TypedAnswers` can read.
    private let readers: [String: Readers]

    private struct Readers: Sendable {
        let names: TypedItem, specific: TypedItem?, partial: TypedItem?
    }

    public init(deck: Data, structures: Data) throws {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let file = try decoder.decode(DeckFile.self, from: deck)
        let drawings = try decoder.decode(StructureFile.self, from: structures)
        guard file.schemaVersion == 1, drawings.schemaVersion == 1 else { throw DeckError.unsupportedVersion }
        let saved = Dictionary(drawings.structures.map { ($0.id, $0) }) { first, _ in first }
        func drawing(_ id: String) throws -> MolecularStructure {
            guard let drawing = saved[id], drawing.isConsistent else { throw DeckError.missingStructure(id) }
            return MolecularStructure(atoms: drawing.atoms, bonds: drawing.bonds)
        }

        let loaded = try file.groups.map { record in
            let id = record.id + ".structure_to_name"
            return Group(
                id: record.id, name: record.name, isCore: record.core, recognize: record.recognize,
                structure: try drawing(record.id), exampleName: record.example.name, names: record.acceptedNames,
                specificNames: record.specificNames, partialNames: record.partialNames,
                item: try TypedItem(
                    id: id, cardID: id, skill: "functional_group", format: "typed",
                    acceptedAnswers: record.acceptedNames + record.specificNames),
                card: ReviewCard(id: id, topicID: Self.topicID, direction: .forward, skill: "functional_group"))
        }
        groups = loaded.filter(\.isCore) + loaded.filter { !$0.isCore }
        let byID = Dictionary(groups.map { ($0.id, $0) }) { first, _ in first }

        molecules = try file.molecules.map { record in
            let id = record.id + ".groups", structure = try drawing(record.id)
            for group in record.groups.map(\.groupId) + record.alsoRight + record.notes.map(\.groupId) where byID[group] == nil {
                throw DeckError.unknownFunctionalGroup(group)
            }
            guard record.groups.allSatisfy({ $0.atoms.joined().allSatisfy(structure.atoms.indices.contains) }) else {
                throw DeckError.missingStructure(record.id)
            }
            return Molecule(
                id: record.id, name: record.name, structure: structure,
                parts: record.groups.map {
                    Molecule.Part(groupID: $0.groupId, specificNames: $0.specificNames, occurrences: $0.atoms.map(Set.init))
                },
                alsoRight: record.alsoRight, alsoRightNames: record.alsoRightNames, partialNames: record.partialNames,
                askAgainNames: record.askAgainNames,
                notes: Dictionary(record.notes.map { ($0.groupId, $0.note) }) { first, _ in first },
                item: try TypedItem(
                    id: id, cardID: id, skill: "functional_groups_in_molecule", format: "typed_list",
                    acceptedAnswers: [record.groups.compactMap { byID[$0.groupId]?.name }.joined(separator: ", ")]),
                card: ReviewCard(id: id, topicID: Self.topicID, direction: .forward, skill: "functional_groups_in_molecule"))
        }
        contrasts = try file.contrasts.map {
            for group in $0.groupIds where byID[group] == nil { throw DeckError.unknownFunctionalGroup(group) }
            return Contrast(id: $0.id, groupIDs: Set($0.groupIds), note: $0.note)
        }
        var terms = loaded.flatMap { $0.names + $0.specificNames + $0.partialNames }
        for molecule in molecules {
            terms += molecule.parts.flatMap(\.specificNames)
            terms += molecule.alsoRightNames + molecule.partialNames + molecule.askAgainNames
        }
        answers = TypedAnswers(terms: terms + file.otherTerms + file.fragmentNames)
        func item(_ names: [String]) throws -> TypedItem? {
            names.isEmpty ? nil : try TypedItem(id: "", skill: "", format: "typed", acceptedAnswers: names)
        }
        (otherTerms, fragments) = (try item(file.otherTerms), try item(file.fragmentNames))
        readers = try byID.mapValues { group in
            Readers(names: try TypedItem(id: "", skill: "", format: "typed", acceptedAnswers: group.names), specific: try item(group.specificNames), partial: try item(group.partialNames))
        }
    }

    public func group(_ id: String) -> Group? { groups.first { $0.id == id } }

    /// The note comparing two groups, or any note about `id` if there is none for the pair.
    public func contrast(for id: String, confusedWith other: String? = nil) -> String? {
        let pair = other.flatMap { other in contrasts.first { $0.groupIDs == [id, other] } }
        return (pair ?? contrasts.first { $0.groupIDs.contains(id) })?.note
    }

    // MARK: Typed answers

    public enum Reading: Hashable, Sendable {
        /// `answer` is the listed name the text stands for. Pass it to `TypedItem.grade` as `reading`. `isExact` is false
        /// when a small spelling mistake was overlooked.
        case right(answer: String, isExact: Bool)
        /// True, but not the full answer. Ask again and record nothing.
        case partial
        /// Another group, or another real term when `groupID` is `nil`.
        case wrong(groupID: String?)
        /// Not a name this deck knows, or it could mean two. Ask again and record nothing.
        case unclear
    }

    /// Reads the answer to a structure → name card.
    public func read(_ text: String, for group: Group) -> Reading {
        switch find(text, among: [(group.id, group.specificNames)]) {
        case .groups(_, let answer, let isExact): .right(answer: answer, isExact: isExact)
        case .partial: .partial
        case .other(let id): .wrong(groupID: id)
        case .fragment: .wrong(groupID: nil)
        case .unclear: .unclear
        }
    }

    /// The result of listing the groups in a molecule.
    public struct MoleculeResult: Hashable, Sendable {
        public enum Entry: Hashable, Sendable {
            /// The groups it names, asked for or also there. More than one for a name such as "enone", and none for a true
            /// name that is not a group in the deck.
            case right(groupIDs: [String])
            case partial
            case wrong(groupID: String?)
            case unclear
        }
        /// One for each text, in the same order.
        public let entries: [Entry]
        /// Groups asked for and not named.
        public let missing: [String]
        public let item: TypedItem

        public var isRight: Bool { missing.isEmpty && !entries.contains(.unclear) && !entries.contains { if case .wrong = $0 { true } else { false } } }
        /// Ask again and record nothing. An unclear entry always asks again, even when no group is missing. A partial one
        /// asks again only while a group is missing. Check this before `isRight`.
        public var needsAnotherTry: Bool { entries.contains(.unclear) || (!missing.isEmpty && entries.contains(.partial)) }

        /// One attempt for the whole list. It is right only when every group is named and no wrong one is.
        public func grade(_ texts: [String], assistance: Assistance = .none, confidence: Confidence? = nil) -> Attempt {
            item.grade(
                .answer(texts.joined(separator: ", "), assistance: assistance), reading: isRight ? item.acceptedAnswers[0] : "",
                confidence: confidence)
        }
    }

    /// Reads a list of groups, one name in each text. Blank texts are left out.
    public func read(_ texts: [String], for molecule: Molecule) -> MoleculeResult {
        let asked = molecule.parts.map { (Optional($0.groupID), $0.specificNames) }
        let also = molecule.alsoRight.map { ($0, [String]()) } + [(nil, molecule.alsoRightNames)]
        let entries = texts.filter { !$0.allSatisfy(\.isWhitespace) }.map { text -> MoleculeResult.Entry in
            switch find(text, among: asked + also, partial: molecule.partialNames, askAgain: molecule.askAgainNames) {
            case .groups(let ids, _, _): .right(groupIDs: ids)
            case .partial: .partial
            case .other(let id): .wrong(groupID: id)
            // A "methyl" may well be there. It is not what the card asks for.
            case .fragment, .unclear: .unclear
            }
        }
        let named = entries.flatMap { entry -> [String] in if case .right(let ids) = entry { ids } else { [] } }
        return MoleculeResult(
            entries: entries, missing: molecule.parts.map(\.groupID).filter { !named.contains($0) }, item: molecule.item)
    }

    private enum Found { case groups([String], answer: String, isExact: Bool), partial, other(String?), fragment, unclear }

    /// Exact names come before misspelled ones, and names of this drawing before general ones. `id` is `nil` for true
    /// names that belong to no group.
    private func find(_ text: String, among present: [(id: String?, specific: [String])], partial local: [String] = [], askAgain: [String] = []) -> Found {
        let forms = Self.forms(of: text)
        guard !forms.isEmpty else { return .unclear }
        func item(_ names: [String]) -> TypedItem? { try? TypedItem(id: "", skill: "", format: "typed", acceptedAnswers: names) }
        typealias Names = [(id: String?, item: TypedItem)]
        let specific: Names = present.compactMap { entry in item(entry.specific).map { (entry.id, $0) } }
        let general: Names = present.compactMap { entry in entry.id.flatMap { readers[$0] }.map { (entry.id, $0.names) } }
        let elsewhere = groups.filter { group in !present.contains { $0.id == group.id } }

        func named(in names: Names) -> Found? {
            let found = names.compactMap { name in exact(forms, name.item).map { (id: name.id, answer: $0) } }
            return found.first.map { .groups(found.compactMap(\.id), answer: $0.answer, isExact: true) }
        }
        if let askAgain = item(askAgain), exact(forms, askAgain) != nil { return .unclear }
        if let found = named(in: specific) { return found }
        if let local = item(local), exact(forms, local) != nil { return .partial }
        if let found = named(in: general) { return found }
        let partials = present.compactMap { entry in entry.id.flatMap { readers[$0]?.partial } } + [item(local)].compactMap(\.self)
        if partials.contains(where: { exact(forms, $0) != nil }) { return .partial }
        for group in elsewhere {
            guard let readers = readers[group.id] else { continue }
            for item in [readers.names, readers.specific].compactMap(\.self) where exact(forms, item) != nil { return .other(group.id) }
        }
        if let otherTerms, exact(forms, otherTerms) != nil { return .other(nil) }
        if let fragments, exact(forms, fragments) != nil { return .fragment }
        // "Secondary amine" for a primary one: the right family and the wrong degree.
        for form in forms {
            guard let degree = Self.degrees.first(where: form.hasPrefix) else { continue }
            let rest = String(form.dropFirst(degree.count))
            if let group = groups.first(where: { readers[$0.id].map { exact([rest], $0.names) != nil } ?? false }) { return .other(group.id) }
        }

        // "Diphosphoester" is not a misspelled "phosphoester".
        let uncounted = forms.flatMap(Self.withoutACount)
        let known = groups.compactMap { readers[$0.id] }.flatMap { [$0.names, $0.specific, $0.partial].compactMap(\.self) }
        if !uncounted.isEmpty, (specific.map(\.item) + known).contains(where: { exact(uncounted, $0) != nil }) { return .unclear }

        // Small spelling mistakes.
        var isUnclear = false
        for names in [specific, general] {
            var found: [(id: String?, answer: String)] = []
            for (id, item) in names {
                let readings = forms.map { answers.read($0, for: item) }
                let spelling = readings.lazy.compactMap { if case .right(let spelling) = $0 { spelling ?? item.acceptedAnswers[0] } else { nil } }.first
                if let spelling { found.append((id, spelling)) } else if readings.contains(.unclear) { isUnclear = true }
            }
            if let first = found.first { return .groups(found.compactMap(\.id), answer: first.answer, isExact: false) }
        }
        if isUnclear { return .unclear }
        func isSlip(of item: TypedItem?) -> Bool {
            guard let item else { return false }
            return forms.contains { if case .right = answers.read($0, for: item) { true } else { false } }
        }
        if isSlip(of: item(askAgain)) { return .unclear }
        if partials.contains(where: isSlip) { return .partial }
        let meant = elsewhere.filter { isSlip(of: readers[$0.id]?.names) }
        return meant.count == 1 ? .other(meant[0].id) : .unclear
    }

    /// The listed name that the text is, apart from capitals, spaces, hyphens, an article or a plural.
    private func exact(_ forms: [String], _ item: TypedItem) -> String? {
        guard forms.contains(where: { answers.read($0, for: item) == .right(spelling: nil) }) else { return nil }
        // `TypedItem.grade` needs a listed name, not "the ketones".
        return item.acceptedAnswers.first { name in
            guard let one = try? TypedItem(id: "", skill: "", format: "typed", acceptedAnswers: [name]) else { return false }
            return forms.contains { answers.read($0, for: one) == .right(spelling: nil) }
        }
    }

    /// The text with one count left out, such as the "di" of "dicarboxylate". Longer counts are never taken for a typo.
    private static func withoutACount(_ text: String) -> [String] {
        ["di", "bi"].flatMap { count in
            text.ranges(of: count).map { String(text[..<$0.lowerBound] + text[$0.upperBound...]).trimmingCharacters(in: .whitespaces) }
        }
    }

    private static let degrees = ["primary ", "secondary ", "tertiary "]

    /// The text, and the text without a closing word that adds nothing, as in "ketone group" and "ester linkage".
    private static func forms(of text: String) -> [String] {
        var text = text.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
        for (sign, word) in [("1°", "primary"), ("2°", "secondary"), ("3°", "tertiary")] where text.hasPrefix(sign) {
            text = word + " " + text.dropFirst(sign.count).trimmingCharacters(in: .whitespaces)
        }
        guard !text.isEmpty else { return [] }
        let ending = [" functional group", " group", " linkage", " bond", " moiety"].first(where: text.hasSuffix)
        return [text] + (ending.map { [String(text.dropLast($0.count))] } ?? [])
    }
}

private struct DeckFile: Decodable {
    struct Group: Decodable {
        struct Example: Decodable { let name: String }
        let id, name, recognize: String
        let core: Bool
        let acceptedNames, specificNames, partialNames: [String]
        let example: Example
    }
    struct Molecule: Decodable {
        struct Part: Decodable {
            let groupId: String
            let specificNames: [String]
            let atoms: [[Int]]
        }
        struct Note: Decodable { let groupId, note: String }
        let id, name: String
        let groups: [Part]
        let alsoRight, alsoRightNames, partialNames, askAgainNames: [String]
        let notes: [Note]
    }
    struct Contrast: Decodable {
        let id: String
        let groupIds: [String]
        let note: String
    }
    let schemaVersion: Int
    let groups: [Group]
    let molecules: [Molecule]
    let contrasts: [Contrast]
    let otherTerms, fragmentNames: [String]
}
