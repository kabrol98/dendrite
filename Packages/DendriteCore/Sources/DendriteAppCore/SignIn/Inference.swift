import DendriteCore
import Foundation

public struct Model: Equatable, Identifiable, Sendable {
    public let slug: String
    public let name: String
    public var id: String { slug }

    public init(slug: String, name: String) {
        self.slug = slug
        self.name = name
    }

    /// Fast models that did well on test drawings, best first.
    private static let forDrawings = ["gpt-6.1-terra"]
    /// Names of sizes that must not check drawings. `gpt-6-luna` took about one wrong drawing in five for right.
    private static let tooSmall: Set<Substring> = ["luna", "mini", "nano"]

    /// Without a tested model, the tutor's is used unless it is too small. `nil` if nothing is good enough.
    public static func forDrawings(from models: [Model]) -> Model? {
        forDrawings.lazy.compactMap { slug in models.first { $0.slug == slug } }.first
            ?? models.first.flatMap { tooSmall.isDisjoint(with: $0.slug.lowercased().split(separator: "-")) ? $0 : nil }
    }
}

/// One tutor request: fixed instructions, the conversation so far and an optional screenshot.
public struct ChatPrompt: Equatable, Sendable {
    public struct Turn: Equatable, Sendable {
        public let isStudent: Bool
        public let text: String
        public init(isStudent: Bool, text: String) {
            self.isStudent = isStudent
            self.text = text
        }
    }
    public let instructions: String
    /// Oldest first. The last turn is the student's new message.
    public let turns: [Turn]
    public let jpeg: Data?
    /// The form the reply has to take. `nil` for plain text.
    public var format: Format?

    public init(instructions: String, turns: [Turn], jpeg: Data?, format: Format? = nil) {
        self.instructions = instructions
        self.turns = turns
        self.jpeg = jpeg
        self.format = format
    }

    /// A JSON schema in strict mode, which needs every property required and no others allowed.
    public struct Format: Equatable, Sendable {
        public let name: String
        public let schema: Data
        public init(name: String, schema: Data) {
            self.name = name
            self.schema = schema
        }
        public var field: [String: Any] {
            ["format": ["type": "json_schema", "name": name, "strict": true, "schema": (try? JSONSerialization.jsonObject(with: schema)) ?? [String: Any]()] as [String: Any]]
        }
    }

    /// The provider keeps nothing between requests, so the history is sent again each time.
    public var input: [[String: Any]] {
        turns.enumerated().map { index, turn in
            guard index == turns.count - 1, let jpeg else {
                return ["role": turn.isStudent ? "user" : "assistant", "content": turn.text]
            }
            return ["role": "user", "content": [
                ["type": "input_text", "text": turn.text],
                ["type": "input_image", "image_url": "data:image/jpeg;base64," + jpeg.base64EncodedString(), "detail": "auto"],
            ]]
        }
    }
}

/// The tutor's request, a study session's three, the check of a drawing, and the three fixed diagnostic ones. Diagnostic content is synthetic and shown before it is sent.
public enum Prompt: Sendable {
    case text, image(png: Data), structured, chat(ChatPrompt), session(SessionPrompt), drawing(DrawingCheck, jpeg: Data)

    public static let explanation = "In two short sentences, explain how translation turns mRNA into a protein."
    public static let imageQuestion = "This is a simple labeled diagram. In one sentence, say which labeled part reads the mRNA."
    public static let question = "Write one easy question about translation in protein synthesis, with exactly two answer options."

    public func body(model: String) throws -> Data {
        var body: [String: Any] = ["model": model, "store": false, "stream": true]
        switch self {
        case .text:
            body["input"] = [["role": "user", "content": Self.explanation]]
        case .image(let png):
            body["input"] = [["role": "user", "content": [
                ["type": "input_text", "text": Self.imageQuestion],
                ["type": "input_image", "image_url": "data:image/png;base64," + png.base64EncodedString(), "detail": "auto"],
            ]]]
        case .chat(let chat):
            body["instructions"] = chat.instructions
            body["input"] = chat.input
            if let format = chat.format { body["text"] = format.field }
        case .session(let session):
            body.merge(try session.fields()) { $1 }
        case .drawing(let check, let jpeg):
            body["instructions"] = check.instructions
            body["reasoning"] = ["effort": "low"]
            body["input"] = [["role": "user", "content": [
                ["type": "input_text", "text": check.message],
                ["type": "input_image", "image_url": "data:image/jpeg;base64," + jpeg.base64EncodedString(), "detail": "auto"],
            ]]]
            body["text"] = ["format": ["type": "json_schema", "name": DrawingCheck.schemaName, "strict": true, "schema": DrawingCheck.schema] as [String: Any]]
        case .structured:
            body["input"] = [["role": "user", "content": Self.question]]
            body["text"] = ["format": ["type": "json_schema", "name": "two_option_question", "strict": true, "schema": [
                "type": "object",
                "properties": ["question": ["type": "string"], "option_a": ["type": "string"], "option_b": ["type": "string"],
                               "correct_option": ["type": "string", "enum": ["a", "b"]]],
                "required": ["question", "option_a", "option_b", "correct_option"],
                "additionalProperties": false,
            ] as [String: Any]]]
        }
        return try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys, .withoutEscapingSlashes])
    }
}

public struct Question: Decodable, Equatable {
    public let question, option_a, option_b, correct_option: String

    /// Returns nil for anything malformed. The caller then shows plain text.
    public static func parse(_ text: String) -> Question? {
        guard let result = try? JSONDecoder().decode(Question.self, from: Data(text.utf8)),
              ["a", "b"].contains(result.correct_option), result.option_a != result.option_b,
              [result.question, result.option_a, result.option_b].allSatisfy({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else { return nil }
        return result
    }
}

/// A finished response, taken from the provider's completed output items.
public struct ModelReply: Equatable, Sendable {
    /// The last message. Earlier ones can be progress notes.
    public var text = ""
    /// Web searches that completed.
    public var searches = 0
    /// URLs the provider reported as search results or citations. Pages the model chose to open are left out,
    /// because it writes those addresses itself.
    public var pages: [String] = []
    /// The message itself was a refusal.
    public var refused = false

    fileprivate mutating func add(_ item: [String: Any]) {
        switch item["type"] as? String {
        case "web_search_call":
            guard item["status"] as? String == "completed", let action = item["action"] as? [String: Any],
                  action["type"] as? String == "search" else { return }
            searches += 1
            pages += (action["sources"] as? [[String: Any]] ?? []).compactMap { $0["url"] as? String }
        case "message":
            let parts = item["content"] as? [[String: Any]] ?? []
            text = parts.compactMap { $0["type"] as? String == "output_text" ? $0["text"] as? String : nil }.joined()
            if parts.contains(where: { $0["type"] as? String == "refusal" }) { refused = true }
            pages += parts.flatMap { $0["annotations"] as? [[String: Any]] ?? [] }
                .compactMap { $0["type"] as? String == "url_citation" ? $0["url"] as? String : nil }
        default: break
        }
    }
}

public struct InferenceClient: Sendable {
    public let config: ProviderConfig
    public let transport: any Transport
    public let vault: TokenVault
    public let log: StepLog

    public init(config: ProviderConfig, transport: any Transport, vault: TokenVault, log: StepLog) {
        self.config = config
        self.transport = transport
        self.vault = vault
        self.log = log
    }

    /// `willSend` as in `generate`. Renewing access can take a while.
    public func models(willSend: @MainActor () throws -> Void = {}) async throws -> [Model] {
        let token = try await vault.accessToken()
        try Task.checkCancellation()
        try await willSend()
        var request = URLRequest(url: config.modelsURL, timeoutInterval: 30)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        do {
            let (response, body) = try await transport.send(request, step: .models)
            guard let list = (try? JSONSerialization.jsonObject(with: body) as? [String: Any])?["models"] as? [[String: Any]] else {
                throw Failure(.models, .malformed)
            }
            let models = list.compactMap { item -> Model? in
                guard item["visibility"] as? String == "list", let slug = item["slug"] as? String else { return nil }
                return Model(slug: slug, name: item["display_name"] as? String ?? slug)
            }
            log.ok(.models, "model list received", status: response.statusCode, count: models.count)
            return models
        } catch let failure as Failure { throw try await afterRejection(failure, token: token) }
    }

    /// Sends exactly one generation. Returns only after `response.completed`. `willSend` runs just before it goes out, and stops
    /// it by throwing.
    @discardableResult
    public func generate(_ prompt: Prompt, model: String, willSend: @MainActor () throws -> Void = {}, onText: @MainActor (String) -> Void) async throws -> ModelReply {
        let token = try await vault.accessToken()
        try Task.checkCancellation()
        var request = URLRequest(url: config.responsesURL, timeoutInterval: 120)
        // Searching and reasoning can go quiet for longer than a chat answer.
        if case .session = prompt { request.timeoutInterval = 300 }
        request.httpMethod = "POST"
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        request.httpBody = try prompt.body(model: model)
        try await willSend()
        log.info(.stream, "sending one request", detail: .model(model))
        do {
            return try await stream(request, onText)
        } catch let failure as Failure { throw try await afterRejection(failure, token: token) }
    }

    private func stream(_ request: URLRequest, _ onText: @MainActor (String) -> Void) async throws -> ModelReply {
        let (response, chunks) = try await mappingNetworkErrors(.stream) { try await transport.stream(request) }
        guard response.statusCode == 200 else {
            var body = Data()
            try await mappingNetworkErrors(.stream) {
                for try await chunk in chunks where body.count < 65_536 { body += chunk }
            }
            throw Failure(.stream, .provider(ProviderError(response: response, body: body)))
        }
        log.ok(.stream, "stream opened", status: response.statusCode, detail: .requestID(response.requestID))
        var parser = SSEParser()
        var refused = false
        var reply = ModelReply()
        return try await mappingNetworkErrors(.stream) {
            for try await chunk in chunks {
                try Task.checkCancellation()
                for data in parser.feed(chunk) {
                    guard let event = (try? JSONSerialization.jsonObject(with: Data(data.utf8))) as? [String: Any],
                          let type = event["type"] as? String else { continue }
                    let result = event["response"] as? [String: Any]
                    switch type {
                    case "response.output_text.delta":
                        if let text = event["delta"] as? String { await onText(text) }
                    case "response.refusal.delta":
                        refused = true
                    case "response.output_item.done":
                        if let item = event["item"] as? [String: Any] { reply.add(item) }
                    case "response.completed":
                        if refused { throw Failure(.stream, .refused) }
                        log.ok(.stream, "response.completed received")
                        return reply
                    case "response.failed", "error":
                        let error = result?["error"] as? [String: Any] ?? event["error"] as? [String: Any] ?? event
                        throw Failure(.stream, .provider(ProviderError(status: nil, rawCode: error["code"] as? String,
                                                                       param: error["param"] as? String, requestID: response.requestID)))
                    case "response.incomplete":
                        let details = result?["incomplete_details"] as? [String: Any]
                        throw Failure(.stream, .incomplete(.code(details?["reason"] as? String)))
                    default: break
                    }
                }
            }
            try Task.checkCancellation()
            throw Failure(.stream, .interrupted)
        }
    }

    /// After a 401, tries a refresh to find out whether access was revoked. The original request is never sent again.
    private func afterRejection(_ failure: Failure, token: String) async throws -> Failure {
        guard case .provider(let error) = failure.kind, error.status == 401 else { return failure }
        // Nobody waits for it any more, and Disconnect may be why.
        try Task.checkCancellation()
        log.fail(failure)
        do {
            _ = try await vault.accessToken(rejected: token)
            log.info(.refresh, "access was renewed after a rejection; the request was not repeated")
            return failure
        } catch { return error as? Failure ?? failure }
    }
}
