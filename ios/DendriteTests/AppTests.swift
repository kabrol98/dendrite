import Foundation
import Testing
@testable import Dendrite

@MainActor struct AppTests {
    private let chat = ChatPrompt(instructions: "Be brief.", turns: [.init(isStudent: true, text: "What does a ribosome do?")], jpeg: nil)

    @Test func theAppUsesTheRealProviderUnlessLaunchedAsADemo() {
        #expect(AppModel.standard().mode == .live)
    }

    @Test func launchingAndReturningSendNothing() async throws {
        let h = Harness()
        let app = h.app()
        await app.load()
        await app.returnedToForeground()
        #expect(h.provider.requests.isEmpty && h.browser.opened.isEmpty)
        #expect(app.connection == .signedOut(registered: false))
    }

    @Test func aConnectionSurvivesRelaunchAndDisconnects() async throws {
        let h = Harness()
        var app = h.app()
        app.signIn(); await app.task?.value
        #expect(app.connection == .signedIn(plan: true))

        h.provider.scenario = .offline
        app = h.app()
        await app.load()
        #expect(app.connection == .signedIn(plan: true))
        h.provider.scenario = .success
        app.disconnect(); await app.task?.value
        #expect(app.connection == .signedOut(registered: true) && h.store.credentials == nil)
    }

    @Test func noPlanAccessIsNotShownAsSuccess() async throws {
        let h = Harness()
        h.browser.action = .decide(.withoutPlan)
        let app = h.app()
        app.signIn(); await app.task?.value
        #expect(app.connection == .signedIn(plan: false))
        #expect(app.notice.contains("no plan access"))
        #expect(h.log.text.components(separatedBy: "plan usage not granted").count == 2)
    }

    @Test func aSecondTapDoesNotSendASecondRequest() async throws {
        let h = Harness()
        let app = h.app()
        app.signIn(); await app.task?.value
        // The first answer waits until the second tap has been refused.
        var isHeld = true
        h.provider.respond = { _ in
            while isHeld { try await Task.sleep(for: .milliseconds(5)) }
            return nil
        }
        defer { isHeld = false }
        async let first: Void = app.reply(to: chat) { _ in }
        try await wait(for: "the first answer to start") { app.activity != nil }
        #expect(await kind { try await app.reply(to: chat) { _ in } } == .busy)
        isHeld = false
        try await first
        #expect(h.requests("/responses").count == 1)
    }

    // MARK: Log

    @Test func theLogLeaksNothing() async throws {
        let h = Harness()
        let app = h.app()
        var secrets: Set<String> = ["mock-subject", "mock.student", "Mock Student", "SECRET", "secret-value", "127.0.0.1", "://", "?", "@",
                                    "ribosome"]
        // Planted in every place a provider error can carry text.
        let planted = MockProvider.json(["error": ["code": "sk-SECRET-token.value", "param": "SECRET", "message": "SECRET a@b.invalid"], "detail": "SECRET"])
        func collect() {
            for item in [h.store.credentials].compactMap(\.self) { secrets.formUnion([item.accessToken, item.refreshToken!, item.idToken, item.clientID]) }
            if let registration = h.store.registration { secrets.formUnion([registration.hostID, registration.clientID].compactMap(\.self)) }
            for url in h.browser.opened + h.browser.callbacks {
                let query = FakeBrowser.query(url)
                secrets.formUnion(["state", "nonce", "code_challenge", "code", "client_id", "id_token_hint"].compactMap { query[$0] }.filter { $0 != "wrong" })
            }
            for fields in h.requests("/oauth/token").map(MockProvider.fields) {
                secrets.formUnion(["code", "code_verifier", "refresh_token"].compactMap { fields[$0] })
            }
        }
        for scenario in MockScenario.allCases where scenario != .listenerStops {
            for plant in [false, true] {
                h.provider.scenario = .success
                h.provider.respond = { _ in nil }
                app.signIn(); await app.task?.value; collect()
                try? await app.reply(to: chat) { _ in }
                h.provider.scenario = scenario
                if plant { h.provider.respond = { _ in (400, planted) } }
                try? await app.reply(to: chat) { _ in }; collect()
                try? await app.reply(to: chat) { _ in }; collect()
                app.signIn(); await app.task?.value; collect()
                app.disconnect(); await app.task?.value; collect()
            }
        }
        h.provider.scenario = .success
        h.provider.respond = { _ in nil }
        h.browser.edit = { $0.append(.init(name: "error", value: "SECRET")) }
        app.signIn(); await app.task?.value; collect()

        let text = app.logForCopying
        #expect(text.contains("code=unrecognized") && text.contains("http=400"), "the planted errors must have been logged")
        #expect(secrets.count > 40)
        for secret in secrets { #expect(!text.contains(secret), "leaked a planted value") }
    }

    @Test func onlyCodeShapedTextIsLogged() {
        for good in ["invalid_grant", "subscription_sharing_usage_limit_exceeded", "chatpass_v2_scope_not_authorized", "access_denied"] {
            #expect(SafeText.code(good)?.description == good)
        }
        for bad in ["", "a@b.invalid", "Bearer x", "eyJhbGciOi.abc", "oaiapp_12345678", "user-abc", "abcdefghijklmnopqrstuvwxyz", "https://x", "a__b"] {
            #expect(SafeText.code(bad)?.description == "unrecognized")
        }
        #expect(SafeText.param("text.format.schema")?.description == "text")
        #expect(SafeText.param("input[0].content")?.description == "input")
        #expect(SafeText.param("someone")?.description == "unrecognized")
        #expect(SafeText.requestID("req_SECRET")?.description == "unrecognized")
        #expect(SafeText.model("gpt-6.1-sol").description == "gpt-6.1-sol")
        #expect(SafeText.model("ft:org-name").description == "unrecognized")
    }

    @Test func theLogSurvivesRelaunch() {
        let defaults = UserDefaults(suiteName: "test-\(UUID())")!
        DiagnosticLog(defaults: defaults).record(.live, .callback, .ok, "note")
        let next = DiagnosticLog(defaults: defaults)
        #expect(next.text.contains("LIVE callback OK: note"))
        next.clear()
        #expect(DiagnosticLog(defaults: defaults).text.isEmpty)
    }
}
