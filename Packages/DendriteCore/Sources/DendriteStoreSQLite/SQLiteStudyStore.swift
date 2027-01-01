import DendriteCore
import Foundation
import GRDB

public final class SQLiteStudyStore: StudyStore {
    let database: DatabaseQueue

    /// Opens or creates the file and migrates it to the current schema.
    public convenience init(path: String) throws {
        var configuration = Configuration()
        // Overwrite deleted content with zeros instead of leaving it in free pages.
        configuration.prepareDatabase { db in try db.execute(sql: "PRAGMA secure_delete = ON") }
        try self.init(migrating: DatabaseQueue(path: path, configuration: configuration))
    }

    init(migrating database: DatabaseQueue) throws {
        self.database = database
        guard try !database.read(Schema.migrator.hasBeenSuperseded) else {
            throw StudyStoreError.newerSchema
        }
        try Schema.migrator.migrate(database)
    }

    func close() { try? database.close() }

    // MARK: Reading

    public func snapshot() throws -> StudySnapshot { try database.read(Self.snapshot) }

    static func snapshot(_ db: Database) throws -> StudySnapshot {
        let topics = try Row.fetchAll(db, sql: "SELECT * FROM topics ORDER BY position").map { row in
            Topic(
                id: row["id"], aliases: try Self.strings(row["aliases"]),
                sectionTags: try Self.strings(row["section_tags"]))
        }
        let edges = try Row.fetchAll(db, sql: "SELECT * FROM edges ORDER BY position").map { row in
            TopicEdge(from: row["from_id"], predicate: row["predicate"], to: row["to_id"])
        }
        let cards = try Row.fetchAll(db, sql: "SELECT * FROM review_cards ORDER BY rowid").map { row in
            let id: String = row["id"]
            return ReviewCard(
                id: id, topicID: row["topic_id"],
                direction: try Self.value(row["direction"], in: id), skill: row["skill"])
        }
        let observations = try Row.fetchAll(db, sql: """
            SELECT * FROM study_events LEFT JOIN attempts ON attempts.event_id = study_events.id
            ORDER BY study_events.sequence
            """).map(Self.observation)
        return StudySnapshot(
            curriculum: Curriculum(topics: topics, edges: edges), cards: cards, observations: observations)
    }

    private static func observation(_ row: Row) throws -> StudyObservation {
        let id: String = row["id"]
        let body: StudyObservation.Body
        switch row["kind"] as String {
        case "exposure": body = .exposure
        case "retraction": body = .retraction
        case "drawing":
            guard let itemID: String = row["drawing_item_id"] else { throw StudyStoreError.corruptRecord(id) }
            body = .drawingSelfGrade(itemID: itemID, grade: try value(row["drawing_grade"], in: id))
        case "attempt":
            guard let itemID: String = row["item_id"] else { throw StudyStoreError.corruptRecord(id) }
            let response: AttemptResponse
            switch row["response"] as String {
            case "skipped": response = .skipped
            case "revealed": response = .revealed
            case "answered":
                guard let optionID: String = row["option_id"], let isCorrect: Bool = row["is_correct"] else {
                    throw StudyStoreError.corruptRecord(id)
                }
                response = .answered(
                    optionID: optionID, isCorrect: isCorrect, assistance: try value(row["assistance"], in: id))
            default: throw StudyStoreError.corruptRecord(id)
            }
            let confidence: String? = row["confidence"]
            body = .attempt(Attempt(
                itemID: itemID, cardID: row["card_id"], skill: row["skill"], format: row["format"],
                response: response, confidence: try confidence.map { try value($0, in: id) }))
        default: throw StudyStoreError.corruptRecord(id)
        }
        return StudyObservation(
            id: id, topicID: row["topic_id"], source: try value(row["source"], in: id),
            occurred: try moment(row, "occurred", in: id), recorded: try moment(row, "recorded", in: id),
            body: body, corrects: row["corrects_id"])
    }

    static func moment(_ row: Row, _ prefix: String, in id: String) throws -> StudyMoment {
        guard let day = LocalDay(row["\(prefix)_day"] as String) else { throw StudyStoreError.corruptRecord(id) }
        return StudyMoment(
            millisecondsSince1970: row["\(prefix)_ms"], timeZoneID: row["\(prefix)_zone"], localDay: day)
    }

    static func value<T: RawRepresentable<String>>(_ raw: String?, in id: String) throws -> T {
        guard let value = raw.flatMap(T.init(rawValue:)) else { throw StudyStoreError.corruptRecord(id) }
        return value
    }

    private static func strings(_ json: String) throws -> [String] {
        try JSONDecoder().decode([String].self, from: Data(json.utf8))
    }

    private static func json(_ strings: [String]) throws -> String {
        String(decoding: try JSONEncoder().encode(strings), as: UTF8.self)
    }

    // MARK: Writing. `database.write` wraps each call in a transaction and rolls back on a throw.

    public func saveCurriculum(_ curriculum: Curriculum) throws {
        try database.write { db in
            var topicIDs: Set<String> = []
            for topic in curriculum.topics where !topicIDs.insert(topic.id).inserted {
                throw StudyStoreError.duplicateID(topic.id)
            }
            try db.execute(sql: "DELETE FROM edges")
            for id in try String.fetchAll(db, sql: "SELECT id FROM topics") where !topicIDs.contains(id) {
                guard try !Self.exists(db, "review_cards", "topic_id", id),
                      try !Self.exists(db, "study_events", "topic_id", id)
                else { throw StudyStoreError.topicInUse(id) }
                try db.execute(sql: "DELETE FROM topics WHERE id = ?", arguments: [id])
            }
            for (position, topic) in curriculum.topics.enumerated() {
                try db.execute(sql: """
                    INSERT INTO topics (id, position, aliases, section_tags) VALUES (?, ?, ?, ?)
                    ON CONFLICT (id) DO UPDATE SET position = excluded.position,
                        aliases = excluded.aliases, section_tags = excluded.section_tags
                    """, arguments: [
                        topic.id, position, try Self.json(topic.aliases), try Self.json(topic.sectionTags),
                    ])
            }
            var edges: Set<TopicEdge> = []
            for (position, edge) in curriculum.edges.enumerated() {
                for id in [edge.from, edge.to] where !topicIDs.contains(id) {
                    throw StudyStoreError.unknownTopic(id)
                }
                guard edges.insert(edge).inserted else { throw StudyStoreError.duplicateID("\(edge)") }
                try db.execute(
                    sql: "INSERT INTO edges (from_id, predicate, to_id, position) VALUES (?, ?, ?, ?)",
                    arguments: [edge.from, edge.predicate, edge.to, position])
            }
        }
    }

    public func saveCards(_ cards: [ReviewCard]) throws {
        try database.write { db in
            for card in cards {
                guard try Self.exists(db, "topics", "id", card.topicID) else {
                    throw StudyStoreError.unknownTopic(card.topicID)
                }
                try db.execute(sql: """
                    INSERT INTO review_cards (id, topic_id, direction, skill) VALUES (?, ?, ?, ?)
                    ON CONFLICT (id) DO UPDATE SET topic_id = excluded.topic_id,
                        direction = excluded.direction, skill = excluded.skill
                    """, arguments: [card.id, card.topicID, card.direction.rawValue, card.skill])
            }
        }
    }

    public func append(_ observations: [StudyObservation], with setting: SettingChange?) throws {
        try database.write { db in
            for observation in observations { try Self.insert(observation, db) }
            if let setting { try Self.save(setting, db) }
        }
    }

    private static func insert(_ observation: StudyObservation, _ db: Database) throws {
        let id = observation.id
        guard try !exists(db, "study_events", "id", id) else { throw StudyStoreError.duplicateID(id) }
        guard try exists(db, "topics", "id", observation.topicID) else {
            throw StudyStoreError.unknownTopic(observation.topicID)
        }
        if let target = observation.corrects {
            guard try exists(db, "study_events", "id", target) else {
                throw StudyStoreError.unknownObservation(target)
            }
        } else if observation.body == .retraction {
            throw StudyStoreError.retractionWithoutTarget(id)
        }

        var kind = "exposure"
        var drawingItemID: String?
        var drawingGrade: String?
        var attempt: Attempt?
        switch observation.body {
        case .exposure: break
        case .retraction: kind = "retraction"
        case .drawingSelfGrade(let itemID, let grade):
            kind = "drawing"
            drawingItemID = itemID
            drawingGrade = grade.rawValue
        case .attempt(let value):
            kind = "attempt"
            attempt = value
        }
        let occurred = observation.occurred, recorded = observation.recorded
        try db.execute(sql: """
            INSERT INTO study_events (id, topic_id, source, kind, occurred_ms, occurred_zone, occurred_day,
                recorded_ms, recorded_zone, recorded_day, corrects_id, drawing_item_id, drawing_grade)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            """, arguments: [
                id, observation.topicID, observation.source.rawValue, kind,
                occurred.millisecondsSince1970, occurred.timeZoneID, occurred.localDay.description,
                recorded.millisecondsSince1970, recorded.timeZoneID, recorded.localDay.description,
                observation.corrects, drawingItemID, drawingGrade,
            ])
        if let attempt { try insert(attempt, eventID: id, db) }
    }

    private static func insert(_ attempt: Attempt, eventID: String, _ db: Database) throws {
        if let cardID = attempt.cardID, try !exists(db, "review_cards", "id", cardID) {
            throw StudyStoreError.unknownCard(cardID)
        }
        var response = "skipped"
        var option: String?
        var correct: Bool?
        var help: String?
        switch attempt.response {
        case .skipped: break
        case .revealed: response = "revealed"
        case .answered(let optionID, let isCorrect, let assistance):
            response = "answered"
            option = optionID
            correct = isCorrect
            help = assistance.rawValue
        }
        try db.execute(sql: """
            INSERT INTO attempts (event_id, item_id, card_id, skill, format, response, option_id,
                is_correct, assistance, confidence)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            """, arguments: [
                eventID, attempt.itemID, attempt.cardID, attempt.skill, attempt.format, response, option,
                correct, help, attempt.confidence?.rawValue,
            ])
    }

    public func deleteObservation(id: String) throws {
        try database.write { db in
            guard try Self.exists(db, "study_events", "id", id) else {
                throw StudyStoreError.unknownObservation(id)
            }
            // Deleting the original cascades to its corrections and attempts.
            try db.execute(sql: """
                WITH RECURSIVE chain(id, corrects_id) AS (
                    SELECT id, corrects_id FROM study_events WHERE id = ?
                    UNION
                    SELECT e.id, e.corrects_id FROM study_events e JOIN chain ON e.id = chain.corrects_id
                )
                DELETE FROM study_events WHERE id = (SELECT id FROM chain WHERE corrects_id IS NULL)
                """, arguments: [id])
        }
    }

    public func deleteAll() throws {
        try database.write(Self.deleteEverything)
    }

    static func deleteEverything(_ db: Database) throws {
        for (table, _, _) in Schema.contents.reversed() { try db.execute(sql: "DELETE FROM \(table)") }
    }

    // MARK: Settings and messages

    public func setting(_ key: String) throws -> Data? {
        try database.read { try Data.fetchOne($0, sql: "SELECT value FROM settings WHERE key = ?", arguments: [key]) }
    }

    public func saveSetting(_ key: String, _ value: Data?) throws {
        try database.write { try Self.save((key, value), $0) }
    }

    public func saveSettings(_ settings: [SettingChange]) throws {
        try database.write { db in for setting in settings { try Self.save(setting, db) } }
    }

    static func save(_ setting: SettingChange, _ db: Database) throws {
        if let value = setting.value {
            try db.execute(sql: """
                INSERT INTO settings (key, value) VALUES (?, ?)
                ON CONFLICT (key) DO UPDATE SET value = excluded.value
                """, arguments: [setting.key, value])
        } else {
            try db.execute(sql: "DELETE FROM settings WHERE key = ?", arguments: [setting.key])
        }
    }

    public func messages(in conversationID: String) throws -> [ChatMessage] {
        try database.read { db in
            try Row.fetchAll(
                db, sql: "SELECT * FROM messages WHERE conversation_id = ? ORDER BY sequence", arguments: [conversationID]
            ).map(Self.message)
        }
    }

    static func message(_ row: Row) throws -> ChatMessage {
        let id: String = row["id"]
        return ChatMessage(
            id: id, conversationID: row["conversation_id"], role: try value(row["role"], in: id),
            text: row["text"], status: try value(row["status"], in: id), sent: try moment(row, "sent", in: id))
    }

    public func saveMessages(_ messages: [ChatMessage]) throws {
        try database.write { db in
            for message in messages {
                try db.execute(sql: """
                    INSERT INTO messages (id, conversation_id, role, text, status, sent_ms, sent_zone, sent_day)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?)
                    ON CONFLICT (id) DO UPDATE SET text = excluded.text, status = excluded.status
                    """, arguments: [
                        message.id, message.conversationID, message.role.rawValue, message.text,
                        message.status.rawValue, message.sent.millisecondsSince1970, message.sent.timeZoneID,
                        message.sent.localDay.description,
                    ])
            }
        }
    }

    public func deleteMessages(in conversationID: String) throws {
        try database.write { try $0.execute(sql: "DELETE FROM messages WHERE conversation_id = ?", arguments: [conversationID]) }
    }

    /// `table` and `column` are always literals from this file.
    static func exists(_ db: Database, _ table: String, _ column: String, _ id: String) throws -> Bool {
        try Bool.fetchOne(
            db, sql: "SELECT EXISTS(SELECT 1 FROM \(table) WHERE \(column) = ?)", arguments: [id])!
    }
}
