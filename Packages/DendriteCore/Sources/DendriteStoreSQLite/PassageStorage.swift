import DendriteCore
import GRDB

extension Schema {
    /// Passages ship with the app, so there is no table of them to refer to. `passage_id` is null for a question without one in a
    /// timed section. `session_id` refers to nothing, because a missed passage question returns in a session of `bank_sessions`.
    static func createPassages(_ db: Database) throws {
        try db.execute(sql: """
            CREATE TABLE passage_sessions (
                id TEXT PRIMARY KEY NOT NULL,
                kind TEXT NOT NULL,
                section TEXT NOT NULL,
                limit_ms INTEGER,
                active_ms INTEGER NOT NULL,
                started_ms INTEGER NOT NULL,
                started_zone TEXT NOT NULL,
                started_day TEXT NOT NULL,
                ended_ms INTEGER,
                ended_zone TEXT,
                ended_day TEXT
            );
            CREATE TABLE passage_uses (
                sequence INTEGER PRIMARY KEY,
                session_id TEXT NOT NULL,
                passage_id TEXT,
                question_id TEXT NOT NULL,
                was_hinted INTEGER NOT NULL,
                option_id TEXT,
                used_ms INTEGER NOT NULL,
                used_zone TEXT NOT NULL,
                used_day TEXT NOT NULL,
                UNIQUE (session_id, question_id)
            );
            CREATE INDEX passage_uses_question ON passage_uses(question_id);
            CREATE TABLE passage_flags (
                question_id TEXT PRIMARY KEY NOT NULL,
                flagged_ms INTEGER NOT NULL,
                flagged_zone TEXT NOT NULL,
                flagged_day TEXT NOT NULL
            );
            """)
    }
}

extension Schema {
    /// What a timed section keeps for each question besides its answer: time on screen, the student's flag, and why it was missed.
    static func createPassageMarks(_ db: Database) throws {
        try db.execute(sql: """
            CREATE TABLE passage_marks (
                session_id TEXT NOT NULL,
                question_id TEXT NOT NULL,
                active_ms INTEGER NOT NULL,
                is_flagged INTEGER NOT NULL,
                reason TEXT,
                PRIMARY KEY (session_id, question_id)
            );
            """)
    }
}

extension SQLiteStudyStore {
    public func passages() throws -> PassageRecord { try database.read(Self.passages) }

    public func isInTimedSection() throws -> Bool {
        try database.read { try Row.fetchAll($0, sql: "SELECT * FROM passage_sessions WHERE kind = 'timed' AND ended_ms IS NULL").contains { Self.passageSession($0) != nil } }
    }

    /// A row that cannot be read is counted and left out, so it never stops the app, a backup or a restore.
    static func passages(_ db: Database) throws -> PassageRecord {
        var record = PassageRecord()
        func read<T>(_ table: String, by order: String = "rowid", _ make: (Row) -> T?) throws -> [T] {
            let rows = try Row.fetchAll(db, sql: "SELECT * FROM \(table) ORDER BY \(order)"), made = rows.compactMap(make)
            record.unreadable += rows.count - made.count
            return made
        }
        record.sessions = try read("passage_sessions") { row in
            if let session = passageSession(row) { return session }
            if let id: String = field(row, "id"), field(row, "kind") != PassageSession.Kind.practice.rawValue { record.unreadableSections.insert(id) }
            return nil
        }
        for (id, moment) in try read("passage_flags", flag) { record.flags[id] = moment }
        record.marks = try read("passage_marks", passageMark)
        record.uses = try read("passage_uses", by: "sequence") { row in
            if let use = use(row) { return use }
            if let session: String = field(row, "session_id"), let id: String = field(row, "question_id") {
                record.unreadableUses[session, default: []].insert(id)
            }
            return nil
        }
        return record
    }

    private static func passageSession(_ row: Row) -> PassageSession? {
        let limit: Int64? = field(row, "limit_ms"), ended = time(row, "ended")
        guard let id: String = field(row, "id"), let kind = (field(row, "kind") as String?).flatMap(PassageSession.Kind.init),
            let section: String = field(row, "section"), let active: Int64 = field(row, "active_ms"), (0...years.upperBound).contains(active),
            limit.map((0...years.upperBound).contains) ?? (row["limit_ms"] as DatabaseValue).isNull, let started = time(row, "started"),
            ended != nil || ["ended_ms", "ended_zone", "ended_day"].allSatisfy({ (row[$0] as DatabaseValue).isNull })
        else { return nil }
        return PassageSession(
            id: id, kind: kind, section: section, limitMilliseconds: limit.map(Int.init), activeMilliseconds: Int(active), started: started, ended: ended)
    }

    private static func passageMark(_ row: Row) -> PassageMark? {
        let reason: String? = field(row, "reason")
        guard let session: String = field(row, "session_id"), let question: String = field(row, "question_id"), let active: Int64 = field(row, "active_ms"),
            (0...years.upperBound).contains(active), let flagged: Int64 = field(row, "is_flagged"), (0...1).contains(flagged),
            (row["reason"] as DatabaseValue).isNull || reason.flatMap(MistakeReason.init) != nil
        else { return nil }
        return PassageMark(sessionID: session, questionID: question, milliseconds: Int(active), isFlagged: flagged == 1, reason: reason.flatMap(MistakeReason.init))
    }

    public func saveTimed(_ session: PassageSession, use: QuestionUse?, mark: PassageMark?, with setting: SettingChange?) throws {
        try database.write { db in
            try Self.save(db, session)
            if let use { try Self.savePassageUse(db, use) }
            if let mark {
                try db.execute(sql: """
                    INSERT INTO passage_marks (session_id, question_id, active_ms, is_flagged, reason) VALUES (?, ?, ?, ?, ?)
                    ON CONFLICT (session_id, question_id) DO UPDATE SET active_ms = excluded.active_ms, is_flagged = excluded.is_flagged, reason = excluded.reason
                    """, arguments: [mark.sessionID, mark.questionID, mark.milliseconds, mark.isFlagged, mark.reason?.rawValue])
            }
            if let setting { try Self.save(setting, db) }
        }
    }

    public func startPassages(_ session: PassageSession, reserving uses: [QuestionUse]) throws {
        try database.write { db in
            guard try !Self.exists(db, "passage_sessions", "id", session.id) else { throw StudyStoreError.duplicateID(session.id) }
            try Self.save(db, session)
            for use in uses {
                if session.kind == .timed, try Self.exists(db, "passage_uses", "question_id", use.questionID) || Bool.fetchOne(
                    db, sql: "SELECT EXISTS (SELECT 1 FROM bank_uses WHERE question_id = ? AND (was_hinted != 0 OR option_id IS NOT NULL))", arguments: [use.questionID]) == true {
                    throw StudyStoreError.questionInUse(use.questionID)
                }
                try Self.savePassageUse(db, use)
            }
        }
    }

    public func savePassages(_ session: PassageSession, use: QuestionUse?, hiding flag: (questionID: String, at: StudyMoment)?) throws {
        try database.write { db in
            try Self.save(db, session)
            if let flag { try Self.setFlag(db, flag.questionID, flag.at) }
            if let use { try Self.savePassageUse(db, use) }
        }
    }

    private static func save(_ db: Database, _ session: PassageSession) throws {
        let (started, ended) = (session.started, session.ended)
        try db.execute(sql: """
            INSERT INTO passage_sessions (id, kind, section, limit_ms, active_ms, started_ms, started_zone, started_day,
                ended_ms, ended_zone, ended_day) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT (id) DO UPDATE SET active_ms = excluded.active_ms, ended_ms = excluded.ended_ms,
                ended_zone = excluded.ended_zone, ended_day = excluded.ended_day
            """, arguments: [
                session.id, session.kind.rawValue, session.section, session.limitMilliseconds, session.activeMilliseconds,
                started.millisecondsSince1970, started.timeZoneID, started.localDay.description,
                ended?.millisecondsSince1970, ended?.timeZoneID, ended?.localDay.description,
            ])
    }

    static func savePassageUse(_ db: Database, _ use: QuestionUse) throws {
        try db.execute(sql: """
            INSERT INTO passage_uses (session_id, passage_id, question_id, was_hinted, option_id, used_ms, used_zone, used_day)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT (session_id, question_id) DO UPDATE SET was_hinted = excluded.was_hinted, option_id = excluded.option_id,
                used_ms = excluded.used_ms, used_zone = excluded.used_zone, used_day = excluded.used_day
            """, arguments: [
                use.sessionID, Passage.id(ofQuestion: use.questionID), use.questionID, use.wasHinted, use.optionID,
                use.used.millisecondsSince1970, use.used.timeZoneID, use.used.localDay.description,
            ])
    }
}
