import DendriteCore
import DendriteStoreSQLite
import Foundation
import Testing
@testable import DendriteAppCore

/// Equations and pathways in Recall and the daily review, with the files that ship.
@MainActor final class DrillTests {
    private static let syllabus = CardLibrary.bundledSyllabus(), facts = CardLibrary.bundled(nil)
    private static let equations = Result { try StudyModel.bundledEquations(syllabus) }, pathways = Result { try StudyModel.bundledPathways(syllabus) }
    let clock = StudyClock()
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)

    init() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: folder) }

    /// Opening the same name again is a relaunch. Without drills it is the version before them.
    private func study(_ name: String = "study", drills: Bool = true) throws -> StudyModel {
        try StudyModel(
            store: SQLiteStudyStore(path: folder.appending(path: name + ".sqlite").path(percentEncoded: false)), deck: StudyModel.bundledDeck(), factCards: Self.facts,
            equations: drills ? Self.equations.get() : nil, pathways: drills ? Self.pathways.get() : nil, now: { [clock] in clock.now })
    }
    /// The same student after an update that changed this text in one of the files.
    private func updated(_ file: String, _ old: String, _ new: String) throws -> StudyModel {
        let url = try #require(CurriculumResources.url(forResource: file, withExtension: "json")), text = try String(contentsOf: url, encoding: .utf8)
        #expect(text.contains(old))
        let data = Data(text.replacing(old, with: new).utf8), topics = Set(try #require(Self.syllabus).topics.filter { $0.parentID == nil }.map(\.id))
        return try StudyModel(
            store: SQLiteStudyStore(path: folder.appending(path: "study.sqlite").path(percentEncoded: false)), deck: StudyModel.bundledDeck(), factCards: Self.facts,
            equations: file == "equations" ? EquationDeck(data, topics: topics) : Self.equations.get(), pathways: file == "pathways" ? PathwayDeck(data, topics: topics) : Self.pathways.get(),
            now: { [clock] in clock.now })
    }
    private func models(_ study: StudyModel) -> ScreenModels { ScreenModels(study: study, account: Harness().app()) }
    private func open(_ study: StudyModel, _ ids: String...) throws -> RecallSession {
        let cards = try ids.map { try #require(study.cards.card($0)) }, session = models(study).session
        session.start(topicID: cards[0].topicID, cards: cards)
        #expect(session.card?.id == ids[0])
        return session
    }
    private func responses(_ study: StudyModel) throws -> [FactReview.Response] { try study.store.facts().reviews.map(\.response) }
    private func type(_ text: String, _ session: RecallSession) { session.text = text; session.check() }
    private func right(_ session: RecallSession) throws -> String { String(try #require(session.problem).answer.value) }
    private func putInOrder(_ session: RecallSession) throws {
        for (index, step) in try #require(session.ordering).solution.enumerated() { session.moveStep(step.id, to: index) }
    }

    // MARK: Where they are

    @Test func everyDrillIsOnATopicThatRecallLists() throws {
        let study = try study(), models = models(study), drills = study.cards.all.filter(\.isDrill)
        #expect(drills.count == 249 && drills.allSatisfy { models.catalog.topic($0.topicID) != nil })
        let schedule = try #require(study.schedule)
        #expect(schedule.exercises(topicID: "circuits") == [.facts, .solve, .equation])
        #expect(schedule.exercises(topicID: "glucose_pathways") == [.facts, .order, .enzyme, .control])
        #expect(Set(drills.map(\.summary)).count == drills.count, "the hidden list tells them apart")
    }

    // MARK: Problems

    @Test func aProblemKeepsItsNumbersUntilItIsLeft() throws {
        var session = try open(study(), "eq.ohm.solve", "eq.ohm.recall")
        let problem = try #require(session.problem)
        session.text = "12"
        let study = try study(), models = models(study)
        session = models.session
        #expect(session.problem == problem && session.text == "12" && session.isPaused)
        // The same card, answered meanwhile in the daily review.
        let other = FactReview(id: "other", cardID: "eq.ohm.solve", response: .shown, moment: clock.now)
        #expect(study.writeFacts({ try study.store.append(other) }, then: { $0.reviews.append(other) }))
        #expect(session.problem == problem)
        session.refresh()
        #expect(session.problem == problem && session.text == "12")
        type("123456", session)
        #expect(session.result == .wrong(typed: "123456", named: nil) && session.problem == problem, "the steps are worked out with the same numbers")
        let again = self.models(try self.study()).session
        #expect(again.problem == problem && again.result == session.result)
        again.next(); again.reveal(); again.rate(.matched)
        #expect(again.isOver && again.problem == nil)
        again.retryMissed()
        #expect(again.card?.id == "eq.ohm.solve" && again.problem != problem, "another try has other numbers")
    }

    @Test func midnightKeepsAnOpenProblem() throws {
        let study = try study(), first = try open(study, "eq.ohm.solve")
        first.reveal()
        clock.advance(days: 1)
        let review = models(study).review
        review.isOpen = true
        review.startReview()
        #expect(review.card?.id == "eq.ohm.solve")
        let problem = review.problem
        review.text = "3"
        clock.advance(days: 1)
        review.refresh()
        #expect(problem != nil && review.problem == problem && review.text == "3")
    }

    @Test func aNumberIsGradedAndAnythingElseAsksAgain() throws {
        let study = try study(), session = try open(study, "eq.ohm.solve", "eq.wave_speed.solve", "eq.work.solve")
        #expect(session.actions.map(\.title) == ["Check answer", "Show answer"] && session.actions.first?.isEnabled == false)
        for text in ["about ten", "5 parsecs", "3,5"] {
            type(text, session)
            #expect(session.hint?.contains("This didn’t count.") == true && session.text == text && session.result == nil)
        }
        #expect(try responses(study).isEmpty && !session.hasAnswers)
        let value = try #require(session.problem).answer.value
        type(String(value * 1_000), session)
        #expect(session.result?.isRight == false && session.note?.contains("power of ten") == true)
        session.next()
        type(try right(session), session)
        #expect(session.result == .right(spelling: nil) && session.note == nil)
        session.next(); session.reveal()
        #expect(session.result == .shown && session.done == 3 && session.right == 1)
        #expect(study.schedule?.results.typed == Tally(correct: 1, total: 3))
    }

    // MARK: Enzymes

    @Test(arguments: [
        ("path.pentose_phosphate.rearrangement.enzyme", "transketolase", "Name the other enzyme too.", "transketolase, transaldolase"),
        ("path.beta_oxidation.cpt1.enzyme", "CPT", "Be more exact.", "CPT-1"), ("path.glycogen_breakdown.debranching.enzyme", "α-1,6-glucosidase", "Be more exact.", "AGL"),
    ]) func aPartOfTheAnswerAsksForTheRest(_ id: String, _ part: String, _ ask: String, _ whole: String) throws {
        let study = try study(), session = try open(study, id), before = study.schedule?.record
        type(part, session)
        #expect(session.hint?.contains(ask) == true && session.text == part && session.result == nil)
        #expect(try study.store.facts().reviews.isEmpty && study.schedule?.record == before && session.done == 0 && !session.hasAnswers)
        #expect(study.schedule?.isScheduled(try #require(session.card)) == false, "it doesn't join the reviews either")
        session.text = part + ","
        #expect(session.hint == nil, "typing on clears it")
        type(whole, session)
        #expect(session.result == .right(spelling: nil) && session.done == 1 && session.right == 1)
        #expect(try responses(study) == [.typed(whole, isRight: true)])
    }

    @Test func aWrongEnzymeIsNamed() throws {
        let session = try open(study(), "path.glycolysis.hexokinase.enzyme", "path.glycolysis.aldolase.enzyme")
        type("kinase", session)
        #expect(session.hint != nil && session.result == nil)
        type("aldolase", session)
        #expect(session.result == .wrong(typed: "aldolase", named: "aldolase"))
        session.next()
        type("aldolasse", session)
        #expect(session.result == .right(spelling: "aldolase"))
    }

    // MARK: Steps in order

    @Test func stepsArePutInOrderAndKept() throws {
        let study = try study()
        var session = try open(study, "path.glycolysis.order", "path.beta_oxidation.order")
        let ordering = try #require(session.ordering)
        #expect(session.steps == ordering.shuffled && session.actions.first?.isEnabled == false, "nothing to check until a step is moved")
        session.check()
        #expect(session.result == nil)
        let first = ordering.shuffled[0]
        session.moveStep(first.id, to: 2)
        session.moveStep(first.id, to: 99)
        #expect(session.steps.map(\.id) == [1, 2, 0, 3, 4, 5].map { ordering.shuffled[$0].id } && session.actions.first?.isEnabled == true)
        let order = session.steps
        session = models(try self.study()).session
        #expect(session.ordering == ordering && session.steps == order, "a relaunch keeps her order")
        session.refresh()
        #expect(session.steps == order)
        session.check()
        #expect(session.result?.isRight == false && !session.misplaced.isEmpty && session.misplaced.values.allSatisfy { (1...6).contains($0) })
        session.moveStep(first.id, to: 0)
        #expect(session.steps == order, "not after the answer")
        session.next()
        try putInOrder(session)
        session.check()
        #expect(session.result == .right(spelling: nil) && session.misplaced.isEmpty)
        #expect(try responses(self.study()).map(\.outcome) == [.miss, .success])
    }

    /// Steps of different heights, with the middle one the tallest.
    @Test func aDraggedStepChangesPlacesOnceItPassesAMiddle() {
        let heights = [50.0, 120, 60]
        #expect([0, 1, 2].map { StepOrder.middle($0, heights) } == [25, 120, 220])
        #expect(StepOrder.place(0, center: 119, heights) == 0 && StepOrder.place(0, center: 121, heights) == 1 && StepOrder.place(0, center: 900, heights) == 2)
        #expect(StepOrder.place(2, center: 121, heights) == 2 && StepOrder.place(2, center: 119, heights) == 1 && StepOrder.place(2, center: -50, heights) == 0)
        for center in stride(from: 0.0, through: 260, by: 1) {
            var moved = heights
            let place = StepOrder.place(0, center: center, heights)
            moved.insert(moved.remove(at: 0), at: place)
            #expect(StepOrder.place(place, center: center, moved) == place, "it stays put at \(center)")
        }
    }

    // MARK: Cards she rates

    @Test func equationsAndControlsAreRated() throws {
        let study = try study(), session = try open(study, "eq.ohm.recall", "path.glycolysis.phosphofructokinase.control")
        #expect(session.actions.map(\.title) == ["Show answer"])
        session.reveal()
        #expect(session.isRevealed && session.actions.map(\.title) == ["Got it", "Partly", "Missed it"])
        #expect(try responses(study).isEmpty)
        session.rate(.matched)
        session.reveal(); session.rate(.missed)
        #expect(try responses(study) == [.rated(.matched), .rated(.missed)])
        #expect(study.drawingGrades.isEmpty && session.isOver && session.right == 1 && session.firstMisses.map(\.id) == ["path.glycolysis.phosphofructokinase.control"])
    }

    // MARK: Disagreeing, skipping and hiding

    @Test func iWasRightCountsAsARatingAndCanBeUndone() throws {
        let study = try study(), session = try open(study, "path.glycolysis.order", "eq.ohm.solve")
        session.moveStep(session.steps[0].id, to: 1)
        session.check()
        let misplaced = session.misplaced
        #expect(!misplaced.isEmpty && session.actions.map(\.title) == ["Next", "I was right"])
        session.claim()
        #expect(session.result == .claimed && session.misplaced.isEmpty && session.right == 1)
        #expect(study.schedule?.isScheduled(try #require(session.card)) == true, "it was answered, so it stays in the reviews")
        session.actions.first { $0.title == "Undo “I was right”" }?.run()
        #expect(session.result?.isRight == false && session.misplaced == misplaced && session.right == 0)
        session.claim(); session.next(); session.undo()
        #expect(try responses(study).map(\.outcome) == [.miss])
    }

    @Test func aDrillCanBeSkippedOrHiddenAndBroughtBack() throws {
        let study = try study(), session = try open(study, "eq.ohm.solve", "path.glycolysis.order")
        let problem = session.problem
        session.text = "7"
        #expect(session.markActions.map(\.title) == ["I know this already", "Looks wrong"])
        session.mark(.known)
        #expect(session.card?.id == "path.glycolysis.order" && session.total == 1)
        session.undoAction?.run()
        #expect(session.card?.id == "eq.ohm.solve" && session.problem == problem && session.text == "7")
        session.mark(.flagged)
        #expect(study.schedule?.cards(marked: .flagged).map(\.summary) == ["Ohm’s law: a problem"])
        #expect(study.schedule?.topicCards("circuits").contains { $0.id == "eq.ohm.solve" } == false)
        models(study).plan.set(.flagged, "eq.ohm.solve", false)
        #expect(study.schedule?.topicCards("circuits").contains { $0.id == "eq.ohm.solve" } == true)
    }

    /// What she wrote in the review can't be finished once the card is hidden or skipped in a topic.
    @Test(arguments: [FactMark.flagged, .known], [false, true]) func aCardPutAwayElsewhereLeavesAHalfFinishedReview(_ mark: FactMark, isAnswered: Bool) throws {
        let study = try study(), models = models(study)
        for id in ["eq.ohm.solve", "eq.work.solve"] { let session = try open(study, id); session.reveal(); session.next(); session.stop() }
        clock.advance(days: 1)
        models.review.startReview()
        let id = try #require(models.review.card?.id), topic = try #require(models.review.card?.topicID)
        if isAnswered { type("123456", models.review) } else { models.review.text = "12" }
        let answers = try responses(study).count
        models.session.start(topicID: topic, cards: [try #require(study.cards.card(id))])
        models.session.mark(mark)
        models.review.startReview()
        #expect(models.review.card != nil && models.review.card?.id != id && models.review.text.isEmpty && models.review.result == nil)
        #expect(try responses(study).count == answers)
        let again = self.models(try self.study()).review
        again.startReview()
        #expect(again.card == models.review.card, "a relaunch doesn't bring it back")
    }

    // MARK: After an update

    private static let ohm = ("A current flows through a resistor.", "A resistor carries a current.")

    /// The text is gone, and the rest of the session stays.
    @Test func textNeverShowsAgainstAnotherProblem() throws {
        let session = try open(study(), "eq.work.solve", "eq.ohm.solve", "eq.wave_speed.solve")
        session.reveal(); session.next()
        session.text = "12"
        var next = models(try updated("equations", "Links the voltage", "Joins the voltage")).session
        #expect(next.card?.id == "eq.ohm.solve" && next.text == "12", "a change that she can't see here drops nothing")
        next = models(try updated("equations", Self.ohm.0, Self.ohm.1)).session
        #expect(next.card?.id == "eq.ohm.solve" && next.text.isEmpty && next.result == nil && next.problem?.setup == Self.ohm.1)
        #expect(next.isPaused && next.done == 1 && next.total == 3)
        next.text = "5"
        #expect(models(try updated("equations", Self.ohm.0, Self.ohm.1)).session.text == "5", "only once")
    }

    @Test func aVerdictNeverShowsAgainstAnotherProblem() throws {
        let session = try open(study(), "eq.ohm.solve", "eq.work.solve")
        type("123456", session)
        let study = try updated("equations", Self.ohm.0, Self.ohm.1), next = models(study).session
        #expect(next.card?.id == "eq.work.solve" && next.result == nil && next.text.isEmpty && next.note == nil)
        #expect(next.done == 1 && next.right == 0 && next.missed.map(\.id) == ["eq.ohm.solve"], "the answer stays in the score")
        #expect(try responses(study) == [.typed("123456", isRight: false)])
    }

    @Test func anOrderNeverShowsAgainstOtherSteps() throws {
        let session = try open(study(), "path.glycolysis.order")
        session.moveStep(session.steps[0].id, to: 3)
        let next = models(try updated("pathways", "The aldose sugar turns into a ketose.", "An aldose becomes a ketose.")).session
        #expect(next.card?.id == "path.glycolysis.order" && next.entries.isEmpty && next.steps == next.ordering?.shuffled)
    }

    @Test func theReviewAlsoDropsOnlyWhatIsUnfinished() throws {
        let study = try study(), first = try open(study, "eq.ohm.solve")
        first.reveal()
        clock.advance(days: 1)
        let review = models(study).review
        review.startReview()
        #expect(review.card?.id == "eq.ohm.solve")
        review.text = "12"
        let next = models(try updated("equations", Self.ohm.0, Self.ohm.1)).review
        next.startReview()
        #expect(next.card?.id == "eq.ohm.solve" && next.text.isEmpty)
    }

    // MARK: The daily review

    @Test func theyJoinTheDailyReviewOnceAnswered() throws {
        let study = try study(), plan = models(study).plan, before = models(try self.study("plain", drills: false)).plan
        #expect(plan.offer == before.offer, "nothing changes until one is answered")
        let session = try open(study, "path.glycolysis.hexokinase.enzyme")
        type("hexokinase", session)
        clock.advance(days: 1)
        let review = models(study).review
        review.startReview()
        #expect(review.card?.id == "path.glycolysis.hexokinase.enzyme")
        type("hexokinase", review)
        #expect(review.result == .right(spelling: nil))
        review.next()
        #expect(study.schedule?.pending.first { $0.cardID == "path.glycolysis.hexokinase.enzyme" }?.daysUntilDue(at: clock.now) == 3)
    }

    @Test func theDailyLimitHoldsAndNoOtherDueDateMoves() throws {
        let study = try study(), facts = Array(study.cards.all.filter { $0.isCore && $0.fact != nil }.prefix(8))
        func answer(_ cards: [RecallCard]) {
            let reviews = cards.map { FactReview(id: UUID().uuidString, cardID: $0.id, response: $0.isTyped ? .typed("a", isRight: true) : .rated(.matched), moment: clock.now) }
            #expect(study.writeFacts({ for review in reviews { try study.store.append(review) } }, then: { $0.reviews += reviews }))
        }
        func due() -> [String: LocalDay] {
            Dictionary(uniqueKeysWithValues: (study.schedule?.pending ?? []).filter { review in facts.contains { $0.id == review.cardID } }.map { ($0.cardID, $0.dueDay) })
        }
        answer(facts)
        let days = due()
        #expect(days.count == 8)
        answer(study.cards.all.filter(\.isDrill))
        #expect(due() == days)
        clock.advance(days: 1)
        let plan = models(study).plan, offer = try #require(plan.offer)
        #expect(offer.seconds <= CardSchedule.dailySeconds && offer.seconds > CardSchedule.dailySeconds - 90 && offer.new.isEmpty)
        #expect(offer.due.count + offer.waiting.count == 249 + 8 && due() == days)
    }

    // MARK: Backups

    /// From the version before equations and pathways, with a session left open.
    @Test func anOldBackupStillRestores() async throws {
        let old = try study("old", drills: false), session = models(old).session
        session.start(topicID: "circuits", nil, length: 10)
        let typed = try #require(session.card)
        if typed.isTyped { session.text = "banana" } else { session.reveal(); session.rate(.matched) }
        let (card, text) = (session.card, session.text)
        let saved = try #require(try old.store.setting("recall.topic"))
        #expect(try #require(try JSONSerialization.jsonObject(with: saved) as? [String: Any])["number"] == nil)
        let work = folder.appending(path: "work"), backup = BackupModel(study: old, folder: work)
        await backup.prepare()
        let file = folder.appending(path: "saved")
        try FileManager.default.copyItem(at: try #require(backup.document).url, to: file)

        let new = try study("new"), drill = try open(new, "eq.ohm.solve")
        drill.reveal()
        let restore = BackupModel(study: new, folder: work)
        await restore.open(.success(file))
        restore.restore()
        #expect(restore.notice == nil && !new.saveFailed && new.generation == 1)
        #expect(try new.store.facts() == old.store.facts() && new.schedule?.timesAnswered("eq.ohm.solve") == 0)
        let models = models(new)
        #expect(models.session.card == card && models.session.text == text && models.session.isPaused)
        models.session.start(topicID: "circuits", .solve, length: 5)
        type(try right(models.session), models.session)
        #expect(models.session.result == .right(spelling: nil) && !new.saveFailed)
    }

    @Test func aBackupCarriesDrillsAndTheOpenProblem() async throws {
        let old = try study("old"), session = try open(old, "eq.ohm.recall", "eq.wave_speed.solve")
        session.reveal(); session.rate(.partial)
        session.text = "5"
        let work = folder.appending(path: "work"), backup = BackupModel(study: old, folder: work)
        await backup.prepare()
        let file = folder.appending(path: "saved")
        try FileManager.default.copyItem(at: try #require(backup.document).url, to: file)
        let new = try study("new"), restore = BackupModel(study: new, folder: work)
        await restore.open(.success(file))
        restore.restore()
        let restored = models(new).session
        #expect(try new.store.facts() == old.store.facts() && restored.problem == session.problem && restored.problem != nil && restored.text == "5")
    }
}
