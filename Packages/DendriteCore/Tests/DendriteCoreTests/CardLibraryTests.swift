@testable import DendriteCore
import Foundation
import Testing

private let curriculum = URL(filePath: #filePath)
    .deletingLastPathComponent().appending(path: "../../../../curriculum").standardized

func loadLibrary() throws -> CardLibrary {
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
        #expect(library.cards.count == library.syllabus.categories.map { library.cards(categoryID: $0.id).count }.reduce(0, +))
    }

    @Test func everyWrittenCategoryHasCoreCards() throws {
        let library = try loadLibrary(), written = Set(library.cards.map(\.categoryID))
        #expect(written.count >= 2)
        for category in written { #expect(library.cards(categoryID: category).contains { $0.isCore }, "\(category)") }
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
func syllabusJSON(_ old: String = "", _ new: String = "") -> Data {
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

/// Every card that ships.
func loadCards() throws -> RecallCards { RecallCards(library: try loadLibrary(), aminoAcids: try loadDeck(), groups: try loadGroups()) }

private func edited(_ json: String, _ old: String, _ new: String) -> Data {
    precondition(old.isEmpty || json.contains(old))
    return Data((old.isEmpty ? json : json.replacingOccurrences(of: old, with: new)).utf8)
}

@Suite struct CardOrderTests {
    private let library: CardLibrary, cards: RecallCards
    init() throws {
        library = try loadLibrary()
        cards = RecallCards(library: library)
    }

    @Test func everyCategoryIsReachedEarlyAndEvenly() {
        let core = library.cards.filter(\.isCore), sorted = cards.order.sorted(cards.all).compactMap(\.fact)
        #expect(Set(sorted.prefix(core.count)) == Set(core), "core cards come before the others")
        let totals = Dictionary(grouping: core, by: \.categoryID).mapValues(\.count)
        for share in [0.25, 0.5, 0.75] {
            let met = Dictionary(grouping: sorted.prefix(Int(Double(core.count) * share)), by: \.categoryID).mapValues(\.count)
            for (category, total) in totals { #expect(abs(Double(met[category] ?? 0) - Double(total) * share) <= 1.5, "\(category) at \(share)") }
        }
    }

    @Test func topicsTakeTurnsWithinACategory() {
        for (_, cards) in Dictionary(grouping: cards.order.sorted(cards.all).compactMap(\.fact).filter(\.isCore), by: \.categoryID) {
            let topics = Set(cards.map(\.topicID))
            #expect(Set(cards.prefix(topics.count).map(\.topicID)) == topics)
        }
    }

    @Test func watchedLessonsComeFirstAndTheRestKeepsItsOrder() {
        let watched = library.syllabus.topics(forLesson: "user.1", title: "Glycolysis"), order = CardOrder(cards, watched: watched)
        let sorted = order.sorted(cards.all).compactMap(\.fact).filter(\.isCore), first = sorted.prefix { watched.contains($0.topicID) }
        #expect(!first.isEmpty && !sorted.dropFirst(first.count).contains { watched.contains($0.topicID) })
        #expect(Set(sorted) == Set(library.cards.filter(\.isCore)))
    }

    private func broad(_ card: FactCard) -> String { TopicStrengths.LessonTopics(library.syllabus).broad[card.topicID]! }
    private func core(_ order: CardOrder, without met: Set<String> = []) -> [FactCard] {
        order.sorted(cards.all).compactMap(\.fact).filter { $0.isCore && !met.contains($0.id) }
    }

    @Test func importantTopicsComeFirstInEachTurn() {
        let sizes = Dictionary(grouping: library.cards.filter(\.isCore), by: broad).mapValues(\.count)
        for (category, cards) in Dictionary(grouping: core(cards.order), by: \.categoryID) {
            let first = cards.prefix(Set(cards.map(\.topicID)).count).map { sizes[broad($0)]! }
            #expect(first == first.sorted(by: >), "\(category)")
        }
    }

    @Test func weakTopicsSupplyEveryOtherFactAndTakeTurns() {
        let weak = ["enzymes", "glucose_pathways"]
        let watched = library.syllabus.topics(forLesson: "transcription", title: ""), sorted = core(CardOrder(cards, watched: watched, weak: weak))
        let start = sorted.prefix(12)
        #expect(start.enumerated().allSatisfy { ($0 % 2 == 0) == weak.contains(broad($1)) })
        #expect(stride(from: 0, to: 12, by: 2).map { broad(start[$0]) } == [weak[0], weak[1], weak[0], weak[1], weak[0], weak[1]], "the most pressing first")
        #expect(watched.contains(start[1].topicID) && watched.contains(start[3].topicID), "then logged lessons")
        #expect(Set(sorted) == Set(library.cards.filter(\.isCore)))
        #expect(CardOrder(cards, watched: watched, weak: ["no_such_topic"]) == CardOrder(cards, watched: watched))
    }

    /// Cards already met must not use up the turns of weak topics.
    @Test func aTopicThatTurnsWeakComesNextWhateverWasMet() {
        let weak = "enzymes", met = Set(core(cards.order).prefix(300).map(\.id))
        let left = library.cards.filter { $0.isCore && broad($0) == weak && !met.contains($0.id) }
        #expect(!left.isEmpty)
        let start = core(CardOrder(cards, weak: [weak], met: met), without: met).prefix(left.count * 2)
        #expect(start.enumerated().allSatisfy { ($0 % 2 == 0) == (broad($1) == weak) })
    }

    /// Nothing answered today changes what comes next today, or moves a review.
    @Test func anAnswerNeverReshufflesToday() {
        var record = FactRecord()
        func schedule() -> CardSchedule { CardSchedule(cards: cards, record: record) }
        func weak(_ now: StudyMoment) -> [String] {
            TopicStrengths(
                syllabus: library.syllabus, curriculum: Curriculum(), history: StudyHistory([]), bank: QuestionBank(BankSnapshot()), cards: schedule(),
                mistakes: MistakeLog(), before: now).needingCards
        }
        func offer(_ now: StudyMoment) -> CardSchedule.Offer {
            schedule().offer(at: now, mcat: LocalDay("2027-06-30"), practiceExams: [], order: schedule().order(watched: [], weak: weak(now), at: now))
        }
        func miss(_ id: String, _ now: StudyMoment) {
            record.reviews.append(FactReview(id: "r\(record.reviews.count)", cardID: id, response: .typed("no", isRight: false), moment: now))
        }
        let topic = "enzymes", typed = library.cards.filter { $0.isCore && $0.typedItem != nil && broad($0) == topic }.prefix(5)
        #expect(typed.count == 5)
        let planned = offer(noon(1)).new
        for (index, card) in typed.enumerated() { miss(card.id, noon(1, index)) }
        #expect(weak(noon(1, 30)).isEmpty)
        let after = offer(noon(1, 30)).new
        #expect(!after.isEmpty && after == Array(planned.filter { id in !typed.contains { $0.id == id } }.prefix(after.count)))

        #expect(weak(noon(2)) == [topic])
        let order = schedule().order(watched: [], weak: weak(noon(2)), at: noon(2)), next = order.sorted(cards.all.filter { $0.isCore && !schedule().isSeen($0.id) })
        #expect(broad(next[0].fact!) == topic && schedule().hasWeakCardsLeft(order))
        // Started cards stay due whatever the order.
        #expect(Set(offer(noon(2)).due) == Set(typed.map(\.id)))
    }

    @Test func aLessonIsFoundByIDOrByItsWords() {
        func names(_ id: String, _ title: String) -> Set<String> {
            let found = library.syllabus.topics(forLesson: id, title: title)
            return Set(library.syllabus.topics.filter { found.contains($0.id) }.map(\.name))
        }
        #expect(names("transcription", "Anything").contains("Transcription"))
        #expect(names("transcription", "Anything").contains("Transfer and ribosomal RNA") == (library.syllabus.topics.first { $0.name == "Transfer and ribosomal RNA" }?.parentID == "transcription"))
        #expect(names("user.1", "michaelis-menten KINETICS") == ["Michaelis-Menten kinetics"])
        #expect(names("user.1", "Lecture 12: Disulfide bonds between cysteines, part 2") == ["Disulfide bonds between cysteines"])
        #expect(names("user.1", "The structural level").contains("The four structural levels"))
        let cell = names("user.1", "Cell")
        #expect(cell.contains("Cell theory") && cell.contains("Cell cycle and checkpoints") && !cell.contains("Batteries") && !cell.contains("Electrochemical cells"))
        #expect(names("user.1", "Learning and memory").isSuperset(of: ["Associative learning", "Learning by watching", "Memory", "Forgetting and memory errors"]))
        #expect(names("user.1", "Work & Energy") == ["Work", "Mechanical energy and power"])
        #expect(names("user.1", "Electrochemistry and batteries").contains("Batteries"))
        #expect(names("user.1", "Amino acids").contains("Peptide bonds, made and broken") == names("amino_acids", "").contains("Peptide bonds, made and broken"))
        for title in ["", "and", "Chapter 4", "Basket weaving"] { #expect(names("user.1", title).isEmpty, "\(title)") }
    }

    @Test func searchFindsEveryWordInTheQuestionAnswerOrTopic() throws {
        let card = try #require(library.cards.first { $0.typedItem != nil }), name = library.syllabus.topics.first { $0.id == card.topicID }!.name
        for text in [card.prompt, card.answer.uppercased(), name, "  \(name) \(card.answer) ", card.typedItem!.acceptedAnswers.last!] {
            #expect(library.search(text).contains(card), "\(text)")
        }
        #expect(library.search("michaélis").map(\.id) == library.search("Michaelis").map(\.id) && !library.search("michaelis").isEmpty)
        #expect(library.search("  ").isEmpty && library.search("michaelis zzzz").isEmpty)
    }

    @Test(arguments: [("FADH2", "FADH₂"), ("NAD+", "NAD⁺"), ("PO4", "PO₄"), ("-30.5", "−30.5"), ("(1->4)", "(1→4)")])
    func searchFindsSymbolsTypedOnAPlainKeyboard(typed: String, shown: String) {
        let found = library.search(typed)
        #expect(found.contains { ($0.prompt + $0.answer).contains(shown) })
        #expect(Set(found.map(\.id)) == Set(library.search(shown).map(\.id)))
    }

    @Test func cardsShowProperSymbols() {
        let plain = /->|\d x \d|\d\^\d|\b(?:FADH2|CO2|H2O|O2)\b|\bNADP?\+|(?:^|[\s(])-\d/
        for card in library.cards {
            for text in [card.prompt, card.answer, card.explanation] { #expect(!text.contains(plain), "\(card.id): \(text)") }
        }
    }

    @Test(arguments: [("krebs", "citric_acid_cycle"), ("TCA", "citric_acid_cycle"), ("Ohm's law", "resistance"), ("Freud", "personality")])
    func searchFindsEveryCardOfATopicByAnEverydayName(_ text: String, _ topicID: String) throws {
        let found = library.search(text).map(\.id), topic = library.cards(topicID: topicID, includingSubtopics: false).map(\.id)
        #expect(!topic.isEmpty && Set(found).isSuperset(of: topic) && Set(found).count == found.count, "\(text)")
    }

    /// The names of categories hold words such as "protein", which would bring in every card below them.
    @Test func aCategoryNameBringsInNoCards() {
        let protein = library.search("protein"), withTheWord = protein.filter { card in
            (card.prompt + card.answer + (library.syllabus.topics.first { $0.id == card.topicID }?.name ?? "")).localizedCaseInsensitiveContains("protein")
        }
        #expect(withTheWord.count > 90 && protein.count < withTheWord.count + 10, "\(protein.count), \(withTheWord.count)")
    }

    @Test func cardsWithTheWordsComeBeforeTheRestOfATopic() throws {
        let found = library.search("krebs"), first = try #require(found.first)
        #expect((first.prompt + first.answer).localizedCaseInsensitiveContains("krebs"))
        #expect(!(found.last!.prompt + found.last!.answer).localizedCaseInsensitiveContains("krebs"))
    }
}
