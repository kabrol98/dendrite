import DendriteCore
import DendriteStoreSQLite
import Foundation
import SQLite3
import Testing
@testable import Dendrite

@MainActor final class GapConsentKeyTests {
    let clock = StudyClock()
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    private let harness = Harness()

    init() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: folder) }

    private var path: String { folder.appending(path: "live.sqlite").path(percentEncoded: false) }
    private var sent: [String] { harness.requests("/responses").map { String(decoding: $0.httpBody ?? Data(), as: UTF8.self) } }

    private func launch(_ account: AppModel) throws -> (study: StudyModel, models: ScreenModels, gaps: GapModel) {
        let study = try StudyModel(
            store: SQLiteStudyStore(path: path), deck: StudyModel.bundledDeck(), starter: .demo(), now: { [clock] in clock.now })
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

    private func whileFull(_ work: () async throws -> Void) async throws {
        for action in ["INSERT", "UPDATE", "DELETE"] { try edit("CREATE TRIGGER full_\(action) BEFORE \(action) ON settings BEGIN SELECT RAISE(ABORT, 'full'); END") }
        try await work()
        for action in ["INSERT", "UPDATE", "DELETE"] { try edit("DROP TRIGGER full_\(action)") }
    }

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
}
