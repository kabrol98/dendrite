import DendriteCore
import Foundation
import Testing

private let curriculum = URL(filePath: #filePath)
    .deletingLastPathComponent().appending(path: "../../../../curriculum").standardized

private func loadLibrary() throws -> CardLibrary {
    let files = try FileManager.default
        .contentsOfDirectory(at: curriculum.appending(path: "cards"), includingPropertiesForKeys: nil)
        .filter { $0.pathExtension == "json" }
        .sorted { $0.lastPathComponent < $1.lastPathComponent }
    return try CardLibrary(
        syllabus: Data(contentsOf: curriculum.appending(path: "syllabus.json")), cardFiles: files.map { try Data(contentsOf: $0) })
}

@Suite struct CardLibraryTests {
    @Test func theRealFilesLoad() throws {
        let library = try loadLibrary()
        #expect(library.syllabus.categories.count == 31)
        #expect(Set(library.syllabus.curriculum.topics.flatMap(\.sectionTags)) == ["BB", "CP", "PS"])
        for id in ["amino_acids", "transcription", "translation", "gene_regulation", "protein_structure"] {
            #expect(library.syllabus.topics.contains { $0.id == id })
        }
        #expect(!library.cards(categoryID: "1A").isEmpty && !library.cards(categoryID: "1D").isEmpty)
        #expect(library.cards.count == library.syllabus.categories.map { library.cards(categoryID: $0.id).count }.reduce(0, +))
    }

    @Test func bothWrittenCategoriesHaveCoreCards() throws {
        let library = try loadLibrary()
        for category in ["1A", "1D"] { #expect(library.cards(categoryID: category).contains { $0.isCore }) }
    }

    @Test(arguments: [("", false), (#", "core": null"#, false), (#", "core": false"#, false), (#", "core": true"#, true)])
    func aCardIsCoreOnlyWhenItsFileSaysSo(_ field: String, _ expected: Bool) throws {
        let old = #""kind": "reveal""#
        let library = try CardLibrary(syllabus: syllabusJSON(), cardFiles: [cardsJSON(old, old + field)])
        #expect(library.cards.map(\.isCore) == [false, expected])
    }

    @Test func everyAcceptedAnswerIsGradedCorrect() throws {
        for card in try loadLibrary().cards {
            guard let item = card.typedItem else { continue }
            for answer in item.acceptedAnswers + [card.answer] {
                #expect(item.grade(.answer(answer)).response.isIndependentSuccess, "\(card.id): \(answer)")
            }
            #expect(card.reviewCard?.id == card.id && card.reviewCard?.topicID == card.topicID)
        }
    }

    @Test func cardIDsDoNotClashWithTheAminoAcidDeck() throws {
        let deck = try loadDeck()
        let taken = Set(deck.cards.map(\.id) + deck.aminoAcids.map(\.drawingItemID))
        #expect(try loadLibrary().cards.allSatisfy { !taken.contains($0.id) })
    }

    @Test func selfRatedCardsNeverReachTheScheduler() throws {
        let library = try CardLibrary(syllabus: syllabusJSON(), cardFiles: [cardsJSON()])
        let reveal = try #require(library.cards.first { $0.id == "1a.r" })
        #expect(reveal.kind == .reveal && reveal.reviewCard == nil && reveal.typedItem == nil)
        #expect(library.cards.compactMap(\.reviewCard).map(\.id) == ["1a.t"])
    }

    @Test func aBroaderTopicIncludesTheCardsUnderIt() throws {
        let library = try CardLibrary(syllabus: syllabusJSON(), cardFiles: [cardsJSON()])
        #expect(library.cards(topicID: "enzymes").map(\.id) == ["1a.t", "1a.r"])
        #expect(library.cards(topicID: "enzymes", includingSubtopics: false).map(\.id) == ["1a.t"])
        #expect(library.cards(topicID: "kinetics").map(\.id) == ["1a.r"])
        #expect(library.cards(topicID: "cells").isEmpty && library.cards(categoryID: "2A").isEmpty)
        #expect(library.syllabus.topics.first { $0.id == "kinetics" }?.parentID == "enzymes")
        #expect(library.syllabus.topics.first { $0.id == "enzymes" }?.parentID == nil)
    }

    @Test(arguments: [
        (#""id": "1a.r""#, #""id": "1a.t""#, CardLibraryError.duplicateID("1a.t")),
        (#""id": "1a.d""#, #""id": "1a.t""#, .duplicateID("1a.t")),
        (#""topic": "kinetics""#, #""topic": "nope""#, .unknownTopic("nope")),
        (#""topic": "kinetics""#, #""topic": "cells""#, .wrongCategory("1a.r")),
        (#""category": "1A""#, #""category": "9Z""#, .unknownCategory("9Z")),
        (#""prompt": "Why?""#, #""prompt": " ""#, .emptyField("1a.r")),
        ("https:", "http:", .badSource("s")),
        (#"["s"]"#, "[]", .badSource("1a.t")),
        (#"["s"]"#, #"["x"]"#, .badSource("1a.t")),
        (#"["Heat"]"#, #"["Cold"]"#, .badAnswerKey("1a.t")),
        (#"["Heat"]"#, #"["Heat", " "]"#, .badAnswerKey("1a.t")),
        (#""kind": "typed""#, #""kind": "reveal""#, .badAnswerKey("1a.t")),
        (#""kind": "reveal""#, #""kind": "typed""#, .badAnswerKey("1a.r")),
        (#""schema_version": 1"#, #""schema_version": 2"#, .unsupportedVersion),
    ])
    func brokenCardFilesAreRejected(_ old: String, _ new: String, _ error: CardLibraryError) {
        #expect(throws: error) { try CardLibrary(syllabus: syllabusJSON(), cardFiles: [cardsJSON(old, new)]) }
    }

    @Test func twoFilesForOneCategoryAreRejected() {
        #expect(throws: CardLibraryError.duplicateID("1A")) {
            try CardLibrary(syllabus: syllabusJSON(), cardFiles: [cardsJSON(), cardsJSON()])
        }
    }

    @Test(arguments: [
        (#""id": "cells""#, #""id": "enzymes""#, CardLibraryError.duplicateID("enzymes")),
        (#""parent": "1A""#, #""parent": "kinetics""#, .badParent("enzymes")),
        (#""parent": "1A""#, #""parent": "2A""#, .badParent("enzymes")),
        (#""section": "BB""#, #""section": "XX""#, .unknownSection("XX")),
        (#""also_in": ["2A"]"#, #""also_in": ["7Q"]"#, .unknownCategory("7Q")),
        (#""related_to", "cells""#, #""related_to", "nope""#, .unknownTopic("nope")),
        (#""related_to", "cells""#, #""cells""#, .malformedEdge(["enzymes", "cells"])),
        (#""name": "Cells""#, #""name": """#, .emptyField("cells")),
    ])
    func aBrokenSyllabusIsRejected(_ old: String, _ new: String, _ error: CardLibraryError) {
        #expect(throws: error) { try Syllabus(syllabusJSON(old, new)) }
    }
}

/// `old` is replaced by `new` to break the file in one way.
private func syllabusJSON(_ old: String = "", _ new: String = "") -> Data {
    edited(#"""
    {"schema_version": 1, "sections": [{"id": "BB", "name": "B"}],
     "categories": [{"id": "1A", "section": "BB", "name": "Proteins"}, {"id": "2A", "section": "BB", "name": "Cells"}],
     "topics": [
       {"id": "enzymes", "name": "Enzymes", "category": "1A", "parent": "1A", "disciplines": ["BC"], "also_in": ["2A"]},
       {"id": "kinetics", "name": "Kinetics", "category": "1A", "parent": "enzymes", "disciplines": ["BC"]},
       {"id": "cells", "name": "Cells", "category": "2A", "parent": "2A", "disciplines": ["BIO"]}],
     "edges": [["enzymes", "related_to", "cells"]]}
    """#, old, new)
}

private func cardsJSON(_ old: String = "", _ new: String = "") -> Data {
    edited(#"""
    {"schema_version": 1, "category": "1A", "sources": [{"id": "s", "title": "T", "url": "https://example.org/a"}],
     "cards": [
       {"id": "1a.t", "topic": "enzymes", "kind": "typed", "prompt": "What?", "answer": "Heat",
        "accepted_answers": ["Heat"], "explanation": "E", "sources": ["s"]},
       {"id": "1a.r", "topic": "kinetics", "kind": "reveal", "prompt": "Why?", "answer": "Because.",
        "explanation": "E", "sources": ["s"]}],
     "drawings_needed": [{"id": "1a.d", "topic": "kinetics", "description": "A curve."}]}
    """#, old, new)
}

private func edited(_ json: String, _ old: String, _ new: String) -> Data {
    precondition(old.isEmpty || json.contains(old))
    return Data((old.isEmpty ? json : json.replacingOccurrences(of: old, with: new)).utf8)
}
