import DendriteCore
import DendriteStoreSQLite
import Foundation
import SQLite3
import SwiftUI
import Testing
@testable import Dendrite

/// What is in the two shared files. Real database files with made-up records, each test in its own folder.
@MainActor final class ShareTests {
    let clock = StudyClock()
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    private var work: URL { folder.appending(path: "work") }
    private static let marker = "zzmarker"

    init() throws { try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: folder) }

    private func path(_ name: String) -> String { folder.appending(path: name).path(percentEncoded: false) }

    private func launch(_ name: String = "study") throws -> ScreenModels {
        ScreenModels(study: try StudyModel(
            store: SQLiteStudyStore(path: path(name)), deck: StudyModel.bundledDeck(), groups: StudyModel.bundledGroups(), starter: .demo(),
            factCards: CardLibrary.bundled(nil), now: { [clock] in clock.now }), account: Harness().app())
    }
    private func share(_ models: ScreenModels) -> ProgressShare {
        ProgressShare(study: models.practice.study, sessions: models.practice, plan: models.plan, exams: models.exams, folder: work)
    }
    private func read(_ files: SharedFiles) throws -> (text: String, json: String) {
        try (String(contentsOf: files.summary, encoding: .utf8), String(contentsOf: files.data, encoding: .utf8))
    }

    private func database(_ name: String) throws -> OpaquePointer {
        var database: OpaquePointer?
        try #require(sqlite3_open(path(name), &database) == SQLITE_OK)
        return try #require(database)
    }
    private func rows(_ db: OpaquePointer, _ sql: String) -> [[String]] {
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        #expect(sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, "\(sql)")
        var rows: [[String]] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            rows.append((0..<sqlite3_column_count(statement)).map { sqlite3_column_text(statement, $0).map { String(cString: $0) } ?? "" })
        }
        return rows
    }

    /// Some of everything, as a student would make it.
    private func study(_ models: ScreenModels) throws {
        let study = models.practice.study
        study.logLesson("Enzymes")
        models.practice.start("enzymes", .five)
        for isRight in [true, false] {
            let question = try #require(models.practice.question)
            models.practice.answer(isRight ? question.content.keyID : question.content.options.first { $0.id != question.content.keyID }!.id)
            models.practice.next()
        }
        models.practice.hide(try #require(models.practice.question).id)
        models.practice.finish()
        topicSession(study, .code).answer()
        topicSession(study, .draw).answerAndMoveOn()
        let fact = try #require(study.factCards?.cards.first)
        #expect(study.setMark(.flagged, fact.id, true))
        models.exams.add("Trial", on: clock.now.localDay)
        let exam = try #require(models.exams.exams.first)
        for reason in [MistakeReason.didNotKnow, .didNotKnow, .misread] {
            try study.store.saveMistake(
                DendriteCore.ExamMistake(id: UUID().uuidString, examID: exam.id, section: .bioBiochem, topicID: "enzymes", reason: reason, logged: clock.now),
                on: LoggedExam(id: exam.id, name: exam.name, day: exam.day))
        }
    }

    @Test func noneOfTheExcludedTextGetsIntoEitherFile() throws {
        let m = Self.marker
        try study(launch())
        let fact = try #require(CardLibrary.bundled(nil)?.cards.last)
        let time = "1798660800000, '\(m)', '2026-12-30'"
        let db = try database("study")
        let sql = """
            INSERT INTO topics VALUES ('user.\(m)', 900, '["\(m) title"]', '["\(m)"]');
            INSERT INTO edges VALUES ('user.\(m)', '\(m)', 'translation', 900);
            INSERT INTO review_cards VALUES ('\(m).card', 'user.\(m)', 'forward', '\(m)');
            INSERT INTO study_events (id, topic_id, source, kind, occurred_ms, occurred_zone, occurred_day, recorded_ms, recorded_zone, recorded_day, drawing_item_id, drawing_grade) VALUES
                ('\(m).1', 'user.\(m)', 'studentLog', 'exposure', \(time), \(time), NULL, NULL),
                ('\(m).2', 'user.\(m)', 'practice', 'attempt', \(time), \(time), NULL, NULL),
                ('\(m).3', 'user.\(m)', 'practice', 'drawing', \(time), \(time), '\(m)', 'matched'),
                ('\(m).4', 'user.\(m)', 'tutor', 'attempt', \(time), \(time), NULL, NULL);
            INSERT INTO attempts (event_id, item_id, card_id, skill, format, response, option_id, is_correct, assistance) VALUES
                ('\(m).2', '\(m)', '\(m).card', '\(m)', '\(m)', 'answered', '\(m) typed', 1, 'none'),
                ('\(m).4', '\(m)', NULL, '\(m)', '\(m)', 'answered', '\(m) typed', 0, 'hint');
            DELETE FROM settings;
            INSERT INTO settings VALUES
                ('preferences', CAST('{"tutorName":"\(m)","style":"coach","examDay":"2027-05-01"}' AS BLOB)),
                ('exam.plan', CAST('{"version":1,"exams":[{"id":"\(m)","name":"\(m)","day":"2027-02-01","goals":[{"id":"\(m)","title":"\(m)","why":"\(m)","isTicked":false,"isDismissed":false}]}]}' AS BLOB)),
                ('draft.\(m)', CAST('"\(m)"' AS BLOB)), ('ink.\(m)', CAST('\(m)' AS BLOB)), ('mistake.drafts', CAST('{"\(m)":"\(m)"}' AS BLOB)), ('\(m)', CAST('\(m)' AS BLOB));
            INSERT INTO messages (id, conversation_id, role, text, status, sent_ms, sent_zone, sent_day) VALUES ('\(m)', '\(m)', 'student', '\(m) chat', 'complete', \(time));
            INSERT INTO bank_questions SELECT '\(m).q', topic_id, 'generated', 0, '\(m)', '\(m)', options, key_id, '\(m)', '\(m)', sources FROM bank_questions LIMIT 1;
            INSERT INTO bank_questions SELECT '\(m).old', topic_id, 'starter', 1, '\(m)', '\(m)', options, key_id, '\(m)', '\(m)', sources FROM bank_questions LIMIT 1;
            UPDATE bank_questions SET hint = '\(m)', explanation = '\(m)', subtopic = '\(m)';
            INSERT INTO bank_flags VALUES ('\(m).old', \(time));
            INSERT INTO bank_sessions VALUES ('\(m)', '\(m)', 5, 0, 60000, \(time), \(time));
            INSERT INTO bank_uses (session_id, question_id, was_hinted, option_id, used_ms, used_zone, used_day) SELECT '\(m)', id, 0, 'a', \(time) FROM bank_questions WHERE origin = 'starter' AND is_retired = 0 LIMIT 1;
            INSERT INTO fact_reviews (id, card_id, kind, answer, is_correct, is_claimed, grade, reviewed_ms, reviewed_zone, reviewed_day) VALUES
                ('\(m).1', '\(fact.id)', 'typed', '\(m) typed', 0, 1, NULL, \(time)), ('\(m).2', '\(m)', 'typed', '\(m) typed', 0, 0, NULL, \(time));
            INSERT INTO fact_marks VALUES ('\(m)', 'flagged', \(time)), ('\(m)', 'known', \(time));
            INSERT INTO mistake_exams VALUES ('\(m)', '\(m) exam', '2026-12-29');
            INSERT INTO mistake_entries (id, exam_id, section, topic_id, reason, note, logged_ms, logged_zone, logged_day) VALUES
                ('\(m).1', '\(m)', 'BB', 'enzymes', 'misread', '\(m) note', \(time)), ('\(m).2', '\(m)', 'BB', 'user.\(m)', 'misread', '\(m) note', \(time));
            """
        #expect(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK, "\(String(cString: sqlite3_errmsg(db)))")
        // A new table must be filled here too.
        let tables = rows(db, "SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%' AND name != 'grdb_migrations'").map(\.[0])
        #expect(tables.count > 10)
        for table in tables { #expect(rows(db, "SELECT * FROM \(table)").joined().contains { $0.contains(m) }, "\(table) has no marker") }
        sqlite3_close(db)

        let models = try launch(), share = share(models)
        #expect(models.practice.study.preferences.tutorName == m && models.exams.exams.count == 1 && models.exams.mistakes.log.mistakes.count == 5)
        share.prepare()
        let (text, json) = try read(#require(share.files))
        #expect(!text.lowercased().contains(m) && !json.lowercased().contains(m))
        #expect(!text.contains("2027-05-01") && !json.contains("2027-05-01") && !json.contains("Trial") && !text.contains("Trial"))
        // The records themselves are there.
        #expect(share.progress.examMistakes.count == 5 && share.progress.features.factCardAnswers == 2 && share.progress.loggedLessons.count == 2)
        #expect(share.progress.answers.contains { $0.item == fact.id && $0.result == .saidItWasRight })
    }

    /// Only these names may be in the data file. Adding one means changing what the screen and the docs say.
    @Test func theDataFileHasOnlyTheAllowedFields() throws {
        let models = try launch()
        try study(models)
        let share = share(try launch())
        share.setNote("The key looks off", on: try #require(share.progress.flagged.first).id)
        share.prepare()
        let object = try JSONSerialization.jsonObject(with: Data(contentsOf: #require(share.files).data))
        var found: Set<String> = []
        func walk(_ value: Any, _ place: String) {
            if let object = value as? [String: Any] { for (key, value) in object { found.insert(place + key); walk(value, place + key + ".") } }
            if let list = value as? [Any] { list.forEach { walk($0, place) } }
        }
        walk(object, "")
        #expect(found == [
            "version", "appVersion", "madeOn", "daysUsed", "firstDay", "lastDay", "studySessionSeconds", "cardsDue", "questionsDue", "unreadableRecords",
            "features", "features.factCardAnswers", "features.structureCardAnswers", "features.drawingsRated", "features.lessonAnswers", "features.studySessions",
            "features.lessonsLogged", "features.examMistakesLogged", "features.practiceExamsPlanned", "features.cardsMarkedKnown", "features.questionsAddedByChatGPT",
            "topics", "topics.id", "topics.name", "topics.label", "topics.questionsRight", "topics.questionsAnswered", "topics.cardsRight", "topics.cardsAnswered",
            "answers", "answers.day", "answers.kind", "answers.topic", "answers.item", "answers.result",
            "sessions", "sessions.day", "sessions.topic", "sessions.minutesChosen", "sessions.secondsSpent", "sessions.isFinished",
            "loggedLessons", "loggedLessons.day", "loggedLessons.topic",
            "examMistakes", "examMistakes.exam", "examMistakes.section", "examMistakes.topic", "examMistakes.reason",
            "flagged", "flagged.id", "flagged.kind", "flagged.question", "flagged.note",
        ])
    }

    @Test func theSummarySaysWhatTheRecordsSay() throws {
        try study(launch())
        let models = try launch(), share = share(models), progress = share.progress
        #expect(progress.daysUsed == 1 && progress.firstDay == "2026-12-30" && progress.lastDay == "2026-12-30")
        #expect(progress.answers.map(\.kind).filter { $0 == .question }.count == 2 && progress.answers.count == 4)
        #expect(progress.features.studySessions == 1 && progress.features.drawingsRated == 1 && progress.features.structureCardAnswers == 1)
        let enzymes = try #require(progress.topics.first { $0.id == "enzymes" })
        #expect(enzymes.questionsRight == 1 && enzymes.questionsAnswered == 2)
        #expect(progress.flagged.map(\.kind) == [.question, .factCard])
        let question = progress.flagged[0], text = progress.text
        #expect(text.contains("Days used: 1 (2026-12-30)") && text.contains("\(enzymes.name): 1 of 2 questions right"))
        #expect(text.contains("\(enzymes.name): Didn’t know it (2), Misread it (1)"))
        #expect(text.contains("\(question.id): \(question.question)") && text.contains("Not used yet: ") && !text.contains("Note:"))

        share.setNote("  The key looks off ", on: question.id)
        share.prepare()
        let files = try read(#require(share.files))
        #expect(files.text == share.progress.text && files.text.contains("Note: The key looks off\n") && files.json.contains("\"note\" : \"The key looks off\""))
        // The note is still there the next time, and goes with an item that is brought back.
        let later = try launch()
        #expect(self.share(later).note(on: question.id) == "  The key looks off ")
        later.practice.bringBack(question.id)
        #expect(!self.share(later).progress.text.contains("The key looks off"))
    }

    @Test func nothingYetStillMakesBothFiles() throws {
        let share = share(try launch())
        share.prepare()
        let (text, json) = try read(#require(share.files))
        #expect(text.contains("No study records yet.") && share.progress.answers.isEmpty && share.progress.daysUsed == 0)
        #expect(json.contains("\"version\" : 1"))
    }

    @Test func aRestoredBackupSharesTheSame() async throws {
        let old = try launch("old")
        try study(old)
        let before = share(try launch("old")).progress
        let saving = BackupModel(study: old.practice.study, folder: folder.appending(path: "backups"))
        await saving.prepare()
        let new = try launch("new"), model = BackupModel(study: new.practice.study, folder: folder.appending(path: "backups"))
        await model.open(.success(try #require(saving.document).url))
        model.restore()
        #expect(new.practice.study.generation == 1)
        #expect(try share(launch("new")).progress == before)
    }

    @Test func theFilesGoAwayAfterSharing() throws {
        let share = share(try launch())
        func left() throws -> Int { try FileManager.default.contentsOfDirectory(atPath: work.path(percentEncoded: false)).count }
        for shared in [true, false] {
            share.prepare()
            #expect(try left() == 1 && share.files != nil)
            share.finish(shared: shared)
            #expect(try left() == 0 && (share.notice != nil) == shared)
        }
    }
}
