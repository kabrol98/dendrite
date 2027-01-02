import DendriteCore
import DendriteStoreSQLite
import Foundation
import SQLite3
import Testing
@testable import Dendrite

/// Agreeing to share, and what ends it. Everything goes through the app's own client to the fake provider, so what counts is the
/// requests that leave.
@MainActor final class GapConsentTests {
    let clock = StudyClock()
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    private let harness = Harness()

    init() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: folder) }

    private var path: String { folder.appending(path: "live.sqlite").path(percentEncoded: false) }
    private var sent: [String] { harness.requests("/responses").map { String(decoding: $0.httpBody ?? Data(), as: UTF8.self) } }

    /// Opening it again is a relaunch.
    private func launch(_ account: AppModel, cards: Bool = false) throws -> (study: StudyModel, models: ScreenModels, gaps: GapModel) {
        let study = try StudyModel(
            store: SQLiteStudyStore(path: path), deck: StudyModel.bundledDeck(), starter: .demo(), factCards: cards ? CardLibrary.bundled(nil) : nil, now: { [clock] in clock.now })
        let models = ScreenModels(study: study, account: account)
        return (study, models, models.gaps)
    }

    private func signedIn() async -> AppModel {
        let account = harness.app()
        account.signIn()
        await account.task?.value
        #expect(account.connection == .signedIn(plan: true))
        return account
    }

    /// Weak on enzymes, with four missed.
    private func miss(_ models: ScreenModels) throws {
        models.practice.start("enzymes", .freestyle)
        for isRight in [true, false, false, false, false] {
            let content = try #require(models.practice.question).content
            models.practice.answer(isRight ? content.keyID : content.options.first { $0.id != content.keyID }!.id)
            models.practice.next()
        }
        models.practice.finish()
        models.practice.closeReport()
        clock.advance(minutes: 5)
    }

    private func start(_ gaps: GapModel) async throws -> GapSession {
        #expect(gaps.sharing.agree())
        #expect(gaps.start(try #require(gaps.material("enzymes")), .tutor))
        let session = try #require(gaps.session)
        session.opened()
        await session.task?.value
        return session
    }

    private func edit(_ sql: String) throws {
        var database: OpaquePointer?
        defer { sqlite3_close(database) }
        try #require(sqlite3_open(path, &database) == SQLITE_OK)
        try #require(sqlite3_exec(database, sql, nil, nil, nil) == SQLITE_OK)
    }

    private func stall(_ path: String) -> ConsentGate {
        let gate = ConsentGate()
        harness.provider.respond = { request in
            if request.url!.path().hasSuffix(path) { await gate.pass() }
            return nil
        }
        return gate
    }

    // MARK: The account goes

    enum End: CaseIterable { case disconnect, revoked, planWithdrawn }

    @Test(arguments: End.allCases) func signingOutEndsTheAgreement(_ end: End) async throws {
        let account = await signedIn(), (_, models, gaps) = try launch(account)
        try miss(models)
        let session = try await start(gaps)
        #expect(sent.count == 1 && session.place.opening != nil)
        switch end {
        case .disconnect:
            account.disconnect()
            await account.task?.value
        case .revoked, .planWithdrawn:
            // Found out while another request is on its way.
            harness.provider.editTokens = { $0["scope"] = "openid" }
            harness.provider.respond = { request in
                let path = request.url!.path()
                if path.hasSuffix("/responses") { return (401, MockProvider.json(["detail": "no"])) }
                return end == .revoked && path.hasSuffix("/oauth/token") ? (400, MockProvider.json(["error": "invalid_grant"])) : nil
            }
            session.answer("I guessed")
            await session.task?.value
            harness.provider.respond = { _ in nil }
            harness.provider.editTokens = { _ in }
        }
        #expect(account.connection != .signedIn(plan: true) && !session.isWaiting)
        let count = sent.count

        account.signIn()
        await account.task?.value
        #expect(account.connection == .signedIn(plan: true))
        session.opened(); session.answer("I guessed"); session.tryAgain()
        await session.task?.value
        #expect(sent.count == count && session.place.sharing != nil && !gaps.sharing.hasAgreed, "nothing goes out before she agrees again")
        // Also not after a relaunch.
        let again = try launch(account).gaps, open = try #require(again.open)
        open.opened(); open.answer("I guessed"); open.tryAgain(); open.startAgain()
        await open.task?.value
        #expect(sent.count == count && open.place.sharing != nil)
        #expect(again.sharing.agree())
        open.startAgain()
        await open.task?.value
        #expect(sent.count == count + 1 && open.place.opening != nil)
    }

    /// Settings can't be written while this holds.
    private func whileFull(_ work: () async throws -> Void) async throws {
        for action in ["INSERT", "UPDATE", "DELETE"] { try edit("CREATE TRIGGER full_\(action) BEFORE \(action) ON settings BEGIN SELECT RAISE(ABORT, 'full'); END") }
        try await work()
        for action in ["INSERT", "UPDATE", "DELETE"] { try edit("DROP TRIGGER full_\(action)") }
    }

    /// The end of the agreement could not be saved, so the old one is still on the iPad.
    @Test func anAgreementFromAnotherSignInIsNeverValid() async throws {
        let account = await signedIn(), (_, models, gaps) = try launch(account)
        try miss(models)
        _ = try await start(gaps)
        try await whileFull {
            account.disconnect()
            await account.task?.value
            account.signIn()
            await account.task?.value
        }
        let relaunched = harness.app(), again = try launch(relaunched).gaps, open = try #require(again.open), count = sent.count
        await relaunched.load()
        open.opened()
        open.answer("I guessed")
        await open.task?.value
        #expect(sent.count == count && open.place.sharing == .signedOut && !open.isWaiting && again.sharing.hasAgreed && !again.sharing.isOn)
        #expect(again.sharing.agree())
        open.startAgain()
        await open.task?.value
        #expect(sent.count == count + 1 && open.place.opening != nil)
        open.answer("I guessed")
        await open.task?.value
        #expect(sent.count == count + 2 && open.place.guess != nil)
    }

    /// Also one from before sign-ins had an identifier, and also before the account was read.
    @Test(arguments: [true, false]) func theSameSignInKeepsTheAgreement(_ isOld: Bool) async throws {
        // So access is renewed before every request.
        harness.provider.scenario = .expiredToken
        var account = await signedIn()
        if isOld {
            var saved = try #require(JSONSerialization.jsonObject(with: harness.store.read(.credentials)!) as? [String: Any])
            saved["signInID"] = nil
            try harness.store.write(.credentials, JSONSerialization.data(withJSONObject: saved))
            account = harness.app()
            await account.load()
        }
        let (_, models, gaps) = try launch(account)
        try miss(models)
        _ = try await start(gaps)
        let again = try launch(harness.app()).gaps, open = try #require(again.open), count = sent.count, renewals = harness.grants("refresh_token").count
        open.opened()
        open.answer("I guessed")
        await open.task?.value
        #expect(sent.count == count + 1 && open.place.guess != nil && open.place.sharing == nil)
        #expect(harness.grants("refresh_token").count > renewals)
        let id = (try JSONSerialization.jsonObject(with: harness.store.read(.credentials)!) as? [String: Any])?["signInID"] as? String
        #expect((id == nil) == isOld)
        if let id { #expect(harness.provider.requests.allSatisfy { !String(decoding: $0.httpBody ?? Data(), as: UTF8.self).contains(id) && !"\($0.allHTTPHeaderFields ?? [:])\($0.url!)".contains(id) } && !harness.log.text.contains(id)) }
    }

    /// The switch for new questions listens to the same moment.
    @Test func signingOutStillTurnsOffNewQuestions() async throws {
        let account = await signedIn(), models = try launch(account).models
        _ = models.topUps
        models.topUps.setOn(true)
        _ = models.gaps
        account.disconnect()
        await account.task?.value
        #expect(!models.topUps.isOn)
    }

    /// New questions after the tutor's part need no agreement, so they go on.
    @Test func signingOutLeavesTheNewQuestions() async throws {
        let account = await signedIn(), (_, models, gaps) = try launch(account)
        try miss(models)
        let session = try await start(gaps)
        session.startQuestions()
        let place = session.place
        account.disconnect()
        await account.task?.value
        #expect(session.place == place && session.run?.question != nil)
    }

    // MARK: Just before it goes out

    enum Change: CaseIterable { case hides, signsOutOfSharing, restarts, erases, opensItElsewhere }

    @Test(arguments: ["/models", "/oauth/token"], Change.allCases) func whatChangedWhileItWaitedIsNotSent(_ path: String, _ change: Change) async throws {
        if path == "/oauth/token" { harness.provider.scenario = .expiredToken }
        let account = await signedIn(), (study, models, gaps) = try launch(account)
        harness.provider.scenario = .success
        try miss(models)
        let gate = stall(path)
        #expect(gaps.sharing.agree())
        #expect(gaps.start(try #require(gaps.material("enzymes")), .tutor))
        let session = try #require(gaps.session), hidden = session.material.missed[2]
        session.opened()
        try await wait(for: "the request to stall") { gate.isHolding }
        switch change {
        case .hides: models.practice.hide(hidden.id)
        case .signsOutOfSharing: gaps.endSharing()
        case .restarts: #expect(gaps.start(session.material, .alone))
        case .erases: study.eraseEverything()
        case .opensItElsewhere:
            clock.advance(days: 1)
            models.practice.startReview()
            #expect(session.isGivingAway)
        }
        let task = session.task
        gate.open()
        await task?.value
        // Only what is hidden needs nothing from her: the request is made again without it.
        #expect(sent.count == (change == .hides ? 1 : 0) && !session.isWaiting)
        if change == .hides { #expect(session.place.sharing == nil && session.trouble == nil && session.place.opening != nil && !sent[0].contains(hidden.prompt)) }
        if change == .opensItElsewhere {
            models.practice.finish()
            session.tryAgain()
            await session.task?.value
            #expect(sent.count == 1 && session.place.opening != nil)
        }
    }

    /// An ordinary chat can hold notes from her history.
    @Test func aChatStalledDuringAnEraseSendsNothing() async throws {
        let account = await signedIn(), (study, models, _) = try launch(account), chat = models.chat(on: "enzymes")
        let gate = stall("/models")
        chat.draft = "Old words"
        chat.send()
        try await wait(for: "the request to stall") { gate.isHolding }
        study.eraseEverything()
        gate.open()
        await chat.task?.value
        #expect(sent.isEmpty && chat.messages.isEmpty)
    }

    // MARK: A restored session

    /// A backup's session on enzymes with a missed lesson question, as the restore leaves it.
    private func restored() async throws -> (account: AppModel, missed: String) {
        let account = await signedIn(), (study, models, gaps) = try launch(account, cards: true)
        await models.guided.load()
        try miss(models)
        let lesson = try #require(models.guided.lesson(on: "enzymes")), question = lesson.transfer[0]
        let wrong = try #require(question.options.first { $0.id != question.item.keyID }).id
        #expect(study.record(try question.item.grade(.answer(wrong, assistance: .none)), topicID: "enzymes"))
        clock.advance(minutes: 5)
        let session = try await start(gaps)
        #expect(session.material.missed.contains { $0.id == question.id } && session.place.sharing == nil)
        study.save(GapModel.restoredKey, true)
        return (account, question.id)
    }

    @Test func aRestoreWaitsForTheLessons() async throws {
        let (account, missed) = try await restored(), count = sent.count
        let (study, models, gaps) = try launch(account, cards: true)
        // Before the lessons are there, nothing is decided.
        #expect(models.guided.lessons.isEmpty && study.load(GapModel.restoredKey) == true && gaps.open == nil)
        await gaps.load()
        let open = try #require(gaps.open)
        #expect(open.place.sharing == .restored && open.material.missed.contains { $0.id == missed } && open.material.missed.count == 5)
        #expect(study.load(GapModel.restoredKey) as Bool? == nil && sent.count == count)
        // And it is still complete after a relaunch.
        let again = try #require(try launch(account, cards: true).gaps.open)
        #expect(again.place == open.place)
    }

    /// Without free storage the old place can stay on the iPad. Its agreement must not come back with it.
    @Test(arguments: ["gaps.open", "gaps.restored"]) func aRestoreThatCannotBeSavedIsTriedAgain(_ key: String) async throws {
        let (account, _) = try await restored(), count = sent.count
        for action in ["INSERT", "UPDATE", "DELETE"] {
            try edit("CREATE TRIGGER full_\(action) BEFORE \(action) ON settings WHEN \(action == "DELETE" ? "OLD" : "NEW").key = '\(key)' BEGIN SELECT RAISE(ABORT, 'full'); END")
        }
        let first = try launch(account, cards: true)
        await first.gaps.load()
        #expect(first.study.saveFailed && first.study.load(GapModel.restoredKey) == true)
        #expect(first.gaps.open?.place.sharing == .restored)
        for action in ["INSERT", "UPDATE", "DELETE"] { try edit("DROP TRIGGER full_\(action)") }

        let (study, _, gaps) = try launch(account, cards: true)
        await gaps.load()
        let open = try #require(gaps.open)
        open.opened(); open.answer("I guessed"); open.tryAgain()
        await open.task?.value
        #expect(open.place.sharing == .restored && sent.count == count && study.load(GapModel.restoredKey) as Bool? == nil)
    }

    /// What she missed can't be found while the answers can't be read, which is not the same as nothing missed.
    @Test(arguments: ["fact_reviews", "mistake_entries"]) func aRestoreWaitsUntilEverythingCanBeRead(_ table: String) async throws {
        let (account, missed) = try await restored(), count = sent.count
        try edit("ALTER TABLE \(table) RENAME TO away")
        let (study, _, gaps) = try launch(account, cards: true)
        await gaps.load()
        #expect(gaps.open == nil && !gaps.isReady && study.load(GapModel.restoredKey) == true)
        #expect((study.load(GapSession.key) as GapSession.Place?)?.material.missed.count == 5)
        try edit("ALTER TABLE away RENAME TO \(table)")
        await gaps.load()
        let open = try #require(gaps.open)
        #expect(open.place.sharing == .restored && open.material.missed.contains { $0.id == missed } && open.material.missed.count == 5)
        #expect(gaps.isReady && study.load(GapModel.restoredKey) as Bool? == nil && sent.count == count)
    }

    /// The same for one that is open when it happens: what she agreed to doesn't shrink.
    @Test func aSessionKeepsItsCardsWhileTheyCannotBeRead() async throws {
        let account = await signedIn(), (study, models, _) = try launch(account, cards: true)
        try miss(models)
        try study.store.append(FactReview(id: "r", cardID: "1a.class_hydrolase", response: .typed("no", isRight: false), moment: clock.now))
        clock.advance(minutes: 5)
        let gaps = try launch(account, cards: true).gaps
        await gaps.load()
        let place = try await start(gaps).place, count = sent.count
        #expect(place.material.missed.contains { $0.id == "1a.class_hydrolase" })
        try edit("ALTER TABLE fact_reviews RENAME TO away")
        let (_, _, again) = try launch(account, cards: true)
        await again.load()
        let open = try #require(again.open)
        open.opened()
        open.answer("I guessed")
        await open.task?.value
        #expect(sent.count == count && open.material == place.material && open.place.sharing == nil)
        try edit("ALTER TABLE away RENAME TO fact_reviews")
        open.tryAgain()
        await open.task?.value
        #expect(sent.count == count + 1 && open.place.guess != nil)
    }

    // MARK: Seen first, then shown

    /// The page shows only "Try again", so no key may act on the guess, the replies or the next item behind it.
    @Test func noKeyActsOnWhatIsHeldBack() async throws {
        let account = await signedIn(), (_, models, gaps) = try launch(account)
        try miss(models)
        let first = try await start(gaps)
        func heldBack(_ check: (GapSession) async -> Void) async throws {
            clock.advance(days: 1)
            let again = try launch(account), session = try #require(again.gaps.open), count = sent.count
            try await whileFull {
                session.opened()
                let isHeldBack = session.isHeldBack, keys = session.stepKeys(canReach: true).map(\.title)
                #expect(isHeldBack && keys.isEmpty)
                await check(session)
                await session.task?.value
                let isAsking = session.place.pending != nil, now = sent.count
                #expect(now == count && !isAsking)
            }
            session.opened()
            await session.task?.value
            let isCovered = session.isCovered, keys = session.stepKeys(canReach: true).map(\.title), now = sent.count
            #expect(!isCovered && !keys.isEmpty && now == count)
        }
        try await heldBack { $0.answer("I guessed") }
        first.answer("I guessed")
        await first.task?.value
        let guess = first.place.guess
        #expect(guess != nil)
        try await heldBack { $0.confirmGuess() }
        first.goOverAlone()
        try await heldBack { _ in }
    }

    /// Left open overnight with no storage, it can't stay on screen either.
    @Test func whatCouldNotBeRecordedOvernightIsTakenOffTheScreen() async throws {
        let account = await signedIn(), (study, models, gaps) = try launch(account)
        try miss(models)
        let session = try await start(gaps), ids = session.material.missed.map(\.id)
        func state() -> (isHeldBack: Bool, seen: [String]) { (session.isHeldBack, ids.filter { study.discussed.last($0)?.localDay == clock.now.localDay }) }
        clock.advance(days: 1)
        try await whileFull {
            session.showedAnswers()
            let full = state()
            #expect(full.isHeldBack && full.seen.isEmpty)
        }
        // Nothing is on screen until she tries again.
        session.showedAnswers()
        let later = state()
        #expect(later.isHeldBack && later.seen.isEmpty)
        session.opened()
        let tried = state()
        #expect(!tried.isHeldBack && tried.seen == ids)
    }

    @Test func nothingIsShownThatCouldNotBeRecorded() async throws {
        let account = await signedIn(), (_, models, gaps) = try launch(account)
        try miss(models)
        _ = try await start(gaps)
        clock.advance(days: 1)
        let (study, _, again) = try launch(account), session = try #require(again.open), ids = session.material.missed.map(\.id)
        func seen() -> [String] { ids.filter { study.discussed.last($0)?.localDay == clock.now.localDay } }
        try await whileFull {
            session.opened()
            #expect(study.saveFailed && session.isHeldBack && seen().isEmpty)
            session.goOverAlone()
            #expect(session.place.way == .tutor && session.place.step == .mixUp)
        }
        session.opened()
        #expect(!session.isHeldBack && seen() == ids)

        session.goOverAlone()
        #expect(session.place.step == .review && !session.isHeldBack)
        clock.advance(days: 1)
        session.opened()
        #expect(seen() == [ids[0]])
        try await whileFull {
            session.nextItem()
            #expect(session.place.item == 0 && seen() == [ids[0]])
        }
        session.nextItem()
        #expect(session.place.item == 1 && seen() == [ids[0], ids[1]])
    }

    @Test func goingOverItAloneStartsOnlyOnceItIsRecorded() async throws {
        let account = await signedIn(), (study, models, gaps) = try launch(account)
        try miss(models)
        let material = try #require(gaps.material("enzymes"))
        try await whileFull { #expect(!gaps.start(material, .alone) && gaps.open == nil) }
        #expect(gaps.start(material, .alone) && study.discussed.last(material.missed[0].id) != nil && study.discussed.last(material.missed[1].id) == nil)
    }

    // MARK: See exactly what's sent

    @Test func whatIsSentIsShownOnlyOnceItIsHeldBack() async throws {
        let account = await signedIn(), (study, models, gaps) = try launch(account)
        try miss(models)
        clock.advance(days: 1)
        let material = try #require(gaps.material("enzymes")), ids = material.missed.map(\.id)
        #expect(ids.allSatisfy { study.discussed.last($0) == nil })
        // One of them is open in a study session, so its answer stays hidden.
        models.practice.startReview()
        #expect(ids.contains(try #require(models.practice.question).id))
        #expect(gaps.shown(material) == nil && ids.allSatisfy { study.discussed.last($0) == nil })
        models.practice.finish()
        models.practice.closeReport()
        // If it can't be saved, nothing is shown.
        for action in ["INSERT", "UPDATE"] { try edit("CREATE TRIGGER full_\(action) BEFORE \(action) ON settings BEGIN SELECT RAISE(ABORT, 'full'); END") }
        #expect(gaps.shown(material) == nil && study.saveFailed)
        for action in ["INSERT", "UPDATE"] { try edit("DROP TRIGGER full_\(action)") }
        let shown = try #require(gaps.shown(material))
        #expect(shown.material == material && shown.request == gaps.firstRequest(material))
        #expect(ids.allSatisfy { study.discussed.last($0)?.localDay == clock.now.localDay } && models.practice.bank.reviews(at: clock.now).filter { ids.contains($0.question.id) }.allSatisfy { !$0.isDue })
        #expect(sent.isEmpty)
    }
}

/// Holds requests until it opens.
@MainActor private final class ConsentGate {
    private var isOpen = false
    private var waiting: [CheckedContinuation<Void, Never>] = []
    var isHolding: Bool { !waiting.isEmpty }

    func pass() async { if !isOpen { await withCheckedContinuation { waiting.append($0) } } }
    func open() {
        isOpen = true
        waiting.forEach { $0.resume() }
        waiting = []
    }
}
