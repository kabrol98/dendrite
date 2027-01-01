import DendriteCore
import Foundation
import GRDB
import Testing
@testable import DendriteStoreSQLite

private let messages = [
    ChatMessage(id: "z", conversationID: "c", role: .student, text: "Why? 🧬", sent: noon(5)),
    ChatMessage(id: "y", conversationID: "c", role: .tutor, text: "Because", status: .incomplete, sent: noon(5, 1)),
    ChatMessage(id: "x", conversationID: "d", role: .student, text: "PRIVATE-TEXT", sent: noon(5, 2)),
]
private let ink = Data((0..<5000).map { UInt8(truncatingIfNeeded: $0 &* 31) })

@Suite struct BackupTests {
    let folder: TemporaryDatabase
    let live: SQLiteStudyStore
    var file: URL { folder.directory.appending(path: "saved.backup") }
    var work: URL { folder.directory.appending(path: "work") }

    init() throws {
        folder = try TemporaryDatabase()
        live = try SQLiteStudyStore(path: folder.path)
    }

    private func fill(_ store: SQLiteStudyStore) throws {
        try seed(store)
        try store.append(everyKind)
        try store.append([attempt("c2", card: "f", hinted, noon(3), corrects: "c")])
        try store.saveSetting("ink.draw", ink)
        try store.saveSetting("draft", Data("half a thought".utf8))
        try store.saveMessages(messages)
        try fillBank(store)
        try fillFacts(store)
        try fillMistakes(store)
        try fillPassages(store)
    }

    /// Everything a student could notice changing.
    private func contents(_ store: SQLiteStudyStore) throws -> [[Row]] {
        try store.database.read { db in
            try Schema.contents.map { try Row.fetchAll(db, sql: "SELECT \($0.columns.joined(separator: ", ")) FROM \($0.table) ORDER BY \($0.order)") }
        }
    }

    private func read() throws -> StudyBackup { try StudyBackup(reading: file, in: work) }

    private func edit(_ sql: String, foreignKeys: Bool = true) throws {
        var configuration = Configuration()
        configuration.foreignKeysEnabled = foreignKeys
        let queue = try DatabaseQueue(path: file.path(percentEncoded: false), configuration: configuration)
        try queue.write { try $0.execute(sql: sql) }
        try queue.close()
    }

    private func expectNothingLeftBehind() throws {
        #expect(try FileManager.default.contentsOfDirectory(atPath: work.path(percentEncoded: false)).isEmpty)
    }

    @Test func aRoundTripKeepsEverythingInOrder() throws {
        try fill(live)
        try live.writeBackup(to: file)
        let clean = try SQLiteStudyStore(path: folder.directory.appending(path: "clean.sqlite").path(percentEncoded: false))
        do {
            let backup = try read()
            #expect(backup.summary == StudySummary(
                lessons: 0, answers: 7, drawings: 1, ratings: 1, messages: 3, mistakes: 2, latestActivity: noon(7, 5)))
            try clean.replaceEverything(with: backup)
        }
        #expect(try clean.snapshot() == live.snapshot() && clean.setting("ink.draw") == ink)
        #expect(try clean.messages(in: "c") == Array(messages.prefix(2)) && contents(clean) == contents(live))
        #expect(try clean.bank() == live.bank() && clean.bank().flags.count == 1 && clean.bank().uses.count == 3)
        #expect(try clean.facts() == live.facts() && clean.facts().reviews.count == 3)
        #expect(try clean.mistakeLog() == live.mistakeLog() && clean.mistakeLog().mistakes.count == 2)
        #expect(try clean.passages() == live.passages() && clean.passages().uses.count == 5)
        try clean.append([exposure("next", "translation", noon(6))])
        #expect(try clean.snapshot().observations.last?.id == "next")
        try expectNothingLeftBehind()
    }

    @Test func aRestoreReplacesAndNeverMerges() throws {
        try live.writeBackup(to: file)
        try fill(live)
        try live.replaceEverything(with: read())
        #expect(try live.snapshot() == StudySnapshot() && live.setting("draft") == nil && live.messages(in: "c").isEmpty)
        #expect(try live.bank() == BankSnapshot() && live.mistakeLog() == MistakeLog() && live.passages() == PassageRecord())
        #expect(try Data(contentsOf: URL(filePath: folder.path)).range(of: Data("PRIVATE-TEXT".utf8)) == nil)
    }

    @Test func laterChangesDoNotReachTheFile() throws {
        try fill(live)
        try live.deleteMessages(in: "d")
        try live.writeBackup(to: file)
        let (bytes, before) = (try Data(contentsOf: file), try contents(live))
        #expect(bytes.range(of: Data("PRIVATE-TEXT".utf8)) == nil, "deleted text is not in the backup")
        try live.append([exposure("later", "translation", noon(6))])
        try live.saveSetting("draft", nil)
        #expect(try Data(contentsOf: file) == bytes)
        let backup = try read()
        #expect(try contents(backup.store) == before && Data(contentsOf: file) == bytes)
    }

    @Test func conversationsCanBeLeftOut() throws {
        try fill(live)
        for key in ["gaps.open", "gaps.draft", "gaps.sideDraft"] { try live.saveSetting(key, Data("PRIVATE-TEXT".utf8)) }
        try live.writeBackup(to: file, includingConversations: false)
        let backup = try read()
        #expect(try backup.summary.messages == 0 && live.messages(in: "c").count == 2)
        #expect(try Data(contentsOf: file).range(of: Data("PRIVATE-TEXT".utf8)) == nil)
        #expect(try backup.store.setting("draft") != nil && backup.store.setting("gaps.open") == nil && live.setting("gaps.open") != nil)
    }

    @Test(arguments: [Schema.v1, Schema.v2, Schema.v3, Schema.v4, Schema.v5, Schema.v6, Schema.v9, Schema.v10]) func anOlderBackupIsMigrated(_ version: String) throws {
        let old = try DatabaseQueue(path: file.path(percentEncoded: false))
        try Schema.migrator.migrate(old, upTo: version)
        try old.close()
        try edit("""
            INSERT INTO topics VALUES ('amino_acids', 0, '["AAs"]', '[]');
            INSERT INTO study_events (id, topic_id, source, kind, occurred_ms, occurred_zone, occurred_day,
                recorded_ms, recorded_zone, recorded_day)
            VALUES ('old', 'amino_acids', 'practice', 'attempt', 1796144400000, 'America/New_York', '2026-12-01',
                1796144400000, 'America/New_York', '2026-12-01');
            INSERT INTO attempts (event_id, item_id, skill, format, response, option_id, is_correct, assistance)
            VALUES ('old', 'q', 'recall', 'choice', 'answered', 'no', 0, 'none');
            """)
        let bytes = try Data(contentsOf: file)
        try fill(live)
        try live.saveSetting("week.plan", Data("this iPad's".utf8))
        try live.replaceEverything(with: read())
        #expect(try live.setting("week.plan") == nil, "it had no week either")
        #expect(try live.snapshot().observations == [attempt("old", wrong, noon(1))] && live.messages(in: "c").isEmpty)
        #expect(try live.bank() == BankSnapshot(), "it had no bank, so the restored iPad starts one afresh")
        #expect(try live.facts() == FactRecord())
        #expect(try live.mistakeLog() == MistakeLog())
        #expect(try live.passages() == PassageRecord())
        try fillPassages(live)
        try fillBank(live)
        try fillFacts(live)
        #expect(try Data(contentsOf: file) == bytes, "the chosen file is not migrated in place")
    }

    /// From the version with passages and timed sections, which Your week joined without a migration.
    @Test func aBackupWithPassagesBringsItsOwnWeek() throws {
        let old = try SQLiteStudyStore(path: folder.directory.appending(path: "old.sqlite").path(percentEncoded: false))
        try fill(old)
        try old.saveSetting("week.plan", Data("the backup's".utf8))
        try old.writeBackup(to: file)
        let backup = try read(), versions = try backup.store.database.read { try Schema.migrator.appliedIdentifiers($0) }
        #expect(versions.isSuperset(of: [Schema.v9, Schema.v10]))
        try live.saveSetting("week.plan", Data("this iPad's".utf8))
        try live.replaceEverything(with: backup)
        #expect(try live.setting("week.plan") == Data("the backup's".utf8) && live.passages() == old.passages() && live.bank() == old.bank())
    }

    @Test func aNewerBackupIsRefused() throws {
        try live.writeBackup(to: file)
        try edit("INSERT INTO grdb_migrations VALUES ('v99-future'); CREATE TABLE future (id TEXT)")
        #expect(throws: BackupError.newerVersion) { try read() }
        try expectNothingLeftBehind()
    }

    @Test func otherAndBrokenFilesAreRefused() throws {
        try fill(live)
        try live.writeBackup(to: file)
        let whole = try Data(contentsOf: file)
        var broken = [Data(), Data("not a database".utf8), Data((0..<9000).map { _ in UInt8.random(in: 0...255) })]
        broken += [50, 1000, 4096, whole.count / 2, whole.count - 4096, whole.count - 1].map { Data(whole.prefix($0)) }
        for data in broken {
            try data.write(to: file)
            #expect(throws: BackupError.damaged, "\(data.count) bytes") { try read() }
        }
        try FileManager.default.removeItem(at: file)
        #expect(throws: BackupError.unavailable) { try read() }
        try edit("CREATE TABLE topics (id TEXT)")
        #expect(throws: BackupError.damaged) { try read() }
        try edit("CREATE TABLE grdb_migrations (identifier TEXT NOT NULL PRIMARY KEY); INSERT INTO grdb_migrations VALUES ('other')")
        #expect(throws: BackupError.damaged) { try read() }
        try whole.write(to: file)
        #expect(throws: BackupError.tooLarge) { try StudyBackup(reading: file, in: work, maximumBytes: whole.count - 1) }
        try expectNothingLeftBehind()
    }

    @Test(arguments: [
        "CREATE TRIGGER t AFTER INSERT ON study_events BEGIN DELETE FROM settings; END",
        "CREATE VIEW extra AS SELECT 1",
        "CREATE TABLE extra (id TEXT)",
        "DROP TABLE edges; CREATE VIEW edges AS SELECT 'a' AS from_id, 'b' AS predicate, 'c' AS to_id, 0 AS position",
        "ALTER TABLE settings ADD COLUMN extra TEXT AS (hex(value))",
        "DELETE FROM grdb_migrations WHERE identifier = 'v2-review-cards'",
        "UPDATE study_events SET source = 'invented' WHERE id = 'h'",
        "UPDATE study_events SET occurred_day = '9223372036854775807-01-01' WHERE id = 'h'",
        "UPDATE study_events SET occurred_ms = 'soon' WHERE id = 'h'",
        "UPDATE study_events SET occurred_ms = 9223372036854775807 WHERE id = 'h'",
        "UPDATE study_events SET topic_id = 'nowhere' WHERE id = 'h'",
        "UPDATE study_events SET corrects_id = NULL WHERE id = 'x'",
        "UPDATE study_events SET corrects_id = 'c2' WHERE id = 'a'",
        "DELETE FROM attempts WHERE event_id = 'h'",
        "UPDATE attempts SET is_correct = 'maybe'",
        "UPDATE attempts SET confidence = 'total' WHERE event_id = 'a'",
        "UPDATE topics SET aliases = '{'",
        "UPDATE review_cards SET direction = 'sideways'",
        "UPDATE settings SET value = 'text'",
        "UPDATE messages SET role = 'system' WHERE id = 'x'",
        "UPDATE messages SET sent_day = 'today' WHERE id = 'x'",
        "UPDATE messages SET text = x'ff00' WHERE id = 'x'",
        "UPDATE bank_uses SET question_id = 'nowhere' WHERE question_id = 'q1'",
        "UPDATE mistake_entries SET exam_id = 'nowhere'",
    ]) func aCraftedFileIsRefused(_ sql: String) throws {
        try fill(live)
        try live.writeBackup(to: file)
        try edit(sql, foreignKeys: false)
        #expect(throws: BackupError.damaged) { try read() }
        try expectNothingLeftBehind()
    }

    /// One bad row must not cost the student the backup. It is counted, kept and left out.
    @Test(arguments: [
        ("UPDATE bank_questions SET origin = 'invented' WHERE id = 'q1'", 1),
        ("UPDATE bank_questions SET key_id = 'e' WHERE id = 'q1'", 1),
        ("UPDATE bank_questions SET options = '[]'", 3),
        ("UPDATE bank_questions SET options = x'ff00' WHERE id = 'q1'", 1),
        ("UPDATE bank_questions SET sources = '[{\"title\":\"T\",\"url\":\"http://example.org/a\"}]' WHERE id = 'q1'", 1),
        ("UPDATE bank_questions SET prompt = ' ' WHERE id = 'q1'", 1),
        ("UPDATE bank_questions SET is_retired = 'maybe' WHERE id = 'q1'", 1),
        ("UPDATE bank_sessions SET minutes = 7 WHERE id = 's1'", 1),
        ("UPDATE bank_sessions SET active_ms = -1 WHERE id = 's1'", 1),
        ("UPDATE bank_sessions SET ended_ms = NULL WHERE id = 's1'", 1),
        ("UPDATE bank_sessions SET started_ms = 9223372036854775807 WHERE id = 's1'", 1),
        ("UPDATE bank_uses SET option_id = 'e' WHERE question_id = 'q1'", 1),
        ("UPDATE bank_uses SET option_id = 5 WHERE question_id = 'q1'", 1),
        ("UPDATE bank_uses SET used_day = 'today' WHERE question_id = 'q1'", 1),
        ("UPDATE bank_uses SET used_ms = 253402300800000 WHERE question_id = 'q1'", 1),
        ("UPDATE bank_uses SET used_ms = -62135596800001 WHERE question_id = 'q1'", 1),
        // The question can still be told, so it stays hidden and nothing is missing.
        ("UPDATE bank_flags SET flagged_ms = 'soon'", 0),
        ("UPDATE bank_flags SET flagged_ms = 9223372036854775807, flagged_day = 'today'", 0),
    ]) func anUnreadableBankRowIsKeptAndCounted(_ sql: String, _ count: Int) throws {
        try fill(live)
        let before = try contents(live)
        try live.database.write { try $0.execute(sql: sql) }
        let damaged = try contents(live)
        #expect(damaged != before)
        let bank = try live.bank()
        #expect(bank.unreadable == count && bank.flags.keys.sorted() == ["q2"])
        try live.writeBackup(to: file)
        #expect(try read().summary.unreadable == count)
        try live.replaceEverything(with: read())
        #expect(try contents(live) == damaged && live.bank() == bank, "nothing is dropped")
        // Shipping the questions again repairs them, with their answers.
        try live.saveStarterQuestions([sum("q1"), sum("q2"), sum("q3")])
        #expect(try live.bank().questions.count == 3)
    }

    @Test(arguments: [
        ("UPDATE mistake_entries SET section = 'XX' WHERE id = 'm1'", 1),
        ("UPDATE mistake_entries SET reason = 'invented' WHERE id = 'm1'", 1),
        ("UPDATE mistake_entries SET topic_id = NULL WHERE id = 'm1'", 1),
        ("UPDATE mistake_entries SET topic_id = x'ff00' WHERE id = 'm2'", 1),
        ("UPDATE mistake_entries SET note = x'ff00' WHERE id = 'm1'", 1),
        ("UPDATE mistake_entries SET logged_ms = 9223372036854775807", 2),
        ("UPDATE mistake_entries SET logged_ms = 'soon' WHERE id = 'm1'", 1),
        ("UPDATE mistake_entries SET logged_day = 'today' WHERE id = 'm1'", 1),
        ("UPDATE mistake_exams SET day = '2026-02-30' WHERE id = 'e1'", 1),
        ("UPDATE mistake_exams SET name = x'ff00'", 2),
    ]) func anUnreadableMistakeIsKeptAndCounted(_ sql: String, _ count: Int) throws {
        try fill(live)
        try live.database.write { try $0.execute(sql: sql) }
        let (damaged, log) = (try contents(live), try live.mistakeLog())
        #expect(log.unreadable == count && log.exams.count + log.mistakes.count == 4 - count)
        try live.writeBackup(to: file)
        #expect(try read().summary.unreadable == count)
        try live.replaceEverything(with: read())
        #expect(try contents(live) == damaged && live.mistakeLog() == log, "nothing is dropped")
    }

    @Test(arguments: [
        ("UPDATE passage_sessions SET kind = 'invented' WHERE id = 'p1'", 1),
        ("UPDATE passage_sessions SET limit_ms = 'long' WHERE id = 'p1'", 1),
        ("UPDATE passage_sessions SET ended_day = NULL WHERE id = 'p1'", 1),
        ("UPDATE passage_uses SET option_id = 'e' WHERE question_id = 'bb.p.sums.q1' AND session_id = 'p1'", 1),
        ("UPDATE passage_uses SET used_ms = 'soon'", 5),
        ("UPDATE passage_flags SET flagged_day = 'today'", 0),
    ]) func anUnreadablePassageRowIsKeptCountedAndStaysUsed(_ sql: String, _ count: Int) throws {
        try fill(live)
        try live.database.write { try $0.execute(sql: sql) }
        let (damaged, record) = (try contents(live), try live.passages())
        #expect(record.unreadable == count && record.usedPassageIDs == ["bb.p.sums"] && record.flags.keys.sorted() == ["bb.p.sums.q3"])
        try live.writeBackup(to: file)
        #expect(try read().summary.unreadable == count)
        try live.replaceEverything(with: read())
        #expect(try contents(live) == damaged && live.passages() == record, "nothing is dropped")
    }

    /// Whichever migrations other work has already applied, the passage tables are added and nothing is lost.
    @Test(arguments: [["v7-a"], ["v10-b"], ["v7-a", "v10-b"], []]) func passagesCanBeAddedBeforeOrAfterOtherWork(_ others: [String]) throws {
        func migrator(_ includesPassages: Bool) -> DatabaseMigrator {
            var migrator = DatabaseMigrator()
            migrator.registerMigration(Schema.v6, migrate: Schema.createMistakes)
            if others.contains("v7-a") { migrator.registerMigration("v7-a") { try $0.execute(sql: "CREATE TABLE a (id TEXT); INSERT INTO a VALUES ('kept')") } }
            if includesPassages { migrator.registerMigration(Schema.v9, migrate: Schema.createPassages) }
            if others.contains("v10-b") { migrator.registerMigration("v10-b") { try $0.execute(sql: "CREATE TABLE b (id TEXT); INSERT INTO b VALUES ('kept')") } }
            return migrator
        }
        let queue = try DatabaseQueue()
        try migrator(false).migrate(queue)
        try migrator(true).migrate(queue)
        let (hasTable, isTooNew) = try queue.read { db in (try db.tableExists("passage_uses"), try migrator(true).hasBeenSuperseded(db)) }
        #expect(hasTable && !isTooNew)
        for table in others.map({ String($0.suffix(1)) }) {
            let kept = try queue.read { try String.fetchAll($0, sql: "SELECT id FROM \(table)") }
            #expect(kept == ["kept"])
        }
    }

    /// The last message fails after every other row was replaced.
    @Test func aFailurePartwayLeavesTheLiveDataIntact() throws {
        try fill(live)
        try live.writeBackup(to: file)
        try live.deleteAll()
        try seed(live)
        try live.append([exposure("mine", "translation", noon(7))])
        try live.saveSetting("draft", Data("mine".utf8))
        try live.database.write {
            try $0.execute(sql: "CREATE TRIGGER fail BEFORE INSERT ON messages WHEN NEW.id = 'x' BEGIN SELECT RAISE(ABORT, 'boom'); END")
        }
        let before = try contents(live)
        #expect(throws: DatabaseError.self) { try live.replaceEverything(with: read()) }
        #expect(try contents(live) == before)
        try live.append([exposure("still works", "translation", noon(8))])
    }

    /// A migration that adds a table or column must also add it to `Schema.contents`.
    @Test func aRestoreCopiesEveryColumn() throws {
        try live.database.read { db in
            let tables = try String.fetchSet(db, sql: "SELECT name FROM sqlite_master WHERE type = 'table' AND name != 'grdb_migrations'")
            #expect(tables == Set(Schema.contents.map(\.table)))
            for (table, columns, _) in Schema.contents {
                #expect(try Set(db.columns(in: table).map(\.name)).subtracting(["sequence"]) == Set(columns))
            }
        }
    }

    /// The swap runs on the main thread, so it must stay short after a year of heavy use.
    @Test func aLargeHistoryIsSwappedQuickly() throws {
        try seed(live)
        try live.append((0..<20_000).map { attempt("n\($0)", item: "item \($0)", card: "f", right, noon(1)) })
        try live.saveMessages((0..<5_000).map {
            ChatMessage(id: "m\($0)", conversationID: "c", role: .tutor, text: String(repeating: "word ", count: 200), sent: noon(2))
        })
        try live.writeBackup(to: file)
        let backup = try read()
        let time = try ContinuousClock().measure { try live.replaceEverything(with: backup) }
        print("Swapped 25,000 records in \(time)")
        #expect(time < .seconds(5) && backup.summary.answers == 20_000)
    }
}
