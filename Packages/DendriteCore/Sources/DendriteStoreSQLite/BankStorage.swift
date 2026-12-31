import DendriteCore
import Foundation
import GRDB

extension SQLiteStudyStore {
    public func bank() throws -> BankSnapshot { try database.read(Self.bank) }

    static func bank(_ db: Database) throws -> BankSnapshot {
        var flags: [String: StudyMoment] = [:]
        for row in try Row.fetchAll(db, sql: "SELECT * FROM bank_flags") {
            let id: String = row["question_id"]
            flags[id] = try moment(row, "flagged", in: id)
        }
        return BankSnapshot(
            questions: try questions(db), flags: flags,
            sessions: try Row.fetchAll(db, sql: "SELECT * FROM bank_sessions ORDER BY rowid").map(session),
            uses: try Row.fetchAll(db, sql: "SELECT * FROM bank_uses ORDER BY sequence").map(use))
    }

    private static func questions(_ db: Database) throws -> [BankQuestion] {
        let decoder = JSONDecoder()
        return try Row.fetchAll(db, sql: "SELECT * FROM bank_questions ORDER BY rowid").map { row in
            let id: String = row["id"]
            let options = try decoder.decode([SessionOption].self, from: Data((row["options"] as String).utf8))
            let sources = try decoder.decode([SessionSource].self, from: Data((row["sources"] as String).utf8))
            let content = SessionQuestion(
                id: id, subtopic: row["subtopic"], prompt: row["prompt"], options: options, keyID: row["key_id"],
                hint: row["hint"], explanation: row["explanation"], sources: sources)
            guard let question = BankQuestion(
                topicID: row["topic_id"], origin: try value(row["origin"], in: id), content: content, isRetired: row["is_retired"])
            else { throw StudyStoreError.corruptRecord(id) }
            return question
        }
    }

    private static func session(_ row: Row) throws -> PracticeSession {
        let id: String = row["id"]
        guard let length = PracticeLength(rawValue: row["minutes"]) else { throw StudyStoreError.corruptRecord(id) }
        let missing = ["ended_ms", "ended_zone", "ended_day"].count { (row[$0] as DatabaseValue).isNull }
        guard missing == 0 || missing == 3 else { throw StudyStoreError.corruptRecord(id) }
        return PracticeSession(
            id: id, topicID: row["topic_id"], length: length, isReviewOnly: row["is_review_only"],
            activeMilliseconds: row["active_ms"], started: try moment(row, "started", in: id),
            ended: missing == 0 ? try moment(row, "ended", in: id) : nil)
    }

    private static func use(_ row: Row) throws -> QuestionUse {
        let id: String = row["question_id"], optionID: String? = row["option_id"]
        guard optionID.map(SessionScreen.optionIDs.contains) ?? true else { throw StudyStoreError.corruptRecord(id) }
        return QuestionUse(
            sessionID: row["session_id"], questionID: id, wasHinted: row["was_hinted"], optionID: optionID,
            used: try moment(row, "used", in: id))
    }

    public func saveStarterQuestions(_ questions: [BankQuestion]) throws {
        try database.write { db in
            let saved = try Self.questions(db)
            let (known, current) = (Set(saved), Set(questions.map(\.id)))
            let encoder = JSONEncoder()
            // Usually nothing changed since the last launch.
            for question in questions where !known.contains(question) {
                let content = question.content
                try db.execute(sql: """
                    INSERT INTO bank_questions (id, topic_id, origin, is_retired, subtopic, prompt, options, key_id, hint,
                        explanation, sources) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    ON CONFLICT (id) DO UPDATE SET topic_id = excluded.topic_id, origin = excluded.origin,
                        is_retired = excluded.is_retired, subtopic = excluded.subtopic, prompt = excluded.prompt,
                        options = excluded.options, key_id = excluded.key_id, hint = excluded.hint,
                        explanation = excluded.explanation, sources = excluded.sources
                    """, arguments: [
                        question.id, question.topicID, question.origin.rawValue, question.isRetired, content.subtopic,
                        content.prompt, String(decoding: try encoder.encode(content.options), as: UTF8.self), content.keyID,
                        content.hint, content.explanation, String(decoding: try encoder.encode(content.sources), as: UTF8.self),
                    ])
            }
            for question in saved where question.origin == .starter && !question.isRetired && !current.contains(question.id) {
                try db.execute(sql: "UPDATE bank_questions SET is_retired = 1 WHERE id = ?", arguments: [question.id])
            }
        }
    }

    public func saveSession(_ session: PracticeSession, use: QuestionUse?) throws {
        try database.write { db in
            let (started, ended) = (session.started, session.ended)
            try db.execute(sql: """
                INSERT INTO bank_sessions (id, topic_id, minutes, is_review_only, active_ms, started_ms, started_zone,
                    started_day, ended_ms, ended_zone, ended_day) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT (id) DO UPDATE SET is_review_only = excluded.is_review_only, active_ms = excluded.active_ms,
                    ended_ms = excluded.ended_ms, ended_zone = excluded.ended_zone, ended_day = excluded.ended_day
                """, arguments: [
                    session.id, session.topicID, session.length.rawValue, session.isReviewOnly, session.activeMilliseconds,
                    started.millisecondsSince1970, started.timeZoneID, started.localDay.description,
                    ended?.millisecondsSince1970, ended?.timeZoneID, ended?.localDay.description,
                ])
            guard let use else { return }
            guard try Self.exists(db, "bank_questions", "id", use.questionID) else {
                throw StudyStoreError.unknownQuestion(use.questionID)
            }
            try db.execute(sql: """
                INSERT INTO bank_uses (session_id, question_id, was_hinted, option_id, used_ms, used_zone, used_day)
                VALUES (?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT (session_id, question_id) DO UPDATE SET was_hinted = excluded.was_hinted,
                    option_id = excluded.option_id, used_ms = excluded.used_ms, used_zone = excluded.used_zone,
                    used_day = excluded.used_day
                """, arguments: [
                    use.sessionID, use.questionID, use.wasHinted, use.optionID, use.used.millisecondsSince1970,
                    use.used.timeZoneID, use.used.localDay.description,
                ])
        }
    }

    public func setFlag(_ questionID: String, _ flagged: StudyMoment?) throws {
        try database.write { db in
            guard try Self.exists(db, "bank_questions", "id", questionID) else { throw StudyStoreError.unknownQuestion(questionID) }
            try db.execute(sql: "DELETE FROM bank_flags WHERE question_id = ?", arguments: [questionID])
            guard let flagged else { return }
            try db.execute(
                sql: "INSERT INTO bank_flags (question_id, flagged_ms, flagged_zone, flagged_day) VALUES (?, ?, ?, ?)",
                arguments: [questionID, flagged.millisecondsSince1970, flagged.timeZoneID, flagged.localDay.description])
        }
    }
}
