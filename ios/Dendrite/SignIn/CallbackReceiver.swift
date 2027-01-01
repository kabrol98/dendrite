import AuthenticationServices
import UIKit

/// The sign-in page. `onEnd` is called if the user or system closes it.
@MainActor
protocol AuthBrowser: AnyObject {
    func open(_ url: URL, onEnd: @escaping @MainActor () -> Void) -> Bool
    func close()
}

@MainActor
final class SystemAuthBrowser: NSObject, AuthBrowser, ASWebAuthenticationPresentationContextProviding {
    private var session: ASWebAuthenticationSession?

    func open(_ url: URL, onEnd: @escaping @MainActor () -> Void) -> Bool {
        // The session cannot match an http callback, so it never completes by itself.
        let session = ASWebAuthenticationSession(url: url, callbackURLScheme: nil) { @Sendable _, _ in
            Task { @MainActor in onEnd() }
        }
        session.presentationContextProvider = self
        self.session = session
        return session.start()
    }

    func close() {
        session?.cancel()
        session = nil
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first ?? ASPresentationAnchor()
    }
}

/// Opens the sign-in page and waits for its redirect to the loopback listener.
@MainActor
final class CallbackReceiver {
    private let browser: any AuthBrowser
    private let log: StepLog
    private var server: LoopbackServer?
    /// How long the listener gets to answer a check. Tests on a busy machine allow more.
    var checkTimeout = Duration.seconds(3)
    private var port: UInt16?
    private var waiting: CheckedContinuation<[URLQueryItem], any Error>?
    private var checking = false
    /// Tests use this to stop the listener on purpose.
    var onListening: ((LoopbackServer) -> Void)?

    init(browser: any AuthBrowser, log: StepLog) {
        self.browser = browser
        self.log = log
    }

    /// `makeURL` receives the redirect URI, which contains the port chosen for this attempt.
    func receive(makeURL: @escaping (String) -> URL) async throws -> [URLQueryItem] {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                guard !Task.isCancelled else { return continuation.resume(throwing: CancellationError()) }
                waiting = continuation
                do {
                    let server = try LoopbackServer()
                    self.server = server
                    server.onReady = { [weak self] port in self?.listening(on: port, makeURL) }
                    server.onDeath = { [weak self] in
                        guard let self else { return }
                        self.finish(.failure(Failure(.callback, self.port == nil ? .listenerUnavailable : .listenerStopped)))
                    }
                    server.handler = { [weak self] path, query in
                        guard let self, path == ProviderConfig.callbackPath, self.waiting != nil else {
                            return (.init(status: "404 Not Found", html: ""), nil)
                        }
                        let page = "<!doctype html><meta name=viewport content='width=device-width'><title>Dendrite</title><h1>Return to Dendrite</h1>"
                        return (.init(html: page), { self.finish(.success(query)) })
                    }
                    server.start()
                } catch {
                    finish(.failure(Failure(.callback, .listenerUnavailable)))
                }
            }
        } onCancel: {
            Task { @MainActor in self.finish(.failure(CancellationError())) }
        }
    }

    /// Call when the app returns to the foreground. iPadOS can close a suspended app's listener.
    func checkListener() async {
        guard waiting != nil, let port, !checking else { return }
        checking = true
        defer { checking = false }
        let alive = await LoopbackServer.isAlive(port: port, timeout: checkTimeout)
        guard waiting != nil else { return }
        if alive {
            log.info(.callback, "returned to the app; listener still answering")
        } else {
            finish(.failure(Failure(.callback, .listenerStopped)))
        }
    }

    private func listening(on port: UInt16, _ makeURL: (String) -> URL) {
        guard waiting != nil, self.port == nil else { return }
        self.port = port
        if let server { onListening?(server) }
        let opened = browser.open(makeURL("http://127.0.0.1:\(port)\(ProviderConfig.callbackPath)")) { [weak self] in
            Task { await self?.browserEnded() }
        }
        guard opened else { return finish(.failure(Failure(.callback, .browserUnavailable))) }
        log.info(.callback, "listener ready; sign-in sheet opened")
    }

    private func browserEnded() async {
        guard waiting != nil, let port else { return }
        let alive = await LoopbackServer.isAlive(port: port, timeout: checkTimeout)
        finish(.failure(Failure(.callback, alive ? .userCancelled : .listenerStopped)))
    }

    private func finish(_ result: Result<[URLQueryItem], any Error>) {
        guard let waiting else { return }
        self.waiting = nil
        server?.stop()
        server = nil
        port = nil
        // The completion handler does not run after a callback, so the sheet must be closed here.
        browser.close()
        waiting.resume(with: result)
    }
}
