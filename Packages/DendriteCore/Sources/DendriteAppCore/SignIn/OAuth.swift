import CryptoKit
import Foundation

/// Fixed endpoints from OpenAI's open-source plan flow. Key and revocation URLs come from discovery.
public struct ProviderConfig: Sendable {
    public let issuer: String
    public let authorizeURL: URL
    public let tokenURL: URL
    public let discoveryURL: URL
    public let modelsURL: URL
    public let responsesURL: URL

    public static let openAI = ProviderConfig(issuer: "https://auth.openai.com",
                                       authorize: URL(string: "https://auth.openai.com/api/accounts/authorize")!,
                                       api: "https://api.openai.com/v1")

    public init(issuer: String, authorize: URL, api: String) {
        self.issuer = issuer
        authorizeURL = authorize
        tokenURL = URL(string: issuer + "/api/accounts/oauth/token")!
        discoveryURL = URL(string: issuer + "/.well-known/openid-configuration")!
        modelsURL = URL(string: api + "/models")!
        responsesURL = URL(string: api + "/responses")!
    }

    public static let agentName = "Dendrite"
    public static let registrationClientID = "dynamic_agent_client"
    public static let callbackPath = "/auth/callback"
    public static let resource = "https://api.openai.com/v1"
    public static let planScope = "chatgpt.tokens.use.direct"
    public static let scopes = ["openid", "profile", "email", "offline_access", "resource.invoke", planScope]
}

/// Fresh secrets for one sign-in attempt. Held in memory only.
public struct Attempt: Sendable {
    public let state = Attempt.random()
    public let nonce = Attempt.random()
    public let verifier = Attempt.random()
    public var challenge: String { Encoding.base64URL(Data(SHA256.hash(data: Data(verifier.utf8)))) }

    private static func random() -> String {
        var generator = SystemRandomNumberGenerator()
        return Encoding.base64URL(Data((0..<32).map { _ in UInt8.random(in: .min ... .max, using: &generator) }))
    }

    public func authorizationURL(_ base: URL, redirect: String, registration: Registration,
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

public struct Callback: Equatable, Sendable {
    public let code: String
    public let clientID: String

    /// State is checked first, so nothing else in an unsolicited callback is acted on.
    public init(_ query: [URLQueryItem], attempt: Attempt, savedClientID: String?, issuer: String, log: StepLog) throws {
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

public struct Discovery: Decodable, Sendable {
    public let issuer: String
    public let jwks_uri: URL
    public let revocation_endpoint: URL
}

public struct TokenResponse: Decodable, Sendable {
    public let access_token: String
    public let refresh_token: String?
    public let id_token: String?
    public let token_type: String
    public let expires_in: Double
    public let scope: String?
}

public struct OAuthClient: Sendable {
    public let config: ProviderConfig
    public let transport: any Transport
    public let log: StepLog

    public init(config: ProviderConfig, transport: any Transport, log: StepLog) {
        self.config = config
        self.transport = transport
        self.log = log
    }

    /// Refresh errors after which the stored tokens can never work again.
    public static let terminalRefreshCodes: Set<String> = ["invalid_grant", "invalid_refresh_token", "token_expired",
                                                    "refresh_token_expired", "refresh_token_invalidated", "refresh_token_reused"]

    public func discovery(step: Step = .discovery) async throws -> Discovery {
        let (_, body) = try await transport.send(URLRequest(url: config.discoveryURL), step: step)
        guard let result = try? JSONDecoder().decode(Discovery.self, from: body), result.issuer == config.issuer,
              [result.jwks_uri, result.revocation_endpoint].allSatisfy({ $0.scheme == "https" && $0.host() == config.discoveryURL.host() }) else {
            throw Failure(step, .malformed)
        }
        return result
    }

    public func signingKeys(_ discovery: Discovery, step: Step = .discovery) async throws -> SigningKeys {
        let (_, body) = try await transport.send(URLRequest(url: discovery.jwks_uri), step: step)
        guard let keys = try? JSONDecoder().decode(SigningKeys.self, from: body), !keys.keys.isEmpty else { throw Failure(step, .malformed) }
        return keys
    }

    public func exchange(_ callback: Callback, attempt: Attempt, redirect: String) async throws -> TokenResponse {
        try await token([("grant_type", "authorization_code"), ("client_id", callback.clientID), ("code", callback.code),
                         ("code_verifier", attempt.verifier), ("redirect_uri", redirect), ("resource", ProviderConfig.resource)],
                        step: .tokenExchange)
    }

    public func refresh(_ refreshToken: String, clientID: String) async throws -> TokenResponse {
        try await token([("grant_type", "refresh_token"), ("client_id", clientID), ("refresh_token", refreshToken),
                         ("resource", ProviderConfig.resource)], step: .refresh)
    }

    /// Repeating a revocation is harmless, so temporary failures are tried again.
    public func revoke(_ refreshToken: String, clientID: String, retryDelay: Duration = .seconds(1)) async throws {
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
