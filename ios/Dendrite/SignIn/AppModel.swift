import Observation
import UIKit

@MainActor @Observable
final class AppModel {
    enum Connection: Equatable {
        case signedOut(registered: Bool), signedIn(plan: Bool), unreadable
    }
    enum Activity: String { case signIn = "Signing in", models = "Loading models", generation = "Receiving", disconnect = "Disconnecting" }

    /// Everything one mode needs. Mock and Live share no state and no Keychain items.
    @MainActor struct Backend {
        let vault: TokenVault
        let receiver: CallbackReceiver
        let signIn: SignInFlow
        let inference: InferenceClient
        let log: StepLog

        init(config: ProviderConfig, transport: any Transport, store: any SecretStore, browser: any AuthBrowser, log: StepLog,
             authorizePage: (@MainActor () async throws -> URL)? = nil) {
            let oauth = OAuthClient(config: config, transport: transport, log: log)
            self.log = log
            vault = TokenVault(store: store, oauth: oauth)
            receiver = CallbackReceiver(browser: browser, log: log)
            signIn = SignInFlow(oauth: oauth, vault: vault, receiver: receiver, authorizePage: authorizePage)
            inference = InferenceClient(config: config, transport: transport, vault: vault, log: log)
        }
    }

    private(set) var mode: Mode
    private(set) var connection = Connection.signedOut(registered: false)
    private(set) var activity: Activity?
    private(set) var models: [Model] = []
    var selectedModel: String?
    private(set) var output = ""
    private(set) var question: Question?
    private(set) var notice = ""
    private(set) var logText = ""
    var scenario = MockScenario.success { didSet { mock.scenario = scenario } }
    let marker: String

    @ObservationIgnored private(set) var task: Task<Void, Never>?
    @ObservationIgnored private let log: DiagnosticLog
    @ObservationIgnored private let mock: MockProvider
    @ObservationIgnored private let backends: [Mode: Backend]
    private var backend: Backend { backends[mode]! }

    init(mode: Mode = .mock, mock: MockProvider = MockProvider(), backends: [Mode: Backend], log: DiagnosticLog, defaults: UserDefaults) {
        self.mode = mode
        self.mock = mock
        self.log = log
        self.backends = backends
        // Harmless value that should survive an app update.
        marker = defaults.string(forKey: "first-launch") ?? Date.now.formatted(.iso8601)
        defaults.set(marker, forKey: "first-launch")
        logText = log.text
        log.onChange = { [weak self] in Task { @MainActor in self?.logText = log.text } }
        backends[.mock]?.receiver.onListening = { [weak mock] server in
            guard mock?.scenario == .listenerStops else { return }
            Task { try? await Task.sleep(for: .seconds(2)); server.simulateDeath() }
        }
    }

    /// Development builds start with the fake provider. Released builds have only the real one.
    static func standard() -> AppModel {
        #if DEBUG
        let mode = Mode.mock
        #else
        let mode = Mode.live
        #endif
        let log = DiagnosticLog(defaults: .standard)
        let mock = MockProvider()
        return AppModel(mode: mode, mock: mock, backends: [
            .mock: Backend(config: MockProvider.config, transport: mock, store: KeychainStore(service: "dendrite.mock"),
                           browser: SystemAuthBrowser(), log: StepLog(log: log, mode: .mock), authorizePage: { try await mock.startPage() }),
            .live: Backend(config: .openAI, transport: URLSessionTransport(), store: KeychainStore(service: "dendrite.live"),
                           browser: SystemAuthBrowser(), log: StepLog(log: log, mode: .live)),
        ], log: log, defaults: .standard)
    }

    // MARK: Actions

    /// Only reads the Keychain. Changing mode or launching never sends anything.
    func load() async { await refreshConnection() }

    func select(_ mode: Mode) async {
        guard activity == nil, mode != self.mode else { return }
        self.mode = mode
        (models, selectedModel, output, question, notice) = ([], nil, "", nil, "")
        await refreshConnection()
    }

    func signIn() {
        let askForConsent = connection == .signedIn(plan: false)
        run(.signIn, .callback) { [self] in
            let credentials = try await backend.signIn.signIn(askForConsent: askForConsent)
            (models, selectedModel) = ([], nil)
            notice = credentials.hasPlan ? "Signed in with plan access. " + (mode == .live ? "Requests use your ChatGPT plan." : "Mock requests use nothing.") : "Signed in, but no plan access. Requests are off."
        }
    }

    func loadModels() {
        run(.models, .models) { [self] in
            models = try await backend.inference.models()
            selectedModel = models.first?.slug
            notice = models.isEmpty ? "The provider returned no usable models." : "\(models.count) models available."
        }
    }

    func send(_ prompt: Prompt) {
        guard let model = selectedModel else { return }
        run(.generation, .stream) { [self] in
            (output, question) = ("", nil)
            try await backend.inference.generate(prompt, model: model) { self.output += $0 }
            notice = "Complete."
            if case .structured = prompt {
                question = Question.parse(output)
                if question == nil {
                    notice = "Complete, but the answer did not match the two-option format."
                    backend.log.info(.stream, "structured output did not match the schema")
                } else {
                    backend.log.ok(.stream, "structured output matched the schema")
                }
            }
        }
    }

    /// Sends one tutor request, choosing the first listed model if none was chosen.
    func reply(to chat: ChatPrompt, onText: @escaping @MainActor (String) -> Void) async throws {
        guard activity == nil else { throw Failure(.app, .busy) }
        activity = .generation
        notice = ""
        let background = BackgroundTime()
        defer {
            activity = nil
            background.end()
        }
        do {
            if selectedModel == nil {
                models = try await backend.inference.models()
                selectedModel = models.first?.slug
            }
            guard let model = selectedModel else { throw Failure(.models, .malformed) }
            try await backend.inference.generate(.chat(chat), model: model, onText: onText)
        } catch {
            if let failure = error as? Failure { backend.log.fail(failure) } else { backend.log.cancelled(.stream) }
            await refreshConnection()
            throw error
        }
        await refreshConnection()
    }

    func disconnect() {
        run(.disconnect, .revoke) { [self] in
            let result = try await backend.vault.disconnect()
            backend.log.ok(.storage, "tokens removed from this iPad")
            (models, selectedModel, output, question) = ([], nil, "", nil)
            notice = switch result {
            case .confirmed: "Disconnected. Access was revoked and tokens were removed."
            case .notConfirmed: "Tokens were removed from this iPad, but the provider did not confirm the revocation. Disconnect Dendrite in ChatGPT settings too."
            case .nothingToRevoke: "Tokens were removed from this iPad."
            }
        }
    }

    func forgetRegistration() {
        run(.disconnect, .registration) { [self] in
            try await backend.vault.forgetRegistration()
            backend.log.info(.registration, "saved client ID removed at the user's request")
            notice = "The next sign-in will register again."
        }
    }

    func cancel() {
        guard activity != .disconnect else { return }
        task?.cancel()
    }

    func returnedToForeground() async {
        await backend.receiver.checkListener()
    }

    func clearLog() {
        log.clear()
        logText = ""
    }

    var logForCopying: String {
        #if targetEnvironment(simulator)
        let device = "simulator"
        #else
        let device = "physical iPad"
        #endif
        return "Dendrite \(AppInfo.version), \(device), iPadOS \(UIDevice.current.systemVersion)\n" + log.text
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
        do {
            if let credentials = try await backend.vault.credentials() {
                connection = .signedIn(plan: credentials.hasPlan)
            } else {
                connection = .signedOut(registered: try await backend.vault.registration()?.clientID != nil)
            }
        } catch { connection = .unreadable }
        logText = log.text
    }
}

extension AppModel: TutorService {}

/// Extra time to run after leaving the app. It must be given back when it runs out, or iPadOS ends the app,
/// which would lose a sign-in while the user fetches a two-factor code.
@MainActor
private final class BackgroundTime {
    private var id = UIBackgroundTaskIdentifier.invalid

    init() {
        id = UIApplication.shared.beginBackgroundTask { [weak self] in self?.end() }
    }

    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}
