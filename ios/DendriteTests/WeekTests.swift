import DendriteCore
import DendriteStoreSQLite
import Foundation
import Testing
@testable import Dendrite

/// "Your week" and the short check-up in the app. The rules have their own tests in DendriteCore. Made-up sums and cards.
/// The clock starts on Wednesday, December 30, 2026, at 3 PM.
@MainActor final class WeekTests {
    let clock = StudyClock()
    let store = InMemoryStudyStore()
    let navigation = Navigation()
    private var studies: [ObjectIdentifier: StudyModel] = [:]
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)

    init() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: folder) }

    private func launch(_ other: (any StudyStore)? = nil, full: Bool = false, passages: Bool = false, library: CardLibrary? = nil) throws -> ScreenModels {
        let file = try JSONSerialization.data(withJSONObject: [
            "schema_version": 1, "category": "1A", "sources": [["id": "s", "title": "Made-up page", "url": "https://openstax.org/made-up"]], "drawings_needed": [],
            "cards": (0..<12).map { ["id": "1A.t\($0)", "topic": "enzymes", "kind": "typed", "prompt": "Made-up \($0)?", "answer": "Zymogen", "accepted_answers": ["Zymogen"], "explanation": "Made up.", "sources": ["s"], "core": true] as [String: Any] },
        ] as [String: Any])
        let cards = try library ?? CardLibrary(syllabus: #require(CardLibrary.bundledSyllabus()), cardFiles: [file])
        var starter: StarterBank = try full ? .fullDemo() : .demo()
        if passages { starter.addShippedPassages() }
        let study = try StudyModel(store: other ?? store, deck: .empty(), starter: starter, factCards: cards, now: { [clock] in clock.now })
        let models = ScreenModels(study: study, account: Harness().app())
        _ = models.plan
        studies[ObjectIdentifier(models)] = study
        return models
    }
    private func study(of models: ScreenModels) -> StudyModel { studies[ObjectIdentifier(models)]! }

    private func answer(_ models: ScreenModels, right: Bool) throws {
        let content = try #require(models.practice.question).content
        models.practice.answer(right ? content.keyID : content.options.first { $0.id != content.keyID }!.id)
    }
    private func session(_ models: ScreenModels, _ topic: String, _ answers: [Bool]) throws {
        models.practice.start(topic, .freestyle)
        for (index, right) in answers.enumerated() {
            if index > 0 { models.practice.next() }
            try answer(models, right: right)
        }
        #expect(models.practice.finish())
        models.practice.closeReport()
    }
    /// Two days after missing five questions on "enzymes".
    private func weak(_ other: (any StudyStore)? = nil) async throws -> ScreenModels {
        try session(launch(other), "enzymes", [false, false, false, false, false])
        clock.advance(days: 2)
        let models = try launch(other)
        await models.week.update()
        return models
    }
    private func item(_ activity: String, target: Int = 3, end: String? = nil) throws -> WeekItem {
        var fields: [String: Any] = ["activity": activity, "topic": "Made up", "why": "Made up.", "seconds": 300, "target": target]
        fields["end"] = end
        return try JSONDecoder().decode(WeekItem.self, from: JSONSerialization.data(withJSONObject: fields))
    }
    private func finishCheckUp(_ models: ScreenModels) throws {
        for _ in 0..<20 where models.practice.question != nil {
            if models.practice.current?.optionID == nil { try answer(models, right: false) }
            models.practice.next()
        }
    }

    // MARK: Opening

    @Test func aStudySessionOpensOnItsTopicAndBecomesDone() async throws {
        let models = try await weak(), week = models.week
        let item = try #require(week.plan?.items.first { $0.activity == .practice("enzymes") })
        #expect(item.why == "You missed 5 of your last 5 questions on this.")
        week.open(item, navigation)
        #expect(navigation.screen == .practice && navigation.backTitle == "Today")
        #expect(models.practice.session?.topicID == "enzymes" && models.practice.session?.length == .five)
        // Tapping it again goes on with the same one.
        let id = models.practice.session?.id
        week.open(item, navigation)
        #expect(models.practice.session?.id == id && week.rows([item])[0].detail.contains("Open now"))
        let plan = week.plan
        for index in 0..<3 {
            #expect(!week.rows([item])[0].isDone)
            if index > 0 { models.practice.next() }
            try answer(models, right: true)
        }
        #expect(week.rows([item])[0].isDone && week.rows([item])[0].detail == "Done")
        await week.update()
        #expect(week.plan == plan, "answers don't change today's plan")
        #expect(try launch().week.rows([item])[0].isDone, "the same after a relaunch")
    }

    @Test func dueQuestionsAreCountedAsTheyAreNow() async throws {
        let models = try await weak(), week = models.week
        #expect(week.dueQuestions == 5)
        // A plan made before an update of the app brought them back.
        func day(_ review: Int, _ questions: Int) throws -> WeekDay {
            try JSONDecoder().decode(WeekDay.self, from: Data(#"{"id":"2027-01-01","items":[],"reviewSeconds":\#(review),"questions":\#(questions)}"#.utf8))
        }
        let full = try day(1_780, 0), free = try day(600, 0)
        #expect(full.questionsFit && !week.questionsFit(full) && week.questionsFit(free))
        #expect(week.emptyText(full) == "Just your daily review.")
        #expect(week.emptyText(free) == "Just your daily review and the questions due again.")
        // Answering most of them doesn't move the rest.
        #expect(try !week.questionsFit(day(1_200, 11)))
        models.practice.start("transcription", .freestyle)
        #expect(week.dueQuestions == 0 && week.emptyText(full) == "Your daily review and your open study session.")
    }

    @Test func anotherOpenSessionIsNeverReplaced() async throws {
        let models = try await weak()
        models.practice.start("transcription", .freestyle)
        let id = models.practice.session?.id, item = try item("practice:enzymes")
        #expect(models.week.rows([item])[0].detail.contains("Finish your open session first") && models.week.checkUpState == .blocked)
        models.week.open(item, navigation)
        #expect(models.practice.session?.id == id && navigation.screen == .practice)
        await models.week.startCheckUp(navigation)
        #expect(models.practice.session?.id == id)
    }

    @Test func recallOpensASessionOfThatTopicsCards() async throws {
        let models = try await weak(), item = try item("recall:enzymes", target: 5)
        models.week.open(item, navigation)
        #expect(navigation.screen == .session && models.session.round.topicID == "enzymes" && models.session.round.cards.count == 5)
        #expect(models.session.round.cards.allSatisfy { $0.hasPrefix("1A.t") })
        models.session.text = "Zymogen"
        models.session.check()
        #expect(models.week.rows([item])[0].detail.contains("1 of 5 done"))
        // It goes on where it was.
        let cards = models.session.round.cards
        models.week.open(item, navigation)
        #expect(models.session.round.cards == cards)
    }

    @Test func aLessonOpensThatLesson() async throws {
        let models = try launch(library: #require(CardLibrary.bundled(nil)))
        await models.guided.load()
        let lesson = try #require(models.guided.lessons.first { $0.topicID == "enzymes" } ?? models.guided.lessons.first)
        models.week.open(try item("lesson:\(lesson.topicID)", target: 1, end: lesson.questions.last?.id), navigation)
        #expect(navigation.screen == .guidedLesson(lesson.id))
    }

    /// Finished any way she likes: from the week, its topic, or work on a gap.
    @Test func aLessonFinishedTodayIsNotPlannedForLater() async throws {
        _ = try await weak()
        let saving = try #require(store.setting(WeekModel.key)), lesson: [String: Any] = ["activity": "lesson:transcription", "topic": "Transcription", "why": "Made up.", "seconds": 540, "target": 1, "end": "lesson.end"]
        var saved = try #require(try JSONSerialization.jsonObject(with: saving) as? [String: Any]), plan = try #require(saved["plan"] as? [String: Any])
        var days = try #require(plan["days"] as? [[String: Any]])
        days[2]["items"] = [lesson]
        plan["days"] = days
        saved["plan"] = plan
        store.saveSetting(WeekModel.key, try JSONSerialization.data(withJSONObject: saved))
        let models = try launch(), week = models.week, all = try #require(week.plan?.items)
        #expect(all.contains { $0.id == "lesson:transcription" })
        func answer(_ id: String) { #expect(study(of: models).record(Attempt(itemID: id, skill: "recall", format: "choice", response: .answered(optionID: "a", isCorrect: true, assistance: .none)), topicID: "transcription")) }
        answer("lesson.first")
        #expect(week.plan?.items == all, "only started")
        answer("lesson.end")
        let rest = all.filter { $0.id != "lesson:transcription" }
        #expect(week.plan?.items == rest)
        #expect(try launch().week.plan?.items == rest, "the same after a relaunch")
    }

    @Test func aCheckUpFinishedTodayIsNotPlannedForLater() async throws {
        let models = try launch(full: true), week = models.week
        // No room on the first two days.
        models.exams.add("Trial", on: clock.now.localDay)
        await week.update()
        #expect(week.plan?.days[0].rest == .exam && week.plan?.items.contains { $0.activity == .checkUp } == true)
        await week.startCheckUp(navigation)
        #expect(week.plan?.items.contains { $0.activity == .checkUp } == true, "only started")
        try finishCheckUp(models)
        #expect(week.plan?.items.contains { $0.activity == .checkUp } == false)
    }

    /// With a session open, the questions due again can't be started, so nothing lists them.
    @Test func anOpenSessionIsNeverCalledEnough() async throws {
        let models = try launch(), week = models.week
        models.practice.start("enzymes", .five)
        try answer(models, right: false)
        clock.advance(days: 1)
        models.practice.refresh()
        await week.update()
        #expect(models.practice.dueCount == 1 && week.dueQuestions == 0)
        let day = try JSONDecoder().decode(WeekDay.self, from: Data(#"{"id":"2026-12-31","reviewSeconds":600,"questions":1,"items":[]}"#.utf8))
        #expect(week.emptyText(day) == "Your daily review and your open study session." && week.emptyWeek == week.emptyText(day))
        #expect(models.practice.finish())
        models.practice.closeReport()
        #expect(week.emptyText(day) == "Just your daily review and the questions due again.")
    }

    /// The report of a review and the week agree on what comes next.
    @Test func aFinishedReviewLeadsToTheWeeksNextItem() async throws {
        let models = try await weak(), week = models.week
        models.week.startReview(navigation)
        for _ in 0..<2 {
            try answer(models, right: true)
            models.practice.next()
        }
        #expect(models.practice.finish() && models.practice.screen == .report)
        let day = try #require(week.plan?.days.first), first = try #require(week.today(day).rows.first { !$0.isDone }), next = try #require(week.next)
        #expect(next.id == first.id && next.title == first.title)
        week.open(next.item, navigation)
        navigation.back()
        if navigation.screen != nil { #expect(navigation.screen == .practice); navigation.back() }
        #expect(navigation.screen == nil, "no second copy of the report")
        // Nothing left today.
        for item in day.items { week.skip(item) }
        #expect(week.next == nil)
    }

    /// The plan stays, but not as something she must do, and its words agree with Progress.
    @Test func whatSheImprovedOnTodayIsOnlyThereIfSheHasTime() async throws {
        let models = try await weak(), week = models.week, plan = try #require(week.plan), day = plan.days[0], planned = try #require(day.items.first)
        #expect(planned.activity == .gap("enzymes") && week.today(day).rows.map(\.why) == ["You missed 5 of your last 5 questions on this."])
        week.startReview(navigation)
        for index in 0..<3 {
            if index > 0 { models.practice.next() }
            try answer(models, right: true)
            let missed = week.rows([planned])[0].why, standing = try #require(models.gaps.standing("enzymes"))
            #expect(missed == (index < 2 ? "You missed \(standing.missed.count) of your last 5 questions on this." : "You’ve improved on this today. It’s still here if you want more practice."))
        }
        let today = week.today(day), isSame = week.plan == plan
        #expect(today.rows.isEmpty && today.extra.map(\.id) == [planned.id] && week.next == nil)
        #expect(isSame && models.gaps.offer(on: "enzymes")?.id == nil, "the plan stays, and Progress agrees")
        // What is done stays where it was.
        let done = try self.today(week, day, holding: item("practice:enzymes"))
        #expect(done.rows.map(\.isDone) == [true] && done.extra.isEmpty)
    }
    /// A day with only this in it.
    private func today(_ week: WeekModel, _ day: WeekDay, holding item: WeekItem) throws -> WeekModel.Today {
        var fields = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(day)) as? [String: Any])
        fields["items"] = [try JSONSerialization.jsonObject(with: JSONEncoder().encode(item))]
        return try week.today(JSONDecoder().decode(WeekDay.self, from: JSONSerialization.data(withJSONObject: fields)))
    }

    /// Five questions on "enzymes" missed two days ago, three never asked, and a goal about those.
    private func goalOnEnzymes(isDismissed: Bool) async throws -> (models: ScreenModels, examID: String) {
        try session(launch(), "enzymes", [false, false, false, false, false])
        clock.advance(days: 2)
        let models = try launch()
        #expect(models.exams.add("Trial", on: clock.now.localDay.adding(days: 10)))
        let exam = try #require(models.exams.next), goal = try #require(exam.goals.first { $0.check?.place == GoalPlace.topic("enzymes").rawValue })
        if isDismissed { models.exams.dismissGoal(goal.id, in: exam.id) }
        await models.week.update()
        return (models, exam.id)
    }

    @Test func aGoalBroughtBackCountsAgain() async throws {
        let (models, examID) = try await goalOnEnzymes(isDismissed: true), day = try #require(models.week.plan?.days.first)
        func goal() -> String? { models.week.today(day).rows.first { $0.id == "gap:enzymes" }?.goal }
        #expect(day.items.map(\.id) == ["gap:enzymes"] && goal() == nil)
        models.exams.bringBackGoals(in: examID)
        #expect(goal() == "Trial")
    }

    @Test func aGapWithNothingNewToAskDoesNotCountTowardTheGoal() async throws {
        let (models, _) = try await goalOnEnzymes(isDismissed: false), day = try #require(models.week.plan?.days.first)
        func row() -> WeekModel.Row? { models.week.today(day).rows.first { $0.id == "gap:enzymes" } }
        #expect(row()?.goal == "Trial")
        models.practice.start("enzymes", .freestyle)
        for _ in 0..<8 where models.practice.question != nil { try answer(models, right: false); models.practice.next() }
        models.practice.finish()
        models.practice.closeReport()
        #expect(models.practice.bank.unused.count { $0.topicID == "enzymes" } == 0)
        #expect(row()?.why.hasPrefix("You missed 8 of") == true && row()?.goal == nil)
    }

    /// Most topics have no questions here, and so no label.
    /// The report counts from the next day, and only among topics without a label.
    @Test func aScoreReportAddsSuggestionsFromTheNextDay() async throws {
        try session(launch(full: true), "enzymes", [false, false, false, false, false])
        clock.advance(days: 2)
        let models = try launch(full: true), week = models.week
        await week.update()
        let plan = try #require(week.plan), labels = models.strengths.strengths?.standings
        #expect(ReportImport(models.exams, try ReportPDF.read(ReportFixture().data())).save())
        await week.update()
        #expect(week.plan == plan && models.strengths.strengths?.standings == labels, "nothing planned for today moves")
        let checkUp = try #require(plan.items.first { $0.activity == .checkUp }), numbers = "you got 2 of 8 right on Trial 3."
        #expect(week.rows([checkUp])[0].why.hasSuffix("It includes “Society and culture”, where " + numbers), "its questions are chosen when it starts")

        clock.advance(days: 1)
        let later = try launch(full: true)
        await later.week.update()
        let next = try #require(later.week.plan), rows = later.week.rows(next.items, isToday: false)
        let added = rows.filter { $0.why.hasPrefix("You got ") }
        #expect(!added.isEmpty && 2 * added.count <= rows.count && added.allSatisfy { $0.isNeeded && $0.why.contains(" right on Trial 3 in “") })
        #expect(rows.contains { $0.item.activity.topicID == "enzymes" && $0.why == "You missed 5 of your last 5 questions on this." })

        // Once the report is gone, nothing asks for these.
        let report = try #require(later.exams.reports.reports.reports.first)
        #expect(later.exams.reports.delete(report.id))
        #expect(later.week.plan == next && later.week.rows(added.map(\.item)).allSatisfy { !$0.isNeeded })
    }

    @Test func aCheckUpWithNothingToAskStepsAside() async throws {
        let models = try launch(), week = models.week
        await week.update()
        let item = try item("checkup", target: 3)
        #expect(item.activity == .checkUp && week.rows([item]).map(\.isNeeded) == [true])
        await week.startCheckUp(navigation)
        #expect(week.rows([item]).map(\.isNeeded) == [true], "while it is open")
        models.practice.finish()
        models.practice.closeReport()
        for topic in ["enzymes", "protein_structure", "transcription"] {
            models.practice.start(topic, .freestyle)
            for _ in 0..<8 where models.practice.question != nil { try answer(models, right: true); models.practice.next() }
            models.practice.finish()
            models.practice.closeReport()
        }
        let row = week.rows([item])[0], today = try self.today(week, #require(week.plan?.days.first), holding: item)
        #expect(!row.isNeeded && row.why == "Every topic with new questions has enough answers, so there is nothing to check.")
        #expect(today.rows.isEmpty && today.extra.map(\.id) == [item.id])
    }

    @Test func aPlannedSessionTakesThePlaceOfTheReport() async throws {
        let models = try await weak()
        models.week.startReview(navigation)
        try answer(models, right: true)
        #expect(models.practice.finish() && navigation.screen == .practice)
        models.week.open(try item("practice:enzymes"), navigation)
        #expect(navigation.screen == .practice && models.practice.screen == .question && models.practice.session?.topicID == "enzymes")
        navigation.back()
        #expect(navigation.screen == nil)
    }

    /// Left half done overnight.
    @Test func aCheckUpIsDatedOnTheDayItWasFinished() async throws {
        var models = try launch(full: true)
        await models.week.startCheckUp(navigation)
        try answer(models, right: true)
        let started = clock.now.localDay
        clock.advance(days: 1)
        models = try launch(full: true)
        try finishCheckUp(models)
        #expect(models.week.lastCheckUp == started.adding(days: 1) && models.practice.session.map(ReportPage.day(of:)) == started.adding(days: 1))
        #expect(models.practice.session?.started.localDay == started, "still stored")
    }

    /// Five planned minutes have no time to read a passage.
    @Test func aPlannedSessionNeverOpensAPassage() async throws {
        let first = try launch(full: true, passages: true)
        first.passages.start()
        for _ in 0..<12 {
            guard let content = first.passages.question?.content else { break }
            first.passages.pick(content.options.first { $0.id != content.keyID }!.id)
            first.passages.check()
            first.passages.next()
        }
        clock.advance(days: 1)
        var models = try launch(full: true, passages: true)
        let topic = try #require(models.practice.bank.reviews(at: clock.now).first { $0.isDue && $0.question.passageID != nil }?.question.topicID)
        models.week.open(try item("practice:\(topic)"), navigation)
        for index in 0..<4 {
            #expect(try #require(models.practice.question).passageID == nil, "question \(index + 1)")
            try answer(models, right: true)
            models.practice.next()
            // An open one goes on the same way.
            if index == 1 { models = try launch(full: true, passages: true) }
        }
        #expect(models.practice.finish() && models.practice.report?.items.count == 4)
        models.practice.closeReport()
        models.practice.start(topic, .five)
        #expect(models.practice.question?.passageID != nil, "one she starts herself still brings it back")
    }

    // MARK: Changing it

    @Test func aSkipLastsThroughARelaunchAndCanBeUndone() async throws {
        var models = try await weak()
        let before = try #require(models.week.plan), item = try #require(before.items.first { $0.activity == .practice("enzymes") })
        models.week.skip(item)
        #expect(models.week.notice?.canUndo == true && models.week.plan?.items.contains(item) == false)
        models.week.undo()
        #expect(models.week.plan == before && models.week.notice == nil)
        models.week.skip(item)
        let skipped = models.week.plan
        for day in 0..<14 {
            models = try launch()
            await models.week.update()
            let plan = try #require(models.week.plan)
            if day == 0 { #expect(plan == skipped) }
            #expect(!plan.items.contains { $0.id == item.id }, "day \(day)")
            clock.advance(days: 1)
        }
    }

    @Test func aSwapLastsThroughARelaunch() async throws {
        let models = try await weak(), before = try #require(models.week.plan), item = try #require(before.items.first)
        await models.week.swap(item)
        let after = try #require(models.week.plan), day = try #require(before.days.firstIndex { $0.items.contains(item) })
        #expect(models.week.notice?.canUndo == true && !after.items.contains { $0.id == item.id } && after.days[day].items.count == before.days[day].items.count)
        let again = try launch()
        await again.week.update()
        #expect(again.week.plan == after)
        #expect(!models.week.isBusy)
    }

    @Test func aFailedSaveKeepsThePlan() async throws {
        let failing = FailingStore()
        let models = try await weak(failing), plan = try #require(models.week.plan)
        failing.failsToSaveSettings = true
        models.week.skip(try #require(plan.items.first))
        #expect(models.week.plan == plan && study(of: models).saveFailed && models.week.notice == nil)
    }

    @Test func aNewExamChangesThePlanAtOnceAndANewDayMakesAnother() async throws {
        let models = try await weak(), first = try #require(models.week.plan)
        #expect(first.days[0].id == "2027-01-01")
        #expect(models.exams.add("Trial", on: try #require(LocalDay("2027-01-01"))))
        #expect(models.week.plan == nil, "the old one is out of date")
        await models.week.update()
        let second = try #require(models.week.plan)
        #expect(second.days.prefix(2).map(\.rest) == [.exam, .dayAfterExam] && second.days[0].items.isEmpty && second.days[1].items.isEmpty)
        clock.advance(days: 1)
        #expect(models.week.plan == nil)
        await models.week.update()
        #expect(models.week.plan?.days[0].id == "2027-01-02" && models.week.plan?.days[0].rest == .dayAfterExam)
    }

    @Test func anUndoOnAnOldScreenWritesNothing() async throws {
        let models = try await weak()
        models.week.skip(try #require(models.week.plan?.items.first))
        #expect(models.week.notice?.canUndo == true)
        study(of: models).eraseEverything()
        models.week.undo()
        #expect(store.setting(WeekModel.key) == nil && models.week.notice == nil)
    }

    @Test(arguments: [#"{"version":2,"plan":"new"}"#, "not JSON"]) func aPlanThatCannotBeReadIsSetAside(_ text: String) async throws {
        let old = Data(text.utf8)
        store.saveSetting(WeekModel.key, old)
        store.saveSetting(WeekModel.keptKey(1), Data("an older one".utf8))
        let week = try launch().week
        #expect(week.hasReplacedPlan && week.plan == nil && store.setting(WeekModel.key) == old, "opening changes nothing")
        await week.update()
        #expect(week.plan != nil && store.setting(WeekModel.keptKey(2)) == old && store.setting(WeekModel.keptKey(1)) == Data("an older one".utf8))
        let again = try launch().week
        #expect(again.plan == week.plan && !again.hasReplacedPlan)
    }

    /// A restored backup can be damaged and still be read. Adding up such numbers would crash Today each time it opens.
    @Test(arguments: [("questions", Int.max), ("reviewSeconds", Int.max), ("passages", Int.max), ("questions", -1)]) func aPlanWithImpossibleNumbersIsSetAside(_ key: String, _ value: Int) async throws {
        _ = try await weak()
        let saving = try #require(store.setting(WeekModel.key))
        var saved = try #require(try JSONSerialization.jsonObject(with: saving) as? [String: Any]), plan = try #require(saved["plan"] as? [String: Any])
        var days = try #require(plan["days"] as? [[String: Any]])
        days[0][key] = value
        plan["days"] = days
        saved["plan"] = plan
        let damaged = try JSONSerialization.data(withJSONObject: saved)
        store.saveSetting(WeekModel.key, damaged)
        let week = try launch().week
        try #require(week.plan == nil && week.hasReplacedPlan)
        await week.update()
        let today = try #require(week.plan?.days.first)
        #expect(week.today(today).rows.isEmpty == false && store.setting(WeekModel.keptKey(1)) == damaged)
    }

    @Test func nothingIsSavedOverAPlanThatCannotBeSetAside() async throws {
        let full = FailingStore(), old = Data("not JSON".utf8)
        try full.saveSetting(WeekModel.key, old)
        let models = try launch(full)
        full.failsToSaveSettings = true
        await models.week.update()
        #expect(try models.week.plan != nil && full.setting(WeekModel.key) == old)
        // The setting itself can't be read: it could hold anything.
        full.failsToSaveSettings = false
        let blind = try launch(full)
        _ = (blind.exams, blind.practice, blind.guided, blind.session)
        full.failsToReadSettings = true
        _ = blind.week
        full.failsToReadSettings = false
        await blind.week.update()
        #expect(try full.setting(WeekModel.key) == old && full.setting(WeekModel.keptKey(1)) == nil)
    }

    @Test func aLaterDayNeverShowsDone() async throws {
        let models = try await weak(), item = try item("practice:enzymes", target: 1)
        models.week.open(item, navigation)
        try answer(models, right: true)
        #expect(models.week.rows([item])[0].isDone && !models.week.rows([item], isToday: false)[0].isDone)
        #expect(models.week.rows([item], isToday: false)[0].detail == "About 5 min")
    }

    @Test func anItemGoesOnceItCannotBeOpened() async throws {
        let models = try await weak(), practice = try #require(models.week.plan?.items.first { $0.activity == .practice("enzymes") })
        for question in models.practice.bank.questions where question.topicID == "enzymes" { try store.setFlag(question.id, clock.now) }
        let later = try launch()
        #expect(later.week.plan?.items.contains(practice) == false)
        // This one has no lessons at all.
        let text = String(decoding: try #require(store.setting(WeekModel.key)), as: UTF8.self)
        store.saveSetting(WeekModel.key, Data(text.replacingOccurrences(of: "practice:enzymes", with: "lesson:no_such_topic").utf8))
        let gone = try launch()
        #expect(gone.week.plan?.items.contains { $0.id == "lesson:no_such_topic" } == true, "lessons are not read yet")
        await gone.week.update()
        #expect(gone.week.plan?.items.contains { $0.id == "lesson:no_such_topic" } == false)
    }

    @Test func laterDaysAreOneShortLine() throws {
        func day(_ review: Int, _ questions: Int) throws -> WeekDay {
            try JSONDecoder().decode(WeekDay.self, from: Data(#"{"id":"2027-01-05","reviewSeconds":\#(review),"questions":\#(questions),"items":[]}"#.utf8))
        }
        #expect(try WeekModel.summary(day(1_700, 0)) == "Daily review")
        #expect(try WeekModel.summary(day(1_600, 2)) == "Daily review · 2 questions due again")
        #expect(try WeekModel.summary(day(1_790, 1)) == "Daily review · 1 question due again if you have time")
        #expect(try WeekModel.summary(day(0, 0)) == "Nothing planned")
    }

    /// Today's misses can fill a day that already has something planned. Nothing moves, so the questions are the part that can wait.
    @Test func questionsThatNoLongerFitBesideThePlanAreForSpareTime() throws {
        func load(_ questions: Int, seconds: Int) throws -> String? {
            let item = #"{"activity":"practice:enzymes","topic":"Enzymes","why":"","seconds":\#(seconds),"target":3}"#
            return WeekModel.load(try JSONDecoder().decode(WeekDay.self, from: Data(#"{"id":"2027-01-05","reviewSeconds":1200,"questions":\#(questions),"items":[\#(item)]}"#.utf8)))
        }
        #expect(try load(5, seconds: 300) == "Daily review, about 20 min · 5 questions due again")
        #expect(try load(6, seconds: 300) == "Daily review, about 20 min · 6 questions due again if you have time")
        #expect(try load(11, seconds: 0) == "Daily review, about 20 min · 11 questions due again if you have time")
        #expect(try load(0, seconds: 300) == "Daily review, about 20 min")
    }

    // MARK: Check-up

    @Test func aCheckUpThatCannotBeSavedLeavesNothing() async throws {
        let failing = FailingStore(), models = try launch(failing, full: true)
        failing.failsToStartSessions = true
        await models.week.startCheckUp(navigation)
        #expect(try failing.bank().sessions.isEmpty && failing.bank().uses.isEmpty && models.practice.session == nil && navigation.screen == nil)
        #expect(study(of: models).saveFailed && models.week.checkUpState == .ready)
        failing.failsToStartSessions = false
        await models.week.startCheckUp(navigation)
        #expect(try failing.bank().uses.count == 10 && models.week.checkUpState == .open(0, of: 10))
    }

    @Test func theCheckUpResumesAfterARelaunchAndReports() async throws {
        var models = try launch(full: true)
        #expect(models.week.checkUpState == .ready)
        await models.week.startCheckUp(navigation)
        #expect(navigation.screen == .practice && models.week.checkUpState == .open(0, of: 10) && models.practice.questionCount == 10)
        let asked = models.practice.bank.uses(in: try #require(models.practice.session).id).map(\.questionID)
        for _ in 0..<4 {
            try answer(models, right: true)
            models.practice.next()
        }
        let current = models.practice.question?.id

        models = try launch(full: true)
        #expect(models.practice.session?.isCheckUp == true && models.practice.question?.id == current && models.practice.number == 5)
        #expect(models.week.checkUpState == .open(4, of: 10))
        #expect(models.practice.bank.uses(in: models.practice.session!.id).map(\.questionID) == asked)
        try finishCheckUp(models)
        let report = try #require(models.practice.report)
        #expect(models.practice.session?.ended != nil && report.items.count == 10 && Set(report.items.map(\.question.topicID)).count == 10)
        let results = await models.practice.checkUpResults(report)
        #expect(results.count == 10 && results.allSatisfy { $0.verdict == .notEnough }, "one answer never decides a topic")
        #expect(models.week.canShowResults && models.week.lastCheckUp == clock.now.localDay)

        let shared = SharedProgress(try #require(ShareRecords(study: study(of: models), sessions: models.practice, plan: models.plan, exams: models.exams)))
        #expect(shared.sessions.map(\.isCheckUp) == [true] && shared.sessions[0].topic == nil && shared.features.checkUps == 1 && shared.features.studySessions == 0)
        #expect(shared.text.contains("Short check-ups: 1"))

        // Suggested at most once a week.
        for day in 1...7 {
            clock.advance(days: 1)
            models = try launch(full: true)
            await models.week.update()
            let isSuggested = models.week.plan?.days[0].items.contains { $0.activity == .checkUp } == true
            if day < 7 { #expect(!isSuggested, "day \(day)") }
        }
    }

    // MARK: Backups and erasing

    private func sqlite(_ name: String) throws -> SQLiteStudyStore { try SQLiteStudyStore(path: folder.appending(path: name).path(percentEncoded: false)) }
    private func export(_ study: StudyModel) async throws -> URL {
        let model = BackupModel(study: study, folder: folder.appending(path: "work"))
        await model.prepare()
        let saved = folder.appending(path: UUID().uuidString)
        try FileManager.default.copyItem(at: #require(model.document).url, to: saved)
        model.finishSaving(saved: true)
        return saved
    }
    private func restore(_ file: URL, into study: StudyModel) async throws {
        let model = BackupModel(study: study, folder: folder.appending(path: "work"))
        await model.open(.success(file))
        _ = try #require(model.pending)
        model.restore()
        #expect(study.generation == 1)
    }

    /// Only its ID says that it was planned. Everything else about it is like any other session.
    @Test func aBackupKeepsAPlannedSession() async throws {
        let old = try launch(sqlite("old"))
        old.week.open(try item("practice:enzymes"), navigation)
        try answer(old, right: false)
        let id = try #require(old.practice.session?.id)
        #expect(id.hasPrefix("week."))
        let target = try launch(sqlite("new"))
        try await restore(try await export(study(of: old)), into: study(of: target))
        let models = ScreenModels(study: study(of: target), account: Harness().app())
        #expect(models.practice.session == old.practice.bank.openSession && models.practice.current == old.practice.current)
        models.practice.next()
        try answer(models, right: true)
        #expect(models.practice.finish() && models.practice.report?.items.map(\.result) == [.wrong, .right])
        #expect(models.practice.bank.reviews(at: clock.now).count == 2, "the miss, and the check of a right answer")
        clock.advance(days: 1)
        #expect(models.practice.bank.standing("enzymes", at: clock.now).due == 1)
    }

    @Test func aBackupKeepsThePlanAndAnOldOneRestoresWithoutIt() async throws {
        let old = try launch(sqlite("old"))
        try session(old, "enzymes", [false, false, false, false, false])
        #expect(try study(of: old).store.setting(WeekModel.key) == nil)
        let without = try await export(study(of: old))
        clock.advance(days: 2)
        let planned = try launch(study(of: old).store)
        await planned.week.update()
        planned.week.skip(try #require(planned.week.plan?.items.first))
        let plan = try #require(planned.week.plan), with = try await export(study(of: planned))

        let target = try launch(sqlite("new"))
        try await restore(with, into: study(of: target))
        let same = ScreenModels(study: study(of: target), account: Harness().app())
        #expect(same.week.plan == plan)

        let other = try launch(sqlite("other"))
        await other.week.update()
        try await restore(without, into: study(of: other))
        #expect(try study(of: other).store.setting(WeekModel.key) == nil)
        let fresh = ScreenModels(study: study(of: other), account: Harness().app())
        #expect(fresh.week.plan == nil)
        await fresh.week.update()
        #expect(fresh.week.plan?.items.isEmpty == false)
    }

    @Test func erasingRemovesThePlanAndAnOldModelCannotBringItBack() async throws {
        let models = try await weak(), item = try #require(models.week.plan?.items.first)
        #expect(store.setting(WeekModel.key) != nil)
        study(of: models).eraseEverything()
        models.week.skip(item)
        await models.week.update()
        #expect(store.setting(WeekModel.key) == nil)
    }
}
