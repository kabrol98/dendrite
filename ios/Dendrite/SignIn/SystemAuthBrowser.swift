import AuthenticationServices
import UIKit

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
