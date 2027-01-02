import DendriteCore
import Foundation
import Testing
@testable import DendriteAppCore

/// Everything here runs against the fake provider.
@MainActor struct SessionTests {
    private let request = SessionTests.request(.five)

    private static func request(_ length: SessionLength) -> SessionRequest {
        let syllabus = try! StarterBank.demo().syllabus
        return SessionRequest(topicID: "transcription", syllabus: syllabus, existing: ["Demo prompt?"], length: length)!
    }

    private func signedIn() async -> (Harness, AppModel) {
        let h = Harness()
        let app = h.app()
        app.signIn(); await app.task?.value
        return (h, app)
    }

    private func failure(_ app: AppModel) async -> SessionFailure? {
        do { _ = try await app.makeSession(request) { _ in }; return nil } catch { return error as? SessionFailure }
    }

    private func body(_ request: URLRequest) throws -> [String: Any] {
        try #require(JSONSerialization.jsonObject(with: request.httpBody!) as? [String: Any])
    }

    /// Changes the first `count` entries of a list in a fake answer.
    private func edit(_ key: String, first count: Int, _ change: @escaping (inout [String: Any]) -> Void) -> (inout [String: Any]) -> Void {
        { answer in
            var items = answer[key] as! [[String: Any]]
            for index in items.indices.prefix(count) { change(&items[index]) }
            answer[key] = items
        }
    }

    @Test func aSessionTakesExactlyThreeRequests() async throws {
        let (h, app) = await signedIn()
        for length in SessionLength.allCases {
            let before = h.requests("/responses").count
            var stages: [SessionStage] = []
            let session = try await app.makeSession(Self.request(length)) { stages.append($0) }
            #expect(session.questions.count == length.questions && !session.isShort && session.dropped.isEmpty)
            #expect(Set(session.questions.map(\.id)).count == length.questions)
            #expect(session.questions.allSatisfy { $0.sources.map(\.url.absoluteString) == [MockProvider.sessionPage] })
            #expect(stages == [.drafting, .checking, .reviewing])
            #expect(h.requests("/responses").count == before + 3)
        }
        #expect(app.activity == nil && !app.isMakingSession)
    }

    /// As when a timed section opens during the first request. By the second, the sign-in has run out.
    @Test func aBatchThatHasToStopDoesNotRenewTheSignInFirst() async throws {
        let h = Harness()
        _ = try await h.flow.signIn(askForConsent: false)
        h.provider.respond = { [clock = h.clock] request in
            if request.url!.path().hasSuffix("/responses") { clock.advance(30 * 86_400) }
            return nil
        }
        let generator = SessionGenerator(inference: h.inference, willSend: { if !h.requests("/responses").isEmpty { throw Failure(.app, .busy) } })
        await #expect(throws: SessionFailure(Failure(.app, .busy))) { _ = try await generator.make(request, model: "demo") { _ in } }
        #expect(h.requests("/responses").count == 1 && h.grants("refresh_token").isEmpty)
    }

    @Test func requestsSearchAllowedSitesAndSendOnlyTheTopic() async throws {
        let (h, app) = await signedIn()
        _ = try await app.makeSession(request) { _ in }
        let bodies = try h.requests("/responses").map(body)
        for body in bodies {
            #expect(Set(body.keys) == ["model", "store", "stream", "instructions", "input", "tools", "tool_choice", "include", "text"])
            #expect(body["store"] as? Bool == false && body["stream"] as? Bool == true)
            #expect(body["tool_choice"] as? String == "required" && body["include"] as? [String] == ["web_search_call.action.sources"])
            let tool = try #require((body["tools"] as? [[String: Any]])?.first)
            #expect(tool["type"] as? String == "web_search")
            #expect((tool["filters"] as? [String: [String]])?["allowed_domains"] == SourcePolicy.domains)
            let format = try #require((body["text"] as? [String: Any])?["format"] as? [String: Any])
            #expect(format["type"] as? String == "json_schema" && format["strict"] as? Bool == true)
            try checkStrict(#require(format["schema"] as? [String: Any]))
        }
        let inputs = bodies.compactMap { ($0["input"] as? [[String: String]])?.first?["content"] }
        let draft = try #require(JSONSerialization.jsonObject(with: Data(inputs[0].utf8)) as? [String: Any])
        #expect(Set(draft.keys) == ["topic_id", "topic", "subtopics", "facts", "existing", "question_count"])
        #expect(draft["topic_id"] as? String == "transcription" && draft["question_count"] as? Int == 8 && draft["existing"] as? [String] == ["Demo prompt?"])
        for hidden in ["correct", "explanation", "hint", "Add the tens first", "sources", "transcription", "Demo prompt?"] { #expect(!inputs[1].contains(hidden)) }
        // The third request comes after the blind answer, so it may hold the key.
        let review = try #require(JSONSerialization.jsonObject(with: Data(inputs[2].utf8)) as? [String: [[String: Any]]])["questions"]
        #expect(review?.count == 8 && review?.allSatisfy { Set($0.keys) == ["id", "question", "options", "answer", "hint", "explanation"] } == true)
    }

    /// Strict mode needs every property required and no others allowed, at every level.
    private func checkStrict(_ schema: [String: Any]) {
        if let properties = schema["properties"] as? [String: [String: Any]] {
            #expect(schema["additionalProperties"] as? Bool == false && Set(schema["required"] as? [String] ?? []) == Set(properties.keys))
            properties.values.forEach(checkStrict)
        }
        if let items = schema["items"] as? [String: Any] { checkStrict(items) }
    }

    @Test func wrongKeysAndFlaggedQuestionsAreDropped() async throws {
        let (h, app) = await signedIn()
        h.provider.editDraft = edit("questions", first: 2) { $0["correct_index"] = 1 }
        h.provider.editCheck = edit("results", first: 3) { if $0["id"] as? String == "q3" { $0["issue"] = "ambiguous" } }
        let session = try await app.makeSession(request) { _ in }
        #expect(session.questions.count == 5 && session.dropped == [.wrongKey, .wrongKey, .flagged])
    }

    @Test func unapprovedHintsAndExplanationsAreDropped() async throws {
        let (h, app) = await signedIn()
        h.provider.editReview = edit("results", first: 3) { $0[$0["id"] as? String == "q1" ? "hint" : "explanation"] = "rejected" }
        let session = try await app.makeSession(request) { _ in }
        #expect(session.questions.count == 5 && session.dropped == [.badHint, .badExplanation, .badExplanation])
        h.provider.editReview = edit("results", first: 6) { $0["hint"] = "rejected" }
        #expect(await failure(app) == .tooFewQuestions(kept: 2, needed: 3))
    }

    @Test func badSourcesAndRepeatsAreDroppedAndTheSessionIsShort() async throws {
        let (h, app) = await signedIn()
        var number = 0
        h.provider.editDraft = edit("questions", first: 4) {
            number += 1
            switch number {
            case 1: $0["sources"] = [["title": "Off the list", "url": "https://example.invalid/a"]]
            case 2: $0["sources"] = [["title": "Invented", "url": "https://openstax.org/invented"]]
            default: $0["question"] = "Demo question 6: what is 6 plus 10?"
            }
        }
        h.provider.editPages = { $0.append("https://example.invalid/a") }
        let session = try await app.makeSession(request) { _ in }
        // The first copy of the repeat has question 3's options, so the check disagrees with its key.
        #expect(session.isShort && session.questions.count == 3)
        #expect(session.dropped == [.badSource, .badSource, .duplicateQuestion, .duplicateQuestion, .wrongKey])
        #expect(!session.questions.flatMap(\.sources).contains { $0.url.absoluteString.contains("invented") || $0.url.host() == "example.invalid" })
    }

    /// A draft in subtopic order used to lose its last subtopic. How many questions the bank has on each stays on the iPad.
    @Test func theSessionReachesEverySubtopicAndTheCountsAreNotSent() async throws {
        let (h, app) = await signedIn(), syllabus = try StarterBank.demo().syllabus
        let plain = try #require(SessionRequest(topicID: "circuits", syllabus: syllabus, length: .five)), names = plain.subtopics
        #expect(names.count == 3)
        var number = 0
        h.provider.editDraft = edit("questions", first: 8) { $0["subtopic"] = names[number / 3 % 3]; number += 1 }
        #expect(try await app.makeSession(plain) { _ in }.questions.map(\.subtopic) == [0, 1, 2, 0, 1].map { names[$0] })
        let bank = BankSnapshot(questions: (1...2).compactMap { n in
            BankQuestion(topicID: "circuits", origin: .generated, content: SessionQuestion(
                id: "old\(n)", subtopic: names[0], prompt: "Old \(n)?", options: ["a", "b", "c", "d"].map { SessionOption(id: $0, text: $0) }, keyID: "a", hint: "h", explanation: "e",
                sources: [SessionSource(title: "S", url: URL(string: MockProvider.sessionPage)!)]))
        })
        #expect(bank.questions.count == 2)
        number = 0
        let request = try #require(SessionRequest(topicID: "circuits", syllabus: syllabus, bank: bank, length: .five)), before = h.requests("/responses").count
        #expect(try await app.makeSession(request) { _ in }.questions.map(\.subtopic) == [1, 2, 1, 2, 0].map { names[$0] })
        let input = try #require((body(h.requests("/responses")[before])["input"] as? [[String: String]])?.first?["content"])
        #expect(try Set(#require(JSONSerialization.jsonObject(with: Data(input.utf8)) as? [String: Any]).keys) == ["topic_id", "topic", "subtopics", "facts", "existing", "question_count"])
    }

    /// The fake starts at question 2 here, because the bank holds one prompt.
    @Test func aQuestionTheBankHasIsLeftOut() async throws {
        let (_, app) = await signedIn()
        let repeated = SessionRequest(
            topicID: "transcription", syllabus: try StarterBank.demo().syllabus, existing: ["demo question 2: what is 2 plus 10?"], length: .five)!
        let session = try await app.makeSession(repeated) { _ in }
        #expect(session.dropped == [.duplicateQuestion] && session.questions.count == 5 && !session.questions.contains { $0.prompt.contains("question 2:") })
    }

    @Test func aQuestionInAnOpenTimedSectionIsComparedButNeverSent() async throws {
        let (h, app) = await signedIn(), starter = try StarterBank.demo()
        let own = try #require(starter.questions.first { $0.topicID == "transcription" }), prompt = "demo question 2: what is 2 plus 10?"
        let held = try #require(BankQuestion(topicID: "transcription", origin: .starter, content: SessionQuestion(
            id: "held", subtopic: "Sums", prompt: prompt, options: own.content.options, keyID: "a", hint: "h", explanation: "e", sources: own.content.sources)))
        var bank = BankSnapshot(questions: [held])
        bank.heldQuestionIDs = ["held"]
        let session = try await app.makeSession(#require(SessionRequest(topicID: "transcription", syllabus: starter.syllabus, bank: bank, length: .five))) { _ in }
        #expect(session.dropped == [.duplicateQuestion] && !session.questions.contains { $0.prompt.contains("question 2:") })
        #expect(!String(decoding: try JSONSerialization.data(withJSONObject: body(#require(h.requests("/responses").first))), as: UTF8.self).contains("what is 2 plus 10"))
    }

    @Test func tooFewLeftIsAFailureAndIsNotRetried() async {
        var (h, app) = await signedIn()
        h.provider.editCheck = edit("results", first: 6) { $0["issue"] = "factual_error" }
        #expect(await failure(app) == .tooFewQuestions(kept: 2, needed: 3))
        #expect(h.requests("/responses").count == 2)

        // An unusable draft does not cost a second request.
        (h, app) = await signedIn()
        h.provider.editDraft = edit("questions", first: 7) { $0["sources"] = [[String: String]]() }
        #expect(await failure(app) == .tooFewQuestions(kept: 1, needed: 3))
        #expect(h.requests("/responses").count == 1)
    }

    @Test func aResponseWithoutUsableSearchResultsIsRefused() async {
        let (h, app) = await signedIn()
        h.provider.editPages = { $0 = [] }
        #expect(await failure(app) == .noSources)
        h.provider.editPages = { $0 = ["https://example.invalid/a"] }
        #expect(await failure(app) == .noSources)
        #expect(h.requests("/responses").count == 2)
    }

    @Test func providerProblemsHaveDistinctErrorsInEveryStep() async {
        let unsupported = { (param: String) in
            (400, MockProvider.json(["error": ["code": "subscription_sharing_unsupported_capability", "param": param]]))
        }
        let events = { (objects: [[String: Any]]) in (200, objects.reduce(Data()) { $0 + MockProvider.event($1) }) }
        let message: [String: Any] = ["type": "message", "content": [["type": "output_text", "text": "not JSON"]]]
        let search: [String: Any] = ["type": "web_search_call", "status": "completed",
                                     "action": ["type": "search", "sources": [["type": "url", "url": MockProvider.sessionPage]]] as [String: Any]]
        let limit = "subscription_sharing_usage_limit_exceeded"
        let cases: [((Int, Data), SessionFailure)] = [
            ((429, MockProvider.json(["error": ["code": limit]])), .usageLimit),
            (events([["type": "response.failed", "response": ["error": ["code": limit]]]]), .usageLimit),
            (unsupported("tools[0].type"), .searchUnavailable),
            (unsupported("tool_choice"), .searchUnavailable),
            ((400, MockProvider.json(["error": ["code": "unsupported_parameter", "param": "tools"]])), .searchUnavailable),
            (events([["type": "response.refusal.delta", "delta": "no"], ["type": "response.completed"]]), .refused),
            (events([["type": "response.output_item.done", "item": ["type": "message", "content": [["type": "refusal", "refusal": "no"]]] as [String: Any]],
                     ["type": "response.completed"]]), .refused),
            (events([["type": "response.incomplete", "response": ["incomplete_details": ["reason": "max_output_tokens"]]]]), .incomplete),
            (events([["type": "response.output_text.delta", "delta": "{"]]), .interrupted),
            (events([["type": "response.output_item.done", "item": search], ["type": "response.output_item.done", "item": message],
                     ["type": "response.completed"]]), .malformed),
            (events([["type": "response.output_item.done", "item": message], ["type": "response.completed"]]), .noSources),
        ]
        for (step, failingStep) in [SessionPrompt.draftName, SessionPrompt.checkName, SessionPrompt.reviewName].enumerated() {
            let (h, app) = await signedIn()
            for (index, (response, expected)) in cases.enumerated() {
                let before = h.requests("/responses").count
                h.provider.respond = { String(decoding: $0.httpBody ?? Data(), as: UTF8.self).contains(failingStep) ? response : nil }
                #expect(await failure(app) == expected, "case \(index)")
                #expect(h.requests("/responses").count == before + step + 1)
            }
        }
        // Another unsupported part, such as the answer format, is not reported as missing search.
        let (h, app) = await signedIn()
        h.provider.respond = { $0.url!.path().hasSuffix("/responses") ? unsupported("text.format") : nil }
        guard case .request(let failure) = await failure(app), case .provider = failure.kind else { Issue.record("wrong failure"); return }
    }

    @Test func otherProblemsKeepTheirOwnMessage() async {
        let h = Harness()
        guard case .request(let signedOut) = await failure(h.app()) else { Issue.record("wrong failure"); return }
        #expect(signedOut.kind == .notSignedIn && h.provider.requests.isEmpty)
        let (offline, app) = await signedIn()
        offline.provider.scenario = .offline
        guard case .request(let failure) = await failure(app) else { Issue.record("wrong failure"); return }
        #expect(failure.message.contains("offline"))
    }

    @Test func cancellingEitherStepStopsWithoutAnotherRequest() async throws {
        for (stage, sent) in [(SessionStage.drafting, 1), (.checking, 2), (.reviewing, 3)] {
            let (h, app) = await signedIn()
            h.provider.streamDelay = .milliseconds(50)
            let task = Task { try await app.makeSession(request) { _ in } }
            try await wait(for: "request \(sent)") { h.requests("/responses").count >= sent }
            task.cancel()
            await #expect(throws: CancellationError.self, "\(stage)") { try await task.value }
            #expect(h.requests("/responses").count == sent && app.activity == nil)
        }
    }

    @Test func onlyOneBatchRunsAtATimeAndChatDoesNotWait() async throws {
        let (h, app) = await signedIn()
        // The first draft waits until the tutor has answered.
        var isHeld = true
        h.provider.respond = { request in
            while isHeld, String(decoding: request.httpBody ?? Data(), as: UTF8.self).contains(SessionPrompt.draftName) { try await Task.sleep(for: .milliseconds(5)) }
            return nil
        }
        async let first = app.makeSession(request) { _ in }
        try await wait(for: "the first draft") { !h.requests("/responses").isEmpty }
        #expect(await failure(app) == .request(Failure(.app, .busy)))
        #expect(app.isMakingSession && app.activity == nil)
        var answer = ""
        try await app.reply(to: ChatPrompt(instructions: "", turns: [.init(isStudent: true, text: "Hi")], jpeg: nil)) { answer += $0 }
        #expect(!answer.isEmpty && app.isMakingSession, "the tutor answered first")
        isHeld = false
        _ = try await first
        #expect(h.requests("/responses").count == 4)
    }

    @Test func theLogHasNoStudyContent() async throws {
        let (h, app) = await signedIn()
        _ = try await app.makeSession(request) { _ in }
        h.provider.editPages = { $0 = [] }
        _ = await failure(app)
        for text in ["Demo", "sums", "ranscription", "openstax"] { #expect(!h.log.text.contains(text)) }
    }

    /// Pages the model chose to open prove nothing, because it writes those addresses itself.
    @Test func onlySearchResultsAndCitationsCountAsPages() async throws {
        let (h, _) = await signedIn()
        let items: [[String: Any]] = [
            ["type": "web_search_call", "status": "completed", "action": ["type": "open_page", "url": "https://openstax.org/opened"]],
            ["type": "web_search_call", "status": "failed", "action": ["type": "search", "sources": [["url": "https://openstax.org/failed"]]] as [String: Any]],
            ["type": "web_search_call", "status": "completed", "action": ["type": "search", "sources": [["url": "https://openstax.org/found"]]] as [String: Any]],
            ["type": "message", "content": [["type": "output_text", "text": "Searching."]]],
            ["type": "message", "content": [["type": "output_text", "text": "Done", "annotations": [["type": "url_citation", "url": "https://openstax.org/cited"]]] as [String: Any]]],
        ]
        let data = (items.map { ["type": "response.output_item.done", "item": $0] } + [["type": "response.completed"]]).reduce(Data()) { $0 + MockProvider.event($1) }
        h.provider.respond = { $0.url!.path().hasSuffix("/responses") ? (200, data) : nil }
        let reply = try await h.inference.generate(.session(.check([])), model: "m") { _ in }
        #expect(reply == ModelReply(text: "Done", searches: 1, pages: ["https://openstax.org/found", "https://openstax.org/cited"]))
    }
}
