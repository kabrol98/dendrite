import CryptoKit
import Foundation

/// Fixed endpoints from OpenAI's open-source plan flow. Key and revocation URLs come from discovery.
struct ProviderConfig: Sendable {
    let issuer: String
    let authorizeURL: URL
    let tokenURL: URL
    let discoveryURL: URL
    let modelsURL: URL
    let responsesURL: URL

    static let openAI = ProviderConfig(issuer: "https://auth.openai.com",
                                       authorize: URL(string: "https://auth.openai.com/api/accounts/authorize")!,
                                       api: "https://api.openai.com/v1")

    init(issuer: String, authorize: URL, api: String) {
        self.issuer = issuer
        authorizeURL = authorize
        tokenURL = URL(string: issuer + "/api/accounts/oauth/token")!
        discoveryURL = URL(string: issuer + "/.well-known/openid-configuration")!
        modelsURL = URL(string: api + "/models")!
        responsesURL = URL(string: api + "/responses")!
    }

    static let agentName = "Dendrite"
    static let registrationClientID = "dynamic_agent_client"
    static let callbackPath = "/auth/callback"
    static let resource = "https://api.openai.com/v1"
    static let planScope = "chatgpt.tokens.use.direct"
    static let scopes = ["openid", "profile", "email", "offline_access", "resource.invoke", planScope]
}

/// Fresh secrets for one sign-in attempt. Held in memory only.
struct Attempt: Sendable {
    let state = Attempt.random()
    let nonce = Attempt.random()
    let verifier = Attempt.random()
    var challenge: String { Encoding.base64URL(Data(SHA256.hash(data: Data(verifier.utf8)))) }

    private static func random() -> String {
        var generator = SystemRandomNumberGenerator()
        return Encoding.base64URL(Data((0..<32).map { _ in UInt8.random(in: .min ... .max, using: &generator) }))
    }

    func authorizationURL(_ base: URL, redirect: String, registration: Registration,
                          idTokenHint: String?, askForConsent: Bool) -> URL {
        var fields = [("response_type", "code"), ("redirect_uri", redirect),
                      ("client_id", registration.clientID ?? ProviderConfig.registrationClientID),
                      ("ext_agent_host_id", registration.hostID),
                      ("scope", ProviderConfig.scopes.joined(separator: " ")), ("resource", ProviderConfig.resource),
                      ("state", state), ("nonce", nonce), ("code_challenge_method", "S256"), ("code_challenge", challenge)]
        if registration.clientID == nil {
            fields.append(("agent_name_hint", ProviderConfig.agentName))
        } else if let idTokenHint {
            fields.append(("id_token_hint", idTokenHint))
        }
        if askForConsent { fields.append(("prompt", "consent")) }
        var url = URLComponents(url: base, resolvingAgainstBaseURL: false)!
        url.percentEncodedQuery = Encoding.form(fields)
        return url.url!
    }
}

struct Callback: Equatable, Sendable {
    let code: String
    let clientID: String

    /// State is checked first, so nothing else in an unsolicited callback is acted on.
    init(_ query: [URLQueryItem], attempt: Attempt, savedClientID: String?, issuer: String, log: StepLog) throws {
        func value(_ name: String) throws -> String? {
            let matches = query.filter { $0.name == name }
            guard matches.count < 2 else { throw Failure(.callback, .invalidCallback) }
            return matches.first?.value.flatMap { $0.isEmpty ? nil : $0 }
        }
        guard let state = try value("state") else { throw Failure(.callback, .missingState) }
        guard state == attempt.state else { throw Failure(.callback, .wrongState) }
        // Discovery advertises `iss`, but OpenAI's documented callback omits it. Check it when it is there.
        if let sent = try value("iss") {
            guard sent == issuer else { throw Failure(.callback, .wrongIssuer) }
        } else {
            log.info(.callback, "callback did not include an issuer")
        }
        if let error = try value("error") {
            throw Failure(savedClientID == nil ? .registration : .callback, .denied(ProviderError(status: nil, rawCode: error)))
        }
        guard let code = try value("code") else { throw Failure(.callback, .invalidCallback) }
        let issued = try value("client_id")
        if let savedClientID {
            guard issued == nil || issued == savedClientID else { throw Failure(.callback, .wrongClientID) }
            clientID = savedClientID
        } else {
            guard let issued, issued != ProviderConfig.registrationClientID else { throw Failure(.registration, .missingClientID) }
            clientID = issued
        }
        self.code = code
    }
}

struct Discovery: Decodable, Sendable {
    let issuer: String
    let jwks_uri: URL
    let revocation_endpoint: URL
}

struct TokenResponse: Decodable, Sendable {
    let access_token: String
    let refresh_token: String?
    let id_token: String?
    let token_type: String
    let expires_in: Double
    let scope: String?
}

struct OAuthClient: Sendable {
    let config: ProviderConfig
    let transport: any Transport
    let log: StepLog

    /// Refresh errors after which the stored tokens can never work again.
    static let terminalRefreshCodes: Set<String> = ["invalid_grant", "invalid_refresh_token", "token_expired",
                                                    "refresh_token_expired", "refresh_token_invalidated", "refresh_token_reused"]

    func discovery(step: Step = .discovery) async throws -> Discovery {
        let (_, body) = try await transport.send(URLRequest(url: config.discoveryURL), step: step)
        guard let result = try? JSONDecoder().decode(Discovery.self, from: body), result.issuer == config.issuer,
              [result.jwks_uri, result.revocation_endpoint].allSatisfy({ $0.scheme == "https" && $0.host() == config.discoveryURL.host() }) else {
            throw Failure(step, .malformed)
        }
        return result
    }

    func signingKeys(_ discovery: Discovery, step: Step = .discovery) async throws -> SigningKeys {
        let (_, body) = try await transport.send(URLRequest(url: discovery.jwks_uri), step: step)
        guard let keys = try? JSONDecoder().decode(SigningKeys.self, from: body), !keys.keys.isEmpty else { throw Failure(step, .malformed) }
        return keys
    }

    func exchange(_ callback: Callback, attempt: Attempt, redirect: String) async throws -> TokenResponse {
        try await token([("grant_type", "authorization_code"), ("client_id", callback.clientID), ("code", callback.code),
                         ("code_verifier", attempt.verifier), ("redirect_uri", redirect), ("resource", ProviderConfig.resource)],
                        step: .tokenExchange)
    }

    func refresh(_ refreshToken: String, clientID: String) async throws -> TokenResponse {
        try await token([("grant_type", "refresh_token"), ("client_id", clientID), ("refresh_token", refreshToken),
                         ("resource", ProviderConfig.resource)], step: .refresh)
    }

    /// Repeating a revocation is harmless, so temporary failures are tried again.
    func revoke(_ refreshToken: String, clientID: String, retryDelay: Duration = .seconds(1)) async throws {
        var attempt = 1
        while true {
            do {
                let endpoint = try await discovery(step: .revoke).revocation_endpoint
                let (response, _) = try await transport.send(
                    post(endpoint, [("token", refreshToken), ("token_type_hint", "refresh_token"), ("client_id", clientID)]), step: .revoke)
                return log.ok(.revoke, "access revoked at the provider", status: response.statusCode)
            } catch let failure as Failure {
                let temporary = switch failure.kind {
                case .network: true
                case .provider(let error): (error.status ?? 0) >= 500
                default: false
                }
                guard temporary, attempt < 3 else { throw failure }
                try await Task.sleep(for: retryDelay * attempt)
                attempt += 1
            }
        }
    }

    private func token(_ fields: [(String, String)], step: Step) async throws -> TokenResponse {
        let (response, body) = try await transport.send(post(config.tokenURL, fields), step: step)
        guard let tokens = try? JSONDecoder().decode(TokenResponse.self, from: body), !tokens.access_token.isEmpty,
              tokens.token_type.lowercased() == "bearer", tokens.expires_in > 0 else { throw Failure(step, .malformed) }
        log.ok(step, "tokens received", status: response.statusCode)
        return tokens
    }

    private func post(_ url: URL, _ fields: [(String, String)]) -> URLRequest {
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = Data(Encoding.form(fields).utf8)
        return request
    }
}
