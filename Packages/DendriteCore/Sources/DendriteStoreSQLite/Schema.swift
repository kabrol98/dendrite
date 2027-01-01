import GRDB

/// Shipped migrations are frozen. Add new ones; never edit these.
enum Schema {
    static let v1 = "v1-history"
    static let v2 = "v2-review-cards"
    static let v3 = "v3-settings-messages"
    static let v4 = "v4-question-bank"
    static let v5 = "v5-fact-cards"
    static let v6 = "v6-exam-mistakes"
    /// 7, 8 and 10 belong to other work. Each of these only adds its own tables, so they can be applied in any order.
    static let v9 = "v9-passages"
    static let v10 = "v10-timed-sections"

    /// Every table a restore copies, parents first, with the order its rows must keep.
    /// `sequence` is left out: the live file numbers the rows again.
    static let contents: [(table: String, columns: [String], order: String)] = [
        ("topics", ["id", "position", "aliases", "section_tags"], "position"),
        ("edges", ["from_id", "predicate", "to_id", "position"], "position"),
        ("review_cards", ["id", "topic_id", "direction", "skill"], "rowid"),
        ("study_events", [
            "id", "topic_id", "source", "kind", "occurred_ms", "occurred_zone", "occurred_day", "recorded_ms",
            "recorded_zone", "recorded_day", "corrects_id", "drawing_item_id", "drawing_grade",
        ], "sequence"),
        ("attempts", [
            "event_id", "item_id", "card_id", "skill", "format", "response", "option_id", "is_correct", "assistance",
            "confidence",
        ], "rowid"),
        ("settings", ["key", "value"], "rowid"),
        ("messages", [
            "id", "conversation_id", "role", "text", "status", "sent_ms", "sent_zone", "sent_day",
        ], "sequence"),
        ("bank_questions", [
            "id", "topic_id", "origin", "is_retired", "subtopic", "prompt", "options", "key_id", "hint", "explanation",
            "sources",
        ], "rowid"),
        ("bank_flags", ["question_id", "flagged_ms", "flagged_zone", "flagged_day"], "rowid"),
        ("bank_sessions", [
            "id", "topic_id", "minutes", "is_review_only", "active_ms", "started_ms", "started_zone", "started_day",
            "ended_ms", "ended_zone", "ended_day",
        ], "rowid"),
        ("bank_uses", [
            "session_id", "question_id", "was_hinted", "option_id", "used_ms", "used_zone", "used_day",
        ], "sequence"),
        ("fact_reviews", [
            "id", "card_id", "kind", "answer", "is_correct", "is_claimed", "grade", "reviewed_ms", "reviewed_zone", "reviewed_day",
        ], "sequence"),
        ("fact_marks", ["card_id", "mark", "marked_ms", "marked_zone", "marked_day"], "rowid"),
        ("mistake_exams", ["id", "name", "day"], "rowid"),
        ("mistake_entries", [
            "id", "exam_id", "section", "topic_id", "reason", "note", "logged_ms", "logged_zone", "logged_day",
        ], "sequence"),
        ("passage_sessions", [
            "id", "kind", "section", "limit_ms", "active_ms", "started_ms", "started_zone", "started_day", "ended_ms",
            "ended_zone", "ended_day",
        ], "rowid"),
        ("passage_marks", ["session_id", "question_id", "active_ms", "is_flagged", "reason"], "rowid"),
        ("passage_uses", [
            "session_id", "passage_id", "question_id", "was_hinted", "option_id", "used_ms", "used_zone", "used_day",
        ], "sequence"),
        ("passage_flags", ["question_id", "flagged_ms", "flagged_zone", "flagged_day"], "rowid"),
    ]

    static let migrator: DatabaseMigrator = {
        var migrator = DatabaseMigrator()
        migrator.registerMigration(v1) { db in
            try db.execute(sql: """
                CREATE TABLE topics (
                    id TEXT PRIMARY KEY NOT NULL,
                    position INTEGER NOT NULL,
                    aliases TEXT NOT NULL,
                    section_tags TEXT NOT NULL
                );
                CREATE TABLE edges (
                    from_id TEXT NOT NULL REFERENCES topics(id),
                    predicate TEXT NOT NULL,
                    to_id TEXT NOT NULL REFERENCES topics(id),
                    position INTEGER NOT NULL,
                    PRIMARY KEY (from_id, predicate, to_id)
                );
                CREATE TABLE study_events (
                    sequence INTEGER PRIMARY KEY,
                    id TEXT NOT NULL UNIQUE,
                    topic_id TEXT NOT NULL REFERENCES topics(id),
                    source TEXT NOT NULL,
                    kind TEXT NOT NULL,
                    occurred_ms INTEGER NOT NULL,
                    occurred_zone TEXT NOT NULL,
                    occurred_day TEXT NOT NULL,
                    recorded_ms INTEGER NOT NULL,
                    recorded_zone TEXT NOT NULL,
                    recorded_day TEXT NOT NULL,
                    corrects_id TEXT REFERENCES study_events(id) ON DELETE CASCADE,
                    drawing_item_id TEXT,
                    drawing_grade TEXT
                );
                CREATE INDEX study_events_topic ON study_events(topic_id);
                CREATE INDEX study_events_corrects ON study_events(corrects_id);
                CREATE TABLE attempts (
                    event_id TEXT PRIMARY KEY NOT NULL REFERENCES study_events(id) ON DELETE CASCADE,
                    item_id TEXT NOT NULL,
                    skill TEXT NOT NULL,
                    format TEXT NOT NULL,
                    response TEXT NOT NULL,
                    option_id TEXT,
                    is_correct INTEGER,
                    assistance TEXT,
                    confidence TEXT
                );
                """)
        }
        migrator.registerMigration(v2) { db in
            try db.execute(sql: """
                CREATE TABLE review_cards (
                    id TEXT PRIMARY KEY NOT NULL,
                    topic_id TEXT NOT NULL REFERENCES topics(id),
                    direction TEXT NOT NULL,
                    skill TEXT NOT NULL
                );
                ALTER TABLE attempts ADD COLUMN card_id TEXT REFERENCES review_cards(id);
                CREATE INDEX attempts_card ON attempts(card_id);
                """)
        }
        migrator.registerMigration(v3) { db in
            try db.execute(sql: """
                CREATE TABLE settings (key TEXT PRIMARY KEY NOT NULL, value BLOB NOT NULL);
                CREATE TABLE messages (
                    sequence INTEGER PRIMARY KEY,
                    id TEXT NOT NULL UNIQUE,
                    conversation_id TEXT NOT NULL,
                    role TEXT NOT NULL,
                    text TEXT NOT NULL,
                    status TEXT NOT NULL,
                    sent_ms INTEGER NOT NULL,
                    sent_zone TEXT NOT NULL,
                    sent_day TEXT NOT NULL
                );
                CREATE INDEX messages_conversation ON messages(conversation_id);
                """)
        }
        // `topic_id` is a syllabus ID here, not a row in `topics`, which holds the topics the student can edit.
        // Whether an answer was right is worked out from `key_id`, so a corrected key corrects old results too.
        migrator.registerMigration(v4) { db in
            try db.execute(sql: """
                CREATE TABLE bank_questions (
                    id TEXT PRIMARY KEY NOT NULL,
                    topic_id TEXT NOT NULL,
                    origin TEXT NOT NULL,
                    is_retired INTEGER NOT NULL,
                    subtopic TEXT NOT NULL,
                    prompt TEXT NOT NULL,
                    options TEXT NOT NULL,
                    key_id TEXT NOT NULL,
                    hint TEXT NOT NULL,
                    explanation TEXT NOT NULL,
                    sources TEXT NOT NULL
                );
                CREATE TABLE bank_flags (
                    question_id TEXT PRIMARY KEY NOT NULL REFERENCES bank_questions(id),
                    flagged_ms INTEGER NOT NULL,
                    flagged_zone TEXT NOT NULL,
                    flagged_day TEXT NOT NULL
                );
                CREATE TABLE bank_sessions (
                    id TEXT PRIMARY KEY NOT NULL,
                    topic_id TEXT NOT NULL,
                    minutes INTEGER NOT NULL,
                    is_review_only INTEGER NOT NULL,
                    active_ms INTEGER NOT NULL,
                    started_ms INTEGER NOT NULL,
                    started_zone TEXT NOT NULL,
                    started_day TEXT NOT NULL,
                    ended_ms INTEGER,
                    ended_zone TEXT,
                    ended_day TEXT
                );
                CREATE TABLE bank_uses (
                    sequence INTEGER PRIMARY KEY,
                    session_id TEXT NOT NULL REFERENCES bank_sessions(id),
                    question_id TEXT NOT NULL REFERENCES bank_questions(id),
                    was_hinted INTEGER NOT NULL,
                    option_id TEXT,
                    used_ms INTEGER NOT NULL,
                    used_zone TEXT NOT NULL,
                    used_day TEXT NOT NULL,
                    UNIQUE (session_id, question_id)
                );
                CREATE INDEX bank_uses_question ON bank_uses(question_id);
                """)
        }
        // `card_id` is a card that ships with the app, so there is no table to refer to.
        migrator.registerMigration(v5) { db in
            try db.execute(sql: """
                CREATE TABLE fact_reviews (
                    sequence INTEGER PRIMARY KEY,
                    id TEXT NOT NULL UNIQUE,
                    card_id TEXT NOT NULL,
                    kind TEXT NOT NULL,
                    answer TEXT,
                    is_correct INTEGER,
                    is_claimed INTEGER NOT NULL DEFAULT 0,
                    grade TEXT,
                    reviewed_ms INTEGER NOT NULL,
                    reviewed_zone TEXT NOT NULL,
                    reviewed_day TEXT NOT NULL
                );
                CREATE TABLE fact_marks (
                    card_id TEXT NOT NULL,
                    mark TEXT NOT NULL,
                    marked_ms INTEGER NOT NULL,
                    marked_zone TEXT NOT NULL,
                    marked_day TEXT NOT NULL,
                    PRIMARY KEY (card_id, mark)
                );
                """)
        }
        // Uses nothing from v5, and either can be applied first.
        migrator.registerMigration(v6, migrate: createMistakes)
        migrator.registerMigration(v9, migrate: createPassages)
        migrator.registerMigration(v10, migrate: createPassageMarks)
        return migrator
    }()
}
