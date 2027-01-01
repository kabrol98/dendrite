import DendriteCore
import Foundation
import GRDB
import Testing
@testable import DendriteStoreSQLite

/// A made-up question whose key is `a`.
func sum(_ id: String, topic: String = "t", subtopic: String = "Adding", prompt: String? = nil, key: String = "a") -> BankQuestion {
    BankQuestion(topicID: topic, origin: .starter, content: SessionQuestion(
        id: id, subtopic: subtopic, prompt: prompt ?? "Made up: what is \(id)?",
        options: ["a", "b", "c", "d"].map { SessionOption(id: $0, text: "Option \($0) of \(id)") }, keyID: key,
        hint: "Count.", explanation: "Because.", sources: [SessionSource(title: "T", url: URL(string: "https://example.org/a")!)]))!
}

func session(_ id: String = "s", topic: String = "t", _ length: PracticeLength = .freestyle, at: StudyMoment = noon(1)) -> PracticeSession {
    PracticeSession(id: id, topicID: topic, length: length, started: at)
}

/// Two sessions, one still open: a right answer, a hinted one that is hidden, and one waiting for an answer.
func fillBank(_ store: some StudyStore) throws {
    try store.saveStarterQuestions([sum("q1"), sum("q2"), sum("q3")])
    var first = session("s1", .five, at: noon(6))
    try store.saveSession(first, use: QuestionUse(sessionID: "s1", questionID: "q1", optionID: "a", used: noon(6, 1)))
    first.activeMilliseconds = 90_000
    first.ended = noon(6, 2)
    try store.saveSession(first, use: QuestionUse(sessionID: "s1", questionID: "q2", wasHinted: true, optionID: "a", used: noon(6, 2)))
    try store.saveSession(session("s2", at: noon(6, 3)), use: QuestionUse(sessionID: "s2", questionID: "q3", used: noon(6, 4)))
    try store.setFlag("q2", noon(6, 5))
}

@Suite struct BankStoreTests {
    @Test(arguments: StoreContractTests.Kind.allCases) func everythingRoundTrips(_ kind: StoreContractTests.Kind) throws {
        try StoreContractTests().withStore(kind) { store in
            let before = try store.snapshot()
            try fillBank(store)
            var bank = try store.bank()
            #expect(bank.questions == [sum("q1"), sum("q2"), sum("q3")] && bank.flags == ["q2": noon(6, 5)])
            #expect(bank.sessions.map(\.ended) == [noon(6, 2), nil] && bank.sessions[0].activeMilliseconds == 90_000)
            #expect(bank.uses.map(\.questionID) == ["q1", "q2", "q3"] && bank.uses[1].wasHinted)
            #expect(QuestionBank(bank).openSession?.id == "s2")

            // An answer replaces the row in place.
            try store.saveSession(bank.sessions[1], use: QuestionUse(sessionID: "s2", questionID: "q3", optionID: "b", used: noon(7)))
            try store.setFlag("q2", nil)
            bank = try store.bank()
            #expect(bank.uses.count == 3 && bank.uses[2].optionID == "b" && bank.flags.isEmpty)
            #expect(try store.snapshot() == before, "the study history is separate")

            #expect(throws: StudyStoreError.unknownQuestion("none")) { try store.setFlag("none", noon(1)) }
            #expect(throws: StudyStoreError.unknownQuestion("none")) {
                try store.saveSession(session("s3"), use: QuestionUse(sessionID: "s3", questionID: "none", used: noon(1)))
            }
            // A session, use and flag are saved together or not at all.
            let use = QuestionUse(sessionID: "s3", questionID: "q3", used: noon(8))
            #expect(throws: StudyStoreError.unknownQuestion("none")) { try store.saveSession(session("s3"), use: use, hiding: ("none", noon(8))) }
            #expect(try store.bank() == bank)
            try store.saveSession(session("s3"), use: use, hiding: ("q1", noon(8)))
            bank.save(session("s3"), use: use, hiding: ("q1", noon(8)))
            #expect(try store.bank() == bank && bank.flags == ["q1": noon(8)])
            try store.deleteAll()
            #expect(try store.bank() == BankSnapshot())
        }
    }

    @Test(arguments: StoreContractTests.Kind.allCases) func aSessionStartsWithAllItsQuestionsOrNotAtAll(_ kind: StoreContractTests.Kind) throws {
        try StoreContractTests().withStore(kind) { store in
            try fillBank(store)
            let before = try store.bank(), new = session("new")
            func uses(_ ids: [String]) -> [QuestionUse] { ids.map { QuestionUse(sessionID: "new", questionID: $0, used: noon(9)) } }
            #expect(throws: StudyStoreError.unknownQuestion("none")) { try store.startSession(new, uses: uses(["q1", "q3", "none"])) }
            #expect(throws: StudyStoreError.duplicateID("s1")) { try store.startSession(session("s1"), uses: []) }
            #expect(try store.bank() == before)
            try store.startSession(new, uses: uses(["q3", "q1"]))
            let bank = try store.bank()
            #expect(bank.sessions.last == new && bank.uses.suffix(2).map(\.questionID) == ["q3", "q1"] && bank.uses.suffix(2).allSatisfy { $0.optionID == nil })
        }
    }

    @Test(arguments: StoreContractTests.Kind.allCases) func newStarterFilesKeepAnswersAndFlags(_ kind: StoreContractTests.Kind) throws {
        try StoreContractTests().withStore(kind) { store in
            try fillBank(store)
            let old = try store.bank()
            // q1 gets a corrected key, q2 is withdrawn and q4 is new.
            try store.saveStarterQuestions([sum("q1", key: "b"), sum("q3"), sum("q4")])
            var bank = try store.bank()
            #expect(bank.questions.map(\.id) == ["q1", "q2", "q3", "q4"] && bank.questions.map(\.isRetired) == [false, true, false, false])
            #expect(bank.uses == old.uses && bank.flags == old.flags && bank.sessions == old.sessions)
            #expect(QuestionBank(bank).report(on: bank.sessions[0]).items.map(\.result) == [.wrong], "scored by the corrected key")
            #expect(QuestionBank(bank).hidden.isEmpty)
            try store.saveStarterQuestions([])
            #expect(try QuestionBank(store.bank()).questions.isEmpty)
            try store.saveStarterQuestions([sum("q1"), sum("q2"), sum("q3")])
            bank = try store.bank()
            #expect(QuestionBank(bank).questions.map(\.id) == ["q1", "q3"] && QuestionBank(bank).hidden.map(\.id) == ["q2"])
        }
    }

    /// Asking the question again in the same session would replace the row.
    @Test func anUnreadableAnswerInAnOpenSessionIsNotOverwritten() throws {
        let file = try TemporaryDatabase(), store = try SQLiteStudyStore(path: file.path)
        try store.saveStarterQuestions([sum("q1"), sum("q2")])
        try store.saveSession(session(), use: QuestionUse(sessionID: "s", questionID: "q1", optionID: "a", used: noon(1)))
        try store.database.write { try $0.execute(sql: "UPDATE bank_uses SET option_id = 'e'") }
        var record = try store.bank()
        #expect(record.unreadable == 1 && record.unreadableUses == ["s": ["q1"]] && record.uses.isEmpty)
        #expect(QuestionBank(record).next(in: session(), at: noon(1)) == .question(sum("q2")))
        #expect(QuestionBank(record).next(in: session("s2"), at: noon(1)) == .question(sum("q1")), "another session has its own row")
        record.save(session(), use: QuestionUse(sessionID: "s", questionID: "q2", optionID: "a", used: noon(1)))
        #expect(QuestionBank(record).next(in: session(), at: noon(1)) == .nothingLeft)
    }

    @Test func aFlagWithoutATimeIsNotTheLatestActivity() throws {
        let file = try TemporaryDatabase(), store = try SQLiteStudyStore(path: file.path)
        try store.saveStarterQuestions([sum("q1")])
        try store.setFlag("q1", noon(1))
        try store.database.write { try $0.execute(sql: "UPDATE bank_flags SET flagged_day = ''") }
        #expect(try QuestionBank(store.bank()).hidden.map(\.id) == ["q1"] && store.summary().latestActivity == nil)
    }

    /// The upgrade every student goes through: version 3 files keep every row.
    @Test func theMigrationOnlyAddsTables() throws {
        let file = try TemporaryDatabase()
        func rows(_ db: Database) throws -> [[Row]] {
            try Schema.contents.filter { table in !["bank_", "fact_", "mistake_", "passage_"].contains { table.table.hasPrefix($0) } }.map { try Row.fetchAll(db, sql: "SELECT * FROM \($0.table) ORDER BY \($0.order)") }
        }
        func tables(_ db: Database) throws -> Set<Row> {
            try Row.fetchSet(db, sql: "SELECT name, sql FROM sqlite_master WHERE name NOT LIKE '%bank_%' AND name NOT LIKE '%fact_%' AND name NOT LIKE '%mistake_%' AND name NOT LIKE '%passage_%'")
        }
        let (before, structure): ([[Row]], Set<Row>) = try {
            // Fill it with the current code, then take version 4 and later away again.
            let store = try SQLiteStudyStore(path: file.path)
            try seed(store)
            try store.append(everyKind)
            try store.saveSetting("draft", Data("half".utf8))
            try store.saveMessages([ChatMessage(id: "m", conversationID: "c", role: .student, text: "hi", sent: noon(1))])
            let old = try DatabaseQueue(path: file.path)
            try old.write { db in
                for table in ["bank_uses", "bank_flags", "bank_sessions", "bank_questions", "fact_reviews", "fact_marks", "mistake_entries", "mistake_exams", "passage_sessions", "passage_uses", "passage_flags", "passage_marks"] { try db.execute(sql: "DROP TABLE \(table)") }
                try db.execute(sql: "DELETE FROM grdb_migrations WHERE identifier IN (?, ?, ?, ?, ?)", arguments: [Schema.v4, Schema.v5, Schema.v6, Schema.v9, Schema.v10])
            }
            #expect(try old.read { try Schema.migrator.appliedMigrations($0) } == [Schema.v1, Schema.v2, Schema.v3])
            return try old.read { (try rows($0), try tables($0)) }
        }()
        let store = try SQLiteStudyStore(path: file.path)
        #expect(try store.database.read(rows) == before && store.database.read(tables) == structure)
        #expect(before.allSatisfy { !$0.isEmpty })
        #expect(try store.bank() == BankSnapshot())
        try fillBank(store)
        #expect(try store.database.read(rows) == before)
    }
}

@Suite struct QuestionBankTests {
    var record = BankSnapshot()

    private var bank: QuestionBank { QuestionBank(record) }

    private mutating func use(_ id: String, _ option: String?, hinted: Bool = false, in session: String = "s", _ at: StudyMoment) {
        record.uses.append(QuestionUse(sessionID: session, questionID: id, wasHinted: hinted, optionID: option, used: at))
    }

    private func nextID(_ session: PracticeSession, _ at: StudyMoment) -> String? {
        if case .question(let question) = bank.next(in: session, at: at) { question.id } else { nil }
    }

    @Test mutating func aMissComesBackOnALaterDayAndARightReviewSettlesIt() {
        record.questions = [sum("q1")]
        use("q1", "b", noon(1))
        #expect(bank.standing("t", at: noon(1, 50)) == .init(waiting: 1))
        #expect(bank.next(in: session("s2"), at: noon(1, 50)) == .nothingLeft, "never the same day")
        // Eleven hours later it is the next day.
        let midnight = moment("2026-12-02T05:00:00Z")
        #expect(bank.standing("t", at: midnight) == .init(due: 1) && bank.next(in: session("s2"), at: midnight) == .offerReview(1))
        #expect(bank.standing("t", at: moment("2026-12-01T16:00:00Z")) == .init(waiting: 1))
        #expect(bank.standing("t", at: moment("2026-11-20T17:00:00Z")) == .init(due: 1), "a clock moved back does not hold it for days")
        use("q1", "c", in: "s2", noon(2))
        #expect(bank.standing("t", at: noon(2, 5)) == .init(waiting: 1), "missed again")
        use("q1", "a", in: "s3", noon(3))
        #expect(bank.standing("t", at: noon(9)) == .init())
    }

    @Test mutating func helpAndUnansweredHintsAlsoComeBackButASightDoesNotCount() {
        record.questions = [sum("q1"), sum("q2"), sum("q3")]
        use("q1", "a", hinted: true, noon(1))
        use("q2", nil, hinted: true, noon(1))
        use("q3", nil, noon(1))
        #expect(bank.standing("t", at: noon(2)) == .init(unused: 1, due: 2))
        use("q2", "a", in: "s2", noon(2))
        use("q3", "a", in: "s2", noon(2))
        #expect(bank.report(on: session()).items.map(\.question.id) == ["q1"] && bank.report(on: session()).onlyHinted.map(\.questionID) == ["q2"])
        let report = bank.report(on: session("s2"))
        #expect(report.onlyHinted.isEmpty && report.new == Tally(correct: 1, total: 1) && report.review == Tally(correct: 1, total: 1))
    }

    @Test mutating func missesLeadEachBatchAndNewQuestionsFillTheRest() {
        record.questions = (1...8).map { sum("new\($0)") } + (1...4).map { sum("old\($0)") } + [sum("other", topic: "u")]
        for (index, id) in ["old3", "old1", "old2", "old4"].enumerated() { use(id, "b", in: "before", noon(1, index)) }
        var asked: [String] = []
        while let id = nextID(session(), noon(2)) {
            asked.append(id)
            use(id, "a", noon(2))
        }
        #expect(asked == ["old3", "old1", "new1", "new2", "new3", "old2", "old4", "new4", "new5", "new6", "new7", "new8"])
        #expect(bank.next(in: session(), at: noon(2)) == .nothingLeft)
    }

    @Test mutating func anExhaustedTopicOffersReviewOnlyWhenThereIsAny() {
        record.questions = [sum("q1"), sum("q2")]
        use("q1", "b", in: "before", noon(1))
        use("q2", "a", in: "before", noon(1))
        var open = session()
        #expect(bank.next(in: open, at: noon(1, 5)) == .nothingLeft && bank.next(in: open, at: noon(2)) == .offerReview(1))
        open.isReviewOnly = true
        #expect(nextID(open, noon(2)) == "q1")
        use("q1", "b", noon(2))
        #expect(bank.next(in: open, at: noon(3)) == .nothingLeft, "not twice in one session, even past midnight")
        #expect(bank.next(in: session("s", .five), at: noon(2)) == .nothingLeft)
    }

    @Test mutating func twoRightAnswersPerTopicComeBackOnceAfterAWeek() {
        record.questions = ["q1", "q2", "q3"].map { sum($0) } + [sum("missed"), sum("u1", topic: "u")]
        use("q2", "a", noon(1))
        use("missed", "b", noon(1, 1))
        use("q3", "a", noon(1, 2))
        use("q1", "a", noon(2))
        use("u1", "a", hinted: true, noon(2))
        use("missed", "a", in: "s2", noon(3))
        use("u1", "a", in: "s2", noon(3))
        #expect(bank.unsettled.isEmpty && bank.standings(at: noon(7)) == ["t": .init(), "u": .init()], "six days is too soon")
        #expect(bank.reviews(at: noon(7)).map(\.daysAway) == [1, 1] && bank.reviews(at: noon(7)).allSatisfy { $0.isCheck && !$0.isDue })
        #expect(bank.standing("t", at: noon(8)) == .init(due: 2) && bank.next(in: session("s3"), at: noon(8)) == .offerReview(2))
        #expect(nextID(session("s3", topic: PracticeSession.allTopics), noon(8)) == "q2", "the oldest first")
        use("q2", "a", in: "s3", noon(8))
        #expect(bank.standing("t", at: noon(30)) == .init(due: 1), "right again settles it, and q1 does not take its place")
        use("q3", "b", in: "s3", noon(8))
        #expect(bank.standing("t", at: noon(8, 5)) == .init(waiting: 1) && bank.standing("t", at: noon(9)) == .init(due: 1), "a wrong check is a miss")
        use("q3", "a", in: "s4", noon(9))
        #expect(bank.reviews(at: noon(30)).isEmpty)
    }

    @Test mutating func missesComeBeforeChecks() {
        record.questions = [sum("right"), sum("wrong")]
        use("right", "a", noon(1))
        use("wrong", "b", noon(7))
        #expect(nextID(session("s2", topic: PracticeSession.allTopics), noon(8)) == "wrong")
        #expect(bank.standing("t", at: moment("2026-11-20T17:00:00Z")) == .init(due: 2), "a clock moved back does not hold either")
        record.flags = ["wrong": noon(8)]
        #expect(nextID(session("s2", topic: PracticeSession.allTopics), noon(8)) == "right")
    }

    @Test mutating func aQuestionPassedOverComesFirst() {
        record.questions = [sum("q1"), sum("q2"), sum("q3")]
        use("q1", "a", noon(1))
        use("q2", nil, noon(1))
        record.flags = ["q2": noon(1)]
        #expect(nextID(session(), noon(1)) == "q3")
        record.flags = [:]
        #expect(nextID(session(), noon(1)) == "q2" && bank.uses(in: "s").map(\.questionID) == ["q1", "q2"])
        #expect(bank.standings(at: noon(1)) == ["t": .init(unused: 2)])
    }

    @Test mutating func aFlagHidesTheQuestionAndItsResultsUntilUndone() {
        record.questions = [sum("q1"), sum("q2")]
        use("q1", "b", noon(1))
        let before = bank.report(on: session())
        record.flags = ["q1": noon(1), "q2": noon(1, 1)]
        #expect(bank.questions.isEmpty && bank.hidden.map(\.id) == ["q2", "q1"] && bank.question("q1") == nil)
        #expect(bank.report(on: session()).items.isEmpty && bank.standing("t", at: noon(2)) == .init())
        record.flags = [:]
        #expect(bank.report(on: session()) == before && bank.standing("t", at: noon(2)) == .init(unused: 1, due: 1))
    }

    @Test mutating func theReportNamesOneNextStepFromTheAnswers() {
        record.questions = [sum("q1", subtopic: "Adding"), sum("q2", subtopic: "Doubling"), sum("q3", subtopic: "Doubling"), sum("q4")]
        #expect(bank.report(on: session()).nextStep == .moreNewQuestions(4))
        use("q1", "b", in: "before", noon(1))
        use("q1", "b", noon(2))
        use("q2", "c", noon(2, 1))
        use("q3", "d", noon(2, 2))
        use("q4", "a", hinted: true, noon(2, 3))
        var report = bank.report(on: session())
        #expect(report.wentWell.isEmpty && report.didNot.map(\.result) == [.wrong, .wrong, .wrong, .helped])
        #expect(report.new == Tally(correct: 0, total: 3) && report.review == Tally(correct: 0, total: 1))
        #expect(report.nextStep == .revisit(subtopic: "Doubling", comingBack: 4, from: noon(3).localDay))

        record.uses = []
        use("q1", "a", noon(1))
        use("q4", "a", hinted: true, noon(1))
        #expect(bank.report(on: session()).nextStep == .tryWithoutHints(1, from: noon(2).localDay))
        record.uses.removeLast()
        #expect(bank.report(on: session()).nextStep == .moreNewQuestions(3))
        use("q2", "b", in: "other", noon(1))
        use("q3", "a", in: "other", noon(1))
        use("q4", "a", in: "other", noon(1))
        #expect(bank.report(on: session()).nextStep == .review(1))
        use("q2", "a", in: "later", noon(2))
        report = bank.report(on: session("later"))
        #expect(report.nextStep == .anotherTopic && report.review == Tally(correct: 1, total: 1) && report.new.total == 0)
    }

    @Test func aTimedSessionCountsDownAndFreestyleDoesNot() {
        var timed = session("s", .five)
        timed.activeMilliseconds = 60_000
        #expect(timed.millisecondsLeft == 240_000)
        timed.activeMilliseconds = 900_000
        #expect(timed.millisecondsLeft == 0 && session().millisecondsLeft == nil)
    }
}

@Suite struct StarterQuestionTests {
    private let curriculum = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../../curriculum").standardized

    private func syllabus() throws -> Syllabus { try Syllabus(Data(contentsOf: curriculum.appending(path: "syllabus.json"))) }

    private func load(_ old: String = "", _ new: String = "") throws -> [BankQuestion] {
        precondition(old.isEmpty || sample.contains(old))
        let json = old.isEmpty ? sample : sample.replacingOccurrences(of: old, with: new)
        return try StarterQuestions(syllabus: syllabus(), files: [Data(json.utf8)]).questions
    }

    @Test func theShippedFilesLoadEvenWhenThereAreNone() throws {
        #expect(try StarterQuestions(syllabus: syllabus(), files: []).questions.isEmpty)
        let files = try FileManager.default.contentsOfDirectory(at: curriculum.appending(path: "questions"), includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }.map { try Data(contentsOf: $0) }
        _ = try StarterQuestions(syllabus: syllabus(), files: files)
    }

    @Test func aGoodFileBecomesQuestions() throws {
        let question = try #require(load().first)
        #expect(question.id == "1a.q.sum" && question.topicID == "enzymes" && question.origin == .starter && !question.isRetired)
        #expect(question.content.options.map(\.text) == ["5", "6", "7", "8"] && question.content.keyID == "c")
        #expect(question.content.sources.map(\.url.absoluteString) == ["https://openstax.org/books/made-up/pages/1", "https://en.wikipedia.org/wiki/Addition"])
    }

    @Test(arguments: [
        (#""schema_version": 1"#, #""schema_version": 2"#, StarterQuestionError.unsupportedVersion),
        ("source-checked", "draft", .notSourceChecked("1A")),
        (#""category": "1A""#, #""category": "9Z""#, .badCategory("9Z")),
        ("1a.q.sum", "1d.q.sum", .badID("1d.q.sum")),
        ("1a.q.twice", "1a.q.sum", .badID("1a.q.sum")),
        (#""topic": "enzymes""#, #""topic": "nope""#, .badTopic("1a.q.sum")),
        (#""topic": "enzymes""#, #""topic": "amino_acid_chirality""#, .badTopic("1a.q.sum")),
        (#""topic": "enzymes""#, #""topic": "dna_repair""#, .badTopic("1a.q.sum")),
        (#", "d": "8""#, "", .badOptions("1a.q.sum")),
        (#""d": "8""#, #""d": "7.""#, .badOptions("1a.q.sum")),
        (#""d": "8""#, #""d": "7 ""#, .badOptions("1a.q.sum")),
        (#""key": "c""#, #""key": "e""#, .badOptions("1a.q.sum")),
        (#""hint": "Count up.""#, #""hint": " ""#, .badText("1a.q.sum")),
        ("Count up.", "Not option B.", .badText("1a.q.sum")),
        ("Count up.", "The answer is C.", .badText("1a.q.sum")),
        ("Count up.", "Correct answer: (c) or D", .badText("1a.q.sum")),
        ("Count up.", "See https://example.org.", .badText("1a.q.sum")),
        ("What is 4 + 4?", "what is  3 + 4?", .repeatedPrompt("1a.q.twice")),
        ("openstax.org", "example.org", .badSource("os")),
        ("openstax.org/books/made-up/pages/1", "openstax.org/?q=sums", .badSource("os")),
        (#"["os", "wp"]"#, #"["wp"]"#, .badSource("1a.q.sum")),
        (#"["os", "wp"]"#, #"["os", "x"]"#, .badSource("1a.q.sum")),
        (#"["os", "wp"]"#, "[]", .badSource("1a.q.sum")),
    ]) func aBrokenFileIsRejected(_ old: String, _ new: String, _ error: StarterQuestionError) {
        #expect(throws: error) { try load(old, new) }
    }

    @Test(arguments: [
        ("Count up.", "The answer is B cells, and the choice is A-form DNA."),
        (#""a": "5", "b": "6", "c": "7""#, #""a": "+7", "b": "-7", "c": "0.7""#),
        (#""a": "5", "b": "6""#, #""a": "Bb", "b": "bb""#),
    ]) func aMeaningfulDifferenceIsAllowed(_ old: String, _ new: String) throws {
        #expect(try load(old, new).count == 2)
    }

    /// At launch only the structure is checked, but the questions that come out are the same.
    @Test func theQuickLoadSkipsOnlyWording() throws {
        func quick(_ old: String = "?", _ new: String = "?") throws -> [BankQuestion] {
            let file = Data(sample.replacingOccurrences(of: old, with: new).utf8)
            return try StarterQuestions(syllabus: syllabus(), files: [file], checkingWording: false).questions
        }
        #expect(try quick() == load() && quick("Count up.", "Not option B.").count == 2)
        #expect(throws: StarterQuestionError.badOptions("1a.q.sum")) { try quick(#""key": "c""#, #""key": "e""#) }
        #expect(throws: StarterQuestionError.badOptions("1a.q.sum")) { try quick(#""d": "8""#, #""d": "7""#) }
        #expect(throws: StarterQuestionError.badText("1a.q.sum")) { try quick(#""hint": "Count up.""#, #""hint": " ""#) }
        #expect(throws: StarterQuestionError.badSource("os")) { try quick("openstax.org", "example.org") }
        #expect(throws: StarterQuestionError.badSource("1a.q.sum")) { try quick(#"["os", "wp"]"#, #"["wp"]"#) }
        #expect(throws: StarterQuestionError.notSourceChecked("1A")) { try quick("source-checked", "draft") }
    }

    @Test func twoFilesForOneCategoryAreRejected() throws {
        let file = Data(sample.utf8)
        #expect(throws: StarterQuestionError.badCategory("1A")) { try StarterQuestions(syllabus: syllabus(), files: [file, file]) }
    }

    private let sample = """
        {"schema_version": 1, "content_status": "source-checked", "category": "1A",
         "sources": [{"id": "os", "title": "Made up", "url": "https://openstax.org/books/made-up/pages/1"},
                     {"id": "wp", "title": "Addition", "url": "https://en.wikipedia.org/wiki/Addition"}],
         "questions": [
           {"id": "1a.q.sum", "topic": "enzymes", "subtopic": "Adding", "prompt": "What is 3 + 4?",
            "options": {"a": "5", "b": "6", "c": "7", "d": "8"}, "key": "c",
            "hint": "Count up.", "explanation": "3 + 4 = 7.", "sources": ["os", "wp"]},
           {"id": "1a.q.twice", "topic": "enzymes", "subtopic": "Adding", "prompt": "What is 4 + 4?",
            "options": {"a": "5", "b": "6", "c": "7", "d": "8"}, "key": "d",
            "hint": "Double it.", "explanation": "4 + 4 = 8.", "sources": ["os"]}]}
        """
}

/// What practice exam goals count.
@Suite struct RightAnswerTests {
    @Test func onlyRightAnswersWithoutAHintCountAndHidingKeepsThem() {
        let ids = ["right", "wrong", "hinted", "hidden", "withdrawn", "early", "open"]
        var bank = BankSnapshot(questions: ids.map { sum($0, topic: "enzymes") }, flags: ["hidden": noon(2)])
        bank.questions[4].isRetired = true
        bank.uses = ids.map { id in
            QuestionUse(sessionID: "s", questionID: id, wasHinted: id == "hinted", optionID: id == "open" ? nil : id == "wrong" ? "b" : "a", used: noon(id == "early" ? 1 : 2))
        }
        let start = noon(2).millisecondsSince1970
        #expect(QuestionBank(bank).answeredRight { $0.millisecondsSince1970 >= start } == ["right", "hidden", "withdrawn"])
        #expect(Set(QuestionBank(bank).unsettled.map(\.id)) == ["wrong", "hinted", "open"])
    }
}
