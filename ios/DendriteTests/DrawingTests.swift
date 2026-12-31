import DendriteCore
import Foundation
import PencilKit
import Testing
@testable import Dendrite

/// Self-rated drawing: what comes next, what comes back on later days, and what it must not touch.
@MainActor struct DrawingTests {
    let clock = StudyClock()
    let store = InMemoryStudyStore()

    private func study() throws -> StudyModel {
        try StudyModel(store: store, deck: StudyModel.bundledDeck(), now: { [clock] in clock.now })
    }
    /// Rates the drawing that is showing and returns its code.
    @discardableResult
    private func rate(_ drawing: DrawingModel, _ grade: SelfGrade) -> String? {
        let code = drawing.aminoAcid?.code1
        drawing.reveal()
        drawing.rate(grade)
        clock.advance(minutes: 1)
        return code
    }
    private func rateAll(_ drawing: DrawingModel, _ grade: SelfGrade = .matched) {
        for _ in 0..<40 where drawing.aminoAcid != nil { rate(drawing, grade) }
    }

    // MARK: The rating

    @Test func ratingNeedsTheReferenceAndClearsTheInk() throws {
        let study = try study()
        let drawing = DrawingModel(study: study)
        study.save(try #require(drawing.inkKey), Data("ink".utf8))
        #expect(drawing.reason == "You haven’t drawn this one yet." && drawing.status == "20 to draw")
        drawing.rate(.matched)
        #expect(study.drawingGrades.isEmpty)
        let attempt = drawing.attempt
        rate(drawing, .matched)
        #expect(!drawing.isRevealed && drawing.aminoAcid?.code1 == "N" && drawing.attempt != attempt)
        #expect(drawing.status == "19 to draw" && DrawingModel(study: study).status == "19 to draw")
        #expect(store.setting("ink.draw.aa.asp") == nil)
    }

    @Test func theButtonsKeepTheirStoredValues() {
        #expect(SelfGrade.allCases.map { [$0.rawValue, $0.title] } == [["missed", "Missed it"], ["partial", "Partly"], ["matched", "Got it"]])
    }

    // MARK: The schedule

    @Test func gotItComesBackAfterTheTypedIntervals() throws {
        let study = try study()
        let drawing = DrawingModel(study: study)
        rateAll(drawing)
        for interval in [1, 3, 7, 14, 30, 30] {
            #expect(drawing.status == "Nothing due" && drawing.nextDueDay == clock.now.localDay.adding(days: interval))
            clock.advance(days: interval - 1)
            drawing.refresh()
            #expect(drawing.aminoAcid == nil)
            clock.advance(days: 1)
            drawing.refresh()
            #expect(drawing.readyCount == 20 && drawing.reason?.hasPrefix("You marked this “Got it”") == true)
            rateAll(drawing)
        }
    }

    @Test func gotItEarlyMovesNothing() throws {
        let study = try study()
        let drawing = DrawingModel(study: study)
        rateAll(drawing)
        let before = study.drawingQueue.pending.map(\.dueDay)
        drawing.practiceAll()
        #expect(drawing.status == "20 extra" && drawing.reason == "Extra practice. This isn’t due until tomorrow.")
        rateAll(drawing)
        #expect(study.drawingQueue.pending.map(\.dueDay) == before && drawing.status == "Nothing due")
    }

    @Test func partlyComesBackTheNextDayOnly() throws {
        let study = try study()
        let drawing = DrawingModel(study: study)
        let first = rate(drawing, .partial)
        var shown: [String?] = []
        while drawing.aminoAcid != nil { shown.append(rate(drawing, .matched)) }
        #expect(shown.count == 19 && !shown.contains(first) && drawing.waitingForRetry.isEmpty)
        clock.advance(days: 1)
        drawing.refresh()
        #expect(drawing.aminoAcid?.code1 == first && drawing.reason == "You marked this “Partly” yesterday, so it’s back for a check.")
        // The intervals started over, so passing the check waits 3 days.
        rate(drawing, .matched)
        #expect(study.drawingQueue.pending.last?.dueDay == clock.now.localDay.adding(days: 3))
    }

    @Test func missedComesBackAfterThreeOthersAndTheNextDay() throws {
        let study = try study()
        let drawing = DrawingModel(study: study)
        let shown = (0..<5).map { rate(drawing, $0 == 0 ? .missed : .matched) }
        #expect(shown == ["D", "N", "K", "E", "D"])
        rateAll(drawing)
        #expect(drawing.status == "Nothing due")
        clock.advance(days: 1)
        drawing.refresh()
        #expect(drawing.readyCount == 20 && study.drawingQueue.pending.first { $0.cardID == "aa.asp.draw" }?.followsMiss == true)
    }

    @Test func dueAndMissedDrawingsComeBeforeNewOnes() throws {
        let study = try study()
        let drawing = DrawingModel(study: study)
        for grade in [SelfGrade.matched, .partial, .missed] { rate(drawing, grade) }
        clock.advance(days: 1)
        let next = DrawingModel(study: study)
        #expect((0..<4).map { _ in rate(next, .matched) } == ["D", "N", "K", "E"])
        #expect(next.readyCount == 16)
    }

    @Test func aMissAtTheEndWaitsUntilItIsAskedFor() throws {
        let study = try study()
        let drawing = DrawingModel(study: study)
        for _ in 0..<19 { rate(drawing, .matched) }
        let last = rate(drawing, .missed)
        #expect(drawing.aminoAcid == nil && drawing.waitingForRetry.map(\.code1) == [last] && drawing.status == "1 to draw")
        drawing.retryMissed()
        #expect(drawing.aminoAcid?.code1 == last && drawing.status == "1 to draw")
        rate(drawing, .matched)
        #expect(drawing.aminoAcid == nil && drawing.status == "Nothing due")
    }

    @Test func extraPracticeKeepsAMissWaitingForThreeOthers() throws {
        let study = try study()
        let drawing = DrawingModel(study: study)
        rateAll(drawing)
        drawing.practiceAll()
        #expect((0..<5).map { rate(drawing, $0 == 0 ? .missed : .matched) } == ["D", "N", "K", "E", "D"])
        #expect(drawing.status == "16 extra")
    }

    @Test func midnightMakesDrawingsDueWithoutReplacingTheOneInProgress() throws {
        clock.date = try Date("2026-12-31T04:50:00Z", strategy: .iso8601)  // 23:50 in New York.
        let study = try study()
        let drawing = DrawingModel(study: study)
        rate(drawing, .partial)
        let current = drawing.aminoAcid
        study.save(try #require(drawing.inkKey), Data([1]))
        #expect(drawing.readyCount == 19)
        clock.advance(minutes: 15)
        drawing.refresh()
        #expect(drawing.aminoAcid == current && drawing.readyCount == 20)
        rate(drawing, .matched)
        #expect(drawing.aminoAcid?.code1 == "D")
        rateAll(drawing)
        // Left on the finished screen overnight.
        clock.advance(days: 1)
        #expect(drawing.aminoAcid == nil && drawing.status == "Nothing due", "the count follows what is on offer")
        drawing.refresh()
        #expect(drawing.aminoAcid != nil && drawing.readyCount > 0)
    }

    /// A new drawing, and one in extra practice.
    @Test(arguments: [false, true]) func aBlankDrawingLeftOvernightGivesWayToDueOnes(isExtra: Bool) throws {
        let study = try study()
        let drawing = DrawingModel(study: study)
        if isExtra {
            rateAll(drawing)
            // Asp has now waited the shortest, so tomorrow it is due last, but it starts extra practice.
            study.recordDrawing(study.deck.aminoAcids[0], grade: .matched)
            drawing.practiceAll()
        } else {
            rate(drawing, .matched)
        }
        let (blank, attempt) = (drawing.aminoAcid, drawing.attempt)
        drawing.refresh()
        #expect(drawing.aminoAcid == blank && drawing.attempt == attempt, "the same day, the pad and its Undo stay")
        clock.advance(days: 1)
        drawing.refresh()
        #expect(blank?.code1 == (isExtra ? "D" : "N") && drawing.aminoAcid?.code1 == (isExtra ? "N" : "D"))
        #expect(drawing.reason == "You marked this “Got it” yesterday. The next check is due after 1 day." && drawing.status == "20 to draw")
    }

    @Test func workInProgressIsKeptOvernight() throws {
        let study = try study()
        let drawing = DrawingModel(study: study)
        rate(drawing, .matched)
        let current = drawing.aminoAcid
        // A first stroke that is not saved yet, or could not be.
        drawing.padHasInk = true
        clock.advance(days: 1)
        drawing.refresh()
        #expect(drawing.aminoAcid == current)
        drawing.padHasInk = false
        drawing.reveal()
        drawing.refresh()
        #expect(drawing.aminoAcid == current && drawing.isRevealed)
    }

    @Test(arguments: ["blank", "ink", "revealed"]) func travellingWestKeepsTheCountAndTheDrawingTogether(_ state: String) throws {
        clock.zone = TimeZone(identifier: "Asia/Tokyo")!
        clock.date = try Date("2026-12-30T11:00:00Z", strategy: .iso8601)
        let study = try study()
        let drawing = DrawingModel(study: study)
        rateAll(drawing)
        // The next morning in Tokyo they are due. In Los Angeles it is still the day they were drawn.
        clock.date = try Date("2026-12-30T23:00:00Z", strategy: .iso8601)
        drawing.refresh()
        let current = drawing.aminoAcid
        #expect(current != nil && drawing.status == "20 to draw")
        if state == "ink" { study.save(try #require(drawing.inkKey), Data([1])) }
        if state == "revealed" { drawing.reveal() }
        clock.zone = TimeZone(identifier: "America/Los_Angeles")!
        drawing.refresh()
        if state == "blank" {
            #expect(drawing.aminoAcid == nil && drawing.status == "Nothing due")
        } else {
            #expect(drawing.aminoAcid == current && drawing.status == "1 extra")
            let due = study.drawingQueue.pending.map(\.dueDay)
            rate(drawing, .matched)
            #expect(drawing.status == "Nothing due" && study.drawingQueue.pending.map(\.dueDay) == due, "travel is not a day")
        }
    }

    @Test func travellingEastIntoTheNextDayMakesNothingDue() throws {
        let study = try study()
        let drawing = DrawingModel(study: study)
        rateAll(drawing)
        let evening = clock.date
        clock.zone = TimeZone(identifier: "Asia/Tokyo")!
        #expect(clock.now.localDay == LocalDay("2026-12-31"))
        drawing.refresh()
        #expect(drawing.aminoAcid == nil && drawing.status == "Nothing due")
        clock.date = evening + 86_400
        drawing.refresh()
        #expect(drawing.status == "20 to draw")
    }

    @Test func practiceAllMakesAnEarlierMissWaitForThreeOthers() throws {
        let study = try study()
        rateAll(DrawingModel(study: study))
        // Asp is first in the deck, so nothing but the wait holds it back.
        study.recordDrawing(study.deck.aminoAcids[0], grade: .missed)
        let drawing = DrawingModel(study: study)
        #expect(drawing.aminoAcid == nil && drawing.waitingForRetry.map(\.code1) == ["D"])
        drawing.practiceAll()
        #expect((0..<4).map { _ in rate(drawing, .matched) } == ["N", "K", "E", "D"])
        #expect(drawing.status == "16 extra")
    }

    // MARK: Saving

    @Test func aRatingThatFailsToSaveKeepsTheInkAndTheDrawing() throws {
        let store = FailingStore()
        let study = try StudyModel(store: store, deck: StudyModel.bundledDeck(), now: { [clock] in clock.now })
        let drawing = DrawingModel(study: study)
        let (current, attempt) = (drawing.aminoAcid, drawing.attempt)
        let key = try #require(drawing.inkKey)
        study.save(key, Data([1]))
        store.failsToAppend = true
        rate(drawing, .matched)
        #expect(study.saveFailed && study.drawingGrades.isEmpty && study.load(key) == Data([1]))
        #expect(drawing.aminoAcid == current && drawing.isRevealed && drawing.attempt == attempt && drawing.status == "20 to draw")
        store.failsToAppend = false
        rate(drawing, .matched)
        #expect(study.drawingGrades.count == 1 && drawing.aminoAcid != current && study.load(key) as Data? == nil)
    }

    @Test func aStrokeReportedAfterTheRatingIsNotSaved() throws {
        let study = try study()
        let drawing = DrawingModel(study: study)
        func pad() -> InkCanvas.Coordinator {
            let attempt = drawing.attempt
            return .init(InkController(), study, drawing.inkKey!, { drawing.attempt == attempt }, { drawing.padHasInk = $0 })
        }
        let canvas = PKCanvasView()
        let points = [0.0, 40].map { PKStrokePoint(location: CGPoint(x: $0, y: $0), timeOffset: $0 / 100, size: CGSize(width: 4, height: 4), opacity: 1, force: 1, azimuth: 0, altitude: 1) }
        canvas.drawing = PKDrawing(strokes: [PKStroke(ink: PKInk(.pen), path: PKStrokePath(controlPoints: points, creationDate: .now))])

        let (old, oldKey) = (pad(), try #require(drawing.inkKey))
        old.canvasViewDidBeginUsingTool(canvas)
        #expect(drawing.padHasInk)
        old.canvasViewDrawingDidChange(canvas)
        #expect(study.load(oldKey) as Data? != nil)
        rate(drawing, .matched)
        old.canvasViewDrawingDidChange(canvas)
        #expect(study.load(oldKey) as Data? == nil && !drawing.padHasInk)

        // The drawing that followed is the unfinished one.
        pad().canvasViewDrawingDidChange(canvas)
        #expect(DrawingModel(study: study).aminoAcid == drawing.aminoAcid && drawing.aminoAcid?.code1 == "N")
    }

    // MARK: Relaunching and updating

    @Test func aRelaunchKeepsTheDrawingInProgressAndTheRound() throws {
        let study = try study()
        var drawing = DrawingModel(study: study)
        for grade in [SelfGrade.matched, .missed, .matched] { rate(drawing, grade) }
        let current = drawing.aminoAcid
        study.save(try #require(drawing.inkKey), Data([1]))
        drawing = DrawingModel(study: try self.study())
        #expect(drawing.aminoAcid == current && drawing.readyCount == 18)
        // The next day others are due first, but not ahead of unfinished ink.
        clock.advance(days: 1)
        drawing = DrawingModel(study: try self.study())
        #expect(drawing.aminoAcid == current && drawing.readyCount == 20)
        rate(drawing, .matched)
        #expect(drawing.aminoAcid?.code1 == "D")
    }

    @Test func extraPracticeSurvivesARelaunch() throws {
        let study = try study()
        var drawing = DrawingModel(study: study)
        rateAll(drawing, .partial)
        drawing.practiceAll()
        for _ in 0..<3 { rate(drawing, .matched) }
        let current = drawing.aminoAcid
        drawing = DrawingModel(study: try self.study())
        #expect(drawing.status == "17 extra" && drawing.aminoAcid == current)
        // Once due they are counted once, as due.
        clock.advance(days: 1)
        drawing.refresh()
        #expect(drawing.status == "20 to draw")
    }

    @Test func ratingsFromBeforeTheUpdateCount() throws {
        let study = try study()
        let acids = study.deck.aminoAcids
        for (acid, grade) in zip(acids, [SelfGrade.matched, .partial, .missed]) { study.recordDrawing(acid, grade: grade) }
        study.save("draw.round", (acids[3...] + acids[1...2]).map(\.id))
        // The old round would have repeated the partly right one today.
        #expect(DrawingModel(study: study).status == "18 to draw")
        clock.advance(days: 5)
        let drawing = DrawingModel(study: study)
        #expect(drawing.status == "20 to draw")
        #expect((0..<4).map { _ in rate(drawing, .matched) } == ["D", "N", "K", "E"])
        #expect(DrawingModel(study: study).status == "16 to draw", "the old round is not picked up again")
    }

    @Test func anUnfinishedRepeatRoundFromBeforeTheUpdateContinues() throws {
        let study = try study()
        let acids = study.deck.aminoAcids
        for acid in acids { study.recordDrawing(acid, grade: .matched) }
        study.save("draw.round", acids[15...].map(\.id))
        var drawing = DrawingModel(study: study)
        #expect(drawing.status == "5 extra" && drawing.aminoAcid == acids[15])
        rate(drawing, .matched)
        drawing = DrawingModel(study: study)
        #expect(drawing.status == "4 extra" && drawing.aminoAcid == acids[16])
    }

    @Test func inkLeftOnADrawingThatIsNotDueIsKept() throws {
        let study = try study()
        let acids = study.deck.aminoAcids
        study.recordDrawing(acids[1], grade: .partial)
        study.save("draw.round", acids[1...].map(\.id))
        study.save("ink.draw.\(acids[1].id)", Data([1]))
        let drawing = DrawingModel(study: study)
        #expect(drawing.aminoAcid == acids[1] && drawing.status == "19 to draw, 1 extra")
    }

    @Test func erasingStartsOver() throws {
        let study = try study()
        let drawing = DrawingModel(study: study)
        study.save(try #require(drawing.inkKey), Data([1]))
        rateAll(drawing)
        drawing.practiceAll()
        study.eraseEverything()
        #expect(study.drawingQueue.pending.isEmpty && study.drawingGrades.isEmpty)
        #expect(DrawingModel(study: study).status == "20 to draw" && DrawingModel(study: study).aminoAcid?.code1 == "D")
    }

    // MARK: Progress, and scores that must not move

    @Test func standingUsesTheLatestRatingOfEach() throws {
        let study = try study()
        #expect(study.drawingStanding[nil]?.count == 20)
        let drawing = DrawingModel(study: study)
        // Asp is missed, then right on its retry.
        for grade in [SelfGrade.missed, .partial, .matched, .missed, .matched] { rate(drawing, grade) }
        let standing = study.drawingStanding
        #expect(standing[.matched]?.map(\.code1) == ["D", "K"] && standing[.partial]?.map(\.code1) == ["N"])
        #expect(standing[.missed]?.map(\.code1) == ["E"] && standing[nil]?.count == 16)
    }

    @Test func typedScoresAndReviewsStayTheSame() throws {
        let study = try study()
        let recall = RecallModel(.structure, study: study)
        recall.reveal()
        recall.advance()
        recall.text = try #require(recall.aminoAcid).name
        recall.check()
        let (pending, structure, code, estimate) = (study.queue.pending, study.milestone(.structure), study.milestone(.code), study.history.estimates[AminoAcidDeck.topicID])
        let (ready, new, goals) = (study.readyCount(.structure), study.newCardCount, recall.waitingForRetry)
        let drawing = DrawingModel(study: study)
        for index in 0..<20 { rate(drawing, SelfGrade.allCases[index % 3]) }
        #expect(study.queue.pending == pending && study.history.reviews.count == 2)
        #expect(study.milestone(.structure) == structure && study.milestone(.code) == code)
        #expect(study.readyCount(.structure) == ready && study.newCardCount == new && recall.waitingForRetry == goals)
        let after = study.history.estimates[AminoAcidDeck.topicID]
        #expect(after?.independent == estimate?.independent && after?.delayed == estimate?.delayed && after?.unscored == estimate?.unscored)
    }

    @Test func aDrawingDoesNotCountTowardsAStructureGoal() throws {
        let study = try study()
        let recall = RecallModel(.structure, study: study)
        recall.reveal()
        let goal = try #require(study.suggestedGoals().first)
        #expect(goal.check?.items == ["aa.asp.structure_to_name"])
        let titles = study.suggestedGoals().map(\.title)
        clock.advance(minutes: 1)
        rateAll(DrawingModel(study: study))
        let day = clock.now.localDay
        #expect(study.progress(of: goal, before: day).done == 0 && study.suggestedGoals().map(\.title) == titles)
        recall.retryMissed()
        recall.text = try #require(recall.aminoAcid).name
        recall.check()
        #expect(study.progress(of: goal, before: day).isDone)
    }

    @Test func comingUpIncludesDrawingsInTheirOwnWords() throws {
        let study = try study()
        let drawing = DrawingModel(study: study)
        for grade in [SelfGrade.missed, .partial, .matched, .matched] { rate(drawing, grade) }
        #expect(study.upcomingReviews.map(\.title) == ["Today", "Tomorrow"] && study.upcomingReviews.map(\.count) == [1, 3])
        #expect(study.upcomingReviews[0].reasons == ["You marked 1 drawing “Missed it” earlier today. It comes back after a few other drawings."])
        #expect(study.upcomingReviews[1].reasons == [
            "You marked 2 drawings “Got it” earlier today. The next check is due after 1 day.",
            "You marked 1 drawing “Partly” earlier today, so it will be back for a check.",
        ])
        clock.advance(days: -40)
        #expect(study.reviewReason(forDrawing: study.deck.aminoAcids[2]) == "The iPad’s date has moved back since you drew this, so it’s ready now.")
    }
}

/// An in-memory store that can refuse new observations, as when the iPad is full.
private final class FailingStore: StudyStore, @unchecked Sendable {
    private let store = InMemoryStudyStore()
    var failsToAppend = false

    func append(_ observations: [StudyObservation]) throws {
        if failsToAppend { throw CocoaError(.fileWriteOutOfSpace) }
        try store.append(observations)
    }
    func snapshot() throws -> StudySnapshot { store.snapshot() }
    func saveCurriculum(_ curriculum: Curriculum) throws { try store.saveCurriculum(curriculum) }
    func saveCards(_ cards: [ReviewCard]) throws { try store.saveCards(cards) }
    func deleteObservation(id: String) throws { try store.deleteObservation(id: id) }
    func deleteAll() throws { store.deleteAll() }
    func setting(_ key: String) throws -> Data? { store.setting(key) }
    func saveSetting(_ key: String, _ value: Data?) throws { store.saveSetting(key, value) }
    func messages(in conversationID: String) throws -> [ChatMessage] { store.messages(in: conversationID) }
    func saveMessages(_ messages: [ChatMessage]) throws { store.saveMessages(messages) }
    func deleteMessages(in conversationID: String) throws { store.deleteMessages(in: conversationID) }
    func bank() throws -> BankSnapshot { store.bank() }
    func saveStarterQuestions(_ questions: [BankQuestion]) throws { store.saveStarterQuestions(questions) }
    func addGeneratedQuestions(_ questions: [SessionQuestion], topicID: String) throws -> [BankQuestion] { try store.addGeneratedQuestions(questions, topicID: topicID) }
    func saveSession(_ session: PracticeSession, use: QuestionUse?, hiding flag: (questionID: String, at: StudyMoment)?) throws {
        try store.saveSession(session, use: use, hiding: flag)
    }
    func setFlag(_ questionID: String, _ flagged: StudyMoment?) throws { try store.setFlag(questionID, flagged) }
    func facts() throws -> FactRecord { store.facts() }
    func append(_ review: FactReview) throws { try store.append(review) }
    func setClaimed(_ isClaimed: Bool, _ reviewID: String) throws { try store.setClaimed(isClaimed, reviewID) }
    func setMark(_ mark: FactMark, _ cardID: String, _ moment: StudyMoment?) throws { store.setMark(mark, cardID, moment) }
    func mistakeLog() throws -> MistakeLog { store.mistakeLog() }
    func saveMistake(_ mistake: ExamMistake, on exam: LoggedExam?, with setting: SettingChange?) throws { try store.saveMistake(mistake, on: exam, with: setting) }
    func updateLoggedExam(_ exam: LoggedExam) throws { store.updateLoggedExam(exam) }
    func deleteMistake(_ id: String, with setting: SettingChange?) throws { store.deleteMistake(id, with: setting) }
    func deleteMistakes(in examID: String, with setting: SettingChange?) throws { store.deleteMistakes(in: examID, with: setting) }
}
