import DendriteCore
import DendriteStoreSQLite
import Foundation
import PencilKit
import SwiftUI
import Testing
import UIKit
@testable import Dendrite

/// Checking a drawing with ChatGPT: what is sent and when, what it suggests, and what it must never do.
@MainActor struct DrawingCheckTests {
    let clock = StudyClock()
    let store = InMemoryStudyStore()
    let harness = Harness()

    private struct Screen { let study: StudyModel, account: AppModel, session: RecallSession, models: ScreenModels }

    /// A topic session on drawings with ink on the pad, signed in unless told otherwise.
    private func screen(topicID: String = AminoAcidDeck.topicID, signedIn: Bool = true, offline: Bool = false, limits: DrawingChecker.Limits? = nil, consent: Bool = true,
                        service: (any DrawingService)? = nil, store other: (any StudyStore)? = nil) async throws -> Screen {
        let study = try StudyModel(store: other ?? store, deck: StudyModel.bundledDeck(), groups: StudyModel.bundledGroups(), now: { [clock] in clock.now })
        let account = harness.app()
        if signedIn { _ = try await harness.flow.signIn(askForConsent: false) }
        await account.load()
        let models = ScreenModels(study: study, account: account, network: Connectivity(isOffline: offline))
        let checker = DrawingChecker(study: study, service: service ?? account, network: models.network, limits: limits ?? patient)
        // The daily review uses this one.
        models.drawings = checker
        if consent { checker.consent() }
        let session = RecallSession(.topic, study: study, plan: models.plan, checker: checker)
        session.start(topicID: topicID, .draw, length: 3)
        draw(study, session)
        return Screen(study: study, account: account, session: session, models: models)
    }

    /// Long enough for a slow machine. Tests of a limit shorten that one.
    private let patient = DrawingChecker.Limits(sending: .seconds(120), answer: .seconds(120))

    private func draw(_ study: StudyModel, _ session: RecallSession) {
        study.save(session.inkKey!, Self.ink.dataRepresentation())
        session.padHasInk = true
    }

    private static var ink: PKDrawing {
        let points = [CGPoint(x: 300, y: 100), CGPoint(x: 360, y: 140), CGPoint(x: 420, y: 100)].enumerated().map { index, point in
            PKStrokePoint(location: point, timeOffset: Double(index) / 10, size: CGSize(width: 4, height: 4), opacity: 1, force: 1, azimuth: 0, altitude: 1)
        }
        return PKDrawing(strokes: [PKStroke(ink: PKInk(.pen, color: UIColor(Color.evergreen)), path: PKStrokePath(controlPoints: points, creationDate: .distantPast))])
    }

    private func press(_ session: RecallSession, _ title: String) {
        let action = session.actions.first { $0.title == title }
        #expect(action?.isEnabled == true, "\(title)")
        action?.run()
    }
    private func check(_ session: RecallSession) async { press(session, "Check my drawing"); await session.checking?.value }
    private func primary(_ session: RecallSession) -> [String] { session.actions.filter(\.isPrimary).map(\.title) }
    private func failure(_ session: RecallSession) -> String? { if case .failed(let line) = session.drawingCheck { line } else { nil } }
    private var sent: [URLRequest] { harness.requests("/responses") }

    // MARK: Asking and sending

    @Test func theFirstCheckAsksAndSendsNothingUntilSheAgrees() async throws {
        let screen = try await screen(consent: false), session = screen.session
        press(session, "Check my drawing")
        #expect(session.asksToSend && !session.isRevealed && session.checking == nil)
        session.asksToSend = false
        #expect(harness.requests("/models").isEmpty && sent.isEmpty)
        press(session, "Check my drawing")
        session.agreeToSend()
        await session.checking?.value
        #expect(sent.count == 1 && session.suggestion == .matched)
        // Only once.
        session.rate(.matched)
        draw(screen.study, session)
        press(session, "Check my drawing")
        #expect(!session.asksToSend)
        await session.checking?.value
        #expect(sent.count == 2)
    }

    @Test func noKeySendsADrawing() async throws {
        let session = try await screen().session
        #expect(session.offersCheck && session.cardKeys().isEmpty)
        // Not offered without a connection, so Return shows the example as before.
        #expect(try await screen(offline: true).session.cardKeys().first?.title == "Show an example")
        #expect(sent.isEmpty)
    }

    @Test func onlyTheDrawingAndTheCardAreSent() async throws {
        let screen = try await screen(), session = screen.session
        // History that must stay here.
        screen.study.logLesson("Secret lesson")
        screen.study.recordDrawing("aa.trp.draw", topicID: AminoAcidDeck.topicID, grade: .missed)
        let check = try #require(session.card?.drawingCheck)
        await self.check(session)
        let body = try #require(JSONSerialization.jsonObject(with: sent[0].httpBody!) as? [String: Any])
        #expect(Set(body.keys) == ["model", "store", "stream", "instructions", "reasoning", "input", "text"])
        #expect(body["store"] as? Bool == false && body["instructions"] as? String == check.instructions)
        let input = try #require(body["input"] as? [[String: Any]]), content = try #require(input.first?["content"] as? [[String: Any]])
        #expect(input.count == 1 && content.count == 2 && content[0]["text"] as? String == check.message)
        let url = try #require(content[1]["image_url"] as? String), prefix = "data:image/jpeg;base64,"
        #expect(url.hasPrefix(prefix) && Data(base64Encoded: String(url.dropFirst(prefix.count))).flatMap(UIImage.init) != nil)
    }

    @Test func thePictureIsTheInkOnWhite() throws {
        let image = try #require(DrawingChecker.picture(of: Self.ink).flatMap(UIImage.init)?.cgImage)
        #expect(max(image.width, image.height) <= 768 && image.width > image.height)
        #expect(DrawingChecker.picture(of: PKDrawing()) == nil)
        var pixels = [UInt8](repeating: 0, count: image.width * image.height)
        let context = CGContext(data: &pixels, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)
        context?.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        #expect(pixels[0] > 250 && pixels.contains { $0 < 100 } && pixels.count { $0 > 250 } > pixels.count / 2)
    }

    // MARK: The model

    private func list(_ slugs: [String]) -> [Model] { slugs.map { Model(slug: $0, name: $0) } }

    @Test func theTestedModelIsUsedWhenOfferedAndTheTutorsOtherwise() async throws {
        #expect(Model.forDrawings(from: list(["gpt-6.3-astra", "gpt-6-luna", "gpt-6.1-terra"]))?.slug == "gpt-6.1-terra")
        #expect(Model.forDrawings(from: list(["gpt-6-luna", "gpt-6.1-terra"]))?.slug == "gpt-6.1-terra")
        #expect(Model.forDrawings(from: list(["gpt-6.3-astra", "gpt-6-luna"]))?.slug == "gpt-6.3-astra")
        let screen = try await screen()
        await check(screen.session)
        let body = try #require(JSONSerialization.jsonObject(with: sent[0].httpBody!) as? [String: Any])
        #expect(body["model"] as? String == "gpt-mock-small")
    }

    @Test(arguments: [["gpt-6-luna", "gpt-6.3-astra"], ["gpt-5.6-luna"], ["gpt-9-mini"], ["gpt-9-nano"], []])
    func aSmallModelNeverChecks(slugs: [String]) { #expect(Model.forDrawings(from: list(slugs)) == nil) }

    @Test func withOnlyASmallModelItSaysSoAndSendsNothing() async throws {
        harness.provider.respond = { request in
            guard request.url!.path().hasSuffix("/models") else { return nil }
            return (200, MockProvider.json(["models": ["gpt-6-luna", "gpt-6.3-astra"].map { ["slug": $0, "visibility": "list"] }]))
        }
        let screen = try await screen(), session = screen.session
        await check(session)
        #expect(failure(session)?.contains("isn’t available") == true && primary(session) == ["Got it"] && sent.isEmpty)
        session.rate(.matched)
        // No point in offering it again.
        #expect(session.actions.map(\.title) == ["Show an example"])
        // The tutor still answers.
        try await screen.account.reply(to: question) { _ in }
        #expect(sent.count == 1)
    }

    @Test func aRefusedModelIsAskedOnce() async throws {
        harness.provider.respond = { request in
            request.url!.path().hasSuffix("/responses") ? (400, MockProvider.json(["error": ["code": "subscription_sharing_unsupported_capability"]])) : nil
        }
        let screen = try await screen(), session = screen.session
        await check(session)
        #expect(failure(session)?.contains("didn’t work") == true && primary(session) == ["Got it"] && sent.count == 1)
    }

    // MARK: The suggestion

    @Test func eachAnswerPreselectsItsRatingAndSheDecides() async throws {
        let screen = try await screen(), session = screen.session
        await check(session)
        #expect(session.isRevealed && primary(session) == ["Got it"] && session.actions[0].label == "Got it, suggested")
        #expect(screen.study.drawingGrades.isEmpty)
        // She disagrees, with one tap.
        let first = try #require(session.card?.id)
        press(session, "Missed it")
        #expect(screen.study.drawingGrades == [first: .missed] && session.drawingCheck == nil)

        draw(screen.study, session)
        await check(session)
        #expect(primary(session) == ["Partly"])
        press(session, "Partly")

        draw(screen.study, session)
        await check(session)
        #expect(primary(session).isEmpty && session.suggestion == nil && session.actions.map(\.title) == ["Got it", "Partly", "Missed it"])
    }

    @Test func aGroupThatIsMissingIsAMiss() async throws {
        harness.provider.drawingReplies = [#"{"counted":"","drawn":"CCO","verdict":"wrong","why":["The C=O is missing."]}"#]
        let screen = try await screen(topicID: FunctionalGroupDeck.topicID)
        await check(screen.session)
        #expect(primary(screen.session) == ["Missed it"])
    }

    @Test func onlyHerRatingIsSavedAndNothingIsScored() async throws {
        let screen = try await screen(), session = screen.session
        await check(session)
        session.rate(.matched)
        let saved = store.snapshot().observations
        #expect(saved.count == 1)
        #expect(screen.study.drawingGrades.values.map(\.self) == [.matched])
        #expect(store.setting("recall.topic").map { String(decoding: $0, as: UTF8.self).contains("ChatGPT") } != true)
    }

    @Test func theDailyReviewOffersItToo() async throws {
        let screen = try await screen(), acid = screen.study.deck.aminoAcids[0]
        screen.study.recordDrawing(acid.drawingItemID, topicID: AminoAcidDeck.topicID, grade: .matched)
        clock.advance(days: 1)
        let review = screen.models.review
        review.startReview()
        #expect(review.card?.id == acid.drawingItemID && review.actions.map(\.title) == ["Check my drawing", "Show an example"])
        #expect(!review.actions[0].isEnabled)
        draw(screen.study, review)
        await check(review)
        #expect(review.suggestion == .matched)
    }

    // MARK: Without an answer

    @Test func withoutAConnectionTheCardIsAsBefore() async throws {
        for (signedIn, offline) in [(false, false), (true, true)] {
            let session = try await screen(signedIn: signedIn, offline: offline).session
            #expect(session.actions.map(\.title) == ["Show an example"] && session.actions[0].isPrimary)
            session.checkDrawing()
            session.reveal()
            #expect(primary(session) == ["Got it"] && session.drawingCheck == nil)
        }
        #expect(sent.isEmpty)
    }

    @Test(arguments: [(MockScenario.rateLimit, "limit"), (.offline, "couldn’t reach"), (.interruptedStream, "didn’t work")])
    func aFailureLeavesSelfRating(scenario: MockScenario, words: String) async throws {
        let screen = try await screen(), session = screen.session
        harness.provider.scenario = scenario
        await check(session)
        #expect(failure(session)?.contains(words) == true && failure(session)?.hasSuffix("Rate it yourself.") == true)
        #expect(primary(session) == ["Got it"] && sent.count <= 1)
        session.rate(.partial)
        #expect(screen.study.drawingGrades.values.map(\.self) == [.partial])
    }

    @Test func aSlowCheckIsStoppedAndNotRepeated() async throws {
        harness.provider.drawingReplies = [nil]
        let screen = try await screen(limits: .init(sending: .seconds(120), answer: .milliseconds(200))), session = screen.session
        await check(session)
        #expect(failure(session)?.contains("too long") == true && sent.count == 1 && screen.account.activity == nil)
    }

    @Test func anUnreadableAnswerSuggestsNothing() async throws {
        harness.provider.drawingReplies = ["Looks right to me!"]
        let session = try await screen().session
        await check(session)
        #expect(failure(session)?.contains("couldn’t be read") == true && primary(session) == ["Got it"])
    }

    @Test func ratingWithoutWaitingStopsTheCheck() async throws {
        harness.provider.drawingReplies = [nil]
        let screen = try await screen(), session = screen.session
        press(session, "Check my drawing")
        #expect(session.drawingCheck == .checking && primary(session).isEmpty)
        let checking = session.checking
        press(session, "Got it")
        await checking?.value
        #expect(session.drawingCheck == nil && !session.isRevealed && session.done == 1 && screen.account.activity == nil)
    }

    @Test func sheCanCancelAndRateAtOnce() async throws {
        harness.provider.drawingReplies = [nil]
        let screen = try await screen(), session = screen.session
        press(session, "Check my drawing")
        session.stopChecking()
        #expect(failure(session)?.contains("stopped") == true && primary(session) == ["Got it"])
        await session.checking?.value
        #expect(failure(session)?.contains("stopped") == true)
        session.rate(.partial)
        #expect(screen.study.drawingGrades.values.map(\.self) == [.partial] && sent.count <= 1)
    }

    // MARK: Waiting for something that stalls

    private let question = ChatPrompt(instructions: "", turns: [.init(isStudent: true, text: "Why?")], jpeg: nil)

    /// Holds every request to `path` until the gate opens, whether or not anyone still waits for it.
    private func stall(_ path: String) -> Gate {
        let gate = Gate()
        harness.provider.respond = { request in
            if request.url!.path().hasSuffix(path) { await gate.pass() }
            return nil
        }
        return gate
    }

    @Test(arguments: [true, false]) func aStalledRefreshHoldsUpNothing(thenDisconnects: Bool) async throws {
        // Signs in with access that has to be renewed at once.
        harness.provider.scenario = .expiredToken
        let screen = try await screen(limits: .init(sending: .milliseconds(200), answer: .seconds(120))), session = screen.session, account = screen.account
        harness.provider.scenario = .success
        let gate = stall("/oauth/token")
        await check(session)
        #expect(!gate.isOpen && failure(session)?.contains("nothing was sent") == true && account.activity == nil && sent.isEmpty)
        session.rate(.matched)
        if thenDisconnects {
            account.disconnect()
            #expect(account.activity == .disconnect)
            gate.open()
            await account.task?.value
            #expect(account.connection == .signedOut(registered: true) && harness.store.credentials == nil && sent.isEmpty)
        } else {
            async let reply: Void = account.reply(to: question) { _ in }
            try await wait(for: "the tutor to start") { account.activity == .generation }
            gate.open()
            try await reply
            // One renewal served both, its token was kept, and only the question went out.
            #expect(harness.grants("refresh_token").count == 1 && sent.count == 1 && account.connection == .signedIn(plan: true))
        }
    }

    @Test func aStalledModelListHoldsUpNothing() async throws {
        let gate = stall("/models")
        let screen = try await screen(limits: .init(sending: .milliseconds(200), answer: .seconds(120)))
        await check(screen.session)
        #expect(!gate.isOpen && failure(screen.session)?.contains("nothing was sent") == true && screen.account.activity == nil)
        gate.open()
        try await screen.account.reply(to: question) { _ in }
        #expect(sent.count == 1, "the drawing never goes out late")
        #expect(harness.provider.drawingChecks == 0)
    }

    @Test func theAnswersTimeStartsWhenTheDrawingIsSent() async throws {
        let service = SlowService()
        let screen = try await screen(limits: .init(sending: .seconds(120), answer: .milliseconds(300)), service: service), session = screen.session
        press(session, "Check my drawing")
        try await wait(for: "the check") { service.count == 1 }
        // Longer than the answer may take.
        try await Task.sleep(for: .milliseconds(600))
        #expect(session.drawingCheck == .checking)
        try service.send(0)
        await session.checking?.value
        #expect(failure(session)?.contains("too long") == true)
    }

    @Test func nothingGoesOutOnceSheWasToldSo() async throws {
        let service = SlowService()
        let screen = try await screen(limits: .init(sending: .milliseconds(200), answer: .seconds(120)), service: service), session = screen.session
        await check(session)
        #expect(failure(session)?.contains("nothing was sent") == true && service.count == 1)
        #expect(throws: CancellationError.self) { try service.send(0) }
        service.answer(0, nil)
    }

    /// The time runs out just as the drawing goes out. Whichever wins, the screen says what happened.
    @Test func whatTheScreenSaysAboutSendingIsTrue() async throws {
        let service = LastMomentService()
        let screen = try await screen(limits: .init(sending: .milliseconds(200), answer: .seconds(120)), service: service)
        await check(screen.session)
        #expect(service.didSend != (failure(screen.session)?.contains("nothing was sent") == true))
    }

    @Test func aLateReplyLeavesTheNextCardAlone() async throws {
        let service = SlowService()
        let screen = try await screen(service: service), session = screen.session
        press(session, "Check my drawing")
        try await wait(for: "the first check") { service.count == 1 }
        try service.send(0)
        session.rate(.partial)
        draw(screen.study, session)
        press(session, "Check my drawing")
        try await wait(for: "the second check") { service.count == 2 }
        try service.send(1)
        service.answer(0, #"{"counted":"","drawn":"CC","verdict":"wrong","why":["Late."]}"#)
        for _ in 0..<50 { await Task.yield() }
        #expect(session.drawingCheck == .checking)
        service.answer(1, #"{"counted":"","drawn":"CC","verdict":"right","why":[]}"#)
        await session.checking?.value
        #expect(session.suggestion == .matched && screen.study.drawingGrades.values.map(\.self) == [.partial])
    }

    // MARK: Erasing, restoring and signing out meanwhile

    private enum Replacement: CaseIterable { case erase, restore }

    private func replace(_ study: StudyModel, by way: Replacement, in folder: URL) async throws {
        switch way {
        case .erase: study.eraseEverything()
        case .restore:
            let model = BackupModel(study: study, folder: folder.appending(path: "work"))
            await model.prepare()
            let file = folder.appending(path: "copy.dendritebackup")
            try FileManager.default.copyItem(at: #require(model.document).url, to: file)
            await model.open(.success(file))
            model.restore()
            #expect(model.notice == nil)
        }
        #expect(study.generation == 1)
    }

    /// The restored copy holds the same ink and her agreement, and still must not send it.
    @Test(arguments: Replacement.allCases) private func replacedDataIsNeverSent(way: Replacement) async throws {
        try await inFolder { folder in
            let service = SlowService()
            let screen = try await screen(service: service, store: SQLiteStudyStore(path: folder.appending(path: "study.sqlite").path(percentEncoded: false)))
            press(screen.session, "Check my drawing")
            try await wait(for: "the check") { service.count == 1 }
            try await replace(screen.study, by: way, in: folder)
            #expect(throws: CancellationError.self) { try service.send(0) }
            service.answer(0, nil)
            await screen.session.checking?.value
            #expect(screen.session.suggestion == nil && screen.study.drawingGrades.isEmpty)
        }
    }

    @Test(arguments: Replacement.allCases) private func aReplyAfterDataWasReplacedChangesNothing(way: Replacement) async throws {
        try await inFolder { folder in
            let service = SlowService()
            let screen = try await screen(service: service, store: SQLiteStudyStore(path: folder.appending(path: "study.sqlite").path(percentEncoded: false)))
            press(screen.session, "Check my drawing")
            try await wait(for: "the check") { service.count == 1 }
            try service.send(0)
            try await replace(screen.study, by: way, in: folder)
            service.answer(0, #"{"counted":"","drawn":"CC","verdict":"right","why":[]}"#)
            await screen.session.checking?.value
            screen.session.rate(.matched)
            #expect(screen.session.suggestion == nil && screen.study.drawingGrades.isEmpty)
        }
    }

    private func inFolder(_ work: (URL) async throws -> Void) async throws {
        let folder = URL.temporaryDirectory.appending(path: "DrawingCheckTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try await work(folder)
    }

    /// One opens before the check asks for the models, or while it waits for them.
    @Test(arguments: [false, true]) func nothingIsCheckedWhileATimedSectionIsOpen(isWaiting: Bool) async throws {
        let s = try await screen()
        _ = s.models.topUps
        let gate = stall("/models"), session = s.session
        press(session, "Check my drawing")
        if isWaiting { try await wait(for: "the models") { !harness.requests("/models").isEmpty } }
        let timed = PassageSession(id: "t", kind: .timed, section: "BB", limitMilliseconds: 60_000, started: clock.now)
        try s.study.store.startPassages(timed, reserving: timed.reserve([], questionIDs: ["1a.q.any"]))
        s.models.practice.reload()
        gate.open()
        await session.checking?.value
        #expect(harness.requests("/models").isEmpty == !isWaiting)
        #expect(sent.isEmpty && failure(session) == DrawingChecker.stopped && !s.account.canCheckDrawings)
        session.rate(.matched)
        #expect(!session.offersCheck)
    }

    @Test func disconnectingStopsTheCheck() async throws {
        harness.provider.drawingReplies = [nil]
        let screen = try await screen(), session = screen.session
        press(session, "Check my drawing")
        try await wait(for: "the drawing to go out") { sent.count == 1 }
        screen.account.disconnect()
        await session.checking?.value
        await screen.account.task?.value
        #expect(failure(session)?.contains("stopped") == true && screen.account.connection == .signedOut(registered: true))
        session.rate(.missed)
        #expect(screen.study.drawingGrades.values.map(\.self) == [.missed] && session.actions.map(\.title) == ["Show an example"] && sent.count == 1)
    }

    /// The drawing's 401 arrives after the tap on Disconnect, while revoking is still under way.
    @Test func aLateRejectionCannotUndoDisconnecting() async throws {
        let rejection = Gate(), revocation = Gate()
        let screen = try await screen()
        let before = harness.requests("openid-configuration").count
        harness.provider.respond = { request in
            let path = request.url!.path()
            if path.hasSuffix("openid-configuration") { await revocation.pass() }
            guard path.hasSuffix("/responses") else { return nil }
            await rejection.pass()
            return (401, MockProvider.json(["error": ["code": "invalid_token"]]))
        }
        press(screen.session, "Check my drawing")
        try await wait(for: "the drawing to go out") { sent.count == 1 }
        screen.account.disconnect()
        try await wait(for: "the revocation") { harness.requests("openid-configuration").count > before }
        rejection.open()
        try await Task.sleep(for: .milliseconds(100))
        revocation.open()
        await screen.account.task?.value
        try await Task.sleep(for: .milliseconds(100))
        #expect(harness.grants("refresh_token").isEmpty && harness.store.credentials == nil)
        #expect(screen.account.connection == .signedOut(registered: true))
    }

    @Test func accessThatEndsMeanwhileLeavesSelfRating() async throws {
        let screen = try await screen(), session = screen.session
        harness.provider.scenario = .revoked
        await check(session)
        #expect(failure(session)?.contains("isn’t connected") == true && primary(session) == ["Got it"])
        #expect(!screen.account.canCheckDrawings && sent.isEmpty)
    }

    // MARK: Ink that could not be saved

    /// The real pad. Storage fills up after the first stroke.
    @Test(arguments: [true, false]) func whatIsOnThePadIsSentEvenIfItCouldNotBeSaved(isCleared: Bool) async throws {
        let store = FailingStore(), service = SlowService()
        let screen = try await screen(service: service, store: store), session = screen.session
        let window = UIWindow(windowScene: try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first))
        defer { window.isHidden = true }
        let ink = InkController()
        window.rootViewController = UIHostingController(rootView: InkCanvas(controller: ink, study: screen.study, key: session.inkKey!, isCurrent: { true }, onInk: { _ in }))
        window.makeKeyAndVisible()
        try await wait(for: "the pad") { ink.canvas != nil }
        let canvas = try #require(ink.canvas), old = canvas.drawing
        store.failsToSaveSettings = true
        canvas.drawing = isCleared ? PKDrawing() : old.appending(Self.stroke([CGPoint(x: 100, y: 200), CGPoint(x: 500, y: 240)]))
        try await wait(for: "the failed save") { screen.study.saveFailed }
        press(session, "Check my drawing")
        if isCleared {
            await session.checking?.value
            #expect(service.count == 0 && failure(session)?.contains("nothing was sent") == true)
        } else {
            try await wait(for: "the check") { service.count == 1 }
            #expect(service.pictures == [DrawingChecker.picture(of: canvas.drawing)] && service.pictures != [DrawingChecker.picture(of: old)])
            service.answer(0, nil)
            await session.checking?.value
        }
    }

    private func canvases(in view: UIView) -> [PKCanvasView] { ((view as? PKCanvasView).map { [$0] } ?? []) + view.subviews.flatMap(canvases) }

    /// On the real screen, where SwiftUI makes and drops pads as the card changes.
    @Test func everyCardOfASessionCanBeChecked() async throws {
        let service = SlowService(), screen = try await screen(service: service), session = screen.session
        let window = UIWindow(windowScene: try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first))
        defer { window.isHidden = true }
        window.frame = CGRect(x: 0, y: 0, width: 1180, height: 820)
        window.rootViewController = UIHostingController(rootView: SessionView(study: screen.study, model: session).environment(Navigation()))
        window.makeKeyAndVisible()
        for round in 0..<3 {
            var canvas: PKCanvasView?
            let key = try #require(session.inkKey)
            try await wait(for: "the pad") {
                window.layoutIfNeeded()
                canvas = canvases(in: window).first
                return canvas != nil && canvases(in: window).count == 1 && screen.study.openInk[key] != nil
            }
            try #require(canvas).drawing = Self.stroke([CGPoint(x: 100, y: 200), CGPoint(x: 400, y: 100 + CGFloat(round) * 20)])
            try await wait(for: "the ink") { session.padHasInk }
            press(session, "Check my drawing")
            try await wait(for: "the check or its failure") { service.count == round + 1 || failure(session) != nil }
            #expect(service.count == round + 1 && failure(session) == nil, "card \(round + 1)")
            if service.count == round + 1 { service.answer(round, nil) }
            await session.checking?.value
            session.rate(.matched)
        }
    }

    // MARK: Odd sizes

    private static func stroke(_ points: [CGPoint]) -> PKDrawing {
        let points = points.map { PKStrokePoint(location: $0, timeOffset: 0, size: CGSize(width: 4, height: 4), opacity: 1, force: 1, azimuth: 0, altitude: 1) }
        return PKDrawing(strokes: [PKStroke(ink: PKInk(.pen, color: .black), path: PKStrokePath(controlPoints: points, creationDate: .distantPast))])
    }

    @Test(arguments: [
        [CGPoint(x: 5, y: 5)], [CGPoint(x: 5, y: 5), CGPoint(x: 6, y: 5)],
        [CGPoint(x: 0, y: 0), CGPoint(x: 6000, y: 4000)], [CGPoint(x: -3000, y: 20), CGPoint(x: 30_000, y: 20)], [CGPoint(x: 20, y: 0), CGPoint(x: 20, y: 20_000)],
    ])
    func tinyAndOversizedInkStillFitsThePicture(points: [CGPoint]) throws {
        let jpeg = try #require(DrawingChecker.picture(of: Self.stroke(points))), image = try #require(UIImage(data: jpeg)?.cgImage)
        #expect((1...768).contains(image.width) && (1...768).contains(image.height) && jpeg.count < 500_000)
    }
}

/// Sends and answers only when told to, and ignores cancellation.
@MainActor private final class SlowService: DrawingService {
    let canCheckDrawings = true
    private var checks: [(willSend: () throws -> Void, reply: CheckedContinuation<String, any Error>)] = []
    private(set) var pictures: [Data?] = []
    var count: Int { checks.count }

    func checkDrawing(_ check: DrawingCheck, jpeg: Data, willSend: @escaping @MainActor () throws -> Void) async throws -> String {
        pictures.append(jpeg)
        return try await withCheckedThrowingContinuation { checks.append((willSend, $0)) }
    }
    func send(_ index: Int) throws { try checks[index].willSend() }
    /// `nil` fails.
    func answer(_ index: Int, _ text: String?) {
        if let text { checks[index].reply.resume(returning: text) } else { checks[index].reply.resume(throwing: CancellationError()) }
    }
}

/// Keeps the main thread busy until the time to send is over, then sends at once.
@MainActor private final class LastMomentService: DrawingService {
    let canCheckDrawings = true
    private(set) var didSend = false

    func checkDrawing(_ check: DrawingCheck, jpeg: Data, willSend: @escaping @MainActor () throws -> Void) async throws -> String {
        usleep(400_000)
        try willSend()
        didSend = true
        try await Task.sleep(for: .milliseconds(200))
        return #"{"counted":"","drawn":"CC","verdict":"right","why":[]}"#
    }
}
