import DendriteCore
import Foundation
import Observation
import os
#if canImport(UIKit)
import UIKit
#endif

@MainActor @Observable
public final class AppModel {
    public enum Connection: Equatable {
        case signedOut(registered: Bool), signedIn(plan: Bool), unreadable
    }
    public enum Activity: String { case signIn = "Signing in", generation = "Receiving", disconnect = "Disconnecting" }

    /// Everything needed to reach one provider. The real one and the fake one share no Keychain items.
    @MainActor public struct Backend {
        public let vault: TokenVault
        public let receiver: CallbackReceiver
        public let signIn: SignInFlow
        public let inference: InferenceClient
        public let log: StepLog
        fileprivate let answers: AnswerCount

        public init(config: ProviderConfig, transport: any Transport, store: any SecretStore, browser: any AuthBrowser, log: StepLog,
             authorizePage: (@MainActor () async throws -> URL)? = nil) {
            let transport = AnsweredTransport(transport)
            answers = transport.answers
            let oauth = OAuthClient(config: config, transport: transport, log: log)
            self.log = log
            vault = TokenVault(store: store, oauth: oauth)
            receiver = CallbackReceiver(browser: browser, log: log)
            signIn = SignInFlow(oauth: oauth, vault: vault, receiver: receiver, authorizePage: authorizePage)
            inference = InferenceClient(config: config, transport: transport, vault: vault, log: log)
        }
    }

    public private(set) var connection = Connection.signedOut(registered: false)
    public private(set) var activity: Activity?
    /// Questions are being written in the background. Chat, signing out and studying go on as usual.
    public private(set) var isMakingSession = false
    /// What the provider lists, in its order. Asked for once per sign-in.
    private var models: [Model] = []
    public private(set) var notice = ""
    /// Of the sign-in as last read. Always up to date when `willSend` runs.
    public private(set) var signInID: String?
    public let mode: Mode

    @ObservationIgnored public private(set) var task: Task<Void, Never>?
    /// The questions being written, so that Disconnect can stop them at once.
    @ObservationIgnored private var writing: Task<StudySession, any Error>?
    /// The same for the drawing being checked. Chat and signing out go on as usual meanwhile.
    @ObservationIgnored private var checkingDrawing: Task<String, any Error>?
    /// Called when any request meets the plan's usage limit, from the tutor or from writing questions.
    @ObservationIgnored public var onUsageLimit: @MainActor () -> Void = {}
    /// While a timed section is open, nothing about her studies is sent. Checked before anything starts, and again right before every request, also for the models,
    /// so one that was on its way is stopped too. What had already started can at most still renew the sign-in.
    @ObservationIgnored public var isInTimedSection: @MainActor () -> Bool = { false }
    /// Called when the account goes: at the tap on Disconnect, or when access turns out to be gone.
    @ObservationIgnored public var onSignOut: @MainActor () -> Void = {}
    /// Called whenever what she agreed to share with ChatGPT must be asked for again: at the tap on Disconnect, before any sign-in, since
    /// it can be another account, and each time the app finds that it may not use the plan. So it can be called more than once.
    @ObservationIgnored public var onAccessGone: @MainActor () -> Void = {}
    @ObservationIgnored private let log: DiagnosticLog
    @ObservationIgnored private let backend: Backend

    public init(mode: Mode, backend: Backend, log: DiagnosticLog) {
        self.mode = mode
        self.backend = backend
        self.log = log
    }

    // MARK: Actions

    /// Only reads the Keychain. Launching never sends anything.
    public func load() async { await refreshConnection() }

    public func signIn() {
        let askForConsent = connection == .signedIn(plan: false)
        // The account that could not be read may not be the one that signs in now.
        if connection == .unreadable { onSignOut() }
        if activity == nil { onAccessGone() }
        run(.signIn, .callback) { [self] in
            let credentials = try await backend.signIn.signIn(askForConsent: askForConsent)
            models = []
            notice = credentials.hasPlan ? "Signed in. " + (mode == .live ? "Questions use your ChatGPT plan." : "This is the fake provider, so nothing is sent.") : "Signed in, but no plan access. Questions are off."
        }
    }

    /// Sends one tutor request, using the first model the provider lists.
    public func reply(to chat: ChatPrompt, willSend: @escaping @MainActor () throws -> Void = {}, onText: @escaping @MainActor (String) -> Void) async throws {
        try await generating { try await backend.inference.generate(.chat(chat), model: $0, willSend: { try self.waitForSection(); try willSend() }, onText: onText) }
    }

    private func waitForSection() throws { if isInTimedSection() { throw Failure(.app, .busy) } }

    /// Once the models are known, also whether one of them is good enough.
    public var canCheckDrawings: Bool { !isInTimedSection() && connection == .signedIn(plan: true) && (models.isEmpty || Model.forDrawings(from: models) != nil) }

    /// Sends one drawing to the model that was tested on drawings, or to the tutor's if that isn't offered. A new check stops the last.
    public func checkDrawing(_ check: DrawingCheck, jpeg: Data, willSend: @escaping @MainActor () throws -> Void) async throws -> String {
        guard activity == nil else { throw Failure(.app, .busy) }
        checkingDrawing?.cancel()
        let work = Task {
            do {
                return try await asking(pick: Model.forDrawings) {
                    try await backend.inference.generate(.drawing(check, jpeg: jpeg), model: $0, willSend: { [self] in
                        try waitForSection()
                        try willSend()
                    }) { _ in }.text
                }
            } catch where isInTimedSection() { throw CancellationError() }
        }
        checkingDrawing = work
        return try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
    }

    public func makeSession(_ request: SessionRequest, onStage: @escaping @MainActor (SessionStage) -> Void) async throws -> StudySession {
        guard activity == nil, !isMakingSession else { throw SessionFailure(Failure(.app, .busy)) }
        isMakingSession = true
        defer { (isMakingSession, writing) = (false, nil) }
        let work = Task {
            try await asking { try await SessionGenerator(inference: backend.inference, willSend: { [self] in try waitForSection() }).make(request, model: $0, onStage: onStage) }
        }
        writing = work
        do {
            return try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
        } catch let failure as Failure { throw SessionFailure(failure) }
    }

    /// How many responses of any kind have arrived, errors included.
    public var responseCount: Int { backend.answers.value }

    /// Runs one user action. Only one runs at a time.
    @discardableResult
    private func generating<T>(_ work: @MainActor (String) async throws -> T) async throws -> T {
        guard activity == nil else { throw Failure(.app, .busy) }
        activity = .generation
        notice = ""
        defer { activity = nil }
        return try await asking(work)
    }

    /// Uses the first model the provider lists, unless `pick` chooses another.
    private func asking<T>(pick: ([Model]) -> Model? = \.first, _ work: @MainActor (String) async throws -> T) async throws -> T {
        let background = BackgroundTime()
        defer { background.end() }
        let result: T
        do {
            try waitForSection()
            signInID = try await backend.vault.credentials()?.signInID
            if models.isEmpty { models = try await backend.inference.models(willSend: waitForSection) }
            guard let model = pick(models) else { throw Failure(.models, models.isEmpty ? .malformed : .noSuitableModel) }
            result = try await work(model.slug)
        } catch {
            if let failure = error as? Failure { backend.log.fail(failure) } else if error is CancellationError { backend.log.cancelled(.stream) }
            if (error as? SessionFailure ?? (error as? Failure).map(SessionFailure.init)) == .usageLimit {
                onUsageLimit()
                writing?.cancel()
            }
            await refreshConnection()
            throw error
        }
        await refreshConnection()
        return result
    }

    public func disconnect() {
        guard activity == nil else { return }
        // Revoking can take a while, and no request may go out after the tap.
        writing?.cancel()
        checkingDrawing?.cancel()
        onSignOut()
        onAccessGone()
        run(.disconnect, .revoke) { [self] in
            let result = try await backend.vault.disconnect()
            backend.log.ok(.storage, "tokens removed from this iPad")
            models = []
            notice = switch result {
            case .confirmed: "Disconnected. Access was revoked and tokens were removed."
            case .notConfirmed: "Tokens were removed from this iPad, but the provider did not confirm the revocation. Disconnect Dendrite in ChatGPT settings too."
            case .nothingToRevoke: "Tokens were removed from this iPad."
            }
        }
    }

    public func forgetRegistration() {
        run(.disconnect, .registration) { [self] in
            try await backend.vault.forgetRegistration()
            backend.log.info(.registration, "saved client ID removed at the user's request")
            notice = "The next sign-in will register again."
        }
    }

    public func cancel() {
        guard activity != .disconnect else { return }
        task?.cancel()
    }

    public func returnedToForeground() async {
        await backend.receiver.checkListener()
    }

    public var logForCopying: String {
        #if canImport(UIKit)
        #if targetEnvironment(simulator)
        let device = "simulator"
        #else
        let device = "physical iPad"
        #endif
        return "Dendrite \(AppInfo.version), \(device), iPadOS \(UIDevice.current.systemVersion)\n" + log.text
        #else
        return "Dendrite \(AppInfo.version), macOS \(ProcessInfo.processInfo.operatingSystemVersionString)\n" + log.text
        #endif
    }

    // MARK: Running

    private func run(_ activity: Activity, _ step: Step, _ work: @escaping @MainActor () async throws -> Void) {
        guard self.activity == nil else { return }
        self.activity = activity
        notice = ""
        // Asks iPadOS for a little time if the user leaves the app, so a token save or callback can finish.
        let background = BackgroundTime()
        task = Task {
            do { try await work() } catch let failure as Failure {
                if failure.kind != .noPlanAccess || activity != .signIn { backend.log.fail(failure) }
                notice = failure.message
            } catch is CancellationError {
                backend.log.cancelled(step)
                notice = "Stopped. Nothing was retried."
            } catch {
                backend.log.fail(Failure(step, .malformed))
                notice = "Something unexpected went wrong. Nothing was retried."
            }
            await refreshConnection()
            self.activity = nil
            background.end()
        }
    }

    private func refreshConnection() async {
        let before = connection
        defer { if case .signedIn = before, case .signedOut = connection { onSignOut() } }
        do {
            if let credentials = try await backend.vault.credentials() {
                connection = .signedIn(plan: credentials.hasPlan)
                signInID = credentials.signInID
            } else {
                connection = .signedOut(registered: try await backend.vault.registration()?.clientID != nil)
            }
        } catch { connection = .unreadable }
        switch connection {
        case .signedOut, .signedIn(plan: false): onAccessGone()
        // It can't be read at the moment, and nothing can be sent. Signing in again asks.
        case .signedIn(plan: true), .unreadable: break
        }
    }
}

extension AppModel: TutorService, SessionService, DrawingService {}

private final class AnswerCount: Sendable {
    private let count = OSAllocatedUnfairLock(initialState: 0)
    var value: Int { count.withLock { $0 } }
    func add() { count.withLock { $0 += 1 } }
}

/// Counts the responses that arrive. Without one, nothing can have used the plan.
private struct AnsweredTransport: Transport {
    let base: any Transport
    let answers = AnswerCount()

    init(_ base: any Transport) { self.base = base }

    func send(_ request: URLRequest) async throws -> (HTTPURLResponse, Data) {
        let answer = try await base.send(request)
        answers.add()
        return answer
    }

    func stream(_ request: URLRequest) async throws -> (HTTPURLResponse, AsyncThrowingStream<Data, any Error>) {
        let answer = try await base.stream(request)
        answers.add()
        return answer
    }
}

/// Extra time to run after leaving the app. It must be given back when it runs out, or iPadOS ends the app,
/// which would lose a sign-in while the user fetches a two-factor code.
@MainActor
public final class BackgroundTime {
    #if canImport(UIKit)
    private var id = UIBackgroundTaskIdentifier.invalid

    public init() {
        id = UIApplication.shared.beginBackgroundTask { [weak self] in self?.end() }
    }

    public func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
    #else
    public init() {}
    public func end() {}
    #endif
}
