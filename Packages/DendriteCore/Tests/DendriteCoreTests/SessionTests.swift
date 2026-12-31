import Foundation
import Testing
@testable import DendriteCore

@Suite struct SessionTests {
    private static let page = "https://openstax.org/books/demo/pages/1"
    private static let other = "https://bio.libretexts.org/Demo/2"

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

    private func screen(_ questions: [[String: Any]], primer: String = "Primer.", primerURL: String = page, returned: [String] = [page]) throws -> SessionScreen {
        let draft: [String: Any] = ["primer": ["text": primer, "sources": [["title": "Demo", "url": primerURL]]], "questions": questions]
        var random = Seeded()
        return SessionScreen(try JSONDecoder().decode(SessionDraft.self, from: JSONSerialization.data(withJSONObject: draft)), returned: returned, using: &random)
    }

    private func check(_ results: [[String: Any]]) throws -> SessionCheck {
        try JSONDecoder().decode(SessionCheck.self, from: JSONSerialization.data(withJSONObject: ["results": results]))
    }

    private func result(_ id: String, _ answer: String, issue: String = "none", url: String = other) -> [String: Any] {
        ["id": id, "answer": answer, "issue": issue, "sources": [["title": "Check", "url": url]]]
    }

    @Test func lengthsHaveDocumentedNumbers() {
        #expect(SessionLength.allCases.map(\.questions) == [5, 10, 15])
        #expect(SessionLength.allCases.map(\.drafted) == [8, 14, 20])
        #expect(SessionLength.allCases.map(\.minimum) == [3, 5, 8])
    }

    @Test func requestsAreTrimmedAndLimited() throws {
        #expect(try SessionRequest(topic: " Operons\n", length: .ten).topic == "Operons")
        #expect(throws: SessionRequest.Problem.emptyTopic) { try SessionRequest(topic: " ", length: .ten) }
        #expect(throws: SessionRequest.Problem.topicTooLong) { try SessionRequest(topic: String(repeating: "a", count: 201), length: .ten) }
        #expect(throws: SessionRequest.Problem.focusTooLong) { try SessionRequest(topic: "a", focus: String(repeating: "a", count: 1_001), length: .ten) }
    }

    @Test func onlyHTTPSPagesOnAllowedSitesAreSources() {
        for good in [Self.page, Self.other, "https://pmc.ncbi.nlm.nih.gov/articles/PMC1/", "https://OPENSTAX.org:443/a"] {
            #expect(SourcePolicy.canonical(good) != nil, "\(good)")
        }
        for bad in ["http://openstax.org/a", "https://openstax.org", "https://openstax.org/", "https://openstax.org.evil.invalid/a",
                    "https://notopenstax.org/a", "https://user@openstax.org/a", "https://openstax.org:8443/a", "https://nih.gov/a",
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
            (.malformed, { $0["explanation"] = "See https://example.invalid/x" }),
            (.malformed, { $0["hint"] = "Bell \u{7}" }),
            (.duplicateOptions, { $0["options"] = ["1", "2", "2 ", "3"] }),
            (.badSource, { $0["sources"] = [[String: String]]() }),
            (.badSource, { $0["sources"] = [["title": "x", "url": "https://example.invalid/a"]] }),
            (.badSource, { $0["sources"] = [["title": "x", "url": "https://openstax.org/invented"]] }),
            (.badSource, { $0["sources"] = [["title": "x", "url": Self.page], ["title": "y", "url": "https://openstax.org/invented"]] }),
            (.duplicateQuestion, { $0["question"] = "what is 1  PLUS 1?" }),
        ]
        for (index, (reason, edit)) in cases.enumerated() {
            let screen = try screen([question(1), question(2, edit)])
            #expect(screen.candidates.count == 1 && screen.dropped == [reason], "case \(index)")
        }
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

    @Test func aPrimerWithABadSourceIsLeftOut() throws {
        #expect(try screen([question(1)]).primer?.sources.count == 1)
        #expect(try screen([question(1)], primerURL: "https://openstax.org/invented").primer == nil)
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

    @Test func aSessionSurvivesEncoding() throws {
        let screen = try screen([question(1)])
        let session = StudySession(
            id: "s", created: Date(timeIntervalSince1970: 0), request: try SessionRequest(topic: "Sums", focus: "f", length: .ten),
            primer: screen.primer, questions: screen.candidates, dropped: [.flagged])
        #expect(session.isShort)
        #expect(try JSONDecoder().decode(StudySession.self, from: JSONEncoder().encode(session)) == session)
    }
}
