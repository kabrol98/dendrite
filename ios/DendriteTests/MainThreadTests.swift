import DendriteCore
import DendriteStoreSQLite
import Foundation
import SQLite3
import SwiftUI
import Testing
import UIKit
@testable import Dendrite

/// How long the main thread works after one answer, with years of answers. It takes a minute and its numbers mean something only in
/// a release build, so it runs only when asked: `ios/measure.sh`.
@MainActor @Suite(.enabled(if: ProcessInfo.processInfo.environment["MEASURE"] != nil)) final class MainThreadTests {
    private let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    init() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: folder) }

    /// 20,000 answers: 10,000 in 1,000 study sessions, about 1,470 in 300 passages, 3,540 in 60 timed sections, and the rest to cards. A third of the
    /// passages and a quarter of the questions stay new.
    private func fill(_ path: String, _ starter: StarterBank, _ cards: [String]) throws {
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        try #require(sqlite3_open(path, &db) == SQLITE_OK)
        var sql = "BEGIN;", made = 0, dice = Dice(state: 7)
        let start = Date.now.addingTimeInterval(-400 * 86_400), zone = TimeZone.current
        func moment(_ part: Double) -> String {
            let moment = StudyMoment(start.addingTimeInterval(part * 399 * 86_400), in: zone)
            return "\(moment.millisecondsSince1970), '\(zone.identifier)', '\(moment.localDay)'"
        }
        func option(_ key: String) -> String { Double.random(in: 0..<1, using: &dice) < 0.7 ? key : ["a", "b", "c", "d"].randomElement(using: &dice)! }
        let singles = starter.questions.enumerated().filter { $0.offset % 4 != 0 }.map(\.element)
        for session in 0..<1000 {
            let at = moment(Double(session) / 1000)
            sql += "INSERT INTO bank_sessions VALUES ('s\(session)', '\(singles[session % singles.count].topicID)', 15, 0, 600000, \(at), \(at));"
            for question in singles.shuffled(using: &dice).prefix(10) {
                sql += "INSERT INTO bank_uses (session_id, question_id, was_hinted, option_id, used_ms, used_zone, used_day) VALUES ('s\(session)', '\(question.id)', 0, '\(option(question.content.keyID))', \(at));"
                made += 1
            }
        }
        let passages = starter.passages.enumerated().filter { $0.offset % 3 != 0 }.map(\.element)
        func use(_ session: String, _ id: String, _ key: String, _ at: String) {
            sql += "INSERT INTO passage_uses (session_id, passage_id, question_id, was_hinted, option_id, used_ms, used_zone, used_day) VALUES ('\(session)', NULL, '\(id)', 0, '\(option(key))', \(at));"
            made += 1
        }
        for index in 0..<300 {
            let at = moment(Double(index) / 300), passage = passages[index % passages.count]
            sql += "INSERT INTO passage_sessions VALUES ('p\(index)', 'practice', '\(passage.section)', NULL, 0, \(at), \(at));"
            for question in passage.questions { use("p\(index)", question.id, question.content.keyID, at) }
        }
        for index in 0..<60 {
            let at = moment(Double(index) / 60), inside = (0..<10).flatMap { passages[(index * 10 + $0) % passages.count].questions }
            sql += "INSERT INTO passage_sessions VALUES ('t\(index)', 'timed', 'BB', 5700000, 5000000, \(at), \(at));"
            for question in inside { use("t\(index)", question.id, question.content.keyID, at) }
            for question in singles.shuffled(using: &dice).prefix(59 - inside.count) { use("t\(index)", question.id, question.content.keyID, at) }
            for question in inside { sql += "INSERT INTO passage_marks VALUES ('t\(index)', '\(question.id)', 60000, 0, NULL);" }
        }
        let left = 20_000 - made
        for index in 0..<left {
            sql += "INSERT INTO fact_reviews (id, card_id, kind, answer, is_correct, reviewed_ms, reviewed_zone, reviewed_day) VALUES ('f\(index)', '\(cards[index % cards.count])', 'typed', 'x', \(index % 4 == 0 ? 0 : 1), \(moment(Double(index) / Double(left))));"
        }
        try #require(sqlite3_exec(db, sql + "COMMIT;", nil, nil, nil) == SQLITE_OK, "\(String(cString: sqlite3_errmsg(db)))")
    }

    private struct Dice: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 { state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407; return state ^ (state >> 29) }
    }

    /// Of the main thread alone, so other work on the Mac hardly matters.
    private var cpu: Double { Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)) / 1_000_000 }

    /// What `action` takes by itself, and with everything the screens do because of it.
    private func time(_ name: String, _ times: Int = 7, before: () throws -> Void = {}, _ action: () throws -> Void) async throws {
        var calls: [Double] = [], all: [Double] = []
        for _ in 0..<times {
            try before()
            try await Task.sleep(for: .milliseconds(900))
            let start = cpu
            try action()
            calls.append(cpu - start)
            try await Task.sleep(for: .milliseconds(700))
            all.append(cpu - start)
        }
        func middle(_ values: [Double]) -> String { String(format: "%.0f", values.sorted()[values.count / 2]) }
        print("MEASURED \(name): \(middle(calls)) ms in the call, \(middle(all)) ms with the screen, longest \(String(format: "%.0f", all.max()!)) ms")
    }

    @Test func oneAnswer() async throws {
        let path = folder.appending(path: "study.sqlite").path(percentEncoded: false)
        var starter = try StarterBank.bundled()
        starter.addShippedPassages()
        let facts = CardLibrary.bundled(starter.syllabus)
        func study() throws -> StudyModel {
            try StudyModel(
                store: SQLiteStudyStore(path: path), deck: StudyModel.bundledDeck(), groups: StudyModel.bundledGroups(), starter: starter, factCards: facts,
                equations: StudyModel.bundledEquations(starter.syllabus), pathways: StudyModel.bundledPathways(starter.syllabus))
        }
        try fill(path, starter, try study().cards.all.filter { $0.fact != nil || $0.isDrill }.map(\.id))

        var start = cpu
        let study = try study(), account = Harness().app(), models = ScreenModels(study: study, account: account), navigation = Navigation()
        study.setExamDay(study.now().localDay.adding(days: 80))
        models.tour.finish()
        let window = UIWindow(windowScene: try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first))
        window.rootViewController = UIHostingController(rootView: RootView(study: study, account: account, navigation: navigation, models: models))
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        try await Task.sleep(for: .seconds(6))
        print("MEASURED launch: \(Int(cpu - start)) ms")
        #expect(models.practice.bank.record.uses.count > 14_000 && !models.practice.isUnreadable)
        start = cpu
        try await Task.sleep(for: .milliseconds(700))
        print("MEASURED nothing: \(Int(cpu - start)) ms")

        try await time("open Today", before: { navigation.destination = .tutor }) { navigation.destination = .today }

        func wrong(_ content: SessionQuestion) -> String { content.options.first { $0.id != content.keyID }!.id }
        let passages = models.passages, practice = models.practice, timed = models.timed
        try await time("answer in a passage", before: {
            if navigation.screen != .passage { navigation.openPassages() }
            if passages.screen == .results { passages.closeResults() }
            if passages.screen == .choosing { passages.start() } else { passages.next() }
            if passages.screen == .results { passages.closeResults(); passages.start() }
            passages.pick(wrong(try #require(passages.question).content))
        }) { passages.check() }

        let standings = practice.bank.standings(at: practice.now)
        practice.start(try #require(standings.max { ($0.value.unused + $0.value.due, $0.key) < ($1.value.unused + $1.value.due, $1.key) }).key, .freestyle)
        try await time("answer in a study session", before: {
            if navigation.screen != .practice { navigation.openPractice() }
            practice.next()
            practice.acceptReview()
            practice.pick(wrong(try #require(practice.question).content))
        }) { practice.check() }
        practice.finish()
        practice.closeReport()

        let drills = study.cards.all.filter { $0.id.hasSuffix(".solve") }
        models.session.start(topicID: drills[0].topicID, cards: drills)
        try await time("answer in a drill", before: {
            if navigation.screen != .session { navigation.openSession(drills[0].topicID) }
            models.session.next()
            models.session.text = "123456"
        }) { models.session.check() }

        timed.appeared()
        timed.start()
        try #require(timed.screen == .running)
        try await time("answer in a timed section", before: { timed.neighbor(1).map(timed.go) }) { timed.pick(wrong(timed.item!.content)) }
        try await time("end a timed section", 1) { timed.end() }
        try await time("go over one answer", 5) { timed.review(timed.items.first { $0.id != timed.reviewed?.id }) }
    }
}
