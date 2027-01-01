@testable import DendriteCore
import Foundation
import Testing

private let folder = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../../curriculum").standardized
private func file(_ name: String) throws -> Data { try Data(contentsOf: folder.appending(path: name)) }

func loadGroups() throws -> FunctionalGroupDeck {
    try FunctionalGroupDeck(deck: file("functional_groups.json"), structures: file("functional_group_structures.json"))
}

@Suite struct FunctionalGroupTests {
    private let deck: FunctionalGroupDeck

    init() throws {
        deck = try loadGroups()
    }

    private func read(_ text: String, _ group: String) throws -> FunctionalGroupDeck.Reading {
        deck.read(text, for: try #require(deck.group("fg." + group)))
    }
    private func molecule(_ id: String) throws -> FunctionalGroupDeck.Molecule { try #require(deck.molecules.first { $0.id == "fg.mol." + id }) }

    @Test func everythingLoadsWithStableIDs() throws {
        #expect(deck.groups.count == 35 && deck.molecules.count == 15 && deck.contrasts.count == 32)
        #expect(deck.groups.prefix(27).allSatisfy(\.isCore) && deck.groups.filter(\.isCore).count == 27)
        #expect(Set(deck.cards.map(\.id)).count == 50)
        let ketone = try #require(deck.group("fg.ketone"))
        #expect(ketone.card.id == "fg.ketone.structure_to_name" && ketone.item.cardID == ketone.card.id)
        #expect(ketone.drawingItemID == "fg.ketone.draw")
        #expect(try molecule("aspirin").card.id == "fg.mol.aspirin.groups")
        #expect(Set(deck.cards.map(\.id)).isDisjoint(with: try loadDeck().cards.map(\.id)))
        #expect(Set(deck.cards.map(\.topicID)) == ["functional_groups"])
    }

    /// The current renderer draws single and double bonds only.
    @Test func drawingsWithATripleBondAreKnown() {
        #expect(Set(deck.groups.filter(\.structure.hasTripleBond).map(\.id)) == ["fg.nitrile", "fg.cyanohydrin", "fg.alkyne"])
        #expect(deck.molecules.filter(\.structure.hasTripleBond).isEmpty)
        #expect(deck.groups.allSatisfy { !$0.structure.bonds.filter(\.sideChain).isEmpty })
    }

    @Test func everyListedNameIsReadAsItself() throws {
        for group in deck.groups {
            for name in group.names + group.specificNames {
                #expect(deck.read(name, for: group) == .right(answer: name, isExact: true), "\(name) for \(group.name)")
                #expect(group.item.grade(.answer(name), reading: name).response.isIndependentSuccess)
            }
            for name in group.partialNames { #expect(deck.read(name, for: group) == .partial, "\(name) for \(group.name)") }
        }
    }

    /// No group's name is right for another, except that a ketal is an acetal and a hemiketal a hemiacetal.
    @Test func everyOtherGroupIsWrongOrPartial() {
        for group in deck.groups {
            for other in deck.groups where other.id != group.id {
                let reading = deck.read(other.name, for: group)
                if [["fg.ketal", "fg.acetal"], ["fg.hemiketal", "fg.hemiacetal"]].contains([group.id, other.id]) {
                    #expect(reading == .right(answer: other.name.lowercased(), isExact: true))
                } else {
                    #expect(reading == .wrong(groupID: other.id) || reading == .partial, "\(other.name) for \(group.name): \(reading)")
                }
            }
        }
    }

    @Test(arguments: [
        ("Ketones", "ketone"), ("a ketone", "ketone"), ("ketone group", "ketone"), ("ester linkage", "ester"), ("amide bond", "amide"),
        ("disulfide bond", "disulfide"), ("1° alcohol", "alcohol"), ("primary amine", "amine"), ("hydroxyl group", "alcohol"),
        ("Schiff base", "imine"), ("thio ether", "sulfide"), ("phosphate group", "phosphate_ester"), ("carboxyl group", "carboxylic_acid"),
        ("carboxylic acid functional group", "carboxylic_acid"),
    ]) func otherWaysToWriteANameAreRight(_ typed: String, _ group: String) throws {
        guard case .right(let answer, isExact: true) = try read(typed, group) else { Issue.record("\(typed): \(try read(typed, group))"); return }
        #expect(try #require(deck.group("fg." + group)).item.grade(.answer(typed), reading: answer).response.isIndependentSuccess)
    }

    @Test(arguments: [
        ("aldehyd", "aldehyde"), ("keytone", "ketone"), ("carboxilic acid", "carboxylic_acid"), ("anhydryde", "anhydride"),
        ("phosphoanhydrid", "phosphoanhydride"), ("hemiacetl", "hemiacetal"), ("cyanohydin", "cyanohydrin"), ("thioestr", "thioester"),
    ]) func smallSpellingMistakesAreRight(_ typed: String, _ group: String) throws {
        guard case .right(_, isExact: false) = try read(typed, group) else { Issue.record("\(typed): \(try read(typed, group))"); return }
    }

    @Test(arguments: [
        ("carbonyl", "ketone"), ("carbonyl group", "aldehyde"), ("carbonil", "ester"), ("hydroxyl", "phenol"), ("ester", "lactone"),
        ("amide", "lactam"), ("ether", "epoxide"), ("carboxylic acid", "carboxylate"), ("carboxylate", "carboxylic_acid"), ("anhydride", "phosphoanhydride"),
        ("benzene ring", "phenol"), ("phenyl ring", "phenol"), ("alcohol", "hemiacetal"), ("alcohol", "hemiketal"), ("internal alkene", "quinone"), ("hydroxyl", "hemiacetal"), ("hydroxyl", "hemiketal"), ("ether", "hemiacetal"), ("ether", "acetal"),
        ("ether", "ketal"), ("hydroxyl", "carboxylic_acid"), ("carboxy", "carboxylate"), ("phosphoryl", "phosphate_ester"), ("acid anhydride", "phosphoanhydride"),
        ("secondary amide", "lactam"), ("carboxylic ester", "lactone"), ("tertiary amine", "enamine"), ("olefin", "enamine"), ("c=c", "enol"),
        ("tertiary alcohol", "cyanohydrin"), ("cyanide", "cyanohydrin"), ("cyanide", "nitrile"), ("alkene", "quinone"), ("halide", "alkyl_halide"), ("alkoxy", "ether"),
    ]) func aTrueButIncompleteNameAsksAgain(_ typed: String, _ group: String) throws { #expect(try read(typed, group) == .partial) }

    @Test(arguments: [
        ("ether", "ester", "ether"), ("ester", "ether", "ester"), ("amine", "amide", "amine"), ("amide", "amine", "amide"), ("imine", "amine", "imine"),
        ("acetal", "hemiacetal", "acetal"), ("hemiacetal", "acetal", "hemiacetal"), ("ketal", "acetal", "ketal"), ("hemiketal", "hemiacetal", "hemiketal"),
        ("alcohol", "phenol", "alcohol"), ("alcohol", "enol", "alcohol"), ("secondary amine", "enamine", "amine"), ("aldehyd", "ketone", "aldehyde"), ("secondary amine", "amine", "amine"),
        ("3° alcohol", "alcohol", "alcohol"), ("thiol", "sulfide", "thiol"), ("alkyne", "alkene", "alkyne"),
    ]) func anotherGroupIsWrong(_ typed: String, _ group: String, _ named: String) throws {
        #expect(try read(typed, group) == .wrong(groupID: "fg." + named))
    }

    /// Real terms close to a group's name are never typos of it.
    @Test(arguments: [("alkane", "alkene"), ("acetyl", "acetal"), ("acetate", "acetal"), ("lactose", "lactone"), ("ketose", "ketone"), ("sulfate", "sulfide"), ("nitrate", "nitrile"), ("phosphodiester bond", "phosphate_ester"), ("phosphate diester", "phosphate_ester"), ("peroxide", "epoxide"), ("sulfone", "sulfide")])
    func otherRealTermsAreWrong(_ typed: String, _ group: String) throws { #expect(try read(typed, group) == .wrong(groupID: nil)) }

    @Test(arguments: ["", "  ", "banana", "r-o-r", "group", "x"]) func otherTextAsksAgain(_ typed: String) throws {
        #expect(try read(typed, "ether") == .unclear)
    }

    /// `TypedAnswers` takes an ending such as "-ide" or "-ine" for another term, so these ask again instead of counting.
    @Test func aSlipThatLooksLikeAnotherEndingAsksAgain() throws {
        #expect(try read("aldehide", "aldehyde") == .unclear && read("cyanohydrine", "cyanohydrin") == .unclear)
    }

    @Test func aFullListIsRightInAnyOrder() throws {
        let molecule = try molecule("aspirin"), texts = ["carboxylic acid", "Ester", "", "benzene ring"]
        let result = deck.read(texts, for: molecule)
        #expect(result.entries == [.right(groupIDs: ["fg.carboxylic_acid"]), .right(groupIDs: ["fg.ester"]), .right(groupIDs: ["fg.arene"])])
        #expect(result.isRight && result.missing.isEmpty && !result.needsAnotherTry)
        let attempt = result.grade(texts)
        #expect(attempt.response.isIndependentSuccess && attempt.cardID == "fg.mol.aspirin.groups")
        #expect(!result.grade(texts, assistance: .hint).response.isIndependentSuccess)
    }

    @Test func aMissingOrWrongGroupIsNotRight() throws {
        let molecule = try molecule("aspirin")
        let missing = deck.read(["ester", "benzene ring"], for: molecule)
        #expect(missing.missing == ["fg.carboxylic_acid"] && !missing.isRight && !missing.needsAnotherTry)
        #expect(missing.grade(["ester", "benzene ring"]).response.isError)
        let wrong = deck.read(["ester", "arene", "carboxylic acid", "ketone"], for: molecule)
        #expect(wrong.missing.isEmpty && wrong.entries.last == .wrong(groupID: "fg.ketone") && !wrong.isRight)
        #expect(molecule.notes["fg.ketone"] != nil && wrong.grade(["x"]).response.isError)
        #expect(!deck.read([], for: molecule).isRight)
    }

    @Test func partialNamesInAListAskAgainOnlyWhileAGroupIsMissing() throws {
        let molecule = try molecule("testosterone")
        #expect(deck.read(["alkene", "alcohol", "carbonyl"], for: molecule).needsAnotherTry)
        #expect(deck.read(["alkene", "secondary alcohol", "ketone", "carbonyl"], for: molecule).isRight)
        #expect(deck.read(["primary alcohol"], for: molecule).entries == [.wrong(groupID: "fg.alcohol")])
        // "Hydroxyl" is a name for an alcohol, and only part of the answer when the OH is a phenol.
        #expect(try deck.read(["hydroxyl"], for: self.molecule("dopamine")).entries == [.partial])
    }

    /// True of the molecule, but not a group in this deck.
    @Test func piecesOfAMoleculeAskAgain() throws {
        #expect(try deck.read(["acetyl", "methyl", "catechol", "glycoside", "imidazole"], for: molecule("aspirin")).entries.allSatisfy { $0 == .unclear })
        #expect(try read("methyl", "ether") == .wrong(groupID: nil))
    }

    @Test func groupsThatAreThereButNotAskedForAreNeverMistakes() throws {
        #expect(try deck.read(["alcohol", "acetal", "ketal"], for: molecule("sucrose")).isRight)
        #expect(try deck.read(["phosphate ester", "phosphoanhydride", "amine", "alcohol", "ether", "aromatic ring", "purine"], for: molecule("atp")).isRight)
        #expect(try !deck.read(["alcohol", "ketal"], for: molecule("sucrose")).isRight)
    }

    /// The reading of one name in a molecule.
    private func entry(_ text: String, _ id: String) throws -> FunctionalGroupDeck.MoleculeResult.Entry {
        try #require(deck.read([text], for: molecule(id)).entries.first)
    }

    @Test func everyNameListedForAMoleculeIsReadAsListed() throws {
        for molecule in deck.molecules {
            for part in molecule.parts {
                for name in part.specificNames {
                    let owners = molecule.parts.filter { $0.specificNames.contains(name) }.map(\.groupID)
                    #expect(deck.read([name], for: molecule).entries == [.right(groupIDs: owners)], "\(name) in \(molecule.name)")
                }
            }
            for name in molecule.alsoRightNames { #expect(deck.read([name], for: molecule).entries == [.right(groupIDs: [])], "\(name) in \(molecule.name)") }
            for name in molecule.askAgainNames { #expect(deck.read([name], for: molecule).entries == [.unclear], "\(name) in \(molecule.name)") }
            for name in molecule.partialNames { #expect(deck.read([name], for: molecule).entries == [.partial], "\(name) in \(molecule.name)") }
        }
    }

    @Test(arguments: [
        ("testosterone", "enone", ["fg.alkene", "fg.ketone"]), ("phosphoenolpyruvate", "enol phosphate", ["fg.alkene", "fg.phosphate_ester"]),
        ("acetoacetate", "β-keto carboxylate", ["fg.ketone", "fg.carboxylate"]), ("dopamine", "catechol", ["fg.phenol"]),
        ("ascorbic_acid", "enediol", ["fg.enol"]), ("acetaminophen", "anilide", ["fg.amide"]), ("glutathione", "peptide bond", ["fg.amide"]),
        ("sucrose", "glycosidic linkage", ["fg.acetal"]), ("aspirin", "acetate", ["fg.ester"]), ("testosterone", "internal alkene", ["fg.alkene"]),
        ("testosterone", "trisubstituted alkene", ["fg.alkene"]), ("atp", "pyrophosphate linkage", ["fg.phosphoanhydride"]),
        ("atp", "pyrophosphate bond", ["fg.phosphoanhydride"]),
    ]) func aCombinedNameCountsForEachOfItsGroups(_ id: String, _ typed: String, _ groups: [String]) throws {
        #expect(try entry(typed, id) == .right(groupIDs: groups))
    }

    @Test func aCombinedNameCanCompleteAList() throws {
        #expect(try deck.read(["enone", "alcohol"], for: molecule("testosterone")).isRight)
        #expect(try deck.read(["β-keto carboxylate"], for: molecule("acetoacetate")).isRight)
        #expect(try deck.read(["enol phosphate"], for: molecule("phosphoenolpyruvate")).missing == ["fg.carboxylate"])
        // Elsewhere the same name asks again.
        #expect(try entry("enone", "aspirin") == .unclear)
    }

    /// ATP's rings are aromatic but hold nitrogen, and it has three phosphates.
    @Test func atpHasNoBenzeneRingAndNoMonophosphate() throws {
        for name in ["aromatic ring", "purine", "imidazole ring", "N,O-acetal"] { #expect(try entry(name, "atp") == .right(groupIDs: []), "\(name)") }
        for name in ["arene", "aryl"] { #expect(try entry(name, "atp") == .unclear, "\(name)") }
        for name in ["phosphate", "diphosphate", "pyrophosphate"] { #expect(try entry(name, "atp") == .partial, "\(name)") }
        for name in ["phenyl", "benzene ring"] { #expect(try entry(name, "atp") == .wrong(groupID: "fg.arene"), "\(name)") }
        #expect(try entry("monophosphate", "atp") == .unclear)
        #expect(try entry("acetal", "atp") == .wrong(groupID: "fg.acetal"))
        #expect(try molecule("atp").notes["fg.arene"] != nil)
        #expect(try entry("benzene ring", "aspirin") == .right(groupIDs: ["fg.arene"]) && entry("benzene ring", "dopamine") == .right(groupIDs: []))
    }

    @Test func aSugarsRingOxygenMayBeCalledAnEther() throws {
        #expect(try deck.read(["alcohol", "hemiacetal", "ether"], for: molecule("glucose")).isRight)
        #expect(try deck.read(["alcohol", "acetal", "cyclic ether"], for: molecule("sucrose")).isRight)
        #expect(try !deck.read(["alcohol", "ether"], for: molecule("glucose")).isRight)
    }

    private func fullAnswer(_ molecule: FunctionalGroupDeck.Molecule) -> [String] { molecule.parts.compactMap { deck.group($0.groupID)?.name } }

    /// A text the deck can't settle may be a wrong group, so a full list beside it is not right yet.
    @Test(arguments: [
        ("aspirin", "enone"), ("dopamine", "anilide"), ("aspirin", "banana"), ("aspirin", "phenyl"), ("aspirin", "phenyl ring"),
        ("acetaminophen", "phenyl"), ("dopamine", "phenyl ring"), ("atp", "arene"), ("atp", "aryl"), ("aspirin", "carboxylate"),
        ("acetoacetate", "carboxylic acid"), ("testosterone", "hydrocarbon"), ("atp", "diphosphoester"),
        ("aspirin", "carboxilate"), ("dopamine", "phenil"),
    ]) func anUnclearNameAsksAgainEvenBesideAFullAnswer(_ id: String, _ extra: String) throws {
        let molecule = try molecule(id), result = deck.read(fullAnswer(molecule) + [extra], for: molecule)
        #expect(result.missing.isEmpty && result.entries.last == .unclear && result.needsAnotherTry && !result.isRight)
        #expect(deck.read([extra], for: molecule).needsAnotherTry)
    }

    @Test func phenylAndBenzeneRingAreWrongInATP() throws {
        let atp = try molecule("atp")
        for name in ["phenyl", "benzene ring", "phosphodiester"] {
            let result = deck.read(fullAnswer(atp) + [name], for: atp)
            #expect(!result.isRight && !result.needsAnotherTry, "\(name)")
        }
    }

    /// The ring nitrogen has no H and the side chain's has one, so naming the ring twice misses the side chain.
    @Test func aTertiaryAmideIsNotPenicillinsSideChain() throws {
        let penicillin = try molecule("penicillin_g")
        let result = deck.read(["β-lactam", "tertiary amide", "sulfide", "carboxyl", "phenyl"], for: penicillin)
        #expect(result.missing == ["fg.amide"] && result.needsAnotherTry && !result.isRight)
        #expect(deck.read(["β-lactam", "secondary amide", "sulfide", "carboxyl", "phenyl"], for: penicillin).isRight)
    }

    /// Every name in the deck, typed beside a full answer. Only names listed for the molecule's groups, and these partial
    /// ones, leave it right. Check that a new one is true of the molecule before adding it.
    @Test func onlyTrueNamesPassBesideAFullAnswer() throws {
        struct Terms: Decodable { let other_terms, fragment_names: [String] }
        let terms = try JSONDecoder().decode(Terms.self, from: file("functional_groups.json"))
        let acid: Set = ["acid", "organic acid", "carbonyl", "hydroxyl", "hydroxy"], derivative: Set = ["carbonyl", "acid derivative", "carboxylic acid derivative"]
        let partial: [String: Set<String>] = [
            "aspirin": acid.union(derivative).union(["ring"]), "acetaminophen": derivative.union(["hydroxyl", "hydroxy", "ring"]),
            "dopamine": ["hydroxyl", "hydroxy", "ring"], "testosterone": ["carbonyl", "oxo", "double bond"], "glucose": ["alkoxy"], "sucrose": ["alkoxy"],
            "glyceraldehyde_3_phosphate": ["carbonyl", "ester", "phosphoryl"],
            "phosphoenolpyruvate": ["carbonyl", "carboxyl", "carboxy", "double bond", "ester", "phosphoryl"],
            "atp": ["ester", "anhydride", "acid anhydride", "phosphoryl", "phosphate", "diphosphate", "pyrophosphate", "alkoxy"],
            "glutathione": acid.union(derivative), "cystine": acid, "penicillin_g": acid.union(derivative).union(["ring", "tertiary amide"]),
            "ascorbic_acid": ["carbonyl", "ester", "carboxylic ester", "carboxylate ester", "carboxylic acid ester", "double bond", "hydroxyl", "hydroxy"],
            "ubiquinone_1": ["carbonyl", "oxo", "diketone", "double bond", "alkoxy"], "acetoacetate": ["carbonyl", "oxo", "carboxyl", "carboxy"],
        ]
        var names = Set(deck.groups.flatMap { $0.names + $0.specificNames + $0.partialNames } + terms.other_terms + terms.fragment_names)
        for molecule in deck.molecules {
            names.formUnion(molecule.parts.flatMap(\.specificNames))
            names.formUnion(molecule.alsoRightNames + molecule.partialNames + molecule.askAgainNames)
        }
        names = Set(names.map { $0.lowercased() })
        for molecule in deck.molecules {
            let answer = fullAnswer(molecule)
            #expect(deck.read(answer, for: molecule).isRight)
            var listed = Set(molecule.parts.flatMap(\.specificNames) + molecule.alsoRightNames)
            for id in molecule.parts.map(\.groupID) + molecule.alsoRight { listed.formUnion(try #require(deck.group(id)).names) }
            // Each text is read on its own, so one long list does for all of them.
            let extras = names.sorted(), entries = deck.read(extras, for: molecule).entries
            var right: Set<String> = [], incomplete: Set<String> = []
            for (extra, entry) in zip(extras, entries) {
                if case .right = entry { right.insert(extra) } else if entry == .partial { incomplete.insert(extra) }
            }
            #expect(right.subtracting(listed.map { $0.lowercased() }).isEmpty, "\(molecule.name)")
            #expect(incomplete == partial[String(molecule.id.dropFirst("fg.mol.".count))], "\(molecule.name)")
        }
    }

    /// "Diphosphoester" is two edits from "phosphoester", but it is not a typo of it.
    @Test func aCountInFrontOfANameIsNeverATypo() throws {
        func counted(_ name: String) -> [String] {
            let words = name.lowercased().split(separator: " ").map(String.init)
            return ["di", "bi", "tri", "mono", "poly"].flatMap { count in
                words.indices.map { i in
                    var words = words
                    words[i] = count + words[i]
                    return words.joined(separator: " ")
                } + (name.hasPrefix("phospho") ? ["phospho" + count + name.dropFirst(7)] : [])
            }
        }
        for group in deck.groups {
            for name in group.names + group.specificNames {
                for typed in counted(name) {
                    if case .right(_, isExact: false) = deck.read(typed, for: group) { Issue.record("\(typed) for \(group.name)") }
                }
            }
        }
        for molecule in deck.molecules {
            // The groups' own names are covered above.
            let typed = Set((molecule.parts.flatMap(\.specificNames) + molecule.alsoRightNames).flatMap(counted)).sorted()
            for (text, entry) in zip(typed, deck.read(typed, for: molecule).entries) {
                if case .right = entry { Issue.record("\(text) in \(molecule.name)") }
            }
        }
        #expect(try read("dicarboxylate", "carboxylate") == .unclear && read("diphosphoesters", "phosphate_ester") == .unclear)
        #expect(try read("phosphodiester", "phosphate_ester") == .wrong(groupID: nil))
        // A misspelled "phosphodiester" isn't one either.
        for typed in ["phosphodester", "phosphdiester", "phosphodiester bond", "phosphodiestr"] {
            if case .right = try read(typed, "phosphate_ester") { Issue.record("\(typed)") }
        }
    }

    /// Vitamin C has both alcohol and enol OH groups.
    @Test func aHydroxylAsksAgainWhereItCouldBeTwoGroups() throws {
        #expect(try entry("hydroxyl", "ascorbic_acid") == .partial && entry("hydroxyl", "glucose") == .right(groupIDs: ["fg.alcohol"]))
    }

    @Test func aMoleculeHighlightsOneGroupAtATime() throws {
        let molecule = try molecule("glutathione")
        #expect(molecule.structure.atoms.filter(\.sideChain).isEmpty && molecule.structure.bonds.filter(\.sideChain).isEmpty)
        let amides = molecule.structure(highlighting: "fg.amide")
        #expect(amides.atoms.filter(\.sideChain).map(\.element).sorted() == ["C", "C", "N", "N", "O", "O"])
        #expect(amides.bonds.filter(\.sideChain).count == 4)
        #expect(amides.atoms.map(\.x) == molecule.structure.atoms.map(\.x) && amides.bonds.map(\.stereo) == molecule.structure.bonds.map(\.stereo))
        #expect(molecule.structure(highlighting: "fg.ether") == molecule.structure)
    }

    @Test func aMixUpShowsTheNoteForThatPair() throws {
        #expect(try #require(deck.contrast(for: "fg.ester", confusedWith: "fg.ether")).contains("neither"))
        for group in deck.groups { #expect(deck.contrast(for: group.id) != nil) }
    }

    @Test func aDeckWithoutADrawingIsRefused() throws {
        #expect(throws: DeckError.missingStructure("fg.alcohol")) {
            try FunctionalGroupDeck(deck: file("functional_groups.json"), structures: Data(#"{"schema_version":1,"structures":[]}"#.utf8))
        }
    }
}
