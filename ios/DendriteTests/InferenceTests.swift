import Foundation
import Testing
@testable import Dendrite

@MainActor struct InferenceTests {
    private func signedIn() async throws -> Harness {
        let h = Harness()
        _ = try await h.flow.signIn()
        return h
    }

    private func events(_ objects: [[String: Any]]) -> (Int, Data) { (200, objects.reduce(Data()) { $0 + MockProvider.event($1) }) }
    private let delta: [String: Any] = ["type": "response.output_text.delta", "delta": "part"]

    @Test func modelsShowsOnlyListedOnesInServerOrder() async throws {
        let h = try await signedIn()
        #expect(try await h.inference.models().map(\.slug) == ["gpt-mock-small", "gpt-mock-large"])
        #expect(h.requests("/models")[0].value(forHTTPHeaderField: "Authorization") == "Bearer " + h.store.credentials!.accessToken)
    }

    @Test func anOpenAIStyleListWithoutModelsIsMalformed() async throws {
        let h = try await signedIn()
        h.provider.respond = { _ in (200, MockProvider.json(["data": [["id": "x"]]])) }
        #expect(await kind { _ = try await h.inference.models() } == .malformed)
    }

    @Test func aTextRequestStreamsAndSendsOnlySupportedFields() async throws {
        let h = try await signedIn()
        var text = ""
        try await h.inference.generate(.text, model: "m") { text += $0 }
        #expect(text.hasPrefix("Mock answer: a ribosome"))
        let request = h.requests("/responses")[0]
        #expect(ProviderConfig.openAI.responsesURL.absoluteString == "https://api.openai.com/v1/responses")
        let body = try #require(JSONSerialization.jsonObject(with: request.httpBody!) as? [String: Any])
        #expect(Set(body.keys) == ["model", "input", "store", "stream"])
        #expect(body["store"] as? Bool == false && body["stream"] as? Bool == true)
        #expect(body["input"] as? [[String: String]] == [["role": "user", "content": Prompt.explanation]])
    }

    @Test func imageAndStructuredRequestsUseTheDocumentedShapes() throws {
        let png = Data([0x89, 0x50, 0x4E, 0x47])
        let image = try #require(JSONSerialization.jsonObject(with: Prompt.image(png: png).body(model: "m")) as? [String: Any])
        let content = try #require((image["input"] as? [[String: Any]])?[0]["content"] as? [[String: String]])
        #expect(content.map { $0["type"] } == ["input_text", "input_image"])
        #expect(content[1]["image_url"] == "data:image/png;base64," + png.base64EncodedString())
        let structured = try #require(JSONSerialization.jsonObject(with: Prompt.structured.body(model: "m")) as? [String: Any])
        let format = try #require((structured["text"] as? [String: Any])?["format"] as? [String: Any])
        #expect(format["type"] as? String == "json_schema" && format["strict"] as? Bool == true)
        let schema = try #require(format["schema"] as? [String: Any])
        #expect(Set(schema["required"] as! [String]) == Set((schema["properties"] as! [String: Any]).keys))
    }

    @Test func questionsAreValidated() {
        #expect(Question.parse(#"{"question":"Q","option_a":"x","option_b":"y","correct_option":"b"}"#)?.correct_option == "b")
        for bad in ["", "hello", #"{"question":"Q","option_a":"x","option_b":"y","correct_option":"c"}"#,
                    #"{"question":"Q","option_a":"x","option_b":"x","correct_option":"a"}"#,
                    #"{"question":" ","option_a":"x","option_b":"y","correct_option":"a"}"#] {
            #expect(Question.parse(bad) == nil)
        }
    }

    @Test func anInterruptedStreamKeepsPartialTextAndIsNotRetried() async throws {
        let h = try await signedIn()
        h.provider.scenario = .interruptedStream
        var text = ""
        #expect(await kind { try await h.inference.generate(.text, model: "m") { text += $0 } } == .interrupted)
        #expect(!text.isEmpty && h.requests("/responses").count == 1)
    }

    @Test func rateLimitIsReportedAndNotRetried() async throws {
        let h = try await signedIn()
        h.provider.scenario = .rateLimit
        let failure = await kind { try await h.inference.generate(.text, model: "m") { _ in } }
        guard case .provider(let error) = failure else { Issue.record("wrong failure"); return }
        #expect(error.status == 429 && error.rawCode == "subscription_sharing_usage_limit_exceeded")
        #expect(h.requests("/responses").count == 1 && h.store.credentials != nil)
    }

    @Test func terminalStreamEventsAreClassified() async throws {
        let h = try await signedIn()
        let id = "req_" + String(repeating: "0", count: 32)
        let failed: [String: Any] = ["type": "response.failed", "response": ["error": ["code": "subscription_sharing_usage_unavailable"]]]
        let cases: [([[String: Any]], Failure.Kind)] = [
            ([delta, failed], .provider(ProviderError(status: nil, rawCode: "subscription_sharing_usage_unavailable", requestID: id))),
            ([delta, ["type": "error", "code": "server_error"]], .provider(ProviderError(status: nil, rawCode: "server_error", requestID: id))),
            ([delta, ["type": "response.incomplete", "response": ["incomplete_details": ["reason": "content_filter"]]]], .incomplete(.code("content_filter"))),
            ([["type": "response.refusal.delta", "delta": "no"], ["type": "response.completed"]], .refused),
            ([delta], .interrupted),
        ]
        for (objects, expected) in cases {
            h.provider.respond = { _ in self.events(objects) }
            #expect(await kind { try await h.inference.generate(.text, model: "m") { _ in } } == expected)
        }
        #expect(h.requests("/responses").count == cases.count)
    }

    @Test func cancellingStopsTheStream() async throws {
        let h = try await signedIn()
        h.provider.streamDelay = .milliseconds(20)
        var text = ""
        let task = Task { try await h.inference.generate(.text, model: "m") { text += $0 } }
        while text.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(!text.contains("protein"))
    }

    @Test func revokedAccessIsConfirmedByARefreshAndTheRequestIsNotRepeated() async throws {
        let h = try await signedIn()
        h.provider.scenario = .revoked
        #expect(await kind { try await h.inference.generate(.text, model: "m") { _ in } } == .revoked)
        #expect(h.requests("/responses").count == 1 && h.grants("refresh_token").count == 1)
        #expect(h.store.credentials == nil && h.store.registration?.clientID != nil)
        #expect(h.log.text.contains("http=401 code=subscription_sharing_invalid_user"))
    }

    @Test func a401WithWorkingRefreshKeepsAccessAndDoesNotRepeat() async throws {
        let h = try await signedIn()
        h.provider.respond = { $0.url!.path().hasSuffix("/responses") ? (401, MockProvider.json(["detail": "text"])) : nil }
        let failure = await kind { try await h.inference.generate(.text, model: "m") { _ in } }
        guard case .provider(let error) = failure else { Issue.record("wrong failure"); return }
        #expect(error.status == 401 && error.code == nil)
        #expect(h.requests("/responses").count == 1 && h.store.credentials != nil)
    }

    @Test func eventsSplitAcrossChunksAreParsed() {
        var parser = SSEParser()
        let events = Data("event: x\r\ndata: one\r\n\r\n: comment\ndata: two\ndata: three\n\n".utf8).flatMap { parser.feed(Data([$0])) }
        #expect(events == ["one", "two\nthree"])
    }

    // MARK: Real URLSession transport, with every request answered by a local stub

    @Test func liveTransportRefusesOtherHostsAndRedirects() async throws {
        let transport = URLSessionTransport(configuration: Stub.configuration())
        for address in ["https://example.invalid/v1", "http://api.openai.com/v1/models"] {
            await #expect(throws: URLError.self) { _ = try await transport.send(URLRequest(url: URL(string: address)!)) }
        }
        let (response, _) = try await transport.send(URLRequest(url: URL(string: "https://api.openai.com/redirect")!))
        #expect(response.statusCode == 302)
    }

    @Test func liveTransportStreamsWithBlankLines() async throws {
        let transport = URLSessionTransport(configuration: Stub.configuration())
        let (_, chunks) = try await transport.stream(URLRequest(url: URL(string: "https://api.openai.com/stream")!))
        var parser = SSEParser()
        var events: [String] = []
        for try await chunk in chunks { events += parser.feed(chunk) }
        #expect(events == ["one", "two"])
    }
}

/// Answers every request locally, so tests of the live transport never reach the network.
private final class Stub: URLProtocol {
    static func configuration() -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [Stub.self]
        return configuration
    }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let redirect = request.url!.path() == "/redirect"
        let response = HTTPURLResponse(url: request.url!, statusCode: redirect ? 302 : 200, httpVersion: "HTTP/1.1",
                                       headerFields: redirect ? ["Location": "https://api.openai.com/stream"] : ["Content-Type": "text/event-stream"])!
        if redirect {
            client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: URL(string: "https://api.openai.com/stream")!), redirectResponse: response)
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        if !redirect { for text in ["data: one\n", "\nda", "ta: two\n\n"] { client?.urlProtocol(self, didLoad: Data(text.utf8)) } }
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
