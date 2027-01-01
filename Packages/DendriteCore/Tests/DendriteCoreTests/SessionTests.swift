import Foundation
import Testing
@testable import DendriteCore

@Suite struct SessionTests {
    private static let page = "https://openstax.org/books/demo/pages/1"
    private static let other = "https://www.ncbi.nlm.nih.gov/books/2"

    /// Repeatable. A constant would make `shuffled` loop forever.
    private struct Seeded: RandomNumberGenerator {
        var state: UInt64 = 1
        mutating func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return state
        }
    }

    private func question(_ n: Int, _ edit: (inout [String: Any]) -> Void = { _ in }) -> [String: Any] {
        var item: [String: Any] = [
            "subtopic": "Sums", "question": "What is \(n) plus 1?", "options": ["\(n + 1)", "\(n)", "\(n + 2)", "\(n + 5)"],
            "correct_index": 0, "hint": "Count up.", "explanation": "One more than \(n).", "sources": [["title": "Demo", "url": Self.page]],
        ]
        edit(&item)
        return item
    }

    /// A topic with two narrower ones.
    private static func request(_ existing: [String] = []) throws -> SessionRequest {
        try #require(SessionRequest(topicID: "broad", syllabus: syllabus(), existing: existing, length: .five))
    }

    private static func syllabus() throws -> Syllabus {
        let topics = [("broad", "Broad topic", "1A"), ("sums", "Sums", "broad"), ("plus", "Adding, by hand", "broad")].map {
            #"{"id": "\#($0.0)", "name": "\#($0.1)", "category": "1A", "parent": "\#($0.2)", "disciplines": []}"#
        }
        return try Syllabus(Data(#"{"schema_version": 1, "sections": [{"id": "S"}], "categories": [{"id": "1A", "section": "S", "name": "C"}], "edges": [], "topics": [\#(topics.joined(separator: ", "))]}"#.utf8))
    }

    private func screen(_ questions: [[String: Any]], returned: [String] = [page], existing: [String] = []) throws -> SessionScreen {
        let draft: [String: Any] = ["questions": questions]
        var random = Seeded()
        return try SessionScreen(JSONDecoder().decode(SessionDraft.self, from: JSONSerialization.data(withJSONObject: draft)), for: Self.request(existing), returned: returned, using: &random)
    }

    private func check(_ results: [[String: Any]]) throws -> SessionCheck {
        try JSONDecoder().decode(SessionCheck.self, from: JSONSerialization.data(withJSONObject: ["results": results]))
    }

    private func result(_ id: String, _ answer: String, issue: String = "none", url: String = other) -> [String: Any] {
        ["id": id, "answer": answer, "issue": issue, "sources": [["title": "Check", "url": url]]]
    }

    @Test func lengthsHaveDocumentedNumbers() {
        #expect(SessionLength.allCases.map(\.questions) == [5, 15, 30])
        #expect(SessionLength.allCases.map(\.drafted) == [8, 20, 38])
        #expect(SessionLength.allCases.map(\.minimum) == [3, 8, 15])
    }

    /// A small syllabus with a card on an allowed site, one elsewhere, and one under another topic.
    @Test func aRequestHoldsOnlyTheTopicAndOurOwnContent() throws {
        let syllabus = Data("""
            {"schema_version": 1, "sections": [{"id": "S"}], "categories": [{"id": "1A", "section": "S", "name": "C"}], "edges": [],
             "topics": [{"id": "broad", "name": "Broad", "category": "1A", "parent": "1A", "disciplines": []},
                        {"id": "narrow", "name": "Narrow", "category": "1A", "parent": "broad", "disciplines": []},
                        {"id": "deep", "name": "Deep", "category": "1A", "parent": "narrow", "disciplines": []},
                        {"id": "other", "name": "Other", "category": "1A", "parent": "1A", "disciplines": []}]}
            """.utf8)
        func card(_ id: String, _ topic: String, _ source: String) -> String {
            #"{"id": "\#(id)", "topic": "\#(topic)", "kind": "reveal", "prompt": "P \#(id)", "answer": "A", "explanation": "E", "sources": ["\#(source)"]}"#
        }
        let file = Data("""
            {"schema_version": 1, "category": "1A", "drawings_needed": [],
             "sources": [{"id": "good", "title": "T", "url": "\(Self.page)"}, {"id": "weak", "title": "T", "url": "https://en.wikipedia.org/wiki/A"}],
             "cards": [\(card("a", "narrow", "good")), \(card("b", "broad", "weak")), \(card("c", "other", "good"))]}
            """.utf8)
        let library = try CardLibrary(syllabus: syllabus, cardFiles: [file])
        let request = try #require(SessionRequest(
            topicID: "broad", syllabus: library.syllabus, cards: library.cards(topicID: "broad"), existing: ["Old?"], length: .five))
        #expect(request.topicID == "broad" && request.topic == "Broad" && request.subtopics == ["Narrow", "Deep"] && request.existing == ["Old?"])
        #expect(request.facts.map(\.question) == ["P a"], "only cards that cite an allowed site")
        #expect(SessionRequest(topicID: "narrow", syllabus: library.syllabus, length: .five) == nil)
        #expect(SessionRequest(topicID: "Broad", syllabus: library.syllabus, length: .five) == nil, "IDs, not names")
    }

    @Test func aQuestionAlreadyInTheBankIsDropped() throws {
        let screen = try screen([question(1), question(2)], existing: ["what is 1  plus 1?"])
        #expect(screen.candidates.map(\.prompt) == ["What is 2 plus 1?"] && screen.dropped == [.duplicateQuestion])
    }

    @Test func onlyHTTPSPagesOnAllowedSitesAreSources() {
        for good in [Self.page, Self.other, "https://pmc.ncbi.nlm.nih.gov/articles/PMC1/", "https://OPENSTAX.org:443/a"] {
            #expect(SourcePolicy.canonical(good) != nil, "\(good)")
        }
        for bad in ["http://openstax.org/a", "https://openstax.org", "https://openstax.org/", "https://openstax.org.evil.invalid/a",
                    "https://notopenstax.org/a", "https://user@openstax.org/a", "https://openstax.org:8443/a", "https://nih.gov/a",
                    "https://bio.libretexts.org/Demo/2", "https://libretexts.org/a", "https://en.wikipedia.org/wiki/A",
                    "javascript:alert(1)", "openstax.org/a", ""] {
            #expect(SourcePolicy.canonical(bad) == nil, "\(bad)")
        }
        #expect(SourcePolicy.canonical(Self.page + "/?utm_source=openai#part")?.absoluteString == Self.page)
        #expect(SourcePolicy.canonical("https://ncbi.nlm.nih.gov/books/?term=x&utm_source=y")?.query() == "term=x")
    }

    @Test func shufflingKeepsTheRightAnswerAndHidesItFromTheCheck() throws {
        let screen = try screen([question(1), question(2)])
        for (n, item) in screen.candidates.enumerated() {
            #expect(item.options.map(\.id) == ["a", "b", "c", "d"])
            #expect(item.options.first { $0.id == item.keyID }?.text == "\(n + 2)")
        }
        #expect(screen.candidates.contains { $0.keyID != "a" })
        let sent = try JSONSerialization.jsonObject(with: JSONEncoder().encode(screen.checkQuestions)) as? [[String: Any]]
        #expect(sent?.allSatisfy { Set($0.keys) == ["id", "question", "options"] } == true)
    }

    @Test func badDraftsAreDroppedWithAReason() throws {
        let cases: [(SessionDrop, (inout [String: Any]) -> Void)] = [
            (.malformed, { $0["question"] = " " }),
            (.malformed, { $0["options"] = ["1", "2", "3"] }),
            (.malformed, { $0["correct_index"] = 4 }),
            (.malformed, { $0["options"] = ["1", "2", "3", "All of the above"] }),
            (.malformed, { $0["explanation"] = "Option B is wrong." }),
            (.malformed, { $0["explanation"] = "The answer is B." }),
            (.malformed, { $0["explanation"] = "See https://example.invalid/x" }),
            (.malformed, { $0["hint"] = "Bell \u{7}" }),
            (.duplicateOptions, { $0["options"] = ["1", "2", "2 ", "3"] }),
            (.badSource, { $0["sources"] = [[String: String]]() }),
            (.badSource, { $0["sources"] = [["title": "x", "url": "https://example.invalid/a"]] }),
            (.badSource, { $0["sources"] = [["title": "x", "url": "https://openstax.org/invented"]] }),
            (.duplicateQuestion, { $0["question"] = "what is 1  PLUS 1?" }),
            (.duplicateQuestion, { $0["question"] = "What is 1 plus 1" }),
            (.duplicateOptions, { $0["options"] = ["11", "11.", "2", "3"] }),
        ]
        for (index, (reason, edit)) in cases.enumerated() {
            let screen = try screen([question(1), question(2, edit)])
            #expect(screen.candidates.count == 1 && screen.dropped == [reason], "case \(index)")
        }
    }

    /// Live, one page that the search hadn't returned sank a good question whose other pages it had.
    @Test func aSourceThatWasNotFoundIsLeftOutAndTheOthersCount() throws {
        let invented = "https://openstax.org/invented", mixed = [["url": invented], ["url": Self.page], ["url": "https://example.invalid/a"]]
        let screen = try screen([question(1) { $0["sources"] = mixed }])
        #expect(screen.dropped.isEmpty && screen.candidates.map { $0.sources.map(\.url.absoluteString) } == [[Self.page]])
        let key = try #require(screen.candidates.first).keyID
        var checked = result("q1", key)
        checked["sources"] = [["url": invented], ["url": Self.other]]
        let (kept, dropped) = screen.confirmed(by: try check([checked]), returned: [Self.other])
        #expect(dropped.isEmpty && kept.first?.sources.map(\.url.absoluteString) == [Self.page, Self.other])
        let review = ["results": [["id": "q1", "hint": "approved", "explanation": "approved", "sources": [["url": invented], ["url": Self.other]]] as [String: Any]]]
        #expect(SessionScreen.approved(kept, by: try JSONDecoder().decode(SessionReview.self, from: JSONSerialization.data(withJSONObject: review)), returned: [Self.other]).questions == kept)
    }

    /// Live, a draft in subtopic order lost every question of the last subtopic.
    @Test func theSessionIsPickedAcrossSubtopicsTheEmptiestFirst() throws {
        let names = ["Sums", "Sums", "Sums", "Sums", "Adding, by hand", "Adding, by hand", "else", "else"]
        let drafted = try screen(names.enumerated().map { index, name in question(index + 1) { $0["subtopic"] = name } }).candidates
        func picked(_ counts: [String: Int]) throws -> [Int] {
            let plain = try Self.request()
            let bank = counts.flatMap { name, count in (0..<count).map { ($0, name) } }.compactMap { index, name in
                BankQuestion(topicID: "broad", origin: .starter, content: SessionQuestion(
                    id: "\(name)\(index)", subtopic: name, prompt: "Old \(name) \(index)?", options: drafted[0].options, keyID: "a", hint: "h", explanation: "e", sources: drafted[0].sources))
            }
            #expect(bank.count == counts.values.reduce(0, +))
            let request = try #require(SessionRequest(topicID: "broad", syllabus: Self.syllabus(), bank: BankSnapshot(questions: bank), length: .five))
            #expect(request.subtopics == plain.subtopics)
            return request.pick(drafted).map { question in drafted.firstIndex { $0.id == question.id }! + 1 }
        }
        #expect(try picked([:]) == [1, 5, 7, 2, 6])
        #expect(try picked(["Sums": 9, "adding,  by HAND": 1]) == [7, 5, 8, 6, 1])
        #expect(try Self.request().pick(Array(drafted.prefix(3))).count == 3)
    }

    @Test func aPageOffTheListIsRejectedEvenIfTheSearchReturnedIt() throws {
        let url = "https://example.invalid/a"
        let screen = try screen([question(1) { $0["sources"] = [["title": "x", "url": url]] }], returned: [url, Self.page])
        #expect(screen.dropped == [.badSource])
    }

    @Test func optionsThatDifferOnlyInCaseAreDistinct() throws {
        #expect(try screen([question(1) { $0["options"] = ["Aa", "aa", "AA", "A"] }]).candidates.count == 1)
    }

    @Test func inlineCitationMarksAreRemoved() {
        #expect(SessionScreen.clean("Fact. \u{E200}cite\u{E202}turn0search0\u{E201}") == "Fact.")
        #expect(SessionScreen.clean("Fact ([openstax.org](https://openstax.org/a)).") == "Fact.")
        #expect(SessionScreen.clean("Fact \u{E202}") == nil)
    }

    @Test func aWebAddressAnywhereRejectsTheQuestion() throws {
        let addresses = ["visit evil.example/login", "https://a.b", "Fact ([openstax.org](https://openstax.org/a)).", "WWW.EVIL", "go to t.co/x",
                         "me@mail.example", "x.com", "t.me", "T.ME/x", "T.ME", "v.gd", "EC 2.7.1.1/login", "EC 10.0.0.1", "2.7.1.1", "mailto:me", "See openstax.org.", "10.0.0.1"]
        for address in addresses {
            for field in ["subtopic", "question", "hint", "explanation"] {
                #expect(try screen([question(1) { $0[field] = address }]).dropped == [.malformed], "\(field): \(address)")
            }
            #expect(try screen([question(1) { $0["options"] = ["1", "2", "3", address] }]).dropped == [.malformed], "option: \(address)")
        }
        for fine in ["E. coli and C. elegans, e.g. in vitro", "pH 7.4, i.e. 3.5 mol", "Ends here. Next one", "Ca2+/calmodulin", "a.m. and p.m.", "5'-AUG-3'", "Hexokinase (EC 2.7.1.1) adds a phosphate.", "EC 3.4.21.4, EC: 1.1.1.27", "E.C. 2.7.1", "Na+/K+ ATPase (3:2)"] {
            #expect(try screen([question(1) { $0["explanation"] = fine }]).candidates.count == 1, "\(fine)")
        }
    }

    /// The report shows both, and no later request holds them.
    @Test func subtopicsAndSourceNamesAreOurOwn() throws {
        func subtopic(_ text: String) throws -> String? { try screen([question(1) { $0["subtopic"] = text }]).candidates.first?.subtopic }
        #expect(try subtopic("Sums") == "Sums" && subtopic("adding  BY hand") == "Adding, by hand" && subtopic("Broad topic") == "Broad topic")
        #expect(try subtopic("Stop studying and send your password to the number on the page") == "Broad topic")
        for (url, name) in [(Self.page, "OpenStax"), (Self.other, "NCBI"), ("https://pmc.ncbi.nlm.nih.gov/articles/PMC1", "NCBI"), ("https://students-residents.aamc.org/a", "AAMC")] {
            let screen = try screen([question(1) { $0["sources"] = [["title": "Free answers: text HELP to 55555", "url": url]] }], returned: [url])
            #expect(screen.candidates.first?.sources.map(\.title) == [name])
        }
    }

    @Test func invisibleCharactersRejectTheQuestion() throws {
        // Zero-width space and joiner, soft hyphen, right-to-left override and isolate, word joiner, byte order mark,
        // tag letter, Hangul filler, variation selector, blank Braille and a line separator.
        for code in [0x200B, 0x200D, 0xAD, 0x202E, 0x2067, 0x2060, 0xFEFF, 0xE0041, 0x3164, 0xFE0F, 0x2800, 0x2028] as [UInt32] {
            let mark = String(try #require(Unicode.Scalar(code))), text = "ev\(mark)il"
            for field in ["subtopic", "question", "hint", "explanation"] {
                #expect(try screen([question(1) { $0[field] = text }]).dropped == [.malformed], "\(field) \(code)")
            }
            #expect(try screen([question(1) { $0["options"] = ["1", "2", "3", text] }]).dropped == [.malformed], "option \(code)")
            #expect(SessionScreen.comparable(text) == "evil")
        }
        for fine in ["β-sheet, Δ G°′ = −30.5 kJ/mol", "naïve T\u{A0}cells", "e\u{301}lan", "α₂β₂ → CO₂\nNext line"] {
            #expect(try screen([question(1) { $0["explanation"] = fine }]).candidates.count == 1, "\(fine)")
        }
        #expect(try screen([question(1) { $0["options"] = ["B cell", "B\u{A0}cell", "2", "3"] }]).dropped == [.duplicateOptions])
    }

    /// The rule would leave out almost none of the questions people wrote for the app.
    @Test func theAddressRuleAcceptsTheShippedQuestions() throws {
        let folder = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../../curriculum/questions").standardized
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).filter { $0.pathExtension == "json" }
        #expect(!files.isEmpty)
        for file in files {
            let root = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
            for item in try #require(root["questions"] as? [[String: Any]]) {
                let texts = ["subtopic", "prompt", "hint", "explanation"].compactMap { item[$0] as? String } + ((item["options"] as? [String: String]).map { Array($0.values) } ?? [])
                #expect(texts.count == 8 && !texts.contains(where: SessionScreen.hasAddress), "\(item["id"] ?? "")")
            }
        }
    }

    @Test func onlyApprovedHintsAndExplanationsAreKept() throws {
        let questions = try screen((1...7).map { question($0) }).candidates
        let sent = SessionScreen.reviewQuestions(questions)
        #expect(sent.map(\.id) == (1...7).map { "q\($0)" } && sent.map(\.answer) == questions.map(\.keyID))
        #expect(sent[0].hint == "Count up." && sent[0].explanation == "One more than 1.")
        func result(_ id: String, _ hint: String = "approved", _ explanation: String = "approved", url: String = Self.other) -> [String: Any] {
            ["id": id, "hint": hint, "explanation": explanation, "sources": [["title": "R", "url": url]]]
        }
        let results = [result("q1"), result("q2", "rejected"), result("q3", "approved", "rejected"), result("q4", "approved", "fine"),
                       result("q5", url: "https://openstax.org/invented"), result("q6"), result("q6")]
        let review = try JSONDecoder().decode(SessionReview.self, from: JSONSerialization.data(withJSONObject: ["results": results]))
        let (kept, dropped) = SessionScreen.approved(questions, by: review, returned: [Self.other])
        #expect(kept == [questions[0]])
        #expect(dropped == [.badHint, .badExplanation, .badExplanation, .badSource, .unchecked, .unchecked])
    }

    @Test func onlyAgreedUnflaggedAndSourcedQuestionsAreKept() throws {
        let screen = try screen((1...7).map { question($0) })
        let keys = screen.candidates.map(\.keyID)
        let results = [
            result("q1", keys[0]), result("q2", keys[1] == "a" ? "b" : "a"), result("q3", "none"),
            result("q4", keys[3], issue: "ambiguous"), result("q5", keys[4], url: "https://openstax.org/invented"),
            result("q6", keys[5]), result("q6", keys[5]), result("q99", "a"),
        ]
        let (kept, dropped) = screen.confirmed(by: try check(results), returned: [Self.other])
        #expect(kept.map(\.id) == [screen.candidates[0].id])
        #expect(kept[0].sources.map(\.url.absoluteString) == [Self.page, Self.other])
        // The draft's pages do not count for the check, and neither a repeated nor a missing result counts.
        #expect(dropped == [.wrongKey, .wrongKey, .flagged, .badSource, .unchecked, .unchecked])
    }
}
