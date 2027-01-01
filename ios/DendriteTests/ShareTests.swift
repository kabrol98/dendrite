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
        var starter = try StarterBank.demo()
        starter.addShippedPassages()
        return ScreenModels(study: try StudyModel(
            store: SQLiteStudyStore(path: path(name)), deck: StudyModel.bundledDeck(), groups: StudyModel.bundledGroups(), starter: starter,
            factCards: CardLibrary.bundled(nil), now: { [clock] in clock.now }), account: Harness().app())
    }
    private func share(_ models: ScreenModels) -> ProgressShare {
        ProgressShare(study: models.practice.study, sessions: models.practice, plan: models.plan, exams: models.exams, folder: work)
    }
    private func loaded(_ models: ScreenModels) async throws -> (share: ProgressShare, progress: SharedProgress) {
        let share = share(models)
        await share.load()
        return try (share, #require(share.progress))
    }
    private func read(_ files: SharedFiles) throws -> (text: String, json: String) {
        try (String(contentsOf: files.summary, encoding: .utf8), String(contentsOf: files.data, encoding: .utf8))
    }

    /// Zeros would look as if she had done nothing. The last one fails only after the app opened.
    @Test(arguments: [("passage_uses", true), ("bank_uses", true), ("fact_reviews", true), ("mistake_entries", true), ("passage_uses", false)])
    func nothingIsSharedWhileSomethingCannotBeRead(_ table: String, atLaunch: Bool) async throws {
        let store = try SQLiteStudyStore(path: path("study")), other = try database("study")
        defer { sqlite3_close(other) }
        func rename(_ from: String, _ to: String) throws { try #require(sqlite3_exec(other, "ALTER TABLE \(from) RENAME TO \(to)", nil, nil, nil) == SQLITE_OK) }
        if atLaunch { try rename(table, "away") }
        let study = try StudyModel(
            store: store, deck: StudyModel.bundledDeck(), groups: StudyModel.bundledGroups(), starter: StarterBank.demo(), factCards: CardLibrary.bundled(nil), now: { [clock] in clock.now })
        let models = ScreenModels(study: study, account: Harness().app()), share = share(models)
        if !atLaunch {
            await share.load()
            let isReady = share.canShare
            #expect(isReady)
            try rename(table, "away")
        }
        await share.load()
        await share.prepare()
        let isRefused = share.progress == nil && share.files == nil && !share.canShare
        #expect(isRefused)
        try rename("away", table)
        try await wait(for: "the answers") { !models.practice.isInTimedSection && !models.practice.isUnreadable }
        await share.load()
        let isReadyAgain = share.canShare
        #expect(isReadyAgain)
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

    /// The same rule as for her score, for a structure and a lesson's question.
    @Test func aRightAnswerJustAfterSeeingItSaysSo() async throws {
        let models = try launch(), study = models.practice.study, session = topicSession(study, .code), id = try #require(session.card).id
        let isSaved = study.discuss([id, "lesson.question"])
        #expect(isSaved)
        session.answer()
        study.record(Attempt(itemID: "lesson.question", skill: "recall", format: "choice", response: .answered(optionID: "a", isCorrect: true, assistance: .none)), topicID: "enzymes")
        study.record(Attempt(itemID: "lesson.question", skill: "recall", format: "choice", response: .answered(optionID: "b", isCorrect: false, assistance: .none)), topicID: "enzymes")
        clock.advance(days: 1)
        study.record(Attempt(itemID: "lesson.question", skill: "recall", format: "choice", response: .answered(optionID: "a", isCorrect: true, assistance: .none)), topicID: "enzymes")
        let answers = try await loaded(models).progress.answers
        let kinds = answers.map(\.kind.rawValue), results = answers.map(\.result.rawValue)
        #expect(kinds == ["structureCard", "lessonQuestion", "lessonQuestion", "lessonQuestion"])
        #expect(results == ["rightAfterSeeingIt", "rightAfterSeeingIt", "wrong", "right"])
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

    /// The label in the file is the one Progress shows, also after she went over what she missed.
    @Test func itsLabelsAreThoseOfProgress() async throws {
        let models = try launch()
        func answer(_ right: [Bool]) throws {
            for isRight in right {
                let question = try #require(models.practice.question)
                models.practice.answer(isRight ? question.content.keyID : question.content.options.first { $0.id != question.content.keyID }!.id)
                models.practice.next()
            }
            models.practice.finish()
            models.practice.closeReport()
        }
        models.practice.start("enzymes", .freestyle)
        try answer([true, true, false, false, false])
        let study = models.practice.study, library = try #require(study.factCards), under = library.syllabus.topics.filter { $0.parentID == "enzymes" }.map(\.id) + ["enzymes"]
        let card = try #require(study.cards.all.first { $0.fact?.typedItem != nil && $0.isCore && under.contains($0.topicID) })
        clock.advance(days: 1)
        #expect(models.practice.goOver([card.id]))
        models.session.start(topicID: card.topicID, cards: [card])
        models.session.text = try #require(card.fact?.typedItem?.acceptedAnswers.first)
        models.session.check()
        let standing = try #require(models.strengths.strengths?.standings.first { $0.id == "enzymes" })
        let topic = try #require(try await loaded(models).progress.topics.first { $0.id == "enzymes" })
        #expect(topic.label == standing.strength.title && topic.cardsAnswered == standing.cards.total && topic.cardsRight == standing.cards.correct && standing.cards.total == 0)
    }

    @Test func noneOfTheExcludedTextGetsIntoEitherFile() async throws {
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
                ('exam.scores', CAST('{"version":1,"results":[{"exam":"\(m)","name":"\(m)","day":"2027-02-01","sections":{"CP":131},"subjects":{"physics":{"right":737,"total":797}}}]}' AS BLOB)),
                ('exam.scoreDrafts', CAST('{"\(m)":{"sections":{"CP":"\(m)"},"right":{},"total":{}}}' AS BLOB)),
                ('draft.\(m)', CAST('"\(m)"' AS BLOB)), ('ink.\(m)', CAST('\(m)' AS BLOB)), ('mistake.drafts', CAST('{"\(m)":"\(m)"}' AS BLOB)), ('\(m)', CAST('\(m)' AS BLOB));
            INSERT INTO messages (id, conversation_id, role, text, status, sent_ms, sent_zone, sent_day) VALUES ('\(m)', '\(m)', 'student', '\(m) chat', 'complete', \(time));
            INSERT INTO bank_questions SELECT '\(m).q', topic_id, 'generated', 0, '\(m)', 'A question ChatGPT wrote', options, key_id, '\(m)', '\(m)', sources FROM bank_questions LIMIT 1;
            INSERT INTO bank_questions SELECT '\(m).old', topic_id, 'starter', 1, '\(m)', '\(m)', options, key_id, '\(m)', '\(m)', sources FROM bank_questions LIMIT 1;
            INSERT INTO bank_questions SELECT '\(m).r', topic_id, 'generated', 0, '\(m)', '\(m)', options, key_id, '\(m)', '\(m)', sources FROM bank_questions WHERE origin = 'starter' LIMIT 1;
            UPDATE bank_questions SET hint = '\(m)', explanation = '\(m)', subtopic = '\(m)';
            INSERT INTO bank_flags VALUES ('\(m).old', \(time)), ('\(m).q', \(time));
            INSERT INTO bank_sessions VALUES ('\(m)', '\(m)', 5, 0, 60000, \(time), \(time));
            INSERT INTO bank_uses (session_id, question_id, was_hinted, option_id, used_ms, used_zone, used_day) SELECT '\(m)', id, 0, 'a', \(time) FROM bank_questions WHERE origin = 'starter' AND is_retired = 0 LIMIT 1;
            INSERT INTO bank_uses (session_id, question_id, was_hinted, option_id, used_ms, used_zone, used_day) VALUES ('\(m)', '\(m).q', 0, 'a', \(time)), ('\(m)', '\(m).r', 0, 'a', \(time));
            INSERT INTO passage_sessions VALUES ('\(m)', 'practice', '\(m)', NULL, 0, \(time), \(time));
            INSERT INTO passage_uses (session_id, passage_id, question_id, was_hinted, option_id, used_ms, used_zone, used_day) VALUES
                ('\(m)', '\(m)', 'bb.p.salt_response_gene.q1', 0, 'a', \(time)), ('\(m)', '\(m)', 'bb.p.\(m).q1', 0, 'a', \(time));
            INSERT INTO passage_flags VALUES ('bb.p.\(m).q1', \(time));
            INSERT INTO passage_sessions VALUES ('\(m).t', 'timed', '\(m)', 5700000, 0, \(time), \(time)), ('\(m).u', 'timed', 'BB', 5700000, 60000, \(time), \(time));
            INSERT INTO passage_marks VALUES ('\(m).t', '\(m)', 1000, 1, 'misread');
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
        #expect(models.exams.scores.scores.results.count == 1 && !models.exams.scores.isUnreadable)
        #expect(models.practice.study.preferences.tutorName == m && models.exams.exams.count == 1 && models.exams.mistakes.log.mistakes.count == 5)
        await share.prepare()
        let (text, json) = try read(#require(share.files)), progress = try #require(share.progress)
        #expect(!text.lowercased().contains(m) && !json.lowercased().contains(m))
        #expect(!text.contains("2027-05-01") && !json.contains("2027-05-01") && !json.contains("Trial") && !text.contains("Trial"))
        #expect(!["737", "797"].contains { text.contains(" \($0) ") || json.contains(": \($0)") })
        // The records themselves are there.
        #expect(progress.examMistakes.count == 5 && progress.features.factCardAnswers == 1 && progress.loggedLessons.count == 2)
        #expect(progress.answers.contains { $0.item == fact.id && $0.result == .saidItWasRight })
        // An ID that isn't the app's own stays out, for an answer and for a question marked as wrong.
        #expect(progress.answers.contains { $0.kind == .question && $0.item == nil } && json.contains("A question ChatGPT wrote"))
        #expect(progress.flagged.contains { $0.kind == .questionByChatGPT && $0.id == nil } && text.contains("- written by ChatGPT: A question ChatGPT wrote"))
    }

    /// Equations and pathways have no text of their own, so each gets a short description.
    @Test func hiddenEquationAndPathwayCardsAreShared() async throws {
        let syllabus = try #require(CardLibrary.bundledSyllabus())
        let study = try StudyModel(
            store: SQLiteStudyStore(path: path("drills")), deck: StudyModel.bundledDeck(), starter: .demo(), factCards: CardLibrary.bundled(nil),
            equations: StudyModel.bundledEquations(syllabus), pathways: StudyModel.bundledPathways(syllabus), now: { [clock] in clock.now })
        let drills = study.cards.all.filter(\.isDrill), exercises = [RecallExercise.equation, .solve, .order, .enzyme, .control]
        let marked = try exercises.map { exercise in try #require(drills.first { $0.exercise == exercise }) }
        for card in marked { #expect(study.setMark(.flagged, card.id, true)) }
        let (share, progress) = try await loaded(ScreenModels(study: study, account: Harness().app()))
        #expect(Set(progress.flagged.compactMap(\.id)) == Set(marked.map(\.id)) && progress.flagged.count == 5)
        for (card, kind) in zip(marked, [SharedProgress.Flagged.Kind.equationCard, .equationCard, .pathwayCard, .pathwayCard, .pathwayCard]) {
            let item = try #require(progress.flagged.first { $0.id == card.id })
            #expect(item.kind == kind && item.question == card.summary && (5...160).contains(item.question.count), "\(item.question)")
            #expect(progress.text.contains("- \(card.id): \(item.question)"))
        }
        share.setNote("Looks off", on: marked[2].id)
        #expect(share.progress?.flagged.first { $0.id == marked[2].id }?.note == "Looks off")
    }

    @Test func aTimedSectionIsSharedOnceItHasEnded() async throws {
        let models = try launch(), study = models.practice.study, passage = try #require(study.starter?.passages.first)
        var session = PassageSession(id: "t", kind: .timed, section: passage.section, limitMilliseconds: 5_700_000, started: study.now())
        var uses = session.reserve([passage])
        uses[0].optionID = passage.questions[0].content.keyID
        try study.store.startPassages(session, reserving: uses)
        #expect(try await loaded(models).progress.timedSections.isEmpty)
        (session.activeMilliseconds, session.ended) = (600_000, study.now())
        try study.store.savePassages(session, use: nil, hiding: (passage.questions[1].id, study.now()))
        models.practice.reload()
        let progress = try await loaded(models).progress
        #expect(progress.timedSections == [.init(day: study.now().localDay.description, section: passage.section, minutesAllowed: 95, secondsSpent: 600, questionsRight: 1, questions: uses.count - 1)])
        #expect(progress.features.timedSections == 1 && progress.text.contains("1 of \(uses.count - 1) right in 10 of 95 min"))
    }

    @Test func passageAnswersAreSharedAndHiddenOnesAreNot() async throws {
        let models = try launch(), passages = models.passages
        passages.start()
        let first = try #require(passages.question)
        for isRight in [true, false] {
            let content = try #require(passages.question).content
            passages.pick(isRight ? content.keyID : try #require(content.options.first { $0.id != content.keyID }).id)
            passages.check()
            passages.next()
        }
        let progress = try await loaded(models).progress, answers = progress.answers.filter { $0.kind == .passageQuestion }
        #expect(answers.map(\.result) == [.right, .wrong] && answers[0].item == first.id && answers[0].topic == first.topicID)
        #expect(progress.features.passagesOpened == 1 && progress.features.studySessions == 0 && progress.daysUsed == 1)
        #expect(progress.text.contains("Science passages: 1") && progress.topics.reduce(0) { $0 + $1.questionsAnswered } == 2)
        passages.hide(first.id)
        let later = try await loaded(launch()).progress
        #expect(later.answers.filter { $0.kind == .passageQuestion }.count == 1 && later.flagged.map(\.id) == [first.id] && later.flagged.first?.question == first.content.prompt)
    }

    /// Every field's name, even of one that is empty here.
    private func fields(_ value: Any, _ place: String = "") -> Set<String> {
        let mirror = Mirror(reflecting: value)
        switch mirror.displayStyle {
        case .struct: return mirror.children.reduce(into: []) { found, child in
            let name = place + child.label!, inner = fields(child.value, name + ".")
            found.formUnion(inner.isEmpty ? [name] : inner)
        }
        case .collection: return mirror.children.reduce(into: []) { $0.formUnion(fields($1.value, place)) }
        default: return []
        }
    }

    /// Adding a field means saying so on the screen, in `ProgressShare.included`, and in the docs.
    @Test func theDataFileHasOnlyWhatTheScreenSays() async throws {
        let models = try launch()
        try study(models)
        try models.practice.study.store.saveTimed(PassageSession(id: "t", kind: .timed, section: "BB", limitMilliseconds: 60_000, started: clock.now, ended: clock.now), use: nil, mark: nil, with: nil)
        let (share, progress) = try await loaded(launch())
        share.setNote("The key looks off", on: try #require(progress.flagged.first).key)
        await share.prepare()
        let object = try JSONSerialization.jsonObject(with: Data(contentsOf: #require(share.files).data))
        var found: Set<String> = []
        func walk(_ value: Any, _ place: String) {
            if let object = value as? [String: Any] {
                for (key, value) in object {
                    if !(value is [String: Any]), !(value is [[String: Any]]) { found.insert(place + key) }
                    walk(value, place + key + ".")
                }
            }
            if let list = value as? [Any] { list.forEach { walk($0, place) } }
        }
        walk(object, "")
        let listed = ProgressShare.included.flatMap(\.fields)
        #expect(ProgressShare.included.first { $0.fields.contains("timedSections.questions") }?.text.contains("how many questions counted") == true)
        #expect(Set(listed).count == listed.count && found == Set(listed))
        // The key is the one thing kept out of the file.
        #expect(fields(try #require(share.progress)) == Set(listed + ["flagged.key"]))
    }

    /// Answered first, then hidden or marked as wrong.
    @Test func answersToWhatIsHiddenAreNotResults() async throws {
        let models = try launch(), study = models.practice.study
        models.practice.start("enzymes", .five)
        var answered: [String] = []
        for _ in 0..<3 {
            let question = try #require(models.practice.question)
            models.practice.answer(question.content.keyID)
            answered.append(question.id)
            models.practice.next()
        }
        models.practice.finish()
        let cards = try #require(study.factCards?.cards.filter { $0.isCore && $0.typedItem != nil }.prefix(2))
        for card in cards {
            let review = FactReview(id: UUID().uuidString, cardID: card.id, response: .typed("x", isRight: true), moment: clock.now)
            #expect(study.writeFacts({ try study.store.append(review) }, then: { $0.reviews.append(review) }))
        }
        let before = try await loaded(models).progress
        #expect(before.answers.count == 5 && before.features.factCardAnswers == 2 && before.topics.reduce(0) { $0 + $1.cardsAnswered } == 2)

        models.practice.hide(answered[0])
        #expect(study.setMark(.flagged, cards[0].id, true))
        let (share, progress) = try await loaded(launch())
        let hidden: Set = [answered[0], cards[0].id]
        #expect(progress.answers.allSatisfy { $0.item.map(hidden.contains) != true } && progress.features.factCardAnswers == 1)
        #expect(progress.answers.count == 3 && progress.topics.reduce(0) { $0 + $1.cardsAnswered } == 1 && progress.topics.first { $0.id == "enzymes" }?.questionsAnswered == progress.answers.count { $0.kind == .question })
        #expect(Set(progress.flagged.compactMap(\.id)) == hidden && progress.daysUsed == 1)
        await share.prepare()
        let files = try #require(share.files)
        let object = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: files.data)) as? [String: Any])
        #expect((object["answers"] as? [[String: Any]])?.contains { hidden.contains($0["item"] as? String ?? "") } == false)
        #expect(try read(#require(share.files)).text.contains("Fact card answers: 1"))
    }

    @Test func aWithdrawnQuestionIsNotAResult() {
        let moment = clock.now
        func question(_ id: String, isRetired: Bool) -> BankQuestion {
            let source = SessionSource(title: "A", url: URL(string: "https://example.com")!)
            return BankQuestion(topicID: "enzymes", origin: .generated, content: SessionQuestion(
                id: id, subtopic: "A", prompt: "A?", options: ["a", "b", "c", "d"].map { .init(id: $0, text: $0) }, keyID: "a", hint: "A", explanation: "A", sources: [source]), isRetired: isRetired)!
        }
        let ids = [UUID().uuidString, UUID().uuidString]
        var bank = BankSnapshot(questions: [question(ids[0], isRetired: false), question(ids[1], isRetired: true)])
        bank.uses = ids.map { QuestionUse(sessionID: "s", questionID: $0, optionID: "a", used: moment) }
        let progress = SharedProgress(ShareRecords(now: moment, bank: QuestionBank(bank)))
        #expect(progress.answers.map(\.item) == [ids[0]] && progress.topics.map(\.questionsAnswered) == [1])
    }

    @Test func theSummarySaysWhatTheRecordsSay() async throws {
        try study(launch())
        let (share, progress) = try await loaded(launch())
        #expect(progress.daysUsed == 1 && progress.firstDay == "2026-12-30" && progress.lastDay == "2026-12-30")
        #expect(progress.answers.map(\.kind).filter { $0 == .question }.count == 2 && progress.answers.count == 4)
        #expect(progress.features.studySessions == 1 && progress.features.drawingsRated == 1 && progress.features.structureCardAnswers == 1)
        let enzymes = try #require(progress.topics.first { $0.id == "enzymes" })
        #expect(enzymes.questionsRight == 1 && enzymes.questionsAnswered == 2)
        #expect(progress.flagged.map(\.kind) == [.question, .factCard])
        let question = progress.flagged[0], text = progress.text
        #expect(text.contains("Days used: 1 (2026-12-30)") && text.contains("\(enzymes.name): 1 of 2 questions right"))
        #expect(text.contains("- Bio/Biochem\n  - \(enzymes.name): Didn’t know it (2), Misread it (1)"))
        #expect(text.contains("\(question.key): \(question.question)") && text.contains("Not used yet: ") && !text.contains("Note:"))

        share.setNote("  The key looks off ", on: question.key)
        await share.prepare()
        let files = try read(#require(share.files))
        #expect(files.text == share.progress?.text && files.text.contains("Note: The key looks off\n") && files.json.contains("\"note\" : \"The key looks off\""))
        // The note is still there the next time, and goes with an item that is brought back.
        let later = try launch()
        #expect(self.share(later).note(on: question.key) == "  The key looks off ")
        later.practice.bringBack(question.key)
        #expect(try await !loaded(later).progress.text.contains("The key looks off"))
    }

    @Test func nothingYetStillMakesBothFiles() async throws {
        let share = share(try launch())
        await share.prepare()
        let (text, json) = try read(#require(share.files))
        #expect(text.contains("No study records yet.") && share.progress?.answers.isEmpty == true && share.progress?.daysUsed == 0)
        #expect(json.contains("\"version\" : 1"))
    }

    @Test func aRestoredBackupSharesTheSame() async throws {
        let old = try launch("old")
        try study(old)
        let first = try await loaded(launch("old"))
        let key = try #require(first.progress.flagged.first).key
        first.share.setNote("The key looks off", on: key)
        let before = first.share.progress
        let saving = BackupModel(study: old.practice.study, folder: folder.appending(path: "backups"))
        await saving.prepare()
        let new = try launch("new"), model = BackupModel(study: new.practice.study, folder: folder.appending(path: "backups"))
        await model.open(.success(try #require(saving.document).url))
        model.restore()
        #expect(new.practice.study.generation == 1)
        let after = try await loaded(launch("new"))
        #expect(after.progress == before && after.progress.text.contains("Note: The key looks off"))

        // Screens of before can't bring a note back after everything is erased.
        new.practice.study.eraseEverything()
        after.share.setNote("Kept elsewhere", on: key)
        #expect(try await loaded(launch("new")).progress.flagged.isEmpty)
    }

    /// Marking a card, or ending a session after midnight, is using the app.
    @Test func everyKindOfActivityCountsAsADay() async throws {
        let models = try launch(), study = models.practice.study
        #expect(study.setMark(.known, try #require(study.factCards?.cards.first).id, true))
        let marked = try await loaded(models).progress
        #expect(marked.daysUsed == 1 && marked.text.contains("Days used: 1 (2026-12-30)") && !marked.text.contains("No study records yet"))
        models.practice.start("enzymes", .five)
        clock.advance(days: 1)
        models.practice.finish()
        #expect(try await loaded(models).progress.daysUsed == 2)

        let planned = try launch("planned")
        planned.exams.add("Trial", on: clock.now.localDay.adding(days: 30))
        let progress = try await loaded(planned).progress
        #expect(progress.daysUsed == 0 && !progress.text.contains("No study records yet"))
    }

    @Test func mistakesAreGroupedBySectionAndNeverMergedByName() async throws {
        var progress = try await loaded(flagged()).progress
        func mistake(_ section: ExamSection, _ topic: String?) -> SharedProgress.ExamMistake { .init(exam: 1, section: section.rawValue, topic: topic, reason: MistakeReason.misread.rawValue) }
        progress.examMistakes = [mistake(.psychSoc, "a"), mistake(.cars, nil), mistake(.bioBiochem, "a"), mistake(.bioBiochem, "b"), mistake(.bioBiochem, "a")]
        let text = progress.text(names: ["a": "Same", "b": "Same"])
        #expect(text.contains("""
            Practice exam mistakes
            - CARS: Misread it (1)
            - Bio/Biochem
              - Same: Misread it (2)
              - Same: Misread it (1)
            - Psych/Soc
              - Same: Misread it (1)
            """))
    }

    // MARK: Notes

    private func flagged() throws -> ScreenModels {
        let models = try launch()
        try study(models)
        return models
    }

    /// From a newer version, or damaged.
    @Test(arguments: [#"{"version":2,"notes":[]}"#, "not JSON"]) func notesThatCannotBeReadAreLeftAlone(_ saved: String) async throws {
        let models = try flagged(), store = models.practice.study.store
        try store.saveSetting(ProgressShare.notesKey, Data(saved.utf8))
        let (share, progress) = try await loaded(models)
        share.setNote("New", on: try #require(progress.flagged.first).key)
        #expect(share.hasUnreadableNotes && share.progress?.flagged.allSatisfy { $0.note == nil } == true)
        #expect(try store.setting(ProgressShare.notesKey) == Data(saved.utf8))
        await share.prepare()
        #expect(share.files != nil)
    }

    @Test func notesAreLeftAloneWhenTheFileCannotBeRead() async throws {
        let models = try flagged(), study = models.practice.study
        let saved = Data(#"{"a":"b"}"#.utf8)
        try study.store.saveSetting(ProgressShare.notesKey, saved)
        var locked: ProgressShare?
        try Lock(path("study")).hold { locked = share(models) }
        let share = try #require(locked)
        share.setNote("New", on: "c")
        #expect(try share.hasUnreadableNotes && study.store.setting(ProgressShare.notesKey) == saved)
    }

    @Test func aNoteThatCannotBeSavedSaysSoAndStays() async throws {
        let (share, progress) = try await loaded(flagged()), key = try #require(progress.flagged.first).key
        try Lock(path("study")).hold { share.setNote("Off", on: key) }
        #expect(share.noteSaveFailed && share.note(on: key) == "Off" && share.progress?.flagged.first?.note == "Off")
        share.setNote("Off by one", on: key)
        #expect(!share.noteSaveFailed)
        #expect(try self.share(launch()).note(on: key) == "Off by one")
    }

    @Test func aLongNoteIsKeptButHasToBeShortenedToShare() async throws {
        let (share, progress) = try await loaded(flagged()), key = try #require(progress.flagged.first).key
        #expect(share.noteLength(on: key) == nil && share.canShare)
        share.setNote(String(repeating: "a", count: 501), on: key)
        #expect(share.note(on: key).count == 501 && share.noteLength(on: key)?.contains("Shorten") == true && share.hasLongNote && !share.canShare)
        await share.prepare()
        #expect(share.files == nil)
        share.setNote(String(repeating: "a", count: 500), on: key)
        #expect(share.noteLength(on: key) == "500 of 500 characters" && share.canShare)
    }

    // MARK: A long history

    @Test func aLongHistoryIsReadOffTheMainThread() async throws {
        let models = try flagged()
        let card = try #require(models.plan.schedule?.cards.library?.cards.first { $0.typedItem != nil }), db = try database("study")
        let time = "1767225600000 + n * 1000000, 'GMT', date((1767225600 + n * 1000), 'unixepoch')"
        let sql = """
            WITH RECURSIVE c(n) AS (SELECT 1 UNION ALL SELECT n + 1 FROM c WHERE n < 2000) INSERT INTO bank_sessions (id, topic_id, minutes, is_review_only, active_ms, started_ms, started_zone, started_day, ended_ms, ended_zone, ended_day)
                SELECT 's' || n, 'enzymes', 5, 0, 60000, \(time), \(time) FROM c;
            WITH RECURSIVE c(n) AS (SELECT 1 UNION ALL SELECT n + 1 FROM c WHERE n < 10000) INSERT INTO bank_uses (session_id, question_id, was_hinted, option_id, used_ms, used_zone, used_day)
                SELECT 's' || (n % 2000 + 1), (SELECT id FROM (SELECT id, ROW_NUMBER() OVER (ORDER BY id) AS place FROM bank_questions) WHERE place = n % 5 + 1), 0, 'a', \(time) FROM c WHERE true ON CONFLICT DO NOTHING;
            WITH RECURSIVE c(n) AS (SELECT 1 UNION ALL SELECT n + 1 FROM c WHERE n < 20000) INSERT INTO fact_reviews (id, card_id, kind, answer, is_correct, is_claimed, grade, reviewed_ms, reviewed_zone, reviewed_day)
                SELECT 'r' || n, '\(card.id)', 'typed', 'x', n % 2, 0, NULL, \(time) FROM c;
            """
        #expect(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK, "\(String(cString: sqlite3_errmsg(db)))")
        sqlite3_close(db)
        let long = try launch(), share = share(long)
        _ = long.plan.offer
        // Only this part runs on the main thread. Other tests use it too, so a pause could be theirs.
        let clock = ContinuousClock()
        let copying = clock.measure {
            long.practice.refresh()
            long.plan.refresh()
            long.exams.refresh()
            _ = ShareRecords(study: long.practice.study, sessions: long.practice, plan: long.plan, exams: long.exams)
        }
        let reading = await clock.measure { await share.load() }
        #expect(share.progress.map { $0.answers.count >= 20_000 } == true)
        let making = await clock.measure { await share.prepare() }
        #expect(share.files != nil)
        print("TIMING \(share.progress?.answers.count ?? 0) answers: main thread \(copying), reading \(reading), files \(making)")
        // Well above the 0.2 s it should be, since the Mac is busy.
        #expect(copying < .seconds(1))
    }

    @Test func aSecondTapOnShareDoesNothing() async throws {
        let share = share(try flagged())
        async let first: Void = share.prepare()
        async let second: Void = share.prepare()
        _ = await (first, second)
        let files = try #require(share.files)
        await share.prepare()
        #expect(try share.files?.id == files.id && FileManager.default.contentsOfDirectory(atPath: work.path(percentEncoded: false)).count == 1)
    }

    /// Erased, or the screen closed, just as the files are finished.
    @Test(arguments: [true, false]) func filesFinishedTooLateAreDeleted(isErased: Bool) async throws {
        let models = try flagged(), study = models.practice.study
        var preparing: Task<Void, Never>?
        var written = 0
        func interrupt() {
            written += 1
            if isErased { study.eraseEverything() } else { preparing?.cancel() }
        }
        let stop: @MainActor @Sendable () -> Void = { interrupt() }
        let share = ProgressShare(study: study, sessions: models.practice, plan: models.plan, exams: models.exams, folder: work) {
            let files = try SharedFiles($0, in: $1)
            await stop()
            return files
        }
        preparing = Task { await share.prepare() }
        await preparing?.value
        #expect(written == 1 && share.files == nil && share.notice == nil && !share.isPreparing)
        #expect(try FileManager.default.contentsOfDirectory(atPath: work.path(percentEncoded: false)).isEmpty)
    }

    @Test func sharingReadsWhatArrivedSinceTheScreenOpened() async throws {
        let models = try flagged(), (share, before) = try await loaded(models)
        models.practice.study.logLesson("Cell cycle")
        await share.prepare()
        let json = try read(#require(share.files)).json
        #expect(share.progress?.loggedLessons.count == before.loggedLessons.count + 1 && json.contains("\"lessonsLogged\" : \(before.loggedLessons.count + 1)"))
    }

    @Test func examsAreNumberedByTheWholeCalendar() async throws {
        let models = try launch(), today = clock.now.localDay
        for (name, days) in [("Second", -5), ("First", -20), ("Third", 20)] { models.exams.add(name, on: today.adding(days: days)) }
        func log(_ id: String, _ name: String, _ day: LocalDay) throws {
            try models.practice.study.store.saveMistake(
                DendriteCore.ExamMistake(id: UUID().uuidString, examID: id, section: .cars, topicID: nil, reason: .misread, logged: clock.now), on: LoggedExam(id: id, name: name, day: day))
        }
        let second = try #require(models.exams.exams.first { $0.name == "Second" })
        try log(second.id, second.name, second.day)
        #expect(try await loaded(launch()).progress.examMistakes.map(\.exam) == [2])
        // One that has left the calendar still has its place.
        try log("removed", "Removed", today.adding(days: -30))
        #expect(try await loaded(launch()).progress.examMistakes.map(\.exam) == [3, 1])
    }

    @Test func theFilesGoAwayAfterSharing() async throws {
        let share = share(try launch())
        func left() throws -> Int { try FileManager.default.contentsOfDirectory(atPath: work.path(percentEncoded: false)).count }
        for shared in [true, false] {
            await share.prepare()
            #expect(try left() == 1 && share.files != nil)
            share.finish(shared: shared)
            #expect(try left() == 0 && (share.notice != nil) == shared)
        }
    }
}
