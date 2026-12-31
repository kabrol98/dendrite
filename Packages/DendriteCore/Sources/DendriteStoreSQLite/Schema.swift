import GRDB

/// Shipped migrations are frozen. Add new ones; never edit these.
enum Schema {
    static let v1 = "v1-history"
    static let v2 = "v2-review-cards"
    static let v3 = "v3-settings-messages"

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
        return migrator
    }()
}
