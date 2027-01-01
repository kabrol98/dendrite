import DendriteCore
import Foundation
import GRDB
import Testing
@testable import DendriteStoreSQLite

/// A database path in its own directory, removed afterwards.
final class TemporaryDatabase {
    let directory = FileManager.default.temporaryDirectory.appending(path: "dendrite-\(UUID().uuidString)")
    var path: String { directory.appending(path: "study.sqlite").path(percentEncoded: false) }

    init() throws { try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: directory) }

    /// Whether any file, including journals, contains the text.
    func contains(_ text: String) throws -> Bool {
        try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .contains { try Data(contentsOf: $0).range(of: Data(text.utf8)) != nil }
    }
}

let everyKind: [StudyObservation] = [
    StudyObservation(
        id: "e", topicID: "translation", source: .progressImport, occurred: noon(1), recorded: noon(2),
        body: .exposure),
    attempt("a", card: "f", wrong, moment("2026-12-02T03:30:00.123Z", in: tokyo), confidence: .high),
    attempt("h", hinted, noon(2)),
    attempt("s", .skipped, noon(2, 1)),
    attempt("v", .revealed, noon(2, 2)),
    StudyObservation(
        id: "d", topicID: "amino_acids", source: .practice, occurred: noon(3),
        body: .drawingSelfGrade(itemID: "asp", grade: .partial)),
    attempt("c", card: "f", right, moment("2026-12-02T03:30:00.123Z", in: tokyo), corrects: "a"),
    StudyObservation(
        id: "x", topicID: "translation", source: .studentLog, occurred: noon(4), body: .retraction,
        corrects: "e"),
]

func seed(_ store: some StudyStore) throws {
    try store.saveCurriculum(sampleCurriculum)
    try store.saveCards(sampleCards)
}

/// Both stores must follow the same rules.
@Suite struct StoreContractTests {
    enum Kind: CaseIterable { case memory, sqlite }

    func withStore(_ kind: Kind, _ body: (any StudyStore) throws -> Void) throws {
        let file = try TemporaryDatabase()
        let store: any StudyStore = switch kind {
        case .memory: InMemoryStudyStore()
        case .sqlite: try SQLiteStudyStore(path: file.path)
        }
        try seed(store)
        try body(store)
    }

    @Test(arguments: Kind.allCases) func roundTripsEverything(_ kind: Kind) throws {
        try withStore(kind) { store in
            try store.append(everyKind)
            #expect(try store.snapshot() == StudySnapshot(
                curriculum: sampleCurriculum, cards: sampleCards, observations: everyKind))
        }
    }

    @Test(arguments: Kind.allCases) func failedWritesChangeNothing(_ kind: Kind) throws {
        try withStore(kind) { store in
            try store.append([exposure("first", "translation", noon(1))])
            let before = try store.snapshot()
            let good = exposure("good", "translation", noon(2))
            let failures: [(StudyObservation, StudyStoreError)] = [
                (exposure("first", "translation", noon(2)), .duplicateID("first")),
                (exposure("bad", "nowhere", noon(2)), .unknownTopic("nowhere")),
                (attempt("bad", card: "none", right, noon(2)), .unknownCard("none")),
                (attempt("bad", right, noon(2), corrects: "none"), .unknownObservation("none")),
                (StudyObservation(
                    id: "bad", topicID: "translation", source: .studentLog, occurred: noon(2),
                    body: .retraction), .retractionWithoutTarget("bad")),
            ]
            for (bad, error) in failures {
                #expect(throws: error) { try store.append([good, bad]) }
                #expect(try store.snapshot() == before)
            }
            var card = sampleCards[0]
            card.id = "bad"
            card.topicID = "nowhere"
            #expect(throws: StudyStoreError.unknownTopic("nowhere")) {
                try store.saveCards([ReviewCard(id: "new", topicID: "translation", direction: .forward, skill: "s"), card])
            }
            #expect(throws: StudyStoreError.unknownObservation("none")) { try store.deleteObservation(id: "none") }
            #expect(try store.snapshot() == before)
        }
    }

    @Test(arguments: Kind.allCases) func answersAreSavedWithTheirSettingOrNotAtAll(_ kind: Kind) throws {
        try withStore(kind) { store in
            try store.append([exposure("a", "translation", noon(1))], with: ("place", Data("1".utf8)))
            #expect(try store.setting("place") == Data("1".utf8) && store.snapshot().observations.count == 1)
            #expect(throws: StudyStoreError.duplicateID("a")) {
                try store.append([exposure("b", "translation", noon(2)), exposure("a", "translation", noon(2))], with: ("place", Data("2".utf8)))
            }
            #expect(try store.setting("place") == Data("1".utf8) && store.snapshot().observations.count == 1)
            try store.append([exposure("b", "translation", noon(2))], with: ("place", nil))
            #expect(try store.setting("place") == nil && store.snapshot().observations.count == 2)
        }
    }

    @Test(arguments: Kind.allCases) func topicMappingsAreEditableButKeepHistory(_ kind: Kind) throws {
        try withStore(kind) { store in
            try store.append([exposure("e", "translation", noon(1))])
            var edited = sampleCurriculum
            edited.topics.removeAll { $0.id == "transcription" }
            edited.topics.reverse()
            edited.edges = [TopicEdge(from: "translation", predicate: "is_part_of", to: "gene_regulation")]
            try store.saveCurriculum(edited)
            #expect(try store.snapshot().curriculum == edited)

            var broken = edited
            broken.topics.removeAll { $0.id == "translation" }
            broken.edges = []
            #expect(throws: StudyStoreError.topicInUse("translation")) { try store.saveCurriculum(broken) }
            broken = edited
            broken.edges.append(TopicEdge(from: "translation", predicate: "uses", to: "nowhere"))
            #expect(throws: StudyStoreError.unknownTopic("nowhere")) { try store.saveCurriculum(broken) }
            broken = edited
            broken.edges += edited.edges
            #expect(throws: StudyStoreError.self) { try store.saveCurriculum(broken) }
            #expect(try store.snapshot().curriculum == edited)
        }
    }

    @Test(arguments: Kind.allCases) func deletingAnyLinkRemovesTheWholeCorrectionChain(_ kind: Kind) throws {
        for link in ["1", "2", "3", "4"] {
            try withStore(kind) { store in
                try store.append([
                    attempt("keep", item: "other", right, noon(1)),
                    attempt("1", wrong, noon(1)),
                    attempt("2", right, noon(1), corrects: "1"),
                    attempt("3", hinted, noon(1), corrects: "2"),
                    attempt("4", wrong, noon(1), corrects: "1"),
                ])
                try store.deleteObservation(id: link)
                #expect(try store.snapshot().observations.map(\.id) == ["keep"])
            }
        }
    }

    @Test(arguments: Kind.allCases) func deleteAllLeavesAReusableStore(_ kind: Kind) throws {
        try withStore(kind) { store in
            try store.append(everyKind)
            try store.saveSetting("exam", Data("2027-03-19".utf8))
            try store.saveMessages([ChatMessage(id: "m", conversationID: "c", role: .student, text: "hi", sent: noon(1))])
            try store.deleteAll()
            #expect(try store.snapshot() == StudySnapshot())
            #expect(try store.setting("exam") == nil && store.messages(in: "c").isEmpty)
            try seed(store)
            try store.append(everyKind)
        }
    }

    @Test(arguments: Kind.allCases) func settingsAndMessagesRoundTrip(_ kind: Kind) throws {
        try withStore(kind) { store in
            try store.saveSetting("a", Data("1".utf8))
            try store.saveSetting("a", Data("2".utf8))
            #expect(try store.setting("a") == Data("2".utf8))
            try store.saveSetting("a", nil)
            #expect(try store.setting("a") == nil)

            var answer = ChatMessage(
                id: "2", conversationID: "c", role: .tutor, text: "Tra", status: .incomplete, sent: noon(1, 1))
            let question = ChatMessage(id: "1", conversationID: "c", role: .student, text: "Why?", sent: noon(1))
            let other = ChatMessage(id: "3", conversationID: "d", role: .student, text: "Else", sent: noon(1))
            try store.saveMessages([question, answer, other])
            answer.text = "Translation."
            answer.status = .complete
            try store.saveMessages([answer])
            #expect(try store.messages(in: "c") == [question, answer])
            try store.deleteMessages(in: "other")
            #expect(try store.messages(in: "c").count == 2)
            try store.deleteMessages(in: "c")
            #expect(try store.messages(in: "c").isEmpty)
        }
    }
}

@Suite struct SQLiteTests {
    @Test func historyAndPendingReviewsSurviveReopening() throws {
        let file = try TemporaryDatabase()
        let before: StudySnapshot
        do {
            let store = try SQLiteStudyStore(path: file.path)
            try seed(store)
            try store.append([
                attempt("miss", card: "f", wrong, noon(1)), attempt("other", card: "x", right, noon(1, 1)),
            ])
            before = try store.snapshot()
        }
        let reopened = try SQLiteStudyStore(path: file.path).snapshot()
        #expect(reopened == before)
        let pending = ReviewQueue(history: StudyHistory(reopened.observations)).pending
        #expect(pending.map(\.cardID) == ["f", "x"])
        #expect(pending.map(\.followsMiss) == [true, false])
        #expect(pending.first?.cardsUntilRetry == 2)
        #expect(pending.first?.dueDay == noon(2).localDay)
    }

    @Test func migratesV1WithoutLosingAttempts() throws {
        let file = try TemporaryDatabase()
        do {
            let old = try DatabaseQueue(path: file.path)
            try Schema.migrator.migrate(old, upTo: Schema.v1)
            try old.write { db in
                #expect(try !db.tableExists("review_cards"))
                try db.execute(sql: """
                    INSERT INTO topics VALUES ('amino_acids', 0, '["AAs"]', '[]');
                    INSERT INTO study_events (id, topic_id, source, kind, occurred_ms, occurred_zone,
                        occurred_day, recorded_ms, recorded_zone, recorded_day)
                    VALUES ('old', 'amino_acids', 'practice', 'attempt', 1796144400000, 'America/New_York',
                        '2026-12-01', 1796144400000, 'America/New_York', '2026-12-01');
                    INSERT INTO attempts (event_id, item_id, skill, format, response, option_id, is_correct,
                        assistance) VALUES ('old', 'q', 'recall', 'choice', 'answered', 'no', 0, 'none');
                    """)
            }
        }
        let store = try SQLiteStudyStore(path: file.path)
        #expect(try store.snapshot().observations == [attempt("old", wrong, noon(1))])
        try store.saveCards([sampleCards[0]])
        try store.append([attempt("new", card: "f", right, noon(2))])
        #expect(try store.snapshot().observations.count == 2)
        try store.saveSetting("added in v3", Data("yes".utf8))
        #expect(try store.setting("added in v3") == Data("yes".utf8))
    }

    @Test func refusesAFileFromANewerVersion() throws {
        let file = try TemporaryDatabase()
        _ = try SQLiteStudyStore(path: file.path)
        try DatabaseQueue(path: file.path).write {
            try $0.execute(sql: "INSERT INTO grdb_migrations VALUES ('v99-future')")
        }
        #expect(throws: StudyStoreError.newerSchema) { try SQLiteStudyStore(path: file.path) }
    }

    @Test func databaseFailureMidWriteRollsBack() throws {
        let file = try TemporaryDatabase()
        let store = try SQLiteStudyStore(path: file.path)
        try seed(store)
        // Fails after the study_events row is already inserted.
        try DatabaseQueue(path: file.path).write {
            try $0.execute(sql: """
                CREATE TRIGGER fail BEFORE INSERT ON attempts WHEN NEW.item_id = 'boom'
                BEGIN SELECT RAISE(ABORT, 'boom'); END
                """)
        }
        #expect(throws: DatabaseError.self) {
            try store.append([exposure("ok", "translation", noon(1)), attempt("bad", item: "boom", right, noon(1))])
        }
        #expect(try store.snapshot().observations.isEmpty)
    }

    @Test func deletionRemovesTheBytes() throws {
        let file = try TemporaryDatabase()
        let store = try SQLiteStudyStore(path: file.path)
        try seed(store)
        // Enough rows to span many pages.
        try store.append((0..<500).map { attempt("n\($0)", item: "SENTINEL-MANY-\($0)-", right, noon(1)) })
        try store.append([attempt("one", item: "SENTINEL-ONE", wrong, noon(1))])
        #expect(try file.contains("SENTINEL-ONE"))

        try store.deleteObservation(id: "one")
        #expect(try !file.contains("SENTINEL-ONE"))
        #expect(try file.contains("SENTINEL-MANY"))

        try store.deleteAll()
        #expect(try !file.contains("SENTINEL"))
        #expect(try !file.contains("gene expression"))
    }
}
