import DendriteCore
import Foundation
import PencilKit
import Testing
@testable import Dendrite

/// Self-rated drawing: the pad, the rating, when a drawing comes back, and what it must not touch.
@MainActor struct DrawingTests {
    let clock = StudyClock()
    let store = InMemoryStudyStore()

    private func study(_ store: (any StudyStore)? = nil) throws -> StudyModel {
        try StudyModel(store: store ?? self.store, deck: StudyModel.bundledDeck(), now: { [clock] in clock.now })
    }
    private func drawings(_ study: StudyModel) -> RecallSession { topicSession(study, .draw) }
    /// Rates the drawing that is showing and returns its ID.
    @discardableResult
    private func rate(_ session: RecallSession, _ grade: SelfGrade) -> String? {
        let id = session.card?.id
        session.reveal()
        session.rate(grade)
        clock.advance(minutes: 1)
        return id
    }
    private func pending(_ study: StudyModel, _ id: String?) -> PendingReview? { study.schedule?.pending.first { $0.cardID == id } }

    // MARK: The rating

    @Test func ratingNeedsTheExampleAndClearsTheInk() throws {
        let study = try study(), session = drawings(study)
        let (first, key, attempt) = (session.card, try #require(session.inkKey), session.attempt)
        study.save(key, Data("ink".utf8))
        #expect(session.reason == "You haven’t drawn this one yet." && session.total == 20)
        #expect(session.actions.map(\.title) == ["Show an example"])
        session.rate(.matched)
        #expect(study.drawingGrades.isEmpty)
        session.reveal()
        #expect(session.actions.map(\.title) == ["Got it", "Partly", "Missed it"] && study.drawingGrades.isEmpty)
        session.rate(.matched)
        #expect(!session.isRevealed && session.card != first && session.attempt != attempt && session.done == 1)
        #expect(store.setting(key) == nil)
    }

    @Test func theButtonsKeepTheirStoredValues() {
        #expect(SelfGrade.allCases.map { [$0.rawValue, $0.title] } == [["missed", "Missed it"], ["partial", "Partly"], ["matched", "Got it"]])
    }

    // MARK: The schedule

    @Test func gotItComesBackAfterTheTypedIntervals() throws {
        let study = try study()
        let id = try #require(study.deck.aminoAcids.first).drawingItemID
        for interval in [1, 3, 7, 14, 30, 30] {
            study.recordDrawing(id, topicID: AminoAcidDeck.topicID, grade: .matched)
            #expect(pending(study, id)?.dueDay == clock.now.localDay.adding(days: interval))
            clock.advance(days: interval)
            #expect(study.reason(id).hasPrefix("You marked this “Got it”"))
        }
    }

    @Test func gotItEarlyMovesNothingAndAMissDoes() throws {
        let study = try study(), session = drawings(study)
        let (early, missed) = (rate(session, .matched), rate(session, .matched))
        let due = pending(study, early)?.dueDay
        session.start(topicID: AminoAcidDeck.topicID, .draw, length: 20)
        while let id = session.card?.id { rate(session, id == missed ? .missed : .matched) }
        #expect(pending(study, early)?.dueDay == due && pending(study, missed)?.followsMiss == true)
    }

    @Test func partlyComesBackTheNextDayAndAMissAlsoToday() throws {
        let study = try study(), session = drawings(study)
        let (partly, missed) = (rate(session, .partial), rate(session, .missed))
        #expect(pending(study, partly)?.cardsUntilRetry == nil && pending(study, missed)?.cardsUntilRetry == 3)
        #expect(session.missed.map(\.id) == [partly, missed])
        clock.advance(days: 1)
        #expect(study.reason(partly ?? "") == "You marked this “Partly” yesterday, so it’s back for a check.")
        // The intervals started over, so passing the check waits 3 days.
        study.recordDrawing(try #require(partly), topicID: AminoAcidDeck.topicID, grade: .matched)
        #expect(pending(study, partly)?.dueDay == clock.now.localDay.adding(days: 3))
    }

    @Test func theDailyReviewDrawsAStructureOnlyAfterNamingIt() throws {
        let study = try study(), model = Review(study, ExamPlanModel(study: study)), session = model.session
        var (named, drawn) = (Set<String>(), 0)
        for _ in 0..<400 {
            guard let card = session.card else { if model.moreCount > 0 { model.askForMore(); continue } else { break } }
            if card.exercise == .draw {
                drawn += 1
                #expect(named.contains(card.id.replacingOccurrences(of: ".draw", with: ".structure_to_name")))
            } else if card.exercise == .name { named.insert(card.id) }
            session.answerAndMoveOn()
            clock.advance(minutes: 1)
        }
        #expect(drawn == 20 && named.count == 20)
    }

    // MARK: The pad

    /// Opens today's review at a drawing that is due.
    private func review(_ study: StudyModel) -> RecallSession {
        let acid = study.deck.aminoAcids[0]
        study.recordDrawing(acid.drawingItemID, topicID: AminoAcidDeck.topicID, grade: .matched)
        clock.advance(days: 1)
        return Review(study, ExamPlanModel(study: study)).session
    }

    @Test func inkFromBeforeTheUpdateIsStillThere() throws {
        let study = try study()
        study.save("ink.draw.aa.asp", Data([1]))
        let session = review(study)
        #expect(session.card?.id == "aa.asp.draw")
        #expect(try study.load(#require(session.inkKey)) == Data([1]))
    }

    @Test func workInProgressIsKeptOvernightAndOverARelaunch() throws {
        let study = try study()
        var session = review(study)
        let current = session.card
        study.save(try #require(session.inkKey), Data([1]))
        // Something else becomes due first.
        study.record(study.deck.questions[.code]![5].item.grade(.reveal), topicID: AminoAcidDeck.topicID)
        clock.advance(days: 1)
        session.refresh()
        #expect(session.card == current)
        session = Review(try self.study(), ExamPlanModel(study: study)).session
        #expect(session.card == current)
        // A first stroke that is not saved yet, or could not be.
        study.save(try #require(session.inkKey), nil as Data?)
        session.padHasInk = true
        session.refresh()
        #expect(session.card == current)
    }

    @Test func aTopicSessionDoesNotTouchTheInkOfTheReview() throws {
        let study = try study(), session = review(study)
        let key = try #require(session.inkKey)
        study.save(key, Data([1]))
        let topic = drawings(study)
        for _ in 0..<20 { rate(topic, .matched) }
        #expect(study.load(key) == Data([1]))
    }

    @Test func aRatingThatFailsToSaveKeepsTheInkAndTheDrawing() throws {
        let store = FailingStore(), study = try study(store), session = drawings(study)
        let (current, attempt, key) = (session.card, session.attempt, try #require(session.inkKey))
        study.save(key, Data([1]))
        store.failsToAppend = true
        rate(session, .matched)
        #expect(study.saveFailed && study.drawingGrades.isEmpty && study.load(key) == Data([1]))
        #expect(session.card == current && session.isRevealed && session.attempt == attempt && session.done == 0)
        store.failsToAppend = false
        rate(session, .matched)
        #expect(study.drawingGrades.count == 1 && session.card != current && study.load(key) as Data? == nil)
    }

    @Test func aStrokeReportedAfterTheRatingIsNotSaved() throws {
        let study = try study(), session = drawings(study)
        func pad() -> InkCanvas.Coordinator {
            let attempt = session.attempt
            return .init(InkController(), study, session.inkKey!, { session.attempt == attempt }, { session.padHasInk = $0 })
        }
        let canvas = PKCanvasView()
        let points = [0.0, 40].map { PKStrokePoint(location: CGPoint(x: $0, y: $0), timeOffset: $0 / 100, size: CGSize(width: 4, height: 4), opacity: 1, force: 1, azimuth: 0, altitude: 1) }
        canvas.drawing = PKDrawing(strokes: [PKStroke(ink: PKInk(.pen), path: PKStrokePath(controlPoints: points, creationDate: .now))])

        let (old, oldKey) = (pad(), try #require(session.inkKey))
        old.canvasViewDidBeginUsingTool(canvas)
        #expect(session.padHasInk)
        old.canvasViewDrawingDidChange(canvas)
        #expect(study.load(oldKey) as Data? != nil)
        rate(session, .matched)
        old.canvasViewDrawingDidChange(canvas)
        #expect(study.load(oldKey) as Data? == nil && !session.padHasInk)
    }

    // MARK: Progress, and scores that must not move

    @Test func standingUsesTheLatestRatingOfEach() throws {
        let study = try study(), ids = study.deck.aminoAcids.map(\.drawingItemID)
        #expect(study.drawingStanding[nil]?.count == 20)
        for (index, grade) in [(0, SelfGrade.missed), (1, .partial), (2, .matched), (3, .missed), (0, .matched)] {
            study.recordDrawing(ids[index], topicID: AminoAcidDeck.topicID, grade: grade)
        }
        let standing = study.drawingStanding
        #expect(standing[.matched]?.map(\.id) == [ids[0], ids[2]] && standing[.partial]?.map(\.id) == [ids[1]])
        #expect(standing[.missed]?.map(\.id) == [ids[3]] && standing[nil]?.count == 16)
    }

    @Test func typedScoresAndReviewsStayTheSame() throws {
        let study = try study(), names = topicSession(study, .name)
        names.reveal()
        names.next()
        names.answer()
        func typed() -> [PendingReview] { (study.schedule?.pending ?? []).filter { !$0.cardID.hasSuffix(".draw") } }
        let (due, structure, code) = (typed().map(\.dueDay), study.milestone(.structure), study.milestone(.code))
        let (estimate, tally) = (study.history.estimates[AminoAcidDeck.topicID], study.schedule?.results.typed)
        let session = drawings(study)
        for index in 0..<20 { rate(session, SelfGrade.allCases[index % 3]) }
        #expect(typed().map(\.dueDay) == due && study.schedule?.results.typed == tally)
        #expect(study.milestone(.structure) == structure && study.milestone(.code) == code)
        let after = study.history.estimates[AminoAcidDeck.topicID]
        #expect(after?.independent == estimate?.independent && after?.delayed == estimate?.delayed && after?.unscored == estimate?.unscored)
    }

    @Test func aDrawingDoesNotCountTowardsAStructureGoal() throws {
        let study = try study(), names = topicSession(study, .name)
        names.reveal()
        let goal = try #require(study.suggestedGoals().first), titles = study.suggestedGoals().map(\.title)
        #expect(goal.check?.items.count == 1)
        clock.advance(minutes: 1)
        let session = drawings(study)
        for _ in 0..<20 { rate(session, .matched) }
        let day = clock.now.localDay
        #expect(study.progress(of: goal, before: day).done == 0 && study.suggestedGoals().map(\.title) == titles)
        names.stop()
        names.retryMissed()
        names.answer()
        #expect(study.progress(of: goal, before: day).isDone)
    }

    @Test func comingUpIncludesDrawingsInTheirOwnWords() throws {
        let study = try study(), session = drawings(study)
        let ids = [SelfGrade.missed, .partial, .matched, .matched].map { rate(session, $0) }
        #expect(study.upcoming.map(\.title) == ["Today", "Tomorrow"] && study.upcoming.map(\.count) == [1, 3])
        #expect(study.upcoming[0].reasons == ["You marked 1 drawing “Missed it” earlier today. It comes back after a few other cards."])
        #expect(study.upcoming[1].reasons == [
            "You marked 2 drawings “Got it” earlier today. The next check is 1 day later.",
            "You marked 1 drawing “Partly” earlier today, so it will be back for a check.",
        ])
        clock.advance(days: -40)
        #expect(study.reason(ids[2] ?? "") == "The iPad’s date has moved back since you drew this, so it’s ready now.")
    }
}

/// An in-memory store that can refuse new observations or settings, as when the iPad is full.
final class FailingStore: StudyStore, @unchecked Sendable {
    private let store = InMemoryStudyStore()
    var failsToAppend = false, failsToSaveSettings = false, failsToReadSettings = false, failsToStartSessions = false, failsToReadPassages = false, failsToReadBank = false
    /// Saving any of these fails, and whatever is saved with them.
    var settingsToFail: Set<String> = []
    /// How many of the next reads of passages fail.
    var passageReadsToFail = 0

    func append(_ observations: [StudyObservation], with setting: SettingChange?) throws {
        if failsToAppend { throw CocoaError(.fileWriteOutOfSpace) }
        try store.append(observations, with: setting)
    }
    func snapshot() throws -> StudySnapshot { store.snapshot() }
    func saveCurriculum(_ curriculum: Curriculum) throws { try store.saveCurriculum(curriculum) }
    func saveCards(_ cards: [ReviewCard]) throws { try store.saveCards(cards) }
    func deleteObservation(id: String) throws { try store.deleteObservation(id: id) }
    func deleteAll() throws { store.deleteAll() }
    func setting(_ key: String) throws -> Data? {
        if failsToReadSettings { throw CocoaError(.fileReadUnknown) }
        return store.setting(key)
    }
    func saveSettings(_ settings: [SettingChange]) throws {
        if settings.contains(where: { settingsToFail.contains($0.key) }) { throw CocoaError(.fileWriteOutOfSpace) }
        for setting in settings { try saveSetting(setting.key, setting.value) }
    }
    func saveSetting(_ key: String, _ value: Data?) throws {
        if failsToSaveSettings || settingsToFail.contains(key) { throw CocoaError(.fileWriteOutOfSpace) }
        store.saveSetting(key, value)
    }
    func messages(in conversationID: String) throws -> [ChatMessage] { store.messages(in: conversationID) }
    func saveMessages(_ messages: [ChatMessage]) throws { store.saveMessages(messages) }
    func deleteMessages(in conversationID: String) throws { store.deleteMessages(in: conversationID) }
    func bank() throws -> BankSnapshot {
        if failsToReadBank { throw CocoaError(.fileReadUnknown) }
        return store.bank()
    }
    func saveStarterQuestions(_ questions: [BankQuestion]) throws { store.saveStarterQuestions(questions) }
    func addGeneratedQuestions(_ questions: [SessionQuestion], topicID: String) throws -> [BankQuestion] { try store.addGeneratedQuestions(questions, topicID: topicID) }
    func saveSession(_ session: PracticeSession, use: QuestionUse?, hiding flag: (questionID: String, at: StudyMoment)?, with settings: [SettingChange]) throws {
        if settings.contains(where: { failsToSaveSettings || settingsToFail.contains($0.key) }) { throw CocoaError(.fileWriteOutOfSpace) }
        try store.saveSession(session, use: use, hiding: flag, with: settings)
    }
    func startSession(_ session: PracticeSession, uses: [QuestionUse]) throws {
        if failsToStartSessions { throw CocoaError(.fileWriteOutOfSpace) }
        try store.startSession(session, uses: uses)
    }
    func setFlag(_ questionID: String, _ flagged: StudyMoment?) throws { try store.setFlag(questionID, flagged) }
    func passages() throws -> PassageRecord {
        if passageReadsToFail > 0 { passageReadsToFail -= 1; throw CocoaError(.fileReadUnknown) }
        if failsToReadPassages { throw CocoaError(.fileReadUnknown) }
        return store.passages()
    }
    func isInTimedSection() throws -> Bool {
        if failsToReadPassages { throw CocoaError(.fileReadUnknown) }
        return store.isInTimedSection()
    }
    func startPassages(_ session: PassageSession, reserving uses: [QuestionUse]) throws { try store.startPassages(session, reserving: uses) }
    func savePassages(_ session: PassageSession, use: QuestionUse?, hiding flag: (questionID: String, at: StudyMoment)?) throws {
        store.savePassages(session, use: use, hiding: flag)
    }
    func saveTimed(_ session: PassageSession, use: QuestionUse?, mark: PassageMark?, with setting: SettingChange?) throws {
        if failsToAppend { throw CocoaError(.fileWriteOutOfSpace) }
        store.saveTimed(session, use: use, mark: mark, with: setting)
    }
    func facts() throws -> FactRecord { store.facts() }
    func append(_ review: FactReview, with change: MarkChange?) throws { try store.append(review, with: change) }
    func setClaimed(_ isClaimed: Bool, _ reviewID: String, with change: MarkChange?) throws { try store.setClaimed(isClaimed, reviewID, with: change) }
    func setMark(_ mark: FactMark, _ cardID: String, _ moment: StudyMoment?) throws { store.setMark(mark, cardID, moment) }
    func mistakeLog() throws -> MistakeLog { store.mistakeLog() }
    func saveMistake(_ mistake: ExamMistake, on exam: LoggedExam?, with setting: SettingChange?) throws { try store.saveMistake(mistake, on: exam, with: setting) }
    func updateLoggedExam(_ exam: LoggedExam) throws { store.updateLoggedExam(exam) }
    func deleteMistake(_ id: String, with setting: SettingChange?) throws { store.deleteMistake(id, with: setting) }
    func deleteMistakes(in examID: String, with setting: SettingChange?) throws { store.deleteMistakes(in: examID, with: setting) }
}
