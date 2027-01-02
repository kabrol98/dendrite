import DendriteCore
import Foundation
import GRDB

public enum BackupError: Error, Equatable {
    /// Not a Dendrite backup, or not a whole one.
    case damaged
    case newerVersion
    case tooLarge
    /// The file could not be read, or there was no room to work on it.
    case unavailable
}

/// What a store holds, for the student to compare before replacing it.
public struct StudySummary: Hashable, Sendable {
    public var lessons = 0
    /// Scored answers, with or without help. Skips and reveals are not answers.
    public var answers = 0
    public var drawings = 0
    /// Fact cards the student rated.
    public var ratings = 0
    public var messages = 0
    /// Questions logged as missed on practice exams.
    public var mistakes = 0
    /// Practice exams with scores.
    public var scoredExams = 0
    /// Imported score reports.
    public var reports = 0
    public var latestActivity: StudyMoment?
    /// Study session, passage, fact card and exam mistake records, practice exam scores and imported reports, this version cannot read. They are kept but not shown.
    public var unreadable = 0
}

/// A private folder that is deleted with its owner.
public final class TemporaryFolder: Sendable {
    public let url: URL

    public init(in parent: URL) throws {
        url = parent.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(
            at: url, withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
    }

    deinit { try? FileManager.default.removeItem(at: url) }
}

/// A checked and migrated private copy of a backup file. The chosen file is only read.
public final class StudyBackup: Sendable {
    /// Whether a backup holds tutor conversations. Drafts are always kept.
    public static let includesConversations = true
    /// An open tutor session on a gap, and what she is typing in it. Without them it is over, and what she missed still comes back.
    public static let conversationSettings = ["gaps.open", "gaps.draft", "gaps.sideDraft"]
    public static let maximumBytes = 200 << 20

    /// Closed when the backup is released.
    public let store: SQLiteStudyStore
    public let summary: StudySummary
    private let folder: TemporaryFolder

    public init(reading file: URL, in parent: URL, maximumBytes: Int = maximumBytes) throws(BackupError) {
        do {
            folder = try TemporaryFolder(in: parent)
            let copy = folder.url.appending(path: "backup.sqlite")
            let bytes = try Self.copy(file, to: copy, maximumBytes: maximumBytes)
            store = try SQLiteStudyStore(untrusted: copy.path(percentEncoded: false), bytes: bytes)
            summary = try store.summary()
        } catch let error as BackupError {
            throw error
        } catch StudyStoreError.newerSchema {
            throw .newerVersion
        } catch let error as DatabaseError where [.SQLITE_FULL, .SQLITE_CANTOPEN].contains(error.resultCode) {
            throw .unavailable
        } catch is CocoaError {
            throw .unavailable
        } catch {
            throw .damaged
        }
    }

    // SQLite complains if a file is deleted while open.
    deinit { store.close() }

    /// Copies bytes only, so the original's permissions and attributes stay behind and the limit always holds.
    private static func copy(_ file: URL, to copy: URL, maximumBytes: Int) throws -> Int {
        let input = try FileHandle(forReadingFrom: file)
        defer { try? input.close() }
        try Data().write(to: copy)
        let output = try FileHandle(forWritingTo: copy)
        defer { try? output.close() }
        var total = 0
        while let data = try input.read(upToCount: 1 << 20), !data.isEmpty {
            total += data.count
            guard total <= maximumBytes else { throw BackupError.tooLarge }
            try output.write(contentsOf: data)
        }
        return total
    }
}

extension SQLiteStudyStore {
    /// Writes a compact copy without deleted content, then checks that it can be restored.
    public func writeBackup(to file: URL, includingConversations: Bool = StudyBackup.includesConversations) throws {
        let path = file.path(percentEncoded: false)
        try database.vacuum(into: path)
        if !includingConversations {
            let copy = try DatabaseQueue(path: path)
            try copy.write { db in
                try db.execute(sql: "DELETE FROM messages")
                for key in StudyBackup.conversationSettings { try db.execute(sql: "DELETE FROM settings WHERE key = ?", arguments: [key]) }
            }
            try copy.vacuum()
            try copy.close()
        }
        _ = try StudyBackup(reading: file, in: file.deletingLastPathComponent())
    }

    /// Replaces everything in one transaction. Only known columns are copied, so nothing else in the file gets in.
    public func replaceEverything(with backup: StudyBackup) throws {
        try database.write { db in
            try Self.deleteEverything(db)
            try backup.store.database.read { source in
                for (table, columns, order) in Schema.contents {
                    let names = columns.joined(separator: ", ")
                    let insert = try db.makeStatement(sql: """
                        INSERT INTO \(table) (\(names)) VALUES (\(columns.map { _ in "?" }.joined(separator: ", ")))
                        """)
                    let rows = try Row.fetchCursor(source, sql: "SELECT \(names) FROM \(table) ORDER BY \(order)")
                    while let row = try rows.next() {
                        try insert.execute(arguments: StatementArguments(row.databaseValues))
                    }
                }
            }
        }
    }

    public func summary() throws -> StudySummary {
        let (snapshot, messages, bank, facts, log, passages, scores, reports) = try database.read { db in
            (
                try Self.snapshot(db), try Row.fetchAll(db, sql: "SELECT * FROM messages").map(Self.message), try Self.bank(db),
                try Self.facts(db), try Self.mistakeLog(db), try Self.passages(db),
                try Data.fetchOne(db, sql: "SELECT value FROM settings WHERE key = ?", arguments: [ExamScores.key]),
                try Data.fetchOne(db, sql: "SELECT value FROM settings WHERE key = ?", arguments: [ExamReports.key])
            )
        }
        var summary = StudySummary(messages: messages.count)
        for entry in StudyHistory(snapshot.observations).entries {
            switch entry.observation.body {
            case .exposure: summary.lessons += 1
            case .drawingSelfGrade: summary.drawings += 1
            case .attempt(let attempt): if case .answered = attempt.response { summary.answers += 1 }
            case .retraction: break
            }
        }
        summary.unreadable = bank.unreadable + facts.unreadable + log.unreadable + passages.unreadable
        summary.mistakes = log.mistakes.count
        if let scores { if let scores = try? ExamScores(scores) { summary.scoredExams = scores.results.count } else { summary.unreadable += 1 } }
        if let reports { if let reports = try? ExamReports(reports) { summary.reports = reports.reports.count } else { summary.unreadable += 1 } }
        for review in facts.reviews {
            switch review.response {
            case .typed: summary.answers += 1
            case .rated, .claimed: summary.ratings += 1
            case .shown: break
            }
        }
        summary.answers += (bank.uses + passages.uses).count { $0.optionID != nil }
        summary.latestActivity = (snapshot.observations.map(\.recorded) + messages.map(\.sent) + bank.uses.map(\.used) + bank.flags.values.filter { $0 != BankSnapshot.unknownTime }
            + facts.reviews.map(\.moment) + facts.marks.values.flatMap(\.values).filter { $0 != BankSnapshot.unknownTime }
            + log.mistakes.map(\.logged) + passages.uses.map(\.used) + passages.flags.values.filter { $0 != BankSnapshot.unknownTime })
            .max { $0.millisecondsSince1970 < $1.millisecondsSince1970 }
        return summary
    }

    /// Opens a file that anyone may have made. Its structure is checked before its contents are used.
    fileprivate convenience init(untrusted path: String, bytes: Int) throws {
        var configuration = Configuration()
        configuration.prepareDatabase { db in
            try db.execute(sql: "PRAGMA trusted_schema = OFF; PRAGMA cell_size_check = ON; PRAGMA mmap_size = 0")
        }
        let database = try DatabaseQueue(path: path, configuration: configuration)
        do {
            // SQLite can overlook a few bytes missing from the end.
            guard try database.read({ try Int.fetchOne($0, sql: "SELECT page_count * page_size FROM pragma_page_count, pragma_page_size") }) == bytes else {
                throw BackupError.damaged
            }
            try database.read(Self.checkStructure)
            try self.init(migrating: database)
            try database.read(Self.checkContents)
        } catch {
            try? database.close()
            throw error
        }
    }

    private static func checkStructure(_ db: Database) throws {
        guard try Int.fetchOne(db, sql: """
            SELECT count(*) FROM sqlite_master WHERE name = 'grdb_migrations' AND type = 'table' AND rootpage > 0
            """) == 1 else { throw BackupError.damaged }
        let applied = try Schema.migrator.appliedIdentifiers(db)
        guard applied.contains(Schema.v1) else { throw BackupError.damaged }
        guard try !Schema.migrator.hasBeenSuperseded(db) else { throw BackupError.newerVersion }

        // It must have exactly the tables and columns this app makes: no views, triggers or computed columns.
        // Earlier migrations it skipped are skipped here too, since one can ship after a later one has already been applied.
        let expected = try DatabaseQueue()
        let known = Schema.migrator.migrations
        let last = known.lastIndex(where: applied.contains)!
        try expected.write { db in
            try db.execute(sql: "CREATE TABLE grdb_migrations (identifier TEXT NOT NULL PRIMARY KEY)")
            for skipped in known[..<last] where !applied.contains(skipped) {
                try db.execute(sql: "INSERT INTO grdb_migrations VALUES (?)", arguments: [skipped])
            }
        }
        try Schema.migrator.migrate(expected, upTo: known[last])
        let tables = try expected.read { try String.fetchAll($0, sql: "SELECT name FROM sqlite_master WHERE type = 'table'") }
        let checks = ["SELECT type, name, tbl_name, rootpage > 0 FROM sqlite_master"] + tables.map {
            "SELECT name, type, \"notnull\", pk, hidden FROM pragma_table_xinfo('\($0)')"
        }
        for sql in checks {
            guard try Row.fetchSet(db, sql: sql) == expected.read({ try Row.fetchSet($0, sql: sql) }) else {
                throw BackupError.damaged
            }
        }
        guard try String.fetchAll(db, sql: "PRAGMA integrity_check(1)") == ["ok"] else { throw BackupError.damaged }
        try db.checkForeignKeys()
    }

    /// The years 1 to 9999, in milliseconds. Date arithmetic can fail outside them.
    static let years: ClosedRange<Int64> = -62_135_596_800_000...253_402_300_799_999

    /// SQLite lets any column hold any type, and reading a record assumes the declared one.
    /// The question bank, fact cards, exam mistakes and passages are left out: `bank`, `facts`, `mistakeLog` and `passages` check each row, so a bad one
    /// cannot cost the student the whole backup.
    private static func checkContents(_ db: Database) throws {
        for (table, _, _) in Schema.contents where !["bank_", "fact_", "mistake_", "passage_"].contains(where: table.hasPrefix) {
            let wrong = try Row.fetchAll(db, sql: "SELECT name, type, \"notnull\" OR pk AS required FROM pragma_table_xinfo(?)", arguments: [table])
                .map { row in
                    let name: String = row["name"], type: String = row["type"], required: Bool = row["required"]
                    return "typeof(\(name)) NOT IN ('\(type.lowercased())'\(required ? "" : ", 'null'"))"
                }
            guard try !Bool.fetchOne(db, sql: "SELECT EXISTS(SELECT 1 FROM \(table) WHERE \(wrong.joined(separator: " OR ")))")! else {
                throw BackupError.damaged
            }
        }
        // Rules the app keeps when writing.
        let years = "BETWEEN \(years.lowerBound) AND \(years.upperBound)"
        guard try !Bool.fetchOne(db, sql: """
            SELECT EXISTS(SELECT 1 FROM study_events WHERE kind = 'retraction' AND corrects_id IS NULL)
                OR EXISTS(SELECT 1 FROM study_events e JOIN study_events target ON target.id = e.corrects_id
                    WHERE target.sequence >= e.sequence)
                OR EXISTS(SELECT 1 FROM study_events WHERE occurred_ms NOT \(years) OR recorded_ms NOT \(years))
                OR EXISTS(SELECT 1 FROM messages WHERE sent_ms NOT \(years))
            """)! else { throw BackupError.damaged }
    }
}
