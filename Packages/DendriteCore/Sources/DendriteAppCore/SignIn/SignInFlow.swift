import Foundation

/// Runs one sign-in from discovery to saved credentials.
@MainActor
public struct SignInFlow {
    public let oauth: OAuthClient
    public let vault: TokenVault
    public let receiver: CallbackReceiver
    /// The fake provider serves its own sign-in page on a port that is only known once it starts.
    public var authorizePage: (@MainActor () async throws -> URL)?
    public var now: @Sendable () -> Date = { .now }

    public init(
        oauth: OAuthClient,
        vault: TokenVault,
        receiver: CallbackReceiver,
        authorizePage: (@MainActor () async throws -> URL)? = nil,
        now: @escaping @Sendable () -> Date = { .now }
    ) {
        self.oauth = oauth
        self.vault = vault
        self.receiver = receiver
        self.authorizePage = authorizePage
        self.now = now
    }

    /// `askForConsent` requests plan usage again after it was declined.
    public func signIn(askForConsent: Bool = false) async throws -> Credentials {
        let log = oauth.log
        let registration = try await vault.preparedRegistration()
        let hint = try await vault.credentials()?.idToken
        log.info(.registration, registration.clientID == nil ? "no saved client ID; this will register a new one" : "using the saved client ID")

        // Fetched before the sheet opens, so an offline iPad does not start a registration.
        let discovery = try await oauth.discovery()
        var keys = try await oauth.signingKeys(discovery)
        log.ok(.discovery, "endpoints and signing keys loaded", count: keys.keys.count)

        let page = try await authorizePage?() ?? oauth.config.authorizeURL
        let attempt = Attempt()
        var redirect = ""
        let query = try await receiver.receive { address in
            redirect = address
            return attempt.authorizationURL(page, redirect: address, registration: registration, idTokenHint: hint, askForConsent: askForConsent)
        }
        let callback = try Callback(query, attempt: attempt, savedClientID: registration.clientID, issuer: oauth.config.issuer, log: log)
        log.ok(.callback, "callback received and state matched")
        if registration.clientID == nil {
            try await vault.saveIssuedClientID(callback.clientID)
            log.ok(.registration, "client ID issued and saved")
        }

        let tokens = try await oauth.exchange(callback, attempt: attempt, redirect: redirect)
        guard let idToken = tokens.id_token else { throw Failure(.idToken, .badTokenFormat) }
        let verifier = IDTokenVerifier(issuer: oauth.config.issuer, clientID: callback.clientID, nonce: attempt.nonce)
        let subject: String
        do {
            subject = try verifier.verify(idToken, keys: keys, now: now())
        } catch let failure as Failure where failure.kind == .unknownKey {
            // Keys can rotate during a slow sign-in.
            keys = try await oauth.signingKeys(discovery, step: .idToken)
            subject = try verifier.verify(idToken, keys: keys, now: now())
        }
        log.ok(.idToken, "signature, issuer, audience, expiry and nonce verified")

        let scopes = Set((tokens.scope ?? "").split(separator: " ").map(String.init))
        log.info(.scopes, tokens.scope == nil ? "token response had no scope field" : "scopes granted, out of six requested",
                 count: scopes.intersection(ProviderConfig.scopes).count)
        let credentials = Credentials(clientID: callback.clientID, idToken: idToken, accessToken: tokens.access_token,
                                      refreshToken: tokens.refresh_token, scopes: scopes,
                                      expiresAt: now().addingTimeInterval(tokens.expires_in), savedAt: now(), signInID: UUID().uuidString)
        try await vault.adopt(credentials, subject: subject)
        log.ok(.storage, "tokens saved in the Keychain")
        if credentials.refreshToken == nil { log.info(.tokenExchange, "no refresh token returned; access cannot be renewed") }
        if credentials.hasPlan { log.ok(.scopes, "plan usage granted") } else { log.fail(Failure(.scopes, .noPlanAccess)) }
        return credentials
    }
}
