import DendriteCore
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
    private func screen(topicID: String = AminoAcidDeck.topicID, signedIn: Bool = true, offline: Bool = false, limit: Duration = .seconds(10), consent: Bool = true) async throws -> Screen {
        let study = try StudyModel(store: store, deck: StudyModel.bundledDeck(), groups: StudyModel.bundledGroups(), now: { [clock] in clock.now })
        let account = harness.app()
        if signedIn { _ = try await harness.flow.signIn(askForConsent: false) }
        await account.load()
        let models = ScreenModels(study: study, account: account, network: Connectivity(isOffline: offline))
        let checker = DrawingChecker(study: study, service: account, network: models.network, limit: limit)
        if consent { checker.consent() }
        let session = RecallSession(.topic, study: study, plan: models.plan, checker: checker)
        session.start(topicID: topicID, .draw, length: 3)
        draw(study, session)
        return Screen(study: study, account: account, session: session, models: models)
    }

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

    @Test func theTestedModelIsUsedWhenOfferedAndTheTutorsOtherwise() async throws {
        func model(_ slug: String) -> Model { Model(slug: slug, name: slug) }
        #expect(Model.forDrawings(from: [model("gpt-6.3-astra"), model("gpt-6-luna"), model("gpt-6.1-terra")])?.slug == "gpt-6.1-terra")
        #expect(Model.forDrawings(from: [model("gpt-6.3-astra"), model("gpt-6-luna")])?.slug == "gpt-6.3-astra")
        #expect(Model.forDrawings(from: []) == nil)
        let screen = try await screen()
        await check(screen.session)
        let body = try #require(JSONSerialization.jsonObject(with: sent[0].httpBody!) as? [String: Any])
        #expect(body["model"] as? String == "gpt-mock-small")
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
        let screen = try await screen(limit: .milliseconds(200)), session = screen.session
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
}
