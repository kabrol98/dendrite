import DendriteCore
import Foundation
import GRDB

extension SQLiteStudyStore {
    public func bank() throws -> BankSnapshot { try database.read(Self.bank) }

    /// A row that cannot be read is counted and left out, so it never stops the app, a backup or a restore.
    static func bank(_ db: Database) throws -> BankSnapshot {
        var bank = BankSnapshot()
        func read<T>(_ table: String, by order: String = "rowid", _ make: (Row) -> T?) throws -> [T] {
            let rows = try Row.fetchAll(db, sql: "SELECT * FROM \(table) ORDER BY \(order)"), made = rows.compactMap(make)
            bank.unreadable += rows.count - made.count
            return made
        }
        bank.questions = try read("bank_questions", question)
        for (id, moment) in try read("bank_flags", flag) { bank.flags[id] = moment }
        bank.sessions = try read("bank_sessions", session)
        bank.uses = try read("bank_uses", by: "sequence") { row in
            if let use = use(row) { return use }
            if let session: String = field(row, "session_id"), let id: String = field(row, "question_id") {
                bank.unreadableUses[session, default: []].insert(id)
            }
            return nil
        }
        return bank
    }

    /// `nil` for a missing value or one of another type, where GRDB's own subscript would stop the app.
    static func field<T: DatabaseValueConvertible>(_ row: Row, _ name: String) -> T? {
        T.fromDatabaseValue(row[name] as DatabaseValue)
    }

    static func time(_ row: Row, _ prefix: String) -> StudyMoment? {
        guard let milliseconds: Int64 = field(row, prefix + "_ms"), years.contains(milliseconds),
            let zone: String = field(row, prefix + "_zone"), let text: String = field(row, prefix + "_day"), let day = LocalDay(text)
        else { return nil }
        return StudyMoment(millisecondsSince1970: milliseconds, timeZoneID: zone, localDay: day)
    }

    private static func question(_ row: Row) -> BankQuestion? {
        func json<T: Decodable>(_ name: String) -> T? {
            (field(row, name) as String?).flatMap { try? JSONDecoder().decode(T.self, from: Data($0.utf8)) }
        }
        guard let id: String = field(row, "id"), let topicID: String = field(row, "topic_id"),
            let origin = (field(row, "origin") as String?).flatMap(BankQuestion.Origin.init), let isRetired: Bool = field(row, "is_retired"),
            let subtopic: String = field(row, "subtopic"), let prompt: String = field(row, "prompt"),
            let options: [SessionOption] = json("options"), let keyID: String = field(row, "key_id"),
            let hint: String = field(row, "hint"), let explanation: String = field(row, "explanation"),
            let sources: [SessionSource] = json("sources")
        else { return nil }
        let content = SessionQuestion(
            id: id, subtopic: subtopic, prompt: prompt, options: options, keyID: keyID, hint: hint, explanation: explanation, sources: sources)
        return BankQuestion(topicID: topicID, origin: origin, content: content, isRetired: isRetired)
    }

    static func flag(_ row: Row) -> (String, StudyMoment)? {
        guard let id: String = field(row, "question_id") else { return nil }
        // Hiding matters more than when, so a bad time does not bring the question back.
        return (id, time(row, "flagged") ?? BankSnapshot.unknownTime)
    }

    private static func session(_ row: Row) -> PracticeSession? {
        guard let id: String = field(row, "id"), let topicID: String = field(row, "topic_id"),
            let length = (field(row, "minutes") as Int?).flatMap(PracticeLength.init), let isReviewOnly: Bool = field(row, "is_review_only"),
            let active: Int64 = field(row, "active_ms"), (0...years.upperBound).contains(active), let started = time(row, "started")
        else { return nil }
        let ended = time(row, "ended")
        guard ended != nil || ["ended_ms", "ended_zone", "ended_day"].allSatisfy({ (row[$0] as DatabaseValue).isNull }) else { return nil }
        return PracticeSession(
            id: id, topicID: topicID, length: length, isReviewOnly: isReviewOnly, activeMilliseconds: Int(active), started: started, ended: ended)
    }

    static func use(_ row: Row) -> QuestionUse? {
        let optionID: String? = field(row, "option_id")
        guard let sessionID: String = field(row, "session_id"), let id: String = field(row, "question_id"),
            let wasHinted: Bool = field(row, "was_hinted"), let used = time(row, "used"),
            optionID.map(SessionScreen.optionIDs.contains) ?? (row["option_id"] as DatabaseValue).isNull
        else { return nil }
        return QuestionUse(sessionID: sessionID, questionID: id, wasHinted: wasHinted, optionID: optionID, used: used)
    }

    public func saveStarterQuestions(_ questions: [BankQuestion]) throws {
        try database.write { db in
            let saved = try Self.bank(db).questions
            let (known, current) = (Set(saved), Set(questions.map(\.id)))
            // Usually nothing changed since the last launch.
            for question in questions where !known.contains(question) {
                try Self.insert(db, question, """
                    ON CONFLICT (id) DO UPDATE SET topic_id = excluded.topic_id, origin = excluded.origin,
                        is_retired = excluded.is_retired, subtopic = excluded.subtopic, prompt = excluded.prompt,
                        options = excluded.options, key_id = excluded.key_id, hint = excluded.hint,
                        explanation = excluded.explanation, sources = excluded.sources
                    """)
            }
            for question in saved where question.origin == .starter && !question.isRetired && !current.contains(question.id) {
                try db.execute(sql: "UPDATE bank_questions SET is_retired = 1 WHERE id = ?", arguments: [question.id])
            }
        }
    }

    public func addGeneratedQuestions(_ questions: [SessionQuestion], topicID: String) throws -> [BankQuestion] {
        let new = try generated(questions, topicID: topicID)
        try database.write { db in
            for question in new {
                guard try !Self.exists(db, "bank_questions", "id", question.id) else { throw StudyStoreError.duplicateID(question.id) }
                try Self.insert(db, question)
            }
        }
        return new
    }

    private static func insert(_ db: Database, _ question: BankQuestion, _ onConflict: String = "") throws {
        let content = question.content, encoder = JSONEncoder()
        try db.execute(sql: """
            INSERT INTO bank_questions (id, topic_id, origin, is_retired, subtopic, prompt, options, key_id, hint,
                explanation, sources) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            \(onConflict)
            """, arguments: [
                question.id, question.topicID, question.origin.rawValue, question.isRetired, content.subtopic,
                content.prompt, String(decoding: try encoder.encode(content.options), as: UTF8.self), content.keyID,
                content.hint, content.explanation, String(decoding: try encoder.encode(content.sources), as: UTF8.self),
            ])
    }

    public func saveSession(_ session: PracticeSession, use: QuestionUse?, hiding flag: (questionID: String, at: StudyMoment)?, with settings: [SettingChange]) throws {
        try database.write { db in
            try Self.save(db, session)
            if let flag { try Self.setFlag(db, flag.questionID, flag.at) }
            if let use { try Self.save(db, use) }
            for setting in settings { try Self.save(setting, db) }
        }
    }

    public func startSession(_ session: PracticeSession, uses: [QuestionUse]) throws {
        try database.write { db in
            guard try !Self.exists(db, "bank_sessions", "id", session.id) else { throw StudyStoreError.duplicateID(session.id) }
            try Self.save(db, session)
            for use in uses { try Self.save(db, use) }
        }
    }

    private static func save(_ db: Database, _ session: PracticeSession) throws {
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
    }

    private static func save(_ db: Database, _ use: QuestionUse) throws {
        // A missed passage question can return in any session.
        if Passage.id(ofQuestion: use.questionID) != nil { return try savePassageUse(db, use) }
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

    public func setFlag(_ questionID: String, _ flagged: StudyMoment?) throws {
        try database.write { try Self.setFlag($0, questionID, flagged) }
    }

    static func setFlag(_ db: Database, _ questionID: String, _ flagged: StudyMoment?) throws {
        let isPassage = Passage.id(ofQuestion: questionID) != nil, table = isPassage ? "passage_flags" : "bank_flags"
        guard try isPassage || exists(db, "bank_questions", "id", questionID) else { throw StudyStoreError.unknownQuestion(questionID) }
        try db.execute(sql: "DELETE FROM \(table) WHERE question_id = ?", arguments: [questionID])
        guard let flagged else { return }
        try db.execute(
            sql: "INSERT INTO \(table) (question_id, flagged_ms, flagged_zone, flagged_day) VALUES (?, ?, ?, ?)",
            arguments: [questionID, flagged.millisecondsSince1970, flagged.timeZoneID, flagged.localDay.description])
    }
}
