import AuthenticationServices
import Network
import Observation
import OSLog
import SwiftUI
import UIKit

enum TestCase: String, CaseIterable, Identifiable {
    case immediate = "1-immediate"
    case switchApps = "2-switch-apps"
    case lockScreen = "3-lock-screen"

    var id: Self { self }
    var needsBackground: Bool { self != .immediate }
    var title: String {
        switch self {
        case .immediate: "1. Immediate redirect"
        case .switchApps: "2. Switch apps for 60 s, then tap"
        case .lockScreen: "3. Lock screen for 60 s, then tap"
        }
    }
    var instruction: String {
        switch self {
        case .immediate: ""
        case .switchApps: "Leave this page open. Switch to another app for at least 60 seconds, come back, then tap the link."
        case .lockScreen: "Leave this page open. Lock the iPad for at least 60 seconds, unlock it, then tap the link."
        }
    }
}

enum Fault: String, CaseIterable, Identifiable {
    case none = "None"
    case wrongState = "Page returns wrong state"
    case stopListener = "Listener stops after page load"
    var id: Self { self }
}

@MainActor @Observable
final class TestModel: NSObject, ASWebAuthenticationPresentationContextProviding {
    private(set) var logText: String
    private(set) var verdict = "No test run yet"
    private(set) var isRunning = false
    var fault = Fault.none

    static let requiredSecondsAway = 60.0

    /// Everything that belongs to one test. Replaced on each start.
    private struct Run {
        let test: TestCase
        let fault: Fault
        let state: String
        var pageServed = false
        var callbackAt: ContinuousClock.Instant?
        var stateMatched = false
        var callbackDuringSession = false
        var answerFailure: String?
        var cancelledByApp = false
        var sessionEnded = false
        var listenerState = "not started"
        var backgroundedAt: ContinuousClock.Instant?
        var longestAway = 0.0
        var longestStall = 0.0
        var lastBeat = ContinuousClock.now
    }

    @ObservationIgnored private var run: Run?
    @ObservationIgnored private var runID = 0
    @ObservationIgnored private var server: LoopbackServer?
    @ObservationIgnored private var port: UInt16 = 0
    @ObservationIgnored private var session: ASWebAuthenticationSession?
    @ObservationIgnored private var heartbeat: Timer?
    @ObservationIgnored private var window: UIWindow?
    @ObservationIgnored private let logger = Logger(subsystem: "loopback-spike", category: "log")
    @ObservationIgnored private let clock: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm:ss.SSS"
        return formatter
    }()

    // Saved so the log survives if iPadOS terminates the suspended app.
    private static let logKey = "log"
    private static let unfinishedKey = "unfinished"

    override init() {
        logText = UserDefaults.standard.string(forKey: Self.logKey) ?? ""
        super.init()
        if let test = UserDefaults.standard.string(forKey: Self.unfinishedKey) {
            UserDefaults.standard.removeObject(forKey: Self.unfinishedKey)
            log("app was relaunched while test \(test) was unfinished")
            conclude("FAIL: app was terminated during test \(test), so the listener died")
        }
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(willLock), name: UIApplication.protectedDataWillBecomeUnavailableNotification, object: nil)
        center.addObserver(self, selector: #selector(didUnlock), name: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil)
    }

    // MARK: Running a test

    func start(_ test: TestCase) {
        guard !isRunning else { return }
        runID += 1
        isRunning = true
        verdict = "Running: \(test.title)"
        // Two UUIDs give 244 random bits from the system generator.
        let state = (UUID().uuidString + UUID().uuidString).replacingOccurrences(of: "-", with: "")
        run = Run(test: test, fault: fault, state: state)
        UserDefaults.standard.set(test.rawValue, forKey: Self.unfinishedKey)

        log("===== test \(test.rawValue) =====")
        log("environment: \(Self.environment); debugger attached: \(Self.debuggerAttached ? "YES (suspension results are not valid)" : "no"); simulated fault: \(fault.rawValue)")
        startHeartbeat()
        do {
            let server = try LoopbackServer()
            let id = runID
            server.onState = { [weak self] state in
                MainActor.assumeIsolated { if self?.runID == id { self?.listenerChanged(state) } }
            }
            server.onRequest = { [weak self] request in
                MainActor.assumeIsolated {
                    guard let self, self.runID == id else { return (.init(status: "410 Gone", html: ""), nil) }
                    return self.handle(request)
                }
            }
            server.onConnectionProblem = { [weak self] text in MainActor.assumeIsolated { self?.log(text) } }
            self.server = server
            server.start()
        } catch {
            conclude("FAIL: listener could not be created: \(error)")
        }
    }

    private func listenerChanged(_ state: NWListener.State) {
        guard run != nil else { return }
        run?.listenerState = "\(state)"
        log("listener: \(state)")
        switch state {
        case .ready where session == nil:
            port = server?.port ?? 0
            log("listener bound to 127.0.0.1:\(port)")
            openSession()
        case .failed where session == nil, .waiting where session == nil:
            conclude("FAIL: listener never became ready: \(state)")
        default: break
        }
    }

    private func openSession() {
        let id = runID
        // http is not a scheme the session can match, so it cannot complete by itself.
        let session = ASWebAuthenticationSession(url: URL(string: "http://127.0.0.1:\(port)/start")!, callbackURLScheme: nil) { [weak self] url, error in
            DispatchQueue.main.async {
                MainActor.assumeIsolated { if self?.runID == id { self?.sessionEnded(url: url, error: error) } }
            }
        }
        window = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
        session.presentationContextProvider = self
        self.session = session
        let started = session.start()
        log("web session start() returned \(started)")
        if !started { conclude("FAIL: the web session did not start") }
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor { window ?? ASPresentationAnchor() }

    private var sheetOnScreen: String { window?.rootViewController?.presentedViewController == nil ? "no" : "yes" }

    // MARK: Requests

    private func handle(_ request: LoopbackServer.Request) -> (LoopbackServer.Response, ((NWError?) -> Void)?) {
        guard let run else { return (.init(status: "410 Gone", html: ""), nil) }
        switch request.path {
        case "/probe":
            return (.init(html: "ok"), nil)
        case "/start":
            log("request: \(request.method) /start")
            self.run?.pageServed = true
            if run.fault == .stopListener {
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                    MainActor.assumeIsolated {
                        self?.log("simulated fault: stopping listener")
                        self?.server?.stop()
                    }
                }
            }
            let state = run.fault == .wrongState ? "wrong" : run.state
            return (.init(html: Self.page(for: run.test, callback: "/auth/callback?code=fake-code&state=\(state)")), nil)
        case "/auth/callback":
            guard run.callbackAt == nil else {
                log("request: \(request.method) /auth/callback (duplicate, ignored)")
                return (.init(status: "409 Conflict", html: "Already received"), nil)
            }
            let matched = request.query["state"] == run.state
            let hasCode = request.query["code"] == "fake-code"
            self.run?.callbackAt = .now
            self.run?.stateMatched = matched && hasCode
            self.run?.callbackDuringSession = !run.sessionEnded
            log("request: \(request.method) /auth/callback; state \(matched ? "matches" : "MISMATCH"); code \(hasCode ? "present" : "MISSING"); web session open: \(run.sessionEnded ? "no" : "yes"); sheet on screen: \(sheetOnScreen)")
            let id = runID
            return (.init(status: matched && hasCode ? "200 OK" : "400 Bad Request", html: "<h1>\(matched && hasCode ? "Callback received" : "Callback rejected")</h1>"), { [weak self] error in
                MainActor.assumeIsolated { if self?.runID == id { self?.browserAnswered(error) } }
            })
        default:
            log("request: \(request.method) \(request.path) (not part of the test)")
            return (.init(status: "404 Not Found", html: ""), nil)
        }
    }

    private func browserAnswered(_ error: NWError?) {
        guard let run else { return }
        self.run?.answerFailure = error.map { "\($0)" }
        log(error.map { "answering the browser failed: \($0)" } ?? "browser answered")
        guard !run.sessionEnded else { return concludeCallback() }
        self.run?.cancelledByApp = true
        session?.cancel()
        log("app called cancel()")
        let id = runID
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.runID == id, self.run != nil else { return }
                self.log("3 s after cancel(): completion handler called: \(self.run?.sessionEnded == true ? "yes" : "no"); sheet on screen: \(self.sheetOnScreen)")
                self.concludeCallback()
            }
        }
    }

    private func sessionEnded(url: URL?, error: Error?) {
        guard let run, !run.sessionEnded else { return }
        self.run?.sessionEnded = true
        let reason: String
        if let error = error as? ASWebAuthenticationSessionError, error.code == .canceledLogin {
            reason = run.cancelledByApp ? "canceledLogin, after the app called cancel()" : "canceledLogin, closed by the user or the system"
        } else if let error = error as NSError? {
            reason = "error \(error.domain) \(error.code)"
        } else {
            reason = "completed with a callback URL (unexpected)"
        }
        log("web session ended: \(reason)")
        // With a callback in hand, browserAnswered finishes the test.
        if run.callbackAt == nil { diagnoseMissingCallback() }
    }

    // MARK: Verdicts

    private func concludeCallback() {
        guard let run else { return }
        let away = String(format: "away %.0f s, longest process stall %.0f s", run.longestAway, run.longestStall)
        if !run.stateMatched {
            conclude("FAIL: state mismatch (a callback arrived but its state or code was wrong)")
        } else if !run.callbackDuringSession {
            conclude("FAIL: callback arrived only after the web session had ended")
        } else if let failure = run.answerFailure {
            conclude("FAIL: callback arrived but the browser could not be answered: \(failure)")
        } else if sheetOnScreen == "yes" {
            conclude("FAIL: callback arrived but cancel() did not dismiss the sheet")
        } else if run.test.needsBackground && run.longestAway < Self.requiredSecondsAway {
            conclude("INCONCLUSIVE: callback worked, but the app was not in the background for 60 s (\(away))")
        } else {
            conclude("PASS: callback received with the sheet open, state matched, sheet dismissed" + (run.test.needsBackground ? " (\(away))" : ""))
        }
    }

    private func diagnoseMissingCallback() {
        let id = runID
        probe("after the sheet closed") { [weak self] failure in
            guard let self, self.runID == id, let run = self.run else { return }
            if let failure {
                self.conclude("FAIL: listener died (last state: \(run.listenerState); connection test: \(failure)); no callback received")
            } else if !run.pageServed {
                self.conclude("FAIL: page never loaded; the listener was alive but the browser never requested it")
            } else {
                self.conclude("FAIL: page never redirected; the listener was alive but no callback request arrived")
            }
        }
    }

    private func conclude(_ text: String) {
        log("RESULT \(text)")
        verdict = text
        run = nil
        isRunning = false
        heartbeat?.invalidate()
        server?.stop()
        server = nil
        session = nil
        window = nil
        UserDefaults.standard.removeObject(forKey: Self.unfinishedKey)
    }

    /// Checks from inside the app that the listener still answers. Diagnostic only; nothing is restarted.
    private func probe(_ when: String, then: ((String?) -> Void)? = nil) {
        let id = runID
        LoopbackServer.probe(port: port) { [weak self] failure in
            MainActor.assumeIsolated {
                guard let self, self.runID == id, self.run != nil else { return }
                self.log("listener self-test \(when): \(failure.map { "NO ANSWER (\($0))" } ?? "answered")")
                then?(failure)
            }
        }
    }

    // MARK: Lifecycle

    func scenePhaseChanged(to phase: ScenePhase) {
        log("scene phase: \(phase)")
        guard let run else { return }
        if phase == .background {
            self.run?.backgroundedAt = .now
        } else if let since = run.backgroundedAt {
            let away = (ContinuousClock.now - since).seconds
            self.run?.backgroundedAt = nil
            self.run?.longestAway = max(run.longestAway, away)
            log(String(format: "returned after %.1f s in the background; listener state: %@", away, run.listenerState))
            if session != nil { probe("after returning") }
        }
    }

    /// Sent only when the device has a passcode, some seconds after locking.
    @objc private func willLock() { log("device locked (protected data unavailable)") }
    @objc private func didUnlock() { log("device unlocked (protected data available)") }

    /// A gap between beats means the process was not running, which is what suspension looks like from inside.
    private func startHeartbeat() {
        heartbeat?.invalidate()
        heartbeat = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, let run = self.run else { return }
                let gap = (ContinuousClock.now - run.lastBeat).seconds
                self.run?.lastBeat = .now
                if gap > 3 {
                    self.run?.longestStall = max(run.longestStall, gap)
                    self.log(String(format: "process did not run for %.1f s (suspended)", gap))
                }
            }
        }
    }

    // MARK: Log

    func clearLog() {
        logText = ""
        UserDefaults.standard.removeObject(forKey: Self.logKey)
    }

    private func log(_ text: String) {
        logText += "\(clock.string(from: Date()))  \(text)\n"
        UserDefaults.standard.set(logText, forKey: Self.logKey)
        logger.notice("\(text, privacy: .public)")
    }

    private static var environment: String {
        #if targetEnvironment(simulator)
        "SIMULATOR, iPadOS \(UIDevice.current.systemVersion)"
        #else
        "physical device, iPadOS \(UIDevice.current.systemVersion)"
        #endif
    }

    private static var debuggerAttached: Bool {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var name = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        return sysctl(&name, 4, &info, &size, nil, 0) == 0 && info.kp_proc.p_flag & P_TRACED != 0
    }

    private static func page(for test: TestCase, callback: String) -> String {
        let body = test == .immediate
            ? "<p>Redirecting…</p><script>location.replace('\(callback)')</script>"
            : """
              <p>\(test.instruction)</p>
              <p>Seconds since this page loaded: <b id=t>0</b></p>
              <p><a href="\(callback)" onclick="document.getElementById('s').textContent='Tapped. Redirecting…'">Redirect to the app</a></p>
              <p id=s></p>
              <p>If the browser shows an error after you tap, note it, then close this sheet.</p>
              <script>const start=Date.now();setInterval(()=>{document.getElementById('t').textContent=Math.round((Date.now()-start)/1000)},500)</script>
              """
        return """
            <!doctype html><html lang=en><meta charset=utf-8><meta name=viewport content="width=device-width">
            <title>Loopback spike</title><style>body{font:20px -apple-system;margin:40px;color-scheme:light dark}a{font-size:28px}</style>
            <h1>Test page</h1>\(body)</html>
            """
    }
}

private extension Duration {
    var seconds: Double { Double(components.seconds) + Double(components.attoseconds) / 1e18 }
}
