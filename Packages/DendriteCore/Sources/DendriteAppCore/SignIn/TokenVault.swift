import Foundation

/// Stable identifiers. Not credentials, but kept in the Keychain beside them.
public struct Registration: Codable, Equatable, Sendable {
    public var hostID: String
    public var clientID: String?
    /// Set once an ID token was verified. A later sign-in must match it.
    public var subject: String?
}

public struct Credentials: Codable, Equatable, Sendable {
    public var clientID: String
    public var idToken: String
    public var accessToken: String
    public var refreshToken: String?
    public var scopes: Set<String>
    public var expiresAt: Date
    public var savedAt: Date
    /// Made at each sign-in and kept when access is renewed, so that what she agreed to share can be tied to it. Never sent, shown or
    /// logged. `nil` for a sign-in from before there was one.
    public var signInID: String?
    public var hasPlan: Bool { scopes.contains(ProviderConfig.planScope) }
}

/// Owns saved credentials. As an actor it runs one refresh at a time, shared by every caller.
public actor TokenVault {
    public enum Revocation: Sendable { case confirmed, notConfirmed, nothingToRevoke }

    private let store: any SecretStore
    private let oauth: OAuthClient
    private let now: @Sendable () -> Date
    private let revokeRetryDelay: Duration
    private var cached: Credentials?
    /// The replacement refresh token could not be saved. Holding it here matters: the old one no longer works.
    private var needsSave = false
    private var refreshing: Task<Credentials, any Error>?
    /// From the start of `disconnect` to its end. Nothing may get or renew a token meanwhile, or access could come back.
    private var isDisconnecting = false

    public init(store: any SecretStore, oauth: OAuthClient, revokeRetryDelay: Duration = .seconds(1), now: @escaping @Sendable () -> Date = { .now }) {
        self.store = store
        self.oauth = oauth
        self.now = now
        self.revokeRetryDelay = revokeRetryDelay
    }

    // MARK: Registration

    public func registration() throws -> Registration? {
        guard let data = try store.read(.registration) else { return nil }
        return try decode(Registration.self, data)
    }

    /// Creates and saves the host ID before the first sign-in. A read error never replaces an existing ID.
    public func preparedRegistration() throws -> Registration {
        if let existing = try registration() { return existing }
        let new = Registration(hostID: "urn:uuid:" + UUID().uuidString.lowercased())
        try save(new, as: .registration)
        return new
    }

    /// Called before the code exchange, so an interruption after this point does not register twice.
    public func saveIssuedClientID(_ id: String) throws {
        var registration = try preparedRegistration()
        guard registration.clientID != id else { return }
        registration.clientID = id
        try save(registration, as: .registration)
    }

    /// For a registration that no longer works. Keeps the host ID.
    public func forgetRegistration() throws {
        guard try credentials() == nil else { return }
        do {
            let old = try preparedRegistration()
            try save(Registration(hostID: old.hostID), as: .registration)
        } catch let failure as Failure where failure.kind == .storage(Int(errSecDecode)) {
            // The saved item is damaged and its host ID is lost.
            try store.delete(.registration)
        }
    }

    // MARK: Credentials

    public func credentials() throws -> Credentials? {
        if let cached { return cached }
        cached = try store.read(.credentials).map { try decode(Credentials.self, $0) }
        return cached
    }

    /// Replaces saved access with a verified sign-in.
    public func adopt(_ new: Credentials, subject: String) async throws {
        _ = try? await refreshing?.value
        var registration = try preparedRegistration()
        guard registration.subject == nil || registration.subject == subject else { throw Failure(.idToken, .wrongAccount) }
        registration.subject = subject
        try save(registration, as: .registration)
        try save(new, as: .credentials)
        cached = new
        needsSave = false
    }

    /// Returns a usable access token, refreshing near expiry or when `rejected` is still the current token.
    public func accessToken(rejected: String? = nil) async throws -> String {
        guard !isDisconnecting else { throw Failure(.refresh, .notSignedIn) }
        if let refreshing { return try await usable(Self.result(of: refreshing)) }
        if needsSave, let cached {
            try save(cached, as: .credentials)
            needsSave = false
        }
        guard let current = try credentials() else { throw Failure(.refresh, .notSignedIn) }
        guard current.hasPlan else { throw Failure(.scopes, .noPlanAccess) }
        if current.accessToken != rejected, current.expiresAt.timeIntervalSince(now()) > 60 { return current.accessToken }
        // Not a child task: cancelling the caller must not lose a rotated token.
        let task = Task {
            // The caller may be gone by then, and its own time with it.
            let background = await BackgroundTime()
            do {
                let new = try await refresh(current)
                await background.end()
                return new
            } catch {
                await background.end()
                throw error
            }
        }
        refreshing = task
        return try await usable(Self.result(of: task))
    }

    /// Waits for a refresh, but no longer than the caller wants to. The refresh itself goes on, so a stalled one holds up
    /// nobody and a rotated token is still saved.
    private static func result(of refresh: Task<Credentials, any Error>) async throws -> Credentials {
        let (results, result) = AsyncThrowingStream<Credentials, any Error>.makeStream()
        Task {
            do { result.yield(try await refresh.value) } catch { result.finish(throwing: error) }
        }
        for try await credentials in results { return credentials }
        throw CancellationError()
    }

    private func usable(_ credentials: Credentials) throws -> String {
        // Disconnecting may have begun, or ended, during the wait.
        guard !isDisconnecting, cached != nil else { throw Failure(.refresh, .notSignedIn) }
        guard credentials.hasPlan else { throw Failure(.scopes, .noPlanAccess) }
        return credentials.accessToken
    }

    private func refresh(_ old: Credentials) async throws -> Credentials {
        defer { refreshing = nil }
        guard let refreshToken = old.refreshToken else {
            try clearCredentials()
            throw Failure(.refresh, .revoked)
        }
        let response: TokenResponse
        do {
            response = try await oauth.refresh(refreshToken, clientID: old.clientID)
        } catch let failure as Failure {
            guard case .provider(let error) = failure.kind, let code = error.rawCode, OAuthClient.terminalRefreshCodes.contains(code) else { throw failure }
            oauth.log.fail(failure)
            try clearCredentials()
            throw Failure(.refresh, .revoked)
        }
        var new = old
        new.accessToken = response.access_token
        new.refreshToken = response.refresh_token ?? refreshToken
        new.expiresAt = now().addingTimeInterval(response.expires_in)
        new.savedAt = now()
        if let scope = response.scope { new.scopes = Set(scope.split(separator: " ").map(String.init)) }
        cached = new
        needsSave = true
        try save(new, as: .credentials)
        needsSave = false
        return new
    }

    /// Ends the renewable session if possible, then always clears local tokens.
    public func disconnect() async throws -> Revocation {
        isDisconnecting = true
        defer { isDisconnecting = false }
        // One that had already started may have replaced the token to revoke.
        _ = try? await refreshing?.value
        var result = Revocation.nothingToRevoke
        // An unreadable item is still deleted below.
        if let current = try? credentials(), let refreshToken = current.refreshToken {
            do {
                try await oauth.revoke(refreshToken, clientID: current.clientID, retryDelay: revokeRetryDelay)
                result = .confirmed
            } catch {
                if let failure = error as? Failure { oauth.log.fail(failure) }
                result = .notConfirmed
            }
        }
        try clearCredentials()
        return result
    }

    private func clearCredentials() throws {
        cached = nil
        needsSave = false
        try store.delete(.credentials)
    }

    private func save(_ value: some Encodable, as item: SecretItem) throws { try store.write(item, JSONEncoder().encode(value)) }

    private func decode<T: Decodable>(_ type: T.Type, _ data: Data) throws -> T {
        do { return try JSONDecoder().decode(type, from: data) } catch { throw Failure(.storage, .storage(Int(errSecDecode))) }
    }
}
