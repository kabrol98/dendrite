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

    // MARK: The app itself

    /// The real root view starts batches by itself.
    @Test func openingAndFinishingASessionStartABatch() async throws {
        let s = try await launch()
        try use(s)
        s.study.topUps.save { $0.isOn = true }
        let account = harness.app(), models = ScreenModels(study: s.study, account: account)
        models.tour.finish()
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
