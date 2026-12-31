import DendriteCore
import GRDB

extension Schema {
    /// `exam_id` names an exam in the student's calendar, which is a setting. The log keeps its own copy of the name and day,
    /// so deleting an exam or replacing the calendar cannot take the log with it. `topic_id` is a syllabus ID.
    static func createMistakes(_ db: Database) throws {
        try db.execute(sql: """
            CREATE TABLE mistake_exams (
                id TEXT PRIMARY KEY NOT NULL,
                name TEXT NOT NULL,
                day TEXT NOT NULL
            );
            CREATE TABLE mistake_entries (
                sequence INTEGER PRIMARY KEY,
                id TEXT NOT NULL UNIQUE,
                exam_id TEXT NOT NULL REFERENCES mistake_exams(id),
                section TEXT NOT NULL,
                topic_id TEXT,
                reason TEXT NOT NULL,
                note TEXT NOT NULL,
                logged_ms INTEGER NOT NULL,
                logged_zone TEXT NOT NULL,
                logged_day TEXT NOT NULL
            );
            CREATE INDEX mistake_entries_exam ON mistake_entries(exam_id);
            """)
    }
}

extension SQLiteStudyStore {
    public func mistakeLog() throws -> MistakeLog { try database.read(Self.mistakeLog) }

    /// A row that cannot be read is counted and left out, so it never stops the app, a backup or a restore.
    static func mistakeLog(_ db: Database) throws -> MistakeLog {
        var log = MistakeLog()
        let exams = try Row.fetchAll(db, sql: "SELECT * FROM mistake_exams ORDER BY rowid")
        let entries = try Row.fetchAll(db, sql: "SELECT * FROM mistake_entries ORDER BY sequence")
        log.exams = exams.compactMap(loggedExam)
        log.mistakes = entries.compactMap(mistake)
        log.unreadable = exams.count - log.exams.count + entries.count - log.mistakes.count
        return log
    }

    private static func loggedExam(_ row: Row) -> LoggedExam? {
        guard let id: String = field(row, "id"), let name: String = field(row, "name"), let day = (field(row, "day") as String?).flatMap(LocalDay.init) else { return nil }
        return LoggedExam(id: id, name: name, day: day)
    }

    private static func mistake(_ row: Row) -> ExamMistake? {
        let topicID: String? = field(row, "topic_id")
        guard let id: String = field(row, "id"), let examID: String = field(row, "exam_id"),
            let section = (field(row, "section") as String?).flatMap(ExamSection.init),
            let reason = (field(row, "reason") as String?).flatMap(MistakeReason.init), let note: String = field(row, "note"),
            topicID != nil || (row["topic_id"] as DatabaseValue).isNull, let logged = time(row, "logged")
        else { return nil }
        let mistake = ExamMistake(id: id, examID: examID, section: section, topicID: topicID, reason: reason, note: note, logged: logged)
        return mistake.isValid ? mistake : nil
    }

    public func saveMistake(_ mistake: ExamMistake, on exam: LoggedExam?, with setting: SettingChange?) throws {
        try database.write { db in
            if let exam {
                try db.execute(sql: """
                    INSERT INTO mistake_exams (id, name, day) VALUES (?, ?, ?)
                    ON CONFLICT (id) DO UPDATE SET name = excluded.name, day = excluded.day
                    """, arguments: [exam.id, exam.name, exam.day.description])
            }
            try db.execute(sql: """
                INSERT INTO mistake_entries (id, exam_id, section, topic_id, reason, note, logged_ms, logged_zone, logged_day)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT (id) DO UPDATE SET section = excluded.section, topic_id = excluded.topic_id,
                    reason = excluded.reason, note = excluded.note
                """, arguments: [
                    mistake.id, mistake.examID, mistake.section.rawValue, mistake.topicID, mistake.reason.rawValue, mistake.note,
                    mistake.logged.millisecondsSince1970, mistake.logged.timeZoneID, mistake.logged.localDay.description,
                ])
            if let setting { try Self.save(setting, db) }
        }
    }

    public func updateLoggedExam(_ exam: LoggedExam) throws {
        try database.write {
            try $0.execute(sql: "UPDATE mistake_exams SET name = ?, day = ? WHERE id = ?", arguments: [exam.name, exam.day.description, exam.id])
        }
    }

    public func deleteMistake(_ id: String, with setting: SettingChange?) throws {
        try database.write { db in
            try db.execute(sql: "DELETE FROM mistake_entries WHERE id = ?", arguments: [id])
            // An exam's copy goes with the last of its log.
            try Self.deleteEmptyExams(db)
            if let setting { try Self.save(setting, db) }
        }
    }

    public func deleteMistakes(in examID: String, with setting: SettingChange?) throws {
        try database.write { db in
            for row in try Row.fetchAll(db, sql: "SELECT * FROM mistake_entries WHERE exam_id = ?", arguments: [examID]) where Self.mistake(row) != nil {
                try db.execute(sql: "DELETE FROM mistake_entries WHERE sequence = ?", arguments: [row["sequence"] as Int64])
            }
            try Self.deleteEmptyExams(db)
            if let setting { try Self.save(setting, db) }
        }
    }

    private static func deleteEmptyExams(_ db: Database) throws {
        try db.execute(sql: "DELETE FROM mistake_exams WHERE id NOT IN (SELECT exam_id FROM mistake_entries)")
    }
}
