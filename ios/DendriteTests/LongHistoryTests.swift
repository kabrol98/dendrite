import DendriteCore
import DendriteStoreSQLite
import Foundation
import SQLite3
import SwiftUI
import Testing
import UIKit
@testable import Dendrite

/// How long opening the app and Today take as the history grows, with a mix like a real one. Runs only when asked: `ios/measure.sh`.
@MainActor @Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["MEASURE"] != nil)) final class LongHistoryTests {
    private let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    private let clock = StudyClock()
    private static let starter: StarterBank = { var bank = try! StarterBank.bundled(); bank.addShippedPassages(); return bank }()
    private static let facts = CardLibrary.bundled(starter.syllabus)
    init() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: folder) }

    private struct Dice: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 { state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407; return state ^ (state >> 29) }
    }

    private func study(_ path: String) throws -> StudyModel {
        let syllabus = Self.starter.syllabus
        return try StudyModel(
            store: SQLiteStudyStore(path: path), deck: StudyModel.bundledDeck(), groups: StudyModel.bundledGroups(), starter: Self.starter, factCards: Self.facts,
            equations: StudyModel.bundledEquations(syllabus), pathways: StudyModel.bundledPathways(syllabus), now: { [clock] in clock.now })
    }

    /// `count` entries over the last 90 days: of 100, 42 fact cards, 19 questions, 14 structure cards, 8 lesson steps, 4 logged lessons, 5 drills,
    /// 5 passage questions and 3 tutor messages.
    private func fill(_ path: String, _ count: Int) throws {
        let study = try study(path), skills = Dictionary(uniqueKeysWithValues: try study.store.snapshot().cards.map { ($0.id, $0.skill) }), cards = study.cards.all, topics = Self.starter.syllabus.topics
        var curriculum = study.curriculum
        for topic in topics where !curriculum.topics.contains(where: { $0.id == topic.id }) { curriculum.topics.append(Topic(id: topic.id, aliases: [topic.name + " "])) }
        try study.store.saveCurriculum(curriculum)
        let lessons = GuidedLessonShelf.bundled(try #require(Self.facts)).flatMap { lesson in lesson.questions.map { (lesson.topicID, $0.id) } }
        let facts = cards.filter { $0.fact != nil }, structures = cards.filter(\.isStructure), drills = cards.filter(\.isDrill)
        let singles = Self.starter.questions, passages = Self.starter.passages
        var dice = Dice(state: 7), observations: [StudyObservation] = [], sql = "BEGIN;", made = [Int](repeating: 0, count: 8), sessions = Set<String>()
        // So that cards come back, as they do in the reviews.
        func pick<T>(_ all: [T], _ part: Double) -> T { all[min(all.count - 1, Int(Double.random(in: 0..<1, using: &dice) * max(20, Double(all.count) * part)))] }
        for index in 0..<count {
            let part = Double(index) / Double(count), when = clock.date.addingTimeInterval((part - 1) * 90 * 86_400 - 3600), moment = StudyMoment(when, in: clock.zone)
            let at = "\(moment.millisecondsSince1970), '\(moment.timeZoneID)', '\(moment.localDay)'", isRight = Double.random(in: 0..<1, using: &dice) < 0.75
            let kind = ProcessInfo.processInfo.environment["LESSONS"] != nil ? 3 + index % 2 : [42, 61, 75, 83, 87, 92, 97, 100].firstIndex { index * 37 % 100 < $0 }!
            defer { made[kind] += 1 }
            func answer(_ content: SessionQuestion) -> String { isRight ? content.keyID : content.options.first { $0.id != content.keyID }!.id }
            func fact(_ card: RecallCard) {
                let values = card.isTyped ? "'typed', 'an answer', \(isRight ? 1 : 0), NULL" : "'rated', NULL, NULL, '\(isRight ? "matched" : "missed")'"
                sql += "INSERT INTO fact_reviews (id, card_id, kind, answer, is_correct, grade, reviewed_ms, reviewed_zone, reviewed_day) VALUES ('f\(index)', '\(card.id)', \(values), \(at));"
            }
            func attempt(_ topicID: String, _ attempt: DendriteCore.Attempt) {
                observations.append(StudyObservation(id: "o\(index)", topicID: topicID, source: .practice, occurred: moment, body: .attempt(attempt)))
            }
            switch kind {
            case 0: fact(pick(facts, part))
            case 1:
                let question = singles[made[1] % singles.count], session = "s\(made[1] / 10)"
                if sessions.insert(session).inserted { sql += "INSERT INTO bank_sessions VALUES ('\(session)', '\(question.topicID)', 15, 0, 600000, \(at), \(at));" }
                sql += "INSERT INTO bank_uses (session_id, question_id, was_hinted, option_id, used_ms, used_zone, used_day) VALUES ('\(session)', '\(question.id)', 0, '\(answer(question.content))', \(at));"
            case 2:
                let card = pick(structures, part)
                if card.isTyped, let skill = skills[card.id] {
                    attempt(card.topicID, Attempt(itemID: card.id, cardID: card.id, skill: skill, format: "typed", response: .answered(optionID: "typed", isCorrect: isRight, assistance: .none)))
                } else {
                    observations.append(StudyObservation(id: "o\(index)", topicID: card.topicID, source: .practice, occurred: moment, body: .drawingSelfGrade(itemID: card.id, grade: isRight ? .matched : .missed)))
                }
            case 3:
                let (topicID, id) = lessons[made[3] % lessons.count]
                attempt(topicID, Attempt(itemID: id, skill: "guided_step", format: "choice", response: .answered(optionID: "a", isCorrect: isRight, assistance: .none)))
            case 4: observations.append(StudyObservation(id: "o\(index)", topicID: topics[made[4] * 7 % topics.count].id, source: .studentLog, occurred: moment, body: .exposure))
            case 5: fact(drills[made[5] * 11 % drills.count])
            case 6:
                let passage = passages[made[6] / 5 % passages.count], question = passage.questions[made[6] % 5 % passage.questions.count], session = "p\(made[6] / 5)"
                if sessions.insert(session).inserted { sql += "INSERT INTO passage_sessions VALUES ('\(session)', 'practice', '\(passage.section)', NULL, 0, \(at), \(at));" }
                sql += "INSERT OR IGNORE INTO passage_uses (session_id, passage_id, question_id, was_hinted, option_id, used_ms, used_zone, used_day) VALUES ('\(session)', NULL, '\(question.id)', 0, '\(answer(question.content))', \(at));"
            default:
                sql += "INSERT INTO messages (id, conversation_id, role, text, status, sent_ms, sent_zone, sent_day) VALUES ('m\(index)', 'topic.enzymes', '\(made[7] % 2 == 0 ? "student" : "tutor")', '\(String(repeating: "Some words about enzymes. ", count: 12))', 'complete', \(at));"
            }
        }
        try study.store.append(observations)
        study.setExamDay(clock.now.localDay.adding(days: 80))
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        try #require(sqlite3_open(path, &db) == SQLITE_OK && sqlite3_exec(db, sql + "COMMIT;", nil, nil, nil) == SQLITE_OK, "\(String(cString: sqlite3_errmsg(db)))")
    }

    /// Of the main thread alone, so other work on the Mac hardly matters.
    private var cpu: Double { Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)) / 1_000_000 }

    @Test(arguments: (ProcessInfo.processInfo.environment["SIZES"] ?? "1000 5000").split(separator: " ").compactMap { Int($0) })
    func launchAndToday(_ count: Int) async throws {
        let path = folder.appending(path: "study.sqlite").path(percentEncoded: false)
        try fill(path, count)
        var opened: [Double] = [], shown: [Double] = [], settled: [Double] = [], today: [Double] = [], todayAll: [Double] = []
        for round in 0..<3 {
            var start = cpu
            let study = try study(path)
            opened.append(cpu - start)
            start = cpu
            let account = Harness().app(), models = ScreenModels(study: study, account: account), navigation = Navigation()
            models.tour.finish()
            let window = UIWindow(windowScene: try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first))
            window.rootViewController = UIHostingController(rootView: RootView(study: study, account: account, navigation: navigation, models: models))
            window.makeKeyAndVisible()
            window.layoutIfNeeded()
            shown.append(cpu - start)
            try await Task.sleep(for: .seconds(3))
            settled.append(cpu - start)
            if round == 2 {
                for _ in 0..<5 {
                    navigation.destination = .tutor
                    try await Task.sleep(for: .milliseconds(900))
                    start = cpu
                    navigation.destination = .today
                    window.layoutIfNeeded()
                    today.append(cpu - start)
                    try await Task.sleep(for: .milliseconds(900))
                    todayAll.append(cpu - start)
                }
                let share = ProgressShare(study: study, sessions: models.practice, plan: models.plan, exams: models.exams, folder: folder)
                await share.load()
                // The same before and after a change, with `SWIFT_DETERMINISTIC_HASHING`.
                let results = "\(share.progress?.text ?? "")\n\(models.strengths.strengths?.standings as Any)\n\(models.plan.today(isStarted: false))\n\(models.plan.reviewDays.sorted { $0.key < $1.key })\n\(models.plan.offer as Any)\n\(models.week.plan as Any)\n\(study.history.entries)\n\(study.schedule?.pending as Any)"
                if let file = ProcessInfo.processInfo.environment["RESULTS"] { try results.write(toFile: "\(file)-\(count).txt", atomically: true, encoding: .utf8) }
                print("MEASURED \(count) results of \(results.utf8.count) bytes, \(study.history.entries.count) observations")
            }
            window.isHidden = true
            window.rootViewController = nil
        }
        func middle(_ values: [Double]) -> Int { Int(values.sorted()[values.count / 2]) }
        print("MEASURED \(count) entries: launch \(middle(opened)) ms to read, \(middle(shown)) ms to the first page, \(middle(settled)) ms with all that follows; Today \(middle(today)) ms, \(middle(todayAll)) ms with all that follows")
    }
}
