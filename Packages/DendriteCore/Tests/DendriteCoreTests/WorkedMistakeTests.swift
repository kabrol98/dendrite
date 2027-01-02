import DendriteStoreSQLite
import Foundation
import Testing
@testable import DendriteCore

private let curriculum = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../../curriculum").standardizedFileURL

/// Made-up sums.
@Suite struct WorkedMistakeTests {
    private let syllabus: Syllabus
    private let ideas = [
        StudyIdea(id: "enzymes.order", topicID: "enzymes", name: "Order", mixUp: "Adds before multiplying"),
        StudyIdea(id: "transcription.order", topicID: "transcription", name: "Order", mixUp: "Adds first"),
    ]
    init() throws { syllabus = try Syllabus(Data(contentsOf: curriculum.appending(path: "syllabus.json"))) }

    private static let sample = #"""
        [{"id": "wm.enzymes.sum", "topic": "enzymes", "idea": "enzymes.order", "problem": "What is 2 + 3 × 4?", "steps": ["Plus and times.", "2 + 3 = 5.", "5 × 4 = 20."], "wrong_step": 2,
          "why": "Multiply first.", "fixed_steps": ["3 × 4 = 12.", "2 + 12 = 14."],
          "question": {"prompt": "What is 1 + 5 × 2?", "options": ["12", "11", "10", "8"], "key": 1, "explanation": "1 + 10 = 11."},
          "sources": [{"url": "https://openstax.org/books/made-up/pages/1-sums", "claim": "Multiply first."}]}]
        """#
    private func load(_ old: String = "wm.", _ new: String = "wm.", checkingWording: Bool = true) throws -> [WorkedMistake] {
        try #require(Self.sample.contains(old))
        return try WorkedMistakes(syllabus: syllabus, ideas: ideas, files: [Data(Self.sample.replacingOccurrences(of: old, with: new).utf8)], checkingWording: checkingWording).all
    }

    // MARK: Files

    @Test func aFileIsReadWithItsQuestion() throws {
        let mistake = try #require(load().first), content = mistake.question.content
        #expect(mistake.wrongStep == 1 && mistake.steps[mistake.wrongStep] == "2 + 3 = 5." && mistake.topicID == "enzymes" && mistake.ideaID == "enzymes.order")
        #expect(mistake.question.id == mistake.id && mistake.question.isFromWorkedMistake && mistake.question.origin == .starter)
        #expect(content.keyID == "b" && content.options.map(\.text) == ["12", "11", "10", "8"] && content.subtopic == "Order")
        #expect(content.hint == "A common mix-up here: adds before multiplying." && content.sources.map(\.title) == ["OpenStax: 1 sums"])
    }

    @Test(arguments: [
        ("\"id\": \"wm.enzymes", "\"id\": \"enzymes", WorkedMistakeError.badID("enzymes.sum")),
        ("wm.enzymes.sum", "wm.transcription.sum", .badID("wm.transcription.sum")),
        ("\"enzymes.order\"", "\"enzymes.gone\"", .badIdea("wm.enzymes.sum")),
        ("\"enzymes.order\"", "\"transcription.order\"", .badIdea("wm.enzymes.sum")),
        ("\"wrong_step\": 2", "\"wrong_step\": 0", .badSteps("wm.enzymes.sum")),
        ("\"wrong_step\": 2", "\"wrong_step\": 4", .badSteps("wm.enzymes.sum")),
        (", \"5 × 4 = 20.\"", "", .badSteps("wm.enzymes.sum")),
        ("[\"3 × 4 = 12.\", \"2 + 12 = 14.\"]", "[]", .badSteps("wm.enzymes.sum")),
        ("\"key\": 1", "\"key\": 4", .badOptions("wm.enzymes.sum")),
        (", \"8\"]", "]", .badOptions("wm.enzymes.sum")),
        ("\"12\", \"11\"", "\"11.\", \"11\"", .badOptions("wm.enzymes.sum")),
        ("\"Multiply first.\", \"fixed", "\" \", \"fixed", .badText("wm.enzymes.sum")),
        ("1 + 10 = 11.", "The answer is B.", .badText("wm.enzymes.sum")),
        ("openstax.org", "example.org", .badSource("wm.enzymes.sum")),
        ("openstax.org/books/made-up/pages/1-sums", "en.wikipedia.org/wiki/Sum", .badSource("wm.enzymes.sum")),
    ]) func aBrokenFileIsRejected(_ old: String, _ new: String, _ error: WorkedMistakeError) {
        #expect(throws: error) { try load(old, new) }
    }

    @Test func aNarrowTopicAndASecondCopyAreRejected() throws {
        let narrow = try #require(syllabus.topics.first { $0.parentID != nil }).id
        #expect(throws: WorkedMistakeError.badTopic("wm.\(narrow).sum")) { try load("enzymes", narrow) }
        #expect(throws: WorkedMistakeError.badID("wm.enzymes.sum")) { try WorkedMistakes(syllabus: syllabus, ideas: ideas, files: [Data(Self.sample.utf8), Data(Self.sample.utf8)]) }
    }

    /// Also once there are some.
    @Test func theShippedFilesLoadWithTheirIdeas() throws {
        func files(_ folder: String) throws -> [Data] {
            try FileManager.default.contentsOfDirectory(at: curriculum.appending(path: folder), includingPropertiesForKeys: nil)
                .filter { $0.pathExtension == "json" }.sorted { $0.lastPathComponent < $1.lastPathComponent }.map { try Data(contentsOf: $0) }
        }
        let named = try StudyIdea.named(in: files("ideas")), shipped = try WorkedMistakes(syllabus: syllabus, ideas: named, files: files("worked-mistakes")).all
        let library = try loadLibrary(), questions = try StarterQuestions(syllabus: syllabus, files: files("questions"), checkingWording: false).questions
        let tagged = try StudyIdeas(library: library, questions: questions, files: files("ideas"), worked: shipped)
        #expect(Set(named) == Set(tagged.ideas) && shipped.allSatisfy { tagged.idea(for: $0.id)?.id == $0.ideaID })
    }

    // MARK: In the bank

    private func bank(_ uses: [QuestionUse] = [], flags: [String: StudyMoment] = [:], shown: StudyMoment? = nil) throws -> QuestionBank {
        QuestionBank(BankSnapshot(questions: [sum("1a.q.one", topic: "enzymes"), try #require(load().first).question], flags: flags, sessions: [session("s", topic: "enzymes")] + (shown.map { [session("worked.x", topic: "enzymes", at: $0)] } ?? []), uses: uses))
    }
    private func answer(_ option: String?, _ at: StudyMoment, hinted: Bool = false, in id: String = "worked.x") -> QuestionUse {
        QuestionUse(sessionID: id, questionID: "wm.enzymes.sum", wasHinted: hinted, optionID: option, used: at)
    }

    @Test func nothingElseAsksItsQuestionAsANewOne() throws {
        let bank = try bank(), now = noon(1)
        #expect(bank.unused.map(\.id) == ["1a.q.one"] && bank.counts == ["enzymes": 1] && bank.standing("enzymes", at: now) == .init(unused: 1) && bank.unsettled.count == 1)
        guard case .question(let next) = bank.next(in: session("s", topic: "enzymes"), at: now) else { Issue.record("none"); return }
        #expect(next.id == "1a.q.one")
        let pool = SectionPool(.bioBiochem, passages: [], record: PassageRecord(), bank: bank, syllabus: syllabus)
        #expect(pool.questions.map(\.id) == ["1a.q.one"])
        #expect(QuestionBank(BankSnapshot(questions: [try #require(load().first).question])).standings(at: now).isEmpty, "a topic with nothing else has no questions to offer")
    }

    @Test func itsAnswerFollowsTheUsualRules() throws {
        let missed = try bank([answer("a", noon(1))])
        #expect(missed.standing("enzymes", at: noon(1, 5)) == .init(unused: 1, waiting: 1) && missed.standing("enzymes", at: noon(2)) == .init(unused: 1, due: 1))
        let right = try bank([answer("b", noon(1))])
        #expect(right.result(of: answer("b", noon(1))) == .right && right.answeredRight { _ in true } == ["wm.enzymes.sum"])
        #expect(right.reviews(at: noon(8)).map(\.isCheck) == [true] && right.reviews(at: noon(8)).allSatisfy(\.isDue))
    }

    @Test func oneIsNewUntilItIsAnsweredOrHidden() throws {
        let mistakes = try load()
        #expect(try bank().fresh(mistakes) == mistakes)
        #expect(try bank([answer("a", noon(1))]).fresh(mistakes).isEmpty && bank(flags: ["wm.enzymes.sum": noon(1)]).fresh(mistakes).isEmpty)
        #expect(QuestionBank(BankSnapshot()).fresh(mistakes).isEmpty, "not in the bank")
        var unreadable = BankSnapshot(questions: mistakes.map(\.question))
        #expect(QuestionBank(unreadable).fresh(mistakes) == mistakes)
        unreadable.unreadableUses = ["worked.x": ["wm.enzymes.sum"]]
        #expect(QuestionBank(unreadable).fresh(mistakes).isEmpty, "she did something with it that can't be read")
    }

    /// Her words are removed by the same step that saves her answer.
    @Test(arguments: StoreContractTests.Kind.allCases) func anAnswerAndSettingsAreSavedTogetherOrNotAtAll(_ kind: StoreContractTests.Kind) throws {
        try StoreContractTests().withStore(kind) { store in
            let words = Data("kumquat".utf8), worked = session("worked.x", topic: "enzymes")
            try store.saveStarterQuestions([try #require(load().first).question])
            try store.saveSetting("worked.open", words)
            let stranger = QuestionUse(sessionID: "worked.x", questionID: "none", optionID: "b", used: noon(1))
            #expect(throws: StudyStoreError.unknownQuestion("none")) { try store.saveSession(worked, use: stranger, hiding: nil, with: [("worked.open", nil), ("other", words)]) }
            #expect(try store.setting("worked.open") == words && store.setting("other") == nil && store.bank().sessions.isEmpty)
            try store.saveSession(worked, use: answer("b", noon(1)), hiding: nil, with: [("worked.open", nil), ("other", words)])
            #expect(try store.setting("worked.open") == nil && store.setting("other") == words && store.bank().uses.map(\.optionID) == ["b"])
        }
    }

    @Test func aFileThatStopsShippingKeepsItsAnswer() throws {
        let path = URL.temporaryDirectory.appending(path: UUID().uuidString + ".sqlite"), store = try SQLiteStudyStore(path: path.path(percentEncoded: false)), question = try #require(load().first).question
        defer { try? FileManager.default.removeItem(at: path) }
        try store.saveStarterQuestions([question])
        try store.saveSession(PracticeSession(id: "worked.x", topicID: "enzymes", length: .freestyle, started: noon(1), ended: noon(1)), use: answer("b", noon(1)), hiding: nil)
        try store.saveStarterQuestions([])
        let saved = try store.bank()
        #expect(saved.questions.map(\.isRetired) == [true] && saved.uses.count == 1)
    }

    // MARK: Her note

    private func note(openedOn day: Int, _ uses: [QuestionUse], shown: StudyMoment? = nil, hasStart: Bool = true, at now: StudyMoment) throws -> MixUpNotebook.Entry {
        var notebook = MixUpNotebook()
        notebook.add("n", "I add first.", by: .student, on: .init(topicID: "enzymes", subtopic: "Order", ideaID: "enzymes.order"), at: noon(day))
        notebook.update(from: try bank(uses, shown: hasStart ? shown ?? uses.first?.used : nil), idea: { $0 == "wm.enzymes.sum" ? "enzymes.order" : nil }, at: now)
        return try #require(notebook.entry("n"))
    }

    /// As with the new questions after work on a gap.
    @Test func aRightAnswerSortsOutANoteThatIsDue() throws {
        #expect(try note(openedOn: 1, [answer("b", noon(4))], at: noon(4, 1)).state == .sortedOut)
        #expect(try note(openedOn: 1, [answer("b", noon(3))], at: noon(3, 1)).state == .open, "too soon to show that it stuck")
        let missed = try note(openedOn: 1, [answer("a", noon(4))], at: noon(4, 1))
        #expect(missed.state == .open && missed.tries.map(\.result) == [.missed] && missed.daysAway(at: noon(4, 1)) == 7)
        #expect(try note(openedOn: 1, [answer("b", noon(4), hinted: true)], at: noon(4, 1)).state == .open)
    }

    /// It can wait on screen or in a saved place for days, after the explanation.
    @Test func aQuestionSheSawBeforeTheNoteWasDueDecidesNothing() throws {
        for option in ["b", "a"] {
            let early = try note(openedOn: 1, [answer(option, noon(4))], shown: noon(2), at: noon(4, 1))
            #expect(early.state == .open && early.tries.isEmpty)
        }
        #expect(try note(openedOn: 1, [answer("b", noon(5))], shown: noon(4), at: noon(5, 1)).state == .sortedOut)
        #expect(try note(openedOn: 3, [answer("b", noon(8))], shown: noon(1), at: noon(8, 1)).state == .open, "seen before the note was made")
    }

    @Test func anAnswerWhoseStartCannotBeReadDecidesNothing() throws {
        for option in ["b", "a"] {
            let entry = try note(openedOn: 1, [answer(option, noon(4))], hasStart: false, at: noon(4, 1))
            #expect(entry.state == .open && entry.tries.isEmpty)
        }
    }

    /// She answered with the clock ahead, and it was then set back.
    @Test func aLaterReviewIsNotTheFirstAnswerAfterTheClockIsSetBack() throws {
        let uses = [answer("a", noon(20)), answer("b", noon(8), in: "s")]
        let entry = try note(openedOn: 1, uses, shown: noon(2), at: noon(20, 1))
        #expect(entry.state == .open && entry.tries.isEmpty)
    }
}
