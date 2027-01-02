#if DEBUG
import CryptoKit
import DendriteCore
import Foundation
import Security

public enum MockScenario: String, CaseIterable, Identifiable, Sendable {
    case success = "Everything works"
    case interruptedStream = "Stream is interrupted"
    case rateLimit = "Usage limit reached"
    case expiredToken = "Access token has expired"
    case revoked = "Access was revoked"
    case offline = "iPad is offline"
    case wrongState = "Callback has the wrong state"
    case badSignature = "ID token signature is wrong"
    case listenerStops = "Callback listener stops"
    public var id: Self { self }
}

/// A fake provider for tests and `-demo` launches, left out of Release builds. It checks PKCE, client IDs and refresh-token reuse, and never uses the network.
/// Its sign-in page is served on 127.0.0.1, so a demo uses the real sheet, listener, verifier and Keychain code.
@MainActor
public final class MockProvider: Transport {
    public enum Decision: String, CaseIterable { case approve, withoutPlan = "without-plan", decline }

    public static let config = ProviderConfig(issuer: "https://auth.mock.invalid", authorize: URL(string: "http://127.0.0.1/authorize")!,
                                       api: "https://api.mock.invalid/v1")

    public var scenario = MockScenario.success
    public var streamDelay = Duration.milliseconds(120)
    /// Tests use these to break one thing at a time.
    public var editClaims: (inout [String: Any]) -> Void = { _ in }
    public var editTokens: (inout [String: Any]) -> Void = { _ in }
    /// The same for study sessions: the drafted answer, the check's and the review's answers, and the URLs each search reports.
    public var editDraft: (inout [String: Any]) -> Void = { _ in }
    public var editCheck: (inout [String: Any]) -> Void = { _ in }
    public var editReview: (inout [String: Any]) -> Void = { _ in }
    public var editPages: (inout [String]) -> Void = { _ in }
    /// How the tutor replies in a session on gaps: `-demo -gap-replies twice`, for example.
    public var gapReplies = GapReplies.good
    public enum GapReplies: String {
        case good
        /// Every first reply is broken, and the second one is fine.
        case once
        /// Nothing usable ever comes. The rest are ways to be unusable.
        case twice, long, claim, question
        /// The plan's limit is reached, or nothing comes until she cancels.
        case limit, slow
    }
    private var gapRequests = 0
    /// What checks of a drawing get, in turn. `nil` never arrives. Made up, whatever was drawn.
    public var drawingReplies: [String?] = DrawingChecker.Limits.isSlow ? [nil] : [
        #"{"counted":"","drawn":"CC","verdict":"right","why":[]}"#,
        #"{"counted":"","drawn":"CC","verdict":"wrong","why":["Demo difference: an OH is missing on the second carbon."]}"#,
        #"{"counted":"","drawn":"CC","verdict":"unclear","why":[]}"#,
        nil,
    ]
    public private(set) var drawingChecks = 0
    public var respond: (URLRequest) async throws -> (Int, Data)? = { _ in nil }
    public private(set) var requests: [URLRequest] = []
    public private(set) var registered = 0

    private struct Grant { let clientID, nonce, challenge, redirect: String; let scopes: [String] }
    private var grants: [String: Grant] = [:]
    private var usedRefreshTokens: Set<String> = []
    private var counter = 0
    private var pages: LoopbackServer?
    private lazy var key = Self.makeKey()
    private lazy var otherKey = Self.makeKey()

    public nonisolated init() {}

    // MARK: Sign-in page

    public func startPage() async throws -> URL {
        pages?.stop()
        let server = try LoopbackServer()
        pages = server
        server.handler = { [weak self] path, query in
            guard let self else { return (.init(status: "404 Not Found"), nil) }
            switch path {
            case "/authorize":
                let request = Encoding.form(query.map { ($0.name, $0.value ?? "") })
                let links = Decision.allCases.map { "<p><a href=\"/\($0.rawValue)?\(request)\">\(Self.label($0))</a></p>" }.joined()
                return (.init(html: """
                    <!doctype html><meta charset=utf-8><meta name=viewport content="width=device-width"><title>Mock sign-in</title>
                    <style>body{font:20px -apple-system;margin:40px;color-scheme:light dark}a{font-size:24px}</style>
                    <h1>Mock sign-in page</h1><p>This is not OpenAI. It is a test page inside the app.</p>\(links)
                    """), nil)
            default:
                guard let decision = Decision(rawValue: String(path.dropFirst())) else { return (.init(status: "404 Not Found"), nil) }
                return (.init(status: "302 Found", location: self.callback(for: query, decision)), nil)
            }
        }
        return try await withCheckedThrowingContinuation { continuation in
            var waiting: CheckedContinuation<URL, any Error>? = continuation
            server.onReady = { waiting?.resume(returning: URL(string: "http://127.0.0.1:\($0)/authorize")!); waiting = nil }
            server.onDeath = { waiting?.resume(throwing: Failure(.app, .listenerUnavailable)); waiting = nil }
            server.start()
        }
    }

    private static func label(_ decision: Decision) -> String {
        switch decision {
        case .approve: "Allow sign-in and plan use"
        case .withoutPlan: "Allow sign-in only"
        case .decline: "Decline"
        }
    }

    /// The redirect the provider would send for an authorization request.
    public func callback(for query: [URLQueryItem], _ decision: Decision) -> String {
        let fields = Dictionary(query.map { ($0.name, $0.value ?? "") }) { first, _ in first }
        let redirect = fields["redirect_uri"] ?? ""
        let state = scenario == .wrongState ? "wrong" : fields["state"] ?? ""
        if decision == .decline { return "\(redirect)?" + Encoding.form([("error", "access_denied"), ("state", state)]) }
        var clientID = fields["client_id"] ?? ""
        if clientID == ProviderConfig.registrationClientID {
            registered += 1
            clientID = "mock-client-\(UUID().uuidString)"
        }
        let scopes = (fields["scope"] ?? "").split(separator: " ").map(String.init).filter { decision == .approve || $0 != ProviderConfig.planScope }
        counter += 1
        let code = "mock-code-\(counter)"
        grants[code] = Grant(clientID: clientID, nonce: fields["nonce"] ?? "", challenge: fields["code_challenge"] ?? "", redirect: redirect, scopes: scopes)
        return "\(redirect)?" + Encoding.form([("code", code), ("scope", scopes.joined(separator: " ")), ("state", state), ("client_id", clientID)])
    }

    // MARK: Transport

    public func send(_ request: URLRequest) async throws -> (HTTPURLResponse, Data) {
        requests.append(request)
        if scenario == .offline { throw URLError(.notConnectedToInternet) }
        if let (status, body) = try await respond(request) { return (Self.response(request, status), body) }
        let (status, object) = answer(request)
        return (Self.response(request, status), try JSONSerialization.data(withJSONObject: object))
    }

    public func stream(_ request: URLRequest) async throws -> (HTTPURLResponse, AsyncThrowingStream<Data, any Error>) {
        requests.append(request)
        if scenario == .offline { throw URLError(.notConnectedToInternet) }
        var status = 200
        var chunks: [Data]
        var delay = streamDelay
        if let (code, body) = try await respond(request) {
            (status, chunks) = (code, [body])
        } else if scenario == .revoked {
            (status, chunks) = (401, [Self.json(["error": ["code": "subscription_sharing_invalid_user"]])])
        } else if scenario == .rateLimit || gapReplies == .limit && Self.schemaName(request).map({ $0.hasPrefix("gap_") || $0 == TeachPrompt.schemaName }) == true {
            (status, chunks) = (429, [Self.json(["error": ["code": "subscription_sharing_usage_limit_exceeded"]])])
        } else if let text = gapReply(to: request) ?? teachReply(to: request) {
            if gapReplies == .slow { try await Task.sleep(for: .seconds(60)) }
            chunks = [Self.event(["type": "response.output_text.delta", "delta": text])]
            if scenario != .interruptedStream { chunks.append(Self.event(["type": "response.completed", "response": ["status": "completed"]])) }
        } else if Self.schemaName(request) == DrawingCheck.schemaName {
            let reply = drawingReplies[drawingChecks % drawingReplies.count]
            drawingChecks += 1
            if reply == nil { delay = .seconds(600) }
            chunks = Self.finished(reply ?? "")
            if scenario == .interruptedStream { chunks.removeLast() }
        } else if let events = sessionEvents(for: request) {
            chunks = scenario == .interruptedStream ? Array(events.prefix(events.count / 2)) : events
        } else {
            chunks = Self.reply(to: request).map { Self.event(["type": "response.output_text.delta", "delta": $0]) }
            if scenario == .interruptedStream { chunks = Array(chunks.prefix(chunks.count / 2)) } else {
                chunks.append(Self.event(["type": "response.completed", "response": ["status": "completed"]]))
            }
        }
        let stream = AsyncThrowingStream<Data, any Error> { [chunks, delay] continuation in
            let task = Task {
                for chunk in chunks {
                    try? await Task.sleep(for: delay)
                    if Task.isCancelled { break }
                    continuation.yield(chunk)
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
        return (Self.response(request, status), stream)
    }

    private static func schemaName(_ request: URLRequest) -> String? {
        let body = (try? JSONSerialization.jsonObject(with: request.httpBody ?? Data())) as? [String: Any]
        return ((body?["text"] as? [String: Any])?["format"] as? [String: Any])?["name"] as? String
    }

    // MARK: Sessions on gaps

    /// A usable reply to each step. Its words say that it is a demo.
    public static func goodGapReply(_ name: String) -> [String: Any]? {
        func idea(_ title: String, _ question: String) -> [String: Any] {
            ["about": "missed_1", "title": title, "paragraphs": ["Demo idea. Start at the ten and count up by the other number, one step at a time.", "Each step adds exactly one. The last number you say is the sum."],
             "another_way": "Demo idea, another way. Picture ten coins in a row. Put the other coins after them and count the whole row.", "question": question]
        }
        return switch name {
        case "gap_opening": ["question": "Demo question from your tutor: what led you to that answer?", "quick_replies": ["I counted the ten twice", "I stopped counting too early", "I guessed"]]
        case "gap_guess": ["guess": "It sounds like you counted the ten as the first step, so your sum came out one off."]
        case "gap_ideas": ["ideas": [idea("Counting starts after the ten", "How would you add 3 to a row of 20 coins?"), idea("Each step adds one", "Why does counting a coin twice change the sum?")]]
        case "gap_reply": ["reply": "Right: you start after the coins you already have. One thing is missing: each new coin counts once."]
        case "gap_answer": ["reply": "Demo answer. Yes, the same works for any row: the coins you have stay as they are, and only the new ones are counted."]
        default: nil
        }
    }

    private func gapReply(to request: URLRequest) -> String? {
        guard let name = Self.schemaName(request), var reply = Self.goodGapReply(name) else { return nil }
        gapRequests += 1
        switch gapReplies {
        case .once where !gapRequests.isMultiple(of: 2), .twice: return "Sure! Here is the next step."
        case .long: for key in reply.keys where reply[key] is String { reply[key] = String(repeating: "word ", count: 90) + "?" }
        case .claim: for key in reply.keys where reply[key] is String { reply[key] = "You’ve mastered this topic. Ready?" }
        case .question: for key in reply.keys where reply[key] is String { reply[key] = (reply[key] as! String) + " Does that help?" }
        case .good, .once, .limit, .slow: break
        }
        return String(decoding: Self.json(reply), as: UTF8.self)
    }

    // MARK: Teach Pip

    /// Judges by the words she shares with each point, sentence by sentence, and takes an opposite for a mistake. Good enough to try the screens.
    private func teachReply(to request: URLRequest) -> String? {
        struct Point: Decodable { let key, text: String; let question: String?; let covered: Bool }
        guard Self.schemaName(request) == TeachPrompt.schemaName, let body = (try? JSONSerialization.jsonObject(with: request.httpBody ?? Data())) as? [String: Any], let instructions = body["instructions"] as? String,
              let json = instructions.components(separatedBy: TeachPrompt.marker).last?.components(separatedBy: "\n\n").first, let points = try? JSONDecoder().decode([Point].self, from: Data(json.utf8)) else { return nil }
        gapRequests += 1
        if gapReplies == .twice || gapReplies == .once && !gapRequests.isMultiple(of: 2) { return "Sure! Here is the next question." }
        let said = (body["input"] as? [[String: Any]] ?? []).filter { $0["role"] as? String == "user" }.compactMap { turn in
            turn["content"] as? String ?? (turn["content"] as? [[String: Any]])?.compactMap { $0["text"] as? String }.joined(separator: " ")
        }
        func sentences(_ text: String) -> [String] { text.split(whereSeparator: { ".!?\n".contains($0) }).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }
        func best(_ text: String, _ messages: [String], _ share: Double, except: [String] = []) -> String? {
            messages.flatMap(sentences).filter { !except.contains($0) }.map { ($0, OwnWords.share(of: text, in: $0)) }.filter { $0.1 >= share }.max { $0.1 < $1.1 }?.0
        }
        let opposites = [("negative", "positive"), ("positive", "negative"), ("lowers", "raises"), ("raises", "lowers")]
        let wrong = points.compactMap { point in
            best(point.text, said.suffix(1), 0.25).flatMap { words in opposites.contains { point.text.contains($0) && !words.contains($0) && words.contains($1) } ? ["point": point.key, "words": words] : nil }
        }
        let missed = Set(wrong.compactMap { $0["point"] })
        let covered = points.filter { !$0.covered && !missed.contains($0.key) }.compactMap { point in best(point.text, said, 0.5, except: wrong.compactMap { $0["words"] }).map { ["point": point.key, "words": $0] } }
        let next = points.first { point in point.question != nil && !covered.contains { $0["point"] == point.key } }?.key ?? TeachTopics.none
        return String(decoding: Self.json(["covered": covered, "wrong": Array(wrong.prefix(1)), "next": next] as [String: Any]), as: UTF8.self)
    }

    /// The events of a finished answer, with its message item.
    private static func finished(_ text: String, after items: [[String: Any]] = []) -> [Data] {
        let message: [String: Any] = ["type": "message", "role": "assistant", "status": "completed",
                                      "content": [["type": "output_text", "text": text, "annotations": [Any]()] as [String: Any]]]
        return (items + [["type": "response.output_text.delta", "delta": text], ["type": "response.output_item.done", "item": message],
                         ["type": "response.completed", "response": ["status": "completed"]]]).map(event)
    }

    // MARK: Study sessions. Arithmetic, so nobody mistakes it for study material.

    public static let sessionPage = "https://openstax.org/books/demo/pages/1-introduction"

    public static func demoQuestion(_ number: Int) -> (question: String, options: [String]) {
        ("Demo question \(number): what is \(number) plus 10?", [10, 11, 9, 20].map { "\(number + $0)" })
    }

    /// The events of a finished session response, or nil for any other request.
    private func sessionEvents(for request: URLRequest) -> [Data]? {
        guard let body = (try? JSONSerialization.jsonObject(with: request.httpBody ?? Data())) as? [String: Any],
              let name = Self.schemaName(request),
              let content = (body["input"] as? [[String: Any]])?.first?["content"] as? String,
              let input = (try? JSONSerialization.jsonObject(with: Data(content.utf8))) as? [String: Any] else { return nil }
        let sources = [["url": Self.sessionPage]]
        var answer: [String: Any]
        switch name {
        case SessionPrompt.draftName:
            // Counts on from the questions the student has, so that a second batch is new.
            let first = (input["existing"] as? [String] ?? []).count + 1
            answer = ["questions": (first..<first + (input["question_count"] as? Int ?? 1)).map { number -> [String: Any] in
                          let (question, options) = Self.demoQuestion(number)
                          return ["subtopic": number.isMultiple(of: 2) ? "Even sums" : "Odd sums", "question": question, "options": options,
                                  "correct_index": 0, "hint": "Add the tens first.", "explanation": "\(number) plus 10 is \(number + 10).", "sources": sources]
                      }]
            editDraft(&answer)
        case SessionPrompt.checkName:
            let results = (input["questions"] as? [[String: Any]] ?? []).map { item -> [String: Any] in
                let number = (item["question"] as? String)?.split(separator: " ").compactMap { Int($0) }.first ?? 0
                let right = (item["options"] as? [[String: String]])?.first { $0["text"] == "\(number + 10)" }?["id"]
                return ["id": item["id"] ?? "", "answer": right ?? "none", "issue": "none", "sources": sources]
            }
            answer = ["results": results]
            editCheck(&answer)
        case SessionPrompt.reviewName:
            answer = ["results": (input["questions"] as? [[String: Any]] ?? []).map {
                ["id": $0["id"] ?? "", "hint": "approved", "explanation": "approved", "sources": sources]
            }]
            editReview(&answer)
        default: return nil
        }
        var pages = [Self.sessionPage + "?utm_source=openai"]
        editPages(&pages)
        let text = String(decoding: Self.json(answer), as: UTF8.self)
        let search: [String: Any] = ["type": "web_search_call", "id": "ws_demo", "status": "completed",
                                     "action": ["type": "search", "queries": ["demo"], "sources": pages.map { ["type": "url", "url": $0] }] as [String: Any]]
        return Self.finished(text, after: [["type": "response.output_item.done", "item": search]])
    }

    private func answer(_ request: URLRequest) -> (Int, Any) {
        let issuer = Self.config.issuer
        let fields = Self.fields(request)
        switch request.url!.path() {
        case "/.well-known/openid-configuration":
            return (200, ["issuer": issuer, "jwks_uri": issuer + "/keys", "revocation_endpoint": issuer + "/revoke"])
        case "/keys": return (200, ["keys": [Self.publicJWK(key)]])
        case "/revoke": return (200, [String: Any]())
        case "/v1/models":
            if scenario == .revoked { return (401, ["error": ["code": "subscription_sharing_invalid_user"]]) }
            return (200, ["models": [["slug": "gpt-mock-small", "display_name": "Mock Small", "visibility": "list"],
                                     ["slug": "gpt-mock-large", "display_name": "Mock Large", "visibility": "list"],
                                     ["slug": "gpt-mock-hidden", "display_name": "Hidden", "visibility": "hide"]]])
        case "/api/accounts/oauth/token" where fields["grant_type"] == "authorization_code":
            let verifier = Data(SHA256.hash(data: Data((fields["code_verifier"] ?? "").utf8)))
            guard let grant = grants.removeValue(forKey: fields["code"] ?? ""), grant.clientID == fields["client_id"],
                  grant.redirect == fields["redirect_uri"], grant.challenge == Encoding.base64URL(verifier) else {
                return (400, ["error": "invalid_grant"])
            }
            var body = tokens(scopes: grant.scopes)
            body["id_token"] = idToken(clientID: grant.clientID, nonce: grant.nonce)
            editTokens(&body)
            return (200, body)
        case "/api/accounts/oauth/token":
            if scenario == .revoked { return (400, ["error": "invalid_grant"]) }
            guard usedRefreshTokens.insert(fields["refresh_token"] ?? "").inserted else { return (400, ["error": "refresh_token_reused"]) }
            var body = tokens(scopes: ProviderConfig.scopes)
            editTokens(&body)
            return (200, body)
        default: return (404, ["detail": "not found"])
        }
    }

    private func tokens(scopes: [String]) -> [String: Any] {
        let id = UUID().uuidString
        return ["access_token": "mock-access-\(id)", "refresh_token": "mock-refresh-\(id)", "token_type": "Bearer",
                "expires_in": scenario == .expiredToken ? 1 : 3600, "scope": scopes.joined(separator: " ")]
    }

    private func idToken(clientID: String, nonce: String) -> String {
        let now = Date.now.timeIntervalSince1970.rounded()
        var claims: [String: Any] = ["iss": Self.config.issuer, "aud": clientID, "sub": "mock-subject", "nonce": nonce,
                                     "iat": now, "exp": now + 3600, "email": "mock.student@example.invalid", "name": "Mock Student"]
        editClaims(&claims)
        let signed = [["alg": "RS256", "kid": "mock-key"], claims].map { Encoding.base64URL(Self.json($0)) }.joined(separator: ".")
        let signature = SecKeyCreateSignature(scenario == .badSignature ? otherKey : key, .rsaSignatureMessagePKCS1v15SHA256, Data(signed.utf8) as CFData, nil)! as Data
        return signed + "." + Encoding.base64URL(signature)
    }

    // MARK: Helpers

    public static func fields(_ request: URLRequest) -> [String: String] {
        var parts = URLComponents()
        parts.percentEncodedQuery = request.httpBody.map { String(decoding: $0, as: UTF8.self) }
        return Dictionary((parts.queryItems ?? []).map { ($0.name, $0.value ?? "") }) { first, _ in first }
    }
    public static func json(_ object: Any) -> Data { try! JSONSerialization.data(withJSONObject: object) }
    public static func event(_ object: [String: Any]) -> Data { Data("event: \(object["type"] ?? "")\ndata: ".utf8) + json(object) + Data("\n\n".utf8) }

    private static func response(_ request: URLRequest, _ status: Int) -> HTTPURLResponse {
        HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["x-request-id": "req_" + String(repeating: "0", count: 32)])!
    }

    private static func reply(to request: URLRequest) -> [String] {
        let body = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
        let text = if body.contains("json_schema") {
            #"{"question":"Which molecule carries amino acids to the ribosome?","option_a":"tRNA","option_b":"DNA","correct_option":"a"}"#
        } else if body.contains("input_image") {
            "Mock answer: the ribosome reads the mRNA."
        } else {
            "Mock answer: a ribosome reads mRNA three bases at a time. Matching tRNAs bring amino acids, which join into a protein."
        }
        return text.split(separator: " ", omittingEmptySubsequences: false).enumerated().map { ($0 == 0 ? "" : " ") + $1 }
    }

    private static func makeKey() -> SecKey {
        SecKeyCreateRandomKey([kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeySizeInBits: 2048] as CFDictionary, nil)!
    }

    /// Reads n and e back out of the PKCS#1 encoding of a 2048-bit key with exponent 65537.
    private static func publicJWK(_ key: SecKey) -> [String: String] {
        let der = SecKeyCopyExternalRepresentation(SecKeyCopyPublicKey(key)!, nil)! as Data
        return ["kty": "RSA", "use": "sig", "alg": "RS256", "kid": "mock-key",
                "n": Encoding.base64URL(der.dropLast(5).suffix(256)), "e": Encoding.base64URL(der.suffix(3))]
    }
}
#endif
