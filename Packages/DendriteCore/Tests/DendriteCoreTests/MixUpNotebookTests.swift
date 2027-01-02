import DendriteCore
import Foundation
import Testing

private let wording = "You counted the ten as the first step."

@Suite struct MixUpNotebookTests {
    /// Made-up questions, and the answers so far.
    private struct Desk {
        var questions: [BankQuestion]
        var uses: [QuestionUse] = []
        var flags: [String: StudyMoment] = [:]
        var discussed = Discussions()
        /// Question or card to idea.
        var ideas: [String: String] = [:]
        var bank: QuestionBank { QuestionBank(BankSnapshot(questions: questions, flags: flags, sessions: [], uses: uses), discussed: discussed) }

        mutating func answer(_ id: String, right: Bool, _ at: StudyMoment, hint: Bool = false, in session: String = "s") {
            uses.append(QuestionUse(sessionID: session, questionID: id, wasHinted: hint, optionID: right ? "a" : "b", used: at))
        }
        func update(_ notebook: inout MixUpNotebook, _ now: StudyMoment) { notebook.update(from: bank, idea: { ideas[$0] }, at: now) }
        func today(_ notebook: inout MixUpNotebook, _ now: StudyMoment) -> MixUpNotebook.Entry? {
            notebook.chooseToday(from: bank, idea: { ideas[$0] }, at: now)
            return notebook.today(at: now)
        }
    }

    private func desk() -> Desk { Desk(questions: [sum("q1"), sum("q2"), sum("q3"), sum("q4"), sum("other", subtopic: "Taking away")]) }

    private func notebook(_ at: StudyMoment = noon(1), idea: String? = nil, subtopic: String? = "Adding") -> MixUpNotebook {
        var notebook = MixUpNotebook()
        notebook.confirm("n", wording, on: .init(topicID: "t", subtopic: subtopic, ideaID: idea), itemID: "q1", answer: "Option b", in: "gaps.1", at: at)
        return notebook
    }

    private func add(_ notebook: inout MixUpNotebook, _ id: String, item: String? = nil, _ at: StudyMoment) {
        notebook.add(id, "Note \(id).", by: .student, on: .init(topicID: "t"), itemID: item, at: at)
    }

    // MARK: Writing

    @Test func aNoteKeepsWhereItCameFrom() throws {
        let notebook = notebook(), entry = try #require(notebook.entry("n"))
        #expect(entry.sentence == wording && entry.author == .tutor && entry.source == .tutor && entry.itemID == "q1" && entry.answer == "Option b")
        #expect(entry.made == noon(1) && entry.state == .open && entry.tries.isEmpty && entry.nextDay(at: noon(1)) == LocalDay("2026-12-04"))
        #expect(try JSONDecoder().decode(MixUpNotebook.self, from: JSONEncoder().encode(notebook)) == notebook)
    }

    @Test func notesOnTheSameQuestionAreJoined() throws {
        var notebook = notebook()
        notebook.confirm("m", "You swapped the two.", on: .init(topicID: "t"), itemID: "q1", answer: "Option c", in: "gaps.2", at: noon(2))
        var entry = try #require(notebook.entries.first)
        #expect(notebook.entries.count == 1 && entry.id == "n" && entry.sentence == "You swapped the two." && entry.answer == "Option c" && entry.made == noon(2))
        #expect(entry.opened == noon(1), "it stays as old as it is")
        // Her own wording outlasts the tutor's.
        notebook.correct("n", to: "I start one too late.", on: entry.point, at: noon(2))
        notebook.confirm("m", wording, on: .init(topicID: "t"), itemID: "q1", answer: nil, in: "gaps.3", at: noon(3))
        entry = try #require(notebook.entries.first)
        #expect(entry.sentence == "I start one too late." && entry.author == .student && entry.source == .tutor && entry.answer == "Option c")
        // Notes of her own on no question are never joined.
        add(&notebook, "a", noon(3))
        add(&notebook, "b", noon(3))
        #expect(notebook.entries.count == 3)
    }

    @Test func aDeletedOneStaysDeletedUnlessSheWritesItAgain() {
        var notebook = notebook()
        notebook.delete("n")
        notebook.confirm("m", wording, on: .init(topicID: "t"), itemID: "q1", answer: nil, in: "gaps.2", at: noon(2))
        #expect(notebook.add("l", wording, by: .lesson, on: .init(topicID: "t"), itemID: "q1", at: noon(2)) == nil)
        #expect(notebook.entries.isEmpty && notebook.confirmed(in: "gaps.2") == nil && notebook.deletedItemIDs == ["q1"])
        notebook.confirm("o", wording, on: .init(topicID: "t"), itemID: "q2", answer: nil, in: "gaps.2", at: noon(2))
        #expect(notebook.entries.map(\.id) == ["o"], "another question is another source")
        add(&notebook, "mine", item: "q1", noon(3))
        #expect(notebook.entry("mine") != nil && notebook.deletedItemIDs.isEmpty)
    }

    @Test func aYesTakenBackLeavesNoTrace() {
        var notebook = notebook()
        notebook.takeBack(in: "gaps.other")
        #expect(notebook.entries.count == 1)
        notebook.takeBack(in: "gaps.1")
        #expect(notebook.entries.isEmpty && notebook.deletedItemIDs.isEmpty)
        // One that was there before is as it was.
        notebook = self.notebook()
        let before = notebook.entries
        notebook.confirm("m", "You swapped the two.", on: .init(topicID: "t"), itemID: "q1", answer: nil, in: "gaps.2", at: noon(2))
        notebook.takeBack(in: "gaps.2")
        #expect(notebook.entries == before)
    }

    @Test func whatSheChangedHerselfOutlastsATakenBackYes() throws {
        // A new note, reworded or moved.
        for (sentence, point) in [("I start one too late.", MixUpNotebook.Point(topicID: "t", subtopic: "Adding")), (wording, .init(topicID: "u"))] {
            var notebook = notebook()
            notebook.correct("n", to: sentence, on: point, at: noon(1, 1))
            let hers = notebook.entries
            notebook.takeBack(in: "gaps.1")
            #expect(notebook.entries == hers)
        }
        // Saving without a change is none.
        var notebook = notebook()
        notebook.correct("n", to: wording, on: notebook.entries[0].point, at: noon(1, 1))
        notebook.takeBack(in: "gaps.1")
        #expect(notebook.entries.isEmpty)
        // On an older note the yes goes and her change stays.
        notebook = self.notebook()
        notebook.confirm("m", "You swapped the two.", on: .init(topicID: "t"), itemID: "q1", answer: "Option c", in: "gaps.2", at: noon(2))
        notebook.correct("n", to: "You swapped the two.", on: .init(topicID: "u"), at: noon(2, 1))
        var twice = notebook
        notebook.takeBack(in: "gaps.2")
        let entry = try #require(notebook.entry("n"))
        #expect(entry.sentence == wording && entry.point.topicID == "u" && entry.answer == "Option b" && entry.made == noon(1))
        // She starts over and says yes once more in between.
        twice.confirm("o", "You lost the ten.", on: .init(topicID: "t"), itemID: "q1", answer: "Option c", in: "gaps.2", at: noon(2, 2))
        twice.takeBack(in: "gaps.2")
        #expect(twice.entries == notebook.entries)
        // One she writes on the same question is hers too.
        notebook = self.notebook()
        add(&notebook, "x", item: "q1", noon(1, 1))
        notebook.takeBack(in: "gaps.1")
        #expect(notebook.entries.map(\.sentence) == ["Note x."])
    }

    @Test func theSameIdeaUnderAnotherNameIsNoMove() throws {
        var notebook = notebook(idea: "t.add"), desk = desk()
        desk.ideas = ["q1": "t.add", "q2": "t.add"]
        desk.answer("q2", right: true, noon(4))
        desk.update(&notebook, noon(4))
        #expect(notebook.entry("n")?.state == .sortedOut)
        notebook.correct("n", to: wording, on: .init(topicID: "t", subtopic: "Adding numbers", ideaID: "t.add"), at: noon(5))
        #expect(notebook.entry("n")?.state == .sortedOut && notebook.entry("n")?.tries.count == 1)
    }

    /// The name alone doesn't say that it is the same idea.
    @Test func anIdeaWhereThereWasNoneIsAMove() throws {
        var notebook = notebook(), desk = desk()
        desk.ideas = ["q1": "t.carry", "q2": "t.carry"]
        desk.answer("q2", right: true, noon(4))
        desk.update(&notebook, noon(4))
        #expect(notebook.entry("n")?.state == .sortedOut)
        notebook.correct("n", to: wording, on: .init(topicID: "t", subtopic: "Adding", ideaID: "t.add"), at: noon(5))
        #expect(notebook.entry("n")?.state == .open && notebook.entry("n")?.tries.isEmpty == true)
    }

    /// It was answered before the note was about it.
    @Test func anAnswerFromBeforeTheMoveDoesNotCount() throws {
        var notebook = MixUpNotebook(), desk = desk()
        desk.ideas = ["q2": "t.add"]
        _ = notebook.add("n", "I lose the ten.", by: .student, on: .init(topicID: "t"), at: noon(1))
        desk.answer("q2", right: true, noon(4))
        notebook.correct("n", to: "I lose the ten.", on: .init(topicID: "t", subtopic: "Adding", ideaID: "t.add"), at: noon(5))
        desk.update(&notebook, noon(5, 1))
        #expect(notebook.entry("n")?.state == .open && notebook.entry("n")?.tries.isEmpty == true)
    }

    @Test func takingAYesBackNeverOpensMoreThanFit() throws {
        var notebook = notebook()
        notebook.correct("n", to: "I start one too late.", on: .init(topicID: "t", subtopic: "Adding"), at: noon(1, 1))
        for number in 1...MixUpNotebook.mostOpen { add(&notebook, "new\(number)", noon(2)) }
        #expect(notebook.entry("n")?.state == .setAside)
        notebook.takeBack(in: "gaps.1")
        #expect(notebook.entries(.open).count == MixUpNotebook.mostOpen && notebook.entry("n")?.sentence == "I start one too late." && notebook.entry("n")?.state == .setAside)
    }

    @Test func movingANoteClearsItsAnswersAndNewWordingDoesNot() throws {
        var sorted = notebook(idea: "t.carry"), desk = desk()
        desk.ideas = ["q2": "t.carry", "q3": "t.round"]
        desk.answer("q2", right: true, noon(4))
        desk.answer("q3", right: true, noon(5))
        desk.update(&sorted, noon(5))
        let point = sorted.entries[0].point
        #expect(sorted.entry("n")?.state == .sortedOut)
        var reworded = sorted
        reworded.correct("n", to: "I start one too late.", on: point, at: noon(6))
        #expect(reworded.entry("n")?.sortedOut == noon(4) && reworded.entry("n")?.tries.count == 1 && reworded.entry("n")?.sentence == "I start one too late.")
        for other in [MixUpNotebook.Point(topicID: "t", subtopic: "Adding", ideaID: "t.round"), .init(topicID: "u")] {
            var moved = sorted
            moved.correct("n", to: wording, on: other, at: noon(6))
            desk.update(&moved, noon(6))
            let entry = try #require(moved.entry("n"))
            #expect(entry.state == .open && entry.sortedOut == nil && entry.tries.isEmpty && entry.point == other && entry.nextDay(at: noon(6)) == LocalDay("2026-12-09"))
        }
    }

    @Test func emptyAndVeryLongTextIsRefused() {
        var notebook = MixUpNotebook()
        for text in ["", " \n ", String(repeating: "a", count: 401)] { #expect(notebook.add("n", text, by: .student, on: .init(topicID: "t"), at: noon(1)) == nil) }
        #expect(notebook.add("n", " One\n  line ", by: .student, on: .init(topicID: "t"), at: noon(1))?.sentence == "One line")
        notebook.correct("n", to: " ", on: .init(topicID: "t"), at: noon(1))
        #expect(notebook.entry("n")?.sentence == "One line")
    }

    @Test func theOldestOfThirteenIsSetAsideAndCanComeBack() throws {
        var notebook = MixUpNotebook()
        for index in 0..<13 { add(&notebook, "n\(index)", noon(1, index)) }
        #expect(notebook.entries(.open).count == 12 && notebook.entries(.setAside).map(\.id) == ["n0"] && notebook.entries.count == 13)
        notebook.reopen("n0", at: noon(2))
        #expect(notebook.entry("n0")?.state == .open && notebook.entries(.setAside).map(\.id) == ["n1"])
        #expect(notebook.entry("n0")?.nextDay(at: noon(2)) == LocalDay("2026-12-05"))
    }

    // MARK: Coming back

    @Test func itComesBackAfterThreeDaysThenLaterEachTime() throws {
        var notebook = notebook(), desk = desk()
        #expect(desk.today(&notebook, noon(3)) == nil)
        #expect(desk.today(&notebook, noon(4))?.id == "n")
        desk.answer("q2", right: false, noon(4, 1))
        desk.update(&notebook, noon(4, 1))
        var entry = try #require(notebook.entry("n"))
        #expect(entry.state == .open && entry.tries.map(\.result) == [.missed] && entry.nextDay(at: noon(4, 1)) == LocalDay("2026-12-11"))
        #expect(notebook.today(at: noon(4, 2))?.id == "n", "done for today")
        #expect(desk.today(&notebook, noon(10)) == nil)
        desk.answer("q3", right: false, noon(11))
        desk.update(&notebook, noon(11))
        entry = try #require(notebook.entry("n"))
        #expect(entry.tries.map(\.questionID) == ["q2", "q3"] && entry.nextDay(at: noon(11)) == LocalDay("2026-12-25"))
    }

    @Test func aRightAnswerToANewQuestionSortsItOutAndSheCanReopenIt() throws {
        var notebook = notebook(), desk = desk()
        desk.answer("q2", right: true, noon(4))
        desk.update(&notebook, noon(4))
        let once = notebook
        desk.update(&notebook, noon(5))
        #expect(notebook == once, "reading the same answers again changes nothing")
        #expect(notebook.entry("n")?.state == .sortedOut && notebook.entry("n")?.sortedOut == noon(4) && notebook.entry("n")?.nextDay(at: noon(4)) == nil)
        #expect(notebook.today(at: noon(4)) == nil, "it was never chosen that day")
        notebook.reopen("n", at: noon(5))
        desk.update(&notebook, noon(6))
        let entry = try #require(notebook.entry("n"))
        #expect(entry.state == .open && entry.sortedOut == nil && entry.tries.count == 1 && entry.nextDay(at: noon(6)) == LocalDay("2026-12-08"))
        // The mix-up again, on the same question.
        desk.answer("q3", right: true, noon(8))
        desk.update(&notebook, noon(8))
        notebook.confirm("m", wording, on: entry.point, itemID: "q1", answer: nil, in: "gaps.2", at: noon(9))
        #expect(notebook.entry("n")?.state == .open)
    }

    /// Neither too early, nor with a hint, after seeing the answer, a second time, or on another point.
    @Test func otherAnswersChangeNothing() {
        let before = notebook()
        func check(_ note: Comment, _ edit: (inout Desk) -> Void) {
            var (notebook, desk) = (before, desk())
            edit(&desk)
            desk.update(&notebook, noon(9))
            #expect(notebook == before, note)
        }
        check("too early") { $0.answer("q2", right: true, noon(3)) }
        check("with a hint") { $0.answer("q2", right: true, noon(5), hint: true) }
        check("wrong with a hint") { $0.answer("q2", right: false, noon(5), hint: true) }
        check("with a hint, then again without") { $0.answer("q2", right: false, noon(5), hint: true); $0.answer("q2", right: true, noon(7)) }
        check("after seeing it that day") { $0.discussed.add(["q2"], at: noon(5)); $0.answer("q2", right: true, noon(5, 1)) }
        check("wrong after seeing it that day") { $0.discussed.add(["q2"], at: noon(5)); $0.answer("q2", right: false, noon(5, 1)) }
        check("seen before") { $0.answer("q2", right: false, noon(1, 1)); $0.answer("q2", right: true, noon(6)) }
        check("shown before") { $0.uses = [QuestionUse(sessionID: "x", questionID: "q2", used: noon(2))]; $0.answer("q2", right: true, noon(6)) }
        check("the question it came from") { $0.answer("q1", right: true, noon(6)) }
        check("another subtopic") { $0.answer("other", right: true, noon(6)) }
        check("another topic") { $0.questions.append(sum("far", topic: "u")); $0.answer("far", right: true, noon(6)) }
    }

    @Test func theSameIdeaCountsWhateverTheSubtopicIsCalled() {
        var notebook = notebook(idea: "t.carry"), desk = desk()
        desk.ideas = ["other": "t.carry"]
        #expect(notebook.question(for: notebook.entries[0], in: desk.bank, idea: { desk.ideas[$0] })?.question.id == "other", "before the same subtopic")
        desk.answer("other", right: true, noon(4))
        #expect(notebook.question(for: notebook.entries[0], in: desk.bank, idea: { desk.ideas[$0] })?.question.id == "q2")
        desk.update(&notebook, noon(4))
        #expect(notebook.entry("n")?.state == .sortedOut)
    }

    @Test func anotherIdeaInTheSameSubtopicShowsNothing() throws {
        var notebook = notebook(idea: "t.carry"), desk = desk()
        let before = notebook
        desk.ideas = ["q2": "t.round", "q3": "t.round", "q4": "t.round"]
        #expect(notebook.question(for: notebook.entries[0], in: desk.bank, idea: { desk.ideas[$0] })?.isSamePoint == false)
        desk.answer("q2", right: true, noon(4))
        desk.update(&notebook, noon(4))
        #expect(notebook == before)
        // The subtopic decides when the question's idea isn't known, or the note's.
        desk.ideas["q3"] = nil
        #expect(notebook.question(for: notebook.entries[0], in: desk.bank, idea: { desk.ideas[$0] })?.question.id == "q3")
        desk.answer("q3", right: true, noon(5))
        desk.update(&notebook, noon(5))
        #expect(notebook.entry("n")?.state == .sortedOut)
        notebook = self.notebook()
        desk.update(&notebook, noon(5))
        #expect(notebook.entry("n")?.sortedOut == noon(4))
    }

    @Test func aTopicAloneIsPracticeAndNeverCrossesItOff() throws {
        var notebook = notebook(subtopic: nil), desk = desk()
        let entry = notebook.entries[0], found = try #require(notebook.question(for: entry, in: desk.bank, idea: { _ in nil }))
        #expect(found.question.id == "q2" && !found.isSamePoint)
        desk.answer("q2", right: true, noon(4), in: MixUpNotebook.sessionID(for: "n", "1"))
        // In a session of her own it says nothing about the note.
        desk.answer("q3", right: true, noon(12))
        desk.update(&notebook, noon(12))
        #expect(notebook.entry("n")?.state == .open && notebook.entry("n")?.tries.map(\.result) == [.practice])
        #expect(notebook.entry("n")?.nextDay(at: noon(4)) == LocalDay("2026-12-11"))
    }

    @Test func oneIsSuggestedADayAndNoneAfterNotToday() {
        var notebook = MixUpNotebook(), desk = desk()
        add(&notebook, "young", noon(2))
        add(&notebook, "old", noon(1))
        #expect(desk.today(&notebook, noon(8))?.id == "old")
        notebook.delete("old")
        #expect(desk.today(&notebook, noon(8, 1)) == nil, "no second one that day")
        #expect(desk.today(&notebook, noon(9))?.id == "young")
        notebook.notToday(at: noon(9))
        #expect(desk.today(&notebook, noon(9, 1)) == nil)
        #expect(desk.today(&notebook, noon(10))?.id == "young")
        // Without a question she hasn't seen there is nothing to suggest.
        for question in desk.questions { desk.answer(question.id, right: false, noon(10)) }
        #expect(desk.today(&notebook, noon(11)) == nil)
    }

    // MARK: Hidden and withdrawn questions, and the clock

    @Test func hidingTheQuestionTakesItsAnswerOut() {
        var notebook = notebook(), desk = desk()
        desk.answer("q2", right: true, noon(4))
        desk.update(&notebook, noon(4))
        desk.flags["q2"] = noon(4, 1)
        desk.update(&notebook, noon(4, 1))
        #expect(notebook.entry("n")?.state == .open && notebook.entry("n")?.tries.isEmpty == true && notebook.entry("n")?.daysAway(at: noon(4, 1)) == 0)
        desk.flags = [:]
        desk.update(&notebook, noon(5))
        #expect(notebook.entry("n")?.sortedOut == noon(4), "brought back, it counts again")
    }

    @Test func aWithdrawnQuestionLeavesTheNoteAsItIs() {
        var notebook = notebook(), desk = desk()
        desk.answer("q2", right: true, noon(4))
        desk.update(&notebook, noon(4))
        let before = notebook
        for index in desk.questions.indices { desk.questions[index].isRetired = true }
        desk.update(&notebook, noon(8))
        #expect(notebook == before && notebook.entry("n")?.sentence == wording)
    }

    @Test func travelIsNoDayAndAClockSetBackDoesNotTrapIt() throws {
        let tokyo = TimeZone(identifier: "Asia/Tokyo")!, york = TimeZone(identifier: "America/New_York")!
        func at(_ hours: Double, _ zone: TimeZone) -> StudyMoment { StudyMoment(Date(timeIntervalSince1970: 1_900_000_800 + hours * 3600), in: zone) }
        var notebook = notebook(at(0, york))
        let desk = desk(), entry = notebook.entries[0]
        // The evening in New York is the next day in Tokyo, but both days are counted in one zone.
        #expect(entry.daysAway(at: at(1, tokyo)) == 3 && entry.daysAway(at: at(72, tokyo)) == 0 && entry.daysAway(at: at(72, york)) == 0)
        // Made with the clock a year ahead.
        notebook = self.notebook(at(24 * 365, york))
        desk.update(&notebook, at(0, york))
        #expect(notebook.entries[0].opened == at(0, york) && notebook.entries[0].daysAway(at: at(0, york)) == 3)
    }

    @Test func anotherVersionOrADamagedDayIsNotSound() throws {
        let text = String(decoding: try JSONEncoder().encode(notebook()), as: UTF8.self)
        let newer = try JSONDecoder().decode(MixUpNotebook.self, from: Data(text.replacing("\"version\":1", with: "\"version\":2").utf8))
        #expect(!newer.isSound && notebook().isSound)
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(MixUpNotebook.self, from: Data(text.replacing("2026-12-01", with: "2026-12-41").utf8)) }
    }
}
