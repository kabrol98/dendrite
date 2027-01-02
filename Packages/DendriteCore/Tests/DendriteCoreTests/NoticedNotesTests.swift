@testable import DendriteCore
import Foundation
import Testing

/// The notes the app makes itself, from made-up answers. See `TopicStrengthTests.Evidence`.
@Suite struct NoticedNotesTests {
    private struct Desk {
        var evidence = TopicStrengthTests.Evidence()
        var ideas: [String: String] = [:]
        var notebook = MixUpNotebook()
        var choices = NotebookChoices()
        var reports = ExamReports()
        var lessons: [String: StudyMoment] = [:]

        func notes(_ now: StudyMoment = noon(28)) throws -> [NoticedNote] { try record(now).notes(beside: notebook, removed: choices.removed) }
        /// "Not me" or Delete, with what is there now.
        mutating func remove(_ id: String) throws { choices.remove(id, covers: try record().evidence(for: id)) }
        func record(_ now: StudyMoment = noon(28)) throws -> NoticedRecord {
            var snapshot = evidence.bank
            snapshot.questions = evidence.questions
            let library = try evidence.library()
            return NoticedRecord(
                bank: QuestionBank(snapshot, discussed: evidence.discussed), cards: CardSchedule(cards: RecallCards(library: library), record: evidence.facts), history: StudyHistory(evidence.observations),
                discussed: evidence.discussed, strengths: try evidence.strengths(), mistakes: evidence.mistakes, reports: reports, syllabus: library.syllabus, idea: { ideas[$0] }, lessons: lessons, now: now)
        }
        func ids(_ now: StudyMoment = noon(28)) throws -> [String] { try notes(now).map(\.id) }
        func guesses() throws -> [String] { try ids().filter { $0.hasPrefix("idea:") } }
        func note(_ id: String, _ now: StudyMoment = noon(28)) throws -> NoticedNote? { try notes(now).first { $0.id == id } }
    }

    private let right = FactReview.Response.typed("yes", isRight: true), wrong = FactReview.Response.typed("no", isRight: false)
    private let point = MixUpNotebook.Point(topicID: "enzymes", ideaID: "i")

    private func desk() -> Desk {
        var desk = Desk()
        desk.ideas = ["q1": "i", "q2": "i", "q3": "i", "q4": "i", "t1": "i", "q9": "other"]
        return desk
    }

    // MARK: Maybe

    @Test func aGuessNeedsTwoMissesOnTheSameIdea() throws {
        var desk = desk()
        desk.evidence.session(noon(1), wrong: ["q1", "q9"])
        #expect(try desk.guesses().isEmpty, "one miss on each of two ideas")
        desk.evidence.session(noon(2), wrong: ["q1"])
        #expect(try desk.guesses().isEmpty, "the same question twice is one")
        desk.evidence.card("t1", wrong, noon(3))
        let note = try #require(try desk.note("idea:i"))
        #expect(note.kind == .maybe(ideaID: "i") && note.count == 2 && note.itemIDs == ["q1", "t1"] && note.topicID == "enzymes" && note.first == noon(2) && note.last == noon(3))
    }

    @Test func helpAndHiddenQuestionsSayNothing() throws {
        var desk = desk()
        desk.evidence.session(noon(1), wrong: ["q1", "q2"])
        desk.evidence.bank.flags["q2"] = noon(1)
        #expect(try desk.guesses().isEmpty)
        desk.evidence.bank.flags = [:]
        desk.evidence.session(noon(2), hinted: ["q1", "q2"])
        #expect(try desk.guesses() == ["idea:i"], "a hint doesn't clear it either")

        var hinted = self.desk()
        for id in ["q1", "q2"] { hinted.evidence.bank.uses.append(QuestionUse(sessionID: "s", questionID: id, wasHinted: true, optionID: "b", used: noon(1))) }
        #expect(try hinted.guesses().isEmpty, "nor is a wrong answer after one a miss")
    }

    @Test func aRightAnswerEndsTheGuess() throws {
        var desk = desk()
        desk.evidence.session(noon(1), wrong: ["q1", "q2"])
        desk.evidence.session(noon(2), right: ["q3"])
        #expect(try desk.guesses().isEmpty)
        desk.evidence.session(noon(3), wrong: ["q4"])
        #expect(try desk.note("idea:i")?.count == 3)
    }

    @Test func notMeHoldsForTheSameAnswersOnly() throws {
        var desk = desk()
        desk.evidence.session(noon(1), wrong: ["q1", "q2"])
        try desk.remove("idea:i")
        #expect(try desk.guesses().isEmpty)
        desk.evidence.session(noon(3), wrong: ["q1"])
        #expect(try desk.guesses().isEmpty, "one new miss isn't two")
        desk.evidence.session(noon(4), wrong: ["q3"])
        #expect(try desk.note("idea:i")?.itemIDs == ["q1", "q3"])
    }

    @Test func anIdeaSheNotedIsNotGuessedAtAgain() throws {
        var desk = desk()
        desk.evidence.session(noon(1), wrong: ["q1", "q2"])
        desk.notebook.add("n", "Mine.", by: .student, on: point, itemID: nil, at: noon(2))
        desk.evidence.session(noon(2, 5), wrong: ["q3", "q4"])
        #expect(try desk.guesses().isEmpty)
        desk.notebook = MixUpNotebook()
        #expect(try desk.guesses() == ["idea:i"])
    }

    // MARK: Facts

    @Test func aFactIsForgottenAfterThreeDaysOfMisses() throws {
        var desk = Desk()
        desk.evidence.card("t1", wrong, noon(1))
        desk.evidence.card("t1", wrong, noon(1, 30))
        desk.evidence.card("t1", .shown, noon(3))
        #expect(try desk.note("cards:enzymes") == nil, "twice on a day is once")
        desk.evidence.card("t1", wrong, noon(5))
        desk.evidence.card("t2", wrong, noon(5))
        var note = try #require(try desk.note("cards:enzymes"))
        #expect(note.kind == .forgotten(cards: ["t1"]) && note.state == .noticed && note.count == 3)
        desk.evidence.card("t1", right, noon(6))
        #expect(try desk.note("cards:enzymes")?.state == .working)
        desk.evidence.card("t1", right, noon(9))
        note = try #require(try desk.note("cards:enzymes", noon(10)))
        #expect(note.state == .sortedOut(noon(9)))
        #expect(try desk.note("cards:enzymes", noon(24)) == nil, "it leaves the list later")
        desk.evidence.card("t1", wrong, noon(12))
        #expect(try desk.note("cards:enzymes", noon(13)) == nil, "it takes three again")
    }

    @Test func aRemovedFactNeedsNewMisses() throws {
        var desk = Desk()
        for day in [1, 3, 5] { desk.evidence.card("t1", wrong, noon(day)) }
        try desk.remove("cards:enzymes")
        for day in [7, 9] { desk.evidence.card("t1", wrong, noon(day)) }
        #expect(try desk.note("cards:enzymes") == nil)
        desk.evidence.card("t1", wrong, noon(11))
        #expect(try desk.note("cards:enzymes")?.count == 3)
    }

    // MARK: Topics

    private func q(_ range: ClosedRange<Int>) -> [String] { range.map { "q\($0)" } }

    @Test func aWeakTopicFollowsItsLabel() throws {
        var desk = Desk()
        desk.evidence.session(noon(1), wrong: q(1...4))
        #expect(try desk.ids().isEmpty)
        desk.evidence.session(noon(1, 5), wrong: ["q5"])
        #expect(try desk.note("topic:enzymes")?.state == .noticed)
        desk.lessons["enzymes"] = noon(2)
        #expect(try desk.note("topic:enzymes")?.state == .working)
        desk.evidence.session(noon(3), right: q(6...15))
        #expect(try desk.ids().isEmpty)
    }

    @Test func aRemovedTopicNeedsTwoMissesOrAnExamMistake() throws {
        var desk = Desk()
        desk.evidence.session(noon(1), wrong: q(1...5))
        try desk.remove("topic:enzymes")
        desk.evidence.session(noon(3), wrong: ["q6"])
        #expect(try desk.ids().isEmpty)
        var exam = desk
        exam.evidence.mistake("kinetics", exam: 3, logged: noon(4))
        #expect(try exam.ids() == ["topic:enzymes"])
        desk.evidence.session(noon(4), wrong: ["q7"])
        #expect(try desk.ids() == ["topic:enzymes"])
    }

    /// Labels and counts come from answers, whatever the notebook holds.
    @Test func aNoteChangesNoLabel() throws {
        var desk = desk()
        desk.evidence.session(noon(1), wrong: q(1...5))
        let before = try desk.evidence.strengths().standings
        for id in ["topic:enzymes", "idea:i"] { try desk.remove(id) }
        desk.notebook.add("n", "Mine.", by: .student, on: point, itemID: nil, at: noon(2))
        _ = try desk.notes()
        #expect(try desk.evidence.strengths().standings == before)
    }

    // MARK: Areas and exams

    private func report(_ id: String, imported: Int, right: Int = 2) -> ExamReport {
        ExamReport(exam: LoggedExam(id: id, name: "Trial \(id)", day: noon(1).localDay), printed: .init(name: nil, day: nil), imported: noon(imported).localDay, counts: [.area(1): .init(right: right, total: 20), .area(2): .init(right: 18, total: 20)])
    }

    @Test func aLowAreaIsOneNoteAndNamesNoTopic() throws {
        var desk = Desk()
        desk.reports.save(report("a", imported: 2))
        let note = try #require(try desk.note("area:1"))
        #expect(note.topicID == nil && note.count == 18 && note.state == .noticed)
        #expect(try desk.ids() == ["area:1"], "never a note about one topic")
        desk.evidence.session(noon(3), wrong: ["q1"])
        #expect(try desk.note("area:1")?.state == .working)
        try desk.remove("area:1")
        #expect(try desk.ids().isEmpty)
        var later = report("b", imported: 6)
        desk.reports.save(later)
        #expect(try desk.ids() == ["area:1"])
        try desk.remove("area:1")
        later.imported = noon(20).localDay
        desk.reports.save(later)
        #expect(try desk.ids().isEmpty, "the same report again is nothing new")
    }

    /// The questions ask about topics nobody knows anything about, until there are none.
    @Test func anAreaAsksAboutItsUnknownTopics() throws {
        var desk = Desk()
        desk.reports.save(report("a", imported: 2))
        desk.evidence.session(noon(3), wrong: q(1...3))
        var snapshot = desk.evidence.bank
        snapshot.questions = desk.evidence.questions
        #expect(CheckUp.questions(in: 1, try desk.evidence.strengths(), QuestionBank(snapshot), at: noon(4)).map(\.topicID) == ["enzymes"])
        #expect(CheckUp.questions(in: 2, try desk.evidence.strengths(), QuestionBank(snapshot), at: noon(4)).map(\.topicID) == ["cells"])
        desk.evidence.session(noon(4), right: q(4...7))
        #expect(try desk.note("area:1") == nil)
    }

    @Test func howSheTakesExamsComesFromTheLatestOne() throws {
        var desk = Desk()
        desk.evidence.mistake(nil, exam: 1, .ranOutOfTime, logged: noon(2))
        desk.evidence.mistake(nil, exam: 1, .misread, logged: noon(2))
        #expect(try desk.ids().isEmpty)
        desk.evidence.mistake(nil, exam: 1, .ranOutOfTime, logged: noon(2, 1))
        #expect(try desk.note("exam:\(MistakeReason.ranOutOfTime.rawValue)")?.count == 2)
        desk.evidence.bank.passageSessions["p"] = noon(3)
        #expect(try desk.notes().map(\.state) == [.working])
        var removed = desk
        try removed.remove("exam:\(MistakeReason.ranOutOfTime.rawValue)")
        #expect(try removed.ids().isEmpty)
        desk.evidence.mistake(nil, exam: 8, .reasoningSlip, logged: noon(9))
        #expect(try desk.ids().isEmpty, "the later one went differently")
    }

    // MARK: What she decided

    @Test func choicesAreKept() throws {
        var choices = NotebookChoices()
        choices.reword("topic:a", "  Mine. ")
        choices.reword("topic:a", " ")
        #expect(choices.wordings == ["topic:a": "Mine."])
        choices.choose("idea:i", at: noon(2))
        #expect(choices.today(at: noon(2, 5)) == "idea:i" && !choices.isChosen(at: noon(3)) && choices.today(at: noon(3)) == nil)
        choices.choose("cards:a", cards: ["t1", "t2"], at: noon(3))
        #expect(choices.cards(at: noon(3, 5)) == ["t1", "t2"] && choices.cards(at: noon(4)).isEmpty)
        choices.remove("topic:a", covers: ["x"])
        #expect(choices.wordings.isEmpty && choices.removed["topic:a"]?.covers == ["x"])
        #expect(try JSONDecoder().decode(NotebookChoices.self, from: JSONEncoder().encode(choices)) == choices)
        choices.putBack("topic:a", removed: nil, wording: "Mine.")
        #expect(choices.removed.isEmpty && choices.wordings == ["topic:a": "Mine."])
    }

    @Test func aDeletedNoteCanBePutBack() {
        var notebook = MixUpNotebook()
        notebook.add("n", "Mine.", by: .student, on: point, itemID: "q1", at: noon(1))
        let before = notebook
        let deleted = notebook.delete("n")!
        notebook.putBack(deleted)
        #expect(notebook.entries == before.entries && notebook.deletedItemIDs == before.deletedItemIDs)
    }

    /// As if she had never deleted it: the session it came from can still take her yes back.
    @Test func puttingBackKeepsTheYesOfItsSession() {
        var notebook = MixUpNotebook()
        notebook.confirm("n", "Mine.", on: point, itemID: "q1", answer: nil, in: "s", at: noon(1))
        let before = notebook, deleted = notebook.delete("n")!
        #expect(deleted.sessionID == "s")
        notebook.putBack(deleted)
        #expect(notebook == before && notebook.confirmed(in: "s")?.id == "n")
        notebook.takeBack(in: "s")
        #expect(notebook.entries.isEmpty)
    }

    // MARK: Dismissed for good

    /// An earlier version only keeps which question the deleted note was about.
    @Test func aNoteDeletedInAnEarlierVersionStaysAway() throws {
        var desk = desk()
        desk.evidence.session(noon(1), wrong: ["q1", "q2"])
        desk.notebook.add("n", "Mine.", by: .tutor, on: point, itemID: "q1", at: noon(1, 5))
        desk.notebook.delete("n")
        #expect(try desk.guesses() == ["idea:i"], "nothing says so yet")
        func settle() throws { desk.choices.settle(desk.notebook.deletedItemIDs, with: try desk.record()) }
        #expect(!desk.choices.isSettled(desk.notebook.deletedItemIDs) { desk.ideas[$0] })
        try settle()
        #expect(try desk.guesses().isEmpty && desk.choices.isSettled(desk.notebook.deletedItemIDs) { desk.ideas[$0] })
        desk.evidence.session(noon(3), wrong: ["q3"])
        try settle()
        #expect(try desk.guesses().isEmpty)
        desk.evidence.session(noon(4), wrong: ["q4"])
        try settle()
        #expect(try desk.note("idea:i")?.itemIDs == ["q3", "q4"], "it covers only what there was")
        // Without its idea nobody can say what it was about yet.
        desk.notebook.add("m", "Mine.", by: .tutor, on: .init(topicID: "enzymes"), itemID: "q8", at: noon(5))
        desk.notebook.delete("m")
        #expect(desk.choices.isSettled(desk.notebook.deletedItemIDs) { desk.ideas[$0] })
        desk.ideas["q8"] = "other"
        #expect(!desk.choices.isSettled(desk.notebook.deletedItemIDs) { desk.ideas[$0] })
    }

    /// The clock was days ahead while she answered and said "Not me", and then it was set right.
    @Test func noClockBringsADismissedNoteBack() throws {
        var desk = desk()
        desk.evidence.session(noon(9), wrong: q(1...5))
        for day in [7, 8, 9] { desk.evidence.card("t2", wrong, noon(day)) }
        for id in ["r1", "r2"] { desk.evidence.mistakes.save(ExamMistake(id: id, examID: "e", section: .cars, topicID: nil, reason: .misread, logged: noon(9)), on: LoggedExam(id: "e", name: "E", day: noon(1).localDay)) }
        let all = try desk.ids(noon(9))
        #expect(all.count == 4)
        for id in all { try desk.remove(id) }
        #expect(try desk.ids(noon(9)).isEmpty && desk.ids(noon(4)).isEmpty)
        // New answers still do, although they are dated before the dismissal.
        desk.evidence.session(noon(4), wrong: ["q6", "q7"])
        #expect(try desk.ids(noon(5)) == ["topic:enzymes"])
    }

    /// A question she hid, dismissed along with the rest, and brought back.
    @Test func aHiddenAnswerIsCoveredToo() throws {
        var desk = desk()
        desk.evidence.session(noon(1), wrong: ["q1", "q2", "q3"])
        desk.evidence.bank.flags["q3"] = noon(1)
        try desk.remove("idea:i")
        desk.evidence.bank.flags = [:]
        desk.evidence.session(noon(3), wrong: ["q4"])
        #expect(try desk.guesses().isEmpty)
    }

    /// Dismissing the video leaves the topic where `toWorkOn` has it.
    @Test func dismissingTheVideoKeepsTheTopic() throws {
        var desk = Desk()
        desk.evidence.session(noon(1), wrong: ["q1"])
        desk.evidence.session(noon(3), wrong: ["q2"])
        #expect(try desk.ids() == ["topic:enzymes"] && desk.evidence.strengths().toWorkOn.first?.rewatch != nil)
        desk.evidence.dismissed = ["enzymes": noon(4).localDay]
        #expect(try desk.evidence.strengths().toWorkOn.map(\.id) == ["enzymes"] && desk.ids() == ["topic:enzymes"])
    }

    @Test func aCardSheKnowsIsNotForgotten() throws {
        var desk = Desk()
        for day in [1, 3, 5] { for card in ["t1", "t2"] { desk.evidence.card(card, wrong, noon(day)) } }
        desk.evidence.facts.marks[.known] = ["t1": noon(6)]
        #expect(try desk.note("cards:enzymes")?.kind == .forgotten(cards: ["t2"]))
        desk.evidence.facts.marks[.known]?["t2"] = noon(6)
        #expect(try desk.note("cards:enzymes") == nil)
    }

    // MARK: Wording

    @Test func aGuessSaysMay() {
        func words(_ mixUp: String, _ isConfirmed: Bool = false) -> String { StudyIdea(id: "i", topicID: "t", name: "N", mixUp: mixUp).sentence(isConfirmed: isConfirmed) }
        #expect(words("Thinks it is two") == "You may think it is two." && words("Thinks it is two", true) == "You think it is two.")
        #expect(words("Counts the bonds and forgets the pairs") == "You may count the bonds and forget the pairs.")
        #expect(words("Matches it") == "You may match it." && words("Applies it") == "You may apply it." && words("Confuses it") == "You may confuse it.")
    }

    @Test func everyShippedGuessReadsAsASentence() throws {
        let folder = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../../../curriculum/ideas").standardizedFileURL
        var count = 0
        for file in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) where file.pathExtension == "json" {
            let json = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any]), topics = try #require(json["topics"] as? [String: [[String: Any]]])
            for idea in topics.values.joined() {
                let mixUp = try #require(idea["mix_up"] as? String), sentence = StudyIdea(id: "i", topicID: "t", name: "", mixUp: mixUp).sentence(isConfirmed: false), words = sentence.split(separator: " ")
                #expect(sentence.hasPrefix("You may ") && sentence.hasSuffix(".") && !sentence.hasSuffix(".."), "\(sentence)")
                #expect(words[2].first!.isLowercase && (!words[2].hasSuffix("s") || ["miss", "guess"].contains(words[2])), "\(sentence)")
                count += 1
            }
        }
        #expect(count > 800)
    }
}
