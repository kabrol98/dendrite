import DendriteCore
import Foundation
import GRDB

extension SQLiteStudyStore {
    public func facts() throws -> FactRecord { try database.read(Self.facts) }

    /// A row that cannot be read is counted and left out, so it never stops the app, a backup or a restore.
    static func facts(_ db: Database) throws -> FactRecord {
        var record = FactRecord()
        for row in try Row.fetchAll(db, sql: "SELECT * FROM fact_reviews ORDER BY sequence") {
            if let review = review(row) { record.reviews.append(review) } else { record.unreadable += 1 }
        }
        for row in try Row.fetchAll(db, sql: "SELECT * FROM fact_marks ORDER BY rowid") {
            if let id: String = field(row, "card_id"), let mark = (field(row, "mark") as String?).flatMap(FactMark.init), (time(row, "marked") != nil || mark == .flagged) {
                // Hiding matters more than when, as for a question.
                record.set(mark, id, time(row, "marked") ?? BankSnapshot.unknownTime)
            } else {
                record.unreadable += 1
            }
        }
        return record
    }

    private static func review(_ row: Row) -> FactReview? {
        guard let id: String = field(row, "id"), let cardID: String = field(row, "card_id"), let moment = time(row, "reviewed") else { return nil }
        let response: FactReview.Response
        switch field(row, "kind") as String? {
        case "typed":
            guard let answer: String = field(row, "answer"), let isRight: Bool = field(row, "is_correct") else { return nil }
            response = !isRight && (field(row, "is_claimed") as Bool?) == true ? .claimed(answer) : .typed(answer, isRight: isRight)
        case "shown": response = .shown
        case "rated":
            guard let grade = (field(row, "grade") as String?).flatMap(SelfGrade.init) else { return nil }
            response = .rated(grade)
        default: return nil
        }
        return FactReview(id: id, cardID: cardID, response: response, moment: moment)
    }

    public func append(_ review: FactReview, with change: MarkChange?) throws {
        var kind = "shown", answer: String?, isRight: Bool?, isClaimed = false, grade: String?
        switch review.response {
        case .shown: break
        case .typed(let text, let value): (kind, answer, isRight) = ("typed", text, value)
        case .rated(let value): (kind, grade) = ("rated", value.rawValue)
        case .claimed(let text): (kind, answer, isRight, isClaimed) = ("typed", text, false, true)
        }
        try database.write { db in
            guard try !Self.exists(db, "fact_reviews", "id", review.id) else { throw StudyStoreError.duplicateID(review.id) }
            try db.execute(sql: """
                INSERT INTO fact_reviews (id, card_id, kind, answer, is_correct, is_claimed, grade, reviewed_ms, reviewed_zone, reviewed_day)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """, arguments: [
                    review.id, review.cardID, kind, answer, isRight, isClaimed, grade, review.moment.millisecondsSince1970, review.moment.timeZoneID,
                    review.moment.localDay.description,
                ])
            try Self.apply(change, db)
        }
    }

    public func setClaimed(_ isClaimed: Bool, _ reviewID: String, with change: MarkChange?) throws {
        try database.write { db in
            try db.execute(sql: "UPDATE fact_reviews SET is_claimed = ? WHERE id = ? AND kind = 'typed' AND is_correct = 0", arguments: [isClaimed, reviewID])
            guard db.changesCount == 1 else { throw StudyStoreError.unknownReview(reviewID) }
            try Self.apply(change, db)
        }
    }

    public func setMark(_ mark: FactMark, _ cardID: String, _ moment: StudyMoment?) throws {
        try database.write { try Self.apply((mark, cardID, moment), $0) }
    }

    private static func apply(_ change: MarkChange?, _ db: Database) throws {
        guard let change else { return }
        try db.execute(sql: "DELETE FROM fact_marks WHERE card_id = ? AND mark = ?", arguments: [change.cardID, change.mark.rawValue])
        guard let moment = change.at else { return }
        try db.execute(
            sql: "INSERT INTO fact_marks (card_id, mark, marked_ms, marked_zone, marked_day) VALUES (?, ?, ?, ?, ?)",
            arguments: [change.cardID, change.mark.rawValue, moment.millisecondsSince1970, moment.timeZoneID, moment.localDay.description])
    }
}
