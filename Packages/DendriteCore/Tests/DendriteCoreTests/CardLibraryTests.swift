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
        syllabus: Syllabus(
            Data(contentsOf: curriculum.appending(path: "syllabus.json")),
            searchWords: Data(contentsOf: curriculum.appending(path: "search_words.json"))),
        cardFiles: files.map { try Data(contentsOf: $0) })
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
    private func schedule(_ record: FactRecord = FactRecord()) -> CardSchedule { CardSchedule(cards: cards, record: record) }
    /// Core facts as the daily review would introduce them.
    private func coming(_ order: CardOrder, _ record: FactRecord = FactRecord(), at now: StudyMoment = noon(20)) -> [FactCard] {
        schedule(record).unseen(order, at: now).compactMap(\.fact)
    }
    private func answer(_ record: inout FactRecord, _ id: String, _ now: StudyMoment, right: Bool = true) {
        record.reviews.append(FactReview(id: "r\(record.reviews.count)", cardID: id, response: .typed("a", isRight: right), moment: now))
    }

    @Test func importantTopicsComeFirstInEachTurn() {
        let sizes = Dictionary(grouping: library.cards.filter(\.isCore), by: broad).mapValues(\.count)
        for (category, cards) in Dictionary(grouping: coming(cards.order), by: \.categoryID) {
            let first = cards.prefix(Set(cards.map(\.topicID)).count).map { sizes[broad($0)]! }
            #expect(first == first.sorted(by: >), "\(category)")
        }
    }

    @Test func weakTopicsSupplyEveryOtherFactAndTakeTurns() {
        let weak = ["enzymes", "glucose_pathways"]
        let watched = library.syllabus.topics(forLesson: "transcription", title: ""), sorted = coming(CardOrder(cards, watched: watched, weak: weak))
        let start = sorted.prefix(12)
        #expect(start.enumerated().allSatisfy { ($0 % 2 == 0) == weak.contains(broad($1)) })
        #expect(stride(from: 0, to: 12, by: 2).map { broad(start[$0]) } == [weak[0], weak[1], weak[0], weak[1], weak[0], weak[1]], "the most pressing first")
        #expect(watched.contains(start[1].topicID) && watched.contains(start[3].topicID), "then logged lessons")
        #expect(Set(sorted) == Set(library.cards.filter(\.isCore)))
        #expect(CardOrder(cards, watched: watched, weak: ["no_such_topic"]) == CardOrder(cards, watched: watched))
    }

    /// Every third when many categories have one, and the rest goes on in its usual order.
    @Test func manyWeakCategoriesLeaveMoreRoomForTheOthers() {
        let weak = ["enzymes", "glucose_pathways", "covalent_bonding", "associative_learning"], ids = Set(weak)
        #expect(Set(library.syllabus.topics.filter { ids.contains($0.id) }.map(\.categoryID)).count == 4)
        let sorted = coming(CardOrder(cards, weak: weak))
        #expect(sorted.prefix(30).enumerated().allSatisfy { ($0 % 3 == 0) == ids.contains(broad($1)) })
        #expect(sorted.filter { !ids.contains(broad($0)) } == coming(cards.order).filter { !ids.contains(broad($0)) })
        #expect(coming(CardOrder(cards, weak: Array(weak.prefix(3)))).prefix(30).enumerated().allSatisfy { ($0 % 2 == 0) == weak.prefix(3).contains(broad($1)) })
    }

    /// With room for one new card a day, the turn goes on from the day before.
    @Test(arguments: [2, 3]) func aDayWithRoomForOneCardGivesEverySideItsTurn(_ every: Int) {
        let order = CardOrder(cards.all, library: library, weak: ["enzymes"], weakEvery: every)
        var record = FactRecord(), turns: [Bool] = []
        for day in 1...12 {
            let card = coming(order, record, at: noon(day))[0]
            turns.append(broad(card) == "enzymes")
            answer(&record, card.id, noon(day))
        }
        #expect(turns == (0..<12).map { $0 % every == 0 })
    }

    /// Skipped and hidden cards, and those met before, take no turn.
    @Test func onlyCardsThatCanComeUseUpATurn() {
        let order = CardOrder(cards, weak: ["enzymes"]), first = coming(order).filter { broad($0) == "enzymes" }.map(\.id)
        var record = FactRecord()
        record.set(.flagged, first[0], noon(1)); record.set(.known, first[1], noon(1)); record.set(.flagged, coming(order)[1].id, noon(1))
        answer(&record, coming(order)[3].id, noon(1))
        for id in first[2...4] { answer(&record, id, noon(2)) }
        // A weak one was last, so the others are next.
        let left = coming(order, record, at: noon(3)), count = left.count { broad($0) == "enzymes" }
        #expect(count == first.count - 5)
        #expect(left.prefix(count * 2).enumerated().allSatisfy { ($0 % 2 == 1) == (broad($1) == "enzymes") })
    }

    /// By how many were met, wherever those are in the file.
    @Test func theWeakTopicWithTheFewestCardsMetGoesFirst() {
        let weak = ["enzymes", "glucose_pathways"], order = CardOrder(cards, weak: weak)
        var record = FactRecord()
        for card in coming(order).filter({ broad($0) == weak[0] }).suffix(3) { answer(&record, card.id, noon(1)) }
        let next = coming(order, record, at: noon(2)).map(broad).filter(weak.contains)
        #expect(Array(next.prefix(6)) == [weak[1], weak[1], weak[1], weak[0], weak[1], weak[0]])
    }

    /// Weak topics decide which new cards come, never which reviews wait.
    @Test func dueReviewsWaitAsTheyDidBefore() {
        var record = FactRecord()
        let core = library.cards.filter { $0.isCore && $0.typedItem != nil }.prefix(200)
        for card in core { answer(&record, card.id, noon(1)) }
        func offer(_ weak: [String]) -> CardSchedule.Offer {
            schedule(record).offer(at: noon(9), mcat: nil, practiceExams: [], order: CardOrder(cards, weak: weak))
        }
        let plain = offer([]), weak = offer([broad(core.last!), broad(core[100])])
        #expect(plain.waiting.count > 50 && weak.due == plain.due && weak.waiting == plain.waiting)
    }

    /// Nothing answered today changes what else comes today, in whatever order she takes the cards.
    @Test func anAnswerNeverReshufflesToday() {
        var record = FactRecord()
        func weak(_ now: StudyMoment) -> [String] {
            TopicStrengths(
                syllabus: library.syllabus, curriculum: Curriculum(), history: StudyHistory([]), bank: QuestionBank(BankSnapshot()), cards: schedule(record),
                mistakes: MistakeLog(), before: now).needingCards
        }
        func offer(_ now: StudyMoment) -> CardSchedule.Offer {
            schedule(record).offer(at: now, mcat: LocalDay("2027-06-30"), practiceExams: [], order: CardOrder(cards, weak: weak(now)))
        }
        let typed = library.cards.filter { $0.isCore && $0.typedItem != nil && broad($0) == "enzymes" }.prefix(5)
        #expect(typed.count == 5)
        let planned = offer(noon(1)).new
        for (index, card) in typed.enumerated() { answer(&record, card.id, noon(1, index), right: false) }
        #expect(weak(noon(1, 30)).isEmpty)
        let after = offer(noon(1, 30)).new
        #expect(!after.isEmpty && after == Array(planned.filter { id in !typed.contains { $0.id == id } }.prefix(after.count)))

        #expect(weak(noon(2)) == ["enzymes"])
        // Started cards stay due whatever the order.
        let tomorrow = offer(noon(2))
        #expect(Set(tomorrow.due) == Set(typed.map(\.id)) && schedule(record).hasWeakCardsLeft(CardOrder(cards, weak: weak(noon(2)))))
        let new = tomorrow.new.filter { id in cards.card(id)?.fact.map(broad) == "enzymes" }
        #expect(abs(new.count * 2 - tomorrow.new.count) <= 1)
        // The last one first. The rest of the day holds the same cards.
        for (index, id) in tomorrow.new.reversed().prefix(4).enumerated() {
            answer(&record, id, noon(2, index))
            let left = Set(tomorrow.new).subtracting(record.reviews.map(\.cardID)), now = offer(noon(2, index)).new
            #expect(Set(now).isSubset(of: left), "\(index)")
        }
    }

    /// A student who started a card that was later replaced keeps its reviews.
    @Test func aReplacedCardKeepsItsReviews() throws {
        var record = FactRecord()
        let old = "5c.how_to_resolve", new = "5c.separating_enantiomers_name"
        #expect(schedule().card(old)?.isCore == false && schedule().card(new)?.isCore == true)
        #expect(!schedule().unseen(cards.order, at: noon(1)).contains { $0.id == old })
        record.reviews.append(FactReview(id: "a", cardID: old, response: .rated(.matched), moment: noon(1)))
        let now = schedule(record)
        #expect(now.offer(at: noon(2), mcat: nil, practiceExams: []).due == [old] && now.pending.map(\.cardID) == [old])
        #expect(now.unseen(cards.order, at: noon(2)).contains { $0.id == new } && now.results.core.correct == 0)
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
