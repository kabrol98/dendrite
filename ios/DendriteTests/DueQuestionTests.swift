import DendriteCore
import DendriteStoreSQLite
import Foundation
import SwiftUI
import Testing
import UIKit
@testable import Dendrite

/// Missed questions that come back across topics, and what Today and the session page do with them. Made-up sums on real files.
@MainActor final class DueQuestionTests {
    let clock = StudyClock()
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)

    init() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: folder) }

    /// Every model the screens use, on the same file, as after a relaunch.
    private func launch(_ file: String = "study", _ starter: StarterBank? = try? .demo()) throws -> ScreenModels {
        let study = try StudyModel(
            store: SQLiteStudyStore(path: folder.appending(path: file).path(percentEncoded: false)), deck: StudyModel.bundledDeck(), starter: starter, now: { [clock] in clock.now })
        return models(study)
    }

    private func models(_ study: StudyModel) -> ScreenModels {
        let models = ScreenModels(study: study, account: Harness().app())
        models.practice = PracticeModel(study: study, uptime: { [clock] in clock.uptime })
        return models
    }

    private func step(_ models: ScreenModels) -> TodayStep {
        .next(lessons: [models.tutor, models.operons], sessions: models.practice, plan: models.plan, examLog: models.examLog)
    }

    private func answer(_ model: PracticeModel, right: Bool = true) throws {
        let content = try #require(model.question).content
        model.answer(right ? content.keyID : content.options.first { $0.id != content.keyID }!.id)
    }

    /// Misses this many new questions and closes the report. Returns their IDs.
    @discardableResult
    private func miss(_ model: PracticeModel, _ topic: String, _ count: Int = 1) throws -> [String] {
        model.start(topic, .freestyle)
        var missed: [String] = []
        for index in 0..<count {
            if index > 0 { model.next() }
            missed.append(try #require(model.current?.questionID))
            try answer(model, right: false)
        }
        model.finish()
        model.closeReport()
        clock.advance(minutes: 1)
        return missed
    }

    private func finish(_ tutor: TutorModel) { for step in tutor.lesson.steps { tutor.answer(step, step.item.keyID) } }

    // MARK: Checking an answer

    @Test func anAnswerCanChangeUntilItIsChecked() throws {
        let model = try launch().practice
        model.start("enzymes", .freestyle)
        let content = try #require(model.question).content, wrong = content.options.first { $0.id != content.keyID }!.id
        model.check()
        #expect(model.current?.optionID == nil && model.picked == nil, "nothing is selected yet")
        model.pick("z")
        #expect(model.picked == nil)
        model.pick(wrong)
        model.pick(content.keyID)
        #expect(model.picked == content.keyID && model.current?.optionID == nil && model.bank.used { _ in true }.isEmpty, "nothing is saved")
        model.check()
        #expect(model.current?.optionID == content.keyID && model.picked == nil)
        model.pick(wrong)
        model.check()
        #expect(model.current?.optionID == content.keyID && model.picked == nil, "the checked answer stays")
        model.next()
        model.pick("a")
        model.hide(try #require(model.current?.questionID))
        #expect(model.picked == nil, "a selection never carries over to the next question")
    }

    // MARK: The MCAT date

    @Test func theMCATDateIsAskedForOnceAndOldSettingsStillLoad() throws {
        let study = try launch().practice.study
        #expect(study.asksForExamDay)
        study.update { $0.rename("Fern") }
        #expect(study.asksForExamDay, "another setting is not an answer")
        try study.store.saveSetting("preferences", Data(#"{"tutorName":"Fern","style":"coach","examDay":"2027-04-02"}"#.utf8))
        let old = try launch().practice.study
        #expect(old.preferences.examDay == "2027-04-02" && old.preferences.tutorName == "Fern" && old.asksForExamDay)
        old.setExamDay(LocalDay("2027-04-03")!)
        let reopened = try launch().practice.study
        #expect(!reopened.asksForExamDay && reopened.preferences.examDay == "2027-04-03" && reopened.preferences.tutorName == "Fern")
    }

    // MARK: Right answers that come back

    @Test func aRightAnswerComesBackAfterAWeekAndIsNotCalledAMiss() throws {
        var models = try launch()
        models.practice.start("enzymes", .freestyle)
        try answer(models.practice)
        models.practice.finish()
        models.practice.closeReport()
        let days = { models.practice.study.upcomingReviews(expected: [:], questions: models.practice.bank.reviews(at: self.clock.now)) }
        #expect(days().map(\.daysAway) == [7] && days()[0].reasons == ["You got 1 question right earlier today without help. The next check is 7 days later."])
        clock.advance(days: 7)
        models = try launch()
        #expect(models.practice.dueCount == 1 && step(models) == .reviewDue(1))
        #expect(!models.practice.study.suggestedGoals().contains { $0.check?.place == GoalPlace.missedQuestions.rawValue }, "it was not missed")
        models.practice.startReview()
        try answer(models.practice)
        models.practice.next()
        models.practice.finish()
        models.practice.closeReport()
        clock.advance(days: 30)
        #expect(try launch().practice.dueCount == 0)
    }

    // MARK: The review

    @Test func aReviewLeftOvernightEndsWhenWhatItMissedIsDueAgain() throws {
        var models = try launch()
        _ = try miss(models.practice, "enzymes", 2)
        clock.advance(days: 1)
        models.practice.refresh()
        models.practice.startReview()
        try answer(models.practice, right: false)
        models.practice.next()
        clock.advance(days: 1)
        models = try launch()
        if models.practice.current?.optionID != nil { models.practice.next() }
        try answer(models.practice)
        models.practice.next()
        #expect(models.practice.screen == .report && models.practice.report?.items.count == 2)
        #expect(models.practice.dueCount == 1 && step(models) == .reviewDue(1))
    }

    @Test func oneReviewAsksEveryDueQuestionAcrossTopicsAndResumes() throws {
        var models = try launch()
        let missed = try miss(models.practice, "transcription") + miss(models.practice, "enzymes", 2)
        #expect(models.practice.dueCount == 0)
        models.practice.startReview()
        #expect(models.practice.session == nil, "nothing is due on the same day")

        clock.advance(days: 1)
        models.practice.refresh()
        #expect(models.practice.dueCount == 3 && step(models) == .reviewDue(3))
        models.practice.startReview()
        #expect(models.practice.current?.questionID == missed[0] && !models.practice.isNew && models.practice.millisecondsLeft == nil)
        try answer(models.practice)
        models.practice.next()

        models = try launch()
        #expect(models.practice.screen == .question && models.practice.current?.questionID == missed[1] && models.practice.number == 2)
        #expect(step(models) == .resumeSession(topicID: PracticeSession.allTopics) && models.practice.summary == "Resume your review")
        #expect(models.strengths.overview?.openSession == "your review")
        try answer(models.practice, right: false)
        models.practice.next()
        #expect(models.practice.current?.questionID == missed[2])
        try answer(models.practice)
        models.practice.next()
        #expect(models.practice.screen == .outOfQuestions(reviews: 0), "a new miss waits for a later day")
        models.practice.finish()
        let report = try #require(models.practice.report)
        #expect(report.items.map(\.question.id) == missed && report.review == Tally(correct: 2, total: 3) && report.new.total == 0)
        #expect(report.left == .init(waiting: 1))
        guard case .revisit(_, 1, _) = report.nextStep else { Issue.record("\(report.nextStep)"); return }

        models = try launch()
        models.practice.showLastReport()
        #expect(models.practice.report == report)
        clock.advance(days: 1)
        models.practice.closeReport()
        models.practice.startReview()
        try answer(models.practice)
        models.practice.finish()
        #expect(models.practice.report?.nextStep == .anotherTopic && models.practice.dueCount == 0)
    }

    @Test func eachAnswerCountsForItsOwnTopic() throws {
        let models = try launch()
        try miss(models.practice, "transcription")
        try miss(models.practice, "enzymes")
        clock.advance(days: 1)
        models.practice.startReview()
        try answer(models.practice)
        models.practice.next()
        try answer(models.practice, right: false)
        models.practice.finish()
        let overview = try #require(models.strengths.overview)
        let rows = Dictionary(uniqueKeysWithValues: (overview.unlabeled.flatMap(\.rows) + overview.labeled.values.joined()).map { ($0.id, $0.standing.questions) })
        #expect(rows["transcription"] == Tally(correct: 1, total: 1) && rows["enzymes"] == Tally(correct: 0, total: 1))
        #expect(overview.sessionQuestions.total == 2)
    }

    @Test func hidingInAReviewCanBeUndone() throws {
        let model = try launch().practice
        let missed = try miss(model, "transcription") + miss(model, "enzymes")
        clock.advance(days: 1)
        model.startReview()
        model.hide(missed[0])
        #expect(model.current?.questionID == missed[1] && model.dueCount == 1)
        model.undoHide()
        #expect(model.current?.questionID == missed[0] && model.dueCount == 2)
        #expect(try launch().practice.current?.questionID == missed[0])
    }

    @Test func aBackupCarriesAnOpenReviewAndADismissedExam() async throws {
        let old = try launch()
        try miss(old.practice, "transcription")
        try miss(old.practice, "enzymes")
        old.exams.add("Trial", on: clock.now.localDay)
        old.examLog.dismiss(try #require(old.examLog.exam))
        clock.advance(days: 1)
        old.practice.startReview()
        try answer(old.practice)
        let backup = BackupModel(study: old.practice.study, folder: folder.appending(path: "work")), saved = folder.appending(path: "saved")
        await backup.prepare()
        try FileManager.default.copyItem(at: try #require(backup.document).url, to: saved)

        let new = try launch("new"), restore = BackupModel(study: new.practice.study, folder: folder.appending(path: "work2"))
        await restore.open(.success(saved))
        #expect(restore.pending?.backup.summary.unreadable == 0)
        restore.restore()
        let restored = models(new.practice.study)
        #expect(restored.practice.session == old.practice.session && restored.practice.current == old.practice.current && old.practice.session?.coversAllTopics == true)
        #expect(restored.exams.exams.count == 1 && restored.examLog.exam == nil)
        restored.practice.next()
        #expect(restored.practice.question?.topicID == "enzymes")
    }

    @Test func aReviewDoesNotReplaceAnOpenSession() throws {
        let model = try launch().practice
        try miss(model, "transcription")
        clock.advance(days: 1)
        model.start("enzymes", .five)
        let open = model.session
        model.startReview()
        #expect(model.session?.id == open?.id && model.session?.topicID == "enzymes")
    }

    // MARK: Coming up

    @Test func comingUpCountsMissedQuestions() throws {
        let models = try launch(), study = models.practice.study
        func days() -> [ReviewDay] { study.upcomingReviews(expected: models.plan.reviewDays, questions: models.practice.bank.reviews(at: clock.now)) }
        #expect(days().isEmpty)
        try miss(models.practice, "transcription")
        try miss(models.practice, "enzymes")
        models.practice.start("enzymes", .five)
        models.practice.showHint()
        #expect(days().map(\.title) == ["Tomorrow"] && days()[0].count == 3)
        #expect(days()[0].reasons == ["You missed 2 questions earlier today, so they’ll be back for a check.", "You used a hint on 1 question earlier today, so it will be back for a check."])
        clock.advance(days: 1)
        #expect(days().map(\.title) == ["Today"] && days()[0].reasons.first == "You missed 2 questions yesterday, so they’re back for a check.")
        models.practice.refresh()
        #expect(days()[0].count == models.practice.dueCount)
        clock.date -= 3 * 86_400
        #expect(days()[0].reasons.contains("The iPad’s date has moved back since you answered 3 questions, so they’re ready now."))
    }

    /// A flight right after a late session isn't a new day.
    @Test func aTopicPracticedJustBeforeTravelIsNotSuggestedAgain() throws {
        let models = try launch("full", .fullDemo()), practice = models.practice
        finish(models.tutor)
        clock.date = try Date("2026-12-31T04:40:00Z", strategy: .iso8601)
        practice.start("gene_regulation", .five)
        try answer(practice)
        practice.finish()
        practice.closeReport()
        clock.zone = try #require(TimeZone(identifier: "Europe/London"))
        practice.refresh()
        #expect(step(models) == .practice(topicID: "translation"))
        clock.advance(days: 1)
        practice.refresh()
        #expect(step(models) == .practice(topicID: "gene_regulation"))
    }

    @Test func aHiddenQuestionStillCountsAsPractice() throws {
        let models = try launch("full", .fullDemo()), practice = models.practice
        finish(models.tutor)
        practice.start("gene_regulation", .five)
        try answer(practice)
        practice.hide(try #require(practice.current?.questionID))
        practice.finish()
        practice.closeReport()
        #expect(practice.session == nil && practice.bank.hidden.count == 1)
        #expect(step(models) == .practice(topicID: "translation"))
    }

    /// Your week names the questions, so Progress keeps them apart from the cards.
    @Test func comingUpAndYourWeekSayTheSameAboutTomorrow() async throws {
        let models = try launch(), study = models.practice.study
        try miss(models.practice, "enzymes", 3)
        try miss(models.practice, "transcription")
        models.session.start(topicID: AminoAcidDeck.topicID, .name, length: 2)
        while !models.session.isOver { models.session.answerAndMoveOn(true) }
        await models.week.update()
        func comingUp() throws -> ReviewDay { try #require(study.upcomingReviews(expected: models.plan.reviewDays, questions: models.practice.bank.reviews(at: clock.now)).first { $0.daysAway == 1 }) }
        let tomorrow = try comingUp(), items = models.week.laterDays.map(\.items)
        let planned = try #require(models.week.laterDays.first)
        #expect(tomorrow.questions == 4 && WeekModel.summary(planned) == "Daily review · 4 questions due again")
        #expect(tomorrow.text == "\(TopicCatalog.items(tomorrow.count - 4, "card")) · 4 questions")
        #expect([ReviewDay.text(1, questions: 0), ReviewDay.text(1, questions: 1), ReviewDay.text(10, questions: 4)] == ["1 card", "1 question", "6 cards · 4 questions"])
        // The plan is from before this one.
        try miss(models.practice, "enzymes")
        await models.week.update()
        let more = try comingUp()
        #expect(more.questions == 5 && models.week.laterDays.first?.questions == 5 && models.week.plan?.days[1].questions == 4)
        #expect(models.week.laterDays.map(\.items) == items)
    }

    // MARK: Today's order

    @Test func aTopicPracticedTodayIsNotSuggestedAgain() throws {
        let models = try launch("full", .fullDemo()), practice = models.practice
        finish(models.tutor)
        #expect(step(models) == .practice(topicID: "gene_regulation"))
        practice.start("gene_regulation", .five)
        practice.finish()
        practice.closeReport()
        #expect(step(models) == .practice(topicID: "gene_regulation"), "nothing was answered")
        for next in [TodayStep.practice(topicID: "translation"), .practice(topicID: "transcription"), .lesson(.operons, hasStarted: false)] {
            guard case .practice(let topicID) = step(models) else { Issue.record("no topic"); return }
            practice.start(topicID, .five)
            try answer(practice)
            practice.finish()
            practice.closeReport()
            #expect(practice.bank.standing(topicID, at: clock.now).unused > 0 && step(models) == next)
        }
        finish(models.operons)
        #expect(step(models) == .chooseTopic)
        clock.advance(days: 1)
        practice.refresh()
        #expect(step(models) == .practice(topicID: "gene_regulation"))
    }

    @Test func todaySuggestsOneThingInOrder() throws {
        let models = try launch()
        #expect(step(models) == .lesson(.geneExpression, hasStarted: false))
        let first = models.tutor.lesson.steps[0]
        models.tutor.showHint(first)
        #expect(step(models) == .lesson(.geneExpression, hasStarted: true))
        try miss(models.practice, "enzymes")
        clock.advance(days: 1)
        models.practice.refresh()
        models.exams.refresh()
        #expect(step(models) == .reviewDue(1))
        models.exams.add("Trial", on: clock.now.localDay)
        let exam = try #require(models.exams.exams.first)
        #expect(step(models) == .logExam(exam))
        models.practice.start("enzymes", .five)
        #expect(step(models) == .resumeSession(topicID: "enzymes"))
        models.practice.finish()
        models.practice.closeReport()
        models.examLog.dismiss(exam)
        #expect(step(models) == .reviewDue(1))
    }

    @Test func aFinishedLessonLeadsOnInsteadOfResuming() throws {
        let models = try launch()
        finish(models.tutor)
        #expect(step(models) == .practice(topicID: "transcription"))
        models.practice.start("transcription", .freestyle)
        while models.practice.screen == .question { try answer(models.practice); models.practice.next() }
        models.practice.finish()
        #expect(step(models) == .lesson(.operons, hasStarted: false))
        finish(models.operons)
        #expect(step(models) == .chooseTopic)
        #expect(step(try launch()) == .chooseTopic)
        #expect(step(try launch("study", StarterBank(files: []))) == .recall)
    }

    @Test func dueCardsComeAfterALessonInProgress() throws {
        let study = try StudyModel(store: InMemoryStudyStore(), deck: StudyModel.bundledDeck(), factCards: #require(CardLibrary.bundled(nil)), now: { [clock] in clock.now })
        let models = models(study)
        models.daily.reveal()
        if models.review.isRevealed { models.daily.rate(.missed) } else { models.daily.next() }
        clock.advance(days: 1)
        models.plan.refresh()
        #expect(models.plan.offer?.due.count == 1 && step(models) == .review)
        models.tutor.showHint(models.tutor.lesson.steps[0])
        #expect(step(models) == .lesson(.geneExpression, hasStarted: true))
    }

    // MARK: After a practice exam

    @Test func todayAsksAboutAnExamUntilOneIsLoggedOrItIsDismissed() throws {
        var models = try launch()
        let today = clock.now.localDay
        models.exams.add("First", on: today.adding(days: -10))
        models.exams.add("Second", on: today.adding(days: 1))
        #expect(models.examLog.exam?.name == "First")
        // 3 PM in New York. Nine hours later the second exam's day begins.
        clock.advance(minutes: 9 * 60 - 1)
        models.exams.refresh()
        #expect(models.examLog.exam?.name == "First")
        clock.advance(minutes: 1)
        models.exams.refresh()
        let second = try #require(models.examLog.exam)
        #expect(second.name == "Second")

        models.examLog.dismiss(second)
        #expect(models.examLog.exam == nil, "an older exam never takes its place")
        models = try launch()
        #expect(models.examLog.exam == nil, "a dismissal outlives a relaunch")
        models.exams.move(second.id, to: today.adding(days: 3))
        let first = try #require(models.examLog.exam), editor = MistakeEditor(models.exams.mistakes, examID: first.id, exam: first)
        (editor.draft.section, editor.draft.reason) = (.cars, .misread)
        #expect(editor.save() || editor.problem == nil)
        #expect(models.exams.mistakes.count(first.id) == 1 && models.examLog.exam == nil)

        clock.advance(days: 3)
        models.exams.refresh()
        #expect(models.examLog.exam?.id == second.id, "it was taken on another day after all")
        #expect(models.exams.canLogMistakes(second))
    }

    @Test func oldExamsDoNotHoldUpWhatIsDue() throws {
        let models = try launch(), today = clock.now.localDay
        for days in [150, 90, 60, 14] { models.exams.add("Exam \(days)", on: today.adding(days: -days)) }
        #expect(models.examLog.exam?.name == "Exam 14")
        clock.advance(days: 1)
        models.exams.refresh()
        #expect(models.examLog.exam == nil)
    }

    @Test func aDismissalThatCannotBeSavedKeepsAsking() throws {
        let models = try launch(), study = models.practice.study
        models.exams.add("Trial", on: clock.now.localDay)
        let exam = try #require(models.examLog.exam)
        try Lock(folder.appending(path: "study").path(percentEncoded: false)).hold { models.examLog.dismiss(exam) }
        #expect(study.saveFailed && models.examLog.exam == exam)
    }

    // MARK: Choosing a topic

    @Test func dueTopicsComeFirstThenSuggestionsThenTheRestOnce() throws {
        let models = try launch("full", .fullDemo()), model = models.practice, study = model.study
        #expect(PracticeChoices(model).due.isEmpty && PracticeChoices(model).suggested.isEmpty && PracticeChoices(model).selected(nil)?.id == "amino_acids")
        try miss(model, "optics", 2)
        try miss(model, "circuits", 3)
        try miss(model, "enzymes")
        clock.advance(days: 1)
        study.logLesson("Mitosis")
        study.logLesson("Cell division")
        model.start("fluids", .five)
        try answer(model)
        model.finish()
        model.closeReport()
        let choices = PracticeChoices(model)
        #expect(choices.due.map(\.id) == ["circuits", "optics", "enzymes"])
        #expect(choices.suggested.map(\.id) == ["cell_division", "fluids"])
        #expect(choices.suggested.map(\.reason) == ["You logged this earlier today", "You practiced this earlier today"])
        #expect(choices.sections.map(\.name) == ["Bio/Biochem", "Chem/Phys", "Psych/Soc"])
        let all = choices.due.map(\.id) + choices.suggested.map(\.id) + choices.sections.flatMap(\.groups).flatMap(\.topics).map(\.id)
        #expect(all.count == 140 && Set(all).count == 140)
        #expect(choices.selected(nil)?.id == "circuits" && choices.selected("skin")?.id == "skin")

        model.suggest("skin")
        #expect(PracticeChoices(model).suggested.map(\.id) == ["skin", "cell_division"])
        clock.advance(days: 30)
        model.disappeared()
        model.refresh()
        #expect(PracticeChoices(model).suggested.isEmpty, "a month ago is not lately")
    }

    @Test(arguments: [
        ("krebs", "citric_acid_cycle"), ("TCA", "citric_acid_cycle"), ("dna replication", "dna_replication"), ("lac operon", "gene_regulation"), ("SN2", "alcohols"),
        ("Snell’s law", "optics"), ("ohm", "circuits"), ("ohm's", "circuits"), ("ideal gas", "gases"), ("piaget", "cognition"), ("freud", "personality"), ("Citric", "citric_acid_cycle"),
        ("glycolysis", "glucose_pathways"), ("Bernoulli", "fluids"),
        ("Hess’s law", "thermodynamics"), ("Coulomb's law", "electrostatics"), ("Boyle's law", "gases"), ("Charles’s law", "gases"), ("Dalton's law", "gases"),
        ("Pascal's law", "fluids"), ("Bernoulli's equation", "fluids"), ("Le Chatelier's principle", "chemical_equilibrium"), ("Kirchhoff's laws", "circuits"),
        ("Erikson's stages", "identity_formation"), ("Piaget's stages", "cognition"), ("Maslow's hierarchy", "motivation"), ("Punnett squares", "mendelian_genetics"),
        ("kidneys", "excretory_system"), ("muscles", "muscle_system"), ("Faraday", "electrochemistry"), ("Henry's law", "respiratory_system"), ("Weber's law", "sensation"),
    ]) func searchKnowsEverydayNames(text: String, id: String) throws {
        #expect(try launch("full", .fullDemo()).practice.search(text).first?.id == id)
    }

    @Test func searchFindsNothingForNonsenseAndEveryTopicByItsName() throws {
        let model = try launch("full", .fullDemo()).practice
        #expect(model.search("zzz").isEmpty && model.search("  ").isEmpty && model.search("krebs optics").isEmpty)
        for row in model.groups.flatMap(\.topics) { #expect(model.search(row.name).contains { $0.id == row.id }, "\(row.name)") }
    }

    // MARK: On screen

    private func show(_ view: some View, size: CGSize) throws -> UIWindow {
        let window = UIWindow(windowScene: try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first))
        window.frame = CGRect(origin: .zero, size: size)
        window.rootViewController = UIHostingController(rootView: view)
        window.makeKeyAndVisible()
        update(window)
        return window
    }

    private func update(_ window: UIWindow) {
        for _ in 0..<12 {
            window.layoutIfNeeded()
            RunLoop.main.run(until: .now + 0.05)
        }
    }

    /// Presses a button as VoiceOver does. SwiftUI only builds that tree while something asks for it.
    private func tap(_ label: String, in window: UIWindow) throws {
        typealias Switch = @convention(c) (Bool) -> Void
        if let library = dlopen("/usr/lib/libAccessibility.dylib", RTLD_NOW), let symbol = dlsym(library, "_AXSSetAutomationEnabled") { unsafeBitCast(symbol, to: Switch.self)(true) }
        update(window)
        var seen: Set<ObjectIdentifier> = []
        func find(_ object: NSObject, _ depth: Int) -> NSObject? {
            guard depth < 80, seen.insert(ObjectIdentifier(object)).inserted else { return nil }
            if object.isAccessibilityElement, object.accessibilityLabel == label, object.accessibilityTraits.contains(.button) { return object }
            let count = object.accessibilityElementCount(), indexed = count == NSNotFound ? [] : (0..<max(0, count)).compactMap { object.accessibilityElement(at: $0) as? NSObject }
            let children = indexed + (object.accessibilityElements ?? []).compactMap { $0 as? NSObject } + ((object as? UIView)?.subviews ?? [])
            for child in children { if let found = find(child, depth + 1) { return found } }
            return nil
        }
        let button = try #require(find(window, 0), "\(label)")
        #expect(button.accessibilityActivate())
    }

    private func scrollView(_ window: UIWindow) throws -> UIScrollView {
        func find(_ view: UIView) -> [UIScrollView] { ((view as? UIScrollView).map { [$0] } ?? []) + view.subviews.flatMap(find) }
        return try #require(find(window).max { $0.contentSize.height < $1.contentSize.height })
    }

    /// Start is in a bar below the list, which leaves most of the screen to the topics.
    @Test(arguments: [CGSize(width: 820, height: 1000), CGSize(width: 1180, height: 680)], [DynamicTypeSize.large, .accessibility5])
    func startStaysBelowTheTopics(size: CGSize, type: DynamicTypeSize) throws {
        let models = try launch("full", .fullDemo())
        let window = try show(PracticeView(model: models.practice, topUps: models.topUps).environment(Navigation()).dynamicTypeSize(type), size: size)
        defer { window.isHidden = true }
        let bar = try scrollView(window).adjustedContentInset.bottom - window.safeAreaInsets.bottom
        #expect(bar >= 60 && bar < size.height * 0.35, "\(bar)")
    }

    @Test func atTheLargestTextTheVerdictShowsFirst() throws {
        var file = try JSONSerialization.jsonObject(with: StarterBank.demoFile("1A", ["enzymes": 1])) as! [String: Any], questions = file["questions"] as! [[String: Any]]
        questions[0]["explanation"] = String(repeating: "This made-up sum has a long explanation. ", count: 20)
        file["questions"] = questions
        let models = try launch("long", StarterBank(files: [JSONSerialization.data(withJSONObject: file)])), model = models.practice
        model.start("enzymes", .five)
        let window = try show(PracticeView(model: model, topUps: models.topUps).environment(Navigation()).dynamicTypeSize(.accessibility5), size: CGSize(width: 1180, height: 680))
        defer { window.isHidden = true }
        let scroll = try scrollView(window), before = scroll.contentSize.height
        try answer(model)
        update(window)
        update(window)
        // The feedback starts near where the page ended before, so that is what the top of the screen shows.
        #expect(scroll.contentSize.height > before + 680 && scroll.contentOffset.y > 0 && scroll.contentOffset.y < before, "\(scroll.contentOffset.y) of \(before)")
    }

    /// With nothing logged there is no list to see first.
    @Test func theFirstMissedQuestionOpensTheFormDirectly() async throws {
        let models = try launch(), navigation = Navigation(), study = models.practice.study
        models.tour.finish()
        models.exams.add("Trial", on: clock.now.localDay)
        let exam = try #require(models.examLog.exam), mistakes = models.exams.mistakes
        navigation.openLog(exam, in: mistakes)
        #expect(navigation.sheet == .logMistake(exam.id))
        let window = try show(RootView(study: study, account: Harness().app(), navigation: navigation, models: models), size: CGSize(width: 820, height: 1180))
        defer { window.isHidden = true }
        update(window)
        func bars(_ view: UIView) -> [UINavigationBar] { ((view as? UINavigationBar).map { [$0] } ?? []) + view.subviews.flatMap(bars) }
        #expect(window.rootViewController?.presentedViewController.flatMap { bars($0.view).first?.topItem?.title } == "Missed question")
        try tap("Done", in: window)
        try await wait(for: "the form to close") { navigation.sheet == nil && window.rootViewController?.presentedViewController == nil }
        #expect(navigation.destination == .today && mistakes.count(exam.id) == 0)

        let editor = MistakeEditor(mistakes, examID: exam.id, exam: exam)
        editor.draft.section = .cars
        editor.draft.reason = MistakeReason.allCases.first
        #expect(!editor.save() && mistakes.count(exam.id) == 1)
        navigation.openLog(exam, in: mistakes)
        #expect(navigation.sheet == .examLog(exam.id))
    }

    @Test func theExamPromptOpensThatExamsLog() throws {
        let models = try launch(), navigation = Navigation(), study = models.practice.study
        models.tour.finish()
        models.exams.add("Trial", on: clock.now.localDay)
        navigation.sheet = .examLog(try #require(models.examLog.exam).id)
        let window = try show(RootView(study: study, account: Harness().app(), navigation: navigation, models: models), size: CGSize(width: 820, height: 1180))
        defer { window.isHidden = true }
        update(window)
        func bars(_ view: UIView) -> [UINavigationBar] { ((view as? UINavigationBar).map { [$0] } ?? []) + view.subviews.flatMap(bars) }
        let sheet = try #require(window.rootViewController?.presentedViewController)
        #expect(bars(sheet.view).first?.topItem?.title == "Mistakes")
    }
}
