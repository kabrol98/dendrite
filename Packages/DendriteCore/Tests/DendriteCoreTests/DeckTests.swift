import DendriteCore
import Foundation
import Testing

private let curriculumFolder = URL(filePath: #filePath)
    .deletingLastPathComponent().appending(path: "../../../../curriculum").standardized

func loadDeck() throws -> AminoAcidDeck {
    try AminoAcidDeck(
        deck: Data(contentsOf: curriculumFolder.appending(path: "amino_acids.json")),
        structures: Data(contentsOf: curriculumFolder.appending(path: "amino_acid_structures.json")))
}

@Suite struct DeckTests {
    @Test func everyAminoAcidHasADrawingAndCards() throws {
        let deck = try loadDeck()
        #expect(deck.aminoAcids.count == 20)
        #expect(deck.aminoAcids.prefix(5).map(\.code1) == ["D", "N", "K", "E", "Q"])
        #expect(deck.questions[.structure]?.count == 20 && deck.questions[.code]?.count == 40)
        #expect(Set(deck.cards.map(\.id)).count == 60)
        #expect(deck.questions[.drawing] == nil)
    }

    @Test func structureAndCodeAreSeparateSkills() throws {
        let deck = try loadDeck()
        let structure = Set(deck.questions[.structure]!.map(\.card.skill))
        let code = Set(deck.questions[.code]!.map(\.card.skill))
        #expect(structure == ["structure"] && code == ["one_letter_code"])
    }

    @Test func namesAndAliasesAreAcceptedButAbbreviationsAskAgain() throws {
        let deck = try loadDeck()
        let question = deck.questions[.structure]![0]
        for answer in ["Aspartate", " aspartic ACID "] {
            #expect(question.item.grade(.answer(answer)).response.isIndependentSuccess)
            #expect(deck.recognized(answer, for: question)?.aminoAcid.code1 == "D")
        }
        #expect(question.item.grade(.answer("Asparagine")).response.isError)
        #expect(deck.recognized("asparagine", for: question)?.aminoAcid.code1 == "N")
        for unclear in ["Asp", "D", "acid", ""] { #expect(deck.recognized(unclear, for: question) == nil) }

        let reverse = deck.questions[.code]!.first { $0.asksForCode }!
        #expect(deck.recognized("d", for: reverse)?.aminoAcid.code1 == "D")
        #expect(deck.recognized("B", for: reverse) == nil && deck.recognized("Aspartate", for: reverse) == nil)
    }

    @Test(arguments: [
        ("aspertic acid", "D"), ("Aspartic", "D"), ("aspartat", "D"), ("glutemic acid", "E"), ("glutamic", "E"),
        ("asperagine", "N"), ("glutamime", "Q"), ("tirosine", "Y"), ("phenylalinine", "F"), ("triptophane", "W"),
        ("isolucine", "I"), ("luecine", "L"), ("argenine", "R"), ("methionin", "M"),
    ])
    func smallSpellingMistakesAreRead(_ typed: String, _ code: String) throws {
        let deck = try loadDeck()
        let question = try #require(deck.questions[.structure]!.first { $0.aminoAcidID == deck.aminoAcids.first { $0.code1 == code }?.id })
        let read = try #require(deck.recognized(typed, for: question))
        #expect(read.aminoAcid.code1 == code && !read.isExact)
        #expect(question.item.grade(.answer(typed), reading: read.answer).response == .answered(optionID: typed, isCorrect: true, assistance: .none))
    }

    /// Between two amino acids, or the name of another molecule.
    @Test(arguments: ["lycine", "glutamin", "glutamite", "glutamine acid", "aspartine", "cystine", "cytosine", "guanine", "adenine", "tyramine", "histamine", "phenylamine"])
    func unclearSpellingsAskAgain(_ typed: String) throws {
        let deck = try loadDeck()
        #expect(deck.recognized(typed, for: deck.questions[.structure]![0]) == nil)
    }

    @Test func everyRightNameIsReadAsItself() throws {
        let deck = try loadDeck()
        for acid in deck.aminoAcids {
            for name in acid.names {
                let read = deck.recognized(name, for: deck.questions[.structure]![0])
                #expect(read?.aminoAcid.id == acid.id && read?.isExact == true)
            }
        }
    }

    @Test func aMixUpShowsTheNoteForThatPair() throws {
        let deck = try loadDeck()
        let note = try #require(deck.contrast(for: "aa.asp", confusedWith: "aa.glu"))
        #expect(note.contains("Asp") && note.contains("Glu"))
        #expect(deck.contrast(for: "aa.asp") != nil)
        #expect(deck.contrast(for: "aa.gly") == nil)
    }

    /// The description is read aloud before the answer is revealed.
    @Test func descriptionsDoNotNameTheAminoAcid() throws {
        for acid in try loadDeck().aminoAcids {
            for name in acid.names { #expect(!acid.sideChain.localizedCaseInsensitiveContains(name), "\(acid.name)") }
            // Whole words only: "phenyl" is not "Phe".
            #expect(!acid.sideChain.split { !$0.isLetter }.contains { $0 == acid.code3 }, "\(acid.name)")
        }
    }

    @Test func drawnChargesMatchPhysiologicalPH() throws {
        let deck = try loadDeck()
        for acid in deck.aminoAcids {
            let expected = ["D": -1, "E": -1, "K": 1, "R": 1][acid.code1] ?? 0
            #expect(acid.structure.atoms.filter(\.sideChain).map(\.charge).reduce(0, +) == expected, "\(acid.name)")
            #expect(acid.structure.bonds.contains { $0.stereo != nil } == (acid.code1 != "G"), "\(acid.name)")
        }
    }

    @Test func aDeckWithoutADrawingIsRefused() throws {
        let deck = try Data(contentsOf: curriculumFolder.appending(path: "amino_acids.json"))
        #expect(throws: DeckError.missingStructure("aa.ala")) {
            try AminoAcidDeck(deck: deck, structures: Data(#"{"schema_version":1,"structures":[]}"#.utf8))
        }
    }
}
