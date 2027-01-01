@testable import DendriteCore
import Foundation
import Testing

private let folder = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../../curriculum").standardized
private func file(_ name: String) throws -> Data { try Data(contentsOf: folder.appending(path: name)) }

@Suite struct FunctionalGroupTests {
    private let deck: FunctionalGroupDeck

    init() throws {
        deck = try FunctionalGroupDeck(deck: file("functional_groups.json"), structures: file("functional_group_structures.json"))
    }

    private func read(_ text: String, _ group: String) throws -> FunctionalGroupDeck.Reading {
        deck.read(text, for: try #require(deck.group("fg." + group)))
    }
    private func molecule(_ id: String) throws -> FunctionalGroupDeck.Molecule { try #require(deck.molecules.first { $0.id == "fg.mol." + id }) }

    @Test func everythingLoadsWithStableIDs() throws {
        #expect(deck.groups.count == 35 && deck.molecules.count == 15 && deck.contrasts.count == 32)
        #expect(deck.groups.prefix(22).allSatisfy(\.isCore) && deck.groups.filter(\.isCore).count == 22)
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
    ]) func aTrueButIncompleteNameAsksAgain(_ typed: String, _ group: String) throws { #expect(try read(typed, group) == .partial) }

    @Test(arguments: [
        ("ether", "ester", "ether"), ("ester", "ether", "ester"), ("amine", "amide", "amine"), ("amide", "amine", "amide"), ("imine", "amine", "imine"),
        ("acetal", "hemiacetal", "acetal"), ("hemiacetal", "acetal", "hemiacetal"), ("ketal", "acetal", "ketal"), ("hemiketal", "hemiacetal", "hemiketal"),
        ("alcohol", "phenol", "alcohol"), ("alcohol", "enol", "alcohol"), ("aldehyd", "ketone", "aldehyde"), ("secondary amine", "amine", "amine"),
        ("3° alcohol", "alcohol", "alcohol"), ("thiol", "sulfide", "thiol"), ("alkyne", "alkene", "alkyne"),
    ]) func anotherGroupIsWrong(_ typed: String, _ group: String, _ named: String) throws {
        #expect(try read(typed, group) == .wrong(groupID: "fg." + named))
    }

    /// Real terms close to a group's name are never typos of it.
    @Test(arguments: [("alkane", "alkene"), ("acetyl", "acetal"), ("acetate", "acetal"), ("lactose", "lactone"), ("ketose", "ketone"), ("sulfate", "sulfide"), ("nitrate", "nitrile"), ("peroxide", "epoxide"), ("sulfone", "sulfide")])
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
        #expect(result.entries == [.right(groupID: "fg.carboxylic_acid"), .right(groupID: "fg.ester"), .right(groupID: "fg.arene")])
        #expect(result.isRight && result.missing.isEmpty && !result.needsAnotherTry)
        let attempt = result.grade(texts)
        #expect(attempt.response.isIndependentSuccess && attempt.cardID == "fg.mol.aspirin.groups")
        #expect(!result.grade(texts, assistance: .hint).response.isIndependentSuccess)
    }

    @Test func aMissingOrWrongGroupIsNotRight() throws {
        let molecule = try molecule("aspirin")
        let missing = deck.read(["ester", "phenyl"], for: molecule)
        #expect(missing.missing == ["fg.carboxylic_acid"] && !missing.isRight && !missing.needsAnotherTry)
        #expect(missing.grade(["ester", "phenyl"]).response.isError)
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
        #expect(try deck.read(["acetyl", "methyl", "catechol", "glycoside"], for: molecule("aspirin")).entries.allSatisfy { $0 == .unclear })
        #expect(try read("methyl", "ether") == .wrong(groupID: nil))
    }

    @Test func groupsThatAreThereButNotAskedForAreNeverMistakes() throws {
        #expect(try deck.read(["alcohol", "acetal", "ketal"], for: molecule("sucrose")).isRight)
        #expect(try deck.read(["phosphate", "phosphoanhydride", "amine", "alcohol", "ether"], for: molecule("atp")).isRight)
        #expect(try !deck.read(["alcohol", "ketal"], for: molecule("sucrose")).isRight)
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
