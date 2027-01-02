import DendriteCore
import DendriteStoreSQLite
import Foundation
import SQLite3
import SwiftUI
import Testing
import UIKit
@testable import Dendrite

/// Question top-ups on real database files, against the fake provider. "transcription" has two made-up questions.
@MainActor final class TopUpTests {
    let clock = StudyClock()
    let harness = Harness()
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)

    init() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: folder) }

    @MainActor struct Screens {
        let study: StudyModel, practice: PracticeModel, topUps: TopUpModel, account: AppModel
        var transcription: [BankQuestion] { practice.bank.questions.filter { $0.topicID == "transcription" } }
        var record: TopUpRecord { study.topUps.record }
        var batches: Int { record.count(study.now()) }
        var added: Int { record.added(study.now()) }
        var generated: [BankQuestion] { practice.bank.questions.filter { $0.origin == .generated } }
    }

    /// Opens the same file and sign-in again, as a relaunch does.
    private func launch(_ file: String = "study", signedIn: Bool = true, account other: AppModel? = nil, cards: CardLibrary? = .bundled(nil)) async throws -> Screens {
        try FileManager.default.createDirectory(at: limits(file), withIntermediateDirectories: true)
        let ledger = TopUpLedger(file: limits(file).appending(path: "topups.json"))
        let path = folder.appending(path: file + ".sqlite").path(percentEncoded: false)
        let study = try StudyModel(store: SQLiteStudyStore(path: path), deck: StudyModel.bundledDeck(), starter: .demo(), factCards: cards, topUps: ledger, now: { [clock] in clock.now })
        let practice = PracticeModel(study: study, uptime: { [clock] in clock.uptime }), account = other ?? harness.app()
        await account.load()
        if signedIn, account.connection != .signedIn(plan: true) { account.signIn(); await account.task?.value }
        return Screens(study: study, practice: practice, topUps: TopUpModel(study: study, practice: practice, account: account), account: account)
    }

    /// Where the switch and the limits are, apart from the study data.
    private func limits(_ file: String = "study") -> URL { folder.appending(path: file + "-limits") }

    /// Answers one question, which makes "transcription" just used.
    private func use(_ s: Screens) throws {
        s.practice.start("transcription", .five)
        s.practice.answer(try #require(s.practice.question).content.keyID)
        s.practice.finish()
        s.practice.closeReport()
    }

    private func run(_ s: Screens) async {
        s.topUps.run()
        await s.topUps.task?.value
    }

    /// Signed in, on, and with one batch finished.
    private func ready(cards: CardLibrary? = .bundled(nil)) async throws -> Screens {
        let s = try await launch(cards: cards)
        try use(s)
        s.topUps.setOn(true)
        await s.topUps.task?.value
        return s
    }

    private func edit(_ sql: String) throws {
        var database: OpaquePointer?
        defer { sqlite3_close(database) }
        try #require(sqlite3_open(folder.appending(path: "study.sqlite").path(percentEncoded: false), &database) == SQLITE_OK)
        try #require(sqlite3_exec(database, sql, nil, nil, nil) == SQLITE_OK)
    }

    /// Saves a backup as the student does.
    private func backUp(_ s: Screens) async throws -> URL {
        let saved = folder.appending(path: UUID().uuidString), backup = BackupModel(study: s.study, folder: folder.appending(path: "work"))
        await backup.prepare()
        try FileManager.default.copyItem(at: try #require(backup.document).url, to: saved)
        return saved
    }

    private func restore(_ file: URL, to s: Screens) async {
        let backup = BackupModel(study: s.study, folder: folder.appending(path: "work"))
        await backup.open(.success(file))
        backup.restore()
    }

    /// Fails the request at this place in a batch, counting from 1.
    private func limit(at place: Int) {
        let body = MockProvider.json(["error": ["code": "subscription_sharing_usage_limit_exceeded"]])
        var count = 0
        harness.provider.respond = { request in
            guard request.url!.path().hasSuffix("/responses") else { return nil }
            count += 1
            return count == place ? (429, body) : nil
        }
    }

    /// Requests in one good batch, and in all the batches of a day.
    private let batch = 3, most = 12

    private var sent: Int { harness.requests("/responses").count }

    private func waitForRequests(_ count: Int) async throws {
        for _ in 0..<5_000 where sent < count { try await Task.sleep(for: .milliseconds(2)) }
        try #require(sent >= count)
    }

    // MARK: Off, signed out and nothing to do

    @Test func nothingIsSentUntilItIsOnSignedInAndNeeded() async throws {
        var s = try await launch(signedIn: false)
        try use(s)
        await run(s)
        #expect(!s.topUps.isOn && s.topUps.status == nil && harness.provider.requests.isEmpty, "off by default")
        s.topUps.setOn(true)
        #expect(s.topUps.task == nil, "not even tried")
        await run(s)
        #expect(harness.provider.requests.isEmpty && s.batches == 0 && s.topUps.status?.hasPrefix("Connect ChatGPT") == true)

        // Signed in, but off again.
        s.topUps.setOn(false)
        s = try await launch()
        let before = harness.provider.requests.count
        await run(s)
        #expect(harness.provider.requests.count == before)

        // On, but no topic was used. A lesson then makes one come up.
        s = try await launch("fresh")
        s.topUps.setOn(true)
        await run(s)
        #expect(harness.provider.requests.count == before && s.topUps.status?.hasPrefix("Nothing to add yet") == true)
        s.study.logLesson("Citric acid cycle")
        await run(s)
        #expect(s.generated.count == 5 && s.generated.allSatisfy { $0.topicID == "citric_acid_cycle" })
    }

    /// Its questions must not leave the iPad before she has answered them.
    @Test func nothingIsSentWhileATimedSectionIsOpen() async throws {
        let s = try await launch(), held = try #require(s.transcription.last)
        try use(s)
        var timed = PassageSession(id: "t", kind: .timed, section: "BB", limitMilliseconds: 60_000, started: clock.now)
        try s.study.store.startPassages(timed, reserving: timed.reserve([], questionIDs: [held.id]))
        s.practice.reload()
        let before = harness.provider.requests.count
        s.topUps.setOn(true)
        await s.topUps.task?.value
        await run(s)
        #expect(harness.provider.requests.count == before && s.batches == 0)
        await #expect(throws: Failure(.app, .busy)) { try await s.account.reply(to: ChatPrompt(instructions: "", turns: [.init(isStudent: true, text: "Why?")], jpeg: nil)) { _ in } }
        #expect(harness.provider.requests.count == before, "not even the list of models, which it doesn't know yet")
        timed.ended = clock.now
        try s.study.store.savePassages(timed, use: nil, hiding: nil)
        s.practice.reload()
        await run(s)
        #expect(harness.provider.requests.count > before && s.added > 0)
    }

    /// Renewing the sign-in comes before the list of models, and a section can open meanwhile.
    @Test func theModelsAreNotLookedUpWhenASectionOpensDuringTheRenewal() async throws {
        // Signs in with access that has to be renewed at once.
        harness.provider.scenario = .expiredToken
        let s = try await launch(), held = try #require(s.transcription.last), gate = Gate()
        harness.provider.scenario = .success
        harness.provider.respond = { request in
            if request.url!.path().hasSuffix("/oauth/token") { await gate.pass() }
            return nil
        }
        let before = harness.grants("refresh_token").count
        let reply = Task { try await s.account.reply(to: ChatPrompt(instructions: "", turns: [.init(isStudent: true, text: "Why?")], jpeg: nil)) { _ in } }
        try await wait(for: "the renewal") { harness.grants("refresh_token").count > before }
        let timed = PassageSession(id: "t", kind: .timed, section: "BB", limitMilliseconds: 60_000, started: clock.now)
        try s.study.store.startPassages(timed, reserving: timed.reserve([], questionIDs: [held.id]))
        s.practice.reload()
        gate.open()
        await #expect(throws: Failure(.app, .busy)) { try await reply.value }
        let isQuiet = harness.requests("/models").isEmpty && sent == 0
        #expect(isQuiet)
    }

    /// One that is under way when a section opens stops before its next request.
    @Test func aBatchStopsWhenATimedSectionOpens() async throws {
        let s = try await launch(), held = try #require(s.transcription.last)
        try use(s)
        let timed = PassageSession(id: "t", kind: .timed, section: "BB", limitMilliseconds: 60_000, started: clock.now)
        harness.provider.respond = { request in
            if request.url!.path().hasSuffix("/responses") {
                try? s.study.store.startPassages(timed, reserving: timed.reserve([], questionIDs: [held.id]))
                s.practice.reload()
            }
            return nil
        }
        s.topUps.setOn(true)
        await s.topUps.task?.value
        #expect(s.practice.isInTimedSection && sent == 1 && s.added == 0)
        await #expect(throws: Failure(.app, .busy)) { try await s.account.reply(to: ChatPrompt(instructions: "", turns: [.init(isStudent: true, text: "Why?")], jpeg: nil)) { _ in } }
        #expect(sent == 1)
    }

    @Test func signingInWithoutPlanUseSendsNothing() async throws {
        harness.browser.action = .decide(.withoutPlan)
        let s = try await launch()
        try use(s)
        s.topUps.setOn(true)
        #expect(s.topUps.task == nil)
        await run(s)
        #expect(sent == 0 && s.topUps.status?.hasPrefix("Allow plan use") == true)
    }

    // MARK: Adding

    @Test func aBatchIsAddedLabeledAndKeptAfterARelaunch() async throws {
        var s = try await ready()
        #expect(sent == batch && s.generated.count == 5 && s.transcription.count == 7)
        #expect(s.topUps.status == "5 new questions added in the last 24 hours." && s.topUps.writing == nil)
        #expect(s.generated.first?.origin.label == " · Made with ChatGPT" && s.transcription.first?.origin.label == "")
        let ids = s.generated.map(\.id)
        s = try await launch()
        #expect(s.generated.map(\.id) == ids && s.topUps.isOn && s.batches == 1 && s.added == 5)

        // They are practiced like the others.
        s.practice.start("transcription", .thirty)
        var seen: [BankQuestion.Origin] = []
        while s.practice.screen == .question {
            let question = try #require(s.practice.question)
            seen.append(question.origin)
            s.practice.answer(question.content.keyID)
            #expect(s.practice.answered(question.id)?.origin == question.origin, "the tutor's page labels it too")
            s.practice.next()
        }
        #expect(seen == [.starter] + Array(repeating: .generated, count: 5))
    }

    @Test func topicsStopNearFifteenWithoutRepeats() async throws {
        let s = try await ready()
        await run(s)
        await run(s)
        #expect(s.transcription.count == 12 && Set(s.transcription.map(\.content.prompt)).count == 12)
        await run(s)
        #expect(s.transcription.count == 12, "no room for five more")
        #expect(s.generated.filter { $0.topicID == "translation" }.count == 10, "the topic after it")
    }

    /// Topic, our own cards and our own prompts only.
    @Test func theRequestSaysNothingAboutTheStudent() async throws {
        let s = try await launch()
        s.study.update { $0.rename("Private name") }
        s.study.logLesson("Private lesson")
        s.practice.start("enzymes", .five)
        s.practice.hide(try #require(s.practice.current?.questionID))
        for _ in 0..<3 {
            let content = try #require(s.practice.question).content
            s.practice.answer(content.options.first { $0.id != content.keyID }!.id)
            s.practice.next()
        }
        s.practice.finish()
        s.topUps.setOn(true)
        await s.topUps.task?.value
        let bodies = harness.requests("/responses").map { String(decoding: $0.httpBody!, as: UTF8.self) }
        #expect(bodies.count == batch)
        for body in bodies { for word in ["Private", "missed", "wrong answer", "enzymes.q", "2026", "hidden"] { #expect(!body.contains(word), "\(word)") } }

        let body = try #require(JSONSerialization.jsonObject(with: harness.requests("/responses")[0].httpBody!) as? [String: Any])
        let content = try #require((body["input"] as? [[String: String]])?.first?["content"])
        let input = try #require(JSONSerialization.jsonObject(with: Data(content.utf8)) as? [String: Any])
        #expect(input["topic_id"] as? String == "enzymes" && input["topic"] as? String == "How enzymes work")
        // The hidden question is listed too, so the list does not show which ones she hid.
        #expect((input["existing"] as? [String])?.count == 8)
        let facts = try #require(input["facts"] as? [[String: String]])
        let shipped = try #require(s.study.factCards).cards(topicID: "enzymes")
        #expect(!facts.isEmpty && facts.allSatisfy { fact in Set(fact.keys) == ["question", "answer", "explanation"] && shipped.contains { $0.prompt == fact["question"] } })
    }

    @Test func aTopicWithoutCardsStillWorks() async throws {
        // Every topic has cards now, so this deck has only another category.
        let file = try Data(contentsOf: #require(Bundle.main.url(forResource: "1A", withExtension: "json")))
        let s = try await ready(cards: CardLibrary.load(#require(CardLibrary.bundledSyllabus()), [file]))
        #expect(try #require(s.study.factCards).cards(topicID: "transcription").isEmpty && s.generated.count == 5)
    }

    // MARK: The limit

    @Test func theLimitSurvivesARelaunchMidnightAndTravel() async throws {
        var s = try await ready()
        for _ in 0..<6 { await run(s) }
        #expect(sent == most && s.added == 20)
        #expect(s.topUps.status == "20 new questions added in the last 24 hours. That’s the limit for now.")
        // 3 PM in New York, so this is the next day there and in Tokyo.
        clock.advance(minutes: 10 * 60)
        clock.zone = try #require(TimeZone(identifier: "Asia/Tokyo"))
        s = try await launch()
        try use(s)
        await run(s)
        #expect(sent == most)
        clock.advance(minutes: 14 * 60 - 1)
        await run(s)
        #expect(sent == most)
        clock.advance(minutes: 1)
        await run(s)
        #expect(sent == most + batch && s.batches == 1 && s.topUps.isOn)
    }

    @Test func changingTheClockFreesNothing() async throws {
        var s = try await ready()
        for _ in 0..<5 { await run(s) }
        #expect(sent == most)
        for days in [-1.0, -30, 31] {
            clock.date += days * 86_400
            s = try await launch()
            try use(s)
            await run(s)
            #expect(sent == most, "\(days)")
        }
    }

    @Test func aPauseSurvivesAClockSetBack() async throws {
        let s = try await launch()
        try use(s)
        harness.provider.scenario = .rateLimit
        s.topUps.setOn(true)
        await s.topUps.task?.value
        harness.provider.scenario = .success
        clock.date -= 86_400
        await run(s)
        #expect(sent == 1 && s.topUps.isAtLimit)
    }

    @Test func restoringOrErasingKeepsTheLimit() async throws {
        let s = try await ready()
        let saved = try await backUp(s)
        for _ in 0..<5 { await run(s) }
        #expect(sent == most)
        // Waiting questions belong to the data that is replaced.
        let blank = SessionQuestion(id: "b", subtopic: "S", prompt: "P", options: [], keyID: "a", hint: "h", explanation: "e", sources: [])
        s.study.topUps.save { $0.held = .init(batchID: "x", topicID: "transcription", questions: [blank]) }
        await restore(saved, to: s)
        #expect(s.study.generation > 0 && s.record.held == nil)
        var again = try await launch()
        try use(again)
        await run(again)
        #expect(sent == most && again.batches == 4 && again.topUps.isOn)

        again.study.eraseEverything()
        again = try await launch()
        try use(again)
        #expect(!again.topUps.isOn, "erasing turns it off")
        again.topUps.setOn(true)
        await again.topUps.task?.value
        #expect(sent == most && again.batches == 4)
    }

    /// The batch starts at 11:58 PM and meets the limit after midnight.
    @Test func aLimitMetAfterMidnightEndsADayLater() async throws {
        let s = try await launch()
        try use(s)
        clock.advance(minutes: 8 * 60 + 58)
        harness.provider.streamDelay = .milliseconds(50)
        limit(at: 2)
        s.topUps.setOn(true)
        try await waitForRequests(1)
        clock.advance(minutes: 5)
        s.topUps.run()
        await s.topUps.task?.value
        #expect(s.topUps.isAtLimit && sent == 2)
        harness.provider.respond = { _ in nil }
        clock.advance(minutes: 24 * 60 - 1)
        await run(s)
        #expect(sent == 2)
        clock.advance(minutes: 1)
        await run(s)
        #expect(s.generated.count == 5 && !s.topUps.isAtLimit)
    }

    /// A refund that arrives a day late takes back its own batch and no other.
    @Test func aLateRefundCannotAllowAFifthBatch() async throws {
        let s = try await launch()
        try use(s)
        harness.provider.respond = { request in
            guard request.url!.path().hasSuffix("/models") else { return nil }
            try await Task.sleep(for: .milliseconds(100))
            throw URLError(.notConnectedToInternet)
        }
        s.topUps.setOn(true)
        clock.advance(days: 1)
        s.topUps.run()
        await s.topUps.task?.value
        #expect(s.batches == 0 && sent == 0)
        harness.provider.respond = { _ in nil }
        try use(s)
        for _ in 0..<8 { await run(s) }
        #expect(sent == most && s.batches == 4)
    }

    /// The stream opens, then the connection goes. The plan may have been used.
    @Test func aConnectionLostAfterAnAnswerStaysCounted() async throws {
        let account = AppModel(mode: .mock, backend: .init(
            config: MockProvider.config, transport: DroppingTransport(base: harness.provider), store: harness.store, browser: harness.browser,
            log: StepLog(log: harness.log, mode: .mock)), log: harness.log)
        let s = try await launch(account: account)
        try use(s)
        s.topUps.setOn(true)
        await s.topUps.task?.value
        #expect(s.topUps.problem == .offline && s.batches == 1)
        for _ in 0..<8 { clock.advance(minutes: 61); await run(s) }
        #expect(sent == 4 && s.batches == 4)
    }

    /// Leaving the app during a batch interrupts it. Coming back does not start another at once.
    @Test func switchingAppsCannotUseUpTheLimit() async throws {
        var s = try await launch()
        try use(s)
        harness.provider.scenario = .interruptedStream
        s.topUps.setOn(true)
        await s.topUps.task?.value
        #expect(s.topUps.status == "The last try stopped early, so nothing was added. Dendrite will try again later.")
        for _ in 0..<5 { await run(s) }
        s = try await launch()
        await run(s)
        #expect(sent == 1 && s.batches == 1)
        harness.provider.scenario = .success
        clock.advance(minutes: 60)
        await run(s)
        #expect(s.generated.count == 5 && s.batches == 2)
    }

    /// Closing the app halfway leaves the batch counted.
    @Test func aBatchIsCountedBeforeItIsSent() async throws {
        let s = try await launch()
        try use(s)
        harness.provider.streamDelay = .milliseconds(50)
        s.topUps.setOn(true)
        try await waitForRequests(1)
        #expect(try await launch().batches == 1)
        #expect(s.topUps.status == "Writing questions on Transcription. You can keep studying.")
        await s.topUps.task?.value
    }

    // MARK: Failures

    @Test func badOrPartialRepliesNeverReachTheBank() async throws {
        func all(_ key: String, _ change: @escaping (inout [String: Any]) -> Void) -> (inout [String: Any]) -> Void {
            { answer in answer[key] = (answer[key] as! [[String: Any]]).map { var item = $0; change(&item); return item } }
        }
        let cases: [(String, @MainActor (MockProvider) -> Void)] = [
            ("cut off", { $0.scenario = .interruptedStream }),
            ("not JSON", { $0.editDraft = { $0 = ["questions": "none"] } }),
            ("too few drafted", { $0.editDraft = { $0["questions"] = Array(($0["questions"] as! [Any]).prefix(2)) } }),
            ("invented sources", { $0.editDraft = all("questions") { $0["sources"] = [["title": "x", "url": "https://openstax.org/invented"]] } }),
            ("LibreTexts", { $0.editPages = { $0 = ["https://bio.libretexts.org/a"] } }),
            ("wrong keys", { $0.editDraft = all("questions") { $0["correct_index"] = 1 } }),
            ("flagged", { $0.editCheck = all("results") { $0["issue"] = "ambiguous" } }),
            ("bad hints", { $0.editReview = all("results") { $0["hint"] = "rejected" } }),
            ("bad explanations", { $0.editReview = all("results") { $0["explanation"] = "rejected" } }),
            ("half reviewed", { $0.editReview = { $0["results"] = Array(($0["results"] as! [Any]).prefix(2)) } }),
            ("web address", { $0.editDraft = all("questions") { $0["explanation"] = "Visit evil.example/login" } }),
            ("half checked", { $0.editCheck = { $0["results"] = Array(($0["results"] as! [Any]).prefix(2)) } }),
        ]
        for (index, (name, breakIt)) in cases.enumerated() {
            let s = try await launch("case\(index)")
            try use(s)
            let before = try s.study.store.bank()
            let provider = harness.provider, (scenario, draft, check, review, pages) = (provider.scenario, provider.editDraft, provider.editCheck, provider.editReview, provider.editPages)
            breakIt(harness.provider)
            s.topUps.setOn(true)
            await s.topUps.task?.value
            #expect(try s.study.store.bank() == before, "\(name)")
            #expect(s.batches == 1 && s.topUps.problem != nil && !s.study.saveFailed, "\(name)")
            // Studying goes on.
            s.practice.start("transcription", .five)
            #expect(s.practice.screen == .question)
            (provider.scenario, provider.editDraft, provider.editCheck, provider.editReview, provider.editPages) = (scenario, draft, check, review, pages)
        }
    }

    @Test func aFailedTopicWaitsWhileOthersGoOn() async throws {
        let s = try await launch()
        try use(s)
        harness.provider.editCheck = { $0["results"] = [Any]() }
        s.topUps.setOn(true)
        await s.topUps.task?.value
        #expect(s.record.hasFailed("transcription", s.study.now()) && s.topUps.status?.contains("didn’t pass the checks") == true)
        harness.provider.editCheck = { _ in }
        await run(s)
        #expect(s.generated.count == 5 && s.generated.allSatisfy { $0.topicID == "translation" })
        clock.advance(days: 1)
        await run(s)
        #expect(s.generated.contains { $0.topicID == "transcription" })
    }

    @Test func aUsageLimitPausesForADay() async throws {
        let s = try await launch()
        try use(s)
        harness.provider.scenario = .rateLimit
        s.topUps.setOn(true)
        await s.topUps.task?.value
        #expect(s.topUps.isAtLimit && s.topUps.status?.hasPrefix("A ChatGPT usage limit was reached.") == true && sent == 1)
        harness.provider.scenario = .success
        await run(s)
        let again = try await launch()
        await run(again)
        #expect(sent == 1 && again.topUps.isAtLimit)
        clock.advance(days: 1)
        await run(again)
        #expect(again.generated.count == 5 && !again.topUps.isAtLimit)
    }

    /// Nothing reached the model, so being offline all morning does not use up the day.
    @Test func triesWithoutAnyAnswerAreNotCounted() async throws {
        let s = try await launch()
        try use(s)
        harness.provider.scenario = .offline
        s.topUps.setOn(true)
        await s.topUps.task?.value
        #expect(s.batches == 0 && s.topUps.status?.hasPrefix("The iPad is offline") == true)
        harness.provider.scenario = .success
        await run(s)
        #expect(s.batches == 1 && s.generated.count == 5)
        // The model is known now, so the first thing to fail is the question request.
        harness.provider.scenario = .offline
        for _ in 0..<5 { await run(s) }
        #expect(s.batches == 1 && s.topUps.problem == .offline && s.generated.count == 5)
    }

    @Test func aFullDiskIsQuiet() async throws {
        let s = try await launch()
        try use(s)
        s.topUps.setOn(true)
        try edit("CREATE TRIGGER full BEFORE INSERT ON bank_questions BEGIN SELECT RAISE(ABORT, 'full'); END")
        await s.topUps.task?.value
        #expect(s.generated.isEmpty && !s.study.saveFailed && s.topUps.writing == nil)
        #expect(s.topUps.status == "5 new questions are ready. They couldn’t be saved yet. Dendrite will try again later.")
        try edit("DROP TRIGGER full")
        s.topUps.addHeld()
        #expect(s.generated.count == 5 && s.added == 5 && sent == batch, "kept, not written again")
    }

    /// OpenAI asks apps to pause plan requests after a limit, wherever it was met.
    @Test func aLimitTheTutorMeetsPausesTopUps() async throws {
        func ask(_ s: Screens) async {
            try? await s.account.reply(to: ChatPrompt(instructions: "", turns: [.init(isStudent: true, text: "Hi")], jpeg: nil)) { _ in }
        }
        var s = try await launch()
        try use(s)
        limit(at: 1)
        await ask(s)
        s = try await launch()
        s.topUps.setOn(true)
        await s.topUps.task?.value
        #expect(sent == 1 && s.topUps.isAtLimit)

        // During a batch, the rest of it is not sent.
        clock.advance(days: 1)
        try use(s)
        harness.provider.streamDelay = .milliseconds(50)
        limit(at: 2)
        s.topUps.run()
        try await waitForRequests(2)
        await ask(s)
        await s.topUps.task?.value
        #expect(sent == 3 && s.generated.isEmpty && s.topUps.isAtLimit)
    }

    // MARK: During a session

    @Test func anOpenSessionAndItsReportDoNotChange() async throws {
        var s = try await launch()
        try use(s)
        s.practice.start("transcription", .thirty)
        let question = try #require(s.practice.question)
        s.topUps.setOn(true)
        await s.topUps.task?.value
        #expect(s.generated.isEmpty && s.practice.question == question && s.added == 0)
        #expect(s.topUps.status == "5 new questions are ready. They’ll be added when you finish your session and close its report.")

        // They still wait after a relaunch, and no other batch starts.
        s = try await launch()
        await run(s)
        #expect(sent == batch && s.generated.isEmpty)
        s.practice.answer(question.content.keyID)
        s.practice.next()
        #expect(s.practice.screen != .question, "no question was added")
        s.practice.finish()
        let report = s.practice.report
        s.topUps.addHeld()
        #expect(s.practice.report == report && s.generated.isEmpty)
        s.practice.closeReport()
        s.topUps.addHeld()
        #expect(s.generated.count == 5 && s.added == 5 && s.batches == 1)
        #expect(try await launch().generated.count == 5)
    }

    /// The app closed after adding the questions and before noting it.
    @Test func waitingQuestionsAreAddedOnce() async throws {
        let s = try await ready()
        let held = TopUpRecord.Held(batchID: "x", topicID: "transcription", questions: s.generated.map(\.content))
        s.study.topUps.save { $0.held = held }
        let again = try await launch()
        again.topUps.addHeld()
        #expect(again.generated.count == 5 && again.record.held == nil && again.topUps.problem == nil)
        // Questions that can never be saved do not block later batches.
        let blank = SessionQuestion(id: "b", subtopic: "S", prompt: " ", options: [], keyID: "a", hint: "h", explanation: "e", sources: [])
        again.study.topUps.save { $0.held = .init(batchID: "x", topicID: "transcription", questions: [blank]) }
        await run(again)
        #expect(again.generated.count == 10 && again.record.held == nil && !again.study.saveFailed)
    }

    // MARK: Turning off, erasing and backups

    @Test func turningOffStopsTheBatch() async throws {
        let s = try await launch()
        try use(s)
        harness.provider.streamDelay = .milliseconds(50)
        s.topUps.setOn(true)
        try await waitForRequests(1)
        s.topUps.setOn(false)
        await s.topUps.task?.value
        #expect(sent == 1 && s.generated.isEmpty && s.topUps.status == nil && !s.account.isMakingSession)
        #expect(try await !launch().topUps.isOn)
    }

    /// The limits file cannot be written, but the batch stops all the same.
    @Test func turningOffStopsTheBatchEvenIfItCannotBeSaved() async throws {
        let s = try await launch()
        try use(s)
        harness.provider.streamDelay = .milliseconds(50)
        s.topUps.setOn(true)
        try await waitForRequests(1)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: limits().path(percentEncoded: false))
        s.topUps.setOn(false)
        await s.topUps.task?.value
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: limits().path(percentEncoded: false))
        #expect(sent == 1 && s.generated.isEmpty && s.study.saveFailed && s.topUps.isOn, "still on, as the alert says")
    }

    /// Revoking is slow here, and the draft would finish first.
    @Test func disconnectingStopsTheBatchAtOnce() async throws {
        let s = try await launch()
        try use(s)
        harness.provider.streamDelay = .milliseconds(20)
        harness.provider.respond = { if $0.url!.path().hasSuffix("/revoke") { try await Task.sleep(for: .milliseconds(400)) }; return nil }
        s.topUps.setOn(true)
        try await waitForRequests(1)
        s.account.disconnect()
        await s.account.task?.value
        await s.topUps.task?.value
        #expect(sent == 1 && s.generated.isEmpty && s.batches == 1)
        #expect(!s.topUps.isOn)
    }

    /// The same student or another account: either way she turns it on again herself.
    @Test func signingInAgainStartsNothing() async throws {
        var s = try await ready()
        try use(s)
        s.account.disconnect()
        #expect(!s.topUps.isOn, "at the tap")
        await s.account.task?.value
        s.account.signIn()
        await s.account.task?.value
        #expect(s.account.connection == .signedIn(plan: true))
        await run(s)
        s = try await launch()
        await run(s)
        #expect(sent == batch && !s.topUps.isOn)
        s.topUps.setOn(true)
        await s.topUps.task?.value
        #expect(sent == 2 * batch)

        // Access can also be withdrawn in ChatGPT.
        harness.provider.scenario = .revoked
        await run(s)
        #expect(!s.topUps.isOn && s.account.connection != .signedIn(plan: true))
        harness.provider.scenario = .success
        // Turned on while signed out, it is meant for the sign-in that follows.
        s.topUps.setOn(true)
        s.account.signIn()
        await s.account.task?.value
        #expect(s.topUps.isOn)

        // A saved sign-in that cannot be read may belong to anyone.
        try harness.store.write(.credentials, Data("damaged".utf8))
        s = try await launch(signedIn: false)
        #expect(s.account.connection == .unreadable && s.topUps.isOn)
        s.account.signIn()
        #expect(!s.topUps.isOn)
        await s.account.task?.value
    }

    @Test func turningOffDropsWaitingQuestions() async throws {
        for isDisconnect in [false, true] {
            let s = try await launch("off\(isDisconnect)")
            try use(s)
            s.practice.start("transcription", .thirty)
            s.topUps.setOn(true)
            await s.topUps.task?.value
            #expect(s.record.held != nil)
            if isDisconnect { s.account.disconnect(); await s.account.task?.value } else { s.topUps.setOn(false) }
            s.practice.finish()
            s.topUps.addHeld()
            await run(s)
            #expect(s.record.held == nil && s.generated.isEmpty && s.batches == 1)
        }
    }

    @Test func erasingTurnsItOffAndALateBatchIsNotSaved() async throws {
        let s = try await launch()
        try use(s)
        harness.provider.streamDelay = .milliseconds(20)
        s.topUps.setOn(true)
        try await waitForRequests(2)
        s.study.eraseEverything()
        await s.topUps.task?.value
        #expect(!s.topUps.isOn && s.record.held == nil && s.batches == 1)
        #expect(try s.study.store.bank().questions.allSatisfy { $0.origin == .starter })
    }

    @Test func aBackupCarriesQuestionsAndAnswersButNotTheSwitch() async throws {
        let old = try await ready()
        old.practice.start("transcription", .thirty)
        for _ in 0..<3 {
            old.practice.answer(try #require(old.practice.question).content.keyID)
            old.practice.next()
        }
        let saved = try await backUp(old)

        // A new iPad starts with it off, and restoring does not turn it on.
        let new = try await launch("new")
        #expect(!new.topUps.isOn)
        await restore(saved, to: new)
        #expect(try new.study.store.bank() == old.study.store.bank())
        var again = try await launch("new")
        #expect(again.generated.map(\.id) == old.generated.map(\.id) && !again.topUps.isOn && again.batches == 0)

        // One that is on stays on, whatever the backup's iPad had.
        again.topUps.setOn(true)
        await again.topUps.task?.value
        old.topUps.setOn(false)
        let off = try await backUp(old)
        await restore(off, to: again)
        again = try await launch("new")
        #expect(again.topUps.isOn)
    }

    /// An edited backup cannot turn it on or lift the limit, because the app reads neither from study data.
    @Test func anEditedBackupChangesNothing() async throws {
        let s = try await ready()
        s.topUps.setOn(false)
        let before = s.record
        for key in ["topups", "topUps"] { try s.study.store.saveSetting(key, Data(#"{"isOn": true, "batches": -1000, "added": 0, "failed": []}"#.utf8)) }
        await restore(try await backUp(s), to: s)
        #expect(s.study.generation > 0)
        #expect(try await launch().record == before)
    }

    /// How much was used is unknown, so turning it on again must not give a fresh limit.
    @Test func anUnreadableFileCountsAsOffAndFull() async throws {
        var s = try await ready()
        let file = limits().appending(path: "topups.json")
        for text in ["nonsense", "", #"{"isOn": "yes"}"#, #"{"isOn": true}"#] {
            try Data(text.utf8).write(to: file)
            s = try await launch()
            #expect(!s.topUps.isOn, "\(text)")
            try use(s)
            s.topUps.setOn(true)
            await s.topUps.task?.value
            #expect(sent == batch && s.topUps.status?.hasPrefix("Dendrite couldn’t read how many questions") == true, "\(text)")
        }
        // A relaunch does not start the day again.
        clock.advance(minutes: 23 * 60)
        s = try await launch()
        await run(s)
        #expect(sent == batch)
        clock.advance(minutes: 60)
        await run(s)
        #expect(sent == 2 * batch && s.generated.count == 10)
    }

    /// The file fails between the start and the end of a batch.
    @Test func aResultThatCannotBeSavedIsKeptAndStopsLaterBatches() async throws {
        func lock(_ isLocked: Bool) throws {
            try FileManager.default.setAttributes([.posixPermissions: isLocked ? 0o555 : 0o755], ofItemAtPath: limits().path(percentEncoded: false))
        }
        let s = try await launch()
        try use(s)
        s.practice.start("transcription", .thirty)
        harness.provider.streamDelay = .milliseconds(20)
        s.topUps.setOn(true)
        try await waitForRequests(1)
        try lock(true)
        await s.topUps.task?.value
        #expect(s.record.held?.questions.count == 5 && !s.study.saveFailed)
        s.practice.finish()
        s.topUps.addHeld()
        #expect(s.generated.count == 5 && s.topUps.status?.hasPrefix("The iPad couldn’t save Dendrite’s limits") == true)
        try lock(false)
        for _ in 0..<4 { clock.advance(minutes: 61); await run(s) }
        #expect(sent == batch, "not until the app is opened again")
        // The later runs saved what was kept.
        let again = try await launch()
        #expect(again.batches == 1 && again.added == 5 && again.record.held == nil)
        await run(again)
        #expect(sent == 2 * batch)
    }

    @Test func aLimitThatCannotBeSavedStillStopsTopUps() async throws {
        let s = try await launch()
        try use(s)
        harness.provider.streamDelay = .milliseconds(20)
        limit(at: 2)
        s.topUps.setOn(true)
        try await waitForRequests(1)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: limits().path(percentEncoded: false))
        await s.topUps.task?.value
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: limits().path(percentEncoded: false))
        harness.provider.respond = { _ in nil }
        #expect(s.topUps.isAtLimit && sent == 2)
        clock.advance(minutes: 61)
        await run(s)
        #expect(sent == 2)
        #expect(try await launch().topUps.isAtLimit)
    }

    /// The iPad's own backup leaves the file out too, so a new iPad set up from one starts with the switch off.
    @Test func theFileIsLeftOutOfTheIPadsBackup() throws {
        let ledger = TopUpLedger.standard(in: folder)
        #expect(ledger.save { $0.isOn = true })
        #expect(try folder.appending(path: "TopUps").resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
        #expect(TopUpLedger.standard(in: folder).record.isOn)
    }

    // MARK: The app itself

    /// The real root view starts batches by itself.
    @Test func openingAndFinishingASessionStartABatch() async throws {
        let s = try await launch()
        try use(s)
        s.study.topUps.save { $0.isOn = true }
        let account = harness.app(), models = ScreenModels(study: s.study, account: account)
        models.finishTours()
        let window = UIWindow(windowScene: try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first))
        defer { window.isHidden = true }
        window.rootViewController = UIHostingController(rootView: RootView(study: s.study, account: account, models: models))
        window.makeKeyAndVisible()
        func wait(until isReady: () -> Bool) async throws {
            for _ in 0..<500 where !isReady() || models.topUps.task != nil { try await Task.sleep(for: .milliseconds(10)) }
            #expect(isReady() && models.topUps.task == nil)
        }
        try await wait { s.added == 5 }
        models.practice.start("transcription", .five)
        models.practice.answer(try #require(models.practice.question).content.keyID)
        models.practice.finish()
        // The open report starts one, and closing it adds the questions.
        try await wait { s.record.held != nil }
        #expect(s.batches == 2 && s.added == 5)
        models.practice.closeReport()
        try await wait { s.added == 10 }
        #expect(s.batches == 2)
    }
}

/// Opens each answer, sends its first event and then loses the connection, as iPadOS can report it.
private struct DroppingTransport: Transport {
    let base: MockProvider
    func send(_ request: URLRequest) async throws -> (HTTPURLResponse, Data) { try await base.send(request) }
    func stream(_ request: URLRequest) async throws -> (HTTPURLResponse, AsyncThrowingStream<Data, any Error>) {
        let (response, _) = try await base.stream(request)
        let start = await MockProvider.event(["type": "response.output_text.delta", "delta": "{"])
        return (response, AsyncThrowingStream { $0.yield(start); $0.finish(throwing: URLError(.notConnectedToInternet)) })
    }
}
