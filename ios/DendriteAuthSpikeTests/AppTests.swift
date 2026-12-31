import Foundation
import Testing
@testable import DendriteAuthSpike

@MainActor struct AppTests {
    private func model(_ h: Harness, liveStore: MemoryStore = MemoryStore(), defaults: UserDefaults? = nil) -> AppModel {
        AppModel(mock: h.provider, backends: [
            .mock: .init(config: MockProvider.config, transport: h.provider, store: h.store, browser: h.browser, log: StepLog(log: h.log, mode: .mock)),
            .live: .init(config: .openAI, transport: h.provider, store: liveStore, browser: h.browser, log: StepLog(log: h.log, mode: .live)),
        ], log: h.log, defaults: defaults ?? UserDefaults(suiteName: "test-\(UUID())")!)
    }

    @Test func startsInMockAndLiveSendsNothingUntilATap() async throws {
        let h = Harness()
        let model = model(h)
        #expect(model.mode == .mock)
        await model.load()
        await model.select(.live)
        await model.returnedToForeground()
        #expect(model.mode == .live && h.provider.requests.isEmpty && h.browser.opened.isEmpty)
        #expect(model.connection == .signedOut(registered: false))
    }

    @Test func fullMockRunSurvivesRelaunchAndDisconnects() async throws {
        let h = Harness()
        let defaults = UserDefaults(suiteName: "test-\(UUID())")!
        var app = model(h, defaults: defaults)
        app.signIn(); await app.task?.value
        #expect(app.connection == .signedIn(plan: true))
        app.loadModels(); await app.task?.value
        app.send(.structured); await app.task?.value
        #expect(app.question?.correct_option == "a")
        let marker = app.marker

        h.provider.scenario = .offline
        app = model(h, defaults: defaults)
        await app.load()
        #expect(app.connection == .signedIn(plan: true) && app.marker == marker)
        h.provider.scenario = .success
        app.disconnect(); await app.task?.value
        #expect(app.connection == .signedOut(registered: true) && h.store.credentials == nil)
    }

    @Test func modesDoNotShareAccess() async throws {
        let h = Harness()
        let live = MemoryStore()
        let app = model(h, liveStore: live)
        app.signIn(); await app.task?.value
        await app.select(.live)
        #expect(app.connection == .signedOut(registered: false) && live.registration == nil)
    }

    @Test func noPlanAccessIsNotShownAsSuccess() async throws {
        let h = Harness()
        h.browser.action = .decide(.withoutPlan)
        let app = model(h)
        app.signIn(); await app.task?.value
        #expect(app.connection == .signedIn(plan: false))
        #expect(app.notice.contains("no plan access"))
        #expect(h.log.text.components(separatedBy: "plan usage not granted").count == 2)
    }

    @Test func aSecondTapDoesNotSendASecondRequest() async throws {
        let h = Harness()
        let app = model(h)
        app.signIn(); await app.task?.value
        app.loadModels(); await app.task?.value
        app.send(.text); app.send(.text)
        await app.task?.value
        #expect(h.requests("/responses").count == 1)
    }

    // MARK: Log

    @Test func theLogLeaksNothing() async throws {
        let h = Harness()
        let app = model(h)
        var secrets: Set<String> = ["mock-subject", "mock.student", "Mock Student", "SECRET", "secret-value", "127.0.0.1", "://", "?", "@",
                                    Prompt.explanation, "ribosome"]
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
                app.loadModels(); await app.task?.value
                h.provider.scenario = scenario
                if plant { h.provider.respond = { _ in (400, planted) } }
                app.send(.text); await app.task?.value; collect()
                app.loadModels(); await app.task?.value; collect()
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
